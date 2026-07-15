import 'dart:convert';
import 'dart:math' show Random, pi, sin, cos;
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../constants/app_strings.dart';
import 'package:fl_chart/fl_chart.dart';
import '../constants/app_constants.dart';
import '../config/app_env.dart';
import '../services/weather_service.dart';
import '../services/plot_layer_api.dart';
import '../services/soil_param_api.dart';
import '../services/water_remain_api.dart';
import '../services/fertilizer_schedule_service.dart';
import '../services/diary_service.dart';
import '../services/api_service.dart' show ApiService;
import 'ai_recommendation_centre.dart';
import 'alert_feed_screen.dart' show ActionableAlert;
import 'market_storage_screen.dart';

// ── Global applied-recommendations store (survives panel navigation) ────────
// Key = recommendation title. Value = applied timestamp string.
final Map<String, String> appliedRecommendations = {};
/// Keys of Today's Plan tasks the farmer has marked done today (session-
/// persistent, same pattern as appliedRecommendations above). Key format:
/// "yyyy-mm-dd|task text" so yesterday's completions don't carry over.
final Set<String> completedRoutineTasks = {};


// ═══════════════════════════════════════════════════════════════════════════
//  FARM INSIGHTS  —  Live data from PlotLayerApi + WeatherService
// ═══════════════════════════════════════════════════════════════════════════

class InsightsFullScreen extends StatefulWidget {
  final SoilData soilData;
  final double? fieldLat;
  final double? fieldLon;
  final String? plotName;
  /// 'moisture' | 'water' | 'pest' | null
  final String? initialSection;
  /// Full field model — used to open AI Recommendation Centre
  final FieldModel? field;
  /// Actionable alerts passed through to AI Recommendation Centre
  final List<ActionableAlert> actionableAlerts;

  const InsightsFullScreen({
    super.key,
    required this.soilData,
    this.fieldLat,
    this.fieldLon,
    this.plotName,
    this.initialSection,
    this.field,
    this.actionableAlerts = const [],
  });

  /// Pushes the Soil Nutrients detail screen DIRECTLY — no InsightsFullScreen
  /// appears. Builds the insight map from the basic soil data available on
  /// the dashboard so no extra API call is needed.
  static void pushNutrientDetail(BuildContext context, {
    required SoilData soilData,
    String plotName = '',
    String crop = '',
    List<ActionableAlert> actionableAlerts = const [],
  }) {
    final n = soilData.nitrogen;
    final p = soilData.phosphorus;
    final k = soilData.potassium;
    final ph = soilData.ph;
    final oc = soilData.oc;
    final nFrac = (n / 500.0).clamp(0.0, 1.0);
    final pFrac = (p / 200.0).clamp(0.0, 1.0);
    final kFrac = (k / 400.0).clamp(0.0, 1.0);
    final progress = (nFrac * 0.5 + pFrac * 0.3 + kFrac * 0.2);

    String status; Color statusColor; String detail; String action;
    if (progress > 0.70) {
      status = 'RICH'; statusColor = const Color(0xFF1B5E20);
      detail = 'N: ${n.toStringAsFixed(0)}, P: ${p.toStringAsFixed(0)}, K: ${k.toStringAsFixed(0)} kg/ha. pH ${ph.toStringAsFixed(1)} — optimal.';
      action = 'Healthy levels. Maintain standard schedule.';
    } else if (progress > 0.40) {
      status = 'READY'; statusColor = const Color(0xFF2E7D32);
      detail = 'N: ${n.toStringAsFixed(0)}, P: ${p.toStringAsFixed(0)}, K: ${k.toStringAsFixed(0)} kg/ha. pH ${ph.toStringAsFixed(1)}.';
      action = 'Nitrogen top-dressing (Urea 46%) within 7 days.';
    } else {
      status = 'LOW'; statusColor = const Color(0xFFF57F17);
      detail = 'N: ${n.toStringAsFixed(0)}, P: ${p.toStringAsFixed(0)}, K: ${k.toStringAsFixed(0)} kg/ha. pH ${ph.toStringAsFixed(1)} — intervene now.';
      action = 'Apply NPK 20:20:20 immediately. Check pH 6.0–7.5.';
    }

    final insight = <String, dynamic>{
      'label': 'Fertilizer',
      'status': status,
      'statusColor': statusColor,
      'bg': const Color(0xFFE8F5E9),
      'icon': '🌾',
      'color': const Color(0xFF2E7D32),
      'gradColors': <Color>[const Color(0xFF2E7D32), const Color(0xFF66BB6A)],
      'progress': progress,
      'title': 'Nutrients Uptake',
      'detail': detail,
      'action': action,
      'rawValue': progress,
      'loading': false,
      'apiType': 'nutrient',
    };

    Navigator.of(context).push(PageRouteBuilder(
      pageBuilder: (_, __, ___) => FieldDetailScreen(
        insight:          insight,
        weather:          null,
        soilData:         soilData,
        plotName:         plotName,
        crop:             crop,
        actionableAlerts: actionableAlerts,
      ),
      transitionsBuilder: (_, anim, __, page) => SlideTransition(
        position: Tween<Offset>(
          begin: const Offset(0, 1), end: Offset.zero,
        ).animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic)),
        child: page,
      ),
      transitionDuration: const Duration(milliseconds: 340),
      reverseTransitionDuration: const Duration(milliseconds: 250),
    ));
  }

  @override
  State<InsightsFullScreen> createState() => _InsightsFullScreenState();
}

