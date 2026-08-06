import 'dart:async';
import 'package:shared_preferences/shared_preferences.dart';
import 'dart:convert';
import 'dart:math' as math;
import 'dart:developer' as dev;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:firebase_core/firebase_core.dart';
import 'firebase_options.dart';
import 'services/analytics_service.dart';
import 'constants/app_constants.dart';
import 'screens/onboarding_screen.dart';
import 'screens/registration_screen.dart';
import 'screens/add_plot_screen.dart';
import 'screens/dashboard_screen.dart';
import 'screens/no_plots_screen.dart';
import 'screens/face_auth_screen.dart';
import 'screens/alert_feed_screen.dart';
import 'services/plot_api_prefetch.dart';
import 'services/api_service.dart';
import 'services/soil_param_api.dart';
import 'services/streak_service.dart';
import 'services/notification_service.dart';
import 'services/diary_service.dart';

import 'widgets/tx.dart';
// Global locale notifier — persisted in SharedPreferences
final ValueNotifier<Locale> appLocale = ValueNotifier(const Locale('en'));

const _kLocaleKey = 'app_locale_code';

/// Save locale to SharedPreferences whenever it changes
Future<void> saveLocale(String languageCode) async {
  final prefs = await SharedPreferences.getInstance();
  await prefs.setString(_kLocaleKey, languageCode);
}

/// Load persisted locale — called once in main() before runApp
Future<Locale> loadLocale() async {
  final prefs = await SharedPreferences.getInstance();
  final code  = prefs.getString(_kLocaleKey) ?? 'en';
  const supported = ['en', 'hi', 'mr', 'kn', 'ta', 'or'];
  return Locale(supported.contains(code) ? code : 'en');
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await dotenv.load(fileName: 'assets/app.env', isOptional: true);
  await Firebase.initializeApp(options: DefaultFirebaseOptions.currentPlatform);
  SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
  ));

  // Load persisted locale before first frame
  appLocale.value = await loadLocale();

  unawaited(AnalyticsService.instance.logAppOpen());
  runApp(const CropEyeApp());

  // Defer heavy notification setup so first frame paints quickly on mobile.
  unawaited(_initNotifications());
}

Future<void> _initNotifications() async {
  try {
    await NotificationService.instance.init();
    await NotificationService.instance.registerBackgroundTasks();
  } catch (e) {
    dev.log('Notification init failed: $e');
  }
}

class CropEyeApp extends StatelessWidget {
  const CropEyeApp({super.key});
  @override
  Widget build(BuildContext context) => ValueListenableBuilder<Locale>(
    valueListenable: appLocale,
    builder: (_, locale, __) => MaterialApp(
      title: 'cropO',
      navigatorKey: _rootNavKey,
      debugShowCheckedModeBanner: false,
      theme: AppTheme.theme,
      locale: locale,
      supportedLocales: const [
        Locale('en'),
        Locale('hi'),
        Locale('mr'),
        Locale('kn'),
        Locale('ta'),
        Locale('or'),
      ],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      // ── Global responsive guard ──────────────────────────────────────
      // Clamp the OS text-scale so very large accessibility font settings
      // can't overflow/overlap layouts across every screen. Allows a little
      // scaling (0.9–1.15) for readability without breaking fixed layouts.
      builder: (context, child) {
        final mq = MediaQuery.of(context);
        final scale = mq.textScaleFactor.clamp(0.9, 1.15);
        return MediaQuery(
          data: mq.copyWith(textScaler: TextScaler.linear(scale)),
          child: child ?? const SizedBox.shrink(),
        );
      },
      home: const AppNavigator(),
    ),
  );
}

/// Global navigator key — used by the AskO overlay to pop back to root
final GlobalKey<NavigatorState> _rootNavKey = GlobalKey<NavigatorState>();

enum AppView { onboarding, registration, addPlot, dashboard, noPlots, faceAuth, faceEnroll, alertFeed }

class AppNavigator extends StatefulWidget {
  const AppNavigator({super.key});
  @override
  State<AppNavigator> createState() => _AppNavigatorState();
}

class _AppNavigatorState extends State<AppNavigator> {
  AppView _view    = AppView.onboarding;
  bool _loading    = false;
  bool _isFirstTime = false;   // true only after fresh registration

  List<FieldModel> _fields = [];
  String? _selectedFieldId;
  List<AlertModel> _alerts = [];
  List<ActionableAlert> _actionableAlerts = []; // new rich alert feed
  ActionableAlert? _pendingAlert; // alert to act on when dashboard opens
  String _userName = 'Farmer';
  final String _registeredUsername = '';
  int _streak  = 0;
  int _longest = 0;
  bool _newDayOpen = false;

  @override
  void initState() {
    super.initState();
    _tryRestoreSession();
  }

