import 'dart:io';

import 'package:flutter/services.dart';
import 'package:path/path.dart' as p;
import 'package:sqflite/sqflite.dart';

import '../models/rag_retrieval_result.dart';

class OfflineKnowledgeDatabase {
  static const String _assetPath =
      'assets/knowledge/offline_hiking_knowledge.db';

  static const String _databaseName = 'offline_hiking_knowledge.db';

  Database? _database;

  // null: not tested; true: supported; false: unavailable for this database
  // instance. Android SQLite builds can open the database but omit FTS5.
  bool? _fts5Available;

  // Conversation scaffolding is not evidence-bearing. Keeping it in a
  // portable LIKE query lets generic first-aid chunks crowd out the actual
  // hiking concept on Android SQLite builds without FTS5.
  static const _retrievalStopWords = <String>{
    'what',
    'should',
    'would',
    'someone',
    'while',
    'hiking',
    'hiker',
    'hikers',
    'just',
    'friend',
    'please',
    'bro',
    'dude',
    'got',
    'get',
    'getting',
    'tell',
    'help',
    'can',
    'could',
    'how',
    'when',
    'where',
    'why',
    'who',
    'advice',
    'doing',
    'done',
    'does',
    'like',
    'much',
    'many',
    'very',
    'really',
    'also',
    'some',
    'any',
    'from',
    'with',
    'about',
    'into',
  };

  // ------------------------------------------------------------
  // DATABASE INSTANCE
  // ------------------------------------------------------------

  Future<Database> get database async {
    if (_database != null) {
      return _database!;
    }

    _database = await _openDatabase();
    return _database!;
  }

  // ------------------------------------------------------------
  // OPEN OFFLINE DATABASE
  // ------------------------------------------------------------

  Future<Database> _openDatabase() async {
    final databasesPath = await getDatabasesPath();

    final databasePath = p.join(databasesPath, _databaseName);

    final file = File(databasePath);

    // Keep the installed copy in sync with the asset.  Earlier builds copied
    // this file only once, so retrieval fixes in a new APK could silently keep
    // using an old index until the app data was cleared.
    final asset = await rootBundle.load(_assetPath);
    final bytes = asset.buffer.asUint8List(
      asset.offsetInBytes,
      asset.lengthInBytes,
    );
    if (!await file.exists() || !await _matchesBundledAsset(file, bytes)) {
      await Directory(p.dirname(databasePath)).create(recursive: true);
      await file.writeAsBytes(bytes, flush: true);
    }

    // Knowledge database is read-only.
    return openDatabase(databasePath, readOnly: true);
  }

  Future<bool> _matchesBundledAsset(File file, List<int> assetBytes) async {
    if (await file.length() != assetBytes.length) return false;
    // A compact deterministic fingerprint avoids adding a crypto dependency
    // while detecting same-length database/index revisions.
    var installedHash = 0x811c9dc5;
    var assetHash = 0x811c9dc5;
    await for (final block in file.openRead()) {
      for (final byte in block) {
        installedHash = (installedHash ^ byte) * 0x01000193 & 0xffffffff;
      }
    }
    for (final byte in assetBytes) {
      assetHash = (assetHash ^ byte) * 0x01000193 & 0xffffffff;
    }
    return installedHash == assetHash;
  }

  // ------------------------------------------------------------
  // DATABASE VALIDATION
  // ------------------------------------------------------------

  Future<int> getDocumentCount() async {
    final db = await database;

    final result = await db.rawQuery('SELECT COUNT(*) AS count FROM documents');

    return Sqflite.firstIntValue(result) ?? 0;
  }

  Future<int> getChunkCount() async {
    final db = await database;

    final result = await db.rawQuery(
      'SELECT COUNT(*) AS count FROM knowledge_chunks',
    );

    return Sqflite.firstIntValue(result) ?? 0;
  }

  Future<int> getFtsChunkCount() async {
    final db = await database;

    final result = await db.rawQuery(
      'SELECT COUNT(*) AS count FROM knowledge_chunks_fts',
    );

    return Sqflite.firstIntValue(result) ?? 0;
  }

  // ------------------------------------------------------------
  // PRIMARY FTS5 RETRIEVAL
  // ------------------------------------------------------------