class _InsightsFullScreenState extends State<InsightsFullScreen>
    with TickerProviderStateMixin {

  // ── Live data ─────────────────────────────────────────────────────────────
  WeatherData?        _weather;
  TempForecastResult? _tempForecast;  // hourly + 7-day from TemperatureApi
  bool _tempLoading = true;
  PlotLayerResponse?  _waterData;   // irrigation / NDWI
  PlotLayerResponse?  _pestData;    // pest analysis
  SoilNpkResult?      _npkData;     // nitrogen, phosphorus, potassium
  SoilAnalysisResult? _analysisData;// pH, CEC, OC
  bool _weatherLoading  = true;
  bool _waterLoading    = true;
  bool _pestLoading     = true;
  bool _nutrientLoading = true;
  String? _waterError;
  String? _pestError;

  // ── Water Remain API (POST /water-remain-per-day) ───────────────────────
  WaterRemainResult? _waterRemain;
  bool   _waterRemainLoading = true;
  String? _waterRemainError;
  /// Index of the selected day in the timeline (for hourly chart).
  int    _selectedDayIdx = -1;

  // ── Soil moisture API state ─────────────────────────────────────────────
  SoilMoistureResult? _soilMoisture;
  bool _soilLoading = true;
  String? _soilError;

  // ── Soil chart controls ──────────────────────────────────────────────────
  final int _rangeDays = 7;                          // fixed 7 days
  late AnimationController _chartDrawCtrl;     // line draw-in animation
  late Animation<double>   _chartDrawAnim;
  late AnimationController _rippleCtrl;        // water ripple animation
  late AnimationController _pulseCtrl;         // dot pulse animation
  late Animation<double>   _pulseAnim;

  // Drag-to-dismiss
  double _dragOffset = 0;
  bool _isDragging = false;

  // Entry animations
  late AnimationController _entryCtrl;
  late List<Animation<double>> _fadeAnims;
  late List<Animation<Offset>> _slideAnims;
  late AnimationController _counterCtrl;
  int? _touchedIndex;
  final ScrollController _scrollCtrl = ScrollController();
  final GlobalKey _soilSummaryKey = GlobalKey();

  @override
  void initState() {
    super.initState();
    _loadAll();
    _entryCtrl = AnimationController(vsync: this,
        duration: const Duration(milliseconds: 1000))..forward();
    _fadeAnims = List.generate(9, (i) {
      final s = i * 0.10, e = (s + 0.45).clamp(0.0, 1.0);
      return Tween<double>(begin: 0, end: 1).animate(
          CurvedAnimation(parent: _entryCtrl,
              curve: Interval(s, e, curve: Curves.easeOut)));
    });
    _slideAnims = List.generate(9, (i) {
      final s = i * 0.10, e = (s + 0.45).clamp(0.0, 1.0);
      return Tween<Offset>(begin: const Offset(0, 0.22), end: Offset.zero)
          .animate(CurvedAnimation(parent: _entryCtrl,
          curve: Interval(s, e, curve: Curves.easeOutCubic)));
    });
    _counterCtrl = AnimationController(vsync: this,
        duration: const Duration(milliseconds: 1500))..forward();

    // Soil chart animations
    _chartDrawCtrl = AnimationController(vsync: this,
        duration: const Duration(milliseconds: 900))..forward();
    _chartDrawAnim = CurvedAnimation(parent: _chartDrawCtrl,
        curve: Curves.easeInOut);
    _rippleCtrl = AnimationController(vsync: this,
        duration: const Duration(seconds: 3))..repeat();
    _pulseCtrl = AnimationController(vsync: this,
        duration: const Duration(milliseconds: 1200))..repeat(reverse: true);
    _pulseAnim = Tween<double>(begin: 0.0, end: 1.0).animate(
        CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut));

    // Auto-open detail screen if coming from popup tap
    if (widget.initialSection != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        final insights = _buildInsights();
        Map<String, dynamic>? target;
        switch (widget.initialSection) {
          case 'water':   target = insights[0]; break;
          case 'pest':    target = insights[1]; break;
          case 'fertilizer': target = insights.firstWhere(
              (i) => (i['label'] as String? ?? '').toLowerCase().contains('fertil'),
              orElse: () => insights.length > 2 ? insights[2] : insights[0]); break;
          case 'moisture': // Soil Summary — scroll to the soil moisture chart
            Future.delayed(const Duration(milliseconds: 600), () {
              if (!mounted) return;
              final ctx = _soilSummaryKey.currentContext;
              if (ctx != null) {
                Scrollable.ensureVisible(ctx,
                  duration: const Duration(milliseconds: 500),
                  curve: Curves.easeInOut,
                );
              }
            });
            return; // don't push a detail screen for moisture
        }
        // Push the detail screen immediately on first frame — no visible
        // InsightsFullScreen flash, goes straight to the card detail.
        if (target != null) {
          _openDetailScreen(context, target);
        }
      });
    }
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    _entryCtrl.dispose();
    _counterCtrl.dispose();
    _chartDrawCtrl.dispose();
    _rippleCtrl.dispose();
    _pulseCtrl.dispose();
    super.dispose();
  }

  Future<void> _loadAll() async {
    final lat  = widget.fieldLat ?? 20.5937;
    final lon  = widget.fieldLon ?? 78.9629;
    final plot = widget.plotName ?? '';

    // Soil moisture (SAR Index Mapping API)
    _loadSoilMoisture();

    // Weather (for Micro-Climate)
    WeatherService.fetchByCoords(lat, lon).then((d) {
      if (mounted) setState(() { _weather = d; _weatherLoading = false; });
    }).catchError((_) {
      if (mounted) setState(() { _weatherLoading = false; });
    });

    // Temperature API — hourly today + 7-day forecast
    TemperatureApi.fetch(lat, lon).then((r) {
      if (mounted) setState(() { _tempForecast = r; _tempLoading = false; });
    }).catchError((_) {
      if (mounted) setState(() { _tempLoading = false; });
    });

    // Water uptake → Irrigation Depth Analysis (existing NDWI layer)
    if (plot.isNotEmpty) {
      PlotLayerApi.fetchWater(plot).then((r) {
        if (mounted) setState(() { _waterData = r; _waterLoading = false; });
      }).catchError((e) {
        if (mounted) setState(() { _waterError = ApiService.friendlyError(e); _waterLoading = false; });
      });

      // Water balance (POST /water-remain-per-day) — needs the full field model
      if (widget.field != null) {
        WaterBalanceApi.fetch(widget.field!).then((r) {
          if (mounted) {
            setState(() {
            _waterRemain = r;
            _waterRemainLoading = false;
            // Default to the last day so the hourly chart shows today
            _selectedDayIdx = r.timeSeries.isNotEmpty
                ? r.timeSeries.length - 1 : -1;
          });
          }
          if (r.timeSeries.isNotEmpty) {
            final latest = r.timeSeries.last;
            DiaryService.logIfChanged(
              category: DiaryCategory.waterBalance,
              title: 'Water balance updated',
              detail: '${(latest.waterRemainLiters / 1000).toStringAsFixed(1)} kL remaining, '
                  'ETo ${latest.averageEtoMm.toStringAsFixed(2)} mm',
            );
          }
        }).catchError((e) {
          if (mounted) {
            setState(() {
            _waterRemainError = ApiService.friendlyError(e);
            _waterRemainLoading = false;
          });
          }
        });
      } else {
        setState(() => _waterRemainLoading = false);
      }

      // Nutrient Uptake → POST /required-n/{plot_name}
      final today = DateTime.now().toString().split(' ')[0];
      final pDate = widget.field?.plantationDate?.trim();
      final plantationForApi =
          (pDate != null && pDate.isNotEmpty) ? pDate : null;
      SoilParamApi.fetchNpk(
        plotName: plot,
        plantationDate: plantationForApi,
        endDate: today,
      ).then((r) {
        if (mounted) setState(() { _npkData = r; });
        DiaryService.logIfChanged(
          category: DiaryCategory.soilNpk,
          title: 'Soil NPK updated',
          detail: 'N: ${r.soilN.toStringAsFixed(0)}, P: ${r.soilP.toStringAsFixed(0)}, '
              'K: ${r.soilK.toStringAsFixed(0)} mg/kg',
        );
      }).catchError((_) {});
      SoilParamApi.fetchAnalysis(
        plotName: plot,
        plantationDate: plantationForApi,
        date: today,
      ).then((r) {
        if (mounted) setState(() { _analysisData = r; _nutrientLoading = false; });
      }).catchError((_) {
        if (mounted) setState(() => _nutrientLoading = false);
      });

      // Pest detection → Entomological Forecast
      PlotLayerApi.fetchPest(plot,
          DateTime.now().toString().split(' ')[0]).then((r) {
        if (mounted) setState(() { _pestData = r; _pestLoading = false; });
      }).catchError((e) {
        if (mounted) setState(() { _pestError = ApiService.friendlyError(e); _pestLoading = false; });
      });
    } else {
      setState(() { _waterLoading = false; _pestLoading = false; });
    }
  }

  // ── Extract mean value [0-1] from a PlotLayerResponse ───────────────────
  // ── Water uptake score from pixel_summary ─────────────────────────────
  // The /wateruptake API returns pixel counts by moisture category:
  //   deficient  → critically low (weight: 0.0)
  //   less        → low moisture   (weight: 0.25)
  //   adequat     → adequate       (weight: 0.75)
  //   excellent   → excellent      (weight: 1.0)
  //   excess      → waterlogged    (weight: 0.5  — too much is also bad)
  // We compute a weighted score 0→1.
  double _extractWaterScore(PlotLayerResponse? r) {
    if (r == null) return 0.35;
    final ps = r.pixelSummary;
    if (ps == null) return 0.35;

    final defPct  = (ps['deficient_pixel_percentage'] as num?)?.toDouble() ?? 0;
    final lessPct = (ps['less_pixel_percentage']       as num?)?.toDouble() ?? 0;
    final adqPct  = (ps['adequat_pixel_percentage']    as num?)?.toDouble() ?? 0;
    final excPct  = (ps['excellent_pixel_percentage']  as num?)?.toDouble() ?? 0;
    final exsPct  = (ps['excess_pixel_percentage']     as num?)?.toDouble() ?? 0;

    final total = defPct + lessPct + adqPct + excPct + exsPct;
    if (total <= 0) return 0.35;

    final score = (defPct * 0.0 + lessPct * 0.25 +
                   adqPct * 0.75 + excPct * 1.0 + exsPct * 0.5) / total;
    return score.clamp(0.0, 1.0);
  }

  // ── Detailed water pixel counts ─────────────────────────────────────────
  Map<String, double> _extractWaterPixelPcts(PlotLayerResponse? r) {
    if (r?.pixelSummary == null) return {};
    final ps = r!.pixelSummary!;
    return {
      'deficient': (ps['deficient_pixel_percentage'] as num?)?.toDouble() ?? 0,
      'less':      (ps['less_pixel_percentage']       as num?)?.toDouble() ?? 0,
      'adequat':   (ps['adequat_pixel_percentage']    as num?)?.toDouble() ?? 0,
      'excellent': (ps['excellent_pixel_percentage']  as num?)?.toDouble() ?? 0,
      'excess':    (ps['excess_pixel_percentage']     as num?)?.toDouble() ?? 0,
      'total':     (ps['total_pixel_count']           as num?)?.toDouble() ?? 0,
    };
  }

  double _extractMean(PlotLayerResponse? r, {double fallback = 0.5}) {
    if (r == null) return fallback;
    final ps = r.pixelSummary;
    if (ps != null) {
      // Check for pest-style risk/score fields
      for (final k in ['mean','avg','average','value','score','pest_score','risk']) {
        if (ps[k] is num) return (ps[k] as num).toDouble().clamp(0.0, 1.0);
      }
    }
    final features = r.raw['features'];
    if (features is List && features.isNotEmpty) {
      double sum = 0; int cnt = 0;
      for (final f in features) {
        final props = f['properties'];
        if (props is Map) {
          for (final k in ['value','mean','score','pest_score','risk']) {
            if (props[k] is num) { sum += (props[k] as num).toDouble(); cnt++; break; }
          }
        }
      }
      if (cnt > 0) return (sum / cnt).clamp(0.0, 1.0);
    }
    return fallback;
  }

  // ── Extract zone values list from PlotLayerResponse ──────────────────────
  List<double> _extractZoneValues(PlotLayerResponse? r, int count, {double fallback = 0.5}) {
    if (r == null) return List.generate(count, (_) => fallback);
    final features = r.raw['features'];
    if (features is List && features.isNotEmpty) {
      final vals = <double>[];
      for (final f in features) {
        final props = f['properties'];
        if (props is Map) {
          for (final k in ['value','mean','score','ndwi','pest_score']) {
            if (props[k] is num) { vals.add((props[k] as num).toDouble().clamp(0.0, 1.0)); break; }
          }
        }
      }
      if (vals.isNotEmpty) return vals.take(count).toList();
    }
    return List.generate(count, (i) => (fallback + (i - count/2) * 0.05).clamp(0.0, 1.0));
  }

  Future<void> _loadSoilMoisture() async {
    final plot = widget.plotName;
    if (plot == null || plot.isEmpty) {
      if (mounted) setState(() { _soilLoading = false; });
      return;
    }
    try {
      final result = await SoilMoistureApi.fetch(plot);
      if (mounted) setState(() { _soilMoisture = result; _soilLoading = false; });
    } catch (e) {
      if (mounted) setState(() { _soilError = ApiService.friendlyError(e); _soilLoading = false; });
    }
  }

  // ── Build insights list from live data ───────────────────────────────────
  List<Map<String, dynamic>> _buildInsights() {
    final waterVal = _extractWaterScore(_waterData);
    final pestVal  = _extractMean(_pestData,  fallback: 0.85);
    final tempC    = _weather?.tempC ?? 29.0;
    final windMs   = _weather?.windSpeedMs ?? 4.0;
    final humidity = _weather?.humidity ?? 65;

    // Water / Irrigation
    final waterPcts = _extractWaterPixelPcts(_waterData);
    final defPct  = waterPcts['deficient'] ?? 0;
    final lessPct = waterPcts['less']      ?? 0;
    final adqPct  = waterPcts['adequat']   ?? 0;
    final excPct  = waterPcts['excellent'] ?? 0;
    final exsPct  = waterPcts['excess']    ?? 0;

    String waterStatus, waterDetail, waterAction;
    Color waterStatusColor;
    if (waterVal < 0.3) {
      waterStatus = 'LOW';
      waterStatusColor = const Color(0xFF0288D1);
      waterDetail = '${lessPct.toStringAsFixed(0)}% low, ${defPct.toStringAsFixed(0)}% deficient. Root zone stress. Irrigate immediately.';
      waterAction = 'Apply ${((1.0 - waterVal) * 25).round()}mm irrigation. Target deficient zones first. Evening 5–7 PM.';
    } else if (waterVal < 0.6) {
      waterStatus = 'MODERATE';
      waterStatusColor = const Color(0xFF0288D1);
      waterDetail = '${adqPct.toStringAsFixed(0)}% adequate, ${lessPct.toStringAsFixed(0)}% low. Trending downward.';
      waterAction = 'Light irrigation 8–12mm within 48h. Avoid overwatering adequate zones.';
    } else if (exsPct > 20) {
      waterStatus = 'EXCESS';
      waterStatusColor = const Color(0xFF1565C0);
      waterDetail = '${exsPct.toStringAsFixed(0)}% excess moisture. Waterlogging and root rot risk.';
      waterAction = 'Stop irrigation. Clear drainage channels. Monitor for fungal disease.';
    } else {
      waterStatus = 'ADEQUATE';
      waterStatusColor = const Color(0xFF2E7D32);
      waterDetail = '${adqPct.toStringAsFixed(0)}% adequate, ${excPct.toStringAsFixed(0)}% excellent. Healthy uptake.';
      waterAction = 'No irrigation today. Recheck in 2–3 days.';
    }
    // Pest
    String pestStatus, pestDetail, pestAction;
    Color pestStatusColor;
    if (pestVal > 0.7) {
      pestStatus = 'HIGH';
      pestStatusColor = const Color(0xFFD32F2F);
      pestDetail = 'High risk ${(pestVal * 100).round()}%. ${tempC.round()}°C favours Aphids & Whitefly.';
      pestAction = 'Scout field now. Apply neem oil. Target boundaries first.';
    } else if (pestVal > 0.4) {
      pestStatus = 'MODERATE';
      pestStatusColor = const Color(0xFFF57C00);
      pestDetail = 'Moderate risk ${(pestVal * 100).round()}%. ${tempC.round()}°C supports pest activity.';
      pestAction = 'Inspect weekly. Prepare biological controls. Avoid spray in high wind.';
    } else {
      pestStatus = 'LOW';
      pestStatusColor = const Color(0xFF2E7D32);
      pestDetail = 'Low activity — risk ${(pestVal * 100).round()}%. Conditions unfavourable for infestation.';
      pestAction = 'Continue routine monitoring. Maintain beneficial insect habitats.';
    }
    // Weather / Micro-Climate
    String climateStatus, climateDetail, climateAction;
    Color climateStatusColor;
    final wCond = _weather?.condition ?? WeatherCondition.clearDay;
    if (wCond == WeatherCondition.rain || wCond == WeatherCondition.thunderstorm) {
      climateStatus = 'WET';
      climateStatusColor = const Color(0xFF0288D1);
      climateDetail = 'Active rain. Humidity $humidity%, wind ${windMs.toStringAsFixed(1)} m/s. Operations disrupted.';
      climateAction = 'Postpone spraying & harvest. Check drainage. Resume after 24h dry.';
    } else if (windMs > 8) {
      climateStatus = 'WINDY';
      climateStatusColor = const Color(0xFFF57C00);
      climateDetail = 'Wind ${windMs.toStringAsFixed(1)} m/s — above spray threshold. ${tempC.round()}°C, humidity $humidity%.';
      climateAction = 'Delay fertiliser/pesticide spray. Secure drip lines. Monitor lodging.';
    } else if (tempC > 38) {
      climateStatus = 'HOT';
      climateStatusColor = const Color(0xFFD32F2F);
      climateDetail = 'Extreme ${tempC.round()}°C. High evapotranspiration. Humidity $humidity%.';
      climateAction = 'Irrigate 5–7 AM only. No field work 11 AM–3 PM.';
    } else {
      climateStatus = 'FAIR';
      climateStatusColor = const Color(0xFFF57C00);
      climateDetail = 'Favourable: ${tempC.round()}°C, humidity $humidity%, wind ${windMs.toStringAsFixed(1)} m/s.';
      climateAction = 'Best spray window: tomorrow 6–10 AM. Low drift risk.';
    }

    return [
      {
        'label': 'Water',
        'status': waterStatus,
        'statusColor': waterStatusColor,
        'bg': const Color(0xFFE3F2FD),
        'icon': '💧',
        'color': const Color(0xFF0288D1),
        'gradColors': [const Color(0xFF0288D1), const Color(0xFF29B6F6)],
        'progress': waterVal,
        'title': 'Irrigation',
        'detail': waterDetail,
        'action': waterAction,
        'rawValue': waterVal,
        'loading': _waterLoading,
        'apiType': 'water',
      },
      {
        'label': 'Pest Risk',
        'status': pestStatus,
        'statusColor': pestStatusColor,
        'bg': const Color(0xFFFFEBEE),
        'icon': '🪲',
        'color': const Color(0xFFD32F2F),
        'gradColors': [const Color(0xFFD32F2F), const Color(0xFFEF5350)],
        'progress': pestVal,
        'title': 'Pest Activity',
        'detail': pestDetail,
        'action': pestAction,
        'riskPct': (pestVal * 100).round(),
        'heatC': tempC.round(),
        'rawValue': pestVal,
        'loading': _pestLoading,
        'apiType': 'pest',
      },
      () {
        // ── Nutrient Uptake — live from POST /required-n ────────────────
        final soilN = _npkData?.soilN ?? (_nutrientLoading ? widget.soilData.nitrogen : 0.0);
        final soilP = _npkData?.soilP ?? (_nutrientLoading ? widget.soilData.phosphorus : 0.0);
        final soilK = _npkData?.soilK ?? (_nutrientLoading ? widget.soilData.potassium : 0.0);
        final ph    = _analysisData?.ph  ?? widget.soilData.ph;
        final oc    = _analysisData?.oc  ?? widget.soilData.oc;

        // Normalise N (0–500), P (0–200), K (0–400) to 0–1 and average
        final nFrac = (soilN / 500.0).clamp(0.0, 1.0);
        final pFrac = (soilP / 200.0).clamp(0.0, 1.0);
        final kFrac = (soilK / 400.0).clamp(0.0, 1.0);
        final progress = (nFrac * 0.5 + pFrac * 0.3 + kFrac * 0.2);

        String status; Color statusColor; String detail; String action;
        if (progress > 0.70) {
          status = 'RICH'; statusColor = const Color(0xFF1B5E20);
          detail = 'N: ${soilN.toStringAsFixed(0)}, P: ${soilP.toStringAsFixed(0)}, K: ${soilK.toStringAsFixed(0)} kg/ha. pH ${ph.toStringAsFixed(1)} — optimal.';
          action = 'Healthy levels. Maintain schedule. Avoid over-fertilisation.';
        } else if (progress > 0.40) {
          status = 'READY'; statusColor = const Color(0xFF2E7D32);
          detail = 'N: ${soilN.toStringAsFixed(0)}, P: ${soilP.toStringAsFixed(0)}, K: ${soilK.toStringAsFixed(0)} kg/ha. pH ${ph.toStringAsFixed(1)}.';
          action = 'Nitrogen top-dressing (Urea 46%) within 7 days.';
        } else {
          status = 'LOW'; statusColor = const Color(0xFFF57F17);
          detail = 'N: ${soilN.toStringAsFixed(0)}, P: ${soilP.toStringAsFixed(0)}, K: ${soilK.toStringAsFixed(0)} kg/ha. pH ${ph.toStringAsFixed(1)} — intervene now.';
          action = 'Apply NPK 20:20:20 immediately. Check pH 6.0–7.5.';
        }

        return {
          'label': 'Fertilizer',
          'status': status,
          'statusColor': statusColor,
          'bg': const Color(0xFFE8F5E9),
          'icon': '🌾',
          'color': const Color(0xFF2E7D32),
          'gradColors': [const Color(0xFF2E7D32), const Color(0xFF66BB6A)],
          'progress': progress,
          'title': 'Nutrients Uptake',
          'detail': detail,
          'action': action,
          'rawValue': progress,
          'loading': _nutrientLoading,
          'apiType': 'nutrient',
        };
      }(),
      {
        'label': 'Weather',
        'status': climateStatus,
        'statusColor': climateStatusColor,
        'bg': const Color(0xFFFFF3E0),
        'icon': _weather == null ? '🌤' : _weatherIcon(_weather!.condition),
        'color': const Color(0xFFF57C00),
        'gradColors': [const Color(0xFFF57C00), const Color(0xFFFFB74D)],
        'progress': _weatherProgress(_weather),
        'title': 'Farm Weather',
        'detail': climateDetail,
        'action': climateAction,
        'rawValue': _weatherProgress(_weather),
        'loading': _weatherLoading,
        'apiType': 'weather',
        'weather': _weather,
      },
    ];
  }

  String _weatherIcon(WeatherCondition c) {
    switch (c) {
      case WeatherCondition.clearDay:          return '☀️';
      case WeatherCondition.clearNight:        return '🌙';
      case WeatherCondition.partlyCloudyDay:   return '⛅';
      case WeatherCondition.partlyCloudyNight: return '🌤';
      case WeatherCondition.cloudy:            return '☁️';
      case WeatherCondition.rain:              return '🌧️';
      case WeatherCondition.thunderstorm:      return '⛈️';
      case WeatherCondition.snow:              return '❄️';
      case WeatherCondition.foggy:             return '🌫️';
    }
  }

  double _weatherProgress(WeatherData? w) {
    if (w == null) return 0.55;
    if (w.condition == WeatherCondition.rain || w.condition == WeatherCondition.thunderstorm) return 0.2;
    if (w.windSpeedMs > 8) return 0.45;
    if (w.tempC > 38) return 0.3;
    return 0.75;
  }

  // ── Recommendations banner ────────────────────────────────────────────────
  List<Map<String, dynamic>> _buildRecommendations() {
    final insights = _buildInsights();
    return [
      {
        'icon': '💧',
        'title': 'Irrigation Alert',
        'text': insights[0]['action'],
        'detail': insights[0]['detail'],
        'priority': 'urgent',
        'color': const Color(0xFF0288D1),
      },
      {
        'icon': '🐛',
        'title': 'Pest Activity',
        'text': insights[1]['action'],
        'detail': insights[1]['detail'],
        'priority': 'high',
        'color': const Color(0xFFD32F2F),
      },
      {
        'icon': '🌾',
        'title': 'Fertilizer Ready',
        'text': insights[2]['action'],
        'detail': insights[2]['detail'],
        'priority': 'medium',
        'color': const Color(0xFF2E7D32),
      },
      {
        'icon': '☀️',
        'title': 'Climate Window',
        'text': insights[3]['action'],
        'detail': insights[3]['detail'],
        'priority': 'low',
        'color': const Color(0xFFF57C00),
      },
    ];
  }

  void _close() => Navigator.of(context).pop();

  void _openDetailScreen(BuildContext context, Map<String, dynamic> insight) {
    Navigator.of(context).push(PageRouteBuilder(
      pageBuilder: (_, __, ___) => FieldDetailScreen(
        insight:             insight,
        weather:             _weather,
        tempForecast:        _tempForecast,
        soilData:            widget.soilData,
        waterData:           _waterData,
        pestData:            _pestData,
        npkData:             _npkData,
        analysisData:        _analysisData,
        plotName:            widget.plotName ?? '',
        crop:                widget.field?.crop ?? '',
        actionableAlerts:    widget.actionableAlerts,
        waterRemain:         _waterRemain,
        waterRemainLoading:  _waterRemainLoading,
        waterRemainError:    _waterRemainError,
      ),
      transitionsBuilder: (_, anim, __, page) {
        final curve = CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
        return SlideTransition(
          position: Tween<Offset>(begin: const Offset(0, 1), end: Offset.zero).animate(curve),
          child: page,
        );
      },
      transitionDuration: const Duration(milliseconds: 380),
      reverseTransitionDuration: const Duration(milliseconds: 280),
    ));
  }

  // ─────────────────────────────────────────────────────────────────────────
  // BUILD
  // ─────────────────────────────────────────────────────────────────────────
  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    final topPad = MediaQuery.of(context).padding.top;
    final insights = _buildInsights();

    return GestureDetector(
      onVerticalDragStart: (_) => setState(() => _isDragging = true),
      onVerticalDragUpdate: (d) {
        if (d.delta.dy > 0) setState(() => _dragOffset += d.delta.dy);
      },
      onVerticalDragEnd: (_) {
        if (_dragOffset > 120) { _close(); return; }
        setState(() { _dragOffset = 0; _isDragging = false; });
      },
      child: Transform.translate(
        offset: Offset(0, _dragOffset * 0.4),
        child: Scaffold(
          backgroundColor: const Color(0xFFF0F4F0),
          body: CustomScrollView(controller: _scrollCtrl, slivers: [
            // ── Sticky header ───────────────────────────────────────────
            SliverAppBar(
              pinned: true,
              floating: false,
              snap: false,
              expandedHeight: 100,
              collapsedHeight: 100,
              toolbarHeight: 100,
              backgroundColor: AppColors.primary,
              elevation: 0,
              automaticallyImplyLeading: false,
              flexibleSpace: FlexibleSpaceBar(
                collapseMode: CollapseMode.none,
                background: Container(
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      colors: [Color(0xFF1B5E20), Color(0xFF2E7D32)],
                      begin: Alignment.topLeft, end: Alignment.bottomRight,
                    ),
                  ),
                  padding: EdgeInsets.fromLTRB(20, topPad + 4, 20, 12),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.end, children: [
                    Row(children: [
                      GestureDetector(
                        onTap: _close,
                        child: Container(
                          width: 36, height: 36,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white.withOpacity(0.18),
                          ),
                          child: const Icon(Icons.close, color: Colors.white, size: 18),
                        ),
                      ),
                      const SizedBox(width: 14),
                      Expanded(child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(AppStrings.of(context).farmInsights, style: const TextStyle(
                              fontSize: 22, fontWeight: FontWeight.w900,
                              color: Colors.white, height: 1.1)),
                          Text(AppStrings.of(context).aiPoweredIntel,
                              style: const TextStyle(fontSize: 13,
                                  color: Colors.white60, fontWeight: FontWeight.w600)),
                        ],
                      )),
                      Container(
                        width: 38, height: 38,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: Colors.white.withOpacity(0.12),
                          border: Border.all(color: Colors.white24),
                        ),
                        child: const Icon(Icons.refresh_rounded,
                            color: Colors.white, size: 18),
                      ),
                    ]),
                  ]),
                ),
              ),
              bottom: PreferredSize(
                preferredSize: const Size.fromHeight(0),
                child: Container(
                  height: 4,
                  decoration: const BoxDecoration(
                    color: Color(0xFFF0F4F0),
                    borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
                  ),
                ),
              ),
            ),

            SliverPadding(
              padding: const EdgeInsets.fromLTRB(16, 20, 16, 32),
              sliver: SliverList(delegate: SliverChildListDelegate([

                // ── Field Analysis — premium animated micro-scenes ───────
                _buildSectionHeader(0, 'Field Analysis', 'Tap for deep dive'),
                const SizedBox(height: 12),

                // Irrigation card
                _PremiumFieldCard(
                  data: insights[0],
                  onTap: () => _openDetailScreen(context, insights[0]),
                ),
                const SizedBox(height: 14),

                // Pest card
                _PremiumFieldCard(
                  data: insights[1],
                  onTap: () => _openDetailScreen(context, insights[1]),
                ),
                const SizedBox(height: 14),

                // Nutrients card
                _PremiumFieldCard(
                  data: insights[2],
                  onTap: () => _openDetailScreen(context, insights[2]),
                ),
                const SizedBox(height: 14),

                // Weather card
                _PremiumFieldCard(
                  data: insights[3],
                  onTap: () => _openDetailScreen(context, insights[3]),
                ),

                const SizedBox(height: 28),

                _buildSectionHeader(4, 'Soil Summary', '', key: _soilSummaryKey),
                const SizedBox(height: 10),
                _buildSoilTrendsGraph(),

                const SizedBox(height: 28),

              ])),
            ),
          ]),
        ),
      ),
    );
  }

  // ── Market & Storage entry card ───────────────────────────────────────
  Widget _buildMarketStorageEntry() {
    final cats = ['Warehouses', 'Cold Storage', 'Grain Silos', 'Mandis'];
    final icons = ['📦', '❄️', '🌾', '🛒'];
    return GestureDetector(
      onTap: () {
        if (widget.fieldLat == null || widget.fieldLon == null) return;
        Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => MarketStorageScreen(
            fieldLat:  widget.fieldLat!,
            fieldLon:  widget.fieldLon!,
            fieldName: widget.field?.name ?? 'Your Field',
          ),
        ));
      },
      child: Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            colors: [Color(0xFF0D47A1), Color(0xFF1565C0)],
            begin: Alignment.topLeft, end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(18),
          boxShadow: [BoxShadow(
            color: const Color(0xFF1565C0).withOpacity(0.30),
            blurRadius: 12, offset: const Offset(0, 4),
          )],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start,
            children: [
          Row(children: [
            const Text('🏭', style: TextStyle(fontSize: 28)),
            const SizedBox(width: 12),
            Expanded(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(AppStrings.of(context).findNearbyStorage,
                  style: const TextStyle(fontSize: 16,
                      fontWeight: FontWeight.w900, color: Colors.white)),
              const Text('Warehouses, cold storage & mandis near your field',
                  style: TextStyle(fontSize: 13,
                      color: Colors.white60, fontWeight: FontWeight.w500)),
            ])),
            Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.18),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(AppStrings.of(context).search, style: const TextStyle(fontSize: 13,
                    fontWeight: FontWeight.w800,
                    color: Colors.white)),
                const SizedBox(width: 4),
                const Icon(Icons.arrow_forward_rounded,
                    color: Colors.white, size: 14),
              ]),
            ),
          ]),
          const SizedBox(height: 14),
          // Category chips preview
          Row(children: List.generate(cats.length, (i) => Padding(
            padding: EdgeInsets.only(right: i < cats.length - 1 ? 6 : 0),
            child: Container(
              padding: const EdgeInsets.symmetric(
                  horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: Colors.white.withOpacity(0.15),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Colors.white24),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Text(icons[i], style: const TextStyle(fontSize: 13)),
                const SizedBox(width: 4),
                Text(cats[i], style: const TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w700,
                    color: Colors.white)),
              ]),
            ),
          ))),
        ]),
      ),
    );
  }

  Widget _buildSectionHeader(int animIdx, String title, String sub, {Key? key}) {
    final idx = animIdx.clamp(0, _fadeAnims.length - 1);
    return FadeTransition(
      key: key,
      opacity: _fadeAnims[idx],
      child: SlideTransition(
        position: _slideAnims[idx],
        child: Row(children: [
          Text(title, style: const TextStyle(fontSize: 16,
              fontWeight: FontWeight.w900, color: AppColors.textDark)),
          if (sub.isNotEmpty) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: AppColors.greenLight,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text(sub, style: const TextStyle(fontSize: 12,
                  fontWeight: FontWeight.w700, color: AppColors.primary,
                  letterSpacing: 0.3)),
            ),
          ],
        ]),
      ),
    );
  }

  Widget _buildRecommendationTile(Map<String, dynamic> rec, int animIdx) {
    final idx = animIdx.clamp(0, _fadeAnims.length - 1);
    final color = rec['color'] as Color;

    void openExpanded() {
      showModalBottomSheet(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => _RecommendationDetailSheet(rec: rec),
      );
    }

    return FadeTransition(
      opacity: _fadeAnims[idx],
      child: SlideTransition(
        position: _slideAnims[idx],
        child: GestureDetector(
          onTap: openExpanded,
          child: Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: color.withOpacity(0.15)),
              boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04),
                  blurRadius: 8, offset: const Offset(0, 2))],
            ),
            child: Row(children: [
              Container(
                width: 40, height: 40,
                decoration: BoxDecoration(
                  color: color.withOpacity(0.10),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Center(child: Text(rec['icon'] as String,
                    style: const TextStyle(fontSize: 20))),
              ),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(rec['title'] as String, style: const TextStyle(
                    fontSize: 14, fontWeight: FontWeight.w800,
                    color: AppColors.textDark)),
                const SizedBox(height: 3),
                Text(rec['text'] as String, style: const TextStyle(
                    fontSize: 13, fontWeight: FontWeight.w500,
                    color: AppColors.textMedium, height: 1.4),
                    maxLines: 2, overflow: TextOverflow.ellipsis),
              ])),
              const SizedBox(width: 8),
              Column(mainAxisSize: MainAxisSize.min, children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                  decoration: BoxDecoration(
                    color: color.withOpacity(0.10),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text((rec['priority'] as String).toUpperCase(),
                      style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900,
                          color: color, letterSpacing: 0.5)),
                ),
                const SizedBox(height: 4),
                Icon(Icons.expand_more_rounded, size: 14, color: color.withOpacity(0.6)),
              ]),
            ]),
          ),
        ),
      ),
    );
  }

  // ── 2. Soil Moisture Levels Graph (live API data) ──────────────────────────

  Widget _buildSoilTrendsGraph() {
    // ── Loading ─────────────────────────────────────────────────────────────
    if (_soilLoading) {
      return Padding(
        padding: const EdgeInsets.symmetric(horizontal: 16),
        child: Container(
          height: 260,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(24),
            boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.06),
                blurRadius: 16, offset: const Offset(0, 5))],
          ),
          child: const Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
            SizedBox(width: 24, height: 24,
                child: CircularProgressIndicator(strokeWidth: 2.5, color: Color(0xFF0288D1))),
            SizedBox(height: 12),
            Text('Fetching soil moisture data…',
                style: TextStyle(fontSize: 13, fontWeight: FontWeight.w600, color: Color(0xFF555555))),
          ])),
        ),
      );
    }

    // ── Data ────────────────────────────────────────────────────────────────
    final List<double> allMoisture;
    final List<String> allDates;
    final List<double> allRainfall;
    bool isLive = false;
    String footerSource;

    if (_soilMoisture != null && _soilMoisture!.stack.isNotEmpty) {
      final stack = _soilMoisture!.stack;
      allMoisture  = stack.map((d) => d.soilMoisture).toList();
      allDates     = stack.map((d) => d.shortLabel).toList();
      allRainfall  = stack.map((d) => d.rainfallMm).toList();
      isLive       = true;
      footerSource = 'SAR Index Mapping API · plot ${_soilMoisture!.plotName}';
    } else {
      final base = widget.soilData.moisture.clamp(0.0, 100.0);
      final rng  = DateTime.now().millisecond;
      allMoisture = List.generate(30, (i) =>
          (base + ((i * 7 + rng) % 17 - 5.0) * 0.8).clamp(20.0, 95.0));
      final now = DateTime.now();
      allDates    = List.generate(30, (i) {
        final d = now.subtract(Duration(days: 29 - i));
        return '${d.day}/${d.month}';
      });
      allRainfall  = List.filled(30, 0.0);
      footerSource = _soilError != null ? 'Fallback · API unavailable' : 'Open-Meteo Soil API';
    }

    // Trim to selected range
    final take        = _rangeDays.clamp(1, allMoisture.length);
    final moistureData = allMoisture.length > take
        ? allMoisture.sublist(allMoisture.length - take)
        : allMoisture;
    final dateLabels   = allDates.length > take
        ? allDates.sublist(allDates.length - take)
        : allDates;
    final rainfallData = allRainfall.length > take
        ? allRainfall.sublist(allRainfall.length - take)
        : allRainfall;

    final n      = moistureData.length;
    final avg    = n == 0 ? 0.0 : moistureData.reduce((a, b) => a + b) / n;
    final latest = moistureData.isEmpty ? 0.0 : moistureData.last;
    final anyLow = moistureData.any((v) => v < 40);
    final hasRain = rainfallData.any((r) => r > 0);

    String statusLabel; Color statusColor;
    if (avg < 40)      { statusLabel = 'LOW';  statusColor = const Color(0xFFD32F2F); }
    else if (avg < 80) { statusLabel = 'GOOD'; statusColor = const Color(0xFF2E7D32); }
    else               { statusLabel = 'HIGH'; statusColor = const Color(0xFF0288D1); }

    final dataMin  = moistureData.isEmpty ? 0.0 : moistureData.reduce((a, b) => a < b ? a : b);
    final dataMax  = moistureData.isEmpty ? 100.0 : moistureData.reduce((a, b) => a > b ? a : b);
    final dataRange = (dataMax - dataMin).clamp(5.0, 100.0);
    final pad  = (dataRange * 0.20).clamp(3.0, 8.0);
    final minY = (((dataMin - pad) / 5).floor() * 5.0).clamp(0.0, 90.0);
    final maxY = (((dataMax + pad) / 5).ceil()  * 5.0).clamp(10.0, 100.0);
    final yInterval = (maxY - minY) <= 20 ? 5.0 : 10.0;

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 0),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

        // ── Header ────────────────────────────────────────────────────────
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 16, 16, 0),
          child: Row(children: [
            // Pulsing blue dot + icon
            AnimatedBuilder(
              animation: _pulseAnim,
              builder: (_, __) => Transform.scale(
                scale: 0.92 + _pulseAnim.value * 0.16,
                child: Container(
                  width: 36, height: 36,
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      colors: [Color(0xFF0288D1), Color(0xFF29B6F6)],
                      begin: Alignment.topLeft, end: Alignment.bottomRight),
                    borderRadius: BorderRadius.circular(10),
                    boxShadow: [BoxShadow(
                      color: const Color(0xFF0288D1).withOpacity(0.4),
                      blurRadius: 10, offset: const Offset(0, 3))],
                  ),
                  child: const Icon(Icons.water_drop_rounded, color: Colors.white, size: 16),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(AppStrings.of(context).soilMoistureLevels,
                  style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: Color(0xFF1A237E))),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                Text(AppStrings.of(context).optimal,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF888888))),
                if (isLive) ...[
                  const SizedBox(width: 8),
                  // Pulsing LIVE badge
                  AnimatedBuilder(
                    animation: _pulseAnim,
                    builder: (_, __) => Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: const Color(0xFF2E7D32).withOpacity(0.10),
                        borderRadius: BorderRadius.circular(8),
                        border: Border.all(color: const Color(0xFF2E7D32).withOpacity(0.35))),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        Container(width: 5, height: 5,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: const Color(0xFF2E7D32).withOpacity(0.4 + _pulseAnim.value * 0.5))),
                        const SizedBox(width: 4),
                        Text(AppStrings.of(context).live, style: const TextStyle(fontSize: 11,
                            fontWeight: FontWeight.w900, color: Color(0xFF2E7D32), letterSpacing: 0.8)),
                      ]),
                    ),
                  ),
                  const SizedBox(width: 6),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(
                      color: statusColor.withOpacity(0.10),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: statusColor.withOpacity(0.30))),
                    child: Text('Now ${latest.toStringAsFixed(1)}%',
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900,
                            color: statusColor, letterSpacing: 0.2)),
                  ),
                ],
              ]),
              ),
            ])),
            const SizedBox(width: 10),
            // GOOD/LOW/HIGH badge — pulsing glow only, no scale (no overflow)
            Flexible(
              flex: 0,
              child: AnimatedBuilder(
                animation: _pulseAnim,
                builder: (_, __) => Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: statusColor.withOpacity(0.13 + _pulseAnim.value * 0.07),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: statusColor.withOpacity(0.45)),
                    boxShadow: [BoxShadow(
                      color: statusColor.withOpacity(0.25 + _pulseAnim.value * 0.20),
                      blurRadius: 8 + _pulseAnim.value * 8,
                      spreadRadius: 1)],
                  ),
                  child: Text(statusLabel, style: TextStyle(fontSize: 14,
                      fontWeight: FontWeight.w900, color: statusColor, letterSpacing: 0.5)),
                ),
              ),
            ),
          ]),
        ),

        // ── Range pills: 7D / 14D / 30D ──────────────────────────────────
        const Padding(
          padding: EdgeInsets.fromLTRB(20, 10, 16, 0),
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            SizedBox.shrink(), // legend moved below graph
            SizedBox.shrink(),
          ]),
        ),

        const SizedBox(height: 12),

        // ── Animated chart + plants ───────────────────────────────────────
        LayoutBuilder(builder: (context, constraints) {
          final chartW = constraints.maxWidth;
          const axisW  = 40.0;
          final plotW  = chartW - axisW - 12;
          final dotX   = List.generate(n, (i) =>
              axisW + (n == 1 ? plotW / 2 : plotW * i / (n - 1)));

          const chartH        = 160.0;
          const topPad        = 8.0;
          const plantH        = 88.0;
          const rootFrac      = 0.45;
          const groundFrac    = 0.62;
          const fixedDotY     = topPad + (chartH - topPad) * groundFrac;

          return SizedBox(
            height: chartH + plantH * rootFrac + 40,
            child: Stack(clipBehavior: Clip.none, children: [

              // ── Animated water ripple fill — stays BELOW plant ground line ──
              // Clipped to start from fixedDotY so it never covers plant stems/leaves
              AnimatedBuilder(
                animation: _rippleCtrl,
                builder: (_, __) {
                  // groundY = where plant stems meet soil (fixedDotY within chart coords)
                  const groundY = fixedDotY - topPad; // relative to chart top
                  return Positioned(
                    top: fixedDotY,          // start AT the ground line
                    left: axisW, right: 12,
                    height: chartH - fixedDotY + topPad,  // only below ground
                    child: ClipRect(
                      child: CustomPaint(
                        painter: _RipplePainter(
                          progress:     _rippleCtrl.value,
                          moistureData: moistureData,
                          minY: minY, maxY: maxY,
                          chartW: plotW,
                          chartH: chartH - fixedDotY + topPad,
                          statusColor: statusColor,
                          fillFull: true,  // fill entire area (already clipped above)
                        ),
                      ),
                    ),
                  );
                },
              ),

              // ── Line chart with draw-in animation ─────────────────────
              Positioned(
                top: 0, left: 0, right: 0,
                height: chartH + 26,
                child: AnimatedBuilder(
                  animation: _chartDrawAnim,
                  builder: (_, __) => Padding(
                    padding: const EdgeInsets.only(top: topPad, right: 12),
                    child: LineChart(
                      LineChartData(
                        minY: minY, maxY: maxY,
                        clipData: const FlClipData.all(),
                        lineTouchData: LineTouchData(
                          enabled: true,
                          handleBuiltInTouches: true,
                          touchCallback: (evt, resp) => setState(
                              () => _touchedIndex = resp?.lineBarSpots?.firstOrNull?.spotIndex),
                          touchTooltipData: LineTouchTooltipData(
                            getTooltipColor: (_) => const Color(0xFF1A237E),
                            tooltipRoundedRadius: 10,
                            tooltipPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            getTooltipItems: (spots) => spots.map((s) =>
                              LineTooltipItem('${s.y.toStringAsFixed(1)}%',
                                const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 14),
                              )).toList(),
                          ),
                        ),
                        gridData: FlGridData(
                          show: true, drawVerticalLine: false,
                          horizontalInterval: yInterval,
                          getDrawingHorizontalLine: (_) =>
                              FlLine(color: Colors.grey.withOpacity(0.10), strokeWidth: 1),
                        ),
                        titlesData: FlTitlesData(
                          topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                          rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                          leftTitles: AxisTitles(sideTitles: SideTitles(
                            showTitles: true, interval: yInterval, reservedSize: 40,
                            getTitlesWidget: (v, _) {
                              if (v < minY || v > maxY) return const SizedBox.shrink();
                              return Padding(padding: const EdgeInsets.only(right: 4),
                                child: Text('${v.toInt()}%', style: const TextStyle(
                                    fontSize: 12, fontWeight: FontWeight.w600, color: Color(0xFF999999))));
                            },
                          )),
                          bottomTitles: AxisTitles(sideTitles: SideTitles(
                            showTitles: true, interval: 1, reservedSize: 26,
                            getTitlesWidget: (v, _) {
                              final i = v.toInt();
                              if (i < 0 || i >= dateLabels.length) return const SizedBox.shrink();
                              // Show every label for 7D, every 2nd for 14D, every 5th for 30D
                              final skip = _rangeDays <= 7 ? 1 : _rangeDays <= 14 ? 2 : 5;
                              if (i % skip != 0 && i != n - 1) return const SizedBox.shrink();
                              return Padding(padding: const EdgeInsets.only(top: 6),
                                child: Text(dateLabels[i], style: const TextStyle(
                                    fontSize: 12, fontWeight: FontWeight.w700, color: Color(0xFF666666))));
                            },
                          )),
                        ),
                        borderData: FlBorderData(show: true,
                          border: Border(
                            bottom: BorderSide(color: Colors.grey.withOpacity(0.20), width: 1),
                            left:   BorderSide(color: Colors.grey.withOpacity(0.20), width: 1))),
                        extraLinesData: ExtraLinesData(horizontalLines: [
                          // Low threshold band label
                          if (40 >= minY && 40 <= maxY)
                            HorizontalLine(y: 40,
                              color: const Color(0xFFEF5350).withOpacity(0.50),
                              strokeWidth: 1.5, dashArray: [6, 4],
                              label: HorizontalLineLabel(
                                show: true,
                                alignment: Alignment.topRight,
                                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700,
                                    color: Color(0xFFEF5350)),
                                labelResolver: (_) => 'Low threshold',
                              )),
                          if (80 >= minY && 80 <= maxY)
                            HorizontalLine(y: 80,
                              color: const Color(0xFF0288D1).withOpacity(0.35),
                              strokeWidth: 1.2, dashArray: [6, 4]),
                        ]),
                        lineBarsData: [
                          LineChartBarData(
                            spots: List.generate(n, (i) {
                              final progress = _chartDrawAnim.value;
                              final visible  = (progress * n).floor();
                              if (i > visible) return FlSpot(i.toDouble(), moistureData[visible.clamp(0, n-1)]);
                              return FlSpot(i.toDouble(), moistureData[i]);
                            }),
                            isCurved: true,
                            curveSmoothness: 0.35,
                            // Invisible: the visible moisture curve is drawn in the
                            // ROOT band below (see _RootMoistureLinePainter). This
                            // bar is kept only so fl_chart tooltips/touch still work.
                            color: Colors.transparent,
                            barWidth: 0.01,
                            belowBarData: BarAreaData(show: false),
                            dotData: const FlDotData(show: false),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),

              // ── Danger zone red tint columns ──────────────────────────
              if (anyLow)
                ...List.generate(n, (i) {
                  if (moistureData[i] >= 40) return const SizedBox.shrink();
                  final cx   = dotX[i];
                  final colW = n > 1 ? plotW / (n - 1) : plotW;
                  return Positioned(
                    left:   (cx - colW * 0.5).clamp(axisW, chartW - 12),
                    top:    topPad,
                    width:  colW,
                    height: chartH - topPad,
                    child: Container(
                      decoration: BoxDecoration(
                        color: const Color(0xFFEF5350).withOpacity(0.07),
                        border: Border(
                          left:  BorderSide(color: const Color(0xFFEF5350).withOpacity(0.15), width: 1),
                          right: BorderSide(color: const Color(0xFFEF5350).withOpacity(0.15), width: 1),
                        ),
                      ),
                    ),
                  );
                }),

              // ── Moisture line through the ROOT band ───────────────────
              // Represents the water level at the roots. Drawn below the
              // ground line so it sits among the roots, not the canopy.
              Positioned(
                left: axisW, right: 12, top: fixedDotY,
                height: (chartH - fixedDotY + topPad) * 0.9 + 46,
                child: AnimatedBuilder(
                  animation: _chartDrawAnim,
                  builder: (_, __) => CustomPaint(
                    painter: _RootMoistureLinePainter(
                      data: moistureData,
                      minY: minY, maxY: maxY,
                      progress: _chartDrawAnim.value,
                      touchedIndex: _touchedIndex,
                      topInset: 8,
                      bottomInset: 24,
                    ),
                  ),
                ),
              ),

              // ── Plants — 7 uniform plants, all at the SAME level ──────
              // Fixed size & ground line for every plant (no height-by-moisture).
              // Roots extend into the band below the ground line; the moisture
              // line is drawn through that root band (see _RootLinePainter).
              ...List.generate(n, (i) {
                final cx   = dotX[i];
                final val  = moistureData[i];
                final norm = ((val - minY) / (maxY - minY + 0.001)).clamp(0.0, 1.0);

                // Uniform geometry for all plants
                const aboveH = 46.0;                  // canopy height (fixed)
                const rootBand = (chartH - fixedDotY + topPad) * 0.9; // root depth
                final pTotalH = aboveH + rootBand;
                final colW = n > 1 ? plotW / (n - 1) : plotW;
                final pW   = (colW * 0.7).clamp(26.0, 54.0);
                const boxTop = fixedDotY - aboveH;     // canopy top so ground == fixedDotY

                // Leaf/root tint by moisture (colour only, not size)
                final Color leafColor = val < 40
                    ? const Color(0xFF8D9440)          // dry → olive
                    : val > 80 ? const Color(0xFF1B7F4B) // wet → deep green
                                : const Color(0xFF2E9E4F);
                final rootColor = val < 40
                    ? const Color(0xFFB07A45)   // drier → lighter tan
                    : const Color(0xFF9B6A3C);  // moist → richer tan-brown

                final delta  = i > 0 ? val - moistureData[i - 1] : 0.0;
                final isUp   = delta >  0.3;
                final isDown = delta < -0.3;
                final arrowColor = isUp ? const Color(0xFF1565C0) : const Color(0xFFEF5350);

                return Stack(clipBehavior: Clip.none, children: [
                  // Code-drawn plant (stem+leaves above ground, roots below)
                  Positioned(
                    left: cx - pW * 0.5, top: boxTop, width: pW, height: pTotalH,
                    child: CustomPaint(
                      painter: _SoilPlantPainter(
                        groundY: aboveH,               // ground line within the box
                        stemColor: const Color(0xFF3E7D34),
                        leafColor: leafColor,
                        rootColor: rootColor,
                        health: norm,
                      ),
                    ),
                  ),
                  // Moisture % ABOVE the canopy (avoids overlap with date axis)
                  Positioned(
                    left: cx - 18, top: boxTop - 15, width: 36,
                    child: Text('${val.toStringAsFixed(0)}%',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900,
                          color: val < 40
                              ? const Color(0xFFEF5350)
                              : val > 80 ? const Color(0xFF0288D1) : const Color(0xFF1565C0)))),
                  // Arrow shown on EVERY plant — up if rising, down if falling
                  Positioned(left: cx + 8, top: boxTop + 2,
                    child: Icon(
                      isUp ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded,
                      color: isUp ? const Color(0xFF1565C0) : const Color(0xFFEF5350),
                      size: 11)),
                ]);
              }),

            ]),
          );
        }),

        // ── Legend BELOW graph ────────────────────────────────────────────
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 8, 16, 0),
          child: Wrap(spacing: 12, children: [
            _moistureLegend('Low <40%',    const Color(0xFFEF5350)),
            _moistureLegend('Good 40–80%', const Color(0xFF1565C0)),
            _moistureLegend('High >80%',   const Color(0xFF0288D1)),
            if (hasRain) _moistureLegend('Rain', const Color(0xFF7B1FA2)),
          ]),
        ),

        // ── Footer ────────────────────────────────────────────────────────
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 6, 16, 0),
          child: Row(children: [
            const Spacer(),
            Text('Avg: ${avg.toStringAsFixed(1)}%',
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF2E7D32))),
          ]),
        ),

        if (isLive && hasRain)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Wrap(spacing: 6, children: [
              for (int i = 0; i < rainfallData.length; i++)
                if (rainfallData[i] > 0)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
                    decoration: BoxDecoration(
                      color: const Color(0xFF7B1FA2).withOpacity(0.08),
                      borderRadius: BorderRadius.circular(8),
                      border: Border.all(color: const Color(0xFF7B1FA2).withOpacity(0.25))),
                    child: Text('${dateLabels[i]}  ${rainfallData[i].toStringAsFixed(1)}mm',
                        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700,
                            color: Color(0xFF7B1FA2)))),
            ]),
          ),

      ]),
    );
  }


  Widget _moistureLegend(String label, Color color) => Row(
    mainAxisSize: MainAxisSize.min,
    children: [
      Container(
        width: 10, height: 3,
        decoration: BoxDecoration(
          color: color,
          borderRadius: BorderRadius.circular(2),
        ),
      ),
      const SizedBox(width: 5),
      Text(label,
          style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: color.withOpacity(0.85))),
    ],
  );
}

