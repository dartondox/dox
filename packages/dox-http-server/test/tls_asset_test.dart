// needs libdox_tls (tool/build_tls.sh): the check that the SSL names come
// from the code asset and not from the BoringSSL of the Dart VM (issue 661)
@TestOn('linux || mac-os')
library;

import 'dart:ffi';

import 'package:dox_http_server/src/tls.dart';
import 'package:test/test.dart';

const String _asset = 'package:dox_http_server/src/tls.dart';

@Native<Pointer<Void> Function(Pointer<Void>)>(
  symbol: 'SSL_CTX_new',
  assetId: _asset,
)
external Pointer<Void> _ctxNew(Pointer<Void> method);

@Native<Pointer<Void> Function(Int)>(
  symbol: 'libdeflate_alloc_compressor',
  assetId: _asset,
)
external Pointer<Void> _deflate(int level);

Pointer<Void> _ssl() =>
    Native.addressOf<NativeFunction<Pointer<Void> Function(Pointer<Void>)>>(
      _ctxNew,
    ).cast<Void>();

Pointer<Void> _marker() =>
    Native.addressOf<NativeFunction<Pointer<Void> Function(Int)>>(_deflate)
        .cast<Void>();

void main() {
  test('the bundled library is taken', () {
    // macOS: DynamicLibrary.process() finds the SSL_CTX_new of libdox_tls
    // too, which the old check took for "no asset"
    expect(Tls.bundled(), isTrue);
    expect(Tls.sameImage(_ssl(), _marker()), isTrue);
  });

  test('no libdeflate of the asset: no library', () {
    expect(Tls.sameImage(_ssl(), null), isFalse);
  });

  test('SSL names of another image: no library', () {
    // as with no asset: SSL_CTX_new of the Dart VM, not of libdox_tls
    DynamicLibrary process = DynamicLibrary.process();
    Pointer<Void> other = process.lookup<Void>('malloc');
    expect(Tls.sameImage(other, _marker()), isFalse);
    if (process.providesSymbol('SSL_CTX_new')) {
      Pointer<Void> vm = process.lookup<Void>('SSL_CTX_new');
      // Linux: the VM's own BoringSSL. macOS: maybe libdox_tls itself.
      if (vm != _ssl()) expect(Tls.sameImage(vm, _marker()), isFalse);
    }
  });

  test('an address in no image: no library', () {
    expect(Tls.sameImage(Pointer<Void>.fromAddress(16), _marker()), isFalse);
  });
}
