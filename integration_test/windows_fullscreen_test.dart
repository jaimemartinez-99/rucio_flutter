import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'Windows fills the monitor and restores the original client area',
    (tester) async {
      const channel = MethodChannel('com.rucio/window');
      await tester.pumpWidget(const MaterialApp(home: Scaffold()));
      final view = WidgetsBinding.instance.platformDispatcher.views.first;
      final original = view.physicalSize;
      Future<void> resize(bool enabled) async {
        await channel.invokeMethod<void>('setFullscreen', enabled);
        await tester.pumpAndSettle(const Duration(milliseconds: 150));
      }

      try {
        await resize(true);
        expect(view.physicalSize, view.display.size);
        await resize(true);
        expect(view.physicalSize, view.display.size);
      } finally {
        await resize(false);
      }
      expect(view.physicalSize, original);
    },
    skip: !Platform.isWindows,
  );
}