  // On cold start: restore session from SharedPreferences.
  // RULES:
  //   - If a token exists → farmer is logged in → never show onboarding.
  //   - Fetch plots from server; if offline → use cached plots.
  //   - Only show onboarding when there is genuinely no saved token.
  Future<void> _tryRestoreSession() async {
    setState(() => _loading = true);

    bool hasToken = false;
    try {
      hasToken = await ApiService.restoreSession();
    } catch (_) {
      // SharedPreferences read failed — treat as no token
    }

    if (!hasToken) {
      // No saved token → fresh install or after explicit logout → show onboarding
      if (mounted) setState(() { _loading = false; _view = AppView.onboarding; });
      return;
    }

    // Token exists — farmer is logged in. Load plots (network or cache).
    try {
      await _fetchAndLoadPlots();
    } catch (_) {
      // _fetchAndLoadPlots already falls back to cache internally;
      // this outer catch is a last-resort safety net.
    }

    if (!mounted) return;

    // ── Record today's open ──────────────────────────────────────────────────
    try {
      await StreakService.instance.recordOpen();
      await NotificationService.instance.scheduleStreakReminder();
      _streak     = StreakService.instance.currentStreak;
      _longest    = StreakService.instance.longestStreak;
      _newDayOpen = StreakService.instance.isNewDayOpen;
    } catch (_) { /* streak errors must never crash the app */ }

    if (_fields.isEmpty) {
      setState(() { _loading = false; _view = AppView.noPlots; });
      return;
    }

    // ── Load cached alerts instantly ────────────────────────────────────────
    final cachedAlertMaps = await ApiService.loadAlertsCache();
    if (cachedAlertMaps.isNotEmpty) {
      _actionableAlerts = cachedAlertMaps
          .map((m) => ActionableAlert.fromJson(m))
          .toList();
    }
    // Always generate local alerts from field data so screen is never empty
    final localAlerts = AlertFeedGenerator.generateLocalAlerts(_fields);
    final existingIds = _actionableAlerts.map((a) => a.id).toSet();
    for (final a in localAlerts) {
      if (!existingIds.contains(a.id)) _actionableAlerts.add(a);
    }

    setState(() {
      _loading = false;
      // Show alert feed every time app opens when there are fields
      _view = AppView.alertFeed;
    });

    _refreshAlertsForSelectedPlot().then((fresh) {
      if (mounted && fresh != null) {
        NotificationService.instance.showAlertNotifications(
            fresh.map((a) => a.toJson()).toList());
      }
    });
  }

  /// Alerts from cache/local first; APIs continue in background and refresh UI.
  Future<List<ActionableAlert>?> _refreshAlertsForSelectedPlot({
    bool force = false,
  }) async {
    final field = _currentField;
    if (field == null || _fields.isEmpty) return null;
    try {
      PlotApiPrefetch.schedulePrefetchForField(field, force: force);

      // Never block the UI — refresh alerts when API work finishes.
      unawaited(_loadAlertsInBackground(field));
      return _actionableAlerts;
    } catch (e) {
      dev.log('_refreshAlertsForSelectedPlot: $e');
      return null;
    }
  }

  Future<void> _loadAlertsInBackground(FieldModel field) async {
    try {
      final fresh = await AlertFeedGenerator.generateAndCache(
        selectedField: field,
        allFields: _fields,
        previousLiveAlerts: _actionableAlerts,
      );
      if (!mounted) return;
      setState(() => _actionableAlerts = fresh);
    } catch (e) {
      dev.log('_loadAlertsInBackground: $e');
    }
  }

  FieldModel? get _currentField {
    if (_fields.isEmpty) return null;
    if (_selectedFieldId == null) return _fields.first;
    for (final f in _fields) {
      if (f.id == _selectedFieldId) return f;
    }
    return _fields.first;
  }

  /// Keeps dashboard + analysis APIs on the same plot after server refresh.
  String? _resolveSelectedFieldId(
    List<FieldModel> loaded, {
    String? preferId,
    String? preferAnalysisName,
    String? preferDisplayName,
    String? savedId,
  }) {
    if (loaded.isEmpty) return null;

    bool hasId(String? id) =>
        id != null && id.isNotEmpty && loaded.any((f) => f.id == id);

    if (hasId(preferId)) return preferId;
    if (hasId(_selectedFieldId)) return _selectedFieldId;
    if (hasId(savedId)) return savedId;

    if (preferAnalysisName != null && preferAnalysisName.isNotEmpty) {
      final byAnalysis = loaded
          .where((f) => f.plotNameForAnalysis == preferAnalysisName)
          .toList();
      if (byAnalysis.length == 1) return byAnalysis.first.id;
    }
    if (preferDisplayName != null && preferDisplayName.isNotEmpty) {
      final byName =
          loaded.where((f) => f.name == preferDisplayName).toList();
      if (byName.length == 1) return byName.first.id;
    }

    return loaded.first.id;
  }

  void _selectField(String id, {bool persist = true}) {
    if (!_fields.any((f) => f.id == id)) return;
    final changed = _selectedFieldId != id;
    setState(() {
      _selectedFieldId = id;
      _isFirstTime = false;
    });
    if (persist) ApiService.saveSelectedFieldId(id);
    if (changed) {
      PlotApiPrefetch.invalidate();
      _fetchAndApplySoilData();
      _refreshAlertsForSelectedPlot(force: true);
    }
  }

