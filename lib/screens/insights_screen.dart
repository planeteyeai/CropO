import 'dart:math' show Random, pi, sin, cos;
import 'package:flutter/material.dart';
import '../constants/app_strings.dart';
import 'package:fl_chart/fl_chart.dart';
import '../constants/app_constants.dart';
import '../services/weather_service.dart';
import '../services/plot_layer_api.dart';
import '../services/soil_param_api.dart';
import '../services/water_remain_api.dart';
import 'ai_recommendation_centre.dart';
import 'alert_feed_screen.dart' show ActionableAlert;
import 'market_storage_screen.dart';
import '../services/analytics_service.dart';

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

  @override
  State<InsightsFullScreen> createState() => _InsightsFullScreenState();
}

class _InsightsFullScreenState extends State<InsightsFullScreen>
    with TickerProviderStateMixin {

  // ── Live data ─────────────────────────────────────────────────────────────
  WeatherData?        _weather;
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
  int _rangeDays = 7;                          // fixed 7 days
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
    // Log insights opened
    AnalyticsService.instance.logInsightsOpened(
        cropType: widget.field?.crop ?? 'Unknown');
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
        Future.delayed(const Duration(milliseconds: 600), () {
          if (!mounted) return;
          final insights = _buildInsights();
          Map<String, dynamic>? target;
          switch (widget.initialSection) {
            case 'water':   target = insights[0]; break; // Irrigation Depth Analysis
            case 'pest':    target = insights[1]; break; // Entomological Forecast
            case 'moisture': // Soil Summary — scroll to the soil moisture chart
              Future.delayed(const Duration(milliseconds: 800), () {
                if (!mounted) return;
                final ctx = _soilSummaryKey.currentContext;
                if (ctx != null) {
                  Scrollable.ensureVisible(ctx,
                    duration: const Duration(milliseconds: 500),
                    curve: Curves.easeInOut,
                  );
                }
              });
              break;
          }
          if (target != null) _openDetailScreen(context, target);
        });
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

    // Water uptake → Irrigation Depth Analysis (existing NDWI layer)
    if (plot.isNotEmpty) {
      PlotLayerApi.fetchWater(plot).then((r) {
        if (mounted) setState(() { _waterData = r; _waterLoading = false; });
      }).catchError((e) {
        if (mounted) setState(() { _waterError = e.toString(); _waterLoading = false; });
      });

      // Water balance (POST /water-remain-per-day) — needs the full field model
      if (widget.field != null) {
        WaterBalanceApi.fetch(widget.field!).then((r) {
          if (mounted) setState(() {
            _waterRemain = r;
            _waterRemainLoading = false;
            // Default to the last day so the hourly chart shows today
            _selectedDayIdx = r.timeSeries.isNotEmpty
                ? r.timeSeries.length - 1 : -1;
          });
        }).catchError((e) {
          if (mounted) setState(() {
            _waterRemainError = e.toString();
            _waterRemainLoading = false;
          });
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
        if (mounted) setState(() { _pestError = e.toString(); _pestLoading = false; });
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
      if (mounted) setState(() { _soilError = e.toString(); _soilLoading = false; });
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
    final totalPx = (waterPcts['total'] ?? 0).toInt();

    String waterStatus, waterDetail, waterAction;
    Color waterStatusColor;
    if (waterVal < 0.3) {
      waterStatus = 'LOW';
      waterStatusColor = const Color(0xFF0288D1);
      waterDetail = 'Satellite analysis of ${totalPx > 0 ? "$totalPx pixels" : "your field"} shows '
          '${lessPct.toStringAsFixed(1)}% of the field has LOW moisture and '
          '${defPct.toStringAsFixed(1)}% is DEFICIENT. '
          'Only ${adqPct.toStringAsFixed(1)}% has adequate water. Root zone stress is building.';
      waterAction = 'Immediate irrigation required — ${((1.0 - waterVal) * 25).round()}mm recommended. '
          'Target deficient zones first. Schedule during evening (5–7 PM) for best uptake.';
    } else if (waterVal < 0.6) {
      waterStatus = 'MODERATE';
      waterStatusColor = const Color(0xFF0288D1);
      waterDetail = 'Field moisture analysis: ${adqPct.toStringAsFixed(1)}% adequate, '
          '${lessPct.toStringAsFixed(1)}% low, ${defPct.toStringAsFixed(1)}% deficient '
          '(${totalPx > 0 ? "$totalPx pixels analysed" : "satellite data"}). '
          'Moisture trending downward — monitor closely.';
      waterAction = 'Light irrigation (8–12mm) within 48 hours. '
          'Prioritise zones with less/deficient moisture. Avoid overwatering adequate zones.';
    } else if (exsPct > 20) {
      waterStatus = 'EXCESS';
      waterStatusColor = const Color(0xFF1565C0);
      waterDetail = 'Field shows ${exsPct.toStringAsFixed(1)}% excess moisture and '
          '${adqPct.toStringAsFixed(1)}% adequate levels. '
          'Risk of waterlogging and root rot in excess zones.';
      waterAction = 'Stop irrigation immediately. Check and clear drainage channels. '
          'Monitor for fungal disease in waterlogged areas.';
    } else {
      waterStatus = 'ADEQUATE';
      waterStatusColor = const Color(0xFF2E7D32);
      waterDetail = 'Field is well-hydrated: ${adqPct.toStringAsFixed(1)}% adequate + '
          '${excPct.toStringAsFixed(1)}% excellent moisture '
          '(${totalPx > 0 ? "$totalPx pixels" : "satellite analysis"}). '
          'Crop water uptake is healthy.';
      waterAction = 'No irrigation needed today. Recheck in 2–3 days. '
          'Maintain drainage channels to prevent waterlogging.';
    }
    // Pest
    String pestStatus, pestDetail, pestAction;
    Color pestStatusColor;
    if (pestVal > 0.7) {
      pestStatus = 'HIGH';
      pestStatusColor = const Color(0xFFD32F2F);
      pestDetail = 'Pest detection analysis shows high risk score of ${(pestVal * 100).round()}%. Heat index (${tempC.round()}°C) creates favourable conditions for Aphids and Whitefly infestations.';
      pestAction = 'Immediate scouting required. Apply neem oil spray if pest density exceeds threshold. Target field boundaries first.';
    } else if (pestVal > 0.4) {
      pestStatus = 'MODERATE';
      pestStatusColor = const Color(0xFFF57C00);
      pestDetail = 'Pest risk at ${(pestVal * 100).round()}% — moderate concern. Current temperature (${tempC.round()}°C) supports pest activity.';
      pestAction = 'Inspect field weekly. Prepare preventive biological controls. Avoid pesticide application during high wind periods.';
    } else {
      pestStatus = 'LOW';
      pestStatusColor = const Color(0xFF2E7D32);
      pestDetail = 'Pest detection shows low activity — risk score ${(pestVal * 100).round()}%. Current conditions are unfavourable for major infestations.';
      pestAction = 'Continue routine monitoring. Maintain beneficial insect habitats at field margins.';
    }
    // Weather / Micro-Climate
    String climateStatus, climateDetail, climateAction;
    Color climateStatusColor;
    final wCond = _weather?.condition ?? WeatherCondition.clearDay;
    if (wCond == WeatherCondition.rain || wCond == WeatherCondition.thunderstorm) {
      climateStatus = 'WET';
      climateStatusColor = const Color(0xFF0288D1);
      climateDetail = 'Active precipitation detected. Humidity ${humidity}%, wind ${windMs.toStringAsFixed(1)} m/s. Field operations will be disrupted.';
      climateAction = 'Postpone foliar spraying and harvest operations. Check drainage. Resume after 24h dry period.';
    } else if (windMs > 8) {
      climateStatus = 'WINDY';
      climateStatusColor = const Color(0xFFF57C00);
      climateDetail = 'Wind speed ${windMs.toStringAsFixed(1)} m/s — above safe spray threshold. Temperature ${tempC.round()}°C, humidity ${humidity}%.';
      climateAction = 'Delay pesticide/fertiliser spraying. Secure drip irrigation pipes and covers. Monitor crop lodging risk.';
    } else if (tempC > 38) {
      climateStatus = 'HOT';
      climateStatusColor = const Color(0xFFD32F2F);
      climateDetail = 'Extreme temperature ${tempC.round()}°C detected. High evapotranspiration rates. Humidity ${humidity}%.';
      climateAction = 'Irrigate in early morning (5–7 AM) only. Avoid any field work between 11 AM–3 PM. Monitor heat stress on crops.';
    } else {
      climateStatus = 'FAIR';
      climateStatusColor = const Color(0xFFF57C00);
      climateDetail = 'Favourable micro-climate: ${tempC.round()}°C, humidity ${humidity}%, wind ${windMs.toStringAsFixed(1)} m/s. Clear skies forecast next 48 hours.';
      climateAction = 'Optimal window for foliar application tomorrow 6–10 AM before temperatures rise. Low wind drift risk.';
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
        'title': 'Irrigation Status',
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
        'title': 'Pest Status',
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
          detail = 'Soil nutrients are abundant — N: ${soilN.toStringAsFixed(1)} kg/ha, '
              'P: ${soilP.toStringAsFixed(1)} kg/ha, K: ${soilK.toStringAsFixed(1)} kg/ha. '
              'pH ${ph.toStringAsFixed(1)} is ${ph >= 6.0 && ph <= 7.5 ? "optimal" : "out of range"}. '
              'OC: ${oc.toStringAsFixed(2)}%.';
          action = 'Nutrients are at healthy levels. Maintain with standard schedule. '
              'Monitor pH and avoid over-fertilisation.';
        } else if (progress > 0.40) {
          status = 'READY'; statusColor = const Color(0xFF2E7D32);
          detail = 'Moderate nutrient levels — N: ${soilN.toStringAsFixed(1)} kg/ha, '
              'P: ${soilP.toStringAsFixed(1)} kg/ha, K: ${soilK.toStringAsFixed(1)} kg/ha. '
              'pH ${ph.toStringAsFixed(1)}. OC: ${oc.toStringAsFixed(2)}%.';
          action = 'Consider Nitrogen top-dressing (Urea 46%) within 7 days. '
              'Potassium supplement recommended if K < 80 kg/ha.';
        } else {
          status = 'LOW'; statusColor = const Color(0xFFF57F17);
          detail = 'Low nutrient levels detected — N: ${soilN.toStringAsFixed(1)} kg/ha, '
              'P: ${soilP.toStringAsFixed(1)} kg/ha, K: ${soilK.toStringAsFixed(1)} kg/ha. '
              'Immediate intervention required. pH ${ph.toStringAsFixed(1)}.';
          action = 'Apply NPK fertiliser immediately (20:20:20). '
              'Schedule soil amendment for pH correction if outside 6.0–7.5 range.';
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
          'title': 'Nutrients Uptake Status',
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
        'title': 'Farm Weather Status',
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
      pageBuilder: (_, __, ___) => _FieldDetailScreen(
        insight:             insight,
        weather:             _weather,
        soilData:            widget.soilData,
        waterData:           _waterData,
        pestData:            _pestData,
        npkData:             _npkData,
        analysisData:        _analysisData,
        plotName:            widget.plotName ?? '',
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
    final recs     = _buildRecommendations();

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
              expandedHeight: 100,
              backgroundColor: AppColors.primary,
              elevation: 0,
              automaticallyImplyLeading: false,
              flexibleSpace: FlexibleSpaceBar(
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
                      SizedBox(width: 14),
                      Expanded(child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(AppStrings.of(context).farmInsights, style: TextStyle(
                              fontSize: 22, fontWeight: FontWeight.w900,
                              color: Colors.white, height: 1.1)),
                          Text(AppStrings.of(context).aiPoweredIntel,
                              style: TextStyle(fontSize: 11,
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
                      ).also(() {}),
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

                // ── Field Analysis Grid ──────────────────────────────────
                _buildSectionHeader(0, 'Field Analysis', 'Tap for deep dive'),
                const SizedBox(height: 10),
                GridView.builder(
                  shrinkWrap: true,
                  physics: const NeverScrollableScrollPhysics(),
                  gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                    crossAxisCount: 2, crossAxisSpacing: 8,
                    mainAxisSpacing: 8, childAspectRatio: 1.65,
                  ),
                  itemCount: insights.length,
                  itemBuilder: (_, i) => _FieldAnalysisCard(
                    data: insights[i],
                    onTap: () => _openDetailScreen(context, insights[i]),
                  ),
                ),

                const SizedBox(height: 24),

                // ── AI Recommendations → opens AI Recommendation Centre ──
                _buildSectionHeader(1, 'AI Recommendations', 'Prioritised actions'),
                const SizedBox(height: 10),

                // Show preview tiles
                ...recs.asMap().entries.map((e) =>
                    _buildRecommendationTile(e.value, e.key + 2)),

                const SizedBox(height: 24),

                // ── Soil summary ─────────────────────────────────────────
                _buildSectionHeader(4, 'Soil Summary', '', key: _soilSummaryKey),
                const SizedBox(height: 10),
                _buildSoilTrendsGraph(),

                const SizedBox(height: 28),

                // ── Market & Storage ─────────────────────────────────────
                _buildSectionHeader(5, 'Market & Storage', 'Nearby facilities'),
                const SizedBox(height: 10),
                _buildMarketStorageEntry(),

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
            SizedBox(width: 12),
            Expanded(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(AppStrings.of(context).findNearbyStorage,
                  style: TextStyle(fontSize: 16,
                      fontWeight: FontWeight.w900, color: Colors.white)),
              Text('Warehouses, cold storage & mandis near your field',
                  style: TextStyle(fontSize: 11,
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
                Text(AppStrings.of(context).search, style: TextStyle(fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: Colors.white)),
                SizedBox(width: 4),
                Icon(Icons.arrow_forward_rounded,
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
                Text(icons[i], style: const TextStyle(fontSize: 11)),
                const SizedBox(width: 4),
                Text(cats[i], style: const TextStyle(
                    fontSize: 9.5, fontWeight: FontWeight.w700,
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
              child: Text(sub, style: const TextStyle(fontSize: 9,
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
                    fontSize: 13, fontWeight: FontWeight.w800,
                    color: AppColors.textDark)),
                const SizedBox(height: 3),
                Text(rec['text'] as String, style: const TextStyle(
                    fontSize: 11, fontWeight: FontWeight.w500,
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
                      style: TextStyle(fontSize: 8, fontWeight: FontWeight.w900,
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
                style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Color(0xFF555555))),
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
            SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(AppStrings.of(context).soilMoistureLevels,
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: Color(0xFF1A237E))),
              Row(children: [
                Text(AppStrings.of(context).optimal,
                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: Color(0xFF888888))),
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
                        SizedBox(width: 4),
                        Text(AppStrings.of(context).live, style: TextStyle(fontSize: 8,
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
                    child: Text('Now ${latest.toStringAsFixed(2)}%',
                        style: TextStyle(fontSize: 8, fontWeight: FontWeight.w900,
                            color: statusColor, letterSpacing: 0.2)),
                  ),
                ],
              ]),
            ])),
            // GOOD/LOW/HIGH badge
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              decoration: BoxDecoration(
                color: statusColor.withOpacity(0.10),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: statusColor.withOpacity(0.30))),
              child: Text(statusLabel, style: TextStyle(fontSize: 10,
                  fontWeight: FontWeight.w900, color: statusColor, letterSpacing: 0.5)),
            ),
          ]),
        ),

        // ── Range pills: 7D / 14D / 30D ──────────────────────────────────
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 10, 16, 0),
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
            // Legend
            Wrap(spacing: 12, children: [
              _moistureLegend('Low <40%',    const Color(0xFFEF5350)),
              _moistureLegend('Good 40–80%', const Color(0xFF1565C0)),
              _moistureLegend('High >80%',   const Color(0xFF0288D1)),
              if (hasRain) _moistureLegend('Rain', const Color(0xFF7B1FA2)),
            ]),
            const SizedBox.shrink(),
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
          const stemFrac      = 0.55;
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
                  final groundY = fixedDotY - topPad; // relative to chart top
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
                                const TextStyle(color: Colors.white, fontWeight: FontWeight.w900, fontSize: 12),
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
                                    fontSize: 9, fontWeight: FontWeight.w600, color: Color(0xFF999999))));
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
                                    fontSize: 9, fontWeight: FontWeight.w700, color: Color(0xFF666666))));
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
                                style: const TextStyle(fontSize: 7.5, fontWeight: FontWeight.w700,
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
                              // Draw-in: only show spots up to progress point
                              final progress = _chartDrawAnim.value;
                              final visible  = (progress * n).floor();
                              if (i > visible) return FlSpot(i.toDouble(), moistureData[visible.clamp(0, n-1)]);
                              return FlSpot(i.toDouble(), moistureData[i]);
                            }),
                            isCurved: true,
                            curveSmoothness: 0.35,
                            color: const Color(0xFF1565C0),
                            barWidth: 2.5,
                            shadow: const Shadow(color: Color(0x331565C0), blurRadius: 6, offset: Offset(0, 3)),
                            belowBarData: BarAreaData(show: false), // handled by ripple
                            dotData: FlDotData(
                              show: true,
                              getDotPainter: (spot, _, __, i) {
                                final touched = _touchedIndex == i;
                                final v = spot.y;
                                final dotColor = v < 40
                                    ? const Color(0xFFEF5350)
                                    : v > 80
                                        ? const Color(0xFF0288D1)
                                        : const Color(0xFF1565C0);
                                return FlDotCirclePainter(
                                  radius: touched ? 7.0 : 4.0,
                                  color: touched ? dotColor : Colors.white,
                                  strokeWidth: 2.5,
                                  strokeColor: dotColor,
                                );
                              },
                            ),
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

              // ── Plants — 7 plants, size + tint by moisture ───────────
              ...List.generate(n, (i) {
                final cx   = dotX[i];
                final val  = moistureData[i];
                final norm = ((val - minY) / (maxY - minY + 0.001)).clamp(0.0, 1.0);
                final pH   = (52.0 + norm * 36.0).clamp(52.0, 88.0);
                final plantTop = fixedDotY - pH * stemFrac;
                final colW = n > 1 ? plotW / (n - 1) : plotW;
                final pW   = (colW * 0.82).clamp(24.0, 58.0);

                final Color tint;
                final double opacity;
                if (val < 40) {
                  tint = const Color(0xFFFF8F00); opacity = 0.60;
                } else if (val > 80) {
                  tint = const Color(0xFF29B6F6); opacity = 0.88;
                } else {
                  tint = Colors.white; opacity = (0.55 + norm.clamp(0.0, 1.0) * 0.35).clamp(0.0, 1.0);
                }

                final delta  = i > 0 ? val - moistureData[i - 1] : 0.0;
                final isUp   = delta >  0.3;
                final isDown = delta < -0.3;
                final arrowColor = isUp ? const Color(0xFF1565C0) : const Color(0xFFEF5350);

                return Stack(clipBehavior: Clip.none, children: [
                  // Plant
                  Positioned(
                    left: cx - pW * 0.5, top: plantTop, width: pW, height: pH,
                    child: Opacity(
                      opacity: opacity.clamp(0.0, 1.0),
                      child: Image.asset('assets/images/plant_root_new.png', fit: BoxFit.fill)),
                  ),
                  // Moisture % below roots
                  Positioned(
                    left: cx - 16, top: fixedDotY + pH * rootFrac + 1, width: 32,
                    child: Text('${val.toStringAsFixed(0)}%',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 7, fontWeight: FontWeight.w900,
                          color: val < 40
                              ? const Color(0xFFEF5350)
                              : val > 80 ? const Color(0xFF0288D1) : const Color(0xFF1565C0)))),
                  // Delta arrow
                  if ((isUp || isDown) && i > 0) ...[
                    Positioned(left: cx - 9, top: plantTop - 18,
                      child: Icon(isUp ? Icons.arrow_upward_rounded : Icons.arrow_downward_rounded,
                          color: arrowColor, size: 12)),
                    Positioned(left: cx - 14, top: plantTop - 28, width: 28,
                      child: Text('${delta > 0 ? '+' : ''}${delta.toStringAsFixed(1)}',
                        textAlign: TextAlign.center,
                        style: TextStyle(fontSize: 7, fontWeight: FontWeight.w900, color: arrowColor))),
                  ],
                ]);
              }),

            ]),
          );
        }),

        // ── Footer ────────────────────────────────────────────────────────
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 6, 16, 0),
          child: Row(children: [
            Text(footerSource, style: TextStyle(fontSize: 9, color: Colors.grey.shade500)),
            const Spacer(),
            Text('Avg: ${avg.toStringAsFixed(1)}%',
                style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w800, color: Color(0xFF2E7D32))),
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
                        style: const TextStyle(fontSize: 8.5, fontWeight: FontWeight.w700,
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
          style: TextStyle(fontSize: 9, fontWeight: FontWeight.w700, color: color.withOpacity(0.85))),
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
                    style: TextStyle(fontSize: 9, fontWeight: FontWeight.w900,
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
                      style: const TextStyle(fontSize: 13,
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
                      style: const TextStyle(fontSize: 13,
                          fontWeight: FontWeight.w600,
                          color: AppColors.textDark, height: 1.55)),
                ),
                SizedBox(height: 18),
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
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
                ),
              ),
            ],
          )),
        ]),
      ),
    );
  }

  Widget _sectionTitle(String text, Color color) => Row(children: [
    Text(text, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900,
        color: color)),
  ]);
}

