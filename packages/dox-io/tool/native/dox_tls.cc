// The TLS of all Dox packages: BoringSSL for servers and clients. The Dart
// side is lib/tls.dart, and only that file calls it.
//
// It never touches a socket. The caller gives the records that came, and
// takes the records to send from the pipe. So one library fits each poller,
// and one recv or send has many records.
//
// Only the dox_tls_* functions (and 3 of libdeflate) are exported. BoringSSL
// is hidden: the Dart VM has its own one in the same process, and the two must
// not mix.
//
// Threads: a Tls and its Pipe belong to one isolate, and so does a Context.
// A finalizer can run on another thread, so their counts are atomic. No
// function leaves an error in the queue of the thread: the isolate can be on
// another thread at the next call. dox_tls_lend moves a Tls to another
// isolate. A handshake there reads the Context, so nothing may change it then.
#ifdef _WIN32
// no winsock.h, and no macros `min` and `max`
#ifndef WIN32_LEAN_AND_MEAN
#define WIN32_LEAN_AND_MEAN
#endif
#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
// after windows.h
#include <wincrypt.h>
// macros of wincrypt.h that are types in BoringSSL
#undef OCSP_REQUEST
#undef OCSP_RESPONSE
#undef PKCS7_SIGNER_INFO
#undef X509_CERT_PAIR
#undef X509_EXTENSIONS
#undef X509_NAME
#define EXPORT extern "C" __declspec(dllexport)
#else
#include <sys/stat.h>
#define EXPORT extern "C" __attribute__((visibility("default")))
#endif

#ifdef __APPLE__
#include <Security/Security.h>
#include <arpa/inet.h>
#include <netinet/in.h>
#endif

#include <limits.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#include <atomic>
#include <mutex>

#include <openssl/base64.h>
#include <openssl/bio.h>
#include <openssl/bytestring.h>
#include <openssl/digest.h>
#include <openssl/err.h>
#include <openssl/mem.h>
#include <openssl/pem.h>
#include <openssl/pkcs8.h>
#include <openssl/rsa.h>
#include <openssl/ssl.h>
#include <openssl/x509.h>

/// Must match `tlsVersion` in lib/tls.dart.
EXPORT int32_t dox_tls_version() { return 3; }

// Results of the calls when they give no count. The same numbers are in
// lib/tls.dart.
enum {
  /// the other side closed TLS (close_notify): the end of the data
  kClosed = 0,
  /// all records are used: more must come
  kWait = -1,
  /// a bad certificate, a bad record or an alert, see dox_tls_failure
  kFailed = -2,
  /// The certificate of the other side is bad. dox_tls_verdict must say if it
  /// is good anyway, then the handshake goes on.
  kAsk = -3,
  /// macOS: the system must check the certificate, see dox_tls_job
  kEvaluate = -4,
};

// ---- errors ----

/// The last failure. The first member of Context and Tls.
struct Failure {
  char *text;
  size_t length;
  uint32_t code;
};

static void AddText(Failure *f, const char *text) {
  size_t n = strlen(text);
  char *grown = static_cast<char *>(realloc(f->text, f->length + n + 1));
  if (grown == nullptr) return;
  memcpy(grown + f->length, text, n + 1);
  f->text = grown;
  f->length += n;
}

static void ClearFailure(Failure *f) {
  free(f->text);
  f->text = nullptr;
  f->length = 0;
  f->code = 0;
}

/// Moves the error queue of the thread into `f`, as text of the form that
/// dart:io has. `verify`: why the certificate is bad, or X509_V_OK.
static void TakeErrors(Failure *f, long verify) {
  ClearFailure(f);
  while (true) {
    const char *path = nullptr;
    int line = 0;
    uint32_t error = ERR_get_error_line(&path, &line);
    if (error == 0) break;
    if (f->code == 0) f->code = error;
    const char *reason = ERR_reason_error_string(error);
    AddText(f, "\n\t");
    AddText(f, reason == nullptr ? "unknown error" : reason);
    if (verify != X509_V_OK && ERR_GET_LIB(error) == ERR_LIB_SSL &&
        ERR_GET_REASON(error) == SSL_R_CERTIFICATE_VERIFY_FAILED) {
      AddText(f, ": ");
      AddText(f, X509_verify_cert_error_string(verify));
    }
    if (path != nullptr) {
      for (const char *p = path; *p != 0; p++) {
        if (*p == '/' || *p == '\\') path = p + 1;
      }
      char number[16];
      snprintf(number, sizeof(number), ":%d)", line);
      AddText(f, "(");
      AddText(f, path);
      AddText(f, number);
    }
  }
}

/// Copies `size` bytes to out[0, room) when they fit. Always the size.
static int64_t Give(const void *data, size_t size, uint8_t *out,
                    int64_t room) {
  if (size > 0 && room >= static_cast<int64_t>(size)) memcpy(out, data, size);
  return static_cast<int64_t>(size);
}

/// The text of the last failure of a context or a connection, and its code in
/// `code`. The size; the text is in out[0, room) when it fits.
EXPORT int64_t dox_tls_failure(const void *owner, uint8_t *out, int64_t room,
                               int64_t *code) {
  const Failure *f = static_cast<const Failure *>(owner);
  code[0] = f->code;
  return Give(f->text, f->length, out, room);
}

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

EXPORT int32_t dox_tls_root_count() {
  int32_t n = 0;
  for (size_t i = 0; i < kRootCount; i++) n += Roots()[i] != nullptr;
  return n;
}

static bool AddRoots(X509_STORE *store) {
  for (size_t i = 0; i < kRootCount; i++) {
    if (Roots()[i] != nullptr && !X509_STORE_add_cert(store, Roots()[i])) {
      return false;
    }
  }
  return true;
}

