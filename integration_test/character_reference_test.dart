import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:rucio_flutter/services/reader_content_loader.dart';
import 'package:rucio_flutter/services/reader_webview.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'desktop_audio_test.dart' show fixtureEpub;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'Real EPUB maps a validated quote across inline markup and navigates to it',
    (tester) async {
      final dir = await Directory.systemTemp.createTemp('rucio_character_');
      final file = await File('${dir.path}/test.epub').writeAsBytes(
        fixtureEpub(
          body: '<p>Luz se <em>mudó</em> a Madrid.</p><p>El secreto</p>',
        ),
      );
      final client = SupabaseClient('https://fixture.example', 'fixture');
      final content = await ReaderContentLoader(
        client: client,
        database: client,
      ).loadCachedEpub(file.path);
      final web = ReaderWebView.create();
      Future<String> call(
        String channel,
        Future<void> Function() invoke,
      ) async {
        final reply = web.messages.firstWhere((e) => e.channel == channel);
        await invoke();
        return (await tester.runAsync(
          () => reply.timeout(const Duration(seconds: 20)),
        ))!.message;
      }

      try {
        await web.initialize();
        await tester.pumpWidget(
          MaterialApp(home: Scaffold(body: web.buildView())),
        );
        await tester.pumpAndSettle();
        await call('ReaderReady', () => web.loadHtml(content.html));
        final cutoff = await call(
          'Probe',
          () => web.runJavaScript('''
    (async function(){
      const section=book.spine.get(0);
      await section.load(book.load.bind(book));
      const range=section.document.createRange();
      range.setStart(section.document.querySelectorAll("p")[1].firstChild,0);
      range.collapse(true);
      postToFlutter("Probe",section.cfiFromRange(range));
    })()
    '''),
        );
        final prefix = jsonDecode(
          await call(
            'ClaudeContext',
            () => web.runJavaScript(
              'requestClaudeContext(1,${jsonEncode(cutoff)})',
            ),
          ),
        );
        expect(
          prefix['context']['sections'][0]['text'],
          'Luz se mudó a Madrid.',
        );
        final complete = jsonDecode(
          await call(
            'ClaudeContext',
            () => web.runJavaScript(
              'requestClaudeContext(3,${jsonEncode(cutoff)},null,true)',
            ),
          ),
        );
        expect(complete['context']['percentage'], 100);
        expect(
          complete['context']['sections'][0]['text'],
          endsWith('El secreto'),
        );
        final chapters = jsonDecode(
          await call(
            'ClaudeContext',
            () =>
                web.runJavaScript('requestClaudeContext(5,null,null,false,{})'),
          ),
        );
        expect(chapters['context']['labels'], ['Capítulo de prueba']);
        final summary = jsonDecode(
          await call(
            'ClaudeContext',
            () => web.runJavaScript(
              'requestClaudeContext(6,null,null,false,{range:{first:0,last:0}})',
            ),
          ),
        );
        expect(
          summary['context']['sections'][0]['text'],
          'Luz se mudó a Madrid.\n\nEl secreto',
        );
        final refs = jsonEncode([
          {'section': 0, 'offset': 4, 'quote': 'se mudó a Madrid'},
        ]);
        final evidence = jsonDecode(
          await call(
            'ClaudeContext',
            () => web.runJavaScript(
              'requestClaudeContext(2,${jsonEncode(cutoff)},$refs)',
            ),
          ),
        );
        final cached = jsonDecode(
          await call(
            'ClaudeContext',
            () => web.runJavaScript(
              'requestClaudeContext(4,${jsonEncode(cutoff)},$refs)',
            ),
          ),
        );
        expect(cached['context']['ranges'], evidence['context']['ranges']);
        final cfi = jsonEncode(cached['context']['ranges'][0]);
        final actual = await call(
          'Probe',
          () => web.runJavaScript('''
     (async function(){
       await displayAfterLayout($cfi);
       const range=await book.getRange($cfi);
       postToFlutter("Probe",range.toString());
     })()
    '''),
        );
        expect(actual, 'se mudó a Madrid');
      } finally {
        await tester.pumpWidget(const SizedBox());
        await web.dispose();
        await content.dispose();
        await client.dispose();
        await file.delete();
        await dir.delete();
      }
    },
    skip: !Platform.isWindows && !Platform.isAndroid,
  );
}
