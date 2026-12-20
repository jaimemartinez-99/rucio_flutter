import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';

import '../models/app_release.dart';
import 'app_update_service.dart';

export 'app_update_service.dart';

class AndroidUpdateService extends AppUpdateService {
  AndroidUpdateService({
    required super.source,
    super.dio,
    MethodChannel? channel,
    super.directory,
  }) : _channel = channel ?? const MethodChannel('com.rucio/updates');

  final MethodChannel _channel;

  @override
  String get extension => 'apk';

  @override
  Future<AndroidInstallation> installation() async =>
      AndroidInstallation.fromJson(
        Map<String, dynamic>.from(
          await _channel.invokeMethod<Map>('info') ?? {},
        ),
      );

  @override
  Future<AppRelease?> check(
    String userId,
    AndroidInstallation installed,
  ) async {
    final bytes = await source
        .manifest(userId)
        .timeout(const Duration(seconds: 20));
    if (bytes == null || bytes.length > 100000) throw const FormatException();
    final release = AppRelease.fromJson(
      jsonDecode(utf8.decode(bytes)) as Map<String, dynamic>,
      installed,
    );
    return release.buildNumber > installed.buildNumber ? release : null;
  }

  @override
  Future<void> verify(File file, AppRelease release) async {
    await super.verify(file, release);
    await _channel.invokeMethod<void>('verify', {
      'path': file.path,
      'buildNumber': release.buildNumber,
    });
  }

  @override
  Future<bool> canInstall() async =>
      await _channel.invokeMethod<bool>('canInstall') ?? false;
  @override
  Future<void> requestPermission() => _channel.invokeMethod<void>('permission');
  @override
  Future<void> install(File file, AppRelease release) async {
    await verify(file, release);
    await _channel.invokeMethod<void>('install', {
      'path': file.path,
      'buildNumber': release.buildNumber,
    });
  }
}