/// One store with the roots, for all contexts of the process that trust
/// nothing else. Never freed, and nothing is added to it.
static X509_STORE *RootStore() {
  static X509_STORE *shared = [] {
    X509_STORE *store = X509_STORE_new();
    if (store != nullptr && !AddRoots(store)) {
      X509_STORE_free(store);
      store = nullptr;
    }
    return store;
  }();
  return shared;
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
static bool NamesEndWith(const X509 *cert, const char *suffix) {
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

// ---- contexts ----

/// A session that a server gave, to make the next handshake with it short.
struct Kept {
  SSL_SESSION *session;
  // the name or address that the certificate was checked for, and the port
  // (with bit 16 for an address, and bit 17 when the name was not checked)
  uint8_t *name;
  size_t length;
  int32_t port;
};

/// Most sessions of a context, and of one server in it. Each new connection
/// uses one and mostly gets one back. So with fewer than the connections that
/// start at the same time, some handshakes are full ones: with 16 at once and
/// room for 8, it was one of 10.
static const int kKeptMax = 128;
static const int kKeptOfOne = 32;

struct Context;

/// The certificate of a server for one name.
struct Named {
  char *name;  // lower case; `*.` at the start fits one label
  Context *context;
};

/// Of a context or a connection. Never 0, and never used again.
static uint64_t NewId() {
  static std::atomic<uint64_t> last{0};
  return ++last;
}

/// The setup of servers and clients: certificates, keys and what they trust.
struct Context {
  Failure failure;
  // the owner, and each connection: a connection can live longer
  std::atomic<int> users;
  uint64_t id;
  SSL_CTX *ctx;
  bool strict;
  // the store is RootStore(): it must not change
  bool shared_store;
  // the roots of Mozilla are in: some of them have a limit
  bool bundled;
  // macOS: the system checks the certificates
  bool system;
  bool renegotiate;
  // for servers, the best first: a length byte, then the name
  uint8_t *alpn;
  size_t alpn_length;
  Named *named;
  size_t named_count;
  // the oldest first
  Kept kept[kKeptMax];
  int kept_count;
};

struct Tls;
static Tls *Of(const SSL *ssl) {
  return static_cast<Tls *>(SSL_get_app_data(ssl));
}

static Context *ContextOf(const SSL *ssl) {
  return static_cast<Context *>(SSL_CTX_get_app_data(SSL_get_SSL_CTX(ssl)));
}

static void Forget(Context *c, int at) {
  SSL_SESSION_free(c->kept[at].session);
  free(c->kept[at].name);
  c->kept_count--;
  memmove(c->kept + at, c->kept + at + 1,
          static_cast<size_t>(c->kept_count - at) * sizeof(Kept));
}

static bool IsFor(const Kept &kept, const uint8_t *name, size_t n,
                  int32_t port) {
  return kept.port == port && kept.length == n &&
         memcmp(kept.name, name, n) == 0;
}

/// Takes `session` over.
static void Keep(Context *c, SSL_SESSION *session, const uint8_t *name,
                 size_t n, int32_t port) {
  int same = 0, oldest = -1;
  for (int i = 0; i < c->kept_count; i++) {
    if (!IsFor(c->kept[i], name, n, port)) continue;
    if (oldest < 0) oldest = i;
    same++;
  }
  if (same >= kKeptOfOne) {
    Forget(c, oldest);
  } else if (c->kept_count == kKeptMax) {
    Forget(c, 0);
  }
  uint8_t *copy = static_cast<uint8_t *>(malloc(n));
  if (copy == nullptr) {
    SSL_SESSION_free(session);
    return;
  }
  memcpy(copy, name, n);
  c->kept[c->kept_count++] = {session, copy, n, port};
}

/// The newest session for the server, or nullptr. The caller frees it.
static SSL_SESSION *Take(Context *c, const uint8_t *name, size_t n,
                         int32_t port) {
  for (int i = c->kept_count - 1; i >= 0; i--) {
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

static int NewSession(SSL *ssl, SSL_SESSION *session);
static void KeyLog(const SSL *ssl, const char *line);
static ssl_verify_result_t Verify(SSL *ssl, uint8_t *alert);
static ssl_select_cert_result_t SelectName(const SSL_CLIENT_HELLO *hello);

/// The first protocol of the server that the client has too.
static int SelectAlpn(SSL *ssl, const uint8_t **out, uint8_t *out_length,
                      const uint8_t *in, unsigned n, void *) {
  const Context *c = ContextOf(ssl);
  for (size_t i = 0; i < c->alpn_length; i += 1u + c->alpn[i]) {
    uint8_t size = c->alpn[i];
    for (unsigned j = 0; j < n && j + 1 + in[j] <= n; j += 1u + in[j]) {
      if (in[j] != size || memcmp(in + j + 1, c->alpn + i + 1, size) != 0) {
        continue;
      }
      *out = in + j + 1;
      *out_length = size;
      return SSL_TLSEXT_ERR_OK;
    }
  }
  // no ALPN: the handshake goes on
  return SSL_TLSEXT_ERR_NOACK;
}

EXPORT void dox_tls_context_free(void *p);

/// A context with no certificate that trusts nothing: TLS 1.2 and 1.3. The
/// caller frees it with dox_tls_context_free; its connections can live
/// longer. nullptr: no memory.
EXPORT Context *dox_tls_context_new() {
  void *memory = calloc(1, sizeof(Context));
  if (memory == nullptr) return nullptr;
  Context *c = static_cast<Context *>(memory);
  c->users = 1;
  c->id = NewId();
  c->ctx = SSL_CTX_new(TLS_method());
  if (c->ctx == nullptr || !SSL_CTX_set_app_data(c->ctx, c) ||
      !SSL_CTX_set_min_proto_version(c->ctx, TLS1_2_VERSION)) {
    ERR_clear_error();
    dox_tls_context_free(c);
    return nullptr;
  }
  SSL_CTX_set_alpn_select_cb(c->ctx, SelectAlpn, nullptr);
  SSL_CTX_set_select_certificate_cb(c->ctx, SelectName);
  SSL_CTX_set_keylog_callback(c->ctx, KeyLog);
  // The sessions of a client go to NewSession. Those of a server are in the
  // tickets, and in the cache of BoringSSL for a client with no tickets.
  SSL_CTX_set_session_cache_mode(c->ctx, SSL_SESS_CACHE_BOTH);
  SSL_CTX_sess_set_new_cb(c->ctx, NewSession);
  return c;
}

/// Also the finalizer.
EXPORT void dox_tls_context_free(void *p) {
  Context *c = static_cast<Context *>(p);
  if (--c->users > 0) return;
  while (c->kept_count > 0) Forget(c, c->kept_count - 1);
  for (size_t i = 0; i < c->named_count; i++) {
    free(c->named[i].name);
    dox_tls_context_free(c->named[i].context);
  }
  free(c->named);
  free(c->alpn);
  SSL_CTX_free(c->ctx);
  ClearFailure(&c->failure);
  free(c);
}

/// 1 when `ok`, else 0 and the errors go to the failure of `c`.
static int32_t Done(Context *c, bool ok) {
  if (ok) {
    ERR_clear_error();
  } else {
    TakeErrors(&c->failure, X509_V_OK);
  }
  return ok;
}

/// The last error says that the text has no more PEM block.
static bool NoMorePem() {
  uint32_t error = ERR_peek_last_error();
  return ERR_GET_LIB(error) == ERR_LIB_PEM &&
         ERR_GET_REASON(error) == PEM_R_NO_START_LINE;
}

/// The certificates of data[0, n), PEM or PKCS12, in their order. nullptr on
/// an error (then the queue has it), also when there is none.
static STACK_OF(X509) *Certificates(const uint8_t *data, int64_t n,
                                    const char *password) {
  STACK_OF(X509) *list = sk_X509_new_null();
  BIO *bio = n < 0 ? nullptr
                   : BIO_new_mem_buf(data, static_cast<ossl_ssize_t>(n));
  bool ok = list != nullptr && bio != nullptr;
  while (ok) {
    X509 *cert = sk_X509_num(list) == 0
                     ? PEM_read_bio_X509_AUX(bio, nullptr, nullptr, nullptr)
                     : PEM_read_bio_X509(bio, nullptr, nullptr, nullptr);
    if (cert == nullptr) break;
    ok = sk_X509_push(list, cert) != 0;
    if (!ok) X509_free(cert);
  }
  ok = ok && NoMorePem();
  if (ok && sk_X509_num(list) == 0) {
    ERR_clear_error();
    CBS cbs;
    CBS_init(&cbs, data, static_cast<size_t>(n));
    EVP_PKEY *key = nullptr;
    ok = PKCS12_get_key_and_certs(&key, list, &cbs, password) == 1;
    EVP_PKEY_free(key);
    if (ok && sk_X509_num(list) == 0) {
      OPENSSL_PUT_ERROR(PEM, PEM_R_NO_START_LINE);
      ok = false;
    }
  }
  BIO_free(bio);
  if (ok) {
    ERR_clear_error();
    return list;
  }
  sk_X509_pop_free(list, X509_free);
  return nullptr;
}

/// Uses the certificates of data[0, n) for the own side: the certificate
/// first, then the ones that signed it. 1, or 0 and a failure.
EXPORT int32_t dox_tls_context_chain(Context *c, const uint8_t *data,
                                     int64_t n, const char *password) {
  STACK_OF(X509) *list = Certificates(data, n, password);
  bool ok = list != nullptr;
  // a key that does not fit is only an error in the queue
  ok = ok && SSL_CTX_use_certificate(c->ctx, sk_X509_value(list, 0)) == 1 &&
       ERR_peek_error() == 0 && SSL_CTX_clear_chain_certs(c->ctx) == 1;
  for (size_t i = 1; ok && i < sk_X509_num(list); i++) {
    ok = SSL_CTX_add1_chain_cert(c->ctx, sk_X509_value(list, i)) == 1;
  }
  sk_X509_pop_free(list, X509_free);
  return Done(c, ok);
}

static int Password(char *out, int size, int, void *data) {
  size_t n = strlen(static_cast<const char *>(data));
  if (n > static_cast<size_t>(size)) return -1;
  memcpy(out, data, n);
  return static_cast<int>(n);
}

/// Uses the private key of data[0, n), PEM or PKCS12. 1, 0 and a failure, or
/// -1 when there is no key that the password opens.
EXPORT int32_t dox_tls_context_key(Context *c, const uint8_t *data, int64_t n,
                                   const char *password) {
  BIO *bio = n < 0 ? nullptr
                   : BIO_new_mem_buf(data, static_cast<ossl_ssize_t>(n));
  EVP_PKEY *key =
      bio == nullptr ? nullptr
                     : PEM_read_bio_PrivateKey(bio, nullptr, Password,
                                               const_cast<char *>(password));
  if (key == nullptr && bio != nullptr && NoMorePem()) {
    ERR_clear_error();
    STACK_OF(X509) *certs = sk_X509_new_null();
    CBS cbs;
    CBS_init(&cbs, data, static_cast<size_t>(n));
    if (certs == nullptr ||
        PKCS12_get_key_and_certs(&key, certs, &cbs, password) != 1) {
      key = nullptr;
    }
    sk_X509_pop_free(certs, X509_free);
  }
  BIO_free(bio);
  if (key == nullptr) {
    Done(c, false);
    return -1;
  }
  bool ok = SSL_CTX_use_PrivateKey(c->ctx, key) == 1;
  EVP_PKEY_free(key);
  return Done(c, ok);
}

/// 1 when the context has a certificate and its key.
EXPORT int32_t dox_tls_context_check(Context *c) {
  return Done(c, SSL_CTX_check_private_key(c->ctx) == 1);
}

/// The store of `c` that can change.
static X509_STORE *OwnStore(Context *c) {
  if (c->shared_store) {
    X509_STORE *store = X509_STORE_new();
    if (store == nullptr || !AddRoots(store)) {
      X509_STORE_free(store);
      return nullptr;
    }
    SSL_CTX_set_cert_store(c->ctx, store);
    c->shared_store = false;
  }
  return SSL_CTX_get_cert_store(c->ctx);
}

/// Trusts the certificates of data[0, n), also one that did not sign itself.
/// 1, or 0 and a failure.
EXPORT int32_t dox_tls_context_trust(Context *c, const uint8_t *data,
                                     int64_t n, const char *password) {
  STACK_OF(X509) *list = Certificates(data, n, password);
  X509_STORE *store = list == nullptr ? nullptr : OwnStore(c);
  bool ok = store != nullptr;
  for (size_t i = 0; ok && i < sk_X509_num(list); i++) {
    ok = X509_STORE_add_cert(store, sk_X509_value(list, i)) == 1;
  }
  sk_X509_pop_free(list, X509_free);
  return Done(c, ok);
}

/// Trusts the roots of Mozilla that are in this library.
EXPORT int32_t dox_tls_context_trust_bundled(Context *c) {
  if (c->bundled) return 1;
  X509_STORE *store = SSL_CTX_get_cert_store(c->ctx);
  STACK_OF(X509_OBJECT) *has = X509_STORE_get1_objects(store);
  bool empty = has != nullptr && sk_X509_OBJECT_num(has) == 0;
  sk_X509_OBJECT_pop_free(has, X509_OBJECT_free);
  bool ok;
  if (empty) {
    store = RootStore();
    ok = store != nullptr && X509_STORE_up_ref(store) == 1;
    if (ok) SSL_CTX_set_cert_store(c->ctx, store);
    c->shared_store = ok;
  } else {
    ok = AddRoots(store);
  }
  c->bundled = ok;
  return Done(c, ok);
}

#ifdef _WIN32

/// The roots that the user and the machine trust.
static bool TrustWindows(Context *c) {
  HCERTSTORE from = CertOpenStore(
      CERT_STORE_PROV_SYSTEM_W, 0, 0,
      CERT_SYSTEM_STORE_CURRENT_USER | CERT_STORE_READONLY_FLAG, L"ROOT");
  X509_STORE *store = from == nullptr ? nullptr : OwnStore(c);
  if (store == nullptr) {
    if (from != nullptr) CertCloseStore(from, 0);
    return false;
  }
  bool ok = true;
  PCCERT_CONTEXT entry = nullptr;
  // each call frees the entry before it
  while ((entry = CertEnumCertificatesInStore(from, entry)) != nullptr) {
    const uint8_t *der = entry->pbCertEncoded;
    X509 *cert =
        d2i_X509(nullptr, &der, static_cast<long>(entry->cbCertEncoded));
    if (cert == nullptr) continue;  // not one that BoringSSL can read
    ok = X509_STORE_add_cert(store, cert) == 1 && ok;
    X509_free(cert);
  }
  CertCloseStore(from, 0);
  return ok;
}

#elif !defined(__APPLE__)

static bool Exists(const char *path, bool folder) {
  struct stat info;
  return stat(path, &info) == 0 && S_ISDIR(info.st_mode) == folder;
}

/// The places of the distributions, in the order of dart:io.
static bool TrustLinux(Context *c) {
  static const char *const kFiles[] = {
      "/etc/ssl/certs/ca-certificates.crt",
      "/etc/pki/tls/certs/ca-bundle.crt",
      "/etc/ssl/ca-bundle.pem",
      "/etc/pki/tls/cacert.pem",
      "/etc/pki/ca-trust/extracted/pem/tls-ca-bundle.pem",
  };
  static const char *const kFolders[] = {
      "/etc/ssl/certs",         "/system/etc/security/cacerts",
      "/usr/local/share/certs", "/etc/pki/tls/certs",
      "/etc/openssl/certs",
  };
  for (const char *path : kFiles) {
    if (!Exists(path, false)) continue;
    return OwnStore(c) != nullptr &&
           SSL_CTX_load_verify_locations(c->ctx, path, nullptr) == 1;
  }
  for (const char *path : kFolders) {
    if (!Exists(path, true)) continue;
    return OwnStore(c) != nullptr &&
           SSL_CTX_load_verify_locations(c->ctx, nullptr, path) == 1;
  }
  return dox_tls_context_trust_bundled(c) == 1;
}

#endif

/// Trusts what the system trusts. Linux: the file or the folder of the
/// distribution, or the roots of Mozilla when there is none. 1, or 0 and a
/// failure.
EXPORT int32_t dox_tls_context_trust_system(Context *c) {
#if defined(__APPLE__)
  c->system = true;
  return 1;
#elif defined(_WIN32)
  return Done(c, TrustWindows(c));
#else
  return Done(c, TrustLinux(c));
#endif
}

/// A server tells its clients the names of the certificates of data[0, n): the
/// ones that can sign a certificate for them.
EXPORT int32_t dox_tls_context_authorities(Context *c, const uint8_t *data,
                                           int64_t n, const char *password) {
  STACK_OF(X509) *list = Certificates(data, n, password);
  bool ok = list != nullptr;
  for (size_t i = 0; ok && i < sk_X509_num(list); i++) {
    ok = SSL_CTX_add_client_CA(c->ctx, sk_X509_value(list, i)) == 1;
  }
  sk_X509_pop_free(list, X509_free);
  return Done(c, ok);
}

static bool IsAlpn(const uint8_t *list, int64_t n) {
  int64_t i = 0;
  while (i < n && list[i] != 0) i += 1 + list[i];
  return i == n;
}

/// The protocols, the best first (a length byte, then the name). For the
/// clients or, with `server`, the servers of this context.
EXPORT int32_t dox_tls_context_alpn(Context *c, const uint8_t *list, int64_t n,
                                    int32_t server) {
  if (n < 0 || n > 0xffff || !IsAlpn(list, n)) return 0;
  if (!server) {
    // 0 is success
    return Done(c, SSL_CTX_set_alpn_protos(c->ctx, list,
                                           static_cast<size_t>(n)) == 0);
  }
  uint8_t *copy = static_cast<uint8_t *>(malloc(static_cast<size_t>(n) + 1));
  if (copy == nullptr) return 0;
  memcpy(copy, list, static_cast<size_t>(n));
  free(c->alpn);
  c->alpn = copy;
  c->alpn_length = static_cast<size_t>(n);
  return 1;
}

/// The oldest version of TLS: 0x0303 is 1.2, 0x0304 is 1.3.
EXPORT int32_t dox_tls_context_min_version(Context *c, int32_t version) {
  if (version < TLS1_2_VERSION || version > TLS1_3_VERSION) return 0;
  return Done(c, SSL_CTX_set_min_proto_version(
                     c->ctx, static_cast<uint16_t>(version)) == 1);
}

/// Clients let the server start a new handshake (TLS 1.2).
EXPORT void dox_tls_context_renegotiate(Context *c, int32_t allow) {
  c->renegotiate = allow != 0;
}

/// Only modern algorithms, and only the names in the subjectAltName of a
/// certificate. For clients of public servers.
EXPORT int32_t dox_tls_context_strict(Context *c) {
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
  bool ok =
      SSL_CTX_set_strict_cipher_list(
          c->ctx,
          "ECDHE-ECDSA-AES256-GCM-SHA384:ECDHE-ECDSA-AES128-GCM-SHA256:"
          "ECDHE-ECDSA-CHACHA20-POLY1305:ECDHE-RSA-AES256-GCM-SHA384:"
          "ECDHE-RSA-AES128-GCM-SHA256:ECDHE-RSA-CHACHA20-POLY1305") &&
      SSL_CTX_set_verify_algorithm_prefs(
          c->ctx, kSignatures, sizeof(kSignatures) / sizeof(kSignatures[0])) &&
      SSL_CTX_set1_group_ids(c->ctx, kGroups,
                             sizeof(kGroups) / sizeof(kGroups[0]));
  c->strict = true;
  return Done(c, ok);
}

/// A server with `c` uses the certificate, the key and the ALPN of `other`
/// for a client that asks for name[0, n): a DNS name, or `*.` and a name.
EXPORT int32_t dox_tls_context_name(Context *c, const uint8_t *name,
                                    int64_t n, Context *other) {
  if (n <= 0 || n > 255 || other == c) return 0;
  char *copy = static_cast<char *>(calloc(static_cast<size_t>(n) + 1, 1));
  Named *grown = static_cast<Named *>(
      realloc(c->named, (c->named_count + 1) * sizeof(Named)));
  if (grown != nullptr) c->named = grown;
  if (copy == nullptr || grown == nullptr) {
    free(copy);
    return 0;
  }
  for (int64_t i = 0; i < n; i++) {
    uint8_t b = name[i];
    copy[i] = static_cast<char>(b >= 'A' && b <= 'Z' ? b + 32 : b);
  }
  other->users++;
  c->named[c->named_count++] = {copy, other};
  return 1;
}

// ---- the pipe ----

struct Tls;

/// The records of one TLS call, in and out. All connections of an isolate use
/// one: the caller takes the output before the next call. The BIO of the
/// connections reads and writes it.
struct Pipe {
  // Dart reads these 4 with no call, and sets `out_end` to 0. The same order
  // is in lib/tls.dart.
  int64_t used;  // of the records that the last call got
  uint8_t *out;  // the records to send: out[0, out_end)
  int64_t out_end;
  int64_t more;  // dox_tls_read has more to give with no new record

  int64_t out_size;
  uint64_t owner;  // the id of the Tls that `out` is of
  // the records of the running call, else nullptr
  const uint8_t *in;
  int64_t in_end;
  BIO *bio;
  // what this isolate borrowed and did not give back, see dox_tls_borrow
  Tls **loans;
  size_t loan_count;
  size_t loan_room;
  // the records of a handshake: that call lets the garbage collector run, so
  // they can not be in Dart memory
  uint8_t shake[16 * 1024];
};

static int PipeRead(BIO *bio, char *out, int n) {
  Pipe *p = static_cast<Pipe *>(BIO_get_data(bio));
  BIO_clear_retry_flags(bio);
  if (n <= 0) return 0;
  int64_t size = p->in == nullptr ? 0 : p->in_end - p->used;
  if (size <= 0) {
    BIO_set_retry_read(bio);
    return -1;
  }
  if (size > n) size = n;
  memcpy(out, p->in + p->used, static_cast<size_t>(size));
  p->used += size;
  return static_cast<int>(size);
}

static int PipeWrite(BIO *bio, const char *data, int n) {
  Pipe *p = static_cast<Pipe *>(BIO_get_data(bio));
  BIO_clear_retry_flags(bio);
  if (n <= 0) return 0;
  int64_t need = p->out_end + n;
  if (need > p->out_size) {
    int64_t size = need < 16384 ? 16384 : need * 2;
    void *grown = realloc(p->out, static_cast<size_t>(size));
    if (grown == nullptr) return -1;
    p->out = static_cast<uint8_t *>(grown);
    p->out_size = size;
  }
  memcpy(p->out + p->out_end, data, static_cast<size_t>(n));
  p->out_end = need;
  return n;
}

static long PipeCtrl(BIO *, int cmd, long, void *) {
  return cmd == BIO_CTRL_FLUSH ? 1 : 0;
}

/// With the last connection and the owner.
static int PipeDestroy(BIO *bio) {
  Pipe *p = static_cast<Pipe *>(BIO_get_data(bio));
  if (p != nullptr) {
    free(p->out);
    free(p);
  }
  return 1;
}

static const BIO_METHOD *Method() {
  static const BIO_METHOD *method = [] {
    BIO_METHOD *m = BIO_meth_new(BIO_get_new_index() | BIO_TYPE_SOURCE_SINK,
                                 "dox_tls");
    if (m == nullptr) abort();
    BIO_meth_set_read(m, PipeRead);
    BIO_meth_set_write(m, PipeWrite);
    BIO_meth_set_ctrl(m, PipeCtrl);
    BIO_meth_set_destroy(m, PipeDestroy);
    return m;
  }();
  return method;
}

EXPORT Pipe *dox_tls_pipe_new() {
  Pipe *p = static_cast<Pipe *>(calloc(1, sizeof(Pipe)));
  if (p == nullptr) return nullptr;
  p->bio = BIO_new(Method());
  if (p->bio == nullptr) {
    ERR_clear_error();
    free(p);
    return nullptr;
  }
  BIO_set_data(p->bio, p);
  BIO_set_init(p->bio, 1);
  return p;
}

static void Drop(Tls *t);

/// Also the finalizer: an isolate that ends gives back all that it borrowed.
/// The pipe goes with its last connection.
EXPORT void dox_tls_pipe_free(void *memory) {
  Pipe *p = static_cast<Pipe *>(memory);
  while (p->loan_count > 0) Drop(p->loans[--p->loan_count]);
  free(p->loans);
  p->loans = nullptr;
  BIO_free(p->bio);
}

/// Where the records for dox_tls_handshake go, and how many bytes fit.
EXPORT uint8_t *dox_tls_pipe_shake(Pipe *p, int64_t *size) {
  size[0] = sizeof(p->shake);
  return p->shake;
}

/// The records that the caller did not take from the pipe never go to the other
/// side of another connection.
static void Own(Pipe *p, uint64_t id) {
  if (p->owner == id) return;
  p->owner = id;
  p->out_end = 0;
}

static void Begin(Pipe *p, uint64_t id, const uint8_t *in, int64_t n) {
  Own(p, id);
  p->in = in;
  p->in_end = n;
  p->used = 0;
  p->more = 0;
}

/// The memory of the records is of the caller: nothing may read it later.
static void End(Pipe *p) {
  p->in = nullptr;
  p->in_end = 0;
}

// ---- connections ----

// The bits of `flags`.
enum {
  kServer = 1,
  /// a server asks for a certificate of the client
  kRequest = 2,
  /// ... and refuses a client with none
  kRequire = 4,
  /// a bad certificate gives kAsk
  kAskBad = 8,
  /// keep the lines for a key log file
  kKeyLog = 16,
  /// a client uses the sessions of the context
  kSessions = 32,
  /// a client takes a certificate for any name, when its chain is good
  kAnyName = 64,
};

#ifdef __APPLE__
typedef __SecTrust *Job;
#else
typedef void *Job;
#endif

struct Tls {
  Failure failure;
  uint64_t id;
  // the owner, and each isolate that borrowed it and did not give it back
  std::atomic<int> users;
  // the owner lent it at least once
  bool lent;
  // The next borrow must give this number, 0 for none. With LentLock().
  int64_t ticket;
  Tls *next_ticket;
  SSL *ssl;
  Context *context;
  Pipe *pipe;
  int32_t flags;
  // for a client: the name it wants, as in Kept
  uint8_t *name;
  size_t name_length;
  bool is_ip;  // `name` is the 4 or 16 bytes of an address
  int32_t port;
  // the handshake is done, and the certificate is checked
  bool ready;
  // the certificate itself is good, no one had to say so
  bool trusted;
  // of dox_tls_verdict: 1 good, -1 bad
  int8_t verdict;
  long verify_error;
  X509 *leaf;
  Job job;
  // memory of OPENSSL_malloc: it is cleared when it is freed
  char *log;
  size_t log_length;
};

static void KeyLog(const SSL *ssl, const char *line) {
  Tls *t = Of(ssl);
  if (t == nullptr || (t->flags & kKeyLog) == 0) return;
  size_t n = strlen(line);
  char *grown =
      static_cast<char *>(OPENSSL_realloc(t->log, t->log_length + n + 1));
  if (grown == nullptr) return;
  memcpy(grown + t->log_length, line, n);
  grown[t->log_length + n] = '\n';
  t->log = grown;
  t->log_length += n + 1;
}

/// Takes the lines for the key log file. The size; when they fit in
/// out[0, room) they are there, and gone here.
EXPORT int64_t dox_tls_key_log(Tls *t, uint8_t *out, int64_t room) {
  int64_t size = Give(t->log, t->log_length, out, room);
  if (size <= room) {
    OPENSSL_free(t->log);
    t->log = nullptr;
    t->log_length = 0;
  }
  return size;
}

/// BoringSSL calls it for each session. 1: it is ours now.
static int NewSession(SSL *ssl, SSL_SESSION *session) {
  Tls *t = Of(ssl);
  // A session skips the check of the certificate. So a certificate that only
  // the caller said is good gives no session.
  if (t == nullptr || (t->flags & kServer) != 0 ||
      (t->flags & kSessions) == 0 || !t->trusted ||
      !SSL_SESSION_is_resumable(session)) {
    return 0;
  }
  Keep(t->context, session, t->name, t->name_length, t->port);
  return 1;
}

/// Sessions of a server are only for the same context and the same rules for
/// the certificate of the client.
static bool SetSessionContext(SSL *ssl, const Context *c, int32_t flags) {
  uint8_t id[9];
  memcpy(id, &c->id, 8);
  id[8] = static_cast<uint8_t>(flags & (kRequest | kRequire));
  return SSL_set_session_id_context(ssl, id, sizeof(id)) == 1;
}

/// Changes to the context of the name that the client asks for.
static ssl_select_cert_result_t SelectName(const SSL_CLIENT_HELLO *hello) {
  Tls *t = Of(hello->ssl);
  const Context *c = t->context;
  if (c->named_count == 0) return ssl_select_cert_success;
  const char *name = SSL_get_servername(hello->ssl, TLSEXT_NAMETYPE_host_name);
  if (name == nullptr) return ssl_select_cert_success;
  const char *dot = strchr(name, '.');
  for (int wild = 0; wild < 2; wild++) {
    for (size_t i = 0; i < c->named_count; i++) {
      const Named &named = c->named[i];
      bool fits = wild == 0 ? OPENSSL_strcasecmp(named.name, name) == 0
                            : dot != nullptr && dot != name &&
                                  named.name[0] == '*' &&
                                  OPENSSL_strcasecmp(named.name + 1, dot) == 0;
      if (!fits) continue;
      if (SSL_set_SSL_CTX(hello->ssl, named.context->ctx) == nullptr ||
          !SetSessionContext(hello->ssl, named.context, t->flags)) {
        return ssl_select_cert_error;
      }
      return ssl_select_cert_success;
    }
  }
  return ssl_select_cert_success;
}

/// False when `root` is a root of Mozilla with a limit, and a name of `leaf`
/// is outside of it.
static bool MayUse(const Context *c, const X509 *root, const X509 *leaf) {
  for (size_t i = 0; c->bundled && i < kRootCount; i++) {
    if (kRoots[i].suffix == nullptr || Roots()[i] == nullptr) continue;
    if (X509_cmp(Roots()[i], root) != 0) continue;
    if (!NamesEndWith(leaf, kRoots[i].suffix)) return false;
  }
  return true;
}

/// The size of the RSA keys, and the limits of some roots of Mozilla.
static long CheckChain(const Context *c, const STACK_OF(X509) *chain) {
  size_t n = chain == nullptr ? 0 : sk_X509_num(chain);
  if (n == 0) return X509_V_ERR_UNSPECIFIED;
  for (size_t i = 0; c->strict && i < n; i++) {
    const EVP_PKEY *key = X509_get0_pubkey(sk_X509_value(chain, i));
    int bits = key == nullptr ? 0 : EVP_PKEY_bits(key);
    if (bits == 0 || (EVP_PKEY_id(key) == EVP_PKEY_RSA && bits < 2048)) {
      return X509_V_ERR_CERT_REJECTED;
    }
  }
  return MayUse(c, sk_X509_value(chain, n - 1), sk_X509_value(chain, 0))
             ? X509_V_OK
             : X509_V_ERR_PERMITTED_VIOLATION;
}

/// Checks the chain, the times, the use and the name: X509_V_OK, or why not.
static long CheckCertificate(Tls *t, STACK_OF(X509) *chain) {
  const Context *c = ContextOf(t->ssl);
  X509_STORE_CTX *check = X509_STORE_CTX_new();
  long error = X509_V_ERR_UNSPECIFIED;
  if (check != nullptr &&
      X509_STORE_CTX_init(check, SSL_CTX_get_cert_store(c->ctx),
                          sk_X509_value(chain, 0), chain) == 1 &&
      // the certificate is for the use of the other side
      X509_STORE_CTX_set_default(
          check, (t->flags & kServer) ? "ssl_client" : "ssl_server") == 1 &&
      X509_VERIFY_PARAM_set1(X509_STORE_CTX_get0_param(check),
                             SSL_get0_param(t->ssl)) == 1) {
    if (X509_verify_cert(check) == 1) {
      error = CheckChain(c, X509_STORE_CTX_get0_chain(check));
    } else {
      error = X509_STORE_CTX_get_error(check);
      if (error == X509_V_OK) error = X509_V_ERR_UNSPECIFIED;
    }
  }
  X509_STORE_CTX_free(check);
  ERR_clear_error();
  return error;
}

#ifdef __APPLE__

static SecCertificateRef ToSystem(const X509 *cert) {
  uint8_t *der = nullptr;
  int n = i2d_X509(cert, &der);
  if (n <= 0) return nullptr;
  CFDataRef data = CFDataCreate(nullptr, der, n);
  OPENSSL_free(der);
  if (data == nullptr) return nullptr;
  SecCertificateRef made = SecCertificateCreateWithData(nullptr, data);
  CFRelease(data);
  return made;
}

/// Adds `cert` to `list`. False when the system can not read it.
static bool AddTo(CFMutableArrayRef list, const X509 *cert) {
  SecCertificateRef made = cert == nullptr ? nullptr : ToSystem(cert);
  if (made == nullptr) return false;
  CFArrayAppendValue(list, made);  // it has its own reference
  CFRelease(made);
  return true;
}

/// The name that the certificate must have, as text also for an address: the
/// system takes only text, and the bytes of an address can be a DNS name.
static CFStringRef NameOf(const Tls *t) {
  if (t->name == nullptr || (t->flags & kAnyName) != 0) return nullptr;
  char text[INET6_ADDRSTRLEN];
  const void *bytes = t->name;
  size_t n = t->name_length;
  if (t->is_ip) {
    if (inet_ntop(n == 4 ? AF_INET : AF_INET6, t->name, text, sizeof(text)) ==
        nullptr) {
      return nullptr;
    }
    bytes = text;
    n = strlen(text);
  }
  return CFStringCreateWithBytes(nullptr, static_cast<const UInt8 *>(bytes),
                                 static_cast<CFIndex>(n),
                                 kCFStringEncodingUTF8, false);
}

/// The check that the system must do: nullptr when it can not be made.
static Job NewJob(Tls *t, const STACK_OF(X509) *chain) {
  CFMutableArrayRef certs =
      CFArrayCreateMutable(nullptr, 0, &kCFTypeArrayCallBacks);
  CFMutableArrayRef anchors =
      CFArrayCreateMutable(nullptr, 0, &kCFTypeArrayCallBacks);
  CFStringRef name = NameOf(t);
  bool server = (t->flags & kServer) != 0;
  // With no name, the policy checks none. For a client that must be its wish.
  bool ok = certs != nullptr && anchors != nullptr &&
            (server || name != nullptr || (t->flags & kAnyName) != 0);
  for (size_t i = 0; ok && i < sk_X509_num(chain); i++) {
    ok = AddTo(certs, sk_X509_value(chain, i));
  }
  STACK_OF(X509_OBJECT) *own = X509_STORE_get1_objects(
      SSL_CTX_get_cert_store(SSL_get_SSL_CTX(t->ssl)));
  ok = ok && own != nullptr;
  for (size_t i = 0; ok && i < sk_X509_OBJECT_num(own); i++) {
    const X509 *root = X509_OBJECT_get0_X509(sk_X509_OBJECT_value(own, i));
    // the system does not know the limit of a root
    if (root != nullptr && !MayUse(ContextOf(t->ssl), root, t->leaf)) continue;
    ok = AddTo(anchors, root);
  }
  sk_X509_OBJECT_pop_free(own, X509_OBJECT_free);
  SecPolicyRef policy = ok ? SecPolicyCreateSSL(!server, name) : nullptr;
  SecTrustRef trust = nullptr;
  ok = policy != nullptr &&
       SecTrustCreateWithCertificates(certs, policy, &trust) == errSecSuccess;
  // the certificates of the context, and those of the system
  ok = ok && SecTrustSetAnchorCertificates(trust, anchors) == errSecSuccess &&
       SecTrustSetAnchorCertificatesOnly(trust, false) == errSecSuccess;
  if (!ok && trust != nullptr) {
    CFRelease(trust);
    trust = nullptr;
  }
  if (policy != nullptr) CFRelease(policy);
  if (name != nullptr) CFRelease(name);
  if (anchors != nullptr) CFRelease(anchors);
  if (certs != nullptr) CFRelease(certs);
  return trust;
}

static void FreeJob(Job job) {
  if (job != nullptr) CFRelease(job);
}

/// Asks the system, and frees the job. It can wait for the network, so it is
/// for another thread than that of the connection. 0: the certificate is good,
/// else an X509_V_ERR number.
EXPORT int32_t dox_tls_evaluate(void *p) {
  Job job = static_cast<Job>(p);
  CFErrorRef error = nullptr;
  int32_t result = X509_V_OK;
  if (!SecTrustEvaluateWithError(job, &error)) {
    switch (error == nullptr ? 0 : CFErrorGetCode(error)) {
      case errSecHostNameMismatch:
        result = X509_V_ERR_HOSTNAME_MISMATCH;
        break;
      case errSecCertificateExpired:
        result = X509_V_ERR_CERT_HAS_EXPIRED;
        break;
      case errSecCertificateNotValidYet:
        result = X509_V_ERR_CERT_NOT_YET_VALID;
        break;
      case errSecCertificateRevoked:
        result = X509_V_ERR_CERT_REVOKED;
        break;
      default:
        result = X509_V_ERR_CERT_UNTRUSTED;
    }
  }
  if (error != nullptr) CFRelease(error);
  CFRelease(job);
  return result;
}

#else

static void FreeJob(Job) {}
EXPORT int32_t dox_tls_evaluate(void *) { return X509_V_ERR_UNSPECIFIED; }

#endif

/// BoringSSL calls it in the handshake when the other side has a certificate,
/// and again after an ssl_verify_retry. Not for a session from before.
static ssl_verify_result_t Verify(SSL *ssl, uint8_t *alert) {
  Tls *t = Of(ssl);
  if (t->verdict == 0) {
    // the server did not take the session, if there was one
    t->trusted = false;
    STACK_OF(X509) *chain = SSL_get_peer_full_cert_chain(ssl);
    X509 *leaf = chain == nullptr || sk_X509_num(chain) == 0
                     ? nullptr
                     : sk_X509_value(chain, 0);
    if (leaf == nullptr) return ssl_verify_invalid;
    X509_free(t->leaf);
    X509_up_ref(leaf);
    t->leaf = leaf;
#ifdef __APPLE__
    if (ContextOf(ssl)->system) {
      FreeJob(t->job);
      t->job = NewJob(t, chain);
      if (t->job != nullptr) return ssl_verify_retry;
      t->verify_error = X509_V_ERR_UNSPECIFIED;
    } else {
      t->verify_error = CheckCertificate(t, chain);
    }
#else
    t->verify_error = CheckCertificate(t, chain);
#endif
    if (t->verify_error == X509_V_OK) {
      t->trusted = true;
      return ssl_verify_ok;
    }
    if ((t->flags & kAskBad) != 0) return ssl_verify_retry;
  } else if (t->verdict > 0) {
    return ssl_verify_ok;
  }
  *alert = static_cast<uint8_t>(SSL_alert_from_verify_result(t->verify_error));
  return ssl_verify_invalid;
}

/// After kEvaluate: the job for dox_tls_evaluate, which frees it.
EXPORT void *dox_tls_job(Tls *t) {
  Job job = t->job;
  t->job = nullptr;
  return job;
}

/// After kAsk or kEvaluate: `error` is 0 when the certificate is good, else an
/// X509_V_ERR number. `accept`: the caller takes it with this error.
EXPORT void dox_tls_verdict(Tls *t, int32_t error, int32_t accept) {
  if (error != X509_V_OK) t->verify_error = error;
  t->trusted = error == X509_V_OK && t->verify_error == X509_V_OK;
  t->verdict = t->trusted || accept != 0 ? 1 : -1;
  if (t->verdict < 0 && t->verify_error == X509_V_OK) {
    t->verify_error = X509_V_ERR_APPLICATION_VERIFICATION;
  }
}

/// Why the certificate is bad, for the kAsk of the caller: an X509_V_ERR
/// number.
EXPORT int32_t dox_tls_verify_error(const Tls *t) {
  return static_cast<int32_t>(t->verify_error);
}

/// Frees `t` when no other isolate has it.
static void Drop(Tls *t) {
  if (--t->users > 0) return;
  SSL_free(t->ssl);
  X509_free(t->leaf);
  FreeJob(t->job);
  OPENSSL_free(t->log);
  ClearFailure(&t->failure);
  free(t->name);
  dox_tls_context_free(t->context);
  free(t);
}

// ---- connections that move to another isolate ----

/// For the list of tickets. Never freed: at the end of the process, isolates
/// still run after the destructors.
static std::mutex &LentLock() {
  static std::mutex *lock = new std::mutex();
  return *lock;
}

/// The connections with a ticket that no one used yet: only a few.
static Tls *first_ticket = nullptr;

/// Takes the connection with this ticket from the list, or nullptr.
static Tls *TakeTicket(int64_t ticket) {
  Tls **at = &first_ticket;
  while (*at != nullptr && (*at)->ticket != ticket) at = &(*at)->next_ticket;
  Tls *t = *at;
  if (t == nullptr) return nullptr;
  *at = t->next_ticket;
  t->ticket = 0;
  return t;
}

/// The owner lets one other isolate borrow `t`: the ticket for it. A ticket
/// from before is void. 0 when `p`, the pipe of the owner, has records that no
/// one took.
///
/// A ticket and not the address: one that comes too late, or two times, finds
/// nothing in the list. An address would be of freed memory.
EXPORT int64_t dox_tls_lend(Tls *t, const Pipe *p) {
  if (t->pipe == p && p->owner == t->id && p->out_end > 0) return 0;
  // the list of sessions has no lock
  t->flags &= ~kSessions;
  t->lent = true;
  std::lock_guard<std::mutex> lock(LentLock());
  if (t->ticket != 0) TakeTicket(t->ticket);
  int64_t ticket = static_cast<int64_t>(NewId());
  t->ticket = ticket;
  t->next_ticket = first_ticket;
  first_ticket = t;
  return ticket;
}

/// The connection of `ticket`, now on `pipe`, which counts as one more user of
/// it. nullptr: someone used the ticket, the owner freed the connection, or
/// there is no memory.
EXPORT Tls *dox_tls_borrow(int64_t ticket, Pipe *pipe) {
  if (pipe->loan_count == pipe->loan_room) {
    size_t room = pipe->loan_room == 0 ? 8 : pipe->loan_room * 2;
    void *grown = realloc(pipe->loans, room * sizeof(Tls *));
    if (grown == nullptr) return nullptr;
    pipe->loans = static_cast<Tls **>(grown);
    pipe->loan_room = room;
  }
  Tls *t;
  {
    std::lock_guard<std::mutex> lock(LentLock());
    t = TakeTicket(ticket);
    if (t == nullptr) return nullptr;
    // with the lock: the owner can free it at the same time
    t->users++;
  }
  // the pipe and not a finalizer of the Dart object: a kill right after this
  // call leaks nothing
  pipe->loans[pipe->loan_count++] = t;
  if (t->pipe != pipe) {
    BIO_up_ref(pipe->bio);
    // lets go of the old pipe, whose isolate can be gone
    SSL_set_bio(t->ssl, pipe->bio, pipe->bio);
    t->pipe = pipe;
  }
  return t;
}

/// The isolate of `p` does not use `t` any more.
EXPORT void dox_tls_give_back(Tls *t, Pipe *p) {
  for (size_t i = 0; i < p->loan_count; i++) {
    if (p->loans[i] != t) continue;
    p->loans[i] = p->loans[--p->loan_count];
    Drop(t);
    return;
  }
}

/// 1 when `t` is open and has nothing in it: no part of a record, no data to
/// read, and no records in the pipe that the caller must send.
EXPORT int32_t dox_tls_idle(const Tls *t) {
  const Pipe *p = t->pipe;
  return t->ready && t->failure.length == 0 && !SSL_in_init(t->ssl) &&
         SSL_get_shutdown(t->ssl) == 0 && !SSL_has_pending(t->ssl) &&
         (p->owner != t->id || p->out_end == 0);
}

/// For the owner, also the finalizer. An isolate that borrowed `p` can go on.
EXPORT void dox_tls_free(void *p) {
  Tls *t = static_cast<Tls *>(p);
  if (t->lent) {
    std::lock_guard<std::mutex> lock(LentLock());
    if (t->ticket != 0) TakeTicket(t->ticket);
  }
  Drop(t);
}

/// A name that can be in a ClientHello: a DNS name with no dot at the end.
static bool IsDnsName(const uint8_t *name, size_t n) {
  if (n == 0 || n > 253) return false;
  for (size_t i = 0; i < n; i++) {
    uint8_t c = name[i];
    bool ok = (c >= 'a' && c <= 'z') || (c >= '0' && c <= '9') || c == '-' ||
              c == '_' || (c == '.' && i > 0 && name[i - 1] != '.');
    if (!ok) return false;
  }
  return true;
}

/// The certificate of the server must be for `name`, and the server hears
/// which name the client wants.
static bool SetName(Tls *t, const uint8_t *name, int64_t n, bool is_ip) {
  if (is_ip ? n != 4 && n != 16 : n <= 0 || n > 1024) return false;
  t->is_ip = is_ip;
  size_t size = static_cast<size_t>(n);
  // a dot at the end is no part of the name in TLS (RFC 6066, 3)
  if (!is_ip && size > 1 && name[size - 1] == '.') size--;
  if (!is_ip && memchr(name, 0, size) != nullptr) return false;
  t->name = static_cast<uint8_t *>(calloc(size + 1, 1));
  if (t->name == nullptr) return false;
  t->name_length = size;
  for (size_t i = 0; i < size; i++) {
    bool upper = !is_ip && name[i] >= 'A' && name[i] <= 'Z';
    t->name[i] = upper ? static_cast<uint8_t>(name[i] + 32) : name[i];
  }
  if (t->context->strict && !is_ip && !IsDnsName(t->name, size)) return false;
  const char *text = reinterpret_cast<const char *>(t->name);
  if (t->flags & kAnyName) {
    // the server still hears the name
    return is_ip || !IsDnsName(t->name, size) ||
           SSL_set_tlsext_host_name(t->ssl, text) == 1;
  }
  X509_VERIFY_PARAM *param = SSL_get0_param(t->ssl);
  X509_VERIFY_PARAM_set_hostflags(
      param, t->context->strict ? X509_CHECK_FLAG_NEVER_CHECK_SUBJECT : 0);
  if (is_ip) return X509_VERIFY_PARAM_set1_ip(param, t->name, size) == 1;
  // Another name goes to no server, and no certificate is for it: the check
  // says so.
  return X509_VERIFY_PARAM_set1_host(param, text, size) == 1 &&
         (!IsDnsName(t->name, size) ||
          SSL_set_tlsext_host_name(t->ssl, text) == 1);
}

/// A connection on `pipe`. For a client, name[0, n) is the DNS name that the
/// certificate of the server must have, or with `is_ip` the 4 or 16 bytes of an
/// address; `port` is only for the sessions. nullptr when the name can not be
/// one, or with no memory. dox_tls_handshake starts it.
EXPORT Tls *dox_tls_new(Context *c, Pipe *pipe, int32_t flags,
                        const uint8_t *name, int64_t n, int32_t is_ip,
                        int32_t port) {
  Tls *t = static_cast<Tls *>(calloc(1, sizeof(Tls)));
  if (t == nullptr) return nullptr;
  t->id = NewId();
  t->users = 1;
  t->context = c;
  c->users++;
  t->pipe = pipe;
  t->flags = flags;
  // the bytes of an address can be a name too: they must not be mixed
  t->port = is_ip ? port | 1 << 16 : port;
  // A session skips the check. So one of a connection that took any name is
  // not for one that checks it.
  if (flags & kAnyName) t->port |= 1 << 17;
  t->ssl = SSL_new(c->ctx);
  bool ok = t->ssl != nullptr && SSL_set_app_data(t->ssl, t) == 1;
  if (ok) {
    // a certificate of the caller is trusted as it is, also when it did not
    // sign itself
    X509_VERIFY_PARAM_set_flags(
        SSL_get0_param(t->ssl),
        X509_V_FLAG_PARTIAL_CHAIN | X509_V_FLAG_TRUSTED_FIRST);
    if (flags & kServer) {
      int mode = SSL_VERIFY_NONE;
      if (flags & (kRequest | kRequire)) mode = SSL_VERIFY_PEER;
      if (flags & kRequire) mode |= SSL_VERIFY_FAIL_IF_NO_PEER_CERT;
      SSL_set_custom_verify(t->ssl, mode, Verify);
      SSL_set_accept_state(t->ssl);
      ok = SetSessionContext(t->ssl, c, flags);
    } else {
      SSL_set_custom_verify(t->ssl, SSL_VERIFY_PEER, Verify);
      SSL_set_connect_state(t->ssl);
      if (c->renegotiate) {
        SSL_set_renegotiate_mode(t->ssl, ssl_renegotiate_freely);
      }
      ok = SetName(t, name, n, is_ip != 0);
      SSL_SESSION *session =
          ok && (flags & kSessions)
              ? Take(c, t->name, t->name_length, t->port)
              : nullptr;
      if (session != nullptr) {
        // its certificate was good, see NewSession
        t->trusted = SSL_set_session(t->ssl, session) == 1;
        SSL_SESSION_free(session);
      }
    }
  }
  ERR_clear_error();
  if (!ok) {
    dox_tls_free(t);
    return nullptr;
  }
  BIO_up_ref(pipe->bio);
  SSL_set_bio(t->ssl, pipe->bio, pipe->bio);
  return t;
}

/// The protocols of one client, instead of those of its context.
EXPORT int32_t dox_tls_set_alpn(Tls *t, const uint8_t *list, int64_t n) {
  if (n < 0 || n > 0xffff || !IsAlpn(list, n)) return 0;
  // 0 is success
  bool ok = SSL_set_alpn_protos(t->ssl, list, static_cast<size_t>(n)) == 0;
  ERR_clear_error();
  return ok;
}

/// Why an SSL call gave `rc`.
static int Why(Tls *t, int rc) {
  int code = SSL_get_error(t->ssl, rc);
  if (code == SSL_ERROR_WANT_READ) return kWait;
  if (code == SSL_ERROR_ZERO_RETURN) return kClosed;
  if (code == SSL_ERROR_WANT_CERTIFICATE_VERIFY) {
    return t->job != nullptr ? kEvaluate : kAsk;
  }
  TakeErrors(&t->failure, t->verify_error);
  return kFailed;
}

/// Goes on with the handshake, with n bytes of records in the memory of
/// dox_tls_pipe_shake: 1 when it is done, else a result. Not for a leaf call:
/// a signature and a chain of certificates take their time.
EXPORT int64_t dox_tls_handshake(Tls *t, int64_t n) {
  Pipe *p = t->pipe;
  if (n < 0 || n > static_cast<int64_t>(sizeof(p->shake))) return kFailed;
  Begin(p, t->id, p->shake, n);
  int rc = SSL_do_handshake(t->ssl);
  int result = rc == 1 ? 1 : Why(t, rc);
  End(p);
  if (result == 1) t->ready = true;
  return result;
}

/// Reads at most n bytes of data into `out`, with the records
/// raw[from, to): the count, or a result. `used` of the pipe says how many
/// bytes of the records it took. While `more` of the pipe is not 0, the next
/// call gives more with no new record.
EXPORT int64_t dox_tls_read(Tls *t, const uint8_t *raw, int64_t raw_size,
                            int64_t from, int64_t to, uint8_t *out,
                            int64_t n) {
  if (!t->ready || from < 0 || to < from || raw_size < to || n < 0) {
    return kFailed;
  }
  Pipe *p = t->pipe;
  Begin(p, t->id, raw + from, to - from);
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
  // an end or an error comes again at the next call
  p->more = got == n ? SSL_pending(t->ssl) > 0 || p->used < p->in_end
                     : got > 0 && result != kWait;
  End(p);
  if (got > 0) return got;
  // only the handshake asks
  return result == kAsk || result == kEvaluate ? kFailed : result;
}

/// Encrypts data[0, n) into the pipe: n, kFailed, or kWait while the server
/// makes a new handshake (then it took nothing).
EXPORT int64_t dox_tls_write(Tls *t, const uint8_t *data, int64_t n) {
  if (!t->ready || n < 0) return kFailed;
  Own(t->pipe, t->id);
  int64_t done = 0;
  while (done < n) {
    int64_t left = n - done;
    int rc = SSL_write(t->ssl, data + done,
                       left < 1 << 30 ? static_cast<int>(left) : 1 << 30);
    if (rc <= 0) {
      int result = Why(t, rc);
      return result == kWait && done == 0 ? kWait : kFailed;
    }
    done += rc;
  }
  return done;
}

/// Puts a close_notify into the pipe: the other side then knows that it has
/// all the data.
EXPORT void dox_tls_shutdown(Tls *t) {
  if (!t->ready || (SSL_get_shutdown(t->ssl) & SSL_SENT_SHUTDOWN)) return;
  Own(t->pipe, t->id);
  SSL_shutdown(t->ssl);
  ERR_clear_error();
}

/// For the handshake of a server that sent `flights` flights: 1 while a step
/// to come can still do costly crypto. TLS 1.3 is cheap after the flight that
/// answers the last ClientHello (the second one after a HelloRetryRequest).
/// TLS 1.2 stays costly to the end: a static RSA key exchange decrypts in the
/// second step.
EXPORT int32_t dox_tls_costly(const Tls *t, int32_t flights) {
  if (flights == 0 || SSL_version(t->ssl) != TLS1_3_VERSION) return 1;
  return flights < (SSL_used_hello_retry_request(t->ssl) ? 2 : 1);
}

/// 1 when the handshake was a short one, with a session.
EXPORT int32_t dox_tls_resumed(const Tls *t) {
  return SSL_session_reused(t->ssl);
}

/// The version of TLS: 0x0303 is 1.2, 0x0304 is 1.3.
EXPORT int32_t dox_tls_protocol(const Tls *t) { return SSL_version(t->ssl); }

/// The protocol of ALPN: its size, 0 for none, and its bytes when they fit.
EXPORT int64_t dox_tls_alpn(const Tls *t, uint8_t *out, int64_t room) {
  const uint8_t *protocol;
  unsigned length;
  SSL_get0_alpn_selected(t->ssl, &protocol, &length);
  return Give(protocol, length, out, room);
}

/// The certificate of the other side, for `X509Certificate` in Dart: its size,
/// 0 for none, and when it fits: the start and the end in seconds since 1970
/// (int64), the sizes of the subject, the issuer and the DER (int64), the
/// SHA-1 (20 bytes), the subject, the issuer, the DER.
EXPORT int64_t dox_tls_certificate(const Tls *t, uint8_t *out, int64_t room) {
  X509 *cert = SSL_get_peer_certificate(t->ssl);
  if (cert == nullptr) {
    if (t->leaf == nullptr) return 0;
    cert = t->leaf;
    X509_up_ref(cert);
  }
  char *subject = X509_NAME_oneline(X509_get_subject_name(cert), nullptr, 0);
  char *issuer = X509_NAME_oneline(X509_get_issuer_name(cert), nullptr, 0);
  uint8_t *der = nullptr;
  int der_size = i2d_X509(cert, &der);
  uint8_t sha1[EVP_MAX_MD_SIZE];
  unsigned sha1_size = 0;
  int64_t head[5] = {0, 0, 0, 0, 0};
  int64_t size = 0;
  if (subject != nullptr && issuer != nullptr && der_size > 0 &&
      X509_digest(cert, EVP_sha1(), sha1, &sha1_size) == 1 &&
      sha1_size == 20 &&
      ASN1_TIME_to_posix(X509_get0_notBefore(cert), &head[0]) == 1 &&
      ASN1_TIME_to_posix(X509_get0_notAfter(cert), &head[1]) == 1) {
    head[2] = static_cast<int64_t>(strlen(subject));
    head[3] = static_cast<int64_t>(strlen(issuer));
    head[4] = der_size;
    size = static_cast<int64_t>(sizeof(head)) + 20 + head[2] + head[3] +
           head[4];
    if (size <= room) {
      memcpy(out, head, sizeof(head));
      out += sizeof(head);
      memcpy(out, sha1, 20);
      out += 20;
      memcpy(out, subject, static_cast<size_t>(head[2]));
      out += head[2];
      memcpy(out, issuer, static_cast<size_t>(head[3]));
      out += head[3];
      memcpy(out, der, static_cast<size_t>(head[4]));
    }
  }
  OPENSSL_free(subject);
  OPENSSL_free(issuer);
  OPENSSL_free(der);
  X509_free(cert);
  ERR_clear_error();
  return size;
}

// ---- RSA ----

/// The key of a PEM text: `PUBLIC KEY`, or `RSA PUBLIC KEY`. nullptr for none.
static EVP_PKEY *PublicKey(const uint8_t *pem, int64_t n) {
  BIO *bio = BIO_new_mem_buf(pem, static_cast<ossl_ssize_t>(n));
  if (bio == nullptr) return nullptr;
  EVP_PKEY *key = PEM_read_bio_PUBKEY(bio, nullptr, nullptr, nullptr);
  BIO_free(bio);
  if (key != nullptr) return key;
  bio = BIO_new_mem_buf(pem, static_cast<ossl_ssize_t>(n));
  if (bio == nullptr) return nullptr;
  RSA *rsa = PEM_read_bio_RSAPublicKey(bio, nullptr, nullptr, nullptr);
  BIO_free(bio);
  if (rsa == nullptr) return nullptr;
  key = EVP_PKEY_new();
  if (key != nullptr && !EVP_PKEY_set1_RSA(key, rsa)) {
    EVP_PKEY_free(key);
    key = nullptr;
  }
  RSA_free(rsa);
  return key;
}

/// Encrypts data[0, size) with the key of pem[0, n), with OAEP and SHA-1
/// (`hash` 1) or SHA-256 (256), into out[0, room). The size, or -1: no public
/// key that BoringSSL takes, -2: not an RSA key, -3: too much data (`most` is the limit of the key,
/// less than 0 when it is too small for this hash), -4: another failure.
EXPORT int64_t dox_tls_rsa_encrypt(const uint8_t *pem, int64_t n,
                                   const uint8_t *data, int64_t size,
                                   int32_t hash, uint8_t *out, int64_t room,
                                   int64_t *most) {
  EVP_PKEY *key = PublicKey(pem, n);
  int64_t result = -1;
  if (key != nullptr) {
    const EVP_MD *md = hash == 256 ? EVP_sha256() : EVP_sha1();
    size_t length = static_cast<size_t>(room);
    most[0] = static_cast<int64_t>(EVP_PKEY_size(key)) -
              2 * static_cast<int64_t>(EVP_MD_size(md)) - 2;
    if (EVP_PKEY_id(key) != EVP_PKEY_RSA) {
      result = -2;
    } else if (size > most[0]) {
      result = -3;
    } else {
      EVP_PKEY_CTX *ctx = EVP_PKEY_CTX_new(key, nullptr);
      // the hash of the mask (MGF1) is the same one
      bool ok = ctx != nullptr && EVP_PKEY_encrypt_init(ctx) == 1 &&
                EVP_PKEY_CTX_set_rsa_padding(ctx, RSA_PKCS1_OAEP_PADDING) == 1 &&
                EVP_PKEY_CTX_set_rsa_oaep_md(ctx, md) == 1 &&
                EVP_PKEY_CTX_set_rsa_mgf1_md(ctx, md) == 1 &&
                EVP_PKEY_encrypt(ctx, out, &length, data,
                                 static_cast<size_t>(size)) == 1;
      EVP_PKEY_CTX_free(ctx);
      result = ok ? static_cast<int64_t>(length) : -4;
    }
    EVP_PKEY_free(key);
  }
  ERR_clear_error();
  return result;
}
