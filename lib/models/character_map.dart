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

class CharacterVersion {
  CharacterVersion(
    this.end,
    this.title,
    this.whole,
    this.positions,
    this.created,
  );
  final int end;
  final String title;
  final bool whole;
  final Map<String, Offset> positions;
  final DateTime created;

  factory CharacterVersion.fromJson(Json data) => CharacterVersion(
    data['end_offset'],
    data['title'],
    data['whole_book'],
    (data['positions'] as Json).map(
      (id, p) => MapEntry(
        id,
        Offset((p[0] as num).toDouble(), (p[1] as num).toDouble()),
      ),
    ),
    DateTime.parse(data['created_at']).toLocal(),
  );

  Json toJson() => {
    'end_offset': end,
    'title': title,
    'whole_book': whole,
    'created_at': created.toUtc().toIso8601String(),
    'positions': positions.map((id, p) => MapEntry(id, [p.dx, p.dy])),
  };
}

class CharacterMap {
  CharacterMap({
    List<CharacterBlock>? blocks,
    Map<String, Offset>? positions,
    List<CharacterVersion>? versions,
  }) : versions = [...?versions]..sort((a, b) => a.end.compareTo(b.end)),
       blocks = [...?blocks]..sort((a, b) => a.start.compareTo(b.start)),
       positions = positions ?? {};

  final List<CharacterVersion> versions;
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
    'versions': [for (final version in versions) version.toJson()],
    'blocks': [for (final b in blocks) b.toJson()],
    'positions': positions.map((id, p) => MapEntry(id, [p.dx, p.dy])),
  };

  factory CharacterMap.fromJson(Json json) => CharacterMap(
    versions: (json['versions'] as List? ?? [])
        .cast<Json>()
        .map(CharacterVersion.fromJson)
        .toList(),
    blocks: (json['blocks'] as List)
        .cast<Json>()
        .map(CharacterBlock.fromJson)
        .toList(),
    positions: (json['positions'] as Json).map(
      (id, p) => MapEntry(id, Offset(p[0], p[1])),
    ),
  );
}