// ═══════════════════════════════════════════════════════════════════════════
//  RECOMMENDATION DETAIL SHEET
//  Full expanded card shown when user taps a recommendation tile.
// ═══════════════════════════════════════════════════════════════════════════
class _RecommendationDetailSheet extends StatelessWidget {
  final Map<String, dynamic> rec;
  const _RecommendationDetailSheet({required this.rec});

  static const Map<String, String> _priorityLabel = {
    'urgent': '🚨 Urgent Action',
    'high':   '⚠️ High Priority',
    'medium': '📌 Medium Priority',
    'low':    'ℹ️ Low Priority',
  };

  @override
  Widget build(BuildContext context) {
    final color    = rec['color'] as Color;
    final priority = rec['priority'] as String;
    final detail   = (rec['detail'] as String? ?? '').trim();
    final action   = (rec['text']   as String? ?? '').trim();

    return DraggableScrollableSheet(
      initialChildSize: 0.60,
      minChildSize:     0.40,
      maxChildSize:     0.92,
      builder: (_, scrollCtrl) => Container(
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
        ),
        child: Column(children: [
          // Drag handle
          const SizedBox(height: 10),
          Container(
            width: 40, height: 4,
            decoration: BoxDecoration(
              color: Colors.grey.shade300,
              borderRadius: BorderRadius.circular(2),
            ),
          ),
          const SizedBox(height: 14),

          // Header
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Row(children: [
              Container(
                width: 48, height: 48,
                decoration: BoxDecoration(
                  color: color.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(14),
                ),
                child: Center(child: Text(rec['icon'] as String,
                    style: const TextStyle(fontSize: 24))),
              ),
              const SizedBox(width: 14),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(rec['title'] as String,
                    style: const TextStyle(fontSize: 17,
                        fontWeight: FontWeight.w900, color: AppColors.textDark)),
                const SizedBox(height: 3),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: color.withOpacity(0.10),
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Text(
                    _priorityLabel[priority] ?? priority.toUpperCase(),
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900,
                        color: color, letterSpacing: 0.4),
                  ),
                ),
              ])),
              GestureDetector(
                onTap: () => Navigator.of(context).pop(),
                child: Container(
                  width: 32, height: 32,
                  decoration: BoxDecoration(
                    color: Colors.grey.shade100,
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.close, size: 16, color: AppColors.textMedium),
                ),
              ),
            ]),
          ),

          const Padding(
            padding: EdgeInsets.fromLTRB(20, 16, 20, 0),
            child: Divider(height: 1),
          ),

          // Scrollable content
          Expanded(child: ListView(
            controller: scrollCtrl,
            padding: const EdgeInsets.fromLTRB(20, 16, 20, 32),
            children: [
              // Analysis section
              if (detail.isNotEmpty) ...[
                _sectionTitle('📊 Analysis', color),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: color.withOpacity(0.05),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: color.withOpacity(0.15)),
                  ),
                  child: Text(detail,
                      style: const TextStyle(fontSize: 14,
                          fontWeight: FontWeight.w500,
                          color: AppColors.textDark, height: 1.6)),
                ),
                const SizedBox(height: 18),
              ],

              // Action plan section
              if (action.isNotEmpty) ...[
                _sectionTitle('✅ Recommended Action', color),
                const SizedBox(height: 8),
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [color.withOpacity(0.08), color.withOpacity(0.04)],
                      begin: Alignment.topLeft, end: Alignment.bottomRight,
                    ),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: color.withOpacity(0.20)),
                  ),
                  child: Text(action,
                      style: const TextStyle(fontSize: 14,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textDark, height: 1.55)),
                ),
                const SizedBox(height: 18),
              ],

              // Dismiss button
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: color,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(14)),
                  ),
                  child: Text(AppStrings.of(context).gotIt,
                      style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)),
                ),
              ),
            ],
          )),
        ]),
      ),
    );
  }

  Widget _sectionTitle(String text, Color color) => Row(children: [
    Text(text, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900,
        color: color)),
  ]);
}

// ── Moisture line drawn in the ROOT band ─────────────────────────────────
// Maps each moisture value into a vertical position within the root zone:
// higher moisture sits nearer the surface (top), lower sits deeper (bottom).
class _RootMoistureLinePainter extends CustomPainter {
  final List<double> data;
  final double minY, maxY;
  final double progress;       // 0..1 draw-in
  final int? touchedIndex;
  final double topInset, bottomInset;
  const _RootMoistureLinePainter({
    required this.data,
    required this.minY,
    required this.maxY,
    required this.progress,
    required this.touchedIndex,
    required this.topInset,
    required this.bottomInset,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final n = data.length;
    if (n == 0) return;
    final usableH = size.height - topInset - bottomInset;
    double xAt(int i) => n == 1 ? size.width / 2 : size.width * i / (n - 1);
    double yAt(double v) {
      final norm = ((v - minY) / (maxY - minY + 0.001)).clamp(0.0, 1.0);
      // higher moisture → nearer surface (smaller y)
      return topInset + (1 - norm) * usableH;
    }

    // Build the curve points
    final pts = List.generate(n, (i) => Offset(xAt(i), yAt(data[i])));

    // How many segments to draw based on progress
    final visible = (progress * (n - 1)).clamp(0, (n - 1).toDouble());
    final fullSeg = visible.floor();
    final frac = visible - fullSeg;

    final path = Path()..moveTo(pts[0].dx, pts[0].dy);
    for (int i = 1; i <= fullSeg; i++) {
      path.lineTo(pts[i].dx, pts[i].dy);
    }
    if (fullSeg < n - 1 && frac > 0) {
      final a = pts[fullSeg], b = pts[fullSeg + 1];
      path.lineTo(a.dx + (b.dx - a.dx) * frac, a.dy + (b.dy - a.dy) * frac);
    }

    // Soft fill under the line (water at root)
    final fillPath = Path.from(path)
      ..lineTo(pts[fullSeg.clamp(0, n - 1)].dx, size.height)
      ..lineTo(pts[0].dx, size.height)
      ..close();
    canvas.drawPath(fillPath, Paint()
      ..shader = const LinearGradient(
        begin: Alignment.topCenter, end: Alignment.bottomCenter,
        colors: [Color(0x331565C0), Color(0x081565C0)],
      ).createShader(Offset.zero & size));

    // The moisture line itself
    canvas.drawPath(path, Paint()
      ..color = const Color(0xFF1565C0)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round);

    // Dots at each visible point
    for (int i = 0; i <= fullSeg && i < n; i++) {
      final v = data[i];
      final c = v < 40
          ? const Color(0xFFEF5350)
          : v > 80 ? const Color(0xFF0288D1) : const Color(0xFF1565C0);
      final touched = touchedIndex == i;
      canvas.drawCircle(pts[i], touched ? 6 : 3.5,
          Paint()..color = touched ? c : Colors.white);
      canvas.drawCircle(pts[i], touched ? 6 : 3.5, Paint()
        ..color = c
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2);
    }
  }

  @override
  bool shouldRepaint(covariant _RootMoistureLinePainter old) =>
      old.progress != progress || old.touchedIndex != touchedIndex ||
      old.data != data;
}

// ── Code-drawn soil plant (no asset). Stem + leaves above ground,
//    prominent fibrous roots below. `health` (0..1) affects leaf fullness
//    only — NOT height, so all plants stay the same size/level. ────────────
class _SoilPlantPainter extends CustomPainter {
  final double groundY;     // y of the soil line within this canvas
  final Color stemColor;
  final Color leafColor;
  final Color rootColor;
  final double health;      // 0..1 — leaf fullness only
  const _SoilPlantPainter({
    required this.groundY,
    required this.stemColor,
    required this.leafColor,
    required this.rootColor,
    required this.health,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final stem = Paint()
      ..color = stemColor
      ..strokeWidth = size.width * 0.06
      ..strokeCap = StrokeCap.round
      ..style = PaintingStyle.stroke;

    // ── Stem (ground → top) ──
    final stemTop = size.height * 0.06;
    final stemPath = Path()
      ..moveTo(cx, groundY)
      ..quadraticBezierTo(cx - size.width * 0.04, (groundY + stemTop) / 2,
          cx, stemTop);
    canvas.drawPath(stemPath, stem);

    // ── Leaves (pairs along the stem) ──
    final leaf = Paint()..color = leafColor..style = PaintingStyle.fill;
    final pairs = 2 + (health * 2).round(); // 2..4 pairs
    for (int k = 0; k < pairs; k++) {
      final t = 0.18 + k * (0.62 / pairs);
      final ly = groundY - (groundY - stemTop) * t;
      final lw = size.width * (0.34 - k * 0.03);
      final lh = size.height * 0.055;
      _leaf(canvas, leaf, Offset(cx, ly), -1, lw, lh);
      _leaf(canvas, leaf, Offset(cx, ly), 1, lw, lh);
    }
    // top sprout
    _leaf(canvas, leaf, Offset(cx, stemTop + size.height * 0.02), -1,
        size.width * 0.2, size.height * 0.05);
    _leaf(canvas, leaf, Offset(cx, stemTop + size.height * 0.02), 1,
        size.width * 0.2, size.height * 0.05);

    // ── Roots: realistic tapering taproot + organic branches (filled) ──
    final rootBottom = size.height * 0.98;
    final rootPaint = Paint()..color = rootColor..style = PaintingStyle.fill;
    final rootLight = Paint()
      ..color = Color.lerp(rootColor, Colors.white, 0.18)!
      ..style = PaintingStyle.fill;

    // A tapering root drawn as a filled shape from (x0,y0) width w0 to (x1,y1) width w1.
    void taperRoot(double x0, double y0, double w0,
                   double cx1, double cy1,
                   double x1, double y1, double w1, Paint paint) {
      final path = Path()
        ..moveTo(x0 - w0 / 2, y0)
        ..quadraticBezierTo(cx1 - w1 / 2, cy1, x1 - w1 / 2, y1)
        ..lineTo(x1 + w1 / 2, y1)
        ..quadraticBezierTo(cx1 + w1 / 2, cy1, x0 + w0 / 2, y0)
        ..close();
      canvas.drawPath(path, paint);
    }

    final baseW = size.width * 0.16;          // thick where it meets the stem
    final midY  = groundY + (rootBottom - groundY) * 0.5;

    // Main taproot (thick → thin), slightly curved
    taperRoot(cx, groundY, baseW,
              cx + size.width * 0.04, midY,
              cx - size.width * 0.02, rootBottom, size.width * 0.025, rootPaint);

    // Primary lateral roots branching off, each tapering to a point
    final laterals = [
      // startT (along taproot), dir, lengthFactor, startWidth
      [0.12, -1.0, 0.55, 0.10],
      [0.20,  1.0, 0.62, 0.11],
      [0.42, -1.0, 0.50, 0.08],
      [0.52,  1.0, 0.46, 0.07],
      [0.70, -1.0, 0.34, 0.05],
    ];
    for (final l in laterals) {
      final startT = l[0], dir = l[1], lenF = l[2], sw = l[3];
      final sy = groundY + (rootBottom - groundY) * startT;
      final sx = cx + (dir * size.width * 0.01);
      final ex = cx + dir * size.width * (0.30 + lenF * 0.25);
      final ey = sy + (rootBottom - sy) * (0.35 + lenF * 0.4);
      taperRoot(sx, sy, size.width * sw,
                cx + dir * size.width * 0.22, (sy + ey) / 2,
                ex, ey, size.width * 0.012, rootPaint);
      // a couple of hair branches off each lateral
      taperRoot((sx + ex) / 2, (sy + ey) / 2, size.width * 0.03,
                ex + dir * size.width * 0.08, ey,
                ex + dir * size.width * 0.14, ey + size.height * 0.05,
                size.width * 0.006, rootLight);
    }
  }

  void _leaf(Canvas c, Paint p, Offset base, double dir, double w, double h) {
    final path = Path()
      ..moveTo(base.dx, base.dy)
      ..quadraticBezierTo(
          base.dx + dir * w * 0.5, base.dy - h * 1.2,
          base.dx + dir * w, base.dy - h * 0.2)
      ..quadraticBezierTo(
          base.dx + dir * w * 0.5, base.dy + h * 0.4,
          base.dx, base.dy)
      ..close();
    c.drawPath(path, p);
  }

  @override
  bool shouldRepaint(covariant _SoilPlantPainter old) =>
      old.health != health || old.groundY != groundY ||
      old.leafColor != leafColor || old.rootColor != rootColor;
}

// ── Moisture Zone Painter (kept for compatibility) ────────────────────────
class _MoistureZonePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {}
  @override
  bool shouldRepaint(_) => false;
}


// ═══════════════════════════════════════════════════════════════════════════
//  PREMIUM FIELD ANALYSIS CARD  — Animated micro-scene per crop metric
// ═══════════════════════════════════════════════════════════════════════════

/// Splits a detail string by '. ' and renders as numbered bullet points.
/// Each point is on its own line with a small number badge.
class _SummaryPoints extends StatelessWidget {
  final String text;
  const _SummaryPoints({required this.text});

  @override
  Widget build(BuildContext context) {
    if (text.isEmpty) return const SizedBox.shrink();
    // Split by '. ' or '·' to get individual points
    final raw = text.replaceAll('·', '.').replaceAll('  ', ' ');
    final parts = raw.split('. ')
        .map((s) => s.trim().replaceAll(RegExp(r'\.$'), ''))
        .where((s) => s.isNotEmpty)
        .take(3)
        .toList();
    if (parts.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: parts.asMap().entries.map((e) => Padding(
        padding: const EdgeInsets.only(bottom: 3),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Container(
            width: 14, height: 14,
            margin: const EdgeInsets.only(top: 1, right: 4),
            decoration: const BoxDecoration(
              color: Color(0x22000000), shape: BoxShape.circle),
            child: Center(child: Text('${e.key + 1}',
                style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w900,
                    color: Colors.black54))),
          ),
          Expanded(child: Text(e.value,
              maxLines: 2, overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600,
                  color: Color(0xCC000000), height: 1.3))),
        ]),
      )).toList(),
    );
  }
}

class _PremiumFieldCard extends StatefulWidget {
  final Map<String, dynamic> data;
  final VoidCallback onTap;
  const _PremiumFieldCard({required this.data, required this.onTap});
  @override State<_PremiumFieldCard> createState() => _PremiumFieldCardState();
}

class _PremiumFieldCardState extends State<_PremiumFieldCard>
    with TickerProviderStateMixin {
  late AnimationController _waveCtrl;
  late AnimationController _pulseCtrl;
  late AnimationController _floatCtrl;
  late AnimationController _pressCtrl;
  late Animation<double>   _scaleAnim;
  bool _pressed = false;

  @override
  void initState() {
    super.initState();
    _waveCtrl  = AnimationController(vsync: this, duration: const Duration(seconds: 3))..repeat();
    _pulseCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1400))..repeat(reverse: true);
    _floatCtrl = AnimationController(vsync: this, duration: const Duration(seconds: 4))..repeat(reverse: true);
    _pressCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 120));
    _scaleAnim = Tween<double>(begin: 1.0, end: 0.97)
        .animate(CurvedAnimation(parent: _pressCtrl, curve: Curves.easeInOut));
  }

  @override
  void dispose() {
    _waveCtrl.dispose(); _pulseCtrl.dispose();
    _floatCtrl.dispose(); _pressCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final d       = widget.data;
    final apiType = d['apiType'] as String;
    final color   = d['color'] as Color;
    final status  = d['status'] as String;
    final statusColor = d['statusColor'] as Color;
    final progress    = (d['progress'] as double).clamp(0.0, 1.0);
    final loading     = d['loading'] as bool;

    return ScaleTransition(
      scale: _scaleAnim,
      child: GestureDetector(
        onTapDown: (_) { _pressCtrl.forward(); setState(() => _pressed = true); },
        onTapUp:   (_) { _pressCtrl.reverse(); setState(() => _pressed = false); widget.onTap(); },
        onTapCancel: () { _pressCtrl.reverse(); setState(() => _pressed = false); },
        child: AnimatedBuilder(
          animation: Listenable.merge([_waveCtrl, _pulseCtrl, _floatCtrl]),
          builder: (context, _) {
            return Container(
              height: 200,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(24),
                boxShadow: [
                  BoxShadow(color: color.withOpacity(0.18), blurRadius: 20, offset: const Offset(0, 8)),
                  BoxShadow(color: Colors.black.withOpacity(0.06), blurRadius: 12, offset: const Offset(0, 3)),
                ],
              ),
              clipBehavior: Clip.hardEdge,
              child: Stack(children: [
                // Background gradient
                Positioned.fill(child: Container(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      colors: [color.withOpacity(0.08), color.withOpacity(0.02)],
                      begin: Alignment.topLeft, end: Alignment.bottomRight,
                    ),
                  ),
                )),

                // Animated micro-scene
                Positioned.fill(child: _buildMicroScene(apiType, color, progress, loading)),

                // ── Summary text — numbered points per card type ───────
                if (apiType == 'water') Positioned(
                  left: 14, top: 52, bottom: 56, width: 155,
                  child: _SummaryPoints(text: d['detail'] as String? ?? ''),
                ),
                if (apiType == 'pest') Positioned(
                  right: 14, top: 42, bottom: 56, width: 150,
                  child: _SummaryPoints(text: d['detail'] as String? ?? ''),
                ),
                if (apiType == 'nutrient') Positioned(
                  right: 14, top: 22, bottom: 56, width: 150,
                  child: _SummaryPoints(text: d['detail'] as String? ?? ''),
                ),
                if (apiType == 'weather') Positioned(
                  left: 14, top: 62, bottom: 46, width: 155,
                  child: _SummaryPoints(text: d['detail'] as String? ?? ''),
                ),

                // ── Card NAME at the TOP (label + title) ──────────────────
                Positioned(left: 0, right: 0, top: 0,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(16, 14, 16, 20),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [Colors.white.withOpacity(0.95), Colors.white.withOpacity(0.0)],
                        begin: Alignment.topCenter, end: Alignment.bottomCenter,
                      ),
                    ),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
                      Text(d['label'] as String, style: TextStyle(
                          fontSize: 12, fontWeight: FontWeight.w700,
                          color: color, letterSpacing: 0.8)),
                      const SizedBox(height: 2),
                      Text(d['title'] as String, style: const TextStyle(
                          fontSize: 15, fontWeight: FontWeight.w900,
                          color: AppColors.textDark, height: 1.2)),
                    ]),
                  ),
                ),

                // ── Status badge + Deep dive stay at the BOTTOM-right ─────
                Positioned(left: 0, right: 0, bottom: 0,
                  child: Container(
                    padding: const EdgeInsets.fromLTRB(16, 20, 16, 14),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [Colors.white.withOpacity(0.0), Colors.white.withOpacity(0.95)],
                        begin: Alignment.topCenter, end: Alignment.bottomCenter,
                      ),
                    ),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                      const Spacer(),
                      Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.end, children: [
                        if (loading)
                          SizedBox(width: 16, height: 16, child: CircularProgressIndicator(strokeWidth: 2, color: color))
                        else
                          Container(
                            padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                            decoration: BoxDecoration(
                              color: statusColor.withOpacity(0.13),
                              borderRadius: BorderRadius.circular(8),
                              border: Border.all(color: statusColor.withOpacity(0.3)),
                            ),
                            child: Text(status, style: TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w900,
                                color: statusColor, letterSpacing: 0.6)),
                          ),
                        const SizedBox(height: 4),
                        Row(children: [
                          Text('Deep dive', style: TextStyle(fontSize: 12, color: color, fontWeight: FontWeight.w700)),
                          const SizedBox(width: 2),
                          Icon(Icons.arrow_forward_ios_rounded, size: 9, color: color),
                        ]),
                      ]),
                    ]),
                  ),
                ),
              ]),
            );
          },
        ),
      ),
    );
  }

  Widget _buildMicroScene(String apiType, Color color, double progress, bool loading) {
    switch (apiType) {
      case 'water':     return _IrrigationScene(wave: _waveCtrl.value, pulse: _pulseCtrl.value, float: _floatCtrl.value, progress: progress, loading: loading);
      case 'pest':      return _PestScene(wave: _waveCtrl.value, pulse: _pulseCtrl.value, float: _floatCtrl.value, progress: progress, loading: loading);
      case 'nutrient':  return _NutrientScene(wave: _waveCtrl.value, pulse: _pulseCtrl.value, float: _floatCtrl.value, progress: progress, loading: loading);
      case 'weather':   return _WeatherScene(wave: _waveCtrl.value, pulse: _pulseCtrl.value, float: _floatCtrl.value, progress: progress, loading: loading);
      default:          return const SizedBox();
    }
  }
}

// ── Inline recommendation banner below each card ──────────────────────────
class _InlineRecommendationBanner extends StatefulWidget {
  final Map<String, dynamic> rec;
  const _InlineRecommendationBanner({required this.rec});
  @override State<_InlineRecommendationBanner> createState() => _InlineRecommendationBannerState();
}

class _InlineRecommendationBannerState extends State<_InlineRecommendationBanner>
    with SingleTickerProviderStateMixin {
  late AnimationController _checkCtrl;
  late Animation<double> _checkScale;

  bool get _applied => appliedRecommendations.containsKey(widget.rec['title']);

  @override
  void initState() {
    super.initState();
    _checkCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 300));
    _checkScale = Tween<double>(begin: 0.0, end: 1.0)
        .animate(CurvedAnimation(parent: _checkCtrl, curve: Curves.elasticOut));
    if (_applied) _checkCtrl.value = 1.0;
  }

  @override void dispose() { _checkCtrl.dispose(); super.dispose(); }

  void _toggleApplied() {
    final title = widget.rec['title'] as String;
    setState(() {
      if (_applied) {
        appliedRecommendations.remove(title);
        _checkCtrl.reverse();
      } else {
        final now = DateTime.now();
        appliedRecommendations[title] = '${now.day}/${now.month} ${now.hour.toString().padLeft(2,'0')}:${now.minute.toString().padLeft(2,'0')}';
        _checkCtrl.forward();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final color    = widget.rec['color'] as Color;
    final priority = (widget.rec['priority'] as String).toUpperCase();
    final applied  = _applied;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      margin: const EdgeInsets.only(top: 6),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: applied ? const Color(0xFF1B5E20).withOpacity(0.07) : color.withOpacity(0.06),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: applied ? const Color(0xFF2E7D32).withOpacity(0.4) : color.withOpacity(0.18),
          width: applied ? 1.5 : 1.0,
        ),
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        // Icon
        Container(
          width: 28, height: 28,
          decoration: BoxDecoration(color: color.withOpacity(0.12), shape: BoxShape.circle),
          child: Center(child: Text(widget.rec['icon'] as String,
              style: const TextStyle(fontSize: 15))),
        ),
        const SizedBox(width: 10),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Text(widget.rec['title'] as String, style: TextStyle(
                fontSize: 14, fontWeight: FontWeight.w800,
                color: applied ? const Color(0xFF2E7D32) : color,
                decoration: applied ? TextDecoration.lineThrough : null)),
            const Spacer(),
            if (applied)
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                    color: const Color(0xFF2E7D32).withOpacity(0.12),
                    borderRadius: BorderRadius.circular(5)),
                child: const Text('APPLIED', style: TextStyle(
                    fontSize: 11, fontWeight: FontWeight.w900,
                    color: Color(0xFF2E7D32), letterSpacing: 0.5)),
              )
            else
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                    color: color.withOpacity(0.12), borderRadius: BorderRadius.circular(5)),
                child: Text(priority, style: TextStyle(
                    fontSize: 11, fontWeight: FontWeight.w900, color: color, letterSpacing: 0.5)),
              ),
          ]),
          const SizedBox(height: 3),
          Text(widget.rec['text'] as String, style: TextStyle(
              fontSize: 13, fontWeight: FontWeight.w500,
              color: applied ? AppColors.textLight : AppColors.textMedium,
              height: 1.4),
              maxLines: 2, overflow: TextOverflow.ellipsis),
        ])),
      ]),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  MICRO-SCENE PAINTERS
// ═══════════════════════════════════════════════════════════════════════════

// ── 1. IRRIGATION SCENE ────────────────────────────────────────────────────
class _IrrigationScene extends StatelessWidget {
  final double wave, pulse, float, progress;
  final bool loading;
  const _IrrigationScene({required this.wave, required this.pulse, required this.float, required this.progress, required this.loading});
  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _IrrigationPainter(wave: wave, pulse: pulse, float: float, progress: progress),
      child: Container(),
    );
  }
}

class _IrrigationPainter extends CustomPainter {
  final double wave, pulse, float, progress;
  _IrrigationPainter({required this.wave, required this.pulse, required this.float, required this.progress});

