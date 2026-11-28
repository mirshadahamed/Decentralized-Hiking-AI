import '../models/question_route.dart';
import '../models/rag_retrieval_result.dart';
import 'offline_knowledge_database.dart';

/// Selects hiking knowledge categories from retrieved offline evidence.
///
/// The vocabulary signals only supplement database evidence for common hiking
/// terms and paraphrases; they never contain answers or bypass retrieval.
class OfflineQuestionRouter {
  static const _categories = <String>[
    'general_first_aid',
    'hypothermia',
    'heat_illness',
    'heavy_rain',
    'strong_wind',
    'water_safety',
    'remote_emergency',
    'snakebite',
    'insect_bites_stings',
    'fracture_sprain',
    'burns',
    'poisoning',
    'allergic_reaction',
    'animal_encounter',
    'lost_navigation',
    'landslide',
    'lightning',
    'sri_lanka_emergency',
  ];

  static const _stopWords = <String>{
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
    'doing',
    'done',
    'does',
    'with',
    'from',
    'about',
    'making',
    'make',
    'safe',
    'unsafe',
    'take',
    'need',
    'want',
    'like',
    'good',
    'bad',
    'after',
    'before',
    'during',
    'come',
    'find',
    'know',
    'walk',
    'walker',
  };

  static const _signals = <String, List<String>>{
    'general_first_aid': [
      'first aid',
      'bleeding',
      'bleed',
      'cut',
      'wound',
      'scrape',
      'grazes',
      'injured',
      'injury',
      'hurt',
      'pain',
      'blister',
      'blisters',
      'foot blister',
      'choking',
      'cramp',
      'muscle cramp',
      'altitude',
      'altitude sickness',
    ],
    'hypothermia': [
      'hypothermia',
      'shivering',
      'shaking',
      'soaked',
      'very cold',
      'freezing',
      'too cold',
      'chilled',
      'low body temperature',
      'cold injury',
    ],
    'heat_illness': [
      'heatstroke',
      'heat stroke',
      'heat exhaustion',
      'overheated',
      'heat illness',
      'sunstroke',
      'too hot',
      'dehydration',
      'dehydrated',
    ],
    'heavy_rain': [
      'heavy rain',
      'downpour',
      'flood',
      'flooding',
      'monsoon',
      'torrential',
      'storm',
    ],
    'strong_wind': [
      'strong wind',
      'high wind',
      'gale',
      'windy',
      'gusts',
      'gusty',
    ],
    'water_safety': [
      'drowning',
      'river crossing',
      'stream crossing',
      'crossing river',
      'cross river',
      'crossing a river',
      'river',
      'stream',
      'swift water',
      'water safety',
      'purify water',
      'water disinfection',
      'drinking water',
      'water filter',
      'filter water',
    ],
    'remote_emergency': [
      'remote emergency',
      'rescue',
      'evacuation',
      'emergency plan',
      'stranded',
      'ten essentials',
      'hug a tree',
      'hug-a-tree',
      'stay put',
      'altitude',
      'altitude sickness',
      'mountain sickness',
      'ams',
      'high altitude',
    ],
    'snakebite': [
      'snakebite',
      'snake bite',
      'snake bit',
      'bitten by a snake',
      'bitten by snake',
      'snake just bit',
      'venomous snake',
      'snake',
      'bitten',
      'viper',
      'cobra',
      'krait',
    ],
    'insect_bites_stings': [
      'insect sting',
      'bee sting',
      'wasp sting',
      'hornet',
      'bite or sting',
      'insect bite',
      'sting',
      'stung',
      'leech',
      'tick',
    ],
    'fracture_sprain': [
      'fracture',
      'broken',
      'broke',
      'broken bone',
      'sprain',
      'sprained',
      'strain',
      'strained',
      'ankle',
      'twisted ankle',
      'twisted leg',
      'twisted my leg',
      'leg got twisted',
      'twisted',
      'twist',
      'cannot walk',
      'can not walk',
      "can't walk",
      'swollen ankle',
      'ankle is badly swollen',
      'badly swollen',
      'swollen',
      'swelling',
      'knee',
      'foot',
      'wrist',
      'limping',
    ],
    'burns': ['burn', 'burns', 'burned', 'scald', 'burning', 'blister', 'fire'],
    'poisoning': ['poison', 'poisoning', 'toxic', 'swallowed', 'ingested'],
    'allergic_reaction': [
      'anaphylaxis',
      'anaphylactic',
      'allergic reaction',
      'severe allergy',
      'cannot breathe',
      "can't breathe",
      'swelling',
      'epipen',
      'auto-injector',
    ],
    'animal_encounter': [
      'wild animal',
      'wildlife',
      'animal encounter',
      'aggressive animal',
      'animal attack',
      'bear',
      'elephant',
      'leopard',
      'boar',
      'wild boar',
      'monkey',
      'dog',
      'wild dog',
      'stray dog',
      'rabid',
      'wildlife safety',
    ],
    'lost_navigation': [
      'lost',
      'lost trail',
      "can't find trail",
      'cannot find trail',
      'disoriented',
      'cannot find my way',
      "don't know where i am",
      'navigation',
      'do not know where we are',
      'got lost',
      'get lost',
      'i am lost',
      "i'm lost",
      'off trail',
      'wrong turn',
      'wrong way',
      'lost my way',
      'missing path',
    ],
    'landslide': [
      'landslide',
      'mudslide',
      'slope collapse',
      'rockfall',
      'falling rocks',
    ],
    'lightning': [
      'lightning',
      'thunderstorm',
      'thunder',
      'struck by lightning',
      'lightning strike',
      'storm on ridge',
      'exposed ridge',
      'strike',
    ],
    'sri_lanka_emergency': [
      'sri lanka',
      'ambulance',
      'emergency number',
      'medical transport',
      'suwa seriya',
      '1990',
    ],
  };

