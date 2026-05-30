import 'package:intl/intl.dart';

import '../constants/app_constants.dart';
import 'plot_layer_api.dart';
import 'soil_param_api.dart';
import 'weather_service.dart';

/// Warms plot APIs for the selected field. FARM STATUS uses exactly these four
/// Railway endpoints (cached until plot or end_date changes):
///   /analyze_Growth?plot_name=…
///   /wateruptake?plot_name=…
///   /SoilMoisture?plot_name=…&end_date=…
///   /pest-detection?plot_name=…&end_date=…
class PlotApiPrefetch {
  PlotApiPrefetch._();

  static String? _cachedSignature;
  static String? _farmStatusSignature;
  static Future<void>? _inflight;
  static Future<void>? _farmStatusInflight;

  static String _today() => DateFormat('yyyy-MM-dd').format(DateTime.now());

  static String farmStatusSignatureFor(String plotName, [String? endDate]) {
    final p = plotName.trim();
    final d = endDate ?? _today();
    return '$p|$d';
  }

  static String signatureFor(FieldModel field) {
    final plot = field.plotNameForAnalysis.trim();
    final today = _today();
    final pDate = field.plantationDate ?? today;
    final lat = field.center[0].toStringAsFixed(5);
    final lng = field.center[1].toStringAsFixed(5);
    return '$plot|$today|$pDate|$lat|$lng';
  }

  static bool isFarmStatusWarmFor(String plotName, [String? endDate]) {
    final d = endDate ?? _today();
    final sig = farmStatusSignatureFor(plotName, d);
    return _farmStatusSignature == sig &&
        PlotLayerApi.hasFarmStatusCache(plotName, d);
  }

  static bool isWarmFor(FieldModel field) =>
      _cachedSignature == signatureFor(field);

  /// Non-blocking: starts the 4 FARM STATUS fetches and returns immediately.
  static void scheduleWarmFarmStatusLayers(
    FieldModel field, {
    bool force = false,
  }) {
    final plotName = field.plotNameForAnalysis.trim();
    if (plotName.isEmpty) return;
    _scheduleFarmStatusForPlot(plotName, _today(), force: force);
  }

  static void scheduleWarmFarmStatusLayersForPlot(
    String plotName, {
    String? endDate,
    bool force = false,
  }) {
    final p = plotName.trim();
    if (p.isEmpty) return;
    _scheduleFarmStatusForPlot(p, endDate ?? _today(), force: force);
  }

  /// Optional await — used only for background refresh, not login UI.
  static Future<void> warmFarmStatusLayers(
    FieldModel field, {
    bool force = false,
  }) {
    scheduleWarmFarmStatusLayers(field, force: force);
    return _farmStatusInflight ?? Future.value();
  }

  static void _scheduleFarmStatusForPlot(
    String plotName,
    String endDate, {
    bool force = false,
  }) {
    final p = plotName.trim();
    final d = endDate;
    if (p.isEmpty) return;

    if (!force && isFarmStatusWarmFor(p, d)) return;
    if (!force && _farmStatusInflight != null) return;

    if (force) {
      PlotLayerApi.clearCache(p);
      if (_farmStatusSignature != null &&
          _farmStatusSignature!.startsWith('$p|')) {
        _farmStatusSignature = null;
      }
    }

    _farmStatusInflight = Future.wait([
      _ignore(PlotLayerApi.fetchGrowth(p)),
      _ignore(PlotLayerApi.fetchWater(p)),
      _ignore(PlotLayerApi.fetchSoil(p, d)),
      _ignore(PlotLayerApi.fetchPest(p, d)),
    ]).then((_) {
      if (PlotLayerApi.hasFarmStatusCache(p, d)) {
        _farmStatusSignature = farmStatusSignatureFor(p, d);
      }
    }).whenComplete(() {
      _farmStatusInflight = null;
    });
  }

  /// Non-blocking: other plot APIs in background.
  static void schedulePrefetchForField(
    FieldModel field, {
    bool force = false,
  }) {
    prefetchForField(field, force: force);
  }

  static Future<void> prefetchForField(
    FieldModel field, {
    bool force = false,
  }) {
    final plotName = field.plotNameForAnalysis.trim();
    if (plotName.isEmpty) return Future.value();

    final sig = signatureFor(field);
    if (!force && isWarmFor(field)) return Future.value();

    if (!force && _inflight != null) return _inflight!;

    _inflight = _run(field, plotName, sig).whenComplete(() {
      _inflight = null;
    });
    return _inflight!;
  }

  static Future<void> _run(
    FieldModel field,
    String plotName,
    String sig,
  ) async {
    final endDate = _today();
    final today = endDate;
    final pDate = field.plantationDate?.trim();
    final plantationForApi =
        (pDate != null && pDate.isNotEmpty) ? pDate : null;
    final lat = field.center[0];
    final lng = field.center[1];

    // FARM STATUS runs on its own — do not block other prefetch work.
    scheduleWarmFarmStatusLayers(field);

    await Future.wait([
      _ignore(SoilMoistureApi.fetch(plotName)),
      _ignore(EtComputeApi.fetch(plotName)),
      _ignore(WaterRemainApi.fetchLiters(plotName: plotName)),
      _ignore(PixelStatusApi.warmPlotGrid(plotName: plotName, endDate: endDate)),
      _ignore(WeatherService.fetchByCoords(lat, lng)),
      _ignore(SoilParamApi.fetchNpk(
        plotName: plotName,
        plantationDate: plantationForApi,
        endDate: today,
      )),
    ]);

    _cachedSignature = sig;
  }

  static void invalidate() {
    _cachedSignature = null;
    _farmStatusSignature = null;
    _inflight = null;
    _farmStatusInflight = null;
    PlotLayerApi.clearCache();
    SoilMoistureApi.clearCache();
    WaterRemainApi.clearCache();
    PixelStatusApi.clearCache();
    EtComputeApi.clearCache();
    WeatherService.clearCache();
    SoilParamApi.clearCache();
  }

  static Future<void> _ignore(Future<dynamic> future) async {
    try {
      await future;
    } catch (_) {}
  }

  static void invalidatePlot(String plotName) {
    final p = plotName.trim();
    _cachedSignature = null;
    if (_farmStatusSignature != null &&
        _farmStatusSignature!.startsWith('$p|')) {
      _farmStatusSignature = null;
    }
    PlotLayerApi.clearCache(p);
    SoilMoistureApi.clearCache(p);
    WaterRemainApi.clearCache(p);
    PixelStatusApi.clearCache(p);
    EtComputeApi.clearCache(p);
    SoilParamApi.clearCache(p);
  }
}