  @override
  void paint(Canvas canvas, Size size) {
    final rng = Random(42);
    final w = size.width; final h = size.height;

    // Sky gradient background
    final skyGrad = Paint()..shader = const LinearGradient(
      colors: [Color(0xFFE3F2FD), Color(0xFFB3E5FC)],
      begin: Alignment.topCenter, end: Alignment.bottomCenter,
    ).createShader(Rect.fromLTWH(0, 0, w, h));
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), skyGrad);

    // Soil base
    final soilY = h * 0.62;
    final moisture = progress.clamp(0.0, 1.0);
    final soilColor = Color.lerp(const Color(0xFFD7CCC8), const Color(0xFF5D4037), moisture)!;
    final soilPaint = Paint()..color = soilColor;
    canvas.drawRect(Rect.fromLTRB(0, soilY, w, h), soilPaint);

    // Soil texture lines
    final soilLinePaint = Paint()..color = Colors.black.withOpacity(0.06)..strokeWidth = 1;
    for (var i = 0; i < 5; i++) {
      final y = soilY + i * 8.0;
      canvas.drawLine(Offset(0, y), Offset(w, y), soilLinePaint);
    }

    // Animated water level in soil
    final waterLevel = soilY + (h - soilY) * (1 - moisture * 0.6);
    final waterPaint = Paint()..shader = LinearGradient(
      colors: [const Color(0xFF0288D1).withOpacity(0.35), const Color(0xFF0288D1).withOpacity(0.15)],
      begin: Alignment.topCenter, end: Alignment.bottomCenter,
    ).createShader(Rect.fromLTRB(0, waterLevel, w, h));
    canvas.drawRect(Rect.fromLTRB(0, waterLevel, w, h), waterPaint);

    // Water waves
    for (var waveIdx = 0; waveIdx < 2; waveIdx++) {
      final path = Path();
      final waveY = waterLevel + waveIdx * 6.0;
      path.moveTo(0, waveY);
      for (var x = 0.0; x <= w; x += 2) {
        final y = waveY + sin((x / w * 2 * pi) + wave * 2 * pi + waveIdx * pi) * 3.0;
        path.lineTo(x, y);
      }
      path.lineTo(w, h); path.lineTo(0, h); path.close();
      canvas.drawPath(path, Paint()
        ..color = const Color(0xFF0288D1).withOpacity(0.18 - waveIdx * 0.06)
        ..style = PaintingStyle.fill);
    }

    // Sprinkler arc
    final spX = w * 0.72; final spY = h * 0.22;
    final sprinklerBase = Paint()..color = const Color(0xFF455A64)..strokeWidth = 3..strokeCap = StrokeCap.round..style = PaintingStyle.stroke;
    canvas.drawLine(Offset(spX, spY), Offset(spX, spY + 28), sprinklerBase);
    canvas.drawLine(Offset(spX, spY), Offset(spX - 18, spY - 8), sprinklerBase);

    // Sprinkler water droplets
    final dropPaint = Paint()..color = const Color(0xFF29B6F6).withOpacity(0.8)..style = PaintingStyle.fill;
    for (var i = 0; i < 12; i++) {
      final t = (wave + i / 12.0) % 1.0;
      final angle = -pi * 0.3 - i * (pi * 0.1);
      final dist = t * 70;
      final dx = spX - 18 + cos(angle) * dist;
      final dy = spY - 8 + sin(angle) * dist + t * t * 30;
      final r = (1 - t) * 2.5;
      if (r > 0.3) canvas.drawCircle(Offset(dx, dy), r, dropPaint);
    }

    // Ripple rings on soil surface
    final ripplePaint = Paint()..color = const Color(0xFF0288D1).withOpacity((1 - pulse) * 0.4)..style = PaintingStyle.stroke..strokeWidth = 1.2;
    final rippleR = pulse * 18;
    if (rippleR > 2) {
      canvas.drawCircle(Offset(w * 0.3, waterLevel + 4), rippleR, ripplePaint);
      canvas.drawCircle(Offset(w * 0.3, waterLevel + 4), rippleR * 0.55, ripplePaint..color = const Color(0xFF0288D1).withOpacity((1 - pulse) * 0.25));
    }

    // Small floating drops
    for (var i = 0; i < 5; i++) {
      final baseX = w * (0.1 + i * 0.18);
      final floatY = soilY - 15 - float * 8 + i * 5.0;
      canvas.drawCircle(Offset(baseX, floatY), 1.8,
          Paint()..color = const Color(0xFF0288D1).withOpacity(0.5));
    }
  }

  @override bool shouldRepaint(_IrrigationPainter old) => true;
}

// ── 2. PEST SCENE ─────────────────────────────────────────────────────────
class _PestScene extends StatelessWidget {
  final double wave, pulse, float, progress;
  final bool loading;
  const _PestScene({required this.wave, required this.pulse, required this.float, required this.progress, required this.loading});
  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _PestPainter(wave: wave, pulse: pulse, float: float, progress: progress),
    );
  }
}

class _PestPainter extends CustomPainter {
  final double wave, pulse, float, progress;
  _PestPainter({required this.wave, required this.pulse, required this.float, required this.progress});
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width; final h = size.height;

    // Sky/field background
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), Paint()
      ..shader = const LinearGradient(colors: [Color(0xFFFCE4EC), Color(0xFFFFEBEE)],
          begin: Alignment.topLeft, end: Alignment.bottomRight)
          .createShader(Rect.fromLTWH(0, 0, w, h)));

    // Ground
    final groundY = h * 0.68;
    canvas.drawRect(Rect.fromLTRB(0, groundY, w, h), Paint()..color = const Color(0xFF795548));

    // Crop plant stem
    final plantX = w * 0.38; final plantY = groundY;
    final stemPaint = Paint()..color = const Color(0xFF388E3C)..strokeWidth = 4..strokeCap = StrokeCap.round..style = PaintingStyle.stroke;
    final leafShake = sin(wave * 2 * pi) * 3;
    canvas.drawLine(Offset(plantX, plantY), Offset(plantX + leafShake * 0.3, plantY - 80), stemPaint);

    // Leaves (shake with wind)
    void drawLeaf(double baseX, double baseY, bool left) {
      final leafPath = Path();
      final lx = left ? -1 : 1;
      final lShake = leafShake * lx;
      leafPath.moveTo(baseX, baseY);
      leafPath.quadraticBezierTo(baseX + lx * 28 + lShake, baseY - 14, baseX + lx * 18 + lShake, baseY - 28);
      leafPath.quadraticBezierTo(baseX + lx * 8, baseY - 18, baseX, baseY);
      canvas.drawPath(leafPath, Paint()..color = const Color(0xFF43A047)..style = PaintingStyle.fill);
      canvas.drawPath(leafPath, Paint()..color = const Color(0xFF2E7D32)..strokeWidth = 0.8..style = PaintingStyle.stroke);
    }
    drawLeaf(plantX, plantY - 40, true);
    drawLeaf(plantX, plantY - 55, false);
    drawLeaf(plantX, plantY - 22, true);

    // Top of plant
    final topPaint = Paint()..color = const Color(0xFF66BB6A)..style = PaintingStyle.fill;
    canvas.drawCircle(Offset(plantX + leafShake * 0.5, plantY - 88), 10, topPaint);

    // Animated insects crawling on leaves
    final severityCount = (progress * 6).ceil().clamp(1, 6);
    for (var i = 0; i < severityCount; i++) {
      final t = (wave + i / 6.0) % 1.0;
      final insectX = plantX - 30 + t * 60;
      final insectY = plantY - 35 - (i % 3) * 18.0 + sin(t * pi * 4 + i) * 4;
      _drawBug(canvas, insectX, insectY, i, t, progress);
    }

    // Flying insect
    final flyT = (wave * 0.7 + 0.3) % 1.0;
    final flyX = w * (0.1 + flyT * 0.5);
    final flyY = h * 0.25 + sin(flyT * pi * 6) * 10 + float * 8;
    _drawFlyingBug(canvas, flyX, flyY, wave);

    // Scanning ring warning pulse
    final scanR = 28 + pulse * 20;
    final scanPaint = Paint()
      ..color = const Color(0xFFD32F2F).withOpacity((1 - pulse) * 0.5)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    canvas.drawCircle(Offset(plantX, plantY - 50), scanR, scanPaint);
    final scanR2 = 18 + pulse * 12;
    canvas.drawCircle(Offset(plantX, plantY - 50), scanR2,
        scanPaint..color = const Color(0xFFE53935).withOpacity((1 - pulse) * 0.3));
  }

  void _drawBug(Canvas canvas, double x, double y, int idx, double t, double severity) {
    final colors = [const Color(0xFF4E342E), const Color(0xFF37474F), const Color(0xFF1B5E20)];
    final c = colors[idx % 3];
    canvas.drawOval(Rect.fromCenter(center: Offset(x, y), width: 7, height: 4.5),
        Paint()..color = c);
    canvas.drawOval(Rect.fromCenter(center: Offset(x + 2, y - 2.5), width: 4.5, height: 3.5),
        Paint()..color = c.withOpacity(0.85));
    // Legs
    final legPaint = Paint()..color = c.withOpacity(0.7)..strokeWidth = 0.8..style = PaintingStyle.stroke;
    for (var l = 0; l < 3; l++) {
      final legSway = sin(t * pi * 8 + l * 2) * 2;
      canvas.drawLine(Offset(x - 2 + l, y), Offset(x - 5 + l + legSway, y + 3), legPaint);
      canvas.drawLine(Offset(x - 2 + l, y), Offset(x - 5 + l - legSway, y - 3), legPaint);
    }
    // Spot pattern
    if (severity > 0.5) {
      canvas.drawCircle(Offset(x - 1, y), 1.0, Paint()..color = Colors.red.withOpacity(0.6));
    }
  }

  void _drawFlyingBug(Canvas canvas, double x, double y, double wave) {
    canvas.drawOval(Rect.fromCenter(center: Offset(x, y), width: 9, height: 5.5),
        Paint()..color = const Color(0xFF4A148C).withOpacity(0.75));
    // Wings
    final wingAngle = sin(wave * pi * 16) * 0.4;
    final wingPaint = Paint()..color = const Color(0xFF9575CD).withOpacity(0.5)..style = PaintingStyle.fill;
    final leftWing = Path()
      ..moveTo(x, y - 1)
      ..quadraticBezierTo(x - 12, y - 8 - wingAngle * 4, x - 16, y - 2)
      ..quadraticBezierTo(x - 8, y + 2, x, y - 1);
    final rightWing = Path()
      ..moveTo(x, y - 1)
      ..quadraticBezierTo(x + 12, y - 8 - wingAngle * 4, x + 16, y - 2)
      ..quadraticBezierTo(x + 8, y + 2, x, y - 1);
    canvas.drawPath(leftWing, wingPaint);
    canvas.drawPath(rightWing, wingPaint);
  }

  @override bool shouldRepaint(_PestPainter old) => true;
}

// ── 3. NUTRIENT SCENE ─────────────────────────────────────────────────────
class _NutrientScene extends StatelessWidget {
  final double wave, pulse, float, progress;
  final bool loading;
  const _NutrientScene({required this.wave, required this.pulse, required this.float, required this.progress, required this.loading});
  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _NutrientPainter(wave: wave, pulse: pulse, float: float, progress: progress),
    );
  }
}

class _NutrientPainter extends CustomPainter {
  final double wave, pulse, float, progress;
  _NutrientPainter({required this.wave, required this.pulse, required this.float, required this.progress});
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width; final h = size.height;

    // Background
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), Paint()
      ..shader = const LinearGradient(colors: [Color(0xFFE8F5E9), Color(0xFFF1F8E9)],
          begin: Alignment.topLeft, end: Alignment.bottomRight)
          .createShader(Rect.fromLTWH(0, 0, w, h)));

    final groundY = h * 0.55;

    // Underground root zone (semi-transparent soil)
    canvas.drawRect(Rect.fromLTRB(0, groundY, w, h), Paint()
      ..color = const Color(0xFF6D4C41).withOpacity(0.55));

    // Soil layers
    final layerPaint = Paint()..color = Colors.black.withOpacity(0.04);
    for (var i = 0; i < 4; i++) {
      canvas.drawLine(Offset(0, groundY + i * 12.0), Offset(w, groundY + i * 12.0), layerPaint..strokeWidth = 1.0);
    }

    // Plant stem above ground
    final plantX = w * 0.45;
    final stemPaint = Paint()..color = const Color(0xFF33691E)..strokeWidth = 3.5..strokeCap = StrokeCap.round..style = PaintingStyle.stroke;
    final leafBob = sin(wave * 2 * pi) * 2;
    canvas.drawLine(Offset(plantX, groundY), Offset(plantX + leafBob * 0.2, groundY - 72), stemPaint);

    // Leaves that pulse/grow
    final leafScale = 0.8 + pulse * 0.2;
    void drawNutrientLeaf(double bx, double by, bool left, double scale) {
      final lx = left ? -1.0 : 1.0;
      final path = Path()
        ..moveTo(bx, by)
        ..quadraticBezierTo(bx + lx * 22 * scale, by - 10 * scale, bx + lx * 14 * scale, by - 22 * scale)
        ..quadraticBezierTo(bx + lx * 4, by - 14 * scale, bx, by);
      canvas.drawPath(path, Paint()..color = const Color(0xFF558B2F)..style = PaintingStyle.fill);
    }
    drawNutrientLeaf(plantX + leafBob * 0.3, groundY - 38, true, leafScale);
    drawNutrientLeaf(plantX + leafBob * 0.3, groundY - 52, false, leafScale * 0.9);
    drawNutrientLeaf(plantX + leafBob * 0.2, groundY - 20, true, leafScale * 0.7);
    canvas.drawCircle(Offset(plantX + leafBob * 0.4, groundY - 80), 9 * leafScale,
        Paint()..color = const Color(0xFF689F38));

    // Root system
    void drawRoot(double startX, double startY, double angle, int depth, double thickness) {
      if (depth <= 0 || thickness < 0.5) return;
      final len = 18.0 + depth * 5;
      final endX = startX + cos(angle) * len;
      final endY = startY + sin(angle) * len;
      canvas.drawLine(Offset(startX, startY), Offset(endX, endY),
          Paint()..color = const Color(0xFF8D6E63).withOpacity(0.6)..strokeWidth = thickness..strokeCap = StrokeCap.round..style = PaintingStyle.stroke);
      drawRoot(endX, endY, angle - 0.5, depth - 1, thickness * 0.7);
      drawRoot(endX, endY, angle + 0.5, depth - 1, thickness * 0.6);
    }
    drawRoot(plantX, groundY + 2, pi * 0.5, 3, 2.5);
    drawRoot(plantX, groundY + 2, pi * 0.35, 3, 2.0);
    drawRoot(plantX, groundY + 2, pi * 0.65, 3, 2.0);
    drawRoot(plantX, groundY + 2, pi * 0.2, 2, 1.5);
    drawRoot(plantX, groundY + 2, pi * 0.8, 2, 1.5);

    // Glowing nutrient particles flowing up roots
    final nutrientColors = [const Color(0xFF00C853), const Color(0xFF2196F3), const Color(0xFFFFD600)];
    final particleCount = (progress * 14).round().clamp(3, 14);
    for (var i = 0; i < particleCount; i++) {
      final t = (wave + i / particleCount) % 1.0;
      // Particles travel up the root system
      final rootAngle = [-pi * 0.5, -pi * 0.35, -pi * 0.65][i % 3];
      final px = plantX + cos(rootAngle + pi) * t * 35;
      final py = groundY + sin(rootAngle + pi) * t * 35 - t * 30;
      final pColor = nutrientColors[i % 3];
      final glow = Paint()..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4.0);
      glow.color = pColor.withOpacity((1 - t) * 0.4);
      canvas.drawCircle(Offset(px, py), 4, glow);
      canvas.drawCircle(Offset(px, py), 2.5, Paint()..color = pColor.withOpacity(0.9 - t * 0.4));
    }

    // Root glow illumination
    if (progress > 0.3) {
      canvas.drawCircle(Offset(plantX, groundY + 22),
          18 + pulse * 8,
          Paint()
            ..color = const Color(0xFF66BB6A).withOpacity(0.12 + pulse * 0.08)
            ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 12.0));
    }
  }
  @override bool shouldRepaint(_NutrientPainter old) => true;
}

// ── 4. WEATHER SCENE ──────────────────────────────────────────────────────
class _WeatherScene extends StatelessWidget {
  final double wave, pulse, float, progress;
  final bool loading;
  const _WeatherScene({required this.wave, required this.pulse, required this.float, required this.progress, required this.loading});
  @override
  Widget build(BuildContext context) {
    return CustomPaint(
      painter: _WeatherPainter(wave: wave, pulse: pulse, float: float, progress: progress),
    );
  }
}

class _WeatherPainter extends CustomPainter {
  final double wave, pulse, float, progress;
  _WeatherPainter({required this.wave, required this.pulse, required this.float, required this.progress});
  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width; final h = size.height;
    // progress: high = good weather (sunny), low = bad (rainy/stormy)
    final sunny = progress;

    // Sky gradient — transitions between stormy and sunny
    final skyTop = Color.lerp(const Color(0xFF37474F), const Color(0xFF1565C0), sunny)!;
    final skyBot = Color.lerp(const Color(0xFF546E7A), const Color(0xFF42A5F5), sunny)!;
    canvas.drawRect(Rect.fromLTWH(0, 0, w, h), Paint()
      ..shader = LinearGradient(colors: [skyTop, skyBot],
          begin: Alignment.topCenter, end: Alignment.bottomCenter)
          .createShader(Rect.fromLTWH(0, 0, w, h)));

    // Sun
    if (sunny > 0.3) {
      final sunX = w * 0.7; final sunY = h * 0.22;
      const sunR = 22.0;
      final sunOpacity = ((sunny - 0.3) / 0.7).clamp(0.0, 1.0);
      // Sun glow
      canvas.drawCircle(Offset(sunX, sunY), sunR + 10 + pulse * 6,
          Paint()..color = const Color(0xFFFFEB3B).withOpacity(sunOpacity * 0.25)..maskFilter = const MaskFilter.blur(BlurStyle.normal, 8));
      canvas.drawCircle(Offset(sunX, sunY), sunR,
          Paint()..color = const Color(0xFFFDD835).withOpacity(sunOpacity));
      // Sun rays
      final rayPaint = Paint()..color = const Color(0xFFFFF176).withOpacity(sunOpacity * 0.6)..strokeWidth = 2..strokeCap = StrokeCap.round..style = PaintingStyle.stroke;
      for (var i = 0; i < 8; i++) {
        final angle = i * pi / 4 + wave * pi * 0.5;
        final inner = sunR + 4;
        final outer = sunR + 12 + sin(wave * pi * 2 + i) * 3;
        canvas.drawLine(
          Offset(sunX + cos(angle) * inner, sunY + sin(angle) * inner),
          Offset(sunX + cos(angle) * outer, sunY + sin(angle) * outer),
          rayPaint,
        );
      }
    }

    // Clouds — float gently
    void drawCloud(double cx, double cy, double scale, double opacity) {
      final cp = Paint()..color = Colors.white.withOpacity(opacity);
      canvas.drawCircle(Offset(cx, cy), 14 * scale, cp);
      canvas.drawCircle(Offset(cx + 14 * scale, cy + 4 * scale), 11 * scale, cp);
      canvas.drawCircle(Offset(cx - 12 * scale, cy + 4 * scale), 10 * scale, cp);
      canvas.drawCircle(Offset(cx + 6 * scale, cy - 6 * scale), 9 * scale, cp);
      canvas.drawCircle(Offset(cx - 4 * scale, cy - 4 * scale), 8 * scale, cp);
    }
    final cloud1X = w * 0.2 + float * 6;
    drawCloud(cloud1X, h * 0.22 + float * 3, 1.0, sunny < 0.7 ? 0.9 : 0.5);
    drawCloud(w * 0.55 + float * 4, h * 0.18 - float * 2, 0.7, 0.6);

    // Rain drops (when progress low)
    if (sunny < 0.6) {
      final rainOpacity = ((0.6 - sunny) / 0.6).clamp(0.0, 1.0);
      final rainPaint = Paint()..color = const Color(0xFF90CAF9).withOpacity(rainOpacity * 0.8)..strokeWidth = 1.5..strokeCap = StrokeCap.round..style = PaintingStyle.stroke;
      for (var i = 0; i < 18; i++) {
        final col = (i % 6) * (w / 6);
        final t = (wave * 1.5 + i * 0.17) % 1.0;
        final rainY = t * h;
        canvas.drawLine(Offset(col + sin(i * 1.3) * 8, rainY), Offset(col + sin(i * 1.3) * 8 - 3, rainY + 10), rainPaint);
      }
    }

    // Wind particles
    final windPaint = Paint()..color = Colors.white.withOpacity(0.25)..strokeWidth = 1..strokeCap = StrokeCap.round..style = PaintingStyle.stroke;
    for (var i = 0; i < 5; i++) {
      final t = (wave * 0.8 + i * 0.2) % 1.0;
      final windY = h * (0.3 + i * 0.08);
      final windX = t * (w + 40) - 20;
      final len = 15 + i * 5.0;
      canvas.drawLine(Offset(windX, windY), Offset(windX + len, windY + sin(t * pi) * 3), windPaint);
    }

    // Ground / farm field
    final fieldColor = Color.lerp(const Color(0xFF33691E), const Color(0xFF558B2F), sunny)!;
    canvas.drawRect(Rect.fromLTRB(0, h * 0.72, w, h), Paint()..color = fieldColor);
    // Crop rows on field
    final cropPaint = Paint()..color = Colors.black.withOpacity(0.08)..strokeWidth = 2;
    for (var i = 0; i < 6; i++) {
      final rx = w * 0.08 + i * (w / 6);
      canvas.drawLine(Offset(rx, h * 0.72), Offset(rx + 8, h), cropPaint);
    }
  }
  @override bool shouldRepaint(_WeatherPainter old) => true;
}



// ═══════════════════════════════════════════════════════════════════════════
//  WEATHER TEMPERATURE & RAIN CHART
//  Shows today's hourly temp curve + rain % bars, plus 7-day summary row.
// ═══════════════════════════════════════════════════════════════════════════
class _WeatherTempChart extends StatefulWidget {
  final TempForecastResult? tempForecast;
  final WeatherData?        weather;
  final Color               color;
  const _WeatherTempChart({this.tempForecast, this.weather, required this.color});
  @override State<_WeatherTempChart> createState() => _WeatherTempChartState();
}