  final OfflineKnowledgeDatabase database;
  final int maxCategories;

  const OfflineQuestionRouter({required this.database, this.maxCategories = 3});

  Future<QuestionRoute> route(String question) async {
    final normalized = question.trim().toLowerCase();
    if (normalized.isEmpty) return const QuestionRoute.unsupported();

    final evidence = await database.retrieveRoutingCandidates(
      question: normalized,
      limit: 48,
    );
    if (evidence.isEmpty) return const QuestionRoute.unsupported();

    final scores = <String, double>{
      for (final category in _categories) category: 0,
    };
    for (final result in evidence) {
      final resultCategories = _resultCategories(result);
      if (resultCategories.isEmpty) continue;
      final evidenceScore = _evidenceScore(normalized, result);
      if (evidenceScore == 0) continue;
      final share = evidenceScore / resultCategories.length;
      for (final category in resultCategories) {
        scores[category] = (scores[category] ?? 0) + share;
      }
    }

    for (final entry in _signals.entries) {
      final matches = entry.value.where(normalized.contains).length;
      if (matches > 0) {
        scores[entry.key] = (scores[entry.key] ?? 0) + matches * 24;
      }
    }

    final ranked = scores.entries.where((entry) => entry.value >= 4).toList()
      ..sort((left, right) {
        final score = right.value.compareTo(left.value);
        return score != 0 ? score : left.key.compareTo(right.key);
      });
    if (ranked.isEmpty) return const QuestionRoute.unsupported();

    final strongest = ranked.first.value;
    final selected = ranked
        .where((entry) => entry.value >= strongest * 0.45)
        .take(maxCategories)
        .map((entry) => entry.key)
        .toList(growable: false);
    return QuestionRoute(
      categories: selected,
      categoryScores: Map.unmodifiable({
        for (final entry in ranked) entry.key: entry.value,
      }),
      hasSufficientEvidence: true,
    );
  }

  List<String> _resultCategories(RagRetrievalResult result) {
    return result.categories
        .split(';')
        .map((category) => category.trim())
        .where(_categories.contains)
        .toList();
  }

  double _evidenceScore(String question, RagRetrievalResult result) {
    final terms = question
        .replaceAll(RegExp(r'[^a-z0-9\s-]'), ' ')
        .split(RegExp(r'\s+'))
        .where((word) => word.length >= 3 && !_stopWords.contains(word))
        .toSet();
    final content = result.content.toLowerCase();
    var score = 0.0;
    for (final term in terms) {
      if (content.contains(term)) score += 1;
    }
    return score;
  }
}
