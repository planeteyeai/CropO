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
import 'constants/app_constants.dart';
import 'screens/onboarding_screen.dart';
import 'screens/registration_screen.dart';
import 'screens/add_plot_screen.dart';
import 'screens/edit_plot_screen.dart';
import 'screens/dashboard_screen.dart';
import 'screens/no_plots_screen.dart';
import 'screens/face_auth_screen.dart';
import 'screens/alert_feed_screen.dart';
import 'screens/paywall_screen.dart';
import 'services/subscription_service.dart';
import 'services/plot_api_prefetch.dart';
import 'services/api_service.dart';
import 'services/soil_param_api.dart';
import 'services/streak_service.dart';
import 'services/notification_service.dart';
import 'services/translator.dart';
import 'services/diary_service.dart';
import 'widgets/asko_chatbot.dart';
import 'widgets/crop_field_overlay.dart' show classifyCropFamily, CropFamily;
import 'services/analytics_service.dart';
import 'services/analytics_business_events.dart';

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
/// True only if [raw] looks like a genuine crop name — false for null,
/// empty, or common "no crop" sentinel strings a backend might return
/// instead of omitting the field entirely (e.g. "no crop", "none", "n/a").
/// Used to correctly detect a crop-less plot regardless of which
/// convention the backend happens to use for representing "nothing here".
bool _isRealCropValue(String? raw) {
  if (raw == null) return false;
  final s = raw.trim().toLowerCase();
  if (s.isEmpty) return false;
  const sentinels = {'no crop', 'none', 'n/a', 'na', 'null', 'nil', '-', 'not set', 'no_crop'};
  return !sentinels.contains(s);
}

