import '../models/character_map.dart';
import '../models/claude_mode.dart';
import 'character_document.dart';
import 'claude_retrieval_service.dart';

typedef RangeResolver = Future<List<String>> Function(List<Json> refs);

class CharacterExtraction {
  const CharacterExtraction(this.document, this.resolve);
  final CharacterDocument document;
  final RangeResolver resolve;

  static double cost(int input, int output) => ClaudePricing.forModel(
    ClaudeReadingMode.economical.modelId,
    input,
  )!.cost(inputTokens: input, outputTokens: output);

  Future<CharacterBlock> validate(
    List<CharacterPassage> block,
    List<CharacterEntry> known,
    Json response,
  ) async {
    final raw = (response['entries'] as List).cast<Json>();
    final existing = {
      for (final e in known.where((e) => e.kind == Discovery.person))
        e.person: e.description,
    };
    final ids = {for (final id in existing.keys) id: id};
    final seen = {for (final e in known) e.key};
    final start = block.first.start;
    final end = block.last.end;
    final entries = <CharacterEntry>[];
    var rejected = 0;
    for (final people in [true, false]) {
      for (final item in raw) {
        if ((item['kind'] == 'person') != people) continue;
        final kind = Discovery.values.byName(item['kind']);
        final index = item['passage'] as int;
        final quote = (item['quote'] as String).trim();
        final description = (item['description'] as String).trim();
        final id = item['person'] as String;
        if (index < 0 ||
            index >= block.length ||
            quote.isEmpty ||
            quote.length > 400 ||
            description.isEmpty ||
            description.length > 400 ||
            id.isEmpty) {
          rejected++;
          continue;
        }
        final p = block[index];
        final local = p.text.indexOf(quote);
        if (local < 0 ||
            (!people && p.text.indexOf(quote, local + 1) >= 0) ||
            ((people || kind == Discovery.alias) &&
                !quote.toLowerCase().contains(description.toLowerCase()))) {
          rejected++;
          continue;
        }
        final offset = p.offset + local;
        final at = p.start + local + quote.length;
        if (people) {
          if (ids.containsKey(id)) continue;
          final matches = existing.keys.where(
            (key) => existing[key]!.toLowerCase() == description.toLowerCase(),
          );
          if (matches.length == 1) {
            ids[id] = matches.first;
            continue;
          }
          final stable = 'p${start}_${entries.length}';
          ids[id] = stable;
          existing[stable] = description;
        }
        final person = ids[id];
        final relation = kind == Discovery.relationship;
        final target = relation ? ids[item['target']] : '';
        if (person == null || target == null || person == target) {
          rejected++;
          continue;
        }
        final entry = CharacterEntry({
          'kind': kind.name,
          'person': person,
          'target': target,
          'description': description,
          'category': item['category'],
          'inferred': item['inferred'] == true,
          'quote': quote,
          'section': p.section,
          'offset': offset,
          'at': at,
          'chapter': readingChapterAt(
            document.context.sections[p.section].text,
            offset,
          ),
        });
        if (seen.add(entry.key)) entries.add(entry);
      }
    }
    if (entries.isEmpty && rejected > 0) {
      throw const FormatException(
        'Claude no devolvió citas verificables. Reintenta el bloque.',
      );
    }
    entries.sort((a, b) => a.at.compareTo(b.at));
    if (entries.isNotEmpty) {
      final ranges = await resolve([
        for (final e in entries)
          {
            'section': e.data['section'],
            'offset': e.data['offset'],
            'quote': e.quote,
          },
      ]);
      if (ranges.length != entries.length ||
          ranges.any((cfi) => !cfi.startsWith('epubcfi('))) {
        throw const FormatException(
          'No se pudieron enlazar las citas al EPUB.',
        );
      }
      for (var i = 0; i < entries.length; i++) {
        entries[i].data['cfi'] = ranges[i];
      }
    }
    final usage = response['usage'] as Json;
    return CharacterBlock(
      start,
      end,
      CharacterBlock.fingerprint(document.text.substring(start, end)),
      entries,
      {
        ...usage,
        'usd': cost(usage['input'], usage['output']),
        'rejected': rejected,
      },
    );
  }
}
