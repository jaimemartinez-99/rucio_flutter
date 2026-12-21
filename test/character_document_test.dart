import 'package:flutter_test/flutter_test.dart';
import 'package:rucio_flutter/models/character_map.dart';
import 'package:rucio_flutter/models/claude_reading_context.dart';
import 'package:rucio_flutter/services/character_document.dart';

CharacterDocument document(List<String> texts) => CharacterDocument(
  ClaudeReadingContext(
    cutoffCfi: 'verified',
    location: '',
    boundaryLabel: '',
    sections: [
      for (final text in texts) ClaudeContextSection(href: '', text: text),
    ],
  ),
);

void main() {
  test('Analysis resumes inside sections without gaps or broken Unicode', () {
    final doc = document(['Luz. ' * 900, 'a' * 299 + '🌙' * 7000, 'fin']);
    final chunks = doc.pending(14, size: 300);
    expect(
      chunks.expand((b) => b).map((p) => p.text).join(),
      doc.text.substring(14),
    );
    for (final block in chunks) {
      expect(block.last.end - block.first.start, lessThanOrEqualTo(300));
      expect(block.first.text.codeUnitAt(0) & 0xfc00, isNot(0xdc00));
    }
    expect(doc.pending(doc.text.length), isEmpty);
  });
  test(
    'Backward navigation hides later blocks, even when the quote is earlier',
    () {
      final data = CharacterMap(
        blocks: [
          CharacterBlock(0, 3, CharacterBlock.fingerprint('Ana'), [], {}),
          CharacterBlock(3, 8, CharacterBlock.fingerprint(' vive'), [
            const CharacterEntry({'at': 4}),
          ], {}),
        ],
      );
      final saved = CharacterMap.fromJson(data.toJson());
      expect(saved.visible('Ana v'), isEmpty);
      expect(saved.visible('Ana vive'), hasLength(1));
      expect(() => saved.visible('Ema vive'), throwsFormatException);
    },
  );
}
