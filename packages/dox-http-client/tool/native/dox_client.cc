// The native library of the Dart engine (lib/src/dart_engine.dart): TLS with
// BoringSSL, gzip with zlib-ng and Brotli with google/brotli. The Dart side
// is lib/src/native.dart.
//
// Only the doxc_* functions are exported. The libraries inside are hidden, so
// another library of the process with its own BoringSSL or zlib can not use
// these ones, and this library can not use those.
//
// Threads: a doxc_context, doxc_tls or doxc_decoder is used by one thread at a
// time. A SSL_CTX is shared by all isolates. A finalizer can run on another
// thread, so the count of a doxc_context is atomic.
#include <errno.h>
#include <limits.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

#include <atomic>

#ifdef _WIN32
#include <winsock2.h>
#define EXPORT extern "C" __declspec(dllexport)
#else
#include <sys/socket.h>
#define EXPORT extern "C" __attribute__((visibility("default")))
#endif

#include <openssl/base64.h>
#include <openssl/bio.h>
#include <openssl/err.h>
#include <openssl/pem.h>
#include <openssl/rsa.h>
#include <openssl/ssl.h>
#include <openssl/x509.h>

#include <brotli/decode.h>
#include <zlib-ng.h>

/// Must match `nativeVersion` in lib/src/native.dart.
EXPORT int32_t doxc_version() { return 2; }

// ---- the root certificates ----

struct Root {
  const char *der;  // base64
  // the root may only be used for names that end with it, or nullptr
  const char *suffix;
};

static const Root kRoots[] = {
#include "roots.inc"
};
static const size_t kRootCount = sizeof(kRoots) / sizeof(kRoots[0]);

/// The parsed roots, one for each of kRoots. Never freed.
static X509 *const *Roots() {
  static X509 *const *roots = [] {
    X509 **list = static_cast<X509 **>(calloc(kRootCount, sizeof(X509 *)));
    if (list == nullptr) abort();
    for (size_t i = 0; i < kRootCount; i++) {
      size_t length = strlen(kRoots[i].der);
      uint8_t *der = static_cast<uint8_t *>(malloc(length));
      size_t size = 0;
      if (der == nullptr) abort();
      if (EVP_DecodeBase64(der, &size, length,
                           reinterpret_cast<const uint8_t *>(kRoots[i].der),
                           length)) {
        const uint8_t *p = der;
        list[i] = d2i_X509(nullptr, &p, static_cast<long>(size));
      }
      free(der);
    }
    ERR_clear_error();
    return list;
  }();
  return roots;
}

EXPORT int32_t doxc_root_count() {
  int32_t n = 0;
  for (size_t i = 0; i < kRootCount; i++) n += Roots()[i] != nullptr;
  return n;
}

static bool EndsWith(const char *name, size_t n, const char *suffix) {
  size_t m = strlen(suffix);
  if (n < m) return false;
  for (size_t i = 0; i < m; i++) {
    char c = name[n - m + i];
    if (c >= 'A' && c <= 'Z') c += 'a' - 'A';
    if (c != suffix[i]) return false;
  }
  return true;
}

/// Each DNS name of `cert` ends with `suffix`.
static bool NamesEndWith(X509 *cert, const char *suffix) {
  GENERAL_NAMES *names = static_cast<GENERAL_NAMES *>(
      X509_get_ext_d2i(cert, NID_subject_alt_name, nullptr, nullptr));
  if (names == nullptr) return false;
  bool ok = true;
  for (size_t i = 0; ok && i < sk_GENERAL_NAME_num(names); i++) {
    const GENERAL_NAME *name = sk_GENERAL_NAME_value(names, i);
    if (name->type != GEN_DNS) continue;
    const ASN1_IA5STRING *dns = name->d.dNSName;
    ok = EndsWith(reinterpret_cast<const char *>(ASN1_STRING_get0_data(dns)),
                  static_cast<size_t>(ASN1_STRING_length(dns)), suffix);
  }
  GENERAL_NAMES_free(names);
  return ok;
}

