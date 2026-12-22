import 'dart:convert';
import 'dart:math';

import '../models/character_map.dart';
import '../models/claude_reading_context.dart';
import 'character_relationships.dart';
import 'claude_retrieval_service.dart';

class CharacterPassage {
  CharacterPassage(this.section, this.offset, this.start, this.text);
  final int section;
  final int offset;
  final int start;
  final String text;
  int get end => start + text.length;
}

class CharacterDocument {
  CharacterDocument(this.context) {
    if (context.cutoffCfi.isEmpty) {
      throw const FormatException('Posición sin verificar.');
    }
    final buffer = StringBuffer();
    for (final section in context.sections) {
      starts.add(buffer.length);
      buffer.write(section.text);
    }
    text = buffer.toString();
  }

  final ClaudeReadingContext context;
  final starts = <int>[];
  late final String text;

  List<List<CharacterPassage>> pending(int cursor, {int size = 12000}) {
    if (size < 256) throw ArgumentError.value(size);
    final blocks = <List<CharacterPassage>>[];
    var block = <CharacterPassage>[];
    for (var i = 0; i < starts.length; i++) {
      final source = context.sections[i].text;
      var offset = max(0, cursor - starts[i]);
      while (offset < source.length) {
        final start = starts[i] + offset;
        final left = block.isEmpty ? size : size - (start - block.first.start);
        if (left < 256 || block.length >= 16) {
          blocks.add(block);
          block = [];
          continue;
        }
        var end = min<int>(source.length, offset + min<int>(left, 2400));
        if (end < source.length) {
          final boundary = source.lastIndexOf(RegExp(r'[.!?]\s|\n'), end - 1);
          if (boundary > offset + (end - offset) ~/ 2) {
            end = boundary + 1;
          } else {
            final space = source.lastIndexOf(' ', end - 1);
            if (space > offset + (end - offset) ~/ 2) end = space + 1;
          }
          if ((source.codeUnitAt(end) & 0xfc00) == 0xdc00) end--;
        }
        block.add(
          CharacterPassage(i, offset, start, source.substring(offset, end)),
        );
        offset = end;
      }
    }
    if (block.isNotEmpty) blocks.add(block);
    return blocks;
  }

  static List<List<CharacterPassage>> split(List<CharacterPassage> pieces) {
    if (pieces.length > 1) {
      final mid = pieces.length ~/ 2;
      return [pieces.sublist(0, mid), pieces.sublist(mid)];
    }
    final p = pieces.single;
    final text = p.text;
    if (text.length < 600) return [];
    var mid = text.length ~/ 2;
    final space = text.lastIndexOf(RegExp(r'\s'), mid);
    if (space > mid ~/ 2) mid = space + 1;
    if ((text.codeUnitAt(mid) & 0xfc00) == 0xdc00) mid--;
    return [
      [CharacterPassage(p.section, p.offset, p.start, text.substring(0, mid))],
      [
        CharacterPassage(
          p.section,
          p.offset + mid,
          p.start + mid,
          text.substring(mid),
        ),
      ],
    ];
  }

  static List<Json> _profiles(
    List<CharacterEntry> history,
    Iterable<String> ids,
    int budget,
  ) {
    final relationships = CharacterRelationships(history);
    final people = {
      for (final e in history.where((e) => e.kind == Discovery.person))
        e.person: e,
    };
    final result = <Json>[];
    for (final id in ids) {
      final person = people[id];
      if (person == null) continue;
      final links = <List<String>>[];
      for (final entry in relationships.latest.entries) {
        final e = entry.value;
        if (e.inferred ||
            relationships.disputed.contains(entry.key) ||
            (id != e.person && id != e.target)) {
          continue;
        }
        final role = FamilyRole.fromEntry(e);
        if (role == null) continue;
        final other = people[id == e.person ? e.target : e.person];
        if (other == null || other.description.length > 100) continue;
        links.add([
          (id == e.person ? role : role.inverse).name,
          other.person,
          other.description,
        ]);
        if (links.length == 4) break;
      }
      final event = history.reversed
          .where(
            (e) =>
                e.person == id &&
                e.kind == Discovery.event &&
                !e.inferred &&
                e.description.length <= 180,
          )
          .firstOrNull;
      final profile = <String, dynamic>{
        'id': id,
        'name': person.description,
        if (person.data['section'] != null) 'first': person.reference,
        if (links.isNotEmpty) 'family': links,
        if (event != null) 'last_event': event.description,
      };
      final size = jsonEncode(profile).length;
      if (size > budget) continue;
      budget -= size;
      result.add(profile);
      if (result.length == 10) break;
    }
    return result;
  }

  static final _word = RegExp(r'\p{L}+', unicode: true);
  static const _titles = {
    'señor',
    'señora',
    'señorita',
    'sr',
    'sra',
    'don',
    'doña',
    'mr',
    'mrs',
    'miss',
    'la',
    'el',
    'de',
    'del',
  };

  Future<Json> request(
    List<CharacterPassage> block,
    List<CharacterEntry> entries,
  ) async {
    final history = entries.where((e) => e.at <= block.first.start).toList();
    final recent = history.reversed.where(
      (e) => e.kind == Discovery.person || e.kind == Discovery.alias,
    );
    final content = block.map((p) => p.text).join(' ');
    final names = recent.toList();
    final words = _word
        .allMatches(content.toLowerCase())
        .map((m) => m[0]!)
        .toSet();
    final matches = <String, Set<String>>{};
    for (final e in names) {
      for (final token in _word.allMatches(e.description.toLowerCase())) {
        final word = token[0]!;
        if (!_titles.contains(word) && words.contains(word)) {
          (matches[word] ??= {}).add(e.person);
        }
      }
    }
    final mentioned = matches.values.expand((ids) => ids).toSet();
    final ambiguous = matches.values
        .where((ids) => ids.length > 1)
        .expand((ids) => ids)
        .toSet();
    final selected = [
      ...names.where(
        (e) => ambiguous.contains(e.person) && e.kind == Discovery.person,
      ),
      ...names.where(
        (e) => mentioned.contains(e.person) && e.kind == Discovery.person,
      ),
      ...names.where((e) => mentioned.contains(e.person)),
    ];
    final known = {...selected, ...names}
        .where((e) => e.description.length <= 100)
        .take(content.length < 3000 ? 12 : 40)
        .map((e) => [e.person, e.description])
        .toList();
    final previous = <String>[];
    if (block.first.start > 0 && known.isNotEmpty) {
      final first = block.first;
      final earlier = ClaudeReadingContext(
        cutoffCfi: context.cutoffCfi,
        location: '',
        boundaryLabel: '',
        sections: [
          ...context.sections.take(first.section),
          if (first.offset > 0)
            ClaudeContextSection(
              href: '',
              text: context.sections[first.section].text.substring(
                0,
                first.offset,
              ),
            ),
        ],
      );
      final matches = await ClaudeRetrievalService().retrieve(
        earlier,
        known.take(6).map((e) => e.last).join(' '),
        null,
        maxCharacters: content.length < 3000 ? 800 : 2400,
      );
      previous.addAll(matches.passages.map((p) => p.text));
    }
    return {
      'known': known,
      if (mentioned.isNotEmpty)
        'profiles': _profiles(
          history,
          known.map((p) => p.first).where(mentioned.contains).toSet(),
          content.length < 3000 ? 900 : 2600,
        ),
      'previous': previous,
      'passages': [
        for (var i = 0; i < block.length; i++) {'id': i, 'text': block[i].text},
      ],
    };
  }
}