  Future<List<RagRetrievalResult>> retrieve({
    required String question,
    required String category,
    int limit = 4,
  }) async {
    final queryWords = _normalizeQueryWords(question);

    if (queryWords.isEmpty) {
      return [];
    }

    final db = await database;

    if (_fts5Available != false) {
      try {
        final results = await _retrieveWithFts5(
          db: db,
          queryWords: queryWords,
          category: category,
          limit: limit * 4,
        );
        _fts5Available = true;
        return _preferActionableResults(results, question).take(limit).toList();
      } on DatabaseException catch (error) {
        if (!_isFts5UnavailableError(error)) {
          rethrow;
        }

        _fts5Available = false;
      }
    }

    // Adaptive SQLite retrieval fallback. This is portable and fully offline,
    // but its deterministic Dart ranking is not equivalent to FTS5 BM25.
    final results = await _retrievePortable(
      db: db,
      queryWords: queryWords,
      category: category,
      limit: limit * 4,
    );
    return _preferActionableResults(results, question).take(limit).toList();
  }

  List<RagRetrievalResult> _preferActionableResults(
    List<RagRetrievalResult> results,
    String question,
  ) {
    if (results.isEmpty) return results;

    final queryWords = _normalizeQueryWords(question);
    final expandedWords = _expandQueryWords(queryWords);

    final ranked = results.toList()
      ..sort((left, right) {
        final pRight = _portableScore(right, expandedWords);
        final pLeft = _portableScore(left, expandedWords);
        final aRight = _actionScore(right);
        final aLeft = _actionScore(left);

        final totalRight = (pRight * 2) + aRight;
        final totalLeft = (pLeft * 2) + aLeft;

        final scoreDiff = totalRight.compareTo(totalLeft);
        if (scoreDiff != 0) return scoreDiff;

        final sourceComparison = left.sourceId.compareTo(right.sourceId);
        if (sourceComparison != 0) return sourceComparison;

        return left.sourceChunkIndex.compareTo(right.sourceChunkIndex);
      });
    return ranked;
  }

  int _actionScore(RagRetrievalResult result) {
    final content = result.content.toLowerCase();
    const primarySignals = [
      'keep still',
      'avoid moving',
      'do not',
      'stop and breath',
      'stay put',
      'retrace',
      'hug-a-tree',
      'price therapy',
      'protect',
      'rest',
      'ice',
      'compression',
      'elevate',
      'splint',
      'bandage',
      'immobilis',
      'immobiliz',
      'wash gently',
      'soap and water',
      'take the victim',
      'hospital',
      'whistle',
      'signal',
      'paracetamol',
      'urgent advice',
      'treatment',
      'how to treat',
      'recovery',
      'immediate',
      'what to do',
      'first aid',
    ];
    var score = 0;
    for (final signal in primarySignals) {
      if (content.contains(signal)) score += 2;
    }
    if (result.title.toLowerCase().contains('first aid') && score > 0) {
      score += 1;
    }
    return score;
  }

  int actionScore(RagRetrievalResult result) => _actionScore(result);
  int portableScore(RagRetrievalResult result, List<String> words) => _portableScore(result, words);
  List<String> normalizeQueryWordsForTest(String q) => _normalizeQueryWords(q);
  List<String> expandQueryWordsForTest(List<String> w) => _expandQueryWords(w);

  /// Broad offline evidence retrieval used only for category routing. It uses
  /// the same FTS5 capability detection and Android portable fallback as the
  /// final category-aware retrieval path.
  Future<List<RagRetrievalResult>> retrieveRoutingCandidates({
    required String question,
    int limit = 48,
  }) async {
    final queryWords = _normalizeQueryWords(question);
    if (queryWords.isEmpty) return [];
    final expandedWords = _expandQueryWords(queryWords);
    final db = await database;

    if (_fts5Available != false) {
      try {
        final rows = await db.rawQuery(
          '''
          SELECT kc.chunk_id, kc.source_id, kc.source_chunk_index, kc.content,
                 kc.categories, d.title, d.organization, d.country_context
          FROM knowledge_chunks_fts
          JOIN knowledge_chunks kc ON kc.chunk_id = knowledge_chunks_fts.chunk_id
          JOIN documents d ON d.source_id = kc.source_id
          WHERE knowledge_chunks_fts MATCH ?
          ORDER BY bm25(knowledge_chunks_fts)
          LIMIT ?
          ''',
          [_buildFtsQuery(expandedWords), limit],
        );
        _fts5Available = true;
        return rows.map(RagRetrievalResult.fromMap).toList();
      } on DatabaseException catch (error) {
        if (!_isFts5UnavailableError(error)) rethrow;
        _fts5Available = false;
      }
    }

    final conditions = List.filled(
      expandedWords.length,
      'LOWER(kc.content) LIKE ? OR LOWER(d.title) LIKE ?',
    ).join(' OR ');
    final args = <Object?>[];
    for (final word in expandedWords) {
      args
        ..add('%$word%')
        ..add('%$word%');
    }
    final rows = await db.rawQuery('''
      SELECT kc.chunk_id, kc.source_id, kc.source_chunk_index, kc.content,
             kc.categories, d.title, d.organization, d.country_context
      FROM knowledge_chunks kc JOIN documents d ON d.source_id = kc.source_id
      WHERE $conditions
      ''', args);
    final results = rows.map(RagRetrievalResult.fromMap).toList()
      ..sort(
        (a, b) => _portableScore(
          b,
          expandedWords,
        ).compareTo(_portableScore(a, expandedWords)),
      );
    return results.take(limit).toList();
  }