/// The check of the certificates of a server. X509_verify_cert checks the
/// chain, the times, the use and the name (see doxc_tls_new). This adds the
/// size of RSA keys and the limits of some roots.
static int Verify(X509_STORE_CTX *store, void *) {
  if (X509_verify_cert(store) != 1) return 0;
  STACK_OF(X509) *chain = X509_STORE_CTX_get0_chain(store);
  size_t n = chain == nullptr ? 0 : sk_X509_num(chain);
  if (n == 0) {
    X509_STORE_CTX_set_error(store, X509_V_ERR_UNSPECIFIED);
    return 0;
  }
  for (size_t i = 0; i < n; i++) {
    EVP_PKEY *key = X509_get0_pubkey(sk_X509_value(chain, i));
    int bits = key == nullptr ? 0 : EVP_PKEY_bits(key);
    if (bits == 0 || (EVP_PKEY_id(key) == EVP_PKEY_RSA && bits < 2048)) {
      X509_STORE_CTX_set_error(store, X509_V_ERR_CERT_REJECTED);
      return 0;
    }
  }
  for (size_t i = 0; i < kRootCount; i++) {
    if (kRoots[i].suffix == nullptr || Roots()[i] == nullptr) continue;
    if (X509_cmp(Roots()[i], sk_X509_value(chain, n - 1)) != 0) continue;
    if (!NamesEndWith(sk_X509_value(chain, 0), kRoots[i].suffix)) {
      X509_STORE_CTX_set_error(store, X509_V_ERR_PERMITTED_VIOLATION);
      return 0;
    }
  }
  return 1;
}

static int NewSession(SSL *ssl, SSL_SESSION *session);

static SSL_CTX *NewContext(const uint8_t *pem, int64_t n) {
  SSL_CTX *ctx = SSL_CTX_new(TLS_client_method());
  if (ctx == nullptr) return nullptr;
  X509_STORE *store = SSL_CTX_get_cert_store(ctx);
  bool ok = true;
  if (n > 0) {
    BIO *bio = BIO_new_mem_buf(pem, static_cast<ossl_ssize_t>(n));
    int added = 0;
    while (bio != nullptr) {
      X509 *cert = PEM_read_bio_X509(bio, nullptr, nullptr, nullptr);
      if (cert == nullptr) break;
      ok = X509_STORE_add_cert(store, cert) == 1 && ok;
      X509_free(cert);
      added++;
    }
    // the end of the text is this error too
    uint32_t error = ERR_peek_last_error();
    ok = ok && added > 0 && ERR_GET_LIB(error) == ERR_LIB_PEM &&
         ERR_GET_REASON(error) == PEM_R_NO_START_LINE;
    BIO_free(bio);
  }
  for (size_t i = 0; ok && i < kRootCount; i++) {
    if (Roots()[i] != nullptr) X509_STORE_add_cert(store, Roots()[i]);
  }
  // a certificate of the caller is trusted as it is, also when it did not
  // sign itself
  X509_VERIFY_PARAM_set_flags(SSL_CTX_get0_param(ctx),
                              X509_V_FLAG_PARTIAL_CHAIN);
  SSL_CTX_set_verify(ctx, SSL_VERIFY_PEER, nullptr);
  SSL_CTX_set_cert_verify_callback(ctx, Verify, nullptr);

  static const uint16_t kSignatures[] = {
      SSL_SIGN_ECDSA_SECP256R1_SHA256, SSL_SIGN_RSA_PSS_RSAE_SHA256,
      SSL_SIGN_RSA_PKCS1_SHA256,       SSL_SIGN_ECDSA_SECP384R1_SHA384,
      SSL_SIGN_RSA_PSS_RSAE_SHA384,    SSL_SIGN_RSA_PKCS1_SHA384,
      SSL_SIGN_RSA_PSS_RSAE_SHA512,    SSL_SIGN_RSA_PKCS1_SHA512,
      SSL_SIGN_ED25519};
  // No post-quantum key: with one the first message needs two packets, and
  // some servers close the connection then.
  static const uint16_t kGroups[] = {SSL_GROUP_X25519, SSL_GROUP_SECP256R1,
                                     SSL_GROUP_SECP384R1};
  // TLS 1.3 has its own 3 ciphers
  ok = ok && SSL_CTX_set_min_proto_version(ctx, TLS1_2_VERSION) &&
       SSL_CTX_set_strict_cipher_list(
           ctx,
           "ECDHE-ECDSA-AES256-GCM-SHA384:ECDHE-ECDSA-AES128-GCM-SHA256:"
           "ECDHE-ECDSA-CHACHA20-POLY1305:ECDHE-RSA-AES256-GCM-SHA384:"
           "ECDHE-RSA-AES128-GCM-SHA256:ECDHE-RSA-CHACHA20-POLY1305") &&
       SSL_CTX_set_verify_algorithm_prefs(
           ctx, kSignatures, sizeof(kSignatures) / sizeof(kSignatures[0])) &&
       SSL_CTX_set1_group_ids(ctx, kGroups,
                              sizeof(kGroups) / sizeof(kGroups[0]));
  // each client keeps the sessions of its own connections, see Keep
  SSL_CTX_set_session_cache_mode(
      ctx, SSL_SESS_CACHE_CLIENT | SSL_SESS_CACHE_NO_INTERNAL);
  SSL_CTX_sess_set_new_cb(ctx, NewSession);
  // 0 is success
  static const uint8_t kAlpn[] = "\x08http/1.1";
  ok = ok && SSL_CTX_set_alpn_protos(ctx, kAlpn, sizeof(kAlpn) - 1) == 0;
  ERR_clear_error();
  if (ok) return ctx;
  SSL_CTX_free(ctx);
  return nullptr;
}

