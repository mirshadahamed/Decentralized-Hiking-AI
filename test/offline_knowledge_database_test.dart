import 'package:flutter_test/flutter_test.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

import 'package:decentralized_hiking_ai/features/hiking_assistant/services/rag_context_builder.dart';

import 'package:decentralized_hiking_ai/features/hiking_assistant/services/offline_knowledge_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  // Initialize SQLite for Flutter tests running on macOS/desktop VM.
  // The Android application itself continues to use normal sqflite.
  setUpAll(() {
    sqfliteFfiInit();
    databaseFactory = databaseFactoryFfi;
  });

  // ------------------------------------------------------------
  // TEST 1
  // Verify that Flutter can open the real offline knowledge DB.
  // ------------------------------------------------------------
  test('offline knowledge database contains expected data', () async {
    final database = OfflineKnowledgeDatabase();

    final documents = await database.getDocumentCount();
    final chunks = await database.getChunkCount();
    final ftsChunks = await database.getFtsChunkCount();

    expect(documents, 27);
    expect(chunks, 1795);
    expect(ftsChunks, 1795);

    await database.close();
  });

  // ------------------------------------------------------------
  // TEST 2
  // Verify real FTS5 retrieval for allergic reaction guidance.
  // ------------------------------------------------------------
  test(
    'retrieves allergic reaction evidence from offline FTS5 database',
    () async {
      final database = OfflineKnowledgeDatabase();

      final results = await database.retrieve(
        question:
            'What should I do if a hiker develops a serious allergic reaction?',
        category: 'allergic_reaction',
        limit: 4,
      );

      // Retrieval must return evidence.
      expect(results, isNotEmpty);

      // Primary retrieval is intentionally limited to top 4.
      expect(results.length, 4);

      // EXP_017 is the authoritative allergic-reaction source
      // currently stored in our offline knowledge base.
      expect(results.any((result) => result.sourceId == 'EXP_017'), isTrue);

      // Ensure retrieved chunks actually contain content.
      expect(
        results.every((result) => result.content.trim().isNotEmpty),
        isTrue,
      );

      // Ensure the retrieval remains category-consistent.
      expect(
        results.every(
          (result) => result.categories.contains('allergic_reaction'),
        ),
        isTrue,
      );

      await database.close();
    },
  );

  test(
    'retrieves Sri Lanka emergency evidence from offline FTS5 database',
    () async {
      final database = OfflineKnowledgeDatabase();

      final results = await database.retrieve(
        question: 'How can I request an emergency ambulance in Sri Lanka?',
        category: 'sri_lanka_emergency',
        limit: 4,
      );

      expect(results, isNotEmpty);

      expect(results.length, 4);

      // EXP_015 is the authoritative Sri Lankan emergency
      // ambulance source in the offline knowledge base.
      expect(results.any((result) => result.sourceId == 'EXP_015'), isTrue);

      expect(
        results.every(
          (result) => result.categories.contains('sri_lanka_emergency'),
        ),
        isTrue,
      );

      // At least one retrieved chunk must contain the
      // evidence-supported Sri Lankan emergency number.
      expect(results.any((result) => result.content.contains('1990')), isTrue);

      await database.close();
    },
  );

  test('retrieves evidence for reported typed and quick questions', () async {
    final database = OfflineKnowledgeDatabase();
    const cases = <({String question, String category})>[
      (
        question:
            'What should I do if someone is bitten by a snake while hiking?',
        category: 'snakebite',
      ),
      (question: 'a snake bite me. what should i do', category: 'snakebite'),
      (
        question: 'What should I do if I become lost while hiking?',
        category: 'lost_navigation',
      ),
      (
        question: 'Bro, my leg got twisted while hiking.',
        category: 'fracture_sprain',
      ),
      (
        question: 'What should I do if someone shows signs of hypothermia while hiking?',
        category: 'hypothermia',
      ),
      (
        question: 'What should I do if someone has a severe allergic reaction while hiking?',
        category: 'allergic_reaction',
      ),
    ];
    for (final example in cases) {
      final results = await database.retrieve(
        question: example.question,
        category: example.category,
      );
      expect(results, isNotEmpty, reason: example.question);
      expect(
        results.every((result) => result.categories.contains(example.category)),
        isTrue,
        reason: example.question,
      );
    }
    await database.close();
  });
  test('bounded context recovers allergic reaction continuation', () async {
    final database = OfflineKnowledgeDatabase();

    final seeds = await database.retrieve(
      question:
          'What should I do if a hiker develops a serious allergic reaction?',
      category: 'allergic_reaction',
      limit: 4,
    );

    expect(seeds.length, 4);

    final builder = RagContextBuilder(database: database);

    final result = await builder.buildBoundedContext(
      seedResults: seeds,
      neighborDistance: 1,
      maxWords: 1200,
    );

    // Original FTS retrieval remains top-4.
    expect(result.seedResults.length, 4);

    // Context must remain inside the engineering budget.
    expect(result.wordCount <= 1200, isTrue);

    // The continuation that solved the notebook chunk-boundary
    // problem must be available to the mobile pipeline.
    expect(
      result.contextResults.any((chunk) => chunk.chunkId == 'CHK_01792'),
      isTrue,
    );

    expect(result.context.toLowerCase().contains('adrenaline'), isTrue);

    expect(result.context.toLowerCase().contains('auto-injector'), isTrue);

    // Every original FTS seed must still be represented.
    for (final seed in seeds) {
      expect(
        result.contextResults.any((chunk) => chunk.chunkId == seed.chunkId),
        isTrue,
      );
    }

    await database.close();
  });

  test('lost hiker question retrieves Outdoor Emergency Plan guidance', () async {
    final database = OfflineKnowledgeDatabase();
    final results = await database.retrieve(
      question: "I'm lost. What should I do?",
      category: 'lost_navigation',
      limit: 4,
    );

    expect(results, isNotEmpty);
    expect(results.any((r) => r.sourceId == 'SRC_009'), isTrue);
    final src009Chunks = results.where((r) => r.sourceId == 'SRC_009');
    expect(
      src009Chunks.any((r) =>
          r.content.toLowerCase().contains('stay put') ||
          r.content.toLowerCase().contains('retrace') ||
          r.content.toLowerCase().contains('hug-a-tree')),
      isTrue,
    );

    await database.close();
  });

  test('snakebite question retrieves actionable first-aid guidance', () async {
    final database = OfflineKnowledgeDatabase();
    final results = await database.retrieve(
      question: 'a snake bite me. what should i do',
      category: 'snakebite',
      limit: 4,
    );

    expect(results, isNotEmpty);
    expect(
      results.any((r) =>
          r.content.toLowerCase().contains('keep still') ||
          r.content.toLowerCase().contains('immobilis') ||
          r.content.toLowerCase().contains('soap and water') ||
          r.content.toLowerCase().contains('hospital') ||
          r.content.toLowerCase().contains('do not')),
      isTrue,
    );

    await database.close();
  });
}