  // ────────────────────────────────────────────────────────────────
  // Convert one plot from GET /api/farmers/plots/ → FieldModel
  // DB shape: { farmer_id, name, field_id, location: {type:"Point", coordinates:[lng,lat]},
  //             boundary: {type:"Polygon", coordinates:[[[lng,lat],...,[lng,lat]]]} }
  // ────────────────────────────────────────────────────────────────
  // Parse center from GeoJSON Point or legacy flat array.
  // GeoJSON coordinates order is [lng, lat] — we return [lat, lng] for the app.
  static List<double> _parseCenter(dynamic raw) {
    if (raw == null) return [20.5937, 78.9629];

    // ── GeoJSON Point: { "type": "Point", "coordinates": [lng, lat] } ──
    if (raw is Map) {
      final coords = raw['coordinates'];
      if (coords is List && coords.length >= 2) {
        try {
          final lng = (coords[0] as num).toDouble();
          final lat = (coords[1] as num).toDouble();
          return [lat, lng]; // app uses [lat, lng]
        } catch (_) {}
      }
    }

    // ── Legacy flat array [lat, lng] or [lng, lat] ──
    if (raw is List && raw.length >= 2) {
      try {
        return [(raw[0] as num).toDouble(), (raw[1] as num).toDouble()];
      } catch (_) {}
    }

    // ── Stored as JSON string ──
    if (raw is String && raw.isNotEmpty) {
      try {
        final decoded = jsonDecode(raw);
        return _parseCenter(decoded); // recurse with decoded value
      } catch (_) {}
    }

    return [20.5937, 78.9629];
  }

  // Parse polygon from GeoJSON Polygon or legacy nested array.
  // GeoJSON coordinates order is [lng, lat] — we return [[lat, lng], ...] for the app.
  static List<List<double>> _parsePolygon(dynamic raw) {
    if (raw == null) return [];

    // ── GeoJSON Polygon: { "type": "Polygon", "coordinates": [[[lng,lat], ...]] } ──
    if (raw is Map) {
      final coords = raw['coordinates'];
      if (coords is List && coords.isNotEmpty) {
        // GeoJSON Polygon: first ring is the exterior
        final ring = coords[0];
        if (ring is List) {
          final result = <List<double>>[];
          for (final pt in ring) {
            if (pt is List && pt.length >= 2) {
              try {
                final lng = (pt[0] as num).toDouble();
                final lat = (pt[1] as num).toDouble();
                result.add([lat, lng]); // app uses [lat, lng]
              } catch (_) {}
            }
          }
          return result;
        }
      }
    }

    // ── Legacy flat nested array or JSON string ──
    List? pts;
    if (raw is List) {
      pts = raw;
    } else if (raw is String && raw.isNotEmpty) {
      try {
        pts = jsonDecode(raw) as List;
      } catch (_) {
        return [];
      }
    } else {
      return [];
    }

    final result = <List<double>>[];
    for (final pt in pts) {
      if (pt is List && pt.length >= 2) {
        try {
          result.add([(pt[0] as num).toDouble(), (pt[1] as num).toDouble()]);
        } catch (_) {}
      }
    }
    return result;
  }

  /// Key for `plot_name` on analysis APIs — must match backend row for this farmer.
  /// Prefer explicit `plot_name` / `field_id` over display `name` (e.g. EE uses "11", name may differ).
  static String _analysisPlotNameFromPayload(Map<String, dynamic> p) {
    for (final key in ['plot_name', 'field_id', 'name', 'id']) {
      final v = p[key];
      if (v == null) continue;
      final s = v.toString().trim();
      if (s.isNotEmpty) return s;
    }
    return 'My Plot';
  }

  FieldModel _plotToField(Map<String, dynamic> p) {
    // Support both GeoJSON fields (location/boundary) and legacy (center/polygon)
    final center  = _parseCenter(p['location']  ?? p['center']);
    final polygon = _parsePolygon(p['boundary'] ?? p['polygon']);

    // Use server id — keeps re-fetches idempotent
    final id = p['id']?.toString() ??
        p['field_id']?.toString() ??
        'plot-${DateTime.now().millisecondsSinceEpoch}';

    final displayName = p['name']?.toString().isNotEmpty == true
        ? p['name'].toString()
        : 'My Plot';

    // Crop info — handle crops array (from list endpoint), crop_details map, or flat fields
    Map<String, dynamic>? cropDetails = p['crop_details'] as Map<String, dynamic>?;

    // The list endpoint returns crops as an array: [{crop_type_name, crop_variety_name, ...}]
    if (cropDetails == null && p['crops'] is List) {
      final cropsList = p['crops'] as List;
      if (cropsList.isNotEmpty) {
        final firstCrop = cropsList.first as Map<String, dynamic>;
        cropDetails = {
          'crop_type':       firstCrop['crop_type_name'] ?? firstCrop['crop_type'],
          'crop_variety':    firstCrop['crop_variety_name'] ?? firstCrop['crop_variety'],
          'plantation_date': firstCrop['plantation_date'],
          'irrigation_type': firstCrop['irrigation_type_name'] ?? firstCrop['irrigation_type'],
        };
      }
    }

    // Always prefer the human-readable name fields over numeric IDs
    // so the crop animation classifier can match "Wheat" not "1"
    final cropType = cropDetails?['crop_type_name']  ??
                     cropDetails?['crop_type']        ??
                     p['crop_type_name']              ??
                     p['crop_type']                   ??
                     p['crop']                        ?? 'Crop';
    final cropVariety = cropDetails?['crop_variety_name'] ??
                        cropDetails?['crop_variety']       ??
                        p['crop_variety_name']             ??
                        p['crop_variety']                  ?? p['variety'];
    final plantDate   = cropDetails?['plantation_date'] ?? p['plantation_date'];
    final irrigType   = cropDetails?['irrigation_type_name'] ??
                        cropDetails?['irrigation_type']       ??
                        p['irrigation_type'];

    dev.log('_plotToField id=${p['id']} cropType=$cropType polygon_pts=${_parsePolygon(p['boundary'] ?? p['polygon']).length}');

    // FIX 1: Compute real area from polygon boundary
    final areaMetrics = PlotAreaCalculator.calculate(polygon);
    final computedArea = areaMetrics?.displayLabel;
    final serverArea   = p['area']?.toString();
    final areaLabel    = (serverArea != null && serverArea.isNotEmpty && serverArea != '5.0 Acres')
        ? serverArea
        : (computedArea ?? '0.00 Ac');

    return FieldModel(
      id:             id,
      name:           displayName,
      plotNameForAnalysis: _analysisPlotNameFromPayload(p),
      center:         center,
      polygon:        polygon,
      soilData:       MockData.soilData,
      crop:           cropType.toString(),
      cropVariety:    cropVariety?.toString(),
      plantationDate: plantDate?.toString(),
      irrigationType: irrigType?.toString(),
      area:           areaLabel,
      stage:          p['stage']?.toString() ?? 'Sowing (0%)',
      rowSpacingM:    (p['row_spacing_m'] as num?)?.toDouble() ?? 0.0,
      plantSpacingM:  (p['plant_spacing_m'] as num?)?.toDouble() ?? 0.0,
    );
  }

