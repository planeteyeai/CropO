import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../config/app_env.dart';
import '../constants/app_constants.dart' show FieldModel;
import '../constants/indian_languages.dart';
import '../main.dart' show appLocale;
import 'plot_layer_api.dart';
import 'soil_param_api.dart';
import 'weather_service.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  TODAY'S PLAN SERVICE
//
//  Builds today's task plan from the field's actual live data — soil
//  moisture, soil NPK, water uptake, pest risk, crop growth index, and
//  current weather — then hands all of it to Gemini to write a specific,
//  prioritized plan. If Gemini isn't configured or the call fails, falls
//  back to a rule-based plan built from the same live numbers (still
//  data-driven, just not LLM-worded).
//
//  Results are cached once per plot per calendar day so re-opening the
//  profile screen doesn't re-fetch everything and re-call Gemini every
//  time — call generate(forceRefresh: true) for a manual refresh.
// ═══════════════════════════════════════════════════════════════════════════

class PlanTask {
  final String time;
  final String emoji;
  final String category; // Monitoring | Irrigation | Nutrition | Pest Control | Analytics | Record
  final String task;

  const PlanTask({
    required this.time,
    required this.emoji,
    required this.category,
    required this.task,
  });

  Map<String, dynamic> toJson() =>
      {'time': time, 'emoji': emoji, 'category': category, 'task': task};

  factory PlanTask.fromJson(Map<String, dynamic> j) => PlanTask(
    time: (j['time'] ?? '').toString(),
    emoji: (j['emoji'] ?? '📌').toString(),
    category: (j['category'] ?? 'General').toString(),
    task: (j['task'] ?? '').toString(),
  );
}

class TodaysPlanResult {
  final List<PlanTask> tasks;
  final bool aiGenerated; // true = Gemini wrote it; false = rule-based fallback
  final DateTime generatedAt;
  /// From GET /api/recommendations/today-plan `data.title` (e.g. TODAY'S PLAN).
  final String title;
  /// From `data.subtitle` (e.g. Built from live field data).
  final String subtitle;
  /// From `data.section_title` (e.g. CropO's Daily Tasks).
  final String sectionTitle;
  /// ISO language code the plan was generated for (`hi`, `mr`, …).
  final String language;

  const TodaysPlanResult({
    required this.tasks,
    required this.aiGenerated,
    required this.generatedAt,
    this.title = "TODAY'S PLAN",
    this.subtitle = 'Built from live field data',
    this.sectionTitle = "CropO's Daily Tasks",
    this.language = 'en',
  });

  Map<String, dynamic> toJson() => {
    'tasks': tasks.map((t) => t.toJson()).toList(),
    'aiGenerated': aiGenerated,
    'generatedAt': generatedAt.toIso8601String(),
    'title': title,
    'subtitle': subtitle,
    'sectionTitle': sectionTitle,
    'language': language,
  };

  factory TodaysPlanResult.fromJson(Map<String, dynamic> j) => TodaysPlanResult(
    tasks: (j['tasks'] as List)
        .map((e) => PlanTask.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList(),
    aiGenerated: j['aiGenerated'] as bool? ?? false,
    generatedAt: DateTime.tryParse(j['generatedAt'] as String? ?? '') ?? DateTime.now(),
    title: (j['title'] ?? "TODAY'S PLAN").toString(),
    subtitle: (j['subtitle'] ?? 'Built from live field data').toString(),
    sectionTitle: (j['sectionTitle'] ?? "CropO's Daily Tasks").toString(),
    language: IndianLanguages.normalize(j['language']?.toString()),
  );
}

/// Live field data pulled from the existing APIs, gathered once per
/// generate() call. Every field is nullable — a slow/failing endpoint
/// simply means that part of the picture is left out of the plan rather
/// than blocking the whole thing.
class _FieldSnapshot {
  double? soilMoisturePct;
  double? waterOkPct;
  double? waterLowPct;
  double? pestRiskPct;
  double? growthScore; // 0..1
  double? soilN, soilP, soilK; // mg/kg
  WeatherData? weather;
}

class TodaysPlanService {
  /// Dedicated prefs cache — never written into Farm Diary. Diary stays for
  /// manual farmer entries + numeric auto-logs (NPK, moisture, etc.).
  static const _cacheKey = 'todays_plan_cache_v2';