class _WeatherTempChartState extends State<_WeatherTempChart>
    with TickerProviderStateMixin {

  // ── Tab ──────────────────────────────────────────────────────────────
  int _tabIdx = 0;
  static const List<String> _tabs = ['Hourly', 'Weekly', 'Monthly'];

  // ── Animation controllers ─────────────────────────────────────────────
  late AnimationController _fadeCtrl;
  late AnimationController _slideCtrl;
  late AnimationController _particleCtrl;
  late Animation<double>   _fadeAnim;
  late Animation<Offset>   _slideAnim;

  // ── Card tap scale ─────────────────────────────────────────────────────
  final List<double> _cardScales = List.filled(6, 1.0);

  @override
  void initState() {
    super.initState();
    _fadeCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 600))
      ..forward();
    _slideCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 500))
      ..forward();
    _particleCtrl = AnimationController(
        vsync: this, duration: const Duration(seconds: 3))
      ..repeat();
    _fadeAnim  = CurvedAnimation(parent: _fadeCtrl,  curve: Curves.easeOut);
    _slideAnim = Tween<Offset>(begin: const Offset(0, 0.08), end: Offset.zero)
        .animate(CurvedAnimation(parent: _slideCtrl, curve: Curves.easeOutCubic));
  }

  @override
  void dispose() {
    _fadeCtrl.dispose();
    _slideCtrl.dispose();
    _particleCtrl.dispose();
    super.dispose();
  }

  void _switchTab(int i) {
    _fadeCtrl.forward(from: 0);
    _slideCtrl.forward(from: 0);
    setState(() => _tabIdx = i);
  }

  // ── Condition helpers ─────────────────────────────────────────────────
  String _condLabel(WeatherData? w) {
    if (w == null) return 'Loading…';
    switch (w.condition) {
      case WeatherCondition.clearDay:          return 'SUNNY';
      case WeatherCondition.partlyCloudyDay:   return 'PARTLY CLOUDY';
      case WeatherCondition.cloudy:            return 'CLOUDY';
      case WeatherCondition.rain:              return 'RAINY';
      case WeatherCondition.thunderstorm:      return 'THUNDERSTORM';
      case WeatherCondition.foggy:             return 'FOGGY';
      case WeatherCondition.clearNight:        return 'CLEAR NIGHT';
      case WeatherCondition.partlyCloudyNight: return 'PARTLY CLOUDY';
      default:                                 return 'LOADING…';
    }
  }

  String _rainEmoji(double pct) => pct >= 60 ? '🌧️' : pct >= 30 ? '⛅' : '☀️';

  Color _weatherCardColor(double rainPct) {
    if (rainPct >= 60) return const Color(0xFF5C7DB5); // rainy — blue
    if (rainPct >= 30) return const Color(0xFFB0BEC5); // cloudy — grey-blue
    return const Color(0xFFFFF9E6);                    // sunny — warm white
  }

  Color _weatherCardTextColor(double rainPct) {
    if (rainPct >= 30) return Colors.white;
    return const Color(0xFF1A1A1A);
  }
  String _hourLabel(String t) {
    try {
      final dt = DateTime.parse(t);
      final h = dt.hour;
      return h == 0 ? '12am' : h < 12 ? '${h}am' : h == 12 ? '12pm' : '${h-12}pm';
    } catch (_) { return t.length >= 13 ? t.substring(11, 13) : t; }
  }

  String _uvVal(WeatherData? w) {
    if (w == null) return '--';
    final h = DateTime.now().hour;
    if (h < 7 || h > 18) return '0';
    switch (w.condition) {
      case WeatherCondition.clearDay:        return h >= 10 && h <= 14 ? '8' : '4';
      case WeatherCondition.partlyCloudyDay: return '4';
      case WeatherCondition.cloudy:          return '2';
      default:                               return '1';
    }
  }

  String _windDir() {
    const d = ['N','NE','E','SE','S','SW','W','NW'];
    return d[DateTime.now().second % 8];
  }

  String _farmTip(WeatherData w) {
    switch (w.condition) {
      case WeatherCondition.rain:
      case WeatherCondition.thunderstorm:
        return 'Rain expected. Hold irrigation and avoid field operations.';
      case WeatherCondition.clearDay:
        return 'Good farming conditions today. Ideal time for field inspection.';
      case WeatherCondition.cloudy:
        return 'Cloudy skies. Good time for transplanting and fertilizer application.';
      default:
        return 'Monitor soil moisture and plan irrigation accordingly.';
    }
  }

  // ── Weather animated scene ────────────────────────────────────────────
  Widget _weatherScene(WeatherData? w) {
    return SizedBox(
      height: 90,
      child: AnimatedBuilder(
        animation: _particleCtrl,
        builder: (_, __) {
          final t = _particleCtrl.value;
          final cond = w?.condition;
          return CustomPaint(
            painter: _WeatherScenePainter(t: t, condition: cond),
            size: const Size(double.infinity, 90),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final tf = widget.tempForecast;
    final w  = widget.weather;
    const bg = Color(0xFFF2F7F2);

    return FadeTransition(
      opacity: _fadeAnim,
      child: SlideTransition(
        position: _slideAnim,
        child: Container(
          decoration: BoxDecoration(
            color: bg,
            borderRadius: BorderRadius.circular(28),
            boxShadow: [BoxShadow(
                color: Colors.black.withOpacity(0.07),
                blurRadius: 20, offset: const Offset(0, 6))],
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

            // ── Header: Farm + date ──────────────────────────────────────
            Padding(
              padding: const EdgeInsets.fromLTRB(20, 20, 20, 0),
              child: Row(children: [
                const Icon(Icons.location_on_rounded,
                    size: 14, color: Color(0xFF2E7D32)),
                const SizedBox(width: 4),
                const Text('Farm',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700,
                        color: Color(0xFF2E7D32))),
                const Spacer(),
                Text(
                  _dateLabel(),
                  style: const TextStyle(fontSize: 14,
                      color: Color(0xFF9E9E9E), fontWeight: FontWeight.w500),
                ),
              ]),
            ),

            const SizedBox(height: 10),

            // ── Animated weather scene ───────────────────────────────────
            _weatherScene(w),

            // ── Big temperature ───────────────────────────────────────────
            Center(
              child: Text(
                w != null ? '${w.tempC.round()}°C' : '--°C',
                style: const TextStyle(
                  fontSize: 64,
                  fontWeight: FontWeight.w300,
                  color: Color(0xFF1A1A1A),
                  height: 1.0,
                  letterSpacing: -2,
                ),
              ),
            ),

            const SizedBox(height: 6),

            // ── Condition label ───────────────────────────────────────────
            Center(
              child: Text(
                _condLabel(w),
                style: const TextStyle(
                  fontSize: 14, fontWeight: FontWeight.w800,
                  color: Color(0xFF2E7D32), letterSpacing: 2.0,
                ),
              ),
            ),

            if (w != null) ...[
              const SizedBox(height: 4),
              Center(
                child: Text(
                  'Real feel ${w.feelsLikeC.round()}°C',
                  style: const TextStyle(fontSize: 14,
                      color: Color(0xFF9E9E9E), fontWeight: FontWeight.w400),
                ),
              ),
            ],

            const SizedBox(height: 20),

            // ── 6-card metrics grid ──────────────────────────────────────
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: GridView.count(
                crossAxisCount: 3,
                shrinkWrap: true,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisSpacing: 10,
                mainAxisSpacing: 10,
                childAspectRatio: 1.1,
                children: [
                  _metricCard(0, '💧', '${w?.humidity ?? '--'}%', 'Humidity',
                      const Color(0xFF1565C0)),
                  _metricCard(1, '💨',
                      w != null ? '${(w.windSpeedMs*3.6).toStringAsFixed(1)} m/s' : '--',
                      'Wind', const Color(0xFF0288D1)),
                  _metricCard(2, '🧭', _windDir(), 'Direction',
                      const Color(0xFF6D4C41)),
                  _metricCard(3, '🌧️',
                      w != null
                          ? '${(w.rainMmLastHour ?? 0.0).toStringAsFixed(1)} mm'
                          : '--',
                      'Rain 1h', const Color(0xFF5C6BC0)),
                  _metricCard(4, '🌿',
                      tf != null && tf.days.isNotEmpty
                          ? '${tf.days[0].avgRainPct.toStringAsFixed(1)} mm'
                          : '--',
                      'ET Today', const Color(0xFF2E7D32)),
                  _metricCard(5, '☀️', _uvVal(w), 'UV Index',
                      const Color(0xFFF57F17)),
                ],
              ),
            ),

            const SizedBox(height: 16),

            // ── Farming tip ───────────────────────────────────────────────
            if (w != null)
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04),
                        blurRadius: 8)],
                  ),
                  child: Row(children: [
                    const Text('🌾', style: TextStyle(fontSize: 24)),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(_farmTip(w),
                          style: const TextStyle(fontSize: 14,
                              fontWeight: FontWeight.w500,
                              color: Color(0xFF424242), height: 1.5)),
                    ),
                  ]),
                ),
              ),

            const SizedBox(height: 20),

            // ── Forecast section ─────────────────────────────────────────
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Row(children: [
                Text('${_tabs[_tabIdx]} Forecast',
                    style: const TextStyle(fontSize: 15,
                        fontWeight: FontWeight.w800, color: Color(0xFF1A1A1A))),
                const Spacer(),
                // Segmented toggle
                Container(
                  padding: const EdgeInsets.all(3),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.05),
                        blurRadius: 6)],
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min,
                      children: List.generate(_tabs.length, (i) {
                    final sel = _tabIdx == i;
                    return GestureDetector(
                      onTap: () => _switchTab(i),
                      child: AnimatedContainer(
                        duration: const Duration(milliseconds: 200),
                        padding: const EdgeInsets.symmetric(
                            horizontal: 10, vertical: 6),
                        decoration: BoxDecoration(
                          color: sel
                              ? const Color(0xFF2E7D32)
                              : Colors.transparent,
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(_tabs[i],
                            style: TextStyle(
                              fontSize: 13, fontWeight: FontWeight.w700,
                              color: sel ? Colors.white
                                  : const Color(0xFF9E9E9E),
                            )),
                      ),
                    );
                  })),
                ),
              ]),
            ),

            const SizedBox(height: 12),

            // ── Animated forecast content ────────────────────────────────
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 350),
              switchInCurve: Curves.easeOutCubic,
              switchOutCurve: Curves.easeIn,
              transitionBuilder: (child, anim) => FadeTransition(
                opacity: anim,
                child: SlideTransition(
                  position: Tween<Offset>(
                    begin: const Offset(0.05, 0),
                    end: Offset.zero,
                  ).animate(anim),
                  child: child,
                ),
              ),
              child: KeyedSubtree(
                key: ValueKey(_tabIdx),
                child: _tabIdx == 0
                    ? _hourlyForecast(tf)
                    : _tabIdx == 1
                        ? _weeklyForecast(tf)
                        : _monthlyForecast(tf),
              ),
            ),

            const SizedBox(height: 20),
          ]),
        ),
      ),
    );
  }

  // ── Metric card ──────────────────────────────────────────────────────
  Widget _metricCard(int idx, String emoji, String value, String label, Color accent) {
    return GestureDetector(
      onTapDown: (_) => setState(() => _cardScales[idx] = 0.94),
      onTapUp:   (_) => setState(() => _cardScales[idx] = 1.0),
      onTapCancel: ()  => setState(() => _cardScales[idx] = 1.0),
      child: AnimatedScale(
        scale: _cardScales[idx],
        duration: const Duration(milliseconds: 120),
        child: Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.06),
                blurRadius: 10, offset: const Offset(0, 3))],
          ),
          child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
            Text(emoji, style: const TextStyle(fontSize: 26)),
            const SizedBox(height: 6),
            Text(value,
                style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800,
                    color: accent),
                maxLines: 1, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 2),
            Text(label,
                style: const TextStyle(fontSize: 12,
                    color: Color(0xFF9E9E9E), fontWeight: FontWeight.w600)),
          ]),
        ),
      ),
    );
  }

  // ── Hourly forecast ──────────────────────────────────────────────────
  Widget _hourlyForecast(TempForecastResult? tf) {
    final hourly = tf?.days.isNotEmpty == true ? tf!.days[0].hourly : <TempHourPoint>[];
    if (hourly.isEmpty) return _noData('Hourly data unavailable');
    return SizedBox(
      height: 112,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: hourly.length,
        itemBuilder: (_, i) {
          final h = hourly[i];
          return Container(
            width: 62,
            margin: const EdgeInsets.only(right: 8),
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 4),
            decoration: BoxDecoration(
              color: _weatherCardColor(h.rainPct.toDouble()),
              borderRadius: BorderRadius.circular(16),
              boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.08),
                  blurRadius: 6)],
            ),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Text(_hourLabel(h.time),
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700,
                      color: _weatherCardTextColor(h.rainPct.toDouble()))),
              const SizedBox(height: 6),
              _WeatherAnimIcon(rainPct: h.rainPct.toDouble(), tempC: h.tempC.toDouble()),
              const SizedBox(height: 4),
              Text('${h.tempC.round()}°',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800,
                      color: _weatherCardTextColor(h.rainPct.toDouble()))),
            ]),
          );
        },
      ),
    );
  }

  // ── Weekly forecast ──────────────────────────────────────────────────
  Widget _weeklyForecast(TempForecastResult? tf) {
    if (tf == null || tf.days.isEmpty) return _noData('Weekly data unavailable');
    return SizedBox(
      height: 112,
      child: ListView.builder(
        scrollDirection: Axis.horizontal,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: tf.days.take(7).length,
        itemBuilder: (_, i) {
          final d = tf.days[i];
          final isToday = i == 0;
          return Container(
            width: 68,
            margin: const EdgeInsets.only(right: 8),
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 6),
            decoration: BoxDecoration(
              color: isToday ? const Color(0xFF2E7D32) : _weatherCardColor(d.avgRainPct),
              borderRadius: BorderRadius.circular(16),
              boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.08),
                  blurRadius: 6)],
            ),
            child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
              Text(isToday ? 'Today' : d.dayLabel,
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700,
                      color: isToday ? Colors.white70 : _weatherCardTextColor(d.avgRainPct))),
              const SizedBox(height: 5),
              _WeatherAnimIcon(rainPct: d.avgRainPct, tempC: d.avgTempC),
              const SizedBox(height: 3),
              Text('${d.avgTempC.round()}°',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800,
                      color: isToday ? Colors.white : _weatherCardTextColor(d.avgRainPct))),
            ]),
          );
        },
      ),
    );
  }

  // ── Monthly forecast ─────────────────────────────────────────────────
  Widget _monthlyForecast(TempForecastResult? tf) {
    if (tf == null || tf.days.isEmpty) return _noData('Monthly data unavailable');
    // Group into weeks of 7
    final days = tf.days;
    final weekCount = (days.length / 7).ceil();
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 16),
      child: Column(
        children: List.generate(weekCount.clamp(0, 5), (w) {
          final start = w * 7;
          final end = (start + 7).clamp(0, days.length);
          final weekDays = days.sublist(start, end);
          final avgTemp = weekDays.map((d) => d.avgTempC)
              .reduce((a,b) => a+b) / weekDays.length;
          final totalRain = weekDays.map((d) => d.avgRainPct)
              .reduce((a,b) => a+b);
          return Container(
            margin: const EdgeInsets.only(bottom: 8),
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(14),
              boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04),
                  blurRadius: 6)],
            ),
            child: Row(children: [
              Text('Week ${w+1}',
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700,
                      color: Color(0xFF1A1A1A))),
              const Spacer(),
              _WeatherAnimIcon(rainPct: totalRain / weekDays.length, tempC: avgTemp, size: 24),
              const SizedBox(width: 10),
              Text('${avgTemp.round()}°C',
                  style: const TextStyle(fontSize: 15,
                      fontWeight: FontWeight.w800, color: Color(0xFF1A1A1A))),
            ]),
          );
        }),
      ),
    );
  }

  Widget _noData(String msg) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 16),
    child: Text(msg, style: const TextStyle(fontSize: 14,
        color: Color(0xFF9E9E9E))),
  );

  String _dateLabel() {
    final now = DateTime.now();
    const days = ['Monday','Tuesday','Wednesday','Thursday','Friday','Saturday','Sunday'];
    const months = ['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];
    return '${days[now.weekday-1]}, ${now.day} ${months[now.month-1]}';
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  WEATHER SCENE PAINTER — lightweight animated weather for each condition
// ═══════════════════════════════════════════════════════════════════════════
class _WeatherScenePainter extends CustomPainter {
  final double t;
  final WeatherCondition? condition;
  const _WeatherScenePainter({required this.t, this.condition});

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;

    switch (condition) {
      case WeatherCondition.clearDay:
        _drawSun(canvas, size, cx, cy, t);
        break;
      case WeatherCondition.partlyCloudyDay:
        _drawSun(canvas, size, cx - 20, cy, t, small: true);
        _drawCloud(canvas, cx + 10, cy + 5, 50, 24, t * 0.3, Colors.white);
        break;
      case WeatherCondition.cloudy:
      case WeatherCondition.partlyCloudyNight:
        _drawCloud(canvas, cx - 30, cy, 60, 28, t * 0.2, Colors.white);
        _drawCloud(canvas, cx + 25, cy + 8, 45, 22, t * 0.25 + 0.1,
            Colors.grey.shade200);
        break;
      case WeatherCondition.rain:
        _drawCloud(canvas, cx, cy - 10, 65, 30, t * 0.15, Colors.grey.shade400);
        _drawRain(canvas, size, t, dense: false);
        break;
      case WeatherCondition.thunderstorm:
        _drawCloud(canvas, cx, cy - 10, 70, 32, t * 0.1, Colors.grey.shade600);
        _drawRain(canvas, size, t, dense: true);
        _drawLightning(canvas, cx, cy, t);
        break;
      case WeatherCondition.foggy:
        _drawFog(canvas, size, t);
        break;
      case WeatherCondition.clearNight:
        _drawMoon(canvas, cx, cy, t);
        _drawStars(canvas, size, t);
        break;
      default:
        _drawSun(canvas, size, cx, cy, t, small: true);
        _drawCloud(canvas, cx + 15, cy + 5, 48, 22, t * 0.3, Colors.white);
    }
  }

  void _drawSun(Canvas canvas, Size size, double cx, double cy, double t,
      {bool small = false}) {
    final r = small ? 14.0 : 20.0;
    final glowR = small ? 22.0 : 32.0;
    // Glow
    final glowPaint = Paint()
      ..color = const Color(0xFFFFD600).withOpacity(0.18 + 0.08 * sin(t * pi * 2))
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 14);
    canvas.drawCircle(Offset(cx, cy), glowR, glowPaint);
    // Sun body
    final sunPaint = Paint()..color = const Color(0xFFFFB300);
    canvas.drawCircle(Offset(cx, cy), r, sunPaint);
    // Rays
    final rayPaint = Paint()
      ..color = const Color(0xFFFFD600).withOpacity(0.7)
      ..strokeWidth = 2.0
      ..strokeCap = StrokeCap.round;
    final angle0 = t * pi * 2;
    for (int i = 0; i < 8; i++) {
      final a = angle0 + i * pi / 4;
      final r1 = r + 4;
      final r2 = r + 10;
      canvas.drawLine(
        Offset(cx + r1 * cos(a), cy + r1 * sin(a)),
        Offset(cx + r2 * cos(a), cy + r2 * sin(a)),
        rayPaint,
      );
    }
  }

  void _drawCloud(Canvas canvas, double cx, double cy, double w, double h,
      double offset, Color color) {
    final x = cx + offset * 30;
    final paint = Paint()..color = color;
    final rect = RRect.fromRectAndRadius(
        Rect.fromCenter(center: Offset(x, cy), width: w, height: h),
        Radius.circular(h / 2));
    canvas.drawRRect(rect, paint);
    canvas.drawCircle(Offset(x - w * 0.2, cy - h * 0.3), h * 0.45, paint);
    canvas.drawCircle(Offset(x + w * 0.1, cy - h * 0.4), h * 0.38, paint);
  }

  void _drawRain(Canvas canvas, Size size, double t, {bool dense = false}) {
    final paint = Paint()
      ..color = const Color(0xFF90CAF9).withOpacity(0.7)
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    final count = dense ? 18 : 10;
    for (int i = 0; i < count; i++) {
      final x = (i * size.width / count + t * 40) % size.width;
      final y = (i * 8.0 + t * 60) % size.height;
      canvas.drawLine(Offset(x, y), Offset(x - 3, y + 10), paint);
    }
  }

  void _drawLightning(Canvas canvas, double cx, double cy, double t) {
    if ((t * 5).floor() % 7 != 0) return;
    final paint = Paint()
      ..color = const Color(0xFFFFEB3B)
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;
    final path = Path()
      ..moveTo(cx, cy - 5)
      ..lineTo(cx - 8, cy + 10)
      ..lineTo(cx, cy + 8)
      ..lineTo(cx - 6, cy + 25);
    canvas.drawPath(path, paint);
  }

  void _drawFog(Canvas canvas, Size size, double t) {
    final paint = Paint()
      ..color = Colors.grey.shade300.withOpacity(0.55)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10);
    for (int i = 0; i < 3; i++) {
      final y = 20.0 + i * 25;
      final x = (t * 40 + i * 50) % (size.width + 60) - 30;
      canvas.drawRRect(
        RRect.fromRectAndRadius(
            Rect.fromLTWH(x, y, size.width * 0.6, 16),
            const Radius.circular(8)),
        paint,
      );
    }
  }

  void _drawMoon(Canvas canvas, double cx, double cy, double t) {
    final paint = Paint()..color = const Color(0xFFFFECB3);
    canvas.drawCircle(Offset(cx, cy), 20, paint);
    final mask = Paint()..color = const Color(0xFFF0F7F0);
    canvas.drawCircle(Offset(cx + 10, cy - 6), 16, mask);
  }

  void _drawStars(Canvas canvas, Size size, double t) {
    final paint = Paint()..color = Colors.white.withOpacity(0.6);
    final positions = [
      Offset(size.width * 0.2, 15),
      Offset(size.width * 0.7, 10),
      Offset(size.width * 0.85, 30),
      Offset(size.width * 0.1, 40),
    ];
    for (final p in positions) {
      final pulse = (sin(t * pi * 2 + p.dx) + 1) / 2;
      canvas.drawCircle(p, 1.5 + pulse, paint..color =
          Colors.white.withOpacity(0.4 + 0.4 * pulse));
    }
  }

  @override
  bool shouldRepaint(_WeatherScenePainter old) =>
      old.t != t || old.condition != condition;
}





// ═══════════════════════════════════════════════════════════════════════════
//  WATER BALANCE DETAIL WIDGET
//  Layout: header stats + daily candle chart (tappable) +
//  hourly water line chart + separate NDMI trend card.
// ═══════════════════════════════════════════════════════════════════════════
class _WaterBalanceDetailWidget extends StatefulWidget {
  final WaterRemainResult? result;
  final bool loading;
  final String? error;
  final Color color;
  final List<Color> gradColors;
  const _WaterBalanceDetailWidget({
    required this.result,
    required this.loading,
    required this.error,
    required this.color,
    required this.gradColors,
  });
  @override State<_WaterBalanceDetailWidget> createState() => _WaterBalanceDetailWidgetState();
}

class _WaterBalanceDetailWidgetState extends State<_WaterBalanceDetailWidget> {
  int _selDay = -1;
  bool _showHourly = true; // toggle between hourly and daily view

  Widget _tabBtn(String label, bool active, VoidCallback onTap) =>
      GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          decoration: BoxDecoration(
            color: active ? const Color(0xFF1565C0) : Colors.grey.shade100,
            borderRadius: BorderRadius.circular(20)),
          child: Text(label, style: TextStyle(
              fontSize: 13, fontWeight: FontWeight.w700,
              color: active ? Colors.white : Colors.grey.shade600)),
        ),
      );

  @override
  void initState() {
    super.initState();
    if (widget.result != null) {
      _selDay = (widget.result!.timeSeries.length - 1).clamp(0, 999);
    }
  }

  @override
  void didUpdateWidget(_WaterBalanceDetailWidget old) {
    super.didUpdateWidget(old);
    if (widget.result != null && _selDay == -1) {
      _selDay = (widget.result!.timeSeries.length - 1).clamp(0, 999);
    }
  }

  Color _ndmiColor(double v) => v <= -0.3 ? const Color(0xFF2FC0D3)
      : v <= 0.0 ? const Color(0xFF4365D4)
      : v <= 0.1 ? const Color(0xFF473CDF)
      : v <= 0.24 ? const Color(0xFF2116BF)
      : const Color(0xFF000475);

  String _ndmiLabel(double v) => v <= -0.3 ? 'Less'
      : v <= 0.0 ? 'Adequate'
      : v <= 0.1 ? 'Excellent'
      : v <= 0.24 ? 'Excess'
      : 'Shallow Water';

  Widget _legendDot(Color c) => Container(
      width: 8, height: 8,
      decoration: BoxDecoration(shape: BoxShape.circle, color: c));

  Widget _ndmiZoneChip(String range, String label, Color c) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
    decoration: BoxDecoration(
      color: c.withOpacity(0.10),
      borderRadius: BorderRadius.circular(8),
      border: Border.all(color: c.withOpacity(0.35))),
    child: Column(children: [
      Text(range, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: c)),
      Text(label, style: TextStyle(fontSize: 11, color: c.withOpacity(0.7))),
    ]),
  );

  Widget _dayStatChip(String label, String value, Color c) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
    decoration: BoxDecoration(
      color: c.withOpacity(0.10),
      borderRadius: BorderRadius.circular(12),
      border: Border.all(color: c.withOpacity(0.35))),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisAlignment: MainAxisAlignment.center, children: [
      Text(label, style: TextStyle(fontSize: 12, color: c.withOpacity(0.75), fontWeight: FontWeight.w700)),
      const SizedBox(height: 4),
      Text(value, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: c, height: 1.2)),
    ]),
  );

  @override
  Widget build(BuildContext context) {
    if (widget.loading) {
      return Container(
        padding: const EdgeInsets.all(24),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18),
          boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.06), blurRadius: 10)]),
        child: Column(children: [
          const CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF1565C0)),
          const SizedBox(height: 12),
          Text('Loading water balance data…', style: TextStyle(fontSize: 14, color: Colors.grey.shade500)),
          Text('This may take up to 30 seconds', style: TextStyle(fontSize: 12, color: Colors.grey.shade400)),
        ]),
      );
    }
    if (widget.result == null) {
      return Container(
        padding: const EdgeInsets.all(20),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18),
          boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.06), blurRadius: 10)]),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          const Icon(Icons.warning_amber_rounded, color: Color(0xFFF57C00), size: 24),
          const SizedBox(height: 8),
          const Text('Water balance unavailable', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.textDark)),
          const SizedBox(height: 4),
          Text('Unable to load water balance data. Please try again.',
              style: const TextStyle(fontSize: 13, color: AppColors.textLight)),
        ]),
      );
    }

    final r  = widget.result!;
    final ts = r.timeSeries;
    if (_selDay < 0 || _selDay >= ts.length) {
      _selDay = (ts.length - 1).clamp(0, 999);
    }
    final selDay = ts.isEmpty ? null : ts[_selDay];
    final ndmi   = r.latestNdmi ?? 0.0;

    final currentRemain = selDay?.waterRemainLiters ?? 0.0;
    final currentEtoL   = selDay?.etoLossLiters     ?? 0.0;
    final currentEtoMm  = selDay?.etoSumMm          ?? 0.0;

    final maxRemain = ts.isEmpty ? 1.0 :
        ts.map((d) => d.waterRemainLiters.abs()).reduce((a, b) => a > b ? a : b).clamp(1.0, double.infinity);

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

      // ── Card 1: Water Balance ──────────────────────────────────────────
      Container(
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.06), blurRadius: 10)],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

          // Dark header with NDMI badge
          Container(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
            decoration: const BoxDecoration(
              color: Color(0xFF1A3A5C),
              borderRadius: BorderRadius.only(
                topLeft: Radius.circular(18), topRight: Radius.circular(18)),
            ),
            child: Row(children: [
              const Icon(Icons.water_drop_outlined, color: Colors.white70, size: 14),
              const SizedBox(width: 6),
              const Text('WATER BALANCE · CROP',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800,
                      color: Colors.white70, letterSpacing: 0.5)),
              const Spacer(),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: _ndmiColor(ndmi).withOpacity(0.28),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: _ndmiColor(ndmi).withOpacity(0.55))),
                child: Text('NDMI ${ndmi.toStringAsFixed(3)}',
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: Colors.white)),
              ),
            ]),
          ),

          // Stats: Irrigation needed + ETo loss (no Field Area)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
            child: Row(children: [
              Expanded(child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: currentRemain < 0 ? const Color(0xFFFFEBEE) : const Color(0xFFE3F2FD),
                  borderRadius: BorderRadius.circular(10)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Icon(Icons.water_drop_outlined, size: 11,
                        color: currentRemain < 0 ? const Color(0xFFD32F2F) : const Color(0xFF0288D1)),
                    const SizedBox(width: 3),
                    Text('Irrigation needed',
                        style: TextStyle(fontSize: 12, color: Colors.grey.shade600, fontWeight: FontWeight.w600)),
                  ]),
                  const SizedBox(height: 2),
                  Text(
                    '${(currentRemain < 0 ? currentRemain.abs() / 1000 : 0.0).toStringAsFixed(1)} kL',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900,
                        color: currentRemain < 0 ? const Color(0xFFD32F2F) : const Color(0xFF0288D1))),
                ]),
              )),
              const SizedBox(width: 8),
              Expanded(child: Container(
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(color: const Color(0xFFFFF8E1), borderRadius: BorderRadius.circular(10)),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    const Icon(Icons.wb_sunny_outlined, size: 11, color: Color(0xFFF57C00)),
                    const SizedBox(width: 3),
                    Text('ETo loss', style: TextStyle(fontSize: 12, color: Colors.grey.shade600, fontWeight: FontWeight.w600)),
                  ]),
                  const SizedBox(height: 2),
                  Text('${(currentEtoL / 1000).toStringAsFixed(1)} kL',
                      style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: Color(0xFFF57C00))),
                ]),
              )),
            ]),
          ),

          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
            child: Text('ETo today: ${currentEtoMm.toStringAsFixed(1)} mm/day',
                style: TextStyle(fontSize: 12, color: Colors.grey.shade600, fontWeight: FontWeight.w600)),
          ),

          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 2),
            child: Text('Tap a day for hourly detail',
                style: TextStyle(fontSize: 12, color: Colors.grey.shade500)),
          ),

          // Daily candle chart (scrollable)
          if (ts.isNotEmpty) SizedBox(
            height: 112,
            child: ListView.builder(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.symmetric(horizontal: 10),
              itemCount: ts.length,
              itemBuilder: (_, i) {
                final day = ts[i];
                final isSel = i == _selDay;
                final remFrac = (day.waterRemainLiters.abs() / maxRemain).clamp(0.0, 1.0);
                // Bar color by ETo level: high ETo = red (stressful), low = green
                final maxEto = ts.map((d) => d.etoSumMm).reduce((a, b) => a > b ? a : b).clamp(0.01, double.infinity);
                final etoFrac = (day.etoSumMm / maxEto).clamp(0.0, 1.0);
                final barColor = Color.lerp(
                  const Color(0xFF2E7D32), // green = low ETo (good)
                  const Color(0xFFD32F2F), // red   = high ETo (stressful)
                  etoFrac,
                )!;
                return GestureDetector(
                  onTap: () => setState(() => _selDay = i),
                  child: Container(
                    width: 46,
                    margin: const EdgeInsets.symmetric(horizontal: 2),
                    decoration: BoxDecoration(
                      color: isSel ? barColor.withOpacity(0.12) : Colors.transparent,
                      borderRadius: BorderRadius.circular(8),
                      border: isSel ? Border.all(color: barColor.withOpacity(0.45), width: 1.5) : null,
                    ),
                    child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                      if (isSel) Container(width: 6, height: 6,
                          decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFF29B6F6))),
                      const Spacer(),
                      Container(
                        width: 26,
                        height: (remFrac * 54).clamp(4.0, 54.0),
                        decoration: BoxDecoration(color: barColor, borderRadius: BorderRadius.circular(4)),
                      ),
                      const SizedBox(height: 4),
                      Text(day.shortDate,
                          style: TextStyle(fontSize: 11,
                              color: isSel ? barColor : Colors.grey.shade500,
                              fontWeight: isSel ? FontWeight.w800 : FontWeight.normal),
                          textAlign: TextAlign.center),
                      const SizedBox(height: 4),
                    ]),
                  ),
                );
              },
            ),
          ),

          // Selected day header line
          if (selDay != null) Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Text(selDay.shortDate,
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: Color(0xFF1A237E))),
                const SizedBox(width: 8),
                if (selDay.ndmi != null) Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: _ndmiColor(selDay.ndmi!).withOpacity(0.12),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: _ndmiColor(selDay.ndmi!).withOpacity(0.4))),
                  child: Text('NDMI ${selDay.ndmi!.toStringAsFixed(3)}',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800,
                          color: _ndmiColor(selDay.ndmi!))),
                ),
                const Spacer(),
                Icon(Icons.water_drop_outlined, size: 12,
                    color: selDay.waterRemainLiters < 0 ? Colors.red : const Color(0xFF0288D1)),
                const SizedBox(width: 2),
                Text('${(selDay.waterRemainLiters / 1000).toStringAsFixed(1)} kL remain',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700,
                        color: selDay.waterRemainLiters < 0 ? Colors.red : const Color(0xFF0288D1))),
                const SizedBox(width: 6),
                Text('ETo ${selDay.etoSumMm.toStringAsFixed(1)} mm',
                    style: TextStyle(fontSize: 12, color: Colors.grey.shade600)),
              ]),
              // Extra daily stats row
              const SizedBox(height: 6),
            ]),
          ),

          // ── Hourly / Daily tab switch ──────────────────────────────
          if (selDay != null) ...[
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: Row(children: [
                _tabBtn('Hourly', _showHourly, () => setState(() => _showHourly = true)),
                const SizedBox(width: 8),
                _tabBtn('Daily', !_showHourly, () => setState(() => _showHourly = false)),
              ]),
            ),

            if (_showHourly && selDay.hourlySteps.isNotEmpty) ...[
              // Hourly line chart — enlarged
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Row(children: [
                  Text('Hourly water volume',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.grey.shade600)),
                  const Spacer(),
                  Text('${selDay.hourlySteps.length} readings',
                      style: TextStyle(fontSize: 12, color: Colors.grey.shade400)),
                ]),
              ),
              SizedBox(
                height: 130,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                  child: CustomPaint(
                    size: const Size(double.infinity, 124),
                    painter: _HourlyWaterLinePainter(selDay.hourlySteps),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 0),
                child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: ['0h','4h','8h','12h','16h','20h','24h'].map((t) =>
                      Text(t, style: TextStyle(fontSize: 11, color: Colors.grey.shade400))).toList()),
              ),
              const SizedBox(height: 10),
            ] else if (!_showHourly && ts.isNotEmpty) ...[
              // Daily trend line chart — mirrors the hourly chart style
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
                child: Row(children: [
                  Text('Daily ETo trend',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.grey.shade600)),
                  const Spacer(),
                  Text('${ts.length} days',
                      style: TextStyle(fontSize: 12, color: Colors.grey.shade400)),
                ]),
              ),
              SizedBox(
                height: 130,
                child: Padding(
                  padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
                  child: CustomPaint(
                    size: const Size(double.infinity, 124),
                    painter: _DailyWaterLinePainter(ts),
                  ),
                ),
              ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 2, 16, 0),
                child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                  Text(ts.first.shortDate, style: TextStyle(fontSize: 11, color: Colors.grey.shade400)),
                  if (ts.length > 2)
                    Text(ts[ts.length ~/ 2].shortDate, style: TextStyle(fontSize: 11, color: Colors.grey.shade400)),
                  Text(ts.last.shortDate, style: TextStyle(fontSize: 11, color: Colors.grey.shade400)),
                ]),
              ),
              const SizedBox(height: 10),
            ],

            // ── Stat chips — 3 equal-width, uniform height ───────────
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
              child: IntrinsicHeight(
                child: Row(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                  Expanded(child: _dayStatChip('Water Loss',
                      '${(selDay.totalWaterEvaporation / 1000).toStringAsFixed(1)} kL',
                      const Color(0xFFF57C00))),
                  const SizedBox(width: 8),
                  Expanded(child: _dayStatChip('Water Present',
                      '${(selDay.totalWaterRemainDay / 1000).toStringAsFixed(1)} kL',
                      selDay.totalWaterRemainDay < 0 ? const Color(0xFFD32F2F) : const Color(0xFF0288D1))),
                  const SizedBox(width: 8),
                  Expanded(child: _dayStatChip('Avg ETo Rate',
                      '${selDay.averageEtoMm.toStringAsFixed(3)}\nmm/h',
                      const Color(0xFF7E57C2))),
                ]),
              ),
            ),
          ],

          // Legend
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
            child: Row(children: [
              _legendDot(const Color(0xFF29B6F6)), const SizedBox(width: 4),
              Text('≥50kL ok', style: TextStyle(fontSize: 11, color: Colors.grey.shade500)),
              const SizedBox(width: 8),
              _legendDot(const Color(0xFFFFB300)), const SizedBox(width: 4),
              Text('<50kL low', style: TextStyle(fontSize: 11, color: Colors.grey.shade500)),
              const SizedBox(width: 8),
              _legendDot(const Color(0xFFEF5350)), const SizedBox(width: 4),
              Text('Deficit', style: TextStyle(fontSize: 11, color: Colors.grey.shade500)),
              const SizedBox(width: 8),
              _legendDot(const Color(0xFF7E57C2)), const SizedBox(width: 4),
              Text('NDMI sat', style: TextStyle(fontSize: 11, color: Colors.grey.shade500)),
            ]),
          ),
        ]),
      ),

    ]);
  }
}