/// A session that a server gave, to make the next handshake with it short.
struct Kept {
  SSL_SESSION *session;
  // the name or address that the certificate was checked for, and the port
  // (with bit 16 for an address)
  uint8_t *name;
  size_t length;
  int32_t port;
};

/// Most sessions of a client, and of one server in it. Each new connection
/// uses one and mostly gets one back. So with fewer than the connections that
/// start at the same time, some handshakes are full ones: with 16 at once and
/// room for 8, it was one of 10.
static const int kKeptMax = 128;
static const int kKeptOfOne = 32;

/// The TLS setup of one client.
struct doxc_context {
  // the client, and each of its connections: a connection can live longer
  std::atomic<int> users;
  SSL_CTX *ctx;
  bool http2;
  // the oldest first
  Kept kept[kKeptMax];
  int count;
};

static void Forget(doxc_context *c, int at) {
  SSL_SESSION_free(c->kept[at].session);
  free(c->kept[at].name);
  c->count--;
  memmove(c->kept + at, c->kept + at + 1,
          static_cast<size_t>(c->count - at) * sizeof(Kept));
}

static bool IsFor(const Kept &kept, const uint8_t *name, size_t n,
                  int32_t port) {
  return kept.port == port && kept.length == n &&
         memcmp(kept.name, name, n) == 0;
}

/// Takes `session` over.
static void Keep(doxc_context *c, SSL_SESSION *session, const uint8_t *name,
                 size_t n, int32_t port) {
  int same = 0, oldest = -1;
  for (int i = 0; i < c->count; i++) {
    if (!IsFor(c->kept[i], name, n, port)) continue;
    if (oldest < 0) oldest = i;
    same++;
  }
  if (same >= kKeptOfOne) {
    Forget(c, oldest);
  } else if (c->count == kKeptMax) {
    Forget(c, 0);
  }
  uint8_t *copy = static_cast<uint8_t *>(malloc(n));
  if (copy == nullptr) {
    SSL_SESSION_free(session);
    return;
  }
  memcpy(copy, name, n);
  c->kept[c->count++] = {session, copy, n, port};
}

/// The newest session for the server, or nullptr. The caller frees it.
static SSL_SESSION *Take(doxc_context *c, const uint8_t *name, size_t n,
                         int32_t port) {
  for (int i = c->count - 1; i >= 0; i--) {
    if (!IsFor(c->kept[i], name, n, port)) continue;
    SSL_SESSION *session = c->kept[i].session;
    SSL_SESSION_up_ref(session);
    // one of TLS 1.3 is used once: else who sees it 2 times knows that both
    // connections are of the same client
    if (SSL_SESSION_should_be_single_use(session)) Forget(c, i);
    return session;
  }
  return nullptr;
}

/// The TLS setup of a client that trusts the roots of Mozilla and the
/// certificates in pem[0, n). With `http2` it offers h2 too. nullptr when
/// those are not correct PEM. Free it with doxc_context_free; the connections
/// of it can live longer.
EXPORT doxc_context *doxc_context_new(const uint8_t *pem, int64_t n,
                                      int32_t http2) {
  SSL_CTX *ctx;
  if (n > 0) {
    ctx = NewContext(pem, n);
  } else {
    // the same one for each client with no certificates of its own
    static SSL_CTX *common = NewContext(nullptr, 0);
    ctx = common;
    if (ctx != nullptr) SSL_CTX_up_ref(ctx);
  }
  if (ctx == nullptr) return nullptr;
  void *memory = calloc(1, sizeof(doxc_context));
  if (memory == nullptr) {
    SSL_CTX_free(ctx);
    return nullptr;
  }
  doxc_context *c = static_cast<doxc_context *>(memory);
  c->users = 1;
  c->ctx = ctx;
  c->http2 = http2 != 0;
  return c;
}

