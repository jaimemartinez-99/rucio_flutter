import 'dart:convert';
import 'dart:ui';

import 'package:crypto/crypto.dart';

typedef Json = Map<String, dynamic>;

enum Discovery { person, alias, physical, personality, relationship, event }

class CharacterEntry {
  const CharacterEntry(this.data);
  final Json data;

  Discovery get kind => Discovery.values.byName(data['kind']);
  String get person => data['person'];
  String get target => data['target'] ?? '';
  String get category => data['category'] ?? '';
  String get description => data['description'];
  String get quote => data['quote'];
  String get cfi => data['cfi'];
  int get at => data['at'];
  bool get inferred => data['inferred'] == true;
  String get reference => data['chapter'] != null
      ? 'Cap. ${data['chapter']}'
      : 'Sección ${data['section'] + 1}';

  String get key =>
      jsonEncode([kind.name, person, target, description.toLowerCase(), at]);
}

class CharacterBlock {
  const CharacterBlock(
    this.start,
    this.end,
    this.digest,
    this.entries,
    this.usage,
  );
  final int start;
  final int end;
  final String digest;
  final List<CharacterEntry> entries;
  final Json usage;

  static String fingerprint(String text) =>
      sha256.convert(utf8.encode(text)).toString();

  factory CharacterBlock.fromJson(Json row) => CharacterBlock(
    row['start_offset'],
    row['end_offset'],
    row['digest'],
    (row['entries'] as List).cast<Json>().map(CharacterEntry.new).toList(),
    row['usage'],
  );

  Json toJson() => {
    'start_offset': start,
    'end_offset': end,
    'digest': digest,
    'entries': [for (final entry in entries) entry.data],
    'usage': usage,
  };
}

class CharacterMap {
  CharacterMap({List<CharacterBlock>? blocks, Map<String, Offset>? positions})
    : blocks = blocks ?? [],
      positions = positions ?? {};

  final List<CharacterBlock> blocks;
  final Map<String, Offset> positions;
  int get cursor => blocks.isEmpty ? 0 : blocks.last.end;

  List<CharacterEntry> visible(String prefix) {
    final entries = <CharacterEntry>[];
    var start = 0;
    for (final block in blocks) {
      if (block.start != start || block.end <= start) {
        throw const FormatException('Faltan bloques del mapa.');
      }
      if (block.end > prefix.length) break;
      if (CharacterBlock.fingerprint(prefix.substring(start, block.end)) !=
          block.digest) {
        throw const FormatException(
          'El mapa pertenece a otra versión del EPUB.',
        );
      }
      entries.addAll(block.entries.where((e) => e.at <= block.end));
      start = block.end;
    }
    return entries;
  }

  Json toJson() => {
    'blocks': [for (final b in blocks) b.toJson()],
    'positions': positions.map((id, p) => MapEntry(id, [p.dx, p.dy])),
  };

  factory CharacterMap.fromJson(Json json) => CharacterMap(
    blocks: (json['blocks'] as List)
        .cast<Json>()
        .map(CharacterBlock.fromJson)
        .toList(),
    positions: (json['positions'] as Json).map(
      (id, p) => MapEntry(id, Offset(p[0], p[1])),
    ),
  );
}