/// Hourly water volume line chart painter.
class _HourlyWaterLinePainter extends CustomPainter {
  final List<WaterHourStep> steps;
  _HourlyWaterLinePainter(this.steps);

  @override
  void paint(Canvas canvas, Size size) {
    if (steps.isEmpty) return;

    // Use ETo mm per hour as the Y axis — always positive and meaningful
    final etoValues = steps.map((s) => s.etoMm).toList();
    final maxEto = etoValues.reduce((a, b) => a > b ? a : b).clamp(0.001, double.infinity);

    const pad = EdgeInsets.fromLTRB(6, 8, 6, 6);
    final w = size.width - pad.left - pad.right;
    final h = size.height - pad.top - pad.bottom;
    final n = steps.length;

    // Grid lines
    for (int g = 0; g <= 4; g++) {
      final y = pad.top + h * g / 4;
      canvas.drawLine(Offset(pad.left, y), Offset(pad.left + w, y),
        Paint()..color = Colors.grey.shade200..strokeWidth = 0.7);
    }

    // Zero baseline
    canvas.drawLine(Offset(pad.left, pad.top + h), Offset(pad.left + w, pad.top + h),
      Paint()..color = Colors.grey.shade300..strokeWidth = 1);

    final linePaint = Paint()
      ..color = const Color(0xFF1565C0)
      ..strokeWidth = 1.8
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    final fillPaint = Paint()
      ..shader = LinearGradient(
        colors: [const Color(0xFF1565C0).withOpacity(0.28), const Color(0xFF1565C0).withOpacity(0.02)],
        begin: Alignment.topCenter, end: Alignment.bottomCenter,
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height))
      ..style = PaintingStyle.fill;

    final path = Path();
    final fill = Path();

    for (int i = 0; i < n; i++) {
      final x = pad.left + (n == 1 ? w / 2 : w * i / (n - 1));
      final y = pad.top + h - (etoValues[i] / maxEto) * h;
      if (i == 0) { path.moveTo(x, y); fill.moveTo(x, pad.top + h); fill.lineTo(x, y); }
      else {
        final px = pad.left + w * (i - 1) / (n - 1);
        final py = pad.top + h - (etoValues[i-1] / maxEto) * h;
        final cx = px + (x - px) / 2;
        path.cubicTo(cx, py, cx, y, x, y);
        fill.cubicTo(cx, py, cx, y, x, y);
      }
    }
    fill.lineTo(pad.left + w, pad.top + h);
    fill.close();

    canvas.drawPath(fill, fillPaint);
    canvas.drawPath(path, linePaint);

    // Peak dot
    final peakIdx = etoValues.indexOf(etoValues.reduce((a, b) => a > b ? a : b));
    final px = pad.left + (n == 1 ? w / 2 : w * peakIdx / (n - 1));
    final py = pad.top + h - (etoValues[peakIdx] / maxEto) * h;
    canvas.drawCircle(Offset(px, py), 4, Paint()..color = Colors.white);
    canvas.drawCircle(Offset(px, py), 3, Paint()..color = const Color(0xFF1565C0));

    // Y axis label (max value)
    final tp = TextPainter(
      text: TextSpan(text: '${maxEto.toStringAsFixed(2)}mm', style: TextStyle(fontSize: 11, color: Colors.grey.shade400)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(pad.left + 2, pad.top + 1));
  }

  @override bool shouldRepaint(_HourlyWaterLinePainter o) => o.steps != steps;
}

/// Daily ETo trend across the whole loaded period — same visual language as
/// the hourly chart but one point per day instead of per hour.
class _DailyWaterLinePainter extends CustomPainter {
  final List<WaterDayEntry> days;
  _DailyWaterLinePainter(this.days);

  @override
  void paint(Canvas canvas, Size size) {
    if (days.isEmpty) return;

    final etoValues = days.map((d) => d.etoSumMm).toList();
    final maxEto = etoValues.reduce((a, b) => a > b ? a : b).clamp(0.001, double.infinity);

    const pad = EdgeInsets.fromLTRB(6, 8, 6, 6);
    final w = size.width - pad.left - pad.right;
    final h = size.height - pad.top - pad.bottom;
    final n = days.length;

    // Grid lines
    for (int g = 0; g <= 4; g++) {
      final y = pad.top + h * g / 4;
      canvas.drawLine(Offset(pad.left, y), Offset(pad.left + w, y),
        Paint()..color = Colors.grey.shade200..strokeWidth = 0.7);
    }

    // Zero baseline
    canvas.drawLine(Offset(pad.left, pad.top + h), Offset(pad.left + w, pad.top + h),
      Paint()..color = Colors.grey.shade300..strokeWidth = 1);

    final linePaint = Paint()
      ..color = const Color(0xFFF57C00)
      ..strokeWidth = 1.8
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    final fillPaint = Paint()
      ..shader = LinearGradient(
        colors: [const Color(0xFFF57C00).withOpacity(0.26), const Color(0xFFF57C00).withOpacity(0.02)],
        begin: Alignment.topCenter, end: Alignment.bottomCenter,
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height))
      ..style = PaintingStyle.fill;

    final path = Path();
    final fill = Path();

    for (int i = 0; i < n; i++) {
      final x = pad.left + (n == 1 ? w / 2 : w * i / (n - 1));
      final y = pad.top + h - (etoValues[i] / maxEto) * h;
      if (i == 0) { path.moveTo(x, y); fill.moveTo(x, pad.top + h); fill.lineTo(x, y); }
      else {
        final px = pad.left + w * (i - 1) / (n - 1);
        final py = pad.top + h - (etoValues[i-1] / maxEto) * h;
        final cx = px + (x - px) / 2;
        path.cubicTo(cx, py, cx, y, x, y);
        fill.cubicTo(cx, py, cx, y, x, y);
      }
    }
    fill.lineTo(pad.left + w, pad.top + h);
    fill.close();

    canvas.drawPath(fill, fillPaint);
    canvas.drawPath(path, linePaint);

    // Peak dot
    final peakIdx = etoValues.indexOf(etoValues.reduce((a, b) => a > b ? a : b));
    final px = pad.left + (n == 1 ? w / 2 : w * peakIdx / (n - 1));
    final py = pad.top + h - (etoValues[peakIdx] / maxEto) * h;
    canvas.drawCircle(Offset(px, py), 4, Paint()..color = Colors.white);
    canvas.drawCircle(Offset(px, py), 3, Paint()..color = const Color(0xFFF57C00));

    // Y axis label (max value)
    final tp = TextPainter(
      text: TextSpan(text: '${maxEto.toStringAsFixed(2)}mm', style: TextStyle(fontSize: 11, color: Colors.grey.shade400)),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(pad.left + 2, pad.top + 1));
  }

  @override bool shouldRepaint(_DailyWaterLinePainter o) => o.days != days;
}

/// NDMI zone chart — colored bands (dry/good/saturated) with gradient area fill
/// and smooth bezier curve. Each band is a different color region.
class _NdmiZonePainter extends CustomPainter {
  final List<WaterDayEntry> ts;
  _NdmiZonePainter(this.ts);

  @override
  void paint(Canvas canvas, Size size) {
    final pts = ts.where((d) => d.ndmi != null).toList();
    if (pts.isEmpty) return;

    const lo = -0.4, hi = 0.45;
    const range = hi - lo;
    const pad = EdgeInsets.fromLTRB(8, 12, 8, 8);
    final w = size.width - pad.left - pad.right;
    final h = size.height - pad.top - pad.bottom;

    double tx(int i) => pad.left + (pts.length == 1 ? w / 2 : w * i / (pts.length - 1));
    double ty(double v) => pad.top + h - ((v - lo) / range * h);

    // Zone bands
    void drawBand(double from, double to, Color c) {
      final rect = Rect.fromLTRB(pad.left, ty(to), pad.left + w, ty(from));
      canvas.drawRect(rect, Paint()..color = c.withOpacity(0.10));
    }
    drawBand(lo, -0.3, const Color(0xFFEF5350));   // Dry
    drawBand(-0.3, 0.1, const Color(0xFF4CAF50));   // Good
    drawBand(0.1, 0.24, const Color(0xFF1565C0));   // Excellent
    drawBand(0.24, hi, const Color(0xFF0D47A1));    // Saturated

    // Zone divider lines
    for (final v in [-0.3, 0.1, 0.24]) {
      final y = ty(v);
      canvas.drawLine(
        Offset(pad.left, y), Offset(pad.left + w, y),
        Paint()..color = Colors.grey.shade300..strokeWidth = 0.8);
    }

    // Zone labels on right
    final labelPaint = TextPainter(textDirection: TextDirection.ltr);
    void zoneLabel(String txt, double midV, Color c) {
      labelPaint.text = TextSpan(text: txt, style: TextStyle(fontSize: 11, color: c, fontWeight: FontWeight.w700));
      labelPaint.layout();
      labelPaint.paint(canvas, Offset(pad.left + w - labelPaint.width - 2, ty(midV) - labelPaint.height / 2));
    }
    zoneLabel('DRY', (lo - 0.3) / 2, const Color(0xFFEF5350));
    zoneLabel('GOOD', (-0.3 + 0.1) / 2, const Color(0xFF4CAF50));
    zoneLabel('SAT', (0.24 + hi) / 2, const Color(0xFF1565C0));

    // Build smooth path
    if (pts.length < 2) {
      final x = tx(0); final y = ty(pts[0].ndmi!);
      canvas.drawCircle(Offset(x, y), 5, Paint()..color = _ptColor(pts[0].ndmi!));
      return;
    }
    final path = Path();
    final fill = Path();
    for (int i = 0; i < pts.length; i++) {
      final x = tx(i); final y = ty(pts[i].ndmi!);
      if (i == 0) { path.moveTo(x, y); fill.moveTo(x, ty(lo)); fill.lineTo(x, y); }
      else {
        final px = tx(i - 1); final py = ty(pts[i - 1].ndmi!);
        final cx1 = px + (x - px) / 2;
        path.cubicTo(cx1, py, cx1, y, x, y);
        fill.cubicTo(cx1, py, cx1, y, x, y);
      }
    }
    fill.lineTo(tx(pts.length - 1), ty(lo));
    fill.close();

    // Gradient fill
    canvas.drawPath(fill, Paint()
      ..shader = LinearGradient(
        colors: [const Color(0xFF7E57C2).withOpacity(0.25), const Color(0xFF7E57C2).withOpacity(0.0)],
        begin: Alignment.topCenter, end: Alignment.bottomCenter)
          .createShader(Rect.fromLTWH(0, 0, size.width, size.height))
      ..style = PaintingStyle.fill);

    // Line with color segments
    for (int i = 1; i < pts.length; i++) {
      final c = _ptColor((pts[i - 1].ndmi! + pts[i].ndmi!) / 2);
      final p = Paint()..color = c..strokeWidth = 2.5..style = PaintingStyle.stroke..strokeCap = StrokeCap.round;
      canvas.drawLine(Offset(tx(i - 1), ty(pts[i - 1].ndmi!)), Offset(tx(i), ty(pts[i].ndmi!)), p);
    }

    // Dots
    for (int i = 0; i < pts.length; i++) {
      final c = _ptColor(pts[i].ndmi!);
      canvas.drawCircle(Offset(tx(i), ty(pts[i].ndmi!)), 4, Paint()..color = Colors.white);
      canvas.drawCircle(Offset(tx(i), ty(pts[i].ndmi!)), 3, Paint()..color = c);
    }
  }

  Color _ptColor(double v) => v < -0.3 ? const Color(0xFFEF5350)
      : v < 0.1 ? const Color(0xFF4CAF50)
      : v < 0.24 ? const Color(0xFF1565C0)
      : const Color(0xFF0D47A1);

  @override bool shouldRepaint(_NdmiZonePainter o) => o.ts != ts;
}

/// NDMI daily trend line painter (kept for reference, replaced by zone painter).
class _NdmiTrendPainter extends CustomPainter {
  final List<WaterDayEntry> ts;
  _NdmiTrendPainter(this.ts);

  @override
  void paint(Canvas canvas, Size size) {
    final pts = ts.where((d) => d.ndmi != null).toList();
    if (pts.isEmpty) return;

    final minV = pts.map((d) => d.ndmi!).reduce((a, b) => a < b ? a : b);
    final maxV = pts.map((d) => d.ndmi!).reduce((a, b) => a > b ? a : b);
    // Expand range by 20% for breathing room, minimum -0.5 to 0.5 window
    final lo   = (minV - 0.1).clamp(-0.5, 0.0);
    final hi   = (maxV + 0.1).clamp(0.0, 0.6);
    final range = (hi - lo).abs().clamp(0.01, double.infinity);
    const pad  = EdgeInsets.fromLTRB(6, 8, 6, 8);
    final w    = size.width - pad.left - pad.right;
    final h    = size.height - pad.top - pad.bottom;

    double tx(int i) => pad.left + (pts.length == 1 ? w / 2 : w * i / (pts.length - 1));
    double ty(double v) => pad.top + h - ((v - lo) / range) * h;

    // Grid lines (3 horizontal)
    final gridPaint = Paint()..color = Colors.grey.shade200..strokeWidth = 0.8;
    for (final frac in [0.0, 0.5, 1.0]) {
      final y = pad.top + h * frac;
      canvas.drawLine(Offset(pad.left, y), Offset(pad.left + w, y), gridPaint);
    }

    // Zero line
    if (lo < 0 && hi > 0) {
      final zy = ty(0.0);
      final zeroPaint = Paint()
        ..color = Colors.grey.shade400
        ..strokeWidth = 1.2
        ..style = PaintingStyle.stroke;
      canvas.drawLine(Offset(pad.left, zy), Offset(pad.left + w, zy), zeroPaint);
    }

    // Build path and fill
    final linePath = Path();
    final fillPath = Path();
    for (int i = 0; i < pts.length; i++) {
      final x = tx(i);
      final y = ty(pts[i].ndmi!);
      if (i == 0) {
        linePath.moveTo(x, y);
        fillPath.moveTo(x, ty(lo));
        fillPath.lineTo(x, y);
      } else {
        // Cubic bezier for smooth curve
        final px = tx(i - 1);
        final py = ty(pts[i - 1].ndmi!);
        final cx1 = px + (x - px) / 2;
        linePath.cubicTo(cx1, py, cx1, y, x, y);
        fillPath.cubicTo(cx1, py, cx1, y, x, y);
      }
    }
    fillPath.lineTo(tx(pts.length - 1), ty(lo));
    fillPath.close();

    // Gradient fill
    final fillPaint = Paint()
      ..shader = LinearGradient(
        colors: [const Color(0xFF7E57C2).withOpacity(0.30), const Color(0xFF7E57C2).withOpacity(0.03)],
        begin: Alignment.topCenter, end: Alignment.bottomCenter,
      ).createShader(Rect.fromLTWH(0, 0, size.width, size.height))
      ..style = PaintingStyle.fill;

    canvas.drawPath(fillPath, fillPaint);

    // Line
    final linePaint = Paint()
      ..color = const Color(0xFF7E57C2)
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;
    canvas.drawPath(linePath, linePaint);

    // Dots at each data point
    final dotPaint = Paint()..color = const Color(0xFF7E57C2)..style = PaintingStyle.fill;
    final dotBg    = Paint()..color = Colors.white..style = PaintingStyle.fill;
    for (int i = 0; i < pts.length; i++) {
      final x = tx(i);
      final y = ty(pts[i].ndmi!);
      canvas.drawCircle(Offset(x, y), 4.0, dotBg);
      canvas.drawCircle(Offset(x, y), 3.0, dotPaint);
    }
  }

  @override bool shouldRepaint(_NdmiTrendPainter o) => o.ts != ts;
}

Widget _npkRangeLabel(String label, String range, Color c) => Column(children: [
  Text(label, style: TextStyle(fontSize: 11, color: c, fontWeight: FontWeight.w700)),
  Text(range, style: TextStyle(fontSize: 11, color: Colors.grey.shade500)),
]);

class _NpkGaugePainter extends CustomPainter {
  final double frac;
  final Color color;
  final bool inRange;
  _NpkGaugePainter(this.frac, this.color, this.inRange);

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2, cy = size.height / 2;
    final r = size.width * 0.42;
    const startAngle = 3.14159 * 0.75; // 135°
    const sweepTotal = 3.14159 * 1.5;  // 270°

    // Background arc
    canvas.drawArc(Rect.fromCircle(center: Offset(cx, cy), radius: r),
      startAngle, sweepTotal, false,
      Paint()..color = Colors.grey.shade200..strokeWidth = 8..style = PaintingStyle.stroke
          ..strokeCap = StrokeCap.round);

    // Optimal zone highlight (green band)
    const optFracStart = 0.5; // 50% = lower optimal bound
    const optFracEnd   = 0.85;
    canvas.drawArc(Rect.fromCircle(center: Offset(cx, cy), radius: r),
      startAngle + sweepTotal * optFracStart,
      sweepTotal * (optFracEnd - optFracStart), false,
      Paint()..color = Colors.green.shade100..strokeWidth = 8..style = PaintingStyle.stroke);

    // Value arc
    if (frac > 0) {
      canvas.drawArc(Rect.fromCircle(center: Offset(cx, cy), radius: r),
        startAngle, sweepTotal * frac.clamp(0.0, 1.0), false,
        Paint()..color = inRange ? color : color.withOpacity(0.7)
            ..strokeWidth = 8..style = PaintingStyle.stroke..strokeCap = StrokeCap.round);
    }

    // Center dot
    canvas.drawCircle(Offset(cx, cy), 5,
      Paint()..color = inRange ? color : Colors.orange..style = PaintingStyle.fill);
    canvas.drawCircle(Offset(cx, cy), 5,
      Paint()..color = Colors.white..style = PaintingStyle.stroke..strokeWidth = 2);
  }

  @override bool shouldRepaint(_NpkGaugePainter o) => o.frac != frac;
}

// ═══════════════════════════════════════════════════════════════════════════
//  AI ACTION PLAN CARD — with checkbox to mark as applied
// ═══════════════════════════════════════════════════════════════════════════
class _AiActionPlanCard extends StatefulWidget {
  final Map<String, dynamic> insight;
  final Color color;
  final List<Color> gradColors;
  const _AiActionPlanCard({
    required this.insight,
    required this.color,
    required this.gradColors,
  });
  @override State<_AiActionPlanCard> createState() => _AiActionPlanCardState();
}

class _AiActionPlanCardState extends State<_AiActionPlanCard>
    with SingleTickerProviderStateMixin {
  late AnimationController _checkCtrl;
  late Animation<double> _checkScale;

  bool get _applied => appliedRecommendations.containsKey(widget.insight['title']);

  @override
  void initState() {
    super.initState();
    _checkCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 350));
    _checkScale = Tween<double>(begin: 0.0, end: 1.0)
        .animate(CurvedAnimation(parent: _checkCtrl, curve: Curves.elasticOut));
    if (_applied) _checkCtrl.value = 1.0;
  }

  @override void dispose() { _checkCtrl.dispose(); super.dispose(); }

  void _toggleApplied() {
    final title = widget.insight['title'] as String;
    setState(() {
      if (_applied) {
        appliedRecommendations.remove(title);
        _checkCtrl.reverse();
      } else {
        final now = DateTime.now();
        appliedRecommendations[title] = '${now.day}/${now.month} ${now.hour.toString().padLeft(2,'0')}:${now.minute.toString().padLeft(2,'0')}';
        _checkCtrl.forward();
        final action = widget.insight['action']?.toString() ?? '';
        DiaryService.log(
          category: DiaryCategory.recommendation,
          title: 'Recommendation applied — $title',
          detail: action,
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final applied = _applied;
    final color = widget.color;
    final gradColors = widget.gradColors;
    final action = widget.insight['action'] as String;

    return AnimatedContainer(
      duration: const Duration(milliseconds: 250),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: applied
              ? [const Color(0xFF1B5E20).withOpacity(0.08), const Color(0xFF2E7D32).withOpacity(0.04)]
              : [gradColors[0].withOpacity(0.08), gradColors[1].withOpacity(0.05)],
          begin: Alignment.topLeft, end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: applied ? const Color(0xFF2E7D32).withOpacity(0.4) : color.withOpacity(0.20),
          width: applied ? 1.5 : 1.0,
        ),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // Header row with checkbox
        Row(children: [
          Expanded(child: Row(children: [
            Container(
              padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(
                gradient: LinearGradient(colors: gradColors,
                    begin: Alignment.topLeft, end: Alignment.bottomRight),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Icon(Icons.auto_awesome, color: Colors.white, size: 13),
            ),
            const SizedBox(width: 8),
            const Text('AI ACTION PLAN', style: TextStyle(fontSize: 12,
                fontWeight: FontWeight.w900, color: AppColors.textDark,
                letterSpacing: 1)),
          ])),
          const SizedBox(width: 10),
          // Mark as applied checkbox
          GestureDetector(
            onTap: _toggleApplied,
            child: AnimatedBuilder(
              animation: _checkScale,
              builder: (_, __) => Row(mainAxisSize: MainAxisSize.min, children: [
                if (applied)
                  const Padding(
                    padding: EdgeInsets.only(right: 6),
                    child: Text('Applied',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700,
                            color: Color(0xFF2E7D32))),
                  ),
                Stack(alignment: Alignment.center, children: [
                  Container(
                    width: 28, height: 28,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: applied ? const Color(0xFF2E7D32) : Colors.transparent,
                      border: Border.all(
                        color: applied ? const Color(0xFF2E7D32) : color.withOpacity(0.5),
                        width: 2,
                      ),
                      boxShadow: applied ? [BoxShadow(
                        color: const Color(0xFF2E7D32).withOpacity(0.3),
                        blurRadius: 8, spreadRadius: 1,
                      )] : [],
                    ),
                  ),
                  if (applied)
                    Transform.scale(
                      scale: _checkScale.value,
                      child: const Icon(Icons.check_rounded, color: Colors.white, size: 16),
                    ),
                ]),
              ]),
            ),
          ),
        ]),
        const SizedBox(height: 12),
        if (!applied) Text(action,
            style: const TextStyle(
                fontSize: 14, fontWeight: FontWeight.w600,
                color: AppColors.textDark, height: 1.55)),
        if (applied) ...[
          // Celebration message instead of strikethrough
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: const Color(0xFF2E7D32).withOpacity(0.07),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(color: const Color(0xFF2E7D32).withOpacity(0.2))),
            child: const Row(children: [
              Text('🌱', style: TextStyle(fontSize: 22)),
              SizedBox(width: 10),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text('Great work! Recommendation applied.',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Color(0xFF1B5E20))),
                SizedBox(height: 2),
                Text('Your farm will see the benefit soon. Keep monitoring and stay ahead of any changes.',
                    style: TextStyle(fontSize: 13, color: Color(0xFF2E7D32), height: 1.4)),
              ])),
            ]),
          ),
          const SizedBox(height: 8),
          Row(children: [
            const Icon(Icons.check_circle_rounded, color: Color(0xFF2E7D32), size: 14),
            const SizedBox(width: 6),
            Text('Marked as applied · ${appliedRecommendations[widget.insight['title']] ?? ''}',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700,
                    color: Color(0xFF2E7D32))),
          ]),
        ],
      ]),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  FIELD DETAIL SCREEN  — Live data for each analysis type
// ═══════════════════════════════════════════════════════════════════════════
class FieldDetailScreen extends StatefulWidget {
  final Map<String, dynamic> insight;
  final WeatherData?         weather;
  final TempForecastResult?  tempForecast;
  final SoilData             soilData;
  final PlotLayerResponse?   waterData;
  final PlotLayerResponse?   pestData;
  final SoilNpkResult?       npkData;
  final SoilAnalysisResult?  analysisData;
  final String               plotName;
  final String                crop;
  final List<ActionableAlert>  actionableAlerts;
  final WaterRemainResult?   waterRemain;
  final bool                 waterRemainLoading;
  final String?              waterRemainError;

  const FieldDetailScreen({super.key, 
    required this.insight,
    required this.weather,
    this.tempForecast,
    required this.soilData,
    this.waterData,
    this.pestData,
    this.npkData,
    this.analysisData,
    this.plotName = '',
    this.crop = '',
    this.actionableAlerts = const [],
    this.waterRemain,
    this.waterRemainLoading = false,
    this.waterRemainError,
  });

  @override
  State<FieldDetailScreen> createState() => FieldDetailScreenState();
}

