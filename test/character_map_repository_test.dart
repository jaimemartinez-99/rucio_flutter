import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:rucio_flutter/models/character_map.dart';
import 'package:rucio_flutter/services/character_map_repository.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

void main() {
  final parts = List.generate(18, (i) => 'Texto del bloque ${i + 1}. ');
  final prefix = parts.join();
  final blocks = <CharacterBlock>[];
  var cursor = 0;
  for (final text in parts) {
    final end = cursor + text.length;
    blocks.add(
      CharacterBlock(cursor, end, CharacterBlock.fingerprint(text), [
        CharacterEntry({'at': end}),
      ], {}),
    );
    cursor = end;
  }
  final versions = [
    for (final i in [3, 9, 17])
      CharacterVersion(
        blocks[i].end,
        'Mapa ${i + 1}',
        false,
        {},
        DateTime.utc(2026),
      ),
  ];
  test(
    'Supabase reads blocks and versions from the beginning with a scoped ascending query',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      final requests = <Uri>[];
      server.listen((request) async {
        requests.add(request.uri);
        final table = request.uri.pathSegments.last;
        final rows = switch (table) {
          'character_blocks' => blocks.map((b) => b.toJson()).toList(),
          'character_versions' => versions.map((v) => v.toJson()).toList(),
          _ => <Json>[],
        };
        final descending =
            request.uri.queryParameters['order']?.contains('.desc') ?? false;
        request.response.headers.contentType = ContentType.json;
        request.response.write(
          jsonEncode(descending ? rows.reversed.toList() : rows),
        );
        await request.response.close();
      });
      final client = SupabaseClient(
        'http://127.0.0.1:${server.port}',
        'fixture',
        postgrestOptions: const PostgrestClientOptions(schema: 'rucio'),
      );
      try {
        final map = await CharacterMapRepository(
          client,
          client,
          'book',
          'user',
        ).load();
        expect(requests, hasLength(3));
        for (final uri in requests) {
          expect(uri.queryParameters['book_id'], 'eq.book');
          expect(uri.queryParameters['user_id'], 'eq.user');
        }
        expect(
          requests.first.queryParameters['order'],
          startsWith('start_offset.asc'),
        );
        expect(
          requests.last.queryParameters['order'],
          startsWith('end_offset.asc'),
        );
        expect(map.visible(prefix), hasLength(18));
        expect(map.cursor, prefix.length);
        expect(map.versions.last.title, 'Mapa 18');
      } finally {
        await client.dispose();
        await server.close(force: true);
      }
    },
  );
  test(
    'Out-of-order cached rows restore the correct cursor without masking gaps or overlaps',
    () {
      final cache = CharacterMap.fromJson({
        'blocks': blocks.reversed.map((b) => b.toJson()).toList(),
        'versions': versions.reversed.map((v) => v.toJson()).toList(),
        'positions': <String, dynamic>{},
      });
      expect(cache.cursor, prefix.length);
      expect(cache.visible(prefix), hasLength(18));
      expect(cache.visible(parts.take(4).join()), hasLength(4));
      expect(cache.versions.last.end, prefix.length);
      final gap = CharacterMap(
        blocks: blocks.where((b) => b != blocks[6]).toList(),
      );
      expect(() => gap.visible(prefix), throwsFormatException);
      final duplicate = CharacterMap(blocks: [...blocks, blocks[6]]);
      expect(() => duplicate.visible(prefix), throwsFormatException);
    },
  );
}