EXPORT void doxc_context_free(void *p) {
  doxc_context *c = static_cast<doxc_context *>(p);
  if (--c->users > 0) return;
  while (c->count > 0) Forget(c, c->count - 1);
  SSL_CTX_free(c->ctx);
  free(c);
}

// ---- TLS connections ----

// Results of the doxc_tls_* calls when they give no bytes. The same numbers
// are in lib/src/native.dart.
enum {
  /// the server closed TLS (close_notify): the end of the data
  kClosed = 0,
  /// the socket must be ready first
  kWait = -1,
  /// the connection ended with no close_notify
  kCut = -2,
  /// the socket failed
  kBroken = -3,
  /// TLS failed: a bad certificate, a bad record, an alert of the server
  kFailed = -4,
  /// the socket failed before one byte went out
  kUnreached = -5,
};

/// Set in the result of doxc_tls_read: call it again, no event comes.
static const int64_t kMore = int64_t{1} << 40;

/// One read call takes at most this many bytes from the socket.
static const int64_t kReadMax = 256 * 1024;

/// One write call encrypts at most this many bytes, in steps.
static const int64_t kWriteMax = 1024 * 1024;
static const int kWriteStep = 64 * 1024;

struct doxc_tls {
  SSL *ssl;
  doxc_context *context;
  int64_t fd;
  // the server, as in Kept
  uint8_t name[256];
  size_t name_length;
  int32_t port;
  // the handshake is done and the certificate is checked
  bool ready;
  bool eof;
  bool broken;
  bool sent_any;
  // a send failed. What the server sent before can still be read.
  bool mute;
  // the last records of the handshake wait for the first data
  bool corked;

  // Records for BoringSSL: in[in_at, in_end). They are in `raw`, memory of
  // the running call, or in `held` from the call before.
  uint8_t *in;
  size_t in_at, in_end;
  uint8_t *held;
  uint8_t *raw;
  size_t raw_size;
  // what the running call may still take from the socket
  int64_t budget;

  // records for the socket: out[out_at, out_end)
  uint8_t *out;
  size_t out_at, out_end, out_size;
};

static bool Fill(doxc_tls *t) {
  if (t->in != nullptr && t->in == t->held) {
    free(t->held);
    t->held = nullptr;
  }
  t->in = nullptr;
  t->in_at = t->in_end = 0;
  if (t->eof || t->broken || t->raw == nullptr) return false;
  while (t->budget > 0) {
#ifdef _WIN32
    int n = recv(static_cast<SOCKET>(t->fd), reinterpret_cast<char *>(t->raw),
                 static_cast<int>(t->raw_size), 0);
    bool again = n < 0 && WSAGetLastError() == WSAEINTR;
    bool wait = n < 0 && WSAGetLastError() == WSAEWOULDBLOCK;
#else
    ssize_t n = recv(static_cast<int>(t->fd), t->raw, t->raw_size, 0);
    bool again = n < 0 && errno == EINTR;
    bool wait = n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK);
#endif
    if (again) continue;
    if (n > 0) {
      t->in = t->raw;
      t->in_end = static_cast<size_t>(n);
      // a read that is not full emptied the socket
      t->budget = t->in_end < t->raw_size ? 0 : t->budget - n;
      return true;
    }
    if (n == 0) {
      t->eof = true;
    } else if (!wait) {
      t->broken = true;
    }
    return false;
  }
  return false;
}

static int BioRead(BIO *bio, char *out, int n) {
  doxc_tls *t = static_cast<doxc_tls *>(BIO_get_data(bio));
  BIO_clear_retry_flags(bio);
  if (n <= 0) return 0;
  if (t->in_at == t->in_end && !Fill(t)) {
    if (t->eof) return 0;
    if (!t->broken) BIO_set_retry_read(bio);
    return -1;
  }
  size_t size = t->in_end - t->in_at;
  if (size > static_cast<size_t>(n)) size = static_cast<size_t>(n);
  memcpy(out, t->in + t->in_at, size);
  t->in_at += size;
  return static_cast<int>(size);
}

static int BioWrite(BIO *bio, const char *data, int n) {
  doxc_tls *t = static_cast<doxc_tls *>(BIO_get_data(bio));
  BIO_clear_retry_flags(bio);
  if (n <= 0) return 0;
  size_t need = t->out_end + static_cast<size_t>(n);
  if (need > t->out_size) {
    size_t size = need < 4096 ? 4096 : need * 2;
    uint8_t *grown = static_cast<uint8_t *>(realloc(t->out, size));
    if (grown == nullptr) {
      t->broken = true;
      return -1;
    }
    t->out = grown;
    t->out_size = size;
  }
  memcpy(t->out + t->out_end, data, static_cast<size_t>(n));
  t->out_end = need;
  return n;
}

