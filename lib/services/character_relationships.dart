import '../models/character_map.dart';

enum FamilyRole {
  parent,
  child,
  spouse,
  sibling;

  FamilyRole get inverse => switch (this) {
    parent => child,
    child => parent,
    _ => this,
  };

  static final _prefix = RegExp(
    r'^(?:es |era |fue )?(?:la |el |su )?(madre|padre|hija|hijo|esposa|esposo|marido|cónyuge|casada|casado|hermana|hermano)(?: (?:de|con)\b|[. ]*$)',
  );
  static FamilyRole? fromEntry(CharacterEntry e) {
    final role = e.data['role'];
    final explicit = values.where((v) => v.name == role).firstOrNull;
    return explicit ?? fromLabel(e.description);
  }

  static FamilyRole? fromLabel(String label) {
    final word = _prefix.firstMatch(label.trim().toLowerCase())?.group(1);
    return switch (word) {
      'madre' || 'padre' => parent,
      'hija' || 'hijo' => child,
      'esposa' ||
      'esposo' ||
      'marido' ||
      'cónyuge' ||
      'casada' ||
      'casado' => spouse,
      'hermana' || 'hermano' => sibling,
      _ => null,
    };
  }
}

class CharacterRelationships {
  final latest = <String, CharacterEntry>{};
  final review = <CharacterEntry>{};
  final disputed = <String>{};

  static String pair(CharacterEntry e) =>
      ([e.person, e.target]..sort()).join('/');

  CharacterRelationships(List<CharacterEntry> entries) {
    final pairs = <String, List<CharacterEntry>>{};
    for (final e in entries.where((e) => e.kind == Discovery.relationship)) {
      (pairs[pair(e)] ??= []).add(e);
    }
    pairs.forEach(_choose);
  }

  void _choose(String key, List<CharacterEntry> history) {
    final byRole = <FamilyRole, List<CharacterEntry>>{};
    for (final e in history) {
      final role = FamilyRole.fromEntry(e);
      if (role == null) continue;
      final normalized = e.person.compareTo(e.target) < 0 ? role : role.inverse;
      (byRole[normalized] ??= []).add(e);
    }
    if (byRole.length <= 1) {
      latest[key] = history.last;
      return;
    }
    disputed.add(key);
    final scores = <FamilyRole, int>{};
    for (final group in byRole.entries) {
      final quotes = <String>{};
      final positions = <int>{};
      for (final e in group.value) {
        final quote = e.data['quote'] as String?;
        final at = e.data['at'] as int?;
        if (e.inferred || quote == null || at == null) continue;
        final normalized = quote.trim().toLowerCase().replaceAll(
          RegExp(r'\s+'),
          ' ',
        );
        if (normalized.isEmpty ||
            positions.contains(at) ||
            quotes.contains(normalized)) {
          continue;
        }
        quotes.add(normalized);
        positions.add(at);
      }
      scores[group.key] = quotes.length;
    }
    final ranked = scores.keys.toList()
      ..sort((a, b) => scores[b]!.compareTo(scores[a]!));
    final best = ranked.first;
    final decisive =
        scores[best]! >= 2 && scores[best]! >= 2 * scores[ranked[1]]!;
    for (final group in byRole.entries) {
      if (decisive && group.key == best) {
        latest[key] = group.value.lastWhere((e) => !e.inferred);
      } else {
        review.addAll(group.value);
      }
    }
  }
}
