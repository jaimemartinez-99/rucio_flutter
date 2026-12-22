import 'dart:convert';
import 'dart:io';
import 'dart:ui';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:path_provider/path_provider.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../config/supabase_client_provider.dart';
import '../models/character_map.dart';

abstract interface class CharacterStore {
  Future<CharacterMap> load();
  Future<CharacterMap?> cached();
  Future<void> cache(CharacterMap map);
  Future<Json> extract(Json input);
  Future<void> append(CharacterBlock block);
  Future<void> saveVersion(CharacterVersion version);
  Future<void> move(String id, Offset point, CharacterVersion? version);
}

final characterStoreProvider = Provider.autoDispose
    .family<CharacterStore, String>((ref, bookId) {
      final client = Supabase.instance.client;
      return CharacterMapRepository(
        ref.watch(supabaseClientProvider),
        client,
        bookId,
        client.auth.currentUser!.id,
      );
    });

class CharacterMapRepository implements CharacterStore {
  CharacterMapRepository(this.database, this.client, this.bookId, this.userId);
  final SupabaseClient database;
  final SupabaseClient client;
  final String bookId;
  final String userId;
  Map<String, Object> get scope => {'user_id': userId, 'book_id': bookId};

  static Future<File> _file(String user, String book) async {
    final dir = await getApplicationSupportDirectory();
    final key = CharacterBlock.fingerprint('$user/$book');
    return File('${dir.path}/map_$key.json');
  }

  static Future<void> clear(String user, String book) async {
    final file = await _file(user, book);
    if (await file.exists()) await file.delete();
  }

  @override
  Future<CharacterMap?> cached() async {
    final file = await _file(userId, bookId);
    if (!await file.exists()) return null;
    return CharacterMap.fromJson(jsonDecode(await file.readAsString()));
  }

  @override
  Future<void> cache(CharacterMap map) async {
    final file = await _file(userId, bookId);
    final pending = File('${file.path}.part');
    await pending.writeAsString(jsonEncode(map.toJson()), flush: true);
    await pending.rename(file.path);
  }

  @override
  Future<CharacterMap> load() async {
    final rows = await database
        .from('character_blocks')
        .select('start_offset,end_offset,digest,entries,usage')
        .match(scope)
        .order('start_offset', ascending: true)
        .timeout(const Duration(seconds: 10));
    final positions = await database
        .from('character_positions')
        .select('person,x,y')
        .match(scope)
        .timeout(const Duration(seconds: 10));
    final versions = await database
        .from('character_versions')
        .select('end_offset,title,whole_book,positions,created_at')
        .match(scope)
        .order('end_offset', ascending: true)
        .timeout(const Duration(seconds: 10));
    return CharacterMap(
      versions: versions.map(CharacterVersion.fromJson).toList(),
      blocks: rows.map(CharacterBlock.fromJson).toList(),
      positions: {
        for (final row in positions)
          row['person'] as String: Offset(
            (row['x'] as num).toDouble(),
            (row['y'] as num).toDouble(),
          ),
      },
    );
  }

  @override
  Future<Json> extract(Json input) async {
    if (client.auth.currentUser?.id != userId) {
      throw StateError('Tu sesión ha cambiado.');
    }
    final result = await client.functions.invoke(
      'character-map',
      body: {'book': bookId, 'input': input},
    );
    return result.data as Json;
  }

  @override
  Future<void> append(CharacterBlock block) async {
    await database.from('character_blocks').insert({
      ...scope,
      ...block.toJson(),
    });
  }

  @override
  Future<void> saveVersion(CharacterVersion version) async {
    await database.from('character_versions').insert({
      ...scope,
      ...version.toJson(),
    });
  }

  @override
  Future<void> move(String id, Offset point, CharacterVersion? version) async {
    if (version != null) {
      await database
          .from('character_versions')
          .update({
            'positions': {
              ...version.positions.map((k, p) => MapEntry(k, [p.dx, p.dy])),
              id: [point.dx, point.dy],
            },
          })
          .match(scope)
          .eq('end_offset', version.end);
      return;
    }
    await database.from('character_positions').upsert({
      ...scope,
      'person': id,
      'x': point.dx,
      'y': point.dy,
    }, onConflict: 'user_id,book_id,person');
  }
}