  // ────────────────────────────────────────────────────────────────
  // Fetch plots from server and update _fields
  // Strategy: first try with farmer_id, fallback to no param
  // ────────────────────────────────────────────────────────────────
  Future<void> _fetchAndLoadPlots({String? selectId}) async {
    List<Map<String, dynamic>> plots = [];
    bool fromNetwork = false;

    // 1. Try fetching from server
    try {
      plots = await ApiService.getPlots();
      fromNetwork = true;
      dev.log('_fetchAndLoadPlots: server returned ${plots.length} plots');
    } catch (e) {
      dev.log('_fetchAndLoadPlots: server error — $e');
    }

    // 2. If network returned nothing, fall back to local cache
    //    so the farmer sees their fields even when offline.
    if (plots.isEmpty) {
      try {
        plots = await ApiService.loadPlotsCache();
        if (plots.isNotEmpty) {
          dev.log('_fetchAndLoadPlots: using cached ${plots.length} plots (offline)');
        } else {
          dev.log('_fetchAndLoadPlots: cache also empty — farmerId=${ApiService.farmerId}');
        }
      } catch (_) {}
    }

    // 3. If we got fresh data from the server, update the cache
    if (fromNetwork && plots.isNotEmpty) {
      ApiService.savePlotsCache(plots); // fire-and-forget
    }

    if (!mounted) return;
    final loaded = plots.map((p) => _plotToField(p)).toList();
    final savedId = selectId == null
        ? await ApiService.loadSelectedFieldId()
        : null;
    final resolved = _resolveSelectedFieldId(
      loaded,
      preferId: selectId,
      savedId: savedId,
    );
    setState(() {
      _fields = loaded;
      _selectedFieldId = resolved;
    });
    if (resolved != null) {
      ApiService.saveSelectedFieldId(resolved);
    }
  }

  // ────────────────────────────────────────────────────────────────
  // Login success handler (phone + google both call this)
  // ────────────────────────────────────────────────────────────────
  // ── Background soil data fetch ─────────────────────────────────────────
  Future<void> _fetchAndApplySoilData() async {
    final field = _currentField;
    if (field == null) return;
    final today = DateTime.now().toString().split(' ')[0];
    final plotName = field.plotNameForAnalysis;
    if (plotName.isEmpty) return;

    final pDate = field.plantationDate?.trim();
    final plantationForApi =
        (pDate != null && pDate.isNotEmpty) ? pDate : null;
    SoilNpkResult? npk;
    SoilAnalysisResult? analysis;

    try {
      npk = await SoilParamApi.fetchNpk(
          plotName: plotName,
          plantationDate: plantationForApi,
          endDate: today);
    } catch (_) {}

    try {
      analysis = await SoilParamApi.fetchAnalysis(
          plotName: plotName,
          plantationDate: plantationForApi,
          date: today);
    } catch (_) {}

    if (!mounted) return;
    if (npk == null && analysis == null) return;

    final i = _fields.indexWhere((f) => f.id == field.id);
    if (i < 0) return;

    final existing = field.soilData;
    final liveSoilData = SoilData(
      nitrogen:   npk?.soilN       ?? existing.nitrogen,
      phosphorus: npk?.soilP       ?? existing.phosphorus,
      potassium:  npk?.soilK       ?? existing.potassium,
      ph:         analysis?.ph     ?? existing.ph,
      cec:        analysis?.cec    ?? existing.cec,
      oc:         analysis?.oc     ?? existing.oc,
      moisture:   existing.moisture,
      bd:         existing.bd,
      fe:         existing.fe,
      soc:        existing.soc,
    );

    setState(() {
      _fields = List.of(_fields)..[i] = _fields[i].copyWithSoilData(liveSoilData);
    });
  }