  Future<List<RagRetrievalResult>> _retrieveWithFts5({
    required Database db,
    required List<String> queryWords,
    required String category,
    required int limit,
  }) async {
    final expandedWords = _expandQueryWords(queryWords);
    final ftsQuery = _buildFtsQuery(expandedWords);

    final rows = await db.rawQuery(
      '''
      SELECT
        kc.chunk_id,
        kc.source_id,
        kc.source_chunk_index,
        kc.content,
        kc.categories,
        d.title,
        d.organization,
        d.country_context
      FROM knowledge_chunks_fts
      JOIN knowledge_chunks kc
        ON kc.chunk_id = knowledge_chunks_fts.chunk_id
      JOIN documents d
        ON d.source_id = kc.source_id
      WHERE knowledge_chunks_fts MATCH ?
        AND kc.categories LIKE ?
      ORDER BY bm25(knowledge_chunks_fts)
      LIMIT ?
      ''',
      [ftsQuery, '%$category%', limit],
    );

    return rows.map(RagRetrievalResult.fromMap).toList();
  }

  Future<List<RagRetrievalResult>> _retrievePortable({
    required Database db,
    required List<String> queryWords,
    required String category,
    required int limit,
  }) async {
    final expandedWords = _expandQueryWords(queryWords);
    final wordConditions = List.filled(
      expandedWords.length,
      'LOWER(kc.content) LIKE ?',
    ).join(' OR ');

    final rows = await db.rawQuery(
      '''
      SELECT
        kc.chunk_id,
        kc.source_id,
        kc.source_chunk_index,
        kc.content,
        kc.categories,
        d.title,
        d.organization,
        d.country_context
      FROM knowledge_chunks kc
      JOIN documents d
        ON d.source_id = kc.source_id
      WHERE kc.categories LIKE ?
        AND ($wordConditions)
      ''',
      ['%$category%', ...expandedWords.map((word) => '%$word%')],
    );

    final candidates = rows.map(RagRetrievalResult.fromMap).toList();

    candidates.sort((left, right) {
      final scoreComparison = _portableScore(
        right,
        expandedWords,
      ).compareTo(_portableScore(left, expandedWords));

      if (scoreComparison != 0) {
        return scoreComparison;
      }

      final sourceComparison = left.sourceId.compareTo(right.sourceId);

      if (sourceComparison != 0) {
        return sourceComparison;
      }

      return left.sourceChunkIndex.compareTo(right.sourceChunkIndex);
    });

    return candidates.take(limit).toList();
  }

  int _portableScore(RagRetrievalResult result, List<String> queryWords) {
    final title = result.title.toLowerCase();
    final content = result.content.toLowerCase();
    var score = 0;
    var distinctMatches = 0;

    for (final word in queryWords) {
      var wordMatched = false;
      if (title.contains(word)) {
        score += 4;
        wordMatched = true;
      }

      final firstMatch = content.indexOf(word);

      if (firstMatch != -1) {
        score += 2;
        wordMatched = true;
        var nextStart = firstMatch + word.length;
        var count = 0;

        while (nextStart <= content.length - word.length && count < 4) {
          final nextMatch = content.indexOf(word, nextStart);

          if (nextMatch == -1) {
            break;
          }

          score += 1;
          count++;
          nextStart = nextMatch + word.length;
        }
      }

      if (wordMatched) {
        distinctMatches++;
      }
    }

    return score + (distinctMatches * 3);
  }