class FieldDetailScreenState extends State<FieldDetailScreen>
    with SingleTickerProviderStateMixin {
  final int _selectedWaterDay = 0; // for WaterBalanceCard day selection in detail

  // ── Fertilizer schedule (148-crop agronomy database) ────────────────
  Map<String, dynamic>? _fertEntry;
  bool _fertLoading = false;
  bool _fertAttempted = false;

  /// If the crop passed down to this screen is empty/placeholder, fetch
  /// the farmer's plot list directly from the backend and pull the crop
  /// registered for THIS plot from there — a fresh, authoritative source
  /// independent of whatever's cached in the local FieldModel, in case
  /// that's stale or was never populated correctly for this plot.
  String? _fetchedCrop;
  bool _cropFetchAttempted = false;

  Future<void> _fetchCropFromBackend() async {
    if (_cropFetchAttempted) return;
    _cropFetchAttempted = true;
    try {
      final plots = await ApiService.getPlots();
      for (final p in plots) {
        final name = p['plot_name']?.toString() ?? p['name']?.toString() ?? '';
        final id   = p['plot_id']?.toString() ?? p['id']?.toString() ?? '';
        if ((widget.plotName.isNotEmpty && (name == widget.plotName || id == widget.plotName))) {
          final crop = p['cropType']?.toString()
              ?? p['crop_type']?.toString()
              ?? p['crop']?.toString();
          if (crop != null && crop.trim().isNotEmpty && crop.trim().toLowerCase() != 'crop') {
            if (mounted) setState(() => _fetchedCrop = crop.trim());
          }
          break;
        }
      }
    } catch (_) {
      // Fail quietly — the screen still works with whatever crop (if any)
      // was already passed down; this is just a best-effort top-up.
    }
  }

  /// Plot registration falls back to a literal "Crop" placeholder when no
  /// crop was actually selected — treat that (and any blank/whitespace
  /// value) as "not set" everywhere in this screen, rather than looking up
  /// or talking about a crop literally named "Crop". Falls back to a
  /// fresh backend fetch (see above) before giving up entirely.
  String get _effectiveCrop {
    final c = widget.crop.trim();
    if (c.isNotEmpty && c.toLowerCase() != 'crop') return c;
    return _fetchedCrop ?? '';
  }

  // ── AI-generated schedule + trend explanation (Gemini + excel grounding)
  String? _aiFertText;
  bool _aiFertLoading = false;
  bool _aiFertAttempted = false;
  String? _aiFertError;

  Future<void> _loadFertSchedule() async {
    if (_fertAttempted) return;
    if (_effectiveCrop.isEmpty) return; // still no crop after backend fetch — nothing to look up
    _fertAttempted = true;
    setState(() => _fertLoading = true);
    try {
      final entry = await FertilizerScheduleService.lookup(_effectiveCrop);
      if (mounted) setState(() { _fertEntry = entry; _fertLoading = false; });
      if (entry != null) {
        final schedule = (entry['schedule'] as List?) ?? const [];
        final idx = _currentStageIndex(schedule, widget.npkData?.daysSincePlantation);
        if (idx >= 0) {
          final stage = schedule[idx]['stage']?.toString() ?? '';
          DiaryService.logIfChanged(
            category: DiaryCategory.cropStage,
            title: 'Crop growth stage',
            detail: '${entry['crop_display'] ?? _effectiveCrop} — $stage',
          );
        }
      }
    } catch (_) {
      if (mounted) setState(() => _fertLoading = false);
    }
    // Kick off the AI write-up regardless of whether an exact dataset
    // match was found — it uses the excel data as grounding when
    // available, and falls back to Gemini's own agronomy knowledge
    // otherwise, per the "excel + AI intelligence" combination requested.
    _loadAiFertSchedule();
  }

  /// Builds a full, farm-specific fertilizer plan (current + next month)
  /// and a plain-language explanation of the NPK trend graph, by sending
  /// Gemini both the excel-derived reference schedule (when this crop is
  /// in it) and this field's live NPK/trend data. This is a one-shot call
  /// (not the chat) so results are cached in state, not re-fetched on
  /// every rebuild.
  Future<void> _loadAiFertSchedule() async {
    if (_aiFertAttempted) return;
    _aiFertAttempted = true;
    if (!AppEnv.geminiConfigured) return; // no key configured — skip quietly
    setState(() { _aiFertLoading = true; _aiFertError = null; });

    try {
      final npk = widget.npkData;
      final scheduleContext = await FertilizerScheduleService.buildPromptContext(_effectiveCrop);

      final nTrend = npk?.nitrogenTrend   ?? const <double>[];
      final pTrend = npk?.phosphorusTrend ?? const <double>[];
      final kTrend = npk?.potassiumTrend  ?? const <double>[];
      final dates  = npk?.trendDates      ?? const <String>[];

      String trendBlock = 'No historical trend data available for this field yet.';
      if (nTrend.isNotEmpty) {
        final rows = <String>[];
        for (int i = 0; i < nTrend.length; i++) {
          final label = i < dates.length ? dates[i] : 'R${i + 1}';
          final p = i < pTrend.length ? pTrend[i] : null;
          final k = i < kTrend.length ? kTrend[i] : null;
          rows.add('$label: N=${nTrend[i].toStringAsFixed(0)}'
              '${p != null ? ", P=${p.toStringAsFixed(0)}" : ""}'
              '${k != null ? ", K=${k.toStringAsFixed(0)}" : ""} kg/ha');
        }
        trendBlock = rows.join(' | ');
      }

      final prompt = '''
You are an expert agronomist writing a fertilizer plan for an Indian farmer inside a farming app. Be specific, practical, and concise — this is read on a phone screen, not a research paper.

FARM DATA:
- Crop: ${_effectiveCrop.isNotEmpty ? _effectiveCrop : "not set — give general guidance"}
- Days since planting: ${npk?.daysSincePlantation ?? "unknown"}
- Current soil levels: N ${npk?.soilN.toStringAsFixed(0) ?? "?"} kg/ha (optimal 250–425), '''
          '''P ${npk?.soilP.toStringAsFixed(0) ?? "?"} kg/ha (optimal 100–170), '''
          '''K ${npk?.soilK.toStringAsFixed(0) ?? "?"} kg/ha (optimal 200–340)
- Historical NPK readings (oldest → newest): $trendBlock

${scheduleContext.isNotEmpty ? '''
REFERENCE DATA (CropO's own agronomy database for this exact crop — treat as
authoritative for dose/product/timing where it applies to the current stage;
use your own knowledge to fill in anything it doesn't cover, and to project
forward into next month):
$scheduleContext
''' : '''
This crop is not in CropO's structured database — use your own general
agronomy knowledge for the crop and growth stage instead. Say so briefly,
then still give complete, specific guidance rather than being vague.
'''}

Write your answer in this exact structure, using plain text (no markdown
headers, no asterisks for bold) — use simple line breaks and short
paragraphs, and emoji section markers exactly as shown:

📊 WHAT YOUR NPK TREND SHOWS
Explain in 2-4 plain sentences what the historical N/P/K readings above
mean — is nitrogen depleting over time, is phosphorus staying low, etc.
Connect it to what's likely happening in the soil (uptake by the crop,
leaching, deficiency building up) — not generic textbook explanation, an
explanation of THESE specific numbers.

🌱 RIGHT NOW
1-2 sentences on what to apply immediately given current levels and growth
stage, with a specific chemical dose AND an organic alternative.

📅 REST OF THIS MONTH
A short, dated or staged plan for the remaining days of the current month.

📆 NEXT MONTH
A short plan for the following month, anticipating the next growth stage.

Keep the whole answer under 220 words total. Never say "consult an expert"
instead of giving an actual recommendation — you have the data, use it.
''';

      final url = AppEnv.geminiGenerateContentUrl(model: 'gemini-2.5-flash');
      final res = await http.post(
        Uri.parse(url),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({
          'contents': [{'parts': [{'text': prompt}]}],
          // 1024 was cutting responses short — gemini-2.5-flash spends part
          // of its token budget on internal reasoning before the visible
          // answer, so a small cap here truncates output well before all
          // four sections are written. Match AskO's proven 8192 budget.
          'generationConfig': {'temperature': 0.3, 'maxOutputTokens': 8192},
        }),
      ).timeout(const Duration(seconds: 30));

      if (res.statusCode == 200) {
        final j = jsonDecode(res.body) as Map<String, dynamic>;
        final candidates = j['candidates'] as List?;
        String? text;
        if (candidates != null && candidates.isNotEmpty) {
          final parts = candidates.first['content']?['parts'] as List?;
          if (parts != null) {
            // Concatenate every part — a longer generation can come back
            // split across multiple parts, and reading only the first one
            // silently truncates the answer mid-sentence.
            text = parts
                .map((p) => (p as Map)['text']?.toString() ?? '')
                .join()
                .trim();
          }
        }
        if (mounted) setState(() {
          _aiFertText = (text != null && text.isNotEmpty) ? text : null;
          _aiFertError = (text == null || text.isEmpty) ? 'The AI didn\'t return a usable answer — tap to retry.' : null;
          _aiFertLoading = false;
        });
      } else {
        if (mounted) setState(() {
          _aiFertError = 'Couldn\'t reach the AI right now (${res.statusCode}).';
          _aiFertLoading = false;
        });
      }
    } catch (e) {
      if (mounted) setState(() {
        _aiFertError = 'Couldn\'t reach the AI right now.';
        _aiFertLoading = false;
      });
    }
  }

  /// Picks which schedule row is "current" based on days since planting,
  /// by parsing each row's DAS/DAT range (e.g. "25-30 DAS" → 25..30,
  /// "0 DAS" → 0, "At sowing"/"Seed crop" → 0). Returns -1 if no match or
  /// no planting-date data is available — callers just don't highlight.
  int _currentStageIndex(List schedule, int? daysSincePlantation) {
    if (daysSincePlantation == null) return -1;
    for (int i = 0; i < schedule.length; i++) {
      final das = (schedule[i]['das']?.toString() ?? '').toUpperCase();
      final nums = RegExp(r'\d+').allMatches(das).map((m) => int.parse(m.group(0)!)).toList();
      if (nums.isEmpty) continue; // "At sowing", "Seed crop" etc. — skip, not day-based
      final lo = nums.first, hi = nums.length > 1 ? nums.last : nums.first;
      if (daysSincePlantation >= lo && daysSincePlantation <= hi) return i;
    }
    return -1;
  }

  Widget _buildFertScheduleCard(Color color, List<Color> gradColors) {
    if (_fertLoading || (_effectiveCrop.isEmpty && !_cropFetchAttempted)) {
      return _sectionCard(
        header: _cardHeader(Icons.science_rounded, 'AI FERTILIZER SCHEDULE', gradColors),
        child: const Padding(
          padding: EdgeInsets.symmetric(vertical: 16),
          child: Center(child: CircularProgressIndicator(strokeWidth: 2)),
        ),
      );
    }

    if (_effectiveCrop.isEmpty) {
      return _sectionCard(
        header: _cardHeader(Icons.science_rounded, 'AI FERTILIZER SCHEDULE', gradColors),
        child: const Text(
          'Set a crop for this field to see its full micronutrient schedule.',
          style: TextStyle(fontSize: 14, color: AppColors.textLight),
        ),
      );
    }

    final schedule = _fertEntry != null ? ((_fertEntry!['schedule'] as List?) ?? const []) : const [];
    final currentIdx = _fertEntry != null
        ? _currentStageIndex(schedule, widget.npkData?.daysSincePlantation) : -1;
    final display  = _fertEntry?['crop_display']?.toString() ?? _effectiveCrop;
    final category = _fertEntry?['category']?.toString() ?? '';
    final duration = _fertEntry?['duration']?.toString() ?? '';

    return _sectionCard(
      header: _cardHeader(Icons.science_rounded, 'AI FERTILIZER SCHEDULE', gradColors),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text('$display${category.isNotEmpty ? " · $category" : ""}'
                  '${duration.isNotEmpty ? " · $duration days" : ""}',
              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700,
                  color: color.withOpacity(0.75))),
          const Spacer(),
          if (_fertEntry == null)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(color: Colors.grey.shade100, borderRadius: BorderRadius.circular(6)),
              child: Text('AI knowledge', style: TextStyle(fontSize: 11,
                  fontWeight: FontWeight.w800, color: Colors.grey.shade500))),
        ]),
        const SizedBox(height: 12),

        // ── AI-generated trend explanation + current/next-month plan ──
        if (_aiFertLoading)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 10),
            child: Row(children: [
              const SizedBox(width: 16, height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2)),
              const SizedBox(width: 10),
              Text('Analyzing your NPK trend and building a schedule…',
                  style: TextStyle(fontSize: 14, color: Colors.grey.shade500)),
            ]),
          )
        else if (_aiFertError != null)
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: Colors.red.shade50, borderRadius: BorderRadius.circular(10)),
            child: Row(children: [
              Icon(Icons.error_outline_rounded, size: 14, color: Colors.red.shade400),
              const SizedBox(width: 8),
              Expanded(child: Text(_aiFertError!,
                  style: TextStyle(fontSize: 14, color: Colors.red.shade600))),
              GestureDetector(
                onTap: () { setState(() => _aiFertAttempted = false); _loadAiFertSchedule(); },
                child: Icon(Icons.refresh_rounded, size: 16, color: Colors.red.shade400)),
            ]),
          )
        else if (_aiFertText != null && _aiFertText!.isNotEmpty)
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: color.withOpacity(0.04),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: color.withOpacity(0.15)),
            ),
            child: Text(_aiFertText!,
                style: const TextStyle(fontSize: 14, color: AppColors.textDark, height: 1.6)),
          ),
        const SizedBox(height: 14),

        // ── Supporting reference: exact-match dataset rows, when available ──
        if (_fertEntry != null) ...[
          Text('REFERENCE DATA USED ABOVE', style: TextStyle(
              fontSize: 12, fontWeight: FontWeight.w900, color: Colors.grey.shade400, letterSpacing: 0.8)),
          const SizedBox(height: 8),
          for (int i = 0; i < schedule.length; i++)
            _fertStageRow(schedule[i] as Map<String, dynamic>, isCurrent: i == currentIdx, color: color),
          const SizedBox(height: 4),
          Text('Source: CropO agronomy database (ICAR/IARI/FAO/IPNI-derived guidance), '
              'combined with AI analysis of this field\'s live data above. '
              'Validate against your local soil test and state package-of-practices.',
              style: TextStyle(fontSize: 12, color: Colors.grey.shade400, height: 1.4)),
        ] else if (_aiFertText != null)
          Text('This crop isn\'t in CropO\'s structured database — the plan above is from '
              'AI general agronomy knowledge combined with this field\'s live NPK data.',
              style: TextStyle(fontSize: 12, color: Colors.grey.shade400, height: 1.4)),
      ]),
    );
  }

  Widget _fertStageRow(Map<String, dynamic> r, {required bool isCurrent, required Color color}) {
    final stage    = r['stage']?.toString() ?? '';
    final das      = r['das']?.toString() ?? '';
    final nutrient = r['nutrient']?.toString() ?? '';
    final dose     = r['dose'];
    final unit     = r['unit']?.toString() ?? '';
    final source   = r['source']?.toString() ?? '';
    final method   = r['method']?.toString() ?? '';
    final apps     = r['apps']?.toString();
    final interval = r['interval']?.toString();
    final foliarPct= r['foliar_pct']?.toString();
    final sprayL   = r['spray_water_l']?.toString();
    final timing   = r['timing']?.toString();
    final type     = r['type']?.toString() ?? '';
    final deficiency = r['deficiency_signs']?.toString();
    final organicAlt  = r['organic_alt']?.toString();
    final isPreventive = type.toLowerCase() == 'preventive';

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: isCurrent ? color.withOpacity(0.06) : Colors.grey.shade50,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: isCurrent ? color.withOpacity(0.4) : Colors.grey.shade200,
            width: isCurrent ? 1.4 : 1),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: Text('$stage${das.isNotEmpty ? " ($das)" : ""}',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900,
                  color: AppColors.textDark))),
          if (isCurrent)
            Container(margin: const EdgeInsets.only(left: 6),
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
              decoration: BoxDecoration(color: color, borderRadius: BorderRadius.circular(6)),
              child: const Text('CURRENT STAGE', style: TextStyle(
                  fontSize: 11, fontWeight: FontWeight.w900, color: Colors.white))),
          Container(margin: const EdgeInsets.only(left: 6),
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
                color: (isPreventive ? Colors.blueGrey : const Color(0xFFD32F2F)).withOpacity(0.10),
                borderRadius: BorderRadius.circular(6)),
            child: Text(type, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800,
                color: isPreventive ? Colors.blueGrey.shade700 : const Color(0xFFD32F2F)))),
        ]),
        const SizedBox(height: 6),
        Text('$nutrient — ${dose ?? "?"} $unit',
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: color)),
        const SizedBox(height: 2),
        Text('$method${source.isNotEmpty ? " · $source" : ""}',
            style: const TextStyle(fontSize: 14, color: AppColors.textMedium)),
        if (apps != null || interval != null || foliarPct != null) ...[
          const SizedBox(height: 3),
          Text([
            if (apps != null) '$apps application(s)',
            if (interval != null) 'every $interval',
            if (foliarPct != null) '$foliarPct% conc.${sprayL != null ? " in $sprayL L water/acre" : ""}',
            if (timing != null) timing,
          ].join(' · '), style: TextStyle(fontSize: 13, color: Colors.grey.shade600)),
        ],
        if (deficiency != null) ...[
          const SizedBox(height: 6),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.warning_amber_rounded, size: 13, color: Color(0xFFF57C00)),
            const SizedBox(width: 5),
            Expanded(child: Text('Deficiency signs: $deficiency',
                style: TextStyle(fontSize: 13, color: Colors.grey.shade600, height: 1.4))),
          ]),
        ],
        if (organicAlt != null) ...[
          const SizedBox(height: 5),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.eco_rounded, size: 13, color: Color(0xFF2E7D32)),
            const SizedBox(width: 5),
            Expanded(child: Text('Organic option: $organicAlt',
                style: const TextStyle(fontSize: 13, color: Color(0xFF2E7D32),
                    fontWeight: FontWeight.w600, height: 1.4))),
          ]),
        ],
      ]),
    );
  }

  Widget _pestDetailRichText(Map<String, dynamic> ins, Color accent) {
    final detail = (ins['detail'] as String?) ?? '';
    final riskPct = ins['riskPct'] as int?;
    final heatC = ins['heatC'] as int?;

    const base = TextStyle(
      fontSize: 14,
      fontWeight: FontWeight.w500,
      color: AppColors.textDark,
      height: 1.6,
    );
    final hi = base.copyWith(
      fontWeight: FontWeight.w900,
      color: accent,
    );
    final pestHi = base.copyWith(
      fontWeight: FontWeight.w900,
      color: const Color(0xFFD32F2F),
    );

    // Build spans by replacing key fragments with highlighted spans.
    // We keep this robust: if a fragment isn't present, we fall back to plain text.
    final spans = <TextSpan>[];

    String remaining = detail;

    TextSpan takeUntil(String needle, TextStyle styleForNeedle) {
      final idx = remaining.indexOf(needle);
      if (idx < 0) return TextSpan(text: '', style: base);
      final before = remaining.substring(0, idx);
      remaining = remaining.substring(idx + needle.length);
      return TextSpan(children: [
        if (before.isNotEmpty) TextSpan(text: before, style: base),
        TextSpan(text: needle, style: styleForNeedle),
      ]);
    }

    // Highlight risk % if present
    if (riskPct != null) {
      final needle = '$riskPct%';
      final t = takeUntil(needle, hi);
      final kids = t.children?.whereType<TextSpan>().toList() ?? const <TextSpan>[];
      if (kids.isNotEmpty) spans.addAll(kids);
    }

    // Highlight heat index temperature if present
    if (heatC != null) {
      final needle = '$heatC°C';
      final t = takeUntil(needle, hi);
      final kids = t.children?.whereType<TextSpan>().toList() ?? const <TextSpan>[];
      if (kids.isNotEmpty) spans.addAll(kids);
    }

    // Highlight pests keywords if present
    for (final pest in ['Aphids', 'Whitefly']) {
      final t = takeUntil(pest, pestHi);
      final kids = t.children?.whereType<TextSpan>().toList() ?? const <TextSpan>[];
      if (kids.isNotEmpty) spans.addAll(kids);
    }

    // Whatever is left
    if (remaining.isNotEmpty) spans.add(TextSpan(text: remaining, style: base));

    // If we failed to create spans (string shape differs), fall back to plain text.
    if (spans.isEmpty) {
      return Text(detail, style: base);
    }
    return RichText(text: TextSpan(children: spans));
  }

  late AnimationController _animCtrl;
  late Animation<double> _fadeAnim;

  @override
  void initState() {
    super.initState();
    _animCtrl = AnimationController(vsync: this,
        duration: const Duration(milliseconds: 600))..forward();
    _fadeAnim = CurvedAnimation(parent: _animCtrl, curve: Curves.easeOut);
    // AI Fertilizer Schedule card removed — no need to fetch/call for it.
  }
  @override void dispose() { _animCtrl.dispose(); super.dispose(); }

  // ── Extract 7-day trend from API response ─────────────────────────────
  List<FlSpot> _buildTrendSpots(String apiType) {
    // ── Water: use pixel_summary percentages as zone breakdown trend ────
    if (apiType == 'water' && widget.waterData != null) {
      final ps = widget.waterData!.pixelSummary;
      if (ps != null) {
        // Show the 5 moisture categories as a 5-point "distribution" chart
        // X-axis = moisture level (deficient→excess), Y-axis = % of field
        final defPct  = (ps['deficient_pixel_percentage'] as num?)?.toDouble() ?? 0;
        final lessPct = (ps['less_pixel_percentage']       as num?)?.toDouble() ?? 0;
        final adqPct  = (ps['adequat_pixel_percentage']    as num?)?.toDouble() ?? 0;
        final excPct  = (ps['excellent_pixel_percentage']  as num?)?.toDouble() ?? 0;
        final exsPct  = (ps['excess_pixel_percentage']     as num?)?.toDouble() ?? 0;

        // Pad to 7 points by interpolating between categories
        return [
          FlSpot(0, defPct),
          FlSpot(1, (defPct + lessPct) / 2),
          FlSpot(2, lessPct),
          FlSpot(3, (lessPct + adqPct) / 2),
          FlSpot(4, adqPct),
          FlSpot(5, excPct),
          FlSpot(6, exsPct),
        ];
      }
    }

    PlotLayerResponse? r;
    if (apiType == 'pest') r = widget.pestData;

    // Try to get time-series from raw response
    if (r != null) {
      final ts = r.raw['timeseries'] ?? r.raw['time_series'] ??
                 r.raw['daily'] ?? r.raw['history'];
      if (ts is List && ts.length >= 3) {
        final spots = <FlSpot>[];
        for (var i = 0; i < ts.length && i < 7; i++) {
          final v = ts[i] is Map ? (ts[i]['value'] ?? ts[i]['mean'] ?? ts[i]['score']) : ts[i];
          if (v is num) spots.add(FlSpot(i.toDouble(), (v).toDouble()));
        }
        if (spots.length >= 2) return spots;
      }
    }

    // No real trend data available — return empty (shown as "unavailable")
    return [];
  }

  // ── Build historical rows from API response ───────────────────────────
  List<Map<String, String>> _buildHistoricalRows(String apiType) {
    // Nutrient (required-n + analyze-npk) — show last 3 months
    if (apiType == 'nutrient') {
      final npk = widget.npkData;
      final an  = widget.analysisData;
      if (npk != null && npk.trendDates.isNotEmpty) {
        final lenN = npk.trendDates.length;
        final lenA = an?.trendDates.length ?? 0;
        final len = lenA > 0 ? (lenN < lenA ? lenN : lenA) : lenN;
        if (len <= 0) return [];

        return List.generate(len, (i) {
          final dateLabel = npk.trendDates[i];
          final n = i < npk.nitrogenTrend.length ? npk.nitrogenTrend[i] : 0.0;
          final p = i < npk.phosphorusTrend.length ? npk.phosphorusTrend[i] : 0.0;
          final k = i < npk.potassiumTrend.length ? npk.potassiumTrend[i] : 0.0;

          final ph = an != null && i < an.phTrend.length ? an.phTrend[i] : null;
          final cec = an != null && i < an.cecTrend.length ? an.cecTrend[i] : null;
          final oc = an != null && i < an.ocTrend.length ? an.ocTrend[i] : null;

          final val = 'N ${n.toStringAsFixed(0)} · P ${p.toStringAsFixed(1)} · K ${k.toStringAsFixed(1)}';
          final delta = ph == null
              ? 'pH/CEC/OC unavailable'
              : 'pH ${ph.toStringAsFixed(1)} · CEC ${cec?.toStringAsFixed(1)} · OC ${oc?.toStringAsFixed(2)}';

          return {'date': dateLabel, 'val': val, 'delta': delta};
        });
      }
      return [];
    }

    // ── Water: show pixel zone breakdown as the "historical" table ─────
    if (apiType == 'water' && widget.waterData != null) {
      final ps = widget.waterData!.pixelSummary;
      if (ps != null) {
        final totalPx  = (ps['total_pixel_count'] as num?)?.toInt() ?? 0;
        final startDt  = ps['analysis_start_date']?.toString() ?? '';
        final endDt    = ps['analysis_end_date']?.toString()   ?? '';
        return [
          {
            'date': 'Deficient',
            'val':  '${(ps['deficient_pixel_percentage'] as num?)?.toStringAsFixed(1) ?? '0'}%',
            'delta': '${(ps['deficient_pixel_count'] as num?)?.toInt() ?? 0} 🔴',
          },
          {
            'date': 'Low',
            'val':  '${(ps['less_pixel_percentage'] as num?)?.toStringAsFixed(1) ?? '0'}%',
            'delta': '${(ps['less_pixel_count'] as num?)?.toInt() ?? 0} 🟡',
          },
          {
            'date': 'Adequate',
            'val':  '${(ps['adequat_pixel_percentage'] as num?)?.toStringAsFixed(1) ?? '0'}%',
            'delta': '${(ps['adequat_pixel_count'] as num?)?.toInt() ?? 0} 🟢',
          },
          {
            'date': 'Excellent',
            'val':  '${(ps['excellent_pixel_percentage'] as num?)?.toStringAsFixed(1) ?? '0'}%',
            'delta': '${(ps['excellent_pixel_count'] as num?)?.toInt() ?? 0} 💧',
          },
          {
            'date': 'Excess',
            'val':  '${(ps['excess_pixel_percentage'] as num?)?.toStringAsFixed(1) ?? '0'}%',
            'delta': '${(ps['excess_pixel_count'] as num?)?.toInt() ?? 0} 🔵',
          },
          {
            'date': 'Analysis',
            'val':  '$totalPx',
            'delta': '${startDt.isNotEmpty ? startDt : "–"} → ${endDt.isNotEmpty ? endDt : "–"}',
          },
        ];
      }
    }

    PlotLayerResponse? r;
    if (apiType == 'pest') r = widget.pestData;

    if (r != null) {
      final features = r.raw['features'];
      if (features is List && features.isNotEmpty) {
        final rows = <Map<String, String>>[];
        double? prev;
        for (var i = 0; i < features.length && i < 6; i++) {
          final props = features[i]['properties'] as Map?;
          if (props == null) continue;
          double? val;
          for (final k in ['value','mean','score','pest_score']) {
            if (props[k] is num) { val = (props[k] as num).toDouble(); break; }
          }
          if (val == null) continue;
          final date = props['date'] ?? props['time'] ?? props['timestamp'];
          final pct  = (val * 100).toStringAsFixed(0);
          final delta = prev == null ? '+0%'
              : '${val > prev ? '+' : ''}${((val - prev) * 100).toStringAsFixed(0)}%';
          rows.add({'date': date?.toString() ?? 'Day ${i+1}',
                    'val': '$pct%', 'delta': delta});
          prev = val;
        }
        if (rows.length >= 3) return rows;
      }
    }

    // No real historical data from pest API — return empty
    return [];
  }

  // ── Weather — real data from TemperatureApi ───────────────────────────
  List<FlSpot> _buildWeatherTrend() {
    final tf = widget.tempForecast;
    if (tf == null) {
      // Fall back to current temp single point
      final w = widget.weather;
      return w != null ? [FlSpot(0, w.tempC)] : [];
    }
    // 7-day daily average temperatures
    return List.generate(tf.days.length,
        (i) => FlSpot(i.toDouble(), tf.days[i].avgTempC));
  }

  List<Map<String, String>> _buildWeatherHistory() {
    final tf = widget.tempForecast;
    if (tf != null && tf.days.isNotEmpty) {
      return tf.days.map((d) => {
        'date':  d.dayLabel,
        'val':   '${d.avgTempC.toStringAsFixed(1)}°C',
        'delta': 'Rain ${d.avgRainPct.toStringAsFixed(0)}%',
      }).toList();
    }
    // Fallback to OWM current data
    final w = widget.weather;
    if (w == null) return [];
    return [
      {'date': 'Now',     'val': '${w.tempC.round()}°C',                      'delta': '${w.humidity}% RH'},
      {'date': 'Wind',    'val': '${w.windSpeedMs.toStringAsFixed(1)} m/s',   'delta': w.description},
      {'date': 'Cloud',   'val': '${w.cloudCoverPct.round()}%',               'delta': 'Cover'},
      {'date': 'Rain 1h', 'val': w.rainMmLastHour != null ? '${w.rainMmLastHour!.toStringAsFixed(1)}mm' : '0mm', 'delta': 'Precipitation'},
    ];
  }

  @override
  Widget build(BuildContext context) {
    final ins        = widget.insight;
    final color      = ins['color']      as Color;
    final gradColors = ins['gradColors'] as List<Color>;
    final apiType    = ins['apiType']    as String;
    final topPad     = MediaQuery.of(context).padding.top;

    final trendSpots = apiType == 'weather'
        ? _buildWeatherTrend()
        : _buildTrendSpots(apiType);
    final histRows   = apiType == 'weather'
        ? _buildWeatherHistory()
        : _buildHistoricalRows(apiType);

    // Nutrient trend (last 3 months) — from required-n/{plot_name}
    final npk = widget.npkData;
    final List<FlSpot> nSpots = (apiType == 'nutrient' &&
            npk != null &&
            npk.nitrogenTrend.isNotEmpty)
        ? List.generate(npk.nitrogenTrend.length,
            (i) => FlSpot(i.toDouble(), npk.nitrogenTrend[i]))
        : const <FlSpot>[];
    final List<FlSpot> pSpots = (apiType == 'nutrient' &&
            npk != null &&
            npk.phosphorusTrend.isNotEmpty)
        ? List.generate(npk.phosphorusTrend.length,
            (i) => FlSpot(i.toDouble(), npk.phosphorusTrend[i]))
        : const <FlSpot>[];
    final List<FlSpot> kSpots = (apiType == 'nutrient' &&
            npk != null &&
            npk.potassiumTrend.isNotEmpty)
        ? List.generate(npk.potassiumTrend.length,
            (i) => FlSpot(i.toDouble(), npk.potassiumTrend[i]))
        : const <FlSpot>[];

    final bool hasChartData = apiType == 'nutrient'
        ? (nSpots.isNotEmpty || pSpots.isNotEmpty || kSpots.isNotEmpty)
        : trendSpots.isNotEmpty;

    return Scaffold(
      backgroundColor: const Color(0xFFF0F4F0),
      body: FadeTransition(
        opacity: _fadeAnim,
        child: Column(children: [
          // ── Gradient header ────────────────────────────────────────
          Container(
            padding: EdgeInsets.fromLTRB(20, topPad + 12, 20, 20),
            decoration: BoxDecoration(
              gradient: LinearGradient(colors: gradColors,
                  begin: Alignment.topLeft, end: Alignment.bottomRight),
              borderRadius: const BorderRadius.vertical(bottom: Radius.circular(28)),
              boxShadow: [BoxShadow(color: gradColors[0].withOpacity(0.35),
                  blurRadius: 20, offset: const Offset(0, 6))],
            ),
            child: Column(children: [
              Row(children: [
                GestureDetector(
                  onTap: () => Navigator.of(context).pop(),
                  child: Container(width: 38, height: 38,
                    decoration: BoxDecoration(shape: BoxShape.circle,
                        color: Colors.white.withOpacity(0.18)),
                    child: const Icon(Icons.arrow_back_ios_new,
                        color: Colors.white, size: 15),
                  ),
                ),
                const SizedBox(width: 12),
                Text(ins['label'] as String,
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900,
                        color: Colors.white.withOpacity(0.65), letterSpacing: 1.2)),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(color: Colors.white.withOpacity(0.18),
                      borderRadius: BorderRadius.circular(8)),
                  child: Text(ins['status'] as String,
                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900,
                          color: Colors.white, letterSpacing: 0.5)),
                ),
              ]),
              const SizedBox(height: 14),
              Row(children: [
                Text(ins['icon'] as String, style: const TextStyle(fontSize: 36)),
                const SizedBox(width: 14),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text(ins['title'] as String,
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900,
                          color: Colors.white, height: 1.2)),
                  const SizedBox(height: 4),
                  Text(
                    apiType == 'water'   ? 'Live data · Water Uptake API' :
                    apiType == 'pest'    ? 'Live data · Pest Detection API' :
                    apiType == 'weather' ? 'Live data · Real-time climate' :
                                           'Analysis · Soil nutrient data',
                    style: TextStyle(fontSize: 13,
                        color: Colors.white.withOpacity(0.65),
                        fontWeight: FontWeight.w600),
                  ),
                ])),
              ]),
            ]),
          ),

          // ── Scrollable body ────────────────────────────────────────
          Expanded(child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 32),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

              // Field Analysis card — hidden for water/irrigation (info now
              // covered by the water balance widget below, avoiding duplication)
              if (apiType != 'water') ...[
                _sectionCard(
                  header: _cardHeader(Icons.info_outline, 'FIELD ANALYSIS', gradColors),
                  child: apiType == 'pest'
                      ? _pestDetailRichText(ins, color)
                      : Text(ins['detail'] as String,
                          style: const TextStyle(
                            fontSize: 14,
                            fontWeight: FontWeight.w500,
                            color: AppColors.textDark,
                            height: 1.6,
                          )),
                ),
                const SizedBox(height: 14),
              ],

              // ── For water: full water balance with daily candle + hourly trend ──
              if (apiType == 'water') ...[
                _WaterBalanceDetailWidget(
                  result:  widget.waterRemain,
                  loading: widget.waterRemainLoading,
                  error:   widget.waterRemainError,
                  color:   color,
                  gradColors: gradColors,
                ),
                const SizedBox(height: 14),
              ],

              // ── For pest: show alerts instead of chart ──────────────
              if (apiType == 'pest') ...[
                _sectionCard(
                  header: _cardHeader(Icons.warning_amber_rounded, 'PEST ALERTS', gradColors),
                  child: Builder(builder: (ctx) {
                    // Filter to only pest alerts for this plot
                    final plotName = widget.plotName ?? '';
                    final pestAlerts = widget.actionableAlerts
                        .where((a) => a.type == 'pest')
                        .toList();
                    if (pestAlerts.isEmpty) {
                      return Padding(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          const Text('🌿', style: TextStyle(fontSize: 32)),
                          const SizedBox(height: 8),
                          const Text('No active pest alerts',
                              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: Color(0xFF2E7D32))),
                          const SizedBox(height: 4),
                          Text('Field is within safe thresholds${plotName.isNotEmpty ? " · $plotName" : ""}',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 13, color: Colors.grey.shade500)),
                        ]),
                      );
                    }
                    // Pest emoji map by common pest name keywords
                    String pestEmoji(String title) {
                      final t = title.toLowerCase();
                      if (t.contains('aphid')) return '🐜';
                      if (t.contains('whitefly') || t.contains('white fly')) return '🦟';
                      if (t.contains('mite') || t.contains('spider')) return '🕷️';
                      if (t.contains('caterpillar') || t.contains('worm')) return '🐛';
                      if (t.contains('locust') || t.contains('grasshopper')) return '🦗';
                      if (t.contains('beetle')) return '🐞';
                      if (t.contains('fungus') || t.contains('mold') || t.contains('blight')) return '🍄';
                      if (t.contains('rust') || t.contains('disease')) return '🌱';
                      return '🐛';
                    }
                    // Action for pest type
                    String pestAction(ActionableAlert alert) {
                      final t = alert.title.toLowerCase();
                      if (t.contains('aphid')) return '• Spray neem oil 3% solution\n• Introduce ladybugs\n• Remove heavily infested leaves';
                      if (t.contains('whitefly')) return '• Use yellow sticky traps\n• Apply insecticidal soap\n• Improve air circulation';
                      if (t.contains('mite')) return '• Apply miticide spray\n• Increase humidity\n• Remove affected leaves';
                      if (t.contains('caterpillar')) return '• Apply Bt (Bacillus thuringiensis)\n• Hand-pick visible larvae\n• Use pheromone traps';
                      if (t.contains('fungus') || t.contains('blight')) return '• Apply copper-based fungicide\n• Improve drainage\n• Avoid overhead watering';
                      return '• Scout field immediately\n• Apply recommended pesticide\n• Monitor for 7 days';
                    }
                    return Column(
                      children: pestAlerts.map((alert) {
                        final sev = alert.severity;
                        final bg = sev == 'high' ? const Color(0xFFFFEBEE)
                            : sev == 'medium' ? const Color(0xFFFFF8E1)
                            : const Color(0xFFF1F8E9);
                        final borderC = sev == 'high' ? const Color(0xFFD32F2F)
                            : sev == 'medium' ? const Color(0xFFF57C00)
                            : const Color(0xFF2E7D32);
                        final textC = borderC;
                        return Container(
                          margin: const EdgeInsets.only(bottom: 12),
                          decoration: BoxDecoration(
                            color: bg, borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: borderC.withOpacity(0.3))),
                          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                            // Header row with emoji + name + severity badge
                            Padding(
                              padding: const EdgeInsets.fromLTRB(14, 12, 14, 8),
                              child: Row(children: [
                                Container(
                                  width: 44, height: 44,
                                  decoration: BoxDecoration(
                                    color: borderC.withOpacity(0.12),
                                    borderRadius: BorderRadius.circular(12)),
                                  child: Center(child: Text(pestEmoji(alert.title),
                                      style: const TextStyle(fontSize: 24))),
                                ),
                                const SizedBox(width: 12),
                                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                  Text(alert.title,
                                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: textC)),
                                  const SizedBox(height: 2),
                                  Text(alert.message,
                                      maxLines: 2, overflow: TextOverflow.ellipsis,
                                      style: TextStyle(fontSize: 13, color: textC.withOpacity(0.75), height: 1.3)),
                                ])),
                                Container(
                                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                                  decoration: BoxDecoration(
                                    color: borderC, borderRadius: BorderRadius.circular(8)),
                                  child: Text(sev.toUpperCase(),
                                      style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: Colors.white)),
                                ),
                              ]),
                            ),
                            // Action steps
                            Container(
                              margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                color: Colors.white.withOpacity(0.6),
                                borderRadius: BorderRadius.circular(10)),
                              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                                Row(children: [
                                  Icon(Icons.task_alt_rounded, size: 13, color: borderC),
                                  const SizedBox(width: 5),
                                  Text('Recommended Actions',
                                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: borderC, letterSpacing: 0.3)),
                                ]),
                                const SizedBox(height: 5),
                                Text(pestAction(alert),
                                    style: TextStyle(fontSize: 13, color: Colors.grey.shade700, height: 1.6)),
                              ]),
                            ),
                          ]),
                        );
                      }).toList(),
                    );
                  }),
                ),
                const SizedBox(height: 14),
              ],

              // Weather gets its own dedicated temperature chart ───────────
              if (apiType == 'weather') ...[
                _WeatherTempChart(
                  tempForecast: widget.tempForecast,
                  weather:      widget.weather,
                  color:        color,
                ),
                const SizedBox(height: 14),
              ],

              // ── Nutrient graphs (current + historical) ─────────────────
              if (apiType == 'nutrient') ...[
                // Current NPK levels — circular gauge design
                _sectionCard(
                  header: Text('Current NPK Levels',
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: color)),
                  child: Builder(builder: (ctx) {
                    final npk = widget.npkData;
                    final soilN = npk?.soilN ?? widget.soilData.nitrogen;
                    final soilP = npk?.soilP ?? widget.soilData.phosphorus;
                    final soilK = npk?.soilK ?? widget.soilData.potassium;
                    // Optimal ranges
                    const nOpt = (250.0, 425.0, 500.0); // min optimal, max optimal, max
                    const pOpt = (100.0, 170.0, 200.0);
                    const kOpt = (200.0, 340.0, 400.0);
                    Widget gauge(String el, double val, (double,double,double) opts, Color c) {
                      final frac = (val / opts.$3).clamp(0.0, 1.0);
                      final inRange = val >= opts.$1 && val <= opts.$2;
                      final label = val < opts.$1 ? 'Low' : val > opts.$2 ? 'High' : 'Optimal';
                      final labelC = val < opts.$1 ? Colors.orange : val > opts.$2 ? Colors.red : Colors.green;
                      return Column(children: [
                        SizedBox(width: 80, height: 80,
                          child: CustomPaint(painter: _NpkGaugePainter(frac, c, inRange))),
                        const SizedBox(height: 4),
                        Text(el, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: c)),
                        Text('${val.toStringAsFixed(0)} kg/ha',
                            style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.grey.shade700)),
                        Container(
                          margin: const EdgeInsets.only(top: 2),
                          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: labelC.withOpacity(0.12),
                            borderRadius: BorderRadius.circular(6)),
                          child: Text(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: labelC)),
                        ),
                      ]);
                    }
                    return Column(children: [
                      Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                        gauge('N', soilN, nOpt, const Color(0xFF2E7D32)),
                        gauge('P', soilP, pOpt, const Color(0xFF1565C0)),
                        gauge('K', soilK, kOpt, const Color(0xFFF57C00)),
                      ]),
                      const SizedBox(height: 10),
                      Container(
                        padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(
                          color: Colors.grey.shade50, borderRadius: BorderRadius.circular(10)),
                        child: Row(mainAxisAlignment: MainAxisAlignment.spaceEvenly, children: [
                          _npkRangeLabel('N optimal', '250–425 kg/ha', const Color(0xFF2E7D32)),
                          _npkRangeLabel('P optimal', '100–170 kg/ha', const Color(0xFF1565C0)),
                          _npkRangeLabel('K optimal', '200–340 kg/ha', const Color(0xFFF57C00)),
                        ]),
                      ),
                    ]);
                  }),
                ),
                const SizedBox(height: 14),

                // Historical NPK trend — grouped bar chart
                _sectionCard(
                  header: Text('NPK Trend (Historical)',
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: color)),
                  child: !hasChartData
                      ? Container(
                          height: 80, alignment: Alignment.center,
                          child: Column(mainAxisSize: MainAxisSize.min, children: [
                            Icon(Icons.bar_chart_rounded, color: color.withOpacity(0.4), size: 26),
                            const SizedBox(height: 6),
                            Text('No historical trend data yet',
                                style: TextStyle(fontSize: 14, color: color.withOpacity(0.6),
                                    fontWeight: FontWeight.w600)),
                            Text('Data accumulates over time as readings are taken',
                                style: TextStyle(fontSize: 12, color: Colors.grey.shade400)),
                          ]),
                        )
                      : SizedBox(
                          height: 160,
                          child: BarChart(BarChartData(
                            alignment: BarChartAlignment.spaceAround,
                            maxY: ([...nSpots, ...pSpots, ...kSpots]
                                .map((s) => s.y).fold(0.0, (a, b) => a > b ? a : b) * 1.25)
                                .clamp(10.0, double.infinity),
                            barTouchData: BarTouchData(
                              touchTooltipData: BarTouchTooltipData(
                                getTooltipItem: (group, gi, rod, ri) {
                                  final labels = ['N', 'P', 'K'];
                                  final colors = [const Color(0xFF2E7D32), const Color(0xFF1565C0), const Color(0xFFF57C00)];
                                  return BarTooltipItem(
                                    '${labels[ri]}: ${rod.toY.toStringAsFixed(1)}',
                                    TextStyle(color: colors[ri], fontWeight: FontWeight.w700, fontSize: 13),
                                  );
                                },
                              ),
                            ),
                            titlesData: FlTitlesData(
                              bottomTitles: AxisTitles(sideTitles: SideTitles(
                                showTitles: true, reservedSize: 22,
                                getTitlesWidget: (v, _) => Text('R${v.toInt() + 1}',
                                    style: const TextStyle(fontSize: 12, color: AppColors.textLight)))),
                              leftTitles: AxisTitles(sideTitles: SideTitles(
                                showTitles: true, reservedSize: 34,
                                getTitlesWidget: (v, _) => Text('${v.toInt()}',
                                    style: const TextStyle(fontSize: 12, color: AppColors.textLight)))),
                              topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                              rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                            ),
                            gridData: FlGridData(
                              show: true, drawVerticalLine: false,
                              getDrawingHorizontalLine: (_) =>
                                  const FlLine(color: Color(0xFFF0F0F0), strokeWidth: 1)),
                            borderData: FlBorderData(show: false),
                            barGroups: List.generate(
                              [nSpots.length, pSpots.length, kSpots.length].reduce((a, b) => a > b ? a : b),
                              (i) => BarChartGroupData(
                                x: i,
                                barRods: [
                                  if (i < nSpots.length)
                                    BarChartRodData(
                                      toY: nSpots[i].y,
                                      color: const Color(0xFF2E7D32),
                                      width: 7,
                                      borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                                    ),
                                  if (i < pSpots.length)
                                    BarChartRodData(
                                      toY: pSpots[i].y,
                                      color: const Color(0xFF1565C0),
                                      width: 7,
                                      borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                                    ),
                                  if (i < kSpots.length)
                                    BarChartRodData(
                                      toY: kSpots[i].y,
                                      color: const Color(0xFFF57C00),
                                      width: 7,
                                      borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                                    ),
                                ],
                                barsSpace: 3,
                              ),
                            ),
                          )),
                        ),
                ),
                const SizedBox(height: 14),
                // Legend
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  Container(width: 10, height: 10, decoration: const BoxDecoration(color: Color(0xFF2E7D32), shape: BoxShape.circle)),
                  const SizedBox(width: 4),
                  const Text('N', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                  const SizedBox(width: 12),
                  Container(width: 10, height: 10, decoration: const BoxDecoration(color: Color(0xFF1565C0), shape: BoxShape.circle)),
                  const SizedBox(width: 4),
                  const Text('P', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                  const SizedBox(width: 12),
                  Container(width: 10, height: 10, decoration: const BoxDecoration(color: Color(0xFFF57C00), shape: BoxShape.circle)),
                  const SizedBox(width: 4),
                  const Text('K', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
                ]),
                const SizedBox(height: 14),
              ],

              // AI Action Plan with checkbox
              _AiActionPlanCard(
                insight: ins,
                color: color,
                gradColors: gradColors,
              ),
              const SizedBox(height: 14),

            ]),
          ),
        ),
      ]),
    ),
    );
  }

  Widget _sectionCard({required Widget header, required Widget child}) =>
      Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.05),
              blurRadius: 12, offset: const Offset(0, 4))],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          header,
          const SizedBox(height: 12),
          child,
        ]),
      );

  Widget _cardHeader(IconData icon, String label, List<Color> grad) =>
      Row(children: [
        Container(
          padding: const EdgeInsets.all(6),
          decoration: BoxDecoration(
            gradient: LinearGradient(colors: grad,
                begin: Alignment.topLeft, end: Alignment.bottomRight),
            borderRadius: BorderRadius.circular(8),
          ),
          child: Icon(icon, color: Colors.white, size: 13),
        ),
        const SizedBox(width: 8),
        Text(label, style: const TextStyle(fontSize: 12,
            fontWeight: FontWeight.w900, color: AppColors.textDark,
            letterSpacing: 1)),
      ]);
}