// ── Moisture Zone Painter (kept for compatibility) ────────────────────────
class _MoistureZonePainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {}
  @override
  bool shouldRepaint(_) => false;
}

// ═══════════════════════════════════════════════════════════════════════════
//  FIELD ANALYSIS CARD
// ═══════════════════════════════════════════════════════════════════════════
class _FieldAnalysisCard extends StatefulWidget {
  final Map<String, dynamic> data;
  final VoidCallback onTap;
  const _FieldAnalysisCard({required this.data, required this.onTap});
  @override State<_FieldAnalysisCard> createState() => _FieldAnalysisCardState();
}

class _FieldAnalysisCardState extends State<_FieldAnalysisCard>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _scale;
  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(vsync: this,
        duration: const Duration(milliseconds: 150));
    _scale = Tween<double>(begin: 1.0, end: 0.96)
        .animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut));
  }
  @override void dispose() { _ctrl.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    final d = widget.data;
    final color      = d['color']       as Color;
    final gradColors = d['gradColors']  as List<Color>;
    final progress   = (d['progress']   as double).clamp(0.0, 1.0);
    final loading    = d['loading']     as bool;

    return ScaleTransition(
      scale: _scale,
      child: GestureDetector(
        onTapDown: (_) => _ctrl.forward(),
        onTapUp: (_) { _ctrl.reverse(); widget.onTap(); },
        onTapCancel: () => _ctrl.reverse(),
        child: Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: Colors.transparent,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min, children: [
            Row(children: [
              Container(
                width: 32, height: 32,
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: gradColors,
                      begin: Alignment.topLeft, end: Alignment.bottomRight),
                  borderRadius: BorderRadius.circular(9),
                ),
                child: Center(child: Text(d['icon'] as String,
                    style: const TextStyle(fontSize: 16))),
              ),
              const Spacer(),
              if (loading)
                SizedBox(width: 14, height: 14,
                    child: CircularProgressIndicator(strokeWidth: 2, color: color))
              else
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(
                    color: (d['statusColor'] as Color).withOpacity(0.12),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(d['status'] as String,
                      style: TextStyle(fontSize: 8, fontWeight: FontWeight.w900,
                          color: d['statusColor'] as Color, letterSpacing: 0.5)),
                ),
            ]),
            const SizedBox(height: 6),
            Text(d['label'] as String, style: const TextStyle(fontSize: 9,
                fontWeight: FontWeight.w700, color: AppColors.textLight,
                letterSpacing: 0.5)),
            const SizedBox(height: 2),
            Text(d['title'] as String, style: const TextStyle(fontSize: 11,
                fontWeight: FontWeight.w900, color: AppColors.textDark, height: 1.2),
                maxLines: 2, overflow: TextOverflow.ellipsis),
            const Spacer(),
            Row(children: [
              Expanded(child: ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: loading ? null : progress,
                  minHeight: 4,
                  backgroundColor: color.withOpacity(0.12),
                  valueColor: AlwaysStoppedAnimation<Color>(color),
                ),
              )),
              const SizedBox(width: 6),
              const Icon(Icons.chevron_right, size: 14, color: AppColors.textLight),
            ]),
          ]),
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  FIELD DETAIL SCREEN  — Live data for each analysis type
// ═══════════════════════════════════════════════════════════════════════════
class _FieldDetailScreen extends StatefulWidget {
  final Map<String, dynamic> insight;
  final WeatherData?         weather;
  final SoilData             soilData;
  final PlotLayerResponse?   waterData;
  final PlotLayerResponse?   pestData;
  final SoilNpkResult?       npkData;
  final SoilAnalysisResult?  analysisData;
  final String               plotName;
  final List<ActionableAlert>  actionableAlerts;
  final WaterRemainResult?   waterRemain;
  final bool                 waterRemainLoading;
  final String?              waterRemainError;