  // ------------------------------------------------------------
  // ADJACENT-CHUNK RETRIEVAL
  // ------------------------------------------------------------
  //
  // Used after the primary FTS5 retrieval.
  //
  // Example:
  //
  // FTS retrieves chunk index 10.
  //
  // distance = 1
  //
  // Flutter can retrieve:
  //     9
  //    10
  //    11
  //
  // This helps recover important information split across
  // neighboring chunks while keeping the primary FTS retrieval
  // unchanged.
  // ------------------------------------------------------------

  Future<List<RagRetrievalResult>> getAdjacentChunks({
    required String sourceId,
    required int sourceChunkIndex,
    int distance = 1,
  }) async {
    final db = await database;

    final minimumIndex = sourceChunkIndex - distance;

    final maximumIndex = sourceChunkIndex + distance;

    final rows = await db.rawQuery(
      '''
      SELECT
        kc.chunk_id,
        kc.source_id,
        kc.source_chunk_index,
        kc.content,
        kc.categories,
        d.title,
        d.organization,
        d.country_context
      FROM knowledge_chunks kc
      JOIN documents d
        ON d.source_id = kc.source_id
      WHERE kc.source_id = ?
        AND kc.source_chunk_index BETWEEN ? AND ?
      ORDER BY kc.source_chunk_index
      ''',
      [sourceId, minimumIndex, maximumIndex],
    );

    return rows.map(RagRetrievalResult.fromMap).toList();
  }

  // ------------------------------------------------------------
  // QUERY NORMALIZATION AND FTS5 CAPABILITY
  // ------------------------------------------------------------

  List<String> _normalizeQueryWords(String question) {
    final words = question
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\s-]'), ' ')
        .split(RegExp(r'\s+'))
        .map((word) => word.trim())
        .where(
          (word) => word.length >= 3 && !_retrievalStopWords.contains(word),
        );

    final uniqueWords = <String>[];
    final seenWords = <String>{};

    for (final word in words) {
      if (seenWords.add(word)) {
        uniqueWords.add(word);
      }
    }

    return uniqueWords;
  }

  List<String> _expandQueryWords(List<String> words) {
    final expanded = <String>[...words];
    final seen = words.toSet();

    void addWord(String w) {
      if (seen.add(w)) {
        expanded.add(w);
      }
    }

    for (final word in words) {
      switch (word) {
        case 'bite':
          addWord('bitten');
          addWord('biting');
          addWord('bites');
          break;
        case 'bitten':
          addWord('bite');
          addWord('biting');
          break;
        case 'snake':
          addWord('snakes');
          break;
        case 'twist':
        case 'twisted':
          addWord('twist');
          addWord('twisted');
          addWord('twisting');
          addWord('sprain');
          addWord('sprained');
          break;
        case 'sprain':
        case 'sprained':
          addWord('sprain');
          addWord('sprains');
          addWord('sprained');
          break;
        case 'lost':
          addWord('lose');
          addWord('losing');
          break;
        case 'broken':
        case 'broke':
          addWord('break');
          addWord('fracture');
          addWord('fractured');
          break;
        case 'bleed':
        case 'bleeding':
          addWord('bleed');
          addWord('bleeding');
          addWord('blood');
          break;
        case 'burn':
        case 'burned':
          addWord('burns');
          addWord('burning');
          addWord('scald');
          break;
        case 'cold':
          addWord('freezing');
          addWord('hypothermia');
          addWord('shivering');
          break;
        case 'hot':
          addWord('heat');
          addWord('heatstroke');
          addWord('exhaustion');
          break;
        case 'sting':
        case 'stung':
          addWord('sting');
          addWord('stung');
          addWord('stings');
          break;
        case 'altitude':
          addWord('altitude');
          addWord('mountain');
          addWord('ams');
          break;
        case 'blister':
        case 'blisters':
          addWord('blister');
          addWord('blisters');
          addWord('friction');
          break;
        case 'river':
        case 'stream':
          addWord('river');
          addWord('stream');
          addWord('crossing');
          addWord('water');
          break;
      }
    }

    return expanded;
  }

  String _buildFtsQuery(List<String> words) {
    return words.map((word) => '"$word"').join(' OR ');
  }

  bool _isFts5UnavailableError(DatabaseException error) {
    return error.toString().toLowerCase().contains('no such module: fts5');
  }

  // ------------------------------------------------------------
  // CLOSE DATABASE
  // ------------------------------------------------------------

  Future<void> close() async {
    await _database?.close();
    _database = null;
    _fts5Available = null;
  }
}