static long BioCtrl(BIO *, int cmd, long, void *) {
  return cmd == BIO_CTRL_FLUSH ? 1 : 0;
}

static const BIO_METHOD *Method() {
  static const BIO_METHOD *method = [] {
    BIO_METHOD *m = BIO_meth_new(BIO_get_new_index() | BIO_TYPE_SOURCE_SINK,
                                 "dox_client");
    if (m == nullptr) abort();
    BIO_meth_set_read(m, BioRead);
    BIO_meth_set_write(m, BioWrite);
    BIO_meth_set_ctrl(m, BioCtrl);
    return m;
  }();
  return method;
}

/// Sends the records that wait. False when the socket failed. After a true,
/// the ones that did not go out are in t->out.
static bool Flush(doxc_tls *t) {
  while (t->out_at < t->out_end) {
    size_t left = t->out_end - t->out_at;
#ifdef _WIN32
    // Windows takes all of a big send at once:
    // see sendPart in libc.dart of dox_io
    int size = left < 65536 ? static_cast<int>(left) : 65536;
    int n = send(static_cast<SOCKET>(t->fd),
                 reinterpret_cast<const char *>(t->out + t->out_at), size, 0);
    bool again = n < 0 && WSAGetLastError() == WSAEINTR;
    bool wait = n < 0 && WSAGetLastError() == WSAEWOULDBLOCK;
#else
#ifdef MSG_NOSIGNAL
    int flags = MSG_NOSIGNAL;
#else
    int flags = 0;  // macOS: SO_NOSIGPIPE is set on the socket
#endif
    ssize_t n =
        send(static_cast<int>(t->fd), t->out + t->out_at, left, flags);
    bool again = n < 0 && errno == EINTR;
    bool wait = n < 0 && (errno == EAGAIN || errno == EWOULDBLOCK);
#endif
    if (again) continue;
    if (wait) return true;
    if (n <= 0) return false;
    t->out_at += static_cast<size_t>(n);
    t->sent_any = true;
  }
  t->out_at = t->out_end = 0;
  // an idle connection holds no big buffer
  if (t->out_size > 4096) {
    free(t->out);
    t->out = nullptr;
    t->out_size = 0;
  }
  return true;
}

static void Begin(doxc_tls *t, uint8_t *raw, size_t size) {
  t->raw = raw;
  t->raw_size = size;
  t->budget = kReadMax;
}

/// Keeps the records that the running call did not use.
static void End(doxc_tls *t) {
  if (t->in != nullptr && t->in == t->raw) {
    size_t left = t->in_end - t->in_at;
    uint8_t *kept = nullptr;
    if (left > 0) {
      kept = static_cast<uint8_t *>(malloc(left));
      if (kept == nullptr) {
        t->broken = true;
        left = 0;
      } else {
        memcpy(kept, t->in + t->in_at, left);
      }
    }
    t->in = t->held = kept;
    t->in_at = 0;
    t->in_end = left;
  } else if (t->in_at == t->in_end) {
    free(t->held);
    t->in = t->held = nullptr;
  }
  t->raw = nullptr;
}

/// Why an SSL call gave `rc`. The error queue of the thread stays empty.
static int Why(doxc_tls *t, int rc) {
  int code = SSL_get_error(t->ssl, rc);
  if (code == SSL_ERROR_WANT_READ) return kWait;
  ERR_clear_error();
  if (code == SSL_ERROR_ZERO_RETURN) return kClosed;
  if (t->broken) return kBroken;
  // `eof` is set only when BoringSSL had no byte left
  return t->eof && t->in_at == t->in_end ? kCut : kFailed;
}

/// BoringSSL calls it for each session that the server gives, after the check
/// of the certificate. 1: it is ours now.
static int NewSession(SSL *ssl, SSL_SESSION *session) {
  doxc_tls *t = static_cast<doxc_tls *>(SSL_get_app_data(ssl));
  if (t == nullptr || SSL_get_verify_result(ssl) != X509_V_OK ||
      !SSL_SESSION_is_resumable(session)) {
    return 0;
  }
  Keep(t->context, session, t->name, t->name_length, t->port);
  return 1;
}

