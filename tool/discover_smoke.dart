import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:rucio_flutter/config/supabase_config.dart';
import 'package:rucio_flutter/services/discovery_service.dart';
import 'package:rucio_flutter/services/reader_content_loader.dart';
import 'package:rucio_flutter/services/reader_webview.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final output = File('discover-smoke.log');
  void report(String text) =>
      output.writeAsStringSync('$text\n', mode: FileMode.append, flush: true);
  report('start');
  try {
    await Supabase.initialize(
      url: SupabaseConfig.url,
      publishableKey: SupabaseConfig.anonKey,
    );
    final client = Supabase.instance.client;
    if (client.auth.currentSession == null) throw StateError('session');
    if (client.auth.currentSession!.isExpired) {
      await client.auth.refreshSession();
    }
    report('session ok');
    final service = DiscoveryService(client);
    try {
      final hits = await service.search(Catalog.anna, 'Quijote', true);
      report('anna ${hits.length}');
    } on ArchiveAccessDenied {
      report('anna access denied');
    } on FunctionException catch (e) {
      report('anna ${e.status} ${e.details?['error']}');
    }
    final hits = await service.search(Catalog.gutenberg, 'Quijote', true);
    report('gutenberg ${hits.length}');
    final target = hits.firstWhere((h) => h.id == '2000');
    if (!const bool.fromEnvironment('IMPORT_QUIJOTE')) exit(0);
    final first = await service.importGutenberg(target.id);
    report('import ok duplicate=${first.duplicate}');
    final second = await service.importGutenberg(target.id);
    if (second.id != first.id || !second.duplicate) {
      throw StateError('duplicate');
    }
    report('dedup ok');
    final row = await client
        .schema('rucio')
        .from('books')
        .select('cover_url')
        .eq('user_id', client.auth.currentUser!.id)
        .eq('id', first.id)
        .single();
    report('cover=${row['cover_url'] != null}');
    final content = await ReaderContentLoader(
      client: client,
      database: SupabaseClient(
        SupabaseConfig.url,
        SupabaseConfig.anonKey,
        postgrestOptions: const PostgrestClientOptions(schema: 'rucio'),
        accessToken: () async => client.auth.currentSession?.accessToken,
      ),
    ).load(first.id);
    report('download ${content.book?.fileSize}');
    final view = ReaderWebView.create();
    await view.initialize();
    final ready = Completer<void>();
    view.messages.listen((event) {
      if (event.channel == 'ReaderReady' && !ready.isCompleted) {
        ready.complete();
      }
      if (event.channel == 'ReaderError' && !ready.isCompleted) {
        ready.completeError(StateError('reader'));
      }
    });
    runApp(MaterialApp(home: Scaffold(body: view.buildView())));
    await WidgetsBinding.instance.endOfFrame;
    await view.loadHtml(content.html);
    await ready.future.timeout(const Duration(seconds: 30));
    report('WebView2 ready');
    await content.dispose();
    exit(0);
  } on FunctionException catch (e) {
    report(
      'function ${e.status} ${e.details is Map ? e.details['error'] : 'error'}',
    );
  } catch (e) {
    report('failed ${e.runtimeType}');
  }
  exit(1);
}