  Future<void> _handleLoginSuccess(Map<String, dynamic> data) async {
    ApiService.diagnoseLoginResponse();

    // Best-effort — register this device for backend-driven daily push.
    // Never blocks login: if Firebase isn't configured yet, or the
    // notifications backend isn't reachable, this just silently no-ops
    // and the rest of login proceeds exactly as before.
    unawaited(NotificationService.instance.initFcmAndRegister());

    final user      = data['user']   as Map<String, dynamic>?;
    final farmer    = data['farmer'] as Map<String, dynamic>?;
    final firstName = (farmer?['first_name'] ?? user?['first_name'] ?? data['first_name'] ?? '').toString();
    final lastName  = (farmer?['last_name']  ?? user?['last_name']  ?? data['last_name']  ?? '').toString();
    final fullName  = '$firstName $lastName'.trim();
    if (fullName.isNotEmpty) _userName = fullName;

    // Analytics: log login
    final farmerId = ApiService.farmerId;
    unawaited(AnalyticsService.instance.logLogin(method: 'phone'));
    if (farmerId != null) {
      unawaited(AnalyticsService.instance.setUser(farmerId: farmerId));
    }

    setState(() => _loading = true);
    // CRITICAL: restore farmerId FIRST before clearing cache
    // so the API call uses the correct farmer filter
    await ApiService.restoreFarmerId();
    await ApiService.clearPlotsCache();
    await Future.delayed(const Duration(seconds: 3));
    await _fetchAndLoadPlots();

    // Retry up to 3 times — backend needs time after registration
    for (int i = 0; i < 3 && _fields.isEmpty; i++) {
      await Future.delayed(const Duration(seconds: 3));
      await _fetchAndLoadPlots();
    }
    if (!mounted) return;

    if (_fields.isEmpty) {
      setState(() { _loading = false; _view = AppView.noPlots; });
      return;
    }

    // Selection restored in _fetchAndLoadPlots (saved plot or first plot).

    // ── Step 1: Load cached alerts instantly (fast) ──────────────
    final cachedAlertMaps = await ApiService.loadAlertsCache();
    if (cachedAlertMaps.isNotEmpty) {
      _actionableAlerts = cachedAlertMaps
          .map((m) => ActionableAlert.fromJson(m))
          .toList();
    }

    // ── Step 2: Always generate guaranteed local alerts from field
    //    data (no API needed) so there is always something to show ─
    final localAlerts = AlertFeedGenerator.generateLocalAlerts(_fields);
    // Merge: prefer cached API alerts, supplement with local ones
    final existingIds = _actionableAlerts.map((a) => a.id).toSet();
    for (final a in localAlerts) {
      if (!existingIds.contains(a.id)) _actionableAlerts.add(a);
    }

    final field = _currentField;
    if (field != null) {
      PlotApiPrefetch.schedulePrefetchForField(field);
    }

    if (!mounted) return;

    setState(() {
      _loading = false;
      _view = AppView.alertFeed;
    });

    _fetchAndApplySoilData();

    _refreshAlertsForSelectedPlot();
  }


  // ────────────────────────────────────────────────────────────────
  // After registration completes
  // ────────────────────────────────────────────────────────────────
  // After registration: build local field + fetch from server + save cache
  Future<void> _onRegistered(Map<String, dynamic>? data) async {
    if (data == null) { setState(() => _view = AppView.dashboard); return; }

    // Store farmer_id
    final rawId = data['farmer_id'] ?? data['id'];
    if (rawId != null) {
      final id = rawId is int ? rawId : int.tryParse(rawId.toString());
      if (id != null) {
        await ApiService.saveFarmerId(id);
        // Analytics: sign up + set user
        unawaited(AnalyticsService.instance.logSignUp(method: 'phone'));
        unawaited(AnalyticsService.instance.setUser(farmerId: id));
      }
    }

    // Build local field immediately so farmer never sees "No Plots" right away
    if (data['polygon'] != null) {
      _buildFieldFromFormData(data);
    }

    // Fetch from server + populate cache so next login/logout shows the plot
    // Wait briefly for server to persist the plot before fetching
    setState(() => _loading = true);
    await Future.delayed(const Duration(seconds: 1));
    await _fetchAndLoadPlots();

    // Retry if still empty (server may need a moment)
    if (_fields.isEmpty || (_fields.length == 1 && _fields.first.id.startsWith('local_'))) {
      await Future.delayed(const Duration(seconds: 2));
      await _fetchAndLoadPlots();
    }

    if (!mounted) return;
    setState(() {
      _loading = false;
      _isFirstTime = true;   // fresh registration → show tour on dashboard
      _view = _fields.isNotEmpty ? AppView.dashboard : AppView.noPlots;
    });
  }

  // ────────────────────────────────────────────────────────────────
  // After adding a new plot (add_plot_screen)
  // Re-fetch from server so IDs and list are always in sync
  // ────────────────────────────────────────────────────────────────
  Future<void> _onPlotAdded(Map<String, dynamic>? data) async {
    if (data == null) { setState(() => _view = AppView.dashboard); return; }

    // ── Step 1: Build a local FieldModel immediately from form data ──
    // This guarantees the farmer ALWAYS sees their plot even if the server
    // fetch is slow, fails, or returns empty.
    _buildFieldFromFormData(data);
  }