Future<Locale> loadLocale() async {
  final prefs = await SharedPreferences.getInstance();
  final code  = prefs.getString(_kLocaleKey) ?? 'en';
  const supported = ['en', 'hi', 'mr', 'kn', 'ta', 'or', 'te'];
  return Locale(supported.contains(code) ? code : 'en');
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  // Best-effort — firebase_options.dart only has Android credentials
  // (deliberately, to throw clearly rather than silently use wrong
  // config on other platforms). That's the right behavior for the
  // getter itself, but calling it here with no try/catch meant Chrome/
  // web testing hit an uncaught exception before runApp() ever fired —
  // the whole screen stayed blank with zero visible error, since this
  // ran before there was even a Flutter widget tree to show one in.
  // Firebase isn't required for the app's core functionality (FCM/
  // Analytics only), so a failure here shouldn't block everything else.
  try {
    await Firebase.initializeApp(
      options: DefaultFirebaseOptions.currentPlatform,
    );
    
    // Initialize Analytics after Firebase is ready
    await AnalyticsService.initialize();
    await AnalyticsService.logAppFirstOpen();
    
  } catch (e) {
    dev.log('Firebase.initializeApp failed (platform not configured?): $e');
  }

  await dotenv.load(fileName: 'assets/app.env', isOptional: true);
  SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
  ));

  // Load persisted locale before first frame
  appLocale.value = await loadLocale();

  // Load the cached Gemini translations for whatever language was
  // persisted above, and start listening for future language changes.
  await Translator.instance.init();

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
    builder: (_, locale, __) => AnimatedBuilder(
      // Rebuilds the whole tree whenever a new batch of Gemini
      // translations lands, so raw tr('...') usages (hintText, tooltip,
      // etc.) stay in sync even though they aren't individually
      // listenable the way TX(...) is.
      animation: Translator.instance,
      builder: (_, __) => MaterialApp(
      title: 'cropO',
      navigatorKey: _rootNavKey,
      navigatorObservers: [AnalyticsService.observer],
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
        Locale('te'),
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

class _AppNavigatorState extends State<AppNavigator> with WidgetsBindingObserver {
  // Session tracking for engagement time
  DateTime? _sessionStartTime;
  
  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _sessionStartTime = DateTime.now();
    _tryRestoreSession();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _trackEngagementTime();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    super.didChangeAppLifecycleState(state);
    
    switch (state) {
      case AppLifecycleState.resumed:
        _sessionStartTime = DateTime.now();
        break;
      case AppLifecycleState.paused:
      case AppLifecycleState.inactive:
      case AppLifecycleState.detached:
      case AppLifecycleState.hidden:
        _trackEngagementTime();
        break;
    }
  }

  Future<void> _trackEngagementTime() async {
    if (_sessionStartTime != null) {
      final engagementTime = DateTime.now().difference(_sessionStartTime!);
      if (engagementTime.inSeconds > 5) { // Only track sessions longer than 5 seconds
        await AnalyticsService.logEngagementTime(timeSpentMs: engagementTime.inMilliseconds);
      }
    }
  }

  /// Fetches farmer profile and sets state/district/village as Firebase
  /// User Properties — called on every session restore so the Firebase
  /// dashboard always shows accurate location segmentation.
  Future<void> _restoreAnalyticsUserContext() async {
    try {
      await ApiService.restoreFarmerId();

      String? state    = ApiService.farmState;
      String? district = ApiService.farmDistrict;
      String? village;
      String? userId   = ApiService.farmerId?.toString();

      // If missing, fetch fresh from profile API
      if (state == null || state.isEmpty || district == null || district.isEmpty) {
        final profile = await ApiService.getFarmerProfile();
        if (profile != null) {
          state    = profile['state']?.toString()
                  ?? profile['location_info']?['state']?.toString();
          district = profile['district']?.toString()
                  ?? profile['location_info']?['district']?.toString();
          village  = profile['village']?.toString()
                  ?? profile['location_info']?['village']?.toString();
          userId   = profile['id']?.toString()
                  ?? profile['farmer_id']?.toString()
                  ?? userId;

          if (state != null && district != null) {
            await ApiService.saveFarmLocation(district: district, state: state);
          }
        }
      }

      // Push to Firebase — sets user_state, user_district, user_village
      // as User Properties visible in Firebase Analytics dashboard
      await AnalyticsService.initialize(
        userId: userId,
        state: state,
        district: district,
        village: village,
      );

      dev.log('Analytics ✓ state=$state district=$district village=$village uid=$userId');
    } catch (e) {
      dev.log('_restoreAnalyticsUserContext error: $e');
    }
  }


  bool _loading    = false;
  bool _isFirstTime = false;   // true only after fresh registration
  AppView _view    = AppView.onboarding;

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

    // Token exists — restore analytics context (state/district/village) from prefs
    // so every event from this point is properly location-enriched
    await AnalyticsService.initialize();
    await AnalyticsService.logSessionStart();
    await AnalyticsService.logActiveUser();

    // If state/district not yet in analytics prefs, fetch from profile API
    // This ensures user properties are always set even after app reinstall
    unawaited(_restoreAnalyticsUserContext());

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

    // Drop anything the farmer has already viewed/skipped in a previous
    // session — this used to show the exact same alerts every single time
    // the app opened, with no memory of what had already been seen.
    final dismissed = await ApiService.loadDismissedAlertIds();
    _actionableAlerts.removeWhere((a) => dismissed.contains(a.id));

    setState(() {
      _loading = false;
      // Only worth a dedicated page if there's actually something new to
      // show — with everything already-seen filtered out above, an empty
      // list here means "nothing left to tell this farmer", so go
      // straight to the dashboard instead of an empty alert feed.
      _view = _actionableAlerts.isNotEmpty ? AppView.alertFeed : AppView.dashboard;
    });

    // Same backend-driven trial/plan-screen gate as the fresh-login path
    // below — this path runs on app resume/restart with an existing
    // session, and a trial can just as easily have expired while the
    // app was closed.
    unawaited(_checkTrialGate());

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
    final rawCropType = cropDetails?['crop_type_name']  ??
                     cropDetails?['crop_type']        ??
                     p['crop_type_name']              ??
                     p['crop_type']                   ??
                     p['crop'];
    // hasCrop reflects whether the backend actually had crop data OR the
    // plot's own name suggests a crop (e.g. "Pomegranate Plot" with no
    // crop_type set) — uses the exact same classifyCropFamily() logic
    // the animation itself uses, so this flag and what actually renders
    // can never disagree with each other.
    final hasCrop = classifyCropFamily(rawCropType?.toString() ?? '', displayName) != CropFamily.none;
    dev.log('_plotToField crop-diagnosis: plotName=${p['name']} '
        'crops=${p['crops']} crop_details=${p['crop_details']} '
        'top-level crop_type=${p['crop_type']} crop=${p['crop']} '
        'rawCropType=$rawCropType hasCrop=$hasCrop');
    // NOTE: this used to default to the literal string 'Crop' when the
    // backend had no crop data — that string then leaked into anything
    // reading field.crop directly (e.g. "'Crop' isn't recognised as
    // rice" in the Carbon Credit calculator). An empty string is the
    // honest "no crop set" value; every consumer of field.crop either
    // already goes through classifyCropFamily() (which already treats
    // empty as CropFamily.none, same as it always did) or has its own
    // empty-string fallback for direct display.
    final cropType = rawCropType ?? '';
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
      hasCrop:        hasCrop,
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
    // Track login analytics
    // ── Extract user data from login response ─────────────────────────────
    final rawUserId   = data['farmer_id']?.toString() ?? data['id']?.toString() ?? '';
    final rawState    = data['state']?.toString()    ?? data['farmer']?['state']?.toString()    ?? '';
    final rawDistrict = data['district']?.toString() ?? data['farmer']?['district']?.toString() ?? '';
    final rawVillage  = data['village']?.toString()  ?? data['farmer']?['village']?.toString()  ?? '';

    // ── Track login with full location context ────────────────────────────
    await AnalyticsService.logLogin(
      method: 'phone',
      userId: rawUserId,
      state: rawState,
      district: rawDistrict,
      village: rawVillage,
      userType: 'farmer',
    );
    await AnalyticsService.logSessionStart();
    await AnalyticsService.logActiveUser();
    await AnalyticsService.logReturningUser();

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

    // Same "don't re-show what's already been seen" filter as the other
    // alert-loading path above.
    final dismissed = await ApiService.loadDismissedAlertIds();
    _actionableAlerts.removeWhere((a) => dismissed.contains(a.id));

    setState(() {
      _loading = false;
      _view = _actionableAlerts.isNotEmpty ? AppView.alertFeed : AppView.dashboard;
    });

    _fetchAndApplySoilData();

    _refreshAlertsForSelectedPlot();

    // ── Trial / plan-screen gate — backend-driven, not client-decided ──
    // Per the current backend contract: trial.is_trial_active means full
    // access, no paywall at all. trial.show_plans is the hard signal
    // that the (automatic, backend-started) trial just ended and the
    // plan screen must be shown — Basic/Standard/Premium, prices from
    // /plans/, farmer can Skip and stay on Free. This never happens
    // during an active trial and never blocks the dashboard from
    // loading first — it's checked right after, not instead of.
    unawaited(_checkTrialGate());
  }

  Future<void> _checkTrialGate() async {
    try {
      await SubscriptionService.fetchMe();
    } catch (_) {
      return; // Offline or backend hiccup — don't force a paywall on a guess.
    }
    if (!mounted) return;
    if (SubscriptionService.cachedTrial?.showPlans == true) {
      await Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => const PaywallScreen()));
      // Whatever happened (paid, or tapped Skip and stayed on Free), the
      // app just continues showing whatever _view already was — this
      // gate doesn't own navigation, it just interrupts it once.
    }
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
      if (id != null) await ApiService.saveFarmerId(id);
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

    final rawCropType = data['cropType']?.toString();
    final hasCrop = classifyCropFamily(rawCropType ?? '', displayName) != CropFamily.none;

    final newField = FieldModel(
      id:             id,
      name:           displayName,
      plotNameForAnalysis: analysisName,
      center:         center,
      polygon:        polygon,
      soilData:       MockData.soilData,
      crop:           rawCropType ?? '',
      hasCrop:        hasCrop,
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

    final deletedName = _fields.firstWhere((f) => f.id == id, orElse: () => _fields.first).name;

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

  // Same 4 presets as add_plot_screen.dart / edit_plot_screen.dart —
  // duplicated a third time rather than refactored to a shared constant,
  // given how small and stable this map is. Needed here specifically to
  // turn the soil TYPE label the edit screen returns back into the
  // sand/silt/clay percentages updatePlotSoil() actually expects.
  static const _soilPresetsForEdit = {
    'Clay':       {'sand': 23, 'silt': 31, 'clay': 46},
    'Sandy Loam': {'sand': 47, 'silt': 22, 'clay': 31},
    'Clay Loam':  {'sand': 29, 'silt': 34, 'clay': 37},
    'Loam':       {'sand': 51, 'silt': 29, 'clay': 20},
  };

  void _editPlot(String id) {
    final field = _fields.firstWhere((f) => f.id == id, orElse: () => _fields.first);
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => EditPlotScreen(
        field: field,
        onSave: ({
          required String name,
          required List<List<double>> polygon,
          required List<double> center,
          required String soilType,
          required double rowSpacingM,
          required double plantSpacingM,
        }) async {
          // Name + boundary — real backend support, confirmed via the
          // same PUT endpoint _renameField already uses successfully.
          final nameOk = await ApiService.renamePlot(id, name, center: center, polygon: polygon);

          // Soil type — real backend support via a PATCH method that
          // existed in the codebase but had never actually been called
          // from any screen until now.
          final preset = _soilPresetsForEdit[soilType] ?? _soilPresetsForEdit['Clay Loam']!;
          final soilOk = await ApiService.updatePlotSoil(
            plotId: id,
            soilType: soilType,
            sand: preset['sand']!, silt: preset['silt']!, clay: preset['clay']!,
          );

          // Spacing — no backend field exists for this at all yet, so
          // this is local-only. Saved here so it's at least remembered
          // for the rest of this install; a full fix needs a real
          // backend field plus loading it back on every plot fetch,
          // neither of which exists yet.
          try {
            final prefs = await SharedPreferences.getInstance();
            await prefs.setDouble('plot_row_spacing_$id', rowSpacingM);
            await prefs.setDouble('plot_plant_spacing_$id', plantSpacingM);
          } catch (_) {}

          if (!mounted) return nameOk && soilOk;
          if (nameOk) {
            setState(() => _fields = _fields.map((f) => f.id == id
                ? f.copyWith(
                    name: name, polygon: polygon, center: center,
                    rowSpacingM: rowSpacingM, plantSpacingM: plantSpacingM,
                  )
                : f).toList());
            DiaryService.log(
              category: DiaryCategory.plot,
              title: 'Plot details updated',
              detail: '$name — soil: $soilType',
            );
          }
          return nameOk && soilOk;
        },
      ),
    ));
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
    // Tapping an alert IS viewing it — mark it dismissed so it doesn't
    // show up again on the next app open. Fire-and-forget; there's
    // nothing useful to do in the UI while this write completes.
    unawaited(ApiService.markAlertsDismissed([alert.id]));
    setState(() {
      _pendingAlert = alert;
      _view         = AppView.dashboard;
    });
  }

  Future<void> _handleLogout() async {
    // Track logout analytics
    await AnalyticsService.logLogout();
    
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
      // A dedicated reserved strip at the very bottom, not just a
      // repositioned overlay — the earlier approach still floated this
      // icon ON TOP of whatever content happened to be there, which
      // could never fully guarantee zero overlap no matter how far down
      // or how small it got. This instead injects extra bottom padding
      // into the screen's own MediaQuery, the same mechanism a device's
      // real safe-area (home-indicator strip) uses — any screen built
      // with SafeArea (which is the norm throughout this app) responds
      // to that by pushing its own content up, leaving this exact strip
      // genuinely blank for the icon to sit in, rather than racing
      // against whatever that screen happens to render near its bottom.
      final mq = MediaQuery.of(context);
      // A bigger reserved strip this time — enough that the icon sits
      // clearly down inside its own blank zone with visible breathing
      // room around it, rather than tucked right against where content
      // now ends.
      const reservedHeight = 96.0;
      return Stack(children: [
        MediaQuery(
          data: mq.copyWith(
            padding: mq.padding.copyWith(bottom: mq.padding.bottom + reservedHeight),
          ),
          child: screen,
        ),
        // ── Global AskO back-to-dashboard button ─────────────────
        // Always visible after login on every screen.
        // Tapping pops all Navigator routes back to the root dashboard.
        // Sits low within its own reserved strip (close to the physical
        // bottom edge, not centered in the middle of the blank zone),
        // so the space directly above content is clearly empty too.
        Positioned(
          bottom: mq.padding.bottom + 10,
          left: 8,
          child: _GlobalAskOBackButton(field: _currentField!),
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
        // Free plan caps at 2 plots total; any paid plan is unlimited.
        // Checked here (the one shared destination all 3 "add a plot"
        // entry points funnel into) rather than at each button, so the
        // limit can't be bypassed by using a different entry point.
        if (_fields.length >= 2 && (SubscriptionService.cachedPlan?.isFree ?? true)) {
          return _PlotLimitReachedScreen(
            onBack: () => setState(() =>
                _view = _fields.isEmpty ? AppView.noPlots : AppView.dashboard),
          );
        }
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
          onSkip: () {
            // Skipping past the feed IS having seen it — mark every alert
            // that was actually shown here as dismissed, the same as
            // tapping one individually does, so none of them come back
            // on the next app open either.
            unawaited(ApiService.markAlertsDismissed(_actionableAlerts.map((a) => a.id)));
            setState(() => _view = AppView.dashboard);
          },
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
          onEditField:     _editPlot,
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
          width: 34,
          height: 34,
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

/// Shown instead of AddPlotScreen once a Free-plan farmer already has 2
/// plots — explains the limit plainly and offers the same upgrade path
/// as every other locked feature, rather than silently refusing to
/// navigate with no explanation.
class _PlotLimitReachedScreen extends StatelessWidget {
  final VoidCallback onBack;
  const _PlotLimitReachedScreen({required this.onBack});

  @override
  Widget build(BuildContext context) {
    final theme = themeForPlan('basic');
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        leading: IconButton(icon: const Icon(Icons.arrow_back_ios_new_rounded, color: AppColors.textDark), onPressed: onBack),
      ),
      body: Center(
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Container(
              width: 72, height: 72,
              decoration: BoxDecoration(color: theme.base.withOpacity(0.12), shape: BoxShape.circle),
              alignment: Alignment.center,
              child: Icon(Icons.layers_rounded, color: theme.base, size: 34),
            ),
            const SizedBox(height: 20),
            const TX("You've reached the Free plan's plot limit",
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: AppColors.textDark)),
            const SizedBox(height: 8),
            const TX('Free lets you track up to 2 plots. Upgrade to add more fields, with no limit on how many.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13.5, color: AppColors.textMedium, height: 1.4)),
            const SizedBox(height: 24),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                style: ElevatedButton.styleFrom(
                  backgroundColor: theme.base, foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 14),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                ),
                onPressed: () => Navigator.of(context).push(MaterialPageRoute(
                    builder: (_) => const PaywallScreen(featureLabel: 'More Plots'))),
                child: const TX('View Plans', style: TextStyle(fontWeight: FontWeight.w800)),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}
