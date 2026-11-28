import 'dart:async';
import 'package:flutter/material.dart';

import 'features/component_1/data/component_1_terrain_repository_impl.dart';
import 'features/component_1/data/datasources/sensor_data_source.dart';
import 'features/component_1/data/datasources/tflite_terrain_data_source.dart';
import 'features/component_1/domain/component_1_terrain_service.dart';
import 'features/component_1/domain/component_1_terrain_use_case.dart';
import 'features/component_1/presentation/component_1_dashboard_controller.dart';
import 'features/component_1/presentation/component_1_dashboard_screen.dart';
import 'features/component_4/presentation/component4_home.dart';
import 'features/hiking_assistant/presentation/hiking_assistant_screen.dart';
import 'features/hiking_assistant/services/hybrid_rag_service.dart';
import 'features/hiking_assistant/services/local_llm_generation_service.dart';
import 'features/hiking_assistant/services/offline_knowledge_database.dart';
import 'features/hiking_assistant/services/rag_context_builder.dart';
import 'features/hiking_assistant/services/rag_localization_filter.dart';

const double _demoBodyWeightKg = 70;
const double _demoLoadKg = 5;

void main() {
  WidgetsFlutterBinding.ensureInitialized();
  runApp(const HikingApp());
}

class HikingApp extends StatelessWidget {
  const HikingApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Decentralized Hiking AI',
      debugShowCheckedModeBanner: false,
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.green),
        useMaterial3: true,
      ),
      home: const HomePage(),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  Component1DashboardController? _c1Controller;

  @override
  void initState() {
    super.initState();
    final sensorDataSource = SensorDataSource();
    final terrainDataSource = TFLiteTerrainDataSource();
    final repository = Component1TerrainRepositoryImpl(
      sensorDataSource: sensorDataSource,
      terrainDataSource: terrainDataSource,
    );
    const service = Component1TerrainService();
    final useCase = Component1TerrainUseCase(
      repository: repository,
      service: service,
    );
    _c1Controller = Component1DashboardController(
      loadAssessment: () async {
        final result = await useCase.execute(
          bodyWeightKg: _demoBodyWeightKg,
          loadKg: _demoLoadKg,
        );
        final snapshot = result.snapshot;
        if (snapshot == null) {
          throw result.error ??
              StateError('Terrain assessment returned no result.');
        }
        return snapshot;
      },
    );
  }

  @override
  void dispose() {
    _c1Controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('Decentralized Hiking AI'),
        backgroundColor: Colors.green,
        foregroundColor: Colors.white,
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Center(
              child: Column(
                children: [
                  Icon(Icons.hiking, size: 72, color: Colors.green),
                  SizedBox(height: 12),
                  Text(
                    'Welcome to Hiking AI',
                    style: TextStyle(fontSize: 24, fontWeight: FontWeight.bold),
                  ),
                  SizedBox(height: 6),
                  Text(
                    'Intelligent offline hiking support & safety',
                    style: TextStyle(fontSize: 14, color: Colors.grey),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 28),
            _FeatureCard(
              title: 'Component 1: Terrain & Exertion',
              subtitle: 'Live sensor classification, Pandolf metabolic model & PDR tracking',
              icon: Icons.terrain,
              color: Colors.teal,
              onTap: () {
                if (_c1Controller != null) {
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (_) => Component1DashboardScreen(
                        controller: _c1Controller!,
                      ),
                    ),
                  );
                }
              },
            ),
            const SizedBox(height: 14),
            _FeatureCard(
              title: 'AI Hiking Assistant (Offline RAG)',
              subtitle: 'Offline knowledge base, natural query answering & emergency guidance',
              icon: Icons.psychology,
              color: Colors.green.shade700,
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const HikingAssistantDemoScreen(),
                  ),
                );
              },
            ),
            const SizedBox(height: 14),
            _FeatureCard(
              title: 'Component 4: Crowd & Destination Planning',
              subtitle: 'Park overview, trail capacity forecasting, and entry slot passes',
              icon: Icons.groups,
              color: Colors.orange.shade800,
              onTap: () {
                Navigator.of(context).push(
                  MaterialPageRoute(
                    builder: (_) => const Component4Home(),
                  ),
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _FeatureCard extends StatelessWidget {
  final String title;
  final String subtitle;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;

  const _FeatureCard({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.color,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return Card(
      elevation: 2,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      child: InkWell(
        borderRadius: BorderRadius.circular(12),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Row(
            children: [
              CircleAvatar(
                radius: 26,
                backgroundColor: color.withValues(alpha: 0.15),
                child: Icon(icon, color: color, size: 28),
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: const TextStyle(
                        fontSize: 16,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      subtitle,
                      style: TextStyle(
                        fontSize: 13,
                        color: Colors.grey.shade700,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(Icons.arrow_forward_ios, size: 16, color: Colors.grey),
            ],
          ),
        ),
      ),
    );
  }
}

class HikingAssistantDemoScreen extends StatefulWidget {
  const HikingAssistantDemoScreen({super.key});

  @override
  State<HikingAssistantDemoScreen> createState() =>
      _HikingAssistantDemoScreenState();
}

class _HikingAssistantDemoScreenState extends State<HikingAssistantDemoScreen> {
  OfflineKnowledgeDatabase? _database;
  LocalLlmGenerationService? _localLlm;
  HybridRagService? _ragService;
  bool _loading = true;
  String? _errorMessage;

  @override
  void initState() {
    super.initState();
    unawaited(_initAssistant());
  }

  Future<void> _initAssistant() async {
    final db = OfflineKnowledgeDatabase();
    _database = db;

    try {
      await db.database;

      const modelPath =
          '/data/user/0/com.mirshadahamed.decentralized_hiking_ai/files/Qwen3.5-0.8B-Q4_0.gguf';
      LocalLlmGenerationService? llm;
      try {
        final candidateLlm = LocalLlmGenerationService(
          modelPath: modelPath,
          maxTokens: 72,
        );
        final loaded = await candidateLlm.initialize();
        if (loaded) {
          llm = candidateLlm;
          _localLlm = candidateLlm;
        }
      } catch (_) {
        // Fall back gracefully to retrieval without LLM
      }

      final ragService = HybridRagService(
        database: db,
        contextBuilder: RagContextBuilder(database: db),
        localizationFilter: const RagLocalizationFilter(),
        localLlmGenerationService: llm,
      );

      if (!mounted) return;
      setState(() {
        _ragService = ragService;
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _errorMessage = e.toString();
        _loading = false;
      });
    }
  }

  @override
  void dispose() {
    final llm = _localLlm;
    final db = _database;
    _localLlm = null;
    _database = null;

    if (llm != null) {
      unawaited(llm.dispose());
    }
    if (db != null) {
      unawaited(db.close());
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Scaffold(
        body: Center(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              CircularProgressIndicator(),
              SizedBox(height: 16),
              Text('Initializing offline knowledge database…'),
            ],
          ),
        ),
      );
    }

    final ragService = _ragService;
    if (ragService != null) {
      return HikingAssistantScreen(ragService: ragService);
    }

    if (_errorMessage != null) {
      return Scaffold(
        appBar: AppBar(title: const Text('AI Hiking Assistant')),
        body: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Text(
              'Offline database error: $_errorMessage\n\n'
              'Ensure assets/knowledge/offline_hiking_knowledge.db is bundled.',
              textAlign: TextAlign.center,
            ),
          ),
        ),
      );
    }

    return const Scaffold(
      body: Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            CircularProgressIndicator(),
            SizedBox(height: 16),
            Text('Initializing offline knowledge database…'),
          ],
        ),
      ),
    );
  }
}