  // ────────────────────────────────────────────────────────────────
  // Build a FieldModel locally from registration form data
  // (used only for registration — subsequent plots re-fetch from API)
  // ────────────────────────────────────────────────────────────────
  void _buildFieldFromFormData(Map<String, dynamic> data) {
    final rawPolygon = data['polygon'];
    List<List<double>> polygon = [];

    if (rawPolygon is List && rawPolygon.isNotEmpty) {
      for (final p in rawPolygon) {
        try {
          // Handle LatLng objects (from map_plot_screen)
          if (p != null && p.runtimeType.toString().contains('LatLng')) {
            polygon.add([
              (p as dynamic).latitude  as double,
              (p as dynamic).longitude as double,
            ]);
          // Handle [lat, lng] double lists (from API responses)
          } else if (p is List && p.length >= 2) {
            polygon.add([(p[0] as num).toDouble(), (p[1] as num).toDouble()]);
          }
        } catch (_) {}
      }
    }

    List<double> center = [20.5937, 78.9629];
    if (polygon.isNotEmpty) {
      center = [
        polygon.map((p) => p[0]).reduce((a, b) => a + b) / polygon.length,
        polygon.map((p) => p[1]).reduce((a, b) => a + b) / polygon.length,
      ];
    }

    // Prefer server-assigned id if registration returned one
    final id = data['plot_id']?.toString() ??
        data['id']?.toString() ??
        'field-${DateTime.now().millisecondsSinceEpoch}';

    final displayName = data['name']?.toString().isNotEmpty == true
        ? data['name'].toString()
        : '${data['cropType'] ?? 'Main'} Plot';
    String? pick(String k) {
      final v = data[k]?.toString().trim();
      return (v != null && v.isNotEmpty) ? v : null;
    }

    final analysisName = pick('plot_name') ??
        pick('plot_id') ??
        pick('field_id') ??
        pick('name') ??
        id;

    final newField = FieldModel(
      id:             id,
      name:           displayName,
      plotNameForAnalysis: analysisName,
      center:         center,
      polygon:        polygon,
      soilData:       MockData.soilData,
      crop:           data['cropType']?.toString() ?? 'Crop',
      cropVariety:    data['cropVariety']?.toString(),
      plantationDate: data['plantationDate']?.toString(),
      irrigationType: data['irrigationType']?.toString(),
      area:           data['area']?.toString() ?? '0.00 Ac',
      stage:          'Sowing (0%)',
      rowSpacingM:    (data['rowSpacingM'] as num?)?.toDouble() ?? 0.0,
      plantSpacingM:  (data['plantSpacingM'] as num?)?.toDouble() ?? 0.0,
      location:       data['location']?.toString(),
    );

    // ── Step 1: Show dashboard IMMEDIATELY with the local field ────
    // Farmer sees their plot right away without waiting for the server.
    setState(() {
      // Add field locally if not already in list
      if (!_fields.any((f) => f.id == id)) {
        _fields = [..._fields, newField];
      }
      _selectedFieldId = id;
      _view = AppView.dashboard;
      _loading = false;
    });
    ApiService.saveSelectedFieldId(id);
    DiaryService.log(
      category: DiaryCategory.plot,
      title: 'New plot added',
      detail: '$displayName — ${newField.crop}, ${newField.area}',
    );

    // ── Step 2: Silently refresh from server in the background ──────
    // If server returns the plot, replace the local copy with the
    // server-authoritative version. If server returns nothing (race
    // condition or network failure), local copy stays and works fine.
    Future.delayed(const Duration(milliseconds: 1200), () async {
      try {
        final plots = await ApiService.getPlots();
        if (!mounted || plots.isEmpty) return;
        final loaded = plots.map((p) => _plotToField(p)).toList();
        if (!mounted) return;
        // Cache the fresh server data
        ApiService.savePlotsCache(plots);
        final resolved = _resolveSelectedFieldId(
          loaded,
          preferId: id,
          preferAnalysisName: analysisName,
          preferDisplayName: displayName,
        );
        setState(() => _fields = loaded);
        if (resolved != null) _selectField(resolved);
      } catch (_) {
        // Silently ignore — local field is already showing correctly
      }
    });
  }