  static String _dayKey(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2, '0')}-${d.day.toString().padLeft(2, '0')}';

  static String _langKey([String? language]) =>
      IndianLanguages.normalize(language ?? appLocale.value.languageCode);

  static String _cacheSlot(String plot, [String? language]) =>
      '$_cacheKey:${_dayKey(DateTime.now())}:$plot:${_langKey(language)}';

  /// Reads today's plan from the local plan cache (no diary, no network).
  static Future<TodaysPlanResult?> peekCached(String plotName, {String? language}) async {
    final plot = plotName.trim();
    if (plot.isEmpty) return null;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cacheSlot(plot, language));
      if (raw == null || raw.isEmpty) return null;
      return TodaysPlanResult.fromJson(
          Map<String, dynamic>.from(jsonDecode(raw) as Map));
    } catch (_) {
      return null;
    }
  }

  /// Persists today's plan outside Farm Diary so AI suggestions never appear
  /// as diary entries. Overwrites any previous plan for this plot + language today.
  static Future<void> _saveToCache(String plotName, TodaysPlanResult result) async {
    final plot = plotName.trim();
    if (plot.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cacheSlot(plot, result.language), jsonEncode(result.toJson()));
    } catch (_) {
      // Best-effort — plan still displays for this session.
    }
  }

  static const _categoryEmoji = {
    'Monitoring': '🔍',
    'Irrigation': '💧',
    'Nutrition': '🌱',
    'Pest Control': '🐛',
    'Analytics': '📊',
    'Record': '📓',
  };

  /// Today's Plan from GET /api/recommendations/today-plan on the SAR API.
  /// Shape matches Swagger: status/data.tasks[{time,category,description}].
  static Future<TodaysPlanResult?> _fetchSarPlan(
    String plot, {
    bool forceRefresh = false,
    String? language,
  }) async {
    if (plot.isEmpty) return null;
    final langCode = _langKey(language);
    // Swagger accepts codes (`hi`) and names (`Hindi`); prefer code to match docs.
    final uri = Uri.parse('${AppEnv.plotLayerBaseUrl}/api/recommendations/today-plan')
        .replace(queryParameters: {
      'plot_name': plot,
      'force_refresh': forceRefresh ? 'true' : 'false',
      'language': langCode,
      'wait_for_ai': 'true',
    });
    final res = await http
        .get(uri, headers: AppEnv.jsonHeaders())
        .timeout(const Duration(seconds: 90));
    if (res.statusCode != 200) return null;
    final j = jsonDecode(res.body);
    if (j is! Map) return null;
    final body = Map<String, dynamic>.from(j);
    final status = (body['status'] ?? body['ai_status'] ?? '').toString().toLowerCase();
    if (status.isNotEmpty && status != 'ready' && body['data'] == null) {
      return null;
    }
    final data = body['data'] is Map
        ? Map<String, dynamic>.from(body['data'] as Map)
        : body;
    final rawTasks = data['tasks'];
    if (rawTasks is! List || rawTasks.isEmpty) return null;
    final tasks = <PlanTask>[];
    for (final item in rawTasks) {
      if (item is! Map) continue;
      final row = Map<String, dynamic>.from(item);
      final category = (row['category'] ?? 'General').toString();
      final description =
          (row['description'] ?? row['task'] ?? row['text'] ?? '').toString().trim();
      if (description.isEmpty) continue;
      tasks.add(PlanTask(
        time: (row['time'] ?? '').toString(),
        emoji: (row['emoji'] ?? _categoryEmoji[category] ?? '📌').toString(),
        category: category,
        task: description,
      ));
    }
    if (tasks.isEmpty) return null;
    return TodaysPlanResult(
      tasks: tasks,
      aiGenerated: body['ai_generated'] == true ||
          body['ai_status']?.toString() == 'ready' ||
          status == 'ready',
      generatedAt: DateTime.tryParse(body['generated_at']?.toString() ?? '') ??
          DateTime.now(),
      title: (data['title'] ?? "TODAY'S PLAN").toString(),
      subtitle: (data['subtitle'] ?? 'Built from live field data').toString(),
      sectionTitle: (data['section_title'] ?? "CropO's Daily Tasks").toString(),
      language: langCode,
    );
  }

  /// Generates (or returns today's cached) plan for [field].
  static Future<TodaysPlanResult> generate({
    required FieldModel field,
    bool forceRefresh = false,
    String? language,
  }) async {
    final plot = field.plotNameForAnalysis.trim();
    final langCode = _langKey(language);

    if (!forceRefresh) {
      final cached = await peekCached(plot, language: langCode);
      if (cached != null && cached.language == langCode) return cached;
    }

    TodaysPlanResult result;
    try {
      final fromApi = await _fetchSarPlan(
        plot,
        forceRefresh: forceRefresh,
        language: langCode,
      );
      if (fromApi != null) {
        result = fromApi;
      } else {
        result = await _localPlan(field, language: langCode);
      }
    } catch (_) {
      result = await _localPlan(field, language: langCode);
    }

    // Cache only — do NOT write AI plan text into Farm Diary.
    await _saveToCache(plot, result);
    return result;
  }

  static Future<TodaysPlanResult> _localPlan(
    FieldModel field, {
    String? language,
  }) async {
    final langCode = _langKey(language);
    final snapshot = await _gatherSnapshot(field);
    try {
      final aiTasks = await _askGemini(field, snapshot, language: langCode);
      if (aiTasks != null && aiTasks.isNotEmpty) {
        return TodaysPlanResult(
          tasks: aiTasks,
          aiGenerated: true,
          generatedAt: DateTime.now(),
          language: langCode,
        );
      }
    } catch (_) {}
    return TodaysPlanResult(
      tasks: _ruleBasedPlan(field, snapshot),
      aiGenerated: false,
      generatedAt: DateTime.now(),
      language: langCode,
    );
  }

  // ── Gather real-time field data ──────────────────────────────────────────
  static Future<_FieldSnapshot> _gatherSnapshot(FieldModel field) async {
    final snap = _FieldSnapshot();
    final plot = field.plotNameForAnalysis.trim();
    final today = DateTime.now().toString().split(' ')[0];

    final jobs = <Future<void>>[];

    if (plot.isNotEmpty) {
      jobs.add(SoilMoistureApi.fetch(plot)
          .then((r) { snap.soilMoisturePct = r.avgMoisture; })
          .catchError((_) {}));

      jobs.add(PlotLayerApi.fetchWater(plot)
          .then((r) {
            snap.waterOkPct = r.waterOkPct;
            snap.waterLowPct = (r.pixelSummary?['less_pixel_percentage'] as num?)?.toDouble();
          })
          .catchError((_) {}));

      jobs.add(PlotLayerApi.fetchGrowth(plot)
          .then((r) { snap.growthScore = r.growthScore; })
          .catchError((_) {}));

      jobs.add(PlotLayerApi.fetchPest(plot, today)
          .then((r) { snap.pestRiskPct = r.pestRiskPct; })
          .catchError((_) {}));

      jobs.add(SoilParamApi.fetchNpk(
            plotName: plot,
            plantationDate: field.plantationDate,
            endDate: today,
          )
          .then((r) {
            snap.soilN = r.soilN;
            snap.soilP = r.soilP;
            snap.soilK = r.soilK;
          })
          .catchError((_) {}));
    }

    if (field.center.length >= 2) {
      jobs.add(WeatherService.fetchByCoords(field.center[0], field.center[1])
          .then((w) { snap.weather = w; })
          .catchError((_) {}));
    }

    // Give every source a fair chance, but never let one slow endpoint hold
    // up the whole plan — whatever hasn't answered in time is just left null.
    await Future.wait(jobs).timeout(const Duration(seconds: 25), onTimeout: () => []);

    return snap;
  }

  // ── Ask Gemini to turn the snapshot into a worded daily plan ─────────────
  static Future<List<PlanTask>?> _askGemini(
    FieldModel field,
    _FieldSnapshot s, {
    String? language,
  }) async {
    final apiKey = AppEnv.geminiApiKey;
    if (apiKey.isEmpty) return null;

    final prompt = _buildPrompt(field, s, language: language);
    final url = AppEnv.geminiGenerateContentUrl(model: 'gemini-2.5-flash');

    final r = await http.post(
      Uri.parse(url),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'contents': [
          {
            'parts': [
              {'text': prompt},
            ],
          },
        ],
        'generationConfig': {'temperature': 0.4, 'maxOutputTokens': 900},
      }),
    ).timeout(const Duration(seconds: 25));

    if (r.statusCode != 200) return null;

    final decoded = jsonDecode(r.body);
    final text = decoded['candidates']?[0]?['content']?['parts']?[0]?['text'] as String?;
    if (text == null || text.trim().isEmpty) return null;

    // Gemini sometimes wraps JSON in ```json fences despite instructions —
    // strip those defensively before decoding.
    final cleaned = text.trim()
        .replaceAll(RegExp(r'^```(json)?', multiLine: true), '')
        .replaceAll('```', '')
        .trim();

    final parsed = jsonDecode(cleaned);
    if (parsed is! List) return null;

    final tasks = parsed
        .whereType<Map>()
        .map((e) => PlanTask.fromJson(Map<String, dynamic>.from(e)))
        .where((t) => t.task.trim().isNotEmpty)
        .toList();

    return tasks.isEmpty ? null : tasks;
  }

  static String _buildPrompt(FieldModel field, _FieldSnapshot s, {String? language}) {
    final lines = <String>[];
    lines.add('Crop: ${field.crop}${(field.cropVariety ?? '').isNotEmpty ? ' (${field.cropVariety})' : ''}');
    lines.add('Growth stage: ${field.stage}');
    if ((field.plantationDate ?? '').isNotEmpty) lines.add('Plantation date: ${field.plantationDate}');
    lines.add('Field area: ${field.area}');
    if ((field.irrigationType ?? '').isNotEmpty) lines.add('Irrigation type: ${field.irrigationType}');

    if (s.soilMoisturePct != null) {
      lines.add('Soil moisture: ${s.soilMoisturePct!.toStringAsFixed(1)}% (optimal range is 60-80%)');
    }
    if (s.soilN != null && s.soilP != null && s.soilK != null) {
      lines.add('Soil NPK: N ${s.soilN!.toStringAsFixed(0)} mg/kg, '
          'P ${s.soilP!.toStringAsFixed(0)} mg/kg, K ${s.soilK!.toStringAsFixed(0)} mg/kg');
    }
    if (s.waterOkPct != null) {
      lines.add('Water uptake: ${s.waterOkPct!.toStringAsFixed(0)}% of the field is adequately watered'
          '${s.waterLowPct != null ? ', ${s.waterLowPct!.toStringAsFixed(0)}% is under-watered' : ''}');
    }
    if (s.pestRiskPct != null) {
      lines.add('Pest/disease risk: ${s.pestRiskPct!.toStringAsFixed(1)}% of the field shows stress signals '
          '(chewing, fungal, sucking pests, wilt, or soil-borne disease)');
    }
    if (s.growthScore != null) {
      // Live NDVI growth may already be 0–100 from some APIs; normalize display.
      final score = s.growthScore! <= 1.0 ? s.growthScore! * 100 : s.growthScore!;
      lines.add('Crop health index (satellite NDVI-based): ${score.toStringAsFixed(0)}/100');
    }
    if (s.weather != null) {
      final w = s.weather!;
      lines.add('Current weather: ${w.tempC.toStringAsFixed(1)}°C, humidity ${w.humidity}%, '
          'wind ${w.windSpeedMs.toStringAsFixed(1)} m/s'
          '${w.externalSolarRadiationWm2 != null ? ', solar radiation ${w.externalSolarRadiationWm2!.toStringAsFixed(0)} W/m²' : ''}, '
          'conditions: ${w.description}');
      if ((w.rainMmLastHour ?? 0) > 0) {
        lines.add('Rain in the last hour: ${w.rainMmLastHour!.toStringAsFixed(1)} mm');
      }
    }

    final langName = IndianLanguages.apiParam(language);
    return '''
You are an agricultural planning assistant inside the CropO app, helping an Indian smallholder farmer plan today's work.

FIELD DATA (live, right now):
${lines.map((l) => '- $l').join('\n')}

INSTRUCTIONS:
- Write every task description in $langName only (the farmer's selected app language).
- Produce 5 to 7 tasks spread across a normal farm work day, roughly 6:00 AM to 6:00 PM.
- Base every task on the actual data above. If pest risk is elevated, include scouting/treatment. If soil moisture is low, include irrigation with the actual percentage. If NPK looks low for this crop and stage, suggest a fertilizer top-up naming the specific nutrient. If wind/humidity are favorable, suggest a spray window; if not, say to wait. If everything looks healthy, say so plainly and suggest routine monitoring instead of inventing a problem.
- Each task must be ONE short, specific, actionable sentence — something the farmer can literally go do — and should cite the relevant number from the data where relevant.
- Do not invent data that isn't listed above. If a data point is missing, don't reference it.
- Use only these categories: Monitoring, Irrigation, Nutrition, Pest Control, Analytics, Record.
- Respond with ONLY a raw JSON array — no markdown code fences, no commentary before or after — in exactly this shape:
[{"time":"6:00 AM","emoji":"🌅","category":"Monitoring","task":"..."}]
''';
  }

  // ── Rule-based fallback plan (used when Gemini is unavailable/fails) ─────
  // Still built entirely from the live snapshot — just template-worded
  // instead of LLM-worded.
  static List<PlanTask> _ruleBasedPlan(FieldModel field, _FieldSnapshot s) {
    final crop = field.crop;
    final tasks = <PlanTask>[];

    tasks.add(PlanTask(
      time: '6:00 AM', emoji: '🌅', category: 'Monitoring',
      task: 'Morning field walk — inspect $crop for visible stress or pest signs.',
    ));

    if (s.pestRiskPct != null) {
      if (s.pestRiskPct! > 40) {
        tasks.add(PlanTask(
          time: '7:00 AM', emoji: '🐛', category: 'Pest Control',
          task: 'Pest/disease stress detected on ${s.pestRiskPct!.toStringAsFixed(0)}% of the field — '
              'scout the affected zones and apply the recommended treatment today.',
        ));
      } else {
        tasks.add(PlanTask(
          time: '7:00 AM', emoji: '🐛', category: 'Monitoring',
          task: 'Pest risk is low (${s.pestRiskPct!.toStringAsFixed(0)}%) — routine scouting only.',
        ));
      }
    }

    if (s.soilMoisturePct != null) {
      final m = s.soilMoisturePct!;
      if (m < 40) {
        tasks.add(PlanTask(
          time: '8:00 AM', emoji: '💧', category: 'Irrigation',
          task: 'Soil moisture is low at ${m.toStringAsFixed(1)}% — irrigate the root zone today.',
        ));
      } else if (m > 80) {
        tasks.add(PlanTask(
          time: '8:00 AM', emoji: '💧', category: 'Irrigation',
          task: 'Soil moisture is high at ${m.toStringAsFixed(1)}% — hold off irrigation to avoid waterlogging.',
        ));
      } else {
        tasks.add(PlanTask(
          time: '8:00 AM', emoji: '💧', category: 'Irrigation',
          task: 'Soil moisture is optimal at ${m.toStringAsFixed(1)}% — no irrigation needed today.',
        ));
      }
    }

    if (s.soilN != null && s.soilP != null && s.soilK != null) {
      tasks.add(PlanTask(
        time: '9:30 AM', emoji: '🌾', category: 'Nutrition',
        task: 'Soil NPK reading — N ${s.soilN!.toStringAsFixed(0)}, P ${s.soilP!.toStringAsFixed(0)}, '
            'K ${s.soilK!.toStringAsFixed(0)} mg/kg — plan a fertilizer top-up if any is below target for $crop.',
      ));
    }

    if (s.weather != null) {
      final w = s.weather!;
      final goodSprayWindow = w.windSpeedMs < 3.5 && w.humidity < 85;
      tasks.add(PlanTask(
        time: '11:00 AM', emoji: goodSprayWindow ? '🌿' : '🌬️',
        category: goodSprayWindow ? 'Nutrition' : 'Monitoring',
        task: goodSprayWindow
            ? 'Good spray window right now — wind ${w.windSpeedMs.toStringAsFixed(1)} m/s, humidity ${w.humidity}%.'
            : 'Wind/humidity aren\'t ideal for spraying yet (${w.windSpeedMs.toStringAsFixed(1)} m/s, ${w.humidity}% RH) — recheck later today.',
      ));
    }

    if (s.growthScore != null) {
      tasks.add(PlanTask(
        time: '2:00 PM', emoji: '📊', category: 'Analytics',
        task: 'Crop health index is ${(s.growthScore! * 100).toStringAsFixed(0)}/100 — '
            'review the satellite growth trend for $crop.',
      ));
    }

    tasks.add(const PlanTask(
      time: '6:00 PM', emoji: '📝', category: 'Record',
      task: "Evening — log today's field observations in your diary.",
    ));

    return tasks;
  }
}