/// A TLS connection on the socket `fd` that is connected to `port`. The
/// certificate must be for `name` (n bytes: a DNS name), or, with `is_ip`, for the IP
/// address in `name` (4 or 16 bytes). nullptr when the name can not be one of
/// a certificate. With a session of this server from before, the handshake is
/// short. The server can refuse the session: then it is a full one, with the
/// full check.
EXPORT doxc_tls *doxc_tls_new(doxc_context *context, int64_t fd,
                              const uint8_t *name, int64_t n, int32_t is_ip,
                              int32_t port) {
  char host[256];
  if (is_ip) {
    if (n != 4 && n != 16) return nullptr;
  } else {
    // a dot at the end is no part of the name in TLS (RFC 6066, 3)
    if (n > 0 && name[n - 1] == '.') n--;
    if (n <= 0 || n > 253) return nullptr;
    for (int64_t i = 0; i < n; i++) {
      uint8_t c = name[i];
      bool ok = (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') ||
                (c >= '0' && c <= '9') || c == '-' || c == '_' ||
                (c == '.' && i > 0 && name[i - 1] != '.');
      if (!ok) return nullptr;
      host[i] = static_cast<char>(c >= 'A' && c <= 'Z' ? c + 32 : c);
    }
    host[n] = 0;
  }
  doxc_tls *t = static_cast<doxc_tls *>(calloc(1, sizeof(doxc_tls)));
  if (t == nullptr) return nullptr;
  t->fd = fd;
  // the bytes of an address can be a name too: they must not be mixed
  t->port = is_ip ? port | 1 << 16 : port;
  t->name_length = static_cast<size_t>(n);
  memcpy(t->name, is_ip ? name : reinterpret_cast<uint8_t *>(host),
         t->name_length);
  t->ssl = SSL_new(context->ctx);
  BIO *bio = BIO_new(Method());
  bool ok = t->ssl != nullptr && bio != nullptr;
  if (ok) {
    X509_VERIFY_PARAM *param = SSL_get0_param(t->ssl);
    // only the names in subjectAltName count, not the subject
    X509_VERIFY_PARAM_set_hostflags(param, X509_CHECK_FLAG_NEVER_CHECK_SUBJECT);
    ok = is_ip ? X509_VERIFY_PARAM_set1_ip(param, name,
                                           static_cast<size_t>(n)) == 1
               : X509_VERIFY_PARAM_set1_host(param, host,
                                             static_cast<size_t>(n)) == 1 &&
                     SSL_set_tlsext_host_name(t->ssl, host) == 1;
  }
  static const uint8_t kAlpn[] = "\x02h2\x08http/1.1";
  ok = ok && SSL_set_app_data(t->ssl, t) == 1 &&
       (!context->http2 ||
        SSL_set_alpn_protos(t->ssl, kAlpn, sizeof(kAlpn) - 1) == 0);
  if (!ok) {
    BIO_free(bio);
    SSL_free(t->ssl);
    free(t);
    ERR_clear_error();
    return nullptr;
  }
  BIO_set_data(bio, t);
  BIO_set_init(bio, 1);
  SSL_set_bio(t->ssl, bio, bio);
  SSL_set_connect_state(t->ssl);
  t->context = context;
  context->users++;
  SSL_SESSION *session = Take(context, t->name, t->name_length, t->port);
  if (session != nullptr) {
    SSL_set_session(t->ssl, session);
    SSL_SESSION_free(session);
  }
  return t;
}

/// Set in the result of doxc_tls_handshake when it is done: the server took
/// h2, and records after the handshake came already (no event comes for them).
enum { kDone = 1, kDoneH2 = 2, kDoneHeld = 4 };

/// Goes on with the handshake: kDone and more when it is done and the
/// certificate is good, else kWait or why it failed. Its last records go out
/// with the first doxc_tls_write.
EXPORT int32_t doxc_tls_handshake(doxc_tls *t) {
  uint8_t raw[16 * 1024];
  Begin(t, raw, sizeof(raw));
  int rc = SSL_do_handshake(t->ssl);
  int result = rc == 1 ? kDone : Why(t, rc);
  if (result == kDone && SSL_get_verify_result(t->ssl) != X509_V_OK) {
    result = kFailed;
  }
  t->ready = t->corked = result == kDone;
  // also the alert that says why it failed
  if (!t->ready && !Flush(t)) {
    t->broken = true;
    if (result == kWait) result = kBroken;
  }
  End(t);
  if (result == kClosed) result = kCut;
  if (result == kBroken && !t->sent_any) result = kUnreached;
  if (t->ready) {
    const uint8_t *protocol;
    unsigned length;
    SSL_get0_alpn_selected(t->ssl, &protocol, &length);
    if (length == 2) result |= kDoneH2;
    if (t->held != nullptr) result |= kDoneHeld;
  }
  return result;
}

/// 1 when the handshake was a short one, with a session. For the tests.
EXPORT int32_t doxc_tls_resumed(const doxc_tls *t) {
  return SSL_session_reused(t->ssl);
}

/// Reads at most n bytes of data into `out`. `raw` is memory for the records,
/// only for this call. The count, with kMore when the next call gives more
/// with no event of the socket, or why there is none.
EXPORT int64_t doxc_tls_read(doxc_tls *t, uint8_t *raw, int64_t raw_size,
                             uint8_t *out, int64_t n) {
  if (!t->ready) return kFailed;
  Begin(t, raw, static_cast<size_t>(raw_size));
  int64_t got = 0;
  int result = kWait;
  while (got < n) {
    int64_t left = n - got;
    int rc = SSL_read(t->ssl, out + got,
                      left < INT_MAX ? static_cast<int>(left) : INT_MAX);
    if (rc <= 0) {
      result = Why(t, rc);
      break;
    }
    got += rc;
  }
  // the answer to a key update, or an alert
  if (t->out_at < t->out_end && !Flush(t)) t->mute = true;
  End(t);
  // with a failed send, no more comes than what is there
  if (got == 0) return result == kWait && t->mute ? kBroken : result;
  bool more = got == n ? SSL_pending(t->ssl) > 0 || t->in_at < t->in_end
                       : result != kWait;
  return more ? got | kMore : got;
}

/// Encrypts and sends bytes of data[0, n): the count that it took, or
/// kBroken or kFailed. It takes none while records of the last call wait for
/// the socket, see doxc_tls_waits.
EXPORT int64_t doxc_tls_write(doxc_tls *t, const uint8_t *data, int64_t n) {
  if (!t->ready) return kFailed;
  int64_t done = 0;
  while (true) {
    bool first = t->corked && n > 0;
    t->corked = false;
    if (!first) {
      if (t->broken || t->mute || !Flush(t)) {
        t->mute = true;
        return done > 0 ? done : static_cast<int64_t>(kBroken);
      }
      if (t->out_at < t->out_end || done == n || done >= kWriteMax) return done;
    }
    int64_t left = n - done;
    int size = left < kWriteStep ? static_cast<int>(left) : kWriteStep;
    int rc = SSL_write(t->ssl, data + done, size);
    if (rc <= 0) {
      ERR_clear_error();
      return kFailed;
    }
    done += rc;
  }
}

/// 1 when records wait for the socket.
EXPORT int32_t doxc_tls_waits(const doxc_tls *t) {
  return t->out_at < t->out_end;
}

/// Also the finalizer of a connection. It does not use the socket.
EXPORT void doxc_tls_free(void *p) {
  doxc_tls *t = static_cast<doxc_tls *>(p);
  SSL_free(t->ssl);
  free(t->held);
  free(t->out);
  doxc_context_free(t->context);
  free(t);
}

// ---- gzip and Brotli ----

enum { kGzip = 1, kBrotli = 2 };

enum {
  kDecodeBad = -1,
  /// all of the input is used: more must come
  kDecodeWait = 0,
  /// the body is whole
  kDecodeDone = 1,
  /// the output is full
  kDecodeFull = 2,
};

struct doxc_decoder {
  int coding;
  // gzip: a body can have more than one member. Bytes after the last one that
  // are not gzip are dropped.
  enum { kMember, kBetween, kPadding } state;
  bool magic;  // kBetween: 0x1f came
  bool done;   // Brotli: the end came
  zng_stream gz;
  BrotliDecoderState *br;
};

EXPORT doxc_decoder *doxc_decoder_new(int32_t coding) {
  doxc_decoder *d =
      static_cast<doxc_decoder *>(calloc(1, sizeof(doxc_decoder)));
  if (d == nullptr) return nullptr;
  d->coding = coding;
  bool ok;
  if (coding == kGzip) {
    // 16: a gzip head and trailer
    ok = zng_inflateInit2(&d->gz, 16 + 15) == Z_OK;
  } else {
    d->br = BrotliDecoderCreateInstance(nullptr, nullptr, nullptr);
    ok = d->br != nullptr;
  }
  if (ok) return d;
  free(d);
  return nullptr;
}

/// Also the finalizer of a decoder.
EXPORT void doxc_decoder_free(void *p) {
  doxc_decoder *d = static_cast<doxc_decoder *>(p);
  if (d->coding == kGzip) {
    zng_inflateEnd(&d->gz);
  } else {
    BrotliDecoderDestroyInstance(d->br);
  }
  free(d);
}

/// One step of inflate. False when the body is bad.
static bool Inflate(doxc_decoder *d, const uint8_t *in, int64_t n,
                    int64_t *at, uint8_t *out, int64_t size, int64_t *made) {
  int64_t left = n - *at;
  int64_t room = size - *made;
  uint32_t avail_in = left < INT_MAX ? static_cast<uint32_t>(left) : INT_MAX;
  uint32_t avail_out = room < INT_MAX ? static_cast<uint32_t>(room) : INT_MAX;
  uint8_t none = 0;
  d->gz.next_in = avail_in == 0 ? &none : in + *at;
  d->gz.avail_in = avail_in;
  d->gz.next_out = avail_out == 0 ? &none : out + *made;
  d->gz.avail_out = avail_out;
  int rc = zng_inflate(&d->gz, Z_NO_FLUSH);
  *at += avail_in - d->gz.avail_in;
  *made += avail_out - d->gz.avail_out;
  if (rc == Z_STREAM_END) {
    d->state = doxc_decoder::kBetween;
    d->magic = false;
    return true;
  }
  return rc == Z_OK || rc == Z_BUF_ERROR;
}

static int DecodeGzip(doxc_decoder *d, const uint8_t *in, int64_t n, bool end,
                      uint8_t *out, int64_t size, int64_t *at, int64_t *made) {
  while (true) {
    if (d->state == doxc_decoder::kMember) {
      int64_t before = *at + *made;
      if (!Inflate(d, in, n, at, out, size, made)) return kDecodeBad;
      if (d->state != doxc_decoder::kMember) continue;
      if (*made == size) return kDecodeFull;
      if (*at == n) return end ? kDecodeBad : kDecodeWait;
      if (*at + *made == before) return kDecodeBad;  // no step: not possible
      continue;
    }
    if (d->state == doxc_decoder::kPadding) *at = n;
    if (*at == n) return end ? kDecodeDone : kDecodeWait;
    uint8_t c = in[(*at)++];
    if (!d->magic && c == 0x1f) {
      d->magic = true;
    } else if (d->magic && c == 0x8b) {
      // one more member; inflate did not get its first 2 bytes
      static const uint8_t kMagic[2] = {0x1f, 0x8b};
      int64_t used = 0, none = 0;
      d->state = doxc_decoder::kMember;
      if (zng_inflateReset(&d->gz) != Z_OK ||
          !Inflate(d, kMagic, 2, &used, nullptr, 0, &none) || used != 2) {
        return kDecodeBad;
      }
    } else {
      d->state = doxc_decoder::kPadding;
    }
  }
}

static int DecodeBrotli(doxc_decoder *d, const uint8_t *in, int64_t n,
                        bool end, bool whole, uint8_t *out, int64_t size,
                        int64_t *at, int64_t *made) {
  if (!d->done) {
    size_t avail_in = static_cast<size_t>(n);
    size_t avail_out = static_cast<size_t>(size);
    BrotliDecoderResult rc = BrotliDecoderDecompressStream(
        d->br, &avail_in, &in, &avail_out, &out, nullptr);
    *at = n - static_cast<int64_t>(avail_in);
    *made = size - static_cast<int64_t>(avail_out);
    if (rc == BROTLI_DECODER_RESULT_ERROR) return kDecodeBad;
    if (rc == BROTLI_DECODER_RESULT_NEEDS_MORE_OUTPUT) return kDecodeFull;
    if (rc == BROTLI_DECODER_RESULT_NEEDS_MORE_INPUT) {
      return end ? kDecodeBad : kDecodeWait;
    }
    d->done = true;
  }
  // bytes after the end are not Brotli
  if (*at < n && !whole) return kDecodeBad;
  return end ? kDecodeDone : kDecodeWait;
}

/// Decodes in[0, n) into out[0, size). `end`: 1 when no more input comes, 2
/// when it is also not a stream: then bytes after a Brotli body are dropped,
/// as the Rust engine does. The bytes
/// that it used and made are in counts[0] and counts[1], also when it fails.
EXPORT int32_t doxc_decode(doxc_decoder *d, const uint8_t *in, int64_t n,
                           int32_t end, uint8_t *out, int64_t size,
                           int64_t *counts) {
  int64_t at = 0, made = 0;
  int result =
      d->coding == kGzip
          ? DecodeGzip(d, in, n, end != 0, out, size, &at, &made)
          : DecodeBrotli(d, in, n, end != 0, end == 2, out, size, &at,
                         &made);
  counts[0] = at;
  counts[1] = made;
  return result;
}
