import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart' show Ed25519, SimpleKeyPair;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:rucio_flutter/models/app_release.dart';
import 'package:rucio_flutter/services/app_update_service.dart';
import 'package:rucio_flutter/services/windows_update_service.dart';

class _Source implements UpdateSource {
  Uint8List? bytes;

  @override
  Future<Uint8List?> manifest(String userId) async => bytes;

  @override
  Future<String> downloadUrl(String userId, String path) =>
      throw UnimplementedError();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const installed = AppInstallation(version: '1.0.5', buildNumber: 6);
  final signer = Ed25519();
  late SimpleKeyPair key;
  late WindowsUpdateService service;
  late _Source source;
  late Directory root;

  setUpAll(() async {
    key = await signer.newKeyPair();
  });

  setUp(() async {
    root = await Directory.systemTemp.createTemp('rucio-test-');
    source = _Source();
    service = WindowsUpdateService(
      source: source,
      publicKey: base64Encode((await key.extractPublicKey()).bytes),
    );
  });

  tearDown(() async {
    await root.delete(recursive: true);
  });

  Future<void> sign({
    Map<String, dynamic> overrides = const {},
    bool tamper = false,
  }) async {
    final payload = utf8.encode(
      jsonEncode({
        'schema': 1,
        'packageId': 'com.rucio.rucio_flutter',
        'version': '1.0.6',
        'buildNumber': 7,
        'notes': 'Actualización de prueba',
        'platform': 'windows-x64',
        'path': 'windows/7/rucio-x64.zip',
        'bytes': 128,
        'sha256': 'a' * 64,
        ...overrides,
      }),
    );
    final signature = await signer.sign(payload, keyPair: key);
    if (tamper) payload[5] ^= 1;
    source.bytes = utf8.encode(
      jsonEncode({
        'payload': base64Encode(payload),
        'signature': base64Encode(signature.bytes),
      }),
    );
  }

  test('only advertises newer signed Windows releases', () async {
    expect(await service.check('user', installed), isNull);
    await sign();
    final release = await service.check('user', installed);
    expect(release?.path, 'windows/7/rucio-x64.zip');
    for (final build in [7, 8]) {
      expect(
        await service.check(
          'user',
          AppInstallation(version: '1.0.6', buildNumber: build),
        ),
        isNull,
      );
    }
    await sign(tamper: true);
    await expectLater(
      service.check('user', installed),
      throwsA(isA<UpdateException>()),
    );
  });

  test('rejects incompatible, unsafe or oversized signed metadata', () async {
    for (final override in [
      {'platform': 'android'},
      {'packageId': 'another'},
      {'path': 'windows/6/rucio-x64.zip'},
      {'bytes': 52428801},
      {'sha256': 'invalid'},
    ]) {
      await sign(overrides: override);
      await expectLater(
        service.check('user', installed),
        throwsFormatException,
      );
    }
  });

  Future<(File, AppRelease)> package({
    String? extra,
    bool incomplete = false,
  }) async {
    final archive = Archive();
    for (final name in [
      'rucio_flutter.exe',
      'flutter_windows.dll',
      'data/app.so',
      'data/icudtl.dat',
      if (!incomplete) 'data/flutter_assets/AssetManifest.bin',
      ?extra,
    ]) {
      archive.addFile(ArchiveFile.string(name, 'fixture'));
    }
    final bytes = ZipEncoder().encode(archive);
    final file = await File('${root.path}/archive.zip').writeAsBytes(bytes);
    await sign(
      overrides: {
        'bytes': bytes.length,
        'sha256': sha256.convert(bytes).toString(),
      },
    );
    return (file, (await service.check('user', installed))!);
  }

  test(
    'stages the full app separately and rechecks the ZIP before installation',
    () async {
      final (file, release) = await package();
      final target = unpackWindowsRelease(file, release, root);
      expect(File('${target.path}/data/app.so').readAsStringSync(), 'fixture');
      expect(target.parent.path, root.path);
      await file.writeAsBytes(List.filled(release.bytes, 0));
      expect(
        () => unpackWindowsRelease(file, release, root),
        throwsA(isA<UpdateException>()),
      );
    },
  );

  test('does not extract unsafe or incomplete packages', () async {
    for (final name in [
      '../bad',
      r'..\bad',
      'C:/bad',
      '/bad',
      'foo:bar',
      'DATA/APP.SO',
      null,
    ]) {
      final (file, release) = await package(
        extra: name,
        incomplete: name == null,
      );
      expect(
        () => unpackWindowsRelease(file, release, root),
        throwsA(isA<UpdateException>()),
      );
      expect(root.listSync().whereType<Directory>(), isEmpty);
    }
  });
}