  Future<void> _deleteField(String id) async {
    if (_fields.length <= 1) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: TX('You must have at least one field.'),
          backgroundColor: AppColors.primary));
      return;
    }

    final deleted = _fields.firstWhere((f) => f.id == id, orElse: () => _fields.first);
    final deletedName = deleted.name;
    final deletedCrop = deleted.crop;

    // Optimistically remove from UI immediately
    final updated = _fields.where((f) => f.id != id).toList();
    setState(() {
      _fields = updated;
      if (_selectedFieldId == id) _selectedFieldId = updated.first.id;
    });
    if (_selectedFieldId != null) {
      ApiService.saveSelectedFieldId(_selectedFieldId!);
    }

    // Call server to delete from database
    final success = await ApiService.deletePlot(id);
    if (!mounted) return;

    if (success) {
      // Log analytics event
      AnalyticsService.instance.logPlotDeleted(cropType: deletedCrop);
      
      DiaryService.log(
        category: DiaryCategory.plot,
        title: 'Plot deleted',
        detail: deletedName,
      );
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: TX('Plot deleted successfully.'),
          backgroundColor: AppColors.primary,
          duration: Duration(seconds: 2)));
    } else {
      // Server delete failed — re-fetch to restore accurate state
      await _fetchAndLoadPlots();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: TX('Could not delete plot from server. Please try again.'),
            backgroundColor: Colors.red,
            duration: Duration(seconds: 3)));
      }
    }
  }

  Future<void> _renameField(String id, String name) async {
    final field = _fields.firstWhere((f) => f.id == id, orElse: () => _fields.first);
    final oldName = field.name;

    // Optimistic local update — display name only; analysis APIs use plot_name/field_id.
    setState(() => _fields = _fields
        .map((f) => f.id == id ? f.copyWith(name: name) : f)
        .toList());

    // Persist to backend — PUT /api/farmers/plots/{id}/
    final ok = await ApiService.renamePlot(
      id,
      name,
      center:  field.center,
      polygon: field.polygon,
    );

    if (!ok && mounted) {
      // Revert to original name on failure
      setState(() => _fields = _fields
          .map((f) => f.id == id ? f.copyWith(name: oldName) : f)
          .toList());
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: TX('Failed to save plot name. Please try again.'),
          backgroundColor: Colors.red,
          duration: Duration(seconds: 3),
        ),
      );
    } else if (ok) {
      DiaryService.log(
        category: DiaryCategory.plot,
        title: 'Plot renamed',
        detail: '$oldName → $name',
      );
    }
  }

  void _resolveAlert(String id) {
    final alert = _alerts.firstWhere((a) => a.id == id, orElse: () => _alerts.first);
    setState(() => _alerts = _alerts.where((a) => a.id != id).toList());
    DiaryService.log(
      category: DiaryCategory.alert,
      title: 'Alert resolved',
      detail: alert.message,
    );
  }

  /// Called when user taps an alert card.
  /// Switches to the field the alert belongs to,
  /// navigates to dashboard, then passes the alert
  /// to DashboardScreen via a pending alert state.
  void _onAlertTap(ActionableAlert alert) {
    // Switch to the correct field
    final field = _fields.firstWhere(
      (f) => f.id == alert.fieldId,
      orElse: () => _fields.first,
    );
    _selectField(field.id);
    setState(() {
      _pendingAlert = alert;
      _view         = AppView.dashboard;
    });
  }

  Future<void> _handleLogout() async {
    PlotApiPrefetch.invalidate();
    // Must happen BEFORE ApiService.logout() clears the access token —
    // this call needs it for its own Authorization header.
    await NotificationService.instance.removeFcmRegistration();
    await ApiService.logout();
    setState(() {
      _fields          = [];
      _selectedFieldId = null;
      _userName        = 'Farmer';
      _alerts          = [];
      _view            = AppView.onboarding;
    });
  }

  // ────────────────────────────────────────────────────────────────
  // Loading overlay
  // ────────────────────────────────────────────────────────────────
  Widget _buildLoader(String message) => Scaffold(
    backgroundColor: AppColors.background,
    body: Center(
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        Image.asset('assets/images/farmer_walk.gif',
            height: 220, fit: BoxFit.contain),
        const SizedBox(height: 8),
        const _LoadingDots(),
        const SizedBox(height: 12),
        TX(message,
            style: const TextStyle(
                fontWeight: FontWeight.w700,
                color: AppColors.textMedium,
                fontSize: 15)),
      ]),
    ),
  );

  @override
  // Post-login views that should show the global AskO back button
  // (not dashboard — it has AskO in its own bottom bar already)
  bool get _showGlobalAskO =>
      _view == AppView.noPlots;

  @override
  Widget build(BuildContext context) {
    if (_loading) return _buildLoader('Loading your fields...');

    // Build the current screen first, then optionally wrap with AskO overlay
    final screen = _buildScreen(context);
    if (_showGlobalAskO && _currentField != null) {
      return Stack(children: [
        screen,
        // ── Global AskO back-to-dashboard button ─────────────────
        // Always visible after login on every screen.
        // Tapping pops all Navigator routes back to the root dashboard.
        Positioned(
          bottom: 24,
          left: 0,
          right: 0,
          child: IgnorePointer(
            ignoring: false,
            child: Center(
              child: _GlobalAskOBackButton(field: _currentField!),
            ),
          ),
        ),
      ]);
    }
    return screen;
  }

  Widget _buildScreen(BuildContext context) {
    switch (_view) {
      // ── Face enroll (optional, after first-time registration) ─────────
      case AppView.faceAuth:
      case AppView.faceEnroll:
        return _FaceEnrollOptionalScreen(
          username: _registeredUsername,
          onDone: () => setState(() =>
              _view = _fields.isNotEmpty ? AppView.dashboard : AppView.noPlots),
        );

      case AppView.onboarding:
        return OnboardingScreen(
          onAction: (action) {
            if (action == 'register') {
              setState(() => _view = AppView.registration);
            } else {
              setState(() => _view = AppView.dashboard);
            }
          },
          onLoginSuccess: _handleLoginSuccess,
          // Face ID login: farmer verified → load cached plots → dashboard
          onFaceLogin: () async {
            setState(() => _loading = true);
            await _fetchAndLoadPlots();
            if (mounted) {
              setState(() {
              _loading = false;
              _view = _fields.isNotEmpty ? AppView.dashboard : AppView.noPlots;
            });
            }
          },
        );

      case AppView.registration:
        return RegistrationScreen(
          onComplete: _onRegistered,
          onBack: () => setState(() => _view = AppView.onboarding),
        );

      case AppView.addPlot:
        return AddPlotScreen(
          farmerId: ApiService.farmerId,
          onComplete: _onPlotAdded,
          onBack: () => setState(() =>
              _view = _fields.isEmpty ? AppView.noPlots : AppView.dashboard),
        );

      case AppView.noPlots:
        return NoPlotsScreen(
          onAddPlot: () => setState(() => _view = AppView.addPlot),
          onLogout:  _handleLogout,
          onRefresh: () async {
            setState(() => _loading = true);
            await ApiService.restoreFarmerId();
            await _fetchAndLoadPlots();
            if (mounted) setState(() => _loading = false);
          },
        );

      case AppView.alertFeed:
        return AlertFeedScreen(
          alerts: _actionableAlerts,
          activeFieldId: _currentField?.id,
          currentField: _currentField,
          onSkip: () => setState(() => _view = AppView.dashboard),
          onAlertTap: _onAlertTap,
          onRefreshAlerts: () => _refreshAlertsForSelectedPlot(force: true),
        );

      case AppView.dashboard:
        if (_fields.isEmpty) {
          // Show a brief loading indicator while background fetch completes.
          // If still empty after loading, show NoPlots.
          if (_loading) {
            return _buildLoader('Loading your fields...');
          }
          return NoPlotsScreen(
            onAddPlot: () => setState(() => _view = AppView.addPlot),
            onLogout:  _handleLogout,
          );
        }
        return DashboardScreen(
          // Only remount when the selected field changes — not when alert pin
          // is set/cleared (that was refiring every API on each alert tap).
          key: ValueKey(_selectedFieldId ?? 'default'),
          field:           _currentField!,
          fields:          _fields,
          alerts:          _alerts,
          userName:        _userName,
          streak:          _streak,
          longestStreak:   _longest,
          isNewDayOpen:    _newDayOpen,
          isFirstTime:     _isFirstTime,
          onSelectField:   _selectField,
          onDeleteField:   _deleteField,
          onRenameField:   _renameField,
          onAddNewField:   () => setState(() => _view = AppView.addPlot),
          onResolveAlert:  _resolveAlert,
          onLogout:        _handleLogout,
          pendingAlert:    _pendingAlert,
          actionableAlerts: _actionableAlerts,
        );
    } // end switch
  } // end _buildScreen
}


