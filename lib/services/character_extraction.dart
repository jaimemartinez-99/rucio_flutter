import '../models/character_map.dart';
import '../models/claude_mode.dart';
import 'character_document.dart';
import 'character_relationships.dart';
import 'claude_retrieval_service.dart';

typedef RangeResolver = Future<List<String>> Function(List<Json> refs);

class UnverifiedEvidence extends FormatException {
  const UnverifiedEvidence(this.block)
    : super('No se pudieron comprobar las citas del bloque.');
  final CharacterBlock block;
}

typedef _Evidence = ({CharacterPassage passage, int local, String quote});

_Evidence? _locate(
  List<CharacterPassage> pieces,
  int index,
  String quote,
  bool name,
) {
  final source = pieces[index];
  final position = source.text.indexOf(quote);
  if (position >= 0) {
    if (!name && source.text.indexOf(quote, position + 1) >= 0) return null;
    return (passage: source, local: position, quote: quote);
  }
  final pattern = StringBuffer();
  for (final match in RegExp(
    r'''\s+|["“”«»]|['‘’]|[—–-]|[^\s"“”«»'‘’—–-]+''',
  ).allMatches(quote)) {
    final part = match[0]!;
    if (part.trim().isEmpty) {
      pattern.write(r'\s+');
    } else if ('“”"«»'.contains(part)) {
      pattern.write(r'["“”«»]');
    } else if ("‘’'".contains(part)) {
      pattern.write("['‘’]");
    } else if ('—–-'.contains(part)) {
      pattern.write('[—–-]');
    } else {
      pattern.write(RegExp.escape(part));
    }
  }
  final expression = RegExp(pattern.toString(), unicode: true);
  _Evidence? found;
  for (final piece in pieces) {
    if (piece != source && quote.length < 10) continue;
    for (final hit in expression.allMatches(piece.text)) {
      if (found != null) return null;
      found = (passage: piece, local: hit.start, quote: hit[0]!);
    }
  }
  return found;
}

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
        final supplied = (item['quote'] as String).trim();
        final description = (item['description'] as String).trim();
        final id = item['person'] as String;
        if (index < 0 ||
            index >= block.length ||
            supplied.isEmpty ||
            supplied.length > 400 ||
            description.isEmpty ||
            description.length > 400 ||
            id.isEmpty) {
          rejected++;
          continue;
        }
        final evidence = _locate(block, index, supplied, people);
        if (evidence == null ||
            ((people || kind == Discovery.alias) &&
                !evidence.quote.toLowerCase().contains(
                  description.toLowerCase(),
                ))) {
          rejected++;
          continue;
        }
        final p = evidence.passage;
        final local = evidence.local;
        final quote = evidence.quote;
        final offset = p.offset + local;
        final at = p.start + local + quote.length;
        if (people) {
          if (ids.containsKey(id)) continue;
          final matches = existing.keys.where(
            (key) => existing[key]!.toLowerCase() == description.toLowerCase(),
          );
          final distinct = item['distinct_from'] as String? ?? '';
          if (distinct.isNotEmpty) {
            final other = ids[distinct];
            if (other == null ||
                (matches.isNotEmpty && !matches.contains(other)) ||
                quote.toLowerCase() == description.toLowerCase()) {
              rejected++;
              continue;
            }
          } else if (matches.isNotEmpty) {
            rejected++;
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
        final label = relation ? FamilyRole.fromLabel(description) : null;
        final suppliedRole = item['role'] as String? ?? '';
        if (suppliedRole.isNotEmpty && suppliedRole != label?.name) {
          rejected++;
          continue;
        }
        final entry = CharacterEntry({
          'kind': kind.name,
          'person': person,
          'target': target,
          'description': description,
          'category': item['category'],
          if (label != null) 'role': label.name,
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
    final result = CharacterBlock(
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
    if (entries.isEmpty && rejected > 0) {
      result.usage['unverified'] = true;
      throw UnverifiedEvidence(result);
    }
    return result;
  }
}