// ── Weather detail card (kept for compatibility) ──────────────────────────
class _WeatherDetailCard extends StatelessWidget {
  final WeatherData weather;
  const _WeatherDetailCard({required this.weather});
  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

// Extension helper
extension _AlsoExt<T> on T {
  T also(void Function() fn) { fn(); return this; }
}

// ── Ripple painter — animated water-flow gradient below the soil moisture line ──
class _RipplePainter extends CustomPainter {
  final double progress;
  final List<double> moistureData;
  final double minY, maxY, chartW, chartH;
  final Color statusColor;
  final bool fillFull;   // when true: fill entire canvas (already clipped by parent)

  const _RipplePainter({
    required this.progress,
    required this.moistureData,
    required this.minY, required this.maxY,
    required this.chartW, required this.chartH,
    required this.statusColor,
    this.fillFull = false,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (moistureData.isEmpty) return;
    final n = moistureData.length;

    // Ground level = 62% down the chart. Water fill NEVER rises above this.
    // This prevents the ripple from going above the plant stems.
    const groundFrac = 0.62;
    final groundY = size.height * groundFrac;

    final path = Path();
    path.moveTo(0, groundY);

    for (int i = 0; i < n; i++) {
      final x    = n == 1 ? size.width / 2 : size.width * i / (n - 1);
      final norm = ((moistureData[i] - minY) / (maxY - minY + 0.001)).clamp(0.0, 1.0);
      // Cap so water line never goes above ground level
      final y    = (size.height * (1.0 - norm)).clamp(groundY, size.height);
      path.lineTo(x, y);
    }
    path.lineTo(size.width, groundY);
    path.lineTo(size.width, size.height);
    path.lineTo(0, size.height);
    path.close();

    final shift = progress * size.width * 0.5;
    final paint = Paint()
      ..shader = LinearGradient(
        colors: [
          statusColor.withOpacity(0.04),
          statusColor.withOpacity(0.16),
          statusColor.withOpacity(0.06),
          statusColor.withOpacity(0.20),
          statusColor.withOpacity(0.04),
        ],
        stops: const [0.0, 0.25, 0.5, 0.75, 1.0],
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        tileMode: TileMode.mirror,
      ).createShader(Rect.fromLTWH(-shift, 0, size.width * 1.6, size.height));
    canvas.drawPath(path, paint);
  }
  @override
  bool shouldRepaint(_RipplePainter old) =>
      old.progress != progress || old.moistureData != moistureData;
}

// ═══════════════════════════════════════════════════════════════════════════
//  WATER BALANCE CARD
// ═══════════════════════════════════════════════════════════════════════════

class _SummaryChip extends StatelessWidget {
  final IconData icon; final Color color; final String label, value;
  const _SummaryChip({required this.icon, required this.color, required this.label, required this.value});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
    decoration: BoxDecoration(color: Colors.white.withOpacity(0.12), borderRadius: BorderRadius.circular(10)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [Icon(icon, color: color, size: 12), const SizedBox(width: 4),
        Text(label, style: const TextStyle(color: Colors.white60, fontSize: 12, fontWeight: FontWeight.w600))]),
      const SizedBox(height: 3),
      Text(value, style: const TextStyle(color: Colors.white, fontSize: 14, fontWeight: FontWeight.w900)),
    ]));
}

class _HourlyChart extends StatelessWidget {
  final List<WaterHourStep> steps;
  const _HourlyChart({required this.steps});
  @override
  Widget build(BuildContext context) {
    final levels = steps.map((s) => s.waterVolumeAfterLiters).toList();
    final minL = levels.reduce((a,b) => a < b ? a : b);
    final maxL = levels.reduce((a,b) => a > b ? a : b);
    final span = (maxL - minL).abs();
    final spots = <FlSpot>[];
    for (int i = 0; i < steps.length; i++) {
      final norm = span > 0 ? (steps[i].waterVolumeAfterLiters - minL) / span : 0.5;
      spots.add(FlSpot(i.toDouble(), norm.clamp(0.0, 1.0)));
    }
    final positive = steps.last.waterVolumeAfterLiters >= 0;
    final lineColor = positive ? const Color(0xFF0288D1) : const Color(0xFFD32F2F);
    return SizedBox(
      height: 80,
      child: LineChart(LineChartData(
        gridData: const FlGridData(show: false),
        borderData: FlBorderData(show: false),
        titlesData: FlTitlesData(
          leftTitles:   const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          rightTitles:  const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          topTitles:    const AxisTitles(sideTitles: SideTitles(showTitles: false)),
          bottomTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, interval: 6,
            getTitlesWidget: (v, _) { final h = v.toInt(); if (h % 6 != 0 || h >= 24) return const SizedBox.shrink();
              return Text('${h}h', style: const TextStyle(fontSize: 12, color: Color(0xFF90A4AE))); })),
        ),
        lineBarsData: [LineChartBarData(
          spots: spots, isCurved: true, color: lineColor, barWidth: 2,
          dotData: const FlDotData(show: false),
          belowBarData: BarAreaData(show: true, gradient: LinearGradient(
            colors: [lineColor.withOpacity(0.25), lineColor.withOpacity(0.02)],
            begin: Alignment.topCenter, end: Alignment.bottomCenter)),
        )],
      )),
    );
  }
}

class _LegendDot extends StatelessWidget {
  final Color color; final String label;
  const _LegendDot({required this.color, required this.label});
  @override
  Widget build(BuildContext context) => Row(mainAxisSize: MainAxisSize.min, children: [
    Container(width: 8, height: 8, decoration: BoxDecoration(shape: BoxShape.circle, color: color)),
    const SizedBox(width: 4),
    Text(label, style: const TextStyle(fontSize: 12, color: Color(0xFF78909C))),
  ]);
}

// ── Animated weather condition icon for forecast cards ───────────────────────
class _WeatherAnimIcon extends StatefulWidget {
  final double rainPct;
  final double tempC;
  final double size;
  const _WeatherAnimIcon({required this.rainPct, required this.tempC, this.size = 28});
  @override State<_WeatherAnimIcon> createState() => _WeatherAnimIconState();
}

class _WeatherAnimIconState extends State<_WeatherAnimIcon>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _anim;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: Duration(milliseconds: widget.rainPct >= 60 ? 700 : widget.rainPct >= 30 ? 2000 : 1800),
    )..repeat(reverse: widget.rainPct < 60);
    _anim = CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut);
  }

  @override void dispose() { _ctrl.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final s = widget.size;
    if (widget.rainPct >= 60) {
      // Rain — drops falling animation
      return SizedBox(width: s, height: s,
        child: AnimatedBuilder(
          animation: _anim,
          builder: (_, __) => CustomPaint(
            painter: _RainPainter(_ctrl.value, s),
          ),
        ),
      );
    } else if (widget.rainPct >= 30) {
      // Cloudy — slow drift
      return AnimatedBuilder(
        animation: _anim,
        builder: (_, __) => Transform.translate(
          offset: Offset((_anim.value - 0.5) * 4, 0),
          child: Text('⛅', style: TextStyle(fontSize: s * 0.75)),
        ),
      );
    } else if (widget.tempC >= 35) {
      // Hot sunny — pulsing glow
      return AnimatedBuilder(
        animation: _anim,
        builder: (_, __) => Transform.scale(
          scale: 0.9 + _anim.value * 0.15,
          child: Text('🌡️', style: TextStyle(fontSize: s * 0.72)),
        ),
      );
    } else {
      // Sunny — gentle rotation
      return AnimatedBuilder(
        animation: _anim,
        builder: (_, __) => Transform.rotate(
          angle: (_anim.value - 0.5) * 0.3,
          child: Text('☀️', style: TextStyle(fontSize: s * 0.75)),
        ),
      );
    }
  }
}

class _RainPainter extends CustomPainter {
  final double progress;
  final double size;
  _RainPainter(this.progress, this.size);

  @override
  void paint(Canvas canvas, Size canvasSize) {
    // Cloud
    final cloudPaint = Paint()..color = const Color(0xFFCFD8DC);
    canvas.drawRRect(
      RRect.fromRectAndRadius(Rect.fromLTWH(size * 0.05, size * 0.05, size * 0.9, size * 0.42), Radius.circular(size * 0.2)),
      cloudPaint,
    );
    // Rain drops — 3 drops offset by progress
    final dropPaint = Paint()
      ..color = const Color(0xFF64B5F6)
      ..strokeWidth = size * 0.07
      ..strokeCap = StrokeCap.round;
    final offsets = [0.2, 0.5, 0.8];
    for (final x in offsets) {
      final y = (progress + offsets.indexOf(x) * 0.33) % 1.0;
      final dropY = size * 0.5 + y * size * 0.45;
      canvas.drawLine(
        Offset(size * x, dropY),
        Offset(size * x - size * 0.05, dropY + size * 0.12),
        dropPaint,
      );
    }
  }

  @override bool shouldRepaint(_RainPainter old) => old.progress != progress;
}
