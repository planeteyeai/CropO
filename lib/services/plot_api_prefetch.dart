import 'package:intl/intl.dart';

import '../constants/app_constants.dart';
import 'plot_layer_api.dart';
import 'soil_param_api.dart';
import 'water_remain_api.dart';
import 'todays_plan_service.dart';
import 'weather_service.dart';

/// Background plot API warming. Runs sequentially to avoid freezing the UI /
/// Railway 502s from parallel GEE cold starts.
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

  /// Starts FARM STATUS APIs in background (non-blocking).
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

  static Future<void> warmFarmStatusLayers(
    FieldModel field, {
    bool force = false,
  }) {
    scheduleWarmFarmStatusLayers(field, force: force);
    return _farmStatusInflight ?? Future.value();
  }

  /// One GEE layer at a time — avoids "app not responding" on login/dashboard.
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

    _farmStatusInflight = _warmFarmStatusSequential(p, d).whenComplete(() {
      _farmStatusInflight = null;
    });
  }

  /// Non-blocking full prefetch (no pixel-status grid — that is tap-only).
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

    if (!isFarmStatusWarmFor(plotName, endDate)) {
      final pending = _farmStatusInflight;
      if (pending != null) {
        await pending;
      } else {
        await _warmFarmStatusSequential(plotName, endDate);
      }
    }

    // Light endpoints only — pixel-status is 60–120s and freezes the app.
    await _ignore(WeatherService.fetchByCoords(lat, lng));
    // Moved to run right after weather (2nd, was 6th) — this specifically
    // feeds the Irrigation card's water balance chart, and Irrigation is
    // one of the first things a farmer taps after opening the app. Being
    // 6th in a strictly sequential chain meant a farmer moving fast
    // could easily beat this prefetch call to the punch, landing on a
    // cold fetch (the full ~30s GEE wait) even though prefetch was
    // technically running — this is the actual data source behind the
    // Water Balance candle chart (_WaterBalanceDetailWidget), a
    // DIFFERENT class from WaterRemainApi below despite the similar
    // name (that one feeds a different, older display).
    await _ignore(WaterBalanceApi.fetch(field));
    await _ignore(SoilMoistureApi.fetch(plotName));
    await _ignore(EtComputeApi.fetch(plotName));
    await _ignore(WaterRemainApi.fetchLiters(plotName: plotName));
    await _ignore(SoilParamApi.fetchNpk(
      plotName: plotName,
      plantationDate: plantationForApi,
      endDate: today,
    ));
    // Today's Plan already checks its own cache before regenerating, but
    // that only helps on the SECOND visit in a session — without this,
    // the first tap each session still waits on a live Gemini call.
    await _ignore(TodaysPlanService.generate(field: field));

    _cachedSignature = sig;
  }

  static Future<void> _warmFarmStatusSequential(
    String plotName,
    String endDate,
  ) async {
    final p = plotName.trim();
    final d = endDate;
    await _ignore(PlotLayerApi.fetchGrowth(p));
    await _ignore(PlotLayerApi.fetchWater(p));
    await _ignore(PlotLayerApi.fetchSoil(p, d));
    await _ignore(PlotLayerApi.fetchPest(p, d));
    if (PlotLayerApi.hasFarmStatusCache(p, d)) {
      _farmStatusSignature = farmStatusSignatureFor(p, d);
    }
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