// ═══════════════════════════════════════════════════════════════════════════
//  GLOBAL ASKO BACK BUTTON
//  Floats over every post-login screen. Tapping pops all Navigator routes
//  back to the root DashboardScreen (the first/base route).
// ═══════════════════════════════════════════════════════════════════════════
class _GlobalAskOBackButton extends StatefulWidget {
  final FieldModel field;
  const _GlobalAskOBackButton({required this.field});
  @override State<_GlobalAskOBackButton> createState() => _GlobalAskOBackButtonState();
}

class _GlobalAskOBackButtonState extends State<_GlobalAskOBackButton>
    with SingleTickerProviderStateMixin {
  late AnimationController _pulse;
  late Animation<double> _anim;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1800))
      ..repeat(reverse: true);
    _anim = Tween<double>(begin: 1.0, end: 1.08)
        .animate(CurvedAnimation(parent: _pulse, curve: Curves.easeInOut));
  }

  @override void dispose() { _pulse.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => _rootNavKey.currentState?.popUntil((route) => route.isFirst),
      child: AnimatedBuilder(
        animation: _anim,
        builder: (_, child) => Transform.scale(scale: _anim.value, child: child),
        child: Image.asset(
          'assets/images/asko_chatbot.gif',
          width: 56,
          height: 56,
          fit: BoxFit.contain,
        ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  OPTIONAL FACE ENROLL SCREEN
//  Shown after registration. Has a prominent "Skip for Now" option.
//  Farmer can skip and register face later from Profile Settings.
// ═══════════════════════════════════════════════════════════════════════════
class _FaceEnrollOptionalScreen extends StatelessWidget {
  final String? username;
  final VoidCallback onDone;

  const _FaceEnrollOptionalScreen({
    required this.onDone,
    this.username,
  });

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF080F09),
      body: SafeArea(
        child: Column(children: [
          // ── Top skip button ──────────────────────────────────────────
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
            child: Row(children: [
              const Spacer(),
              TextButton(
                onPressed: onDone,
                child: const TX(
                  'Skip for Now →',
                  style: TextStyle(
                    color: Colors.white54,
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ]),
          ),

          // ── Optional badge ───────────────────────────────────────────
          const SizedBox(height: 8),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
            decoration: BoxDecoration(
              color: Colors.amber.withOpacity(0.15),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.amber.withOpacity(0.4)),
            ),
            child: const Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.info_outline, color: Colors.amber, size: 14),
              SizedBox(width: 6),
              TX('OPTIONAL — You can do this later',
                  style: TextStyle(
                      color: Colors.amber,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                      letterSpacing: 0.5)),
            ]),
          ),
          const SizedBox(height: 6),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 32),
            child: TX(
              'Register your face now for quick one-tap login in the future, '
              'or skip and do it later from Profile Settings.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white38,
                fontSize: 14,
              ),
            ),
          ),

          // ── The actual face enroll screen (expanded) ─────────────────
          Expanded(
            child: FaceAuthScreen(
              mode: FaceAuthMode.enroll,
              username: username,
              onSuccess: onDone,
              onSkip: onDone,
            ),
          ),
        ]),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  LOADING DOTS  — three bouncing dots used in the farmer loading screen
// ═══════════════════════════════════════════════════════════════════════════
class _LoadingDots extends StatefulWidget {
  const _LoadingDots();
  @override
  State<_LoadingDots> createState() => _LoadingDotsState();
}

class _LoadingDotsState extends State<_LoadingDots>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 900),
    )..repeat();
  }

  @override
  void dispose() { _ctrl.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, __) {
        return Row(
          mainAxisSize: MainAxisSize.min,
          children: List.generate(3, (i) {
            // Each dot starts its bounce at offset i/3 of the cycle
            final phase = ((_ctrl.value - i / 3.0) % 1.0);
            final t = (math.sin(phase * math.pi * 2) + 1) / 2;
            return Container(
              margin: const EdgeInsets.symmetric(horizontal: 4),
              width: 8 + t * 4,
              height: 8 + t * 4,
              decoration: BoxDecoration(
                color: AppColors.primary.withOpacity(0.4 + t * 0.6),
                shape: BoxShape.circle,
              ),
            );
          }),
        );
      },
    );
  }
}
