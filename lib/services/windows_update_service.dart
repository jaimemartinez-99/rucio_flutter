import 'dart:convert';
import 'dart:ffi' show Abi;
import 'dart:io';
import 'dart:isolate';
import 'dart:ui';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:cryptography/cryptography.dart'
    show Ed25519, KeyPairType, Signature, SimplePublicKey;
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import '../config/windows_update_key.dart';
import '../models/app_release.dart';
import 'app_update_service.dart';

class WindowsUpdateService extends AppUpdateService {
  WindowsUpdateService({
    required super.source,
    super.dio,
    Future<Directory> Function()? directory,
    this.publicKey = windowsUpdateKey,
    this.channel = const MethodChannel('com.rucio/updates'),
  }) : super(directory: directory ?? getApplicationSupportDirectory);

  final String publicKey;
  final MethodChannel channel;

  @override
  String get extension => 'zip';

  @override
  bool get isWindows => true;

  @override
  Future<AppInstallation> installation() async {
    if (Abi.current() != Abi.windowsX64) {
      throw const UpdateException('Las actualizaciones requieren Windows x64.');
    }
    final version = await channel.invokeMethod<String>('version');
    final parts = version!.split('+');
    return AppInstallation(
      version: parts.first,
      buildNumber: int.parse(parts.last),
    );
  }

  @override
  Future<AppRelease?> check(String userId, AppInstallation installed) async {
    final bytes = await source
        .manifest(userId)
        .timeout(const Duration(seconds: 20));
    if (bytes == null) return null;
    if (bytes.length > 100000) throw const FormatException();
    final envelope = jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>;
    final payload = base64Decode(envelope['payload'] as String);
    final signature = Signature(
      base64Decode(envelope['signature'] as String),
      publicKey: SimplePublicKey(
        base64Decode(publicKey),
        type: KeyPairType.ed25519,
      ),
    );
    if (signature.bytes.length != 64 ||
        !await Ed25519().verify(payload, signature: signature)) {
      throw const UpdateException(
        'La firma de la actualización de Windows no es válida.',
      );
    }
    final json = jsonDecode(utf8.decode(payload)) as Map<String, dynamic>;
    final build = json['buildNumber'];
    final version = json['version'];
    final notes = json['notes'];
    final size = json['bytes'];
    final hash = json['sha256'];
    if (json['schema'] != 1 ||
        json['packageId'] != 'com.rucio.rucio_flutter' ||
        json['platform'] != 'windows-x64' ||
        build is! int ||
        build < 1 ||
        build > 65535 ||
        version is! String ||
        !RegExp(r'^\d+\.\d+\.\d+$').hasMatch(version) ||
        notes is! String ||
        notes.length > 10000 ||
        json['path'] != 'windows/$build/rucio-x64.zip' ||
        size is! int ||
        size <= 0 ||
        size > 50 * 1024 * 1024 ||
        hash is! String ||
        !RegExp(r'^[a-f0-9]{64}$').hasMatch(hash)) {
      throw const FormatException('Paquete de Windows incompatible.');
    }
    if (build <= installed.buildNumber) return null;
    return AppRelease(
      version: version,
      buildNumber: build,
      notes: notes,
      path: json['path'] as String,
      bytes: size,
      sha256: hash,
    );
  }

  @override
  Future<void> install(File file, AppRelease release) async {
    final installed = await installation();
    if (release.buildNumber <= installed.buildNumber) {
      throw const UpdateException('Esta versión ya está instalada.');
    }
    final root = Directory(
      '${Platform.environment['LOCALAPPDATA']!}/Programs/Rucio',
    );
    await root.create(recursive: true);
    final target = await Isolate.run(
      () => unpackWindowsRelease(file, release, root),
    );
    final executable = File('${target.path}/rucio_flutter.exe');
    final child = await Process.start(
      executable.path,
      ['--rucio-update'],
      workingDirectory: target.path,
      mode: ProcessStartMode.detached,
    );
    final ready = File('${target.path}/.ready-${child.pid}');
    for (var i = 0; i < 150; i++) {
      await Future<void>.delayed(const Duration(milliseconds: 200));
      if (await ready.exists()) {
        final version = await ready.readAsString();
        await ready.delete();
        if (version != '${release.version}+${release.buildNumber}') break;
        await channel.invokeMethod<void>(
          'shortcut',
          target.uri.pathSegments.where((x) => x.isNotEmpty).last,
        );
        await ServicesBinding.instance.exitApplication(AppExitType.required);
        return;
      }
    }
    throw const UpdateException(
      'La nueva versión no confirmó el inicio. Se conserva la instalación anterior.',
    );
  }

  static Future<void> confirmStartup() async {
    const channel = MethodChannel('com.rucio/updates');
    final version = await channel.invokeMethod<String>('version');
    final directory = File(Platform.resolvedExecutable).parent;
    final ready = File('${directory.path}/.ready-$pid');
    final pending = await File(
      '${ready.path}.tmp',
    ).writeAsString(version!, flush: true);
    await pending.rename(ready.path);
  }
}

Directory unpackWindowsRelease(File file, AppRelease release, Directory root) {
  if (file.lengthSync() != release.bytes) {
    throw const UpdateException('Tamaño de descarga incorrecto.');
  }
  final bytes = file.readAsBytesSync();
  if (sha256.convert(bytes).toString() != release.sha256) {
    throw const UpdateException(
      'La descarga ha cambiado. Vuelve a descargarla.',
    );
  }
  final archive = ZipDecoder().decodeBytes(bytes);
  final names = <String>{};
  var total = 0;
  for (final entry in archive) {
    total += entry.size;
    if (total > 200 * 1024 * 1024 ||
        !entry.isFile ||
        entry.isSymbolicLink ||
        !names.add(entry.name.toLowerCase()) ||
        entry.name
            .split('/')
            .any(
              (part) =>
                  !RegExp(r'^[a-zA-Z0-9_][a-zA-Z0-9_.-]*$').hasMatch(part) ||
                  part.endsWith('.'),
            )) {
      throw const UpdateException('Contenido del paquete no válido.');
    }
  }
  if (!names.containsAll({
    'rucio_flutter.exe',
    'flutter_windows.dll',
    'data/app.so',
    'data/icudtl.dat',
    'data/flutter_assets/assetmanifest.bin',
  })) {
    throw const UpdateException('El paquete de Windows está incompleto.');
  }
  final target = root.createTempSync('Rucio-${release.buildNumber}-');
  try {
    for (final entry in archive) {
      final destination = File('${target.path}/${entry.name}');
      destination.parent.createSync(recursive: true);
      destination.writeAsBytesSync(entry.content);
    }
    return target;
  } catch (_) {
    if (target.parent.resolveSymbolicLinksSync() ==
        root.resolveSymbolicLinksSync()) {
      target.deleteSync(recursive: true);
    }
    rethrow;
  }
}