  const _FieldDetailScreen({
    required this.insight,
    required this.weather,
    required this.soilData,
    this.waterData,
    this.pestData,
    this.npkData,
    this.analysisData,
    this.plotName = '',
    this.actionableAlerts = const [],
    this.waterRemain,
    this.waterRemainLoading = false,
    this.waterRemainError,
  });

  @override
  State<_FieldDetailScreen> createState() => _FieldDetailScreenState();
}

class _FieldDetailScreenState extends State<_FieldDetailScreen>
    with SingleTickerProviderStateMixin {
  int _selectedWaterDay = 0; // for WaterBalanceCard day selection in detail

  Widget _pestDetailRichText(Map<String, dynamic> ins, Color accent) {
    final detail = (ins['detail'] as String?) ?? '';
    final riskPct = ins['riskPct'] as int?;
    final heatC = ins['heatC'] as int?;

    final base = const TextStyle(
      fontSize: 13,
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

    TextSpan _takeUntil(String needle, TextStyle styleForNeedle) {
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
      final t = _takeUntil(needle, hi);
      final kids = t.children?.whereType<TextSpan>().toList() ?? const <TextSpan>[];
      if (kids.isNotEmpty) spans.addAll(kids);
    }

    // Highlight heat index temperature if present
    if (heatC != null) {
      final needle = '${heatC}°C';
      final t = _takeUntil(needle, hi);
      final kids = t.children?.whereType<TextSpan>().toList() ?? const <TextSpan>[];
      if (kids.isNotEmpty) spans.addAll(kids);
    }

    // Highlight pests keywords if present
    for (final pest in ['Aphids', 'Whitefly']) {
      final t = _takeUntil(pest, pestHi);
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
          if (v is num) spots.add(FlSpot(i.toDouble(), (v as num).toDouble()));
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
            'delta': '${(ps['deficient_pixel_count'] as num?)?.toInt() ?? 0} px 🔴',
          },
          {
            'date': 'Low',
            'val':  '${(ps['less_pixel_percentage'] as num?)?.toStringAsFixed(1) ?? '0'}%',
            'delta': '${(ps['less_pixel_count'] as num?)?.toInt() ?? 0} px 🟡',
          },
          {
            'date': 'Adequate',
            'val':  '${(ps['adequat_pixel_percentage'] as num?)?.toStringAsFixed(1) ?? '0'}%',
            'delta': '${(ps['adequat_pixel_count'] as num?)?.toInt() ?? 0} px 🟢',
          },
          {
            'date': 'Excellent',
            'val':  '${(ps['excellent_pixel_percentage'] as num?)?.toStringAsFixed(1) ?? '0'}%',
            'delta': '${(ps['excellent_pixel_count'] as num?)?.toInt() ?? 0} px 💧',
          },
          {
            'date': 'Excess',
            'val':  '${(ps['excess_pixel_percentage'] as num?)?.toStringAsFixed(1) ?? '0'}%',
            'delta': '${(ps['excess_pixel_count'] as num?)?.toInt() ?? 0} px 🔵',
          },
          {
            'date': 'Analysis',
            'val':  '$totalPx px',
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

  // ── Weather 7-day using live data ─────────────────────────────────────
  List<FlSpot> _buildWeatherTrend() {
    // Only current temperature is available — no 7-day forecast API connected.
    final w = widget.weather;
    if (w == null) return [];
    // Show single point — current reading only
    return [FlSpot(3, w.tempC)]; // single dot at midpoint
  }

  List<Map<String, String>> _buildWeatherHistory() {
    // No historical weather API connected — only current conditions available.
    final w = widget.weather;
    if (w == null) return [];
    return [
      {'date': 'Now',      'val': '${w.tempC.round()}°C',              'delta': '${w.humidity}% RH'},
      {'date': 'Wind',     'val': '${w.windSpeedMs.toStringAsFixed(1)} m/s', 'delta': w.description},
      {'date': 'Cloud',    'val': '${w.cloudCoverPct.round()}%',        'delta': 'Cover'},
      {'date': 'Rain 1h',  'val': w.rainMmLastHour != null ? '${w.rainMmLastHour!.toStringAsFixed(1)}mm' : '0mm', 'delta': 'Precipitation'},
      {'date': 'Feels',    'val': '${w.feelsLikeC.round()}°C',          'delta': 'Feels like'},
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
                    style: TextStyle(fontSize: 10, fontWeight: FontWeight.w900,
                        color: Colors.white.withOpacity(0.65), letterSpacing: 1.2)),
                const Spacer(),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                  decoration: BoxDecoration(color: Colors.white.withOpacity(0.18),
                      borderRadius: BorderRadius.circular(8)),
                  child: Text(ins['status'] as String,
                      style: const TextStyle(fontSize: 9, fontWeight: FontWeight.w900,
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
                    style: TextStyle(fontSize: 11,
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

              // Field Analysis card
              _sectionCard(
                header: _cardHeader(Icons.info_outline, 'FIELD ANALYSIS', gradColors),
                child: apiType == 'pest'
                    ? _pestDetailRichText(ins, color)
                    : Text(ins['detail'] as String,
                        style: const TextStyle(
                          fontSize: 13,
                          fontWeight: FontWeight.w500,
                          color: AppColors.textDark,
                          height: 1.6,
                        )),
              ),
              const SizedBox(height: 14),

              // ── For water: show WaterBalance card ──────────────────
              if (apiType == 'water') ...[ 
                _sectionCard(
                  header: _cardHeader(Icons.water_drop_outlined, 'WATER BALANCE', gradColors),
                  child: _WaterBalanceCard(
                    result:      widget.waterRemain,
                    loading:     widget.waterRemainLoading,
                    error:       widget.waterRemainError,
                    selectedDay: _selectedWaterDay,
                    onDayTap:    (i) => setState(() => _selectedWaterDay = i),
                  ),
                ),
                const SizedBox(height: 14),
              ],

              // ── For pest: show alerts instead of chart ──────────────
              if (apiType == 'pest') ...[
                _sectionCard(
                  header: _cardHeader(Icons.warning_amber_rounded, 'PEST ALERTS', gradColors),
                  child: Builder(builder: (ctx) {
                    final pestAlerts = widget.actionableAlerts
                        .where((a) => a.type == 'pest')
                        .toList();
                    if (pestAlerts.isEmpty) {
                      return Container(
                        padding: const EdgeInsets.symmetric(vertical: 14),
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.check_circle_outline,
                              color: const Color(0xFF2E7D32), size: 28),
                          SizedBox(height: 8),
                          Text(AppStrings.of(context).noPestAlerts,
                              style: TextStyle(fontSize: 13,
                                  fontWeight: FontWeight.w700,
                                  color: Color(0xFF2E7D32))),
                          const SizedBox(height: 4),
                          Text('Field is currently within safe pest thresholds',
                              textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 11,
                                  color: Colors.grey.shade500)),
                        ]),
                      );
                    }
                    return Column(
                      children: pestAlerts.map((alert) => Container(
                        margin: const EdgeInsets.only(bottom: 10),
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: alert.severity == 'high'
                              ? const Color(0xFFFFEBEE)
                              : alert.severity == 'medium'
                                  ? const Color(0xFFFFF8E1)
                                  : const Color(0xFFF1F8E9),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: alert.severity == 'high'
                                ? const Color(0xFFEF9A9A)
                                : alert.severity == 'medium'
                                    ? const Color(0xFFFFCC02)
                                    : const Color(0xFFA5D6A7),
                            width: 1,
                          ),
                        ),
                        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                          Container(
                            width: 32, height: 32,
                            decoration: BoxDecoration(
                              color: alert.severity == 'high'
                                  ? const Color(0xFFD32F2F).withOpacity(0.12)
                                  : alert.severity == 'medium'
                                      ? const Color(0xFFF57F17).withOpacity(0.12)
                                      : const Color(0xFF2E7D32).withOpacity(0.12),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Center(child: Text('🐛',
                                style: const TextStyle(fontSize: 16))),
                          ),
                          const SizedBox(width: 10),
                          Expanded(child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(children: [
                                Expanded(child: Text(alert.title,
                                    style: TextStyle(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w900,
                                        color: alert.severity == 'high'
                                            ? const Color(0xFFD32F2F)
                                            : alert.severity == 'medium'
                                                ? const Color(0xFFF57F17)
                                                : const Color(0xFF2E7D32)))),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 7, vertical: 2),
                                  decoration: BoxDecoration(
                                    color: alert.severity == 'high'
                                        ? const Color(0xFFD32F2F)
                                        : alert.severity == 'medium'
                                            ? const Color(0xFFF57F17)
                                            : const Color(0xFF2E7D32),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    alert.severity.toUpperCase(),
                                    style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: 9,
                                        fontWeight: FontWeight.w900,
                                        letterSpacing: 0.5),
                                  ),
                                ),
                              ]),
                              const SizedBox(height: 5),
                              Text(alert.message,
                                  style: TextStyle(
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w500,
                                      color: Colors.grey.shade700,
                                      height: 1.45)),
                              const SizedBox(height: 5),
                              Row(children: [
                                Icon(Icons.access_time_rounded,
                                    size: 11, color: Colors.grey.shade400),
                                const SizedBox(width: 3),
                                Text(alert.timeAgo,
                                    style: TextStyle(
                                        fontSize: 10,
                                        color: Colors.grey.shade400,
                                        fontWeight: FontWeight.w600)),
                              ]),
                            ],
                          )),
                        ]),
                      )).toList(),
                    );
                  }),
                ),
              ],

              // 7-Day Trend chart (not shown for pest)
              if (apiType != 'pest') ...[
              _sectionCard(
                header: Text(
                  apiType == 'nutrient'
                      ? 'N-P-K Trend (3 months)'
                      : apiType == 'water'
                          ? 'Field Moisture Distribution'
                          : '7-Day Trend',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: color)),
                child: apiType == 'water'
                  ? _buildMoistureDistributionChart(widget.waterData, color)
                  : !hasChartData
                  ? Container(
                      height: 80,
                      alignment: Alignment.center,
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.info_outline, color: color.withOpacity(0.4), size: 22),
                        const SizedBox(height: 6),
                        Text('Trend data not available from API',
                            style: TextStyle(fontSize: 12, color: color.withOpacity(0.55),
                                fontWeight: FontWeight.w600)),
                        const SizedBox(height: 2),
                        Text('Only current snapshot data is available',
                            style: TextStyle(fontSize: 10, color: Colors.grey.shade400)),
                      ]),
                    )
                  : SizedBox(
                  height: 130,
                  child: LineChart(LineChartData(
                    gridData: FlGridData(show: true, drawVerticalLine: false,
                        getDrawingHorizontalLine: (_) =>
                            const FlLine(color: Color(0xFFF0F0F0), strokeWidth: 1)),
                    titlesData: const FlTitlesData(
                      bottomTitles: AxisTitles(sideTitles: SideTitles(showTitles: false)),
                      leftTitles:   AxisTitles(sideTitles: SideTitles(showTitles: false)),
                      topTitles:    AxisTitles(sideTitles: SideTitles(showTitles: false)),
                      rightTitles:  AxisTitles(sideTitles: SideTitles(showTitles: false)),
                    ),
                    borderData: FlBorderData(show: false),
                    lineBarsData: apiType == 'nutrient'
                        ? [
                            LineChartBarData(
                              spots: nSpots,
                              isCurved: true,
                              curveSmoothness: 0.45,
                              color: const Color(0xFF2E7D32), // N
                              barWidth: 2.5,
                              belowBarData: BarAreaData(
                                show: true,
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    const Color(0xFF2E7D32).withOpacity(0.20),
                                    const Color(0xFF2E7D32).withOpacity(0.0),
                                  ],
                                ),
                              ),
                              dotData: FlDotData(
                                show: true,
                                getDotPainter: (_, __, ___, ____) =>
                                    FlDotCirclePainter(
                                  radius: 3.5,
                                  color: const Color(0xFF2E7D32),
                                  strokeWidth: 2,
                                  strokeColor: Colors.white,
                                ),
                              ),
                            ),
                            LineChartBarData(
                              spots: pSpots,
                              isCurved: true,
                              curveSmoothness: 0.45,
                              color: const Color(0xFF1565C0), // P
                              barWidth: 2.5,
                              belowBarData: BarAreaData(
                                show: true,
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    const Color(0xFF1565C0).withOpacity(0.20),
                                    const Color(0xFF1565C0).withOpacity(0.0),
                                  ],
                                ),
                              ),
                              dotData: FlDotData(
                                show: true,
                                getDotPainter: (_, __, ___, ____) =>
                                    FlDotCirclePainter(
                                  radius: 3.5,
                                  color: const Color(0xFF1565C0),
                                  strokeWidth: 2,
                                  strokeColor: Colors.white,
                                ),
                              ),
                            ),
                            LineChartBarData(
                              spots: kSpots,
                              isCurved: true,
                              curveSmoothness: 0.45,
                              color: const Color(0xFFF59E0B), // K
                              barWidth: 2.5,
                              belowBarData: BarAreaData(
                                show: true,
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    const Color(0xFFF59E0B).withOpacity(0.20),
                                    const Color(0xFFF59E0B).withOpacity(0.0),
                                  ],
                                ),
                              ),
                              dotData: FlDotData(
                                show: true,
                                getDotPainter: (_, __, ___, ____) =>
                                    FlDotCirclePainter(
                                  radius: 3.5,
                                  color: const Color(0xFFF59E0B),
                                  strokeWidth: 2,
                                  strokeColor: Colors.white,
                                ),
                              ),
                            ),
                          ]
                        : [
                            LineChartBarData(
                              spots: trendSpots,
                              isCurved: true,
                              curveSmoothness: 0.45,
                              color: color,
                              barWidth: 2.5,
                              belowBarData: BarAreaData(
                                show: true,
                                gradient: LinearGradient(
                                  begin: Alignment.topCenter,
                                  end: Alignment.bottomCenter,
                                  colors: [
                                    color.withOpacity(0.20),
                                    color.withOpacity(0.0)
                                  ],
                                ),
                              ),
                              dotData: FlDotData(
                                show: true,
                                getDotPainter: (_, __, ___, ____) =>
                                    FlDotCirclePainter(
                                  radius: 3.5,
                                  color: color,
                                  strokeWidth: 2,
                                  strokeColor: Colors.white,
                                ),
                              ),
                            ),
                          ],
                  )),
                ),
              ),
              ], // end if apiType != 'pest'
              const SizedBox(height: 14),

              // AI Action Plan
              Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [gradColors[0].withOpacity(0.08), gradColors[1].withOpacity(0.05)],
                    begin: Alignment.topLeft, end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(18),
                  border: Border.all(color: color.withOpacity(0.20)),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  _cardHeader(Icons.auto_awesome, 'AI ACTION PLAN', gradColors),
                  const SizedBox(height: 12),
                  Text(ins['action'] as String,
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600,
                          color: AppColors.textDark, height: 1.55)),
                ]),
              ),
              const SizedBox(height: 14),

              // Historical Data
              _sectionCard(
                header: Text(
                  apiType == 'water' ? 'Pixel Zone Breakdown' : 'Historical Data',
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: color)),
                child: histRows.isEmpty
                  ? Container(
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      child: Column(mainAxisSize: MainAxisSize.min, children: [
                        Icon(Icons.history_toggle_off, color: color.withOpacity(0.4), size: 22),
                        const SizedBox(height: 6),
                        Text('Historical data not available',
                            style: TextStyle(fontSize: 12, color: color.withOpacity(0.55),
                                fontWeight: FontWeight.w600)),
                        Text('API does not provide historical records for this metric',
                            textAlign: TextAlign.center,
                            style: TextStyle(fontSize: 10, color: Colors.grey.shade400)),
                      ]),
                    )
                  : Column(children: histRows.map((row) => Padding(
                  padding: const EdgeInsets.symmetric(vertical: 5),
                  child: Row(children: [
                    Text(row['date']!, style: const TextStyle(fontSize: 11,
                        fontWeight: FontWeight.w700, color: AppColors.textLight)),
                    const Spacer(),
                    Text(row['val']!, style: const TextStyle(fontSize: 12,
                        fontWeight: FontWeight.w900, color: AppColors.textDark)),
                    const SizedBox(width: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      decoration: BoxDecoration(
                        color: (row['delta']!.startsWith('+') || !row['delta']!.contains('%'))
                            ? const Color(0xFFE8F5E9) : const Color(0xFFFFEBEE),
                        borderRadius: BorderRadius.circular(6),
                      ),
                      child: Text(row['delta']!, style: TextStyle(
                          fontSize: 9, fontWeight: FontWeight.w900,
                          color: (row['delta']!.startsWith('+') || !row['delta']!.contains('%'))
                              ? const Color(0xFF2E7D32) : const Color(0xFFD32F2F))),
                    ),
                  ]),
                )).toList()),
              ),
              SizedBox(height: 14),

              // Apply button
              SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                  onPressed: () => Navigator.of(context).pop(),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: color,
                    foregroundColor: Colors.white,
                    elevation: 0,
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(16)),
                    padding: const EdgeInsets.symmetric(vertical: 14),
                  ),
                  child: Text(AppStrings.of(context).applyRecommendation,
                      style: TextStyle(fontWeight: FontWeight.w900, fontSize: 14)),
                ),
              ),
            ]),
          )),
        ]),
      ),
    );
  }

  Widget _buildMoistureDistributionChart(PlotLayerResponse? waterData, Color color) {
    final ps = waterData?.pixelSummary;
    if (ps == null) {
      return Container(
        height: 80,
        alignment: Alignment.center,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.water_drop_outlined, color: color.withOpacity(0.4), size: 22),
          const SizedBox(height: 6),
          Text('Moisture distribution data not yet available',
              style: TextStyle(fontSize: 12, color: color.withOpacity(0.55),
                  fontWeight: FontWeight.w600)),
          Text('API data will appear once field analysis completes',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 10, color: Colors.grey.shade400)),
        ]),
      );
    }

    final categories = [
      {'label': 'Deficient', 'key': 'deficient_pixel_percentage', 'color': const Color(0xFFEF5350)},
      {'label': 'Low',       'key': 'less_pixel_percentage',       'color': const Color(0xFFFF9800)},
      {'label': 'Adequate',  'key': 'adequat_pixel_percentage',    'color': const Color(0xFF66BB6A)},
      {'label': 'Excellent', 'key': 'excellent_pixel_percentage',  'color': const Color(0xFF42A5F5)},
      {'label': 'Excess',    'key': 'excess_pixel_percentage',     'color': const Color(0xFF7E57C2)},
    ];

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // Bar chart
        SizedBox(
          height: 120,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisAlignment: MainAxisAlignment.spaceEvenly,
            children: categories.map((cat) {
              final pct = (ps[cat['key'] as String] as num?)?.toDouble() ?? 0.0;
              final barH = pct < 0.5 ? 4.0 : (pct / 100 * 100).clamp(4.0, 100.0);
              final col  = cat['color'] as Color;
              return Column(
                mainAxisAlignment: MainAxisAlignment.end,
                children: [
                  Text('${pct.toStringAsFixed(1)}%',
                      style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800,
                          color: col)),
                  const SizedBox(height: 3),
                  AnimatedContainer(
                    duration: const Duration(milliseconds: 600),
                    curve: Curves.easeOutCubic,
                    width: 32,
                    height: barH,
                    decoration: BoxDecoration(
                      color: col,
                      borderRadius: const BorderRadius.vertical(top: Radius.circular(6)),
                      boxShadow: [BoxShadow(color: col.withOpacity(0.3), blurRadius: 4, offset: const Offset(0,2))],
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(cat['label'] as String,
                      style: const TextStyle(fontSize: 8, fontWeight: FontWeight.w600,
                          color: Colors.black54)),
                ],
              );
            }).toList(),
          ),
        ),
        const SizedBox(height: 8),
        // Total pixel count + analysis date
        Row(children: [
          Icon(Icons.grid_on_rounded, size: 12, color: color.withOpacity(0.6)),
          const SizedBox(width: 4),
          Text('Total: ${(ps['total_pixel_count'] as num?)?.toInt() ?? 0} px',
              style: TextStyle(fontSize: 10, color: color, fontWeight: FontWeight.w700)),
          const Spacer(),
          Text(
            '${ps['analysis_start_date'] ?? ''} → ${ps['analysis_end_date'] ?? ''}',
            style: const TextStyle(fontSize: 9, color: Colors.black38),
          ),
        ]),
      ],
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
        Text(label, style: const TextStyle(fontSize: 10,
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

class _WaterBalanceCard extends StatelessWidget {
  final WaterRemainResult? result;
  final bool      loading;
  final String?   error;
  final int       selectedDay;
  final void Function(int) onDayTap;

  const _WaterBalanceCard({
    required this.result,
    required this.loading,
    required this.error,
    required this.selectedDay,
    required this.onDayTap,
  });

  static const _blue   = Color(0xFF0277BD);
  static const _red    = Color(0xFFD32F2F);
  static const _green  = Color(0xFF2E7D32);
  static const _amber  = Color(0xFFF57F17);

  Color    _remainColor(double l) => l >= 50000 ? _green : l >= 0 ? _amber : _red;
  String   _remainLabel(double l) => l >= 50000 ? 'Well hydrated' : l >= 0 ? 'Irrigation soon' : 'Irrigation needed';
  IconData _remainIcon(double l)  => l >= 50000 ? Icons.water_drop_rounded : l >= 0 ? Icons.warning_amber_rounded : Icons.crisis_alert_rounded;

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return Container(
        height: 120,
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18),
            boxShadow: [BoxShadow(color: Colors.black12, blurRadius: 8)]),
        child: const Center(child: CircularProgressIndicator(strokeWidth: 2)));
    }
    if (error != null && result == null) {
      return Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18),
            boxShadow: [BoxShadow(color: Colors.black12, blurRadius: 8)]),
        child: Row(children: [
          const Icon(Icons.error_outline, color: _red, size: 22), const SizedBox(width: 10),
          Expanded(child: Text('Water balance unavailable', style: const TextStyle(color: _red, fontSize: 13))),
        ]));
    }
    final r = result!;
    final ts = r.timeSeries;
    if (ts.isEmpty) return const SizedBox.shrink();
    final selIdx = selectedDay.clamp(0, ts.length - 1);
    final selDay = ts[selIdx];
    double maxAbs = 1;
    for (final d in ts) { if (d.waterRemainLiters.abs() > maxAbs) maxAbs = d.waterRemainLiters.abs(); }

    return Container(
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18),
          boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.07), blurRadius: 12, offset: const Offset(0,4))]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

        // Header
        Container(
          padding: const EdgeInsets.fromLTRB(16,14,16,12),
          decoration: const BoxDecoration(
            gradient: LinearGradient(colors: [Color(0xFF01579B), Color(0xFF0277BD)],
                begin: Alignment.topLeft, end: Alignment.bottomRight),
            borderRadius: BorderRadius.vertical(top: Radius.circular(18))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const Icon(Icons.water_rounded, color: Colors.white70, size: 16), const SizedBox(width: 6),
              Text('WATER BALANCE · ${r.cropName.toUpperCase()}',
                  style: const TextStyle(color: Colors.white60, fontSize: 11, fontWeight: FontWeight.w700, letterSpacing: 0.8)),
              const Spacer(),
              if (r.latestNdmi != null) Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(color: Colors.white.withOpacity(0.15), borderRadius: BorderRadius.circular(8)),
                child: Text('NDMI ${r.latestNdmi!.toStringAsFixed(3)}',
                    style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w700))),
            ]),
            const SizedBox(height: 8),
            Row(children: [
              Expanded(child: _SummaryChip(icon: _remainIcon(r.currentWaterRemainLiters), color: _remainColor(r.currentWaterRemainLiters),
                  label: _remainLabel(r.currentWaterRemainLiters), value: '${(r.currentWaterRemainLiters/1000).toStringAsFixed(1)} kL')),
              const SizedBox(width: 8),
              Expanded(child: _SummaryChip(icon: Icons.wb_sunny_outlined, color: const Color(0xFFFFCA28),
                  label: 'ETo loss', value: '${(r.totalEtoLossLiters/1000).toStringAsFixed(0)} kL')),
              const SizedBox(width: 8),
              Expanded(child: _SummaryChip(icon: Icons.crop_square_rounded, color: Colors.white70,
                  label: 'Field area', value: '${(r.areaM2/10000).toStringAsFixed(2)} ha')),
            ]),
          ]),
        ),

        // Day strip
        const SizedBox(height: 12),
        Padding(padding: const EdgeInsets.only(left: 14, bottom: 4),
            child: const Text('Tap a day for hourly detail',
                style: TextStyle(color: Color(0xFF607D8B), fontSize: 11, fontWeight: FontWeight.w600))),
        SizedBox(
          height: 90,
          child: ListView.builder(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.symmetric(horizontal: 10),
            itemCount: ts.length,
            itemBuilder: (ctx, i) {
              final d = ts[i];
              final isSel = i == selIdx;
              final remain = d.waterRemainLiters;
              final frac = (remain/maxAbs).abs().clamp(0.0, 1.0);
              final col = _remainColor(remain);
              return GestureDetector(
                onTap: () => onDayTap(i),
                child: Container(
                  width: 52,
                  margin: const EdgeInsets.symmetric(horizontal: 3),
                  decoration: BoxDecoration(
                    color: isSel ? col.withOpacity(0.15) : Colors.grey.withOpacity(0.05),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(color: isSel ? col : Colors.transparent, width: 1.5)),
                  child: Column(mainAxisAlignment: MainAxisAlignment.end, children: [
                    if (d.hasNdmiImage)
                      Container(width: 6, height: 6, margin: const EdgeInsets.only(bottom: 2),
                          decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFF26C6DA)))
                    else const SizedBox(height: 8),
                    Container(width: 28, height: 36*frac+4,
                        decoration: BoxDecoration(color: col.withOpacity(0.75), borderRadius: BorderRadius.circular(4))),
                    const SizedBox(height: 3),
                    Text(d.shortDate, style: TextStyle(fontSize: 9,
                        color: isSel ? col : Colors.black54, fontWeight: isSel ? FontWeight.w800 : FontWeight.w500)),
                    const SizedBox(height: 4),
                  ]),
                ),
              );
            },
          ),
        ),

        // Selected day detail
        Padding(
          padding: const EdgeInsets.fromLTRB(14,10,14,4),
          child: Row(children: [
            Text(selDay.shortDate, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 13, color: Color(0xFF01579B))),
            const SizedBox(width: 8),
            if (selDay.hasNdmiImage && selDay.ndmi != null) Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(color: const Color(0xFF26C6DA).withOpacity(0.15),
                  borderRadius: BorderRadius.circular(6), border: Border.all(color: const Color(0xFF26C6DA))),
              child: Text('NDMI ${selDay.ndmi!.toStringAsFixed(3)}',
                  style: const TextStyle(color: Color(0xFF0097A7), fontSize: 10, fontWeight: FontWeight.w700))),
            const Spacer(),
            Icon(Icons.water_drop_outlined, size: 14, color: _remainColor(selDay.waterRemainLiters)),
            const SizedBox(width: 4),
            Text('${(selDay.waterRemainLiters/1000).toStringAsFixed(1)} kL remain',
                style: TextStyle(fontSize: 12, color: _remainColor(selDay.waterRemainLiters), fontWeight: FontWeight.w700)),
            const SizedBox(width: 8),
            Text('ETo ${selDay.etoSumMm.toStringAsFixed(1)} mm',
                style: const TextStyle(fontSize: 11, color: Color(0xFF78909C))),
          ]),
        ),
        if (selDay.hourlySteps.isNotEmpty) Padding(
          padding: const EdgeInsets.fromLTRB(14,4,14,0),
          child: _HourlyChart(steps: selDay.hourlySteps)),

        // Legend
        Padding(
          padding: const EdgeInsets.fromLTRB(14,10,14,14),
          child: Row(children: [
            _LegendDot(color: _green, label: '≥50kL ok'), const SizedBox(width: 10),
            _LegendDot(color: _amber, label: '<50kL low'), const SizedBox(width: 10),
            _LegendDot(color: _red,   label: 'Deficit'), const SizedBox(width: 10),
            Container(width: 6, height: 6, decoration: const BoxDecoration(shape: BoxShape.circle, color: Color(0xFF26C6DA))),
            const SizedBox(width: 4),
            const Text('NDMI sat', style: TextStyle(fontSize: 10, color: Color(0xFF78909C))),
          ]),
        ),
      ]),
    );
  }
}

class _SummaryChip extends StatelessWidget {
  final IconData icon; final Color color; final String label, value;
  const _SummaryChip({required this.icon, required this.color, required this.label, required this.value});
  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
    decoration: BoxDecoration(color: Colors.white.withOpacity(0.12), borderRadius: BorderRadius.circular(10)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [Icon(icon, color: color, size: 12), const SizedBox(width: 4),
        Text(label, style: TextStyle(color: Colors.white60, fontSize: 9, fontWeight: FontWeight.w600))]),
      const SizedBox(height: 3),
      Text(value, style: const TextStyle(color: Colors.white, fontSize: 13, fontWeight: FontWeight.w900)),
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
              return Text('${h}h', style: const TextStyle(fontSize: 9, color: Color(0xFF90A4AE))); })),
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
    Text(label, style: const TextStyle(fontSize: 10, color: Color(0xFF78909C))),
  ]);
}
