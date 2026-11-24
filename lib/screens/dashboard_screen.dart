import 'dart:async';
import 'dart:convert';
import 'dart:developer' as dev;
import 'dart:math';
import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import 'package:fl_chart/fl_chart.dart';
import 'package:intl/intl.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:geolocator/geolocator.dart';
import '../constants/app_constants.dart';
import '../widgets/common_widgets.dart';
import '../widgets/weather_widgets.dart';
import '../widgets/market_marquee_widget.dart';
import '../widgets/windy_overlay.dart';
import '../widgets/live_environment_overlay.dart';
import '../widgets/rain_overlay.dart';
import '../widgets/weather_alert_banner.dart';
import '../widgets/cluster_fab.dart';
import '../widgets/asko_chatbot.dart';
import '../services/weather_service.dart';
import '../services/plot_layer_api.dart';
import '../services/plot_api_prefetch.dart';
import '../services/soil_param_api.dart';
import '../utils/map_tile_provider.dart';
import 'side_panels.dart';
import 'soil_3d_panel.dart';
import 'carbon_credit_screen.dart';
import 'paywall_screen.dart';
import 'offers_screen.dart';
import 'batch_tracking_screen.dart';
import 'farmer_crop_journey_screen.dart';
import '../services/carbon_credit_service.dart';
import '../widgets/subscription/locked_screen_overlay.dart';
import '../services/subscription_service.dart';
import '../widgets/subscription/upgrade_bottom_sheet.dart';
import 'soil_dashboard_screen.dart';
import '../models/field_marker.dart';
import '../services/field_marker_service.dart';
import '../widgets/field_marker_widgets.dart';
import 'face_auth_screen.dart';
import 'measure_screen.dart';
import '../widgets/api_debug_panel.dart';
import '../main.dart' show appLocale, saveLocale;
import 'ai_recommendation_centre.dart';
import '../constants/app_strings.dart';
import 'insights_screen.dart';
import 'market_storage_screen.dart';
import '../widgets/crop_field_overlay.dart';
import '../services/crop_stage_api.dart';
import '../widgets/farm_bubble_popup.dart';
import '../widgets/animal_popup.dart';
import '../widgets/photo_picker_field.dart';
import 'package:image_picker/image_picker.dart';
import '../services/streak_service.dart';
import '../services/path_log_service.dart';
import '../services/diary_service.dart';
import '../services/todays_plan_service.dart';
import '../services/notification_center_service.dart';
import '../services/notification_service.dart';
import 'notification_center_screen.dart';
import 'diary_calendar_screen.dart';
import '../services/api_service.dart';
import '../services/firebase_live_location_service.dart';
import '../services/crop_suggestion_service.dart';
import '../config/app_env.dart';
import 'alert_feed_screen.dart' show ActionableAlert;
import '../widgets/farmer_animations.dart';
import '../utils/mixpanel_events.dart';

import '../widgets/tx.dart';
class DashboardScreen extends StatefulWidget {
  final FieldModel field;
  final List<FieldModel> fields;
  final List<AlertModel> alerts;
  final String userName;
  final int streak;
  final int longestStreak;
  final bool isNewDayOpen;
  /// True when the farmer just registered — triggers the app tour immediately
  final bool isFirstTime;
  final void Function(String) onSelectField;
  final Future<void> Function(String) onDeleteField;
  final void Function(String, String) onRenameField;
  final void Function(String) onEditField;
  final VoidCallback onAddNewField;
  final void Function(String) onResolveAlert;
  final Future<void> Function() onLogout;
  /// Alert tapped from the feed — dashboard will zoom to it and open the panel
  final ActionableAlert? pendingAlert;
  /// Full list of actionable alerts for AI Recommendation Centre
  final List<ActionableAlert> actionableAlerts;

  const DashboardScreen({
    super.key,
    required this.field,
    required this.fields,
    required this.alerts,
    required this.userName,
    this.streak        = 0,
    this.longestStreak = 0,
    this.isNewDayOpen  = false,
    this.isFirstTime   = false,
    required this.onSelectField,
    required this.onDeleteField,
    required this.onRenameField,
    required this.onEditField,
    required this.onAddNewField,
    required this.onResolveAlert,
    required this.onLogout,
    this.pendingAlert,
    this.actionableAlerts = const [],
  });

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen>
    with TickerProviderStateMixin, WidgetsBindingObserver {

  // ── Static: persists across plot switches within the same app session ──
  static bool _tourDone = false;
  ActivePanel _panel = ActivePanel.none;
  final bool _is3D = false;
  bool _showMapSettings = false;
  String _mapType = 'satellite';
  bool _showProfile     = false;   // profile/settings panel
  bool _loggingOut      = false;
  bool _showStreakToast  = false;  // new-day streak celebration toast
  bool _showCarbonCreditPopup = false; // rice-field carbon credit nudge
  // Farmer's own profile photo — shown on the small avatar button instead
  // of initials once loaded. Kept in sync with _ProfilePanel via the
  // onProfilePhotoChanged callback, so changing the photo there updates
  // this button immediately without needing a fresh fetch.
  String? _profilePhotoUrl;
  final MapController _mapCtrl    = MapController();
  StreamSubscription<MapEvent>? _mapSyncSub;
  Timer? _miniMapSyncDebounce;
  /// Mini-map inset visibility — torn down before layer state to avoid FlutterMap crash.
  bool _showMiniMapInset = false;

  // ── Cinema mode (double-tap My Land) — hides all UI chrome ───────────
  bool _cinemaMode = false;
  late AnimationController _cinemaCtrl;
  late Animation<Offset> _slideLeft;   // left-side elements slide out left
  late Animation<Offset> _slideRight;  // right-side elements slide out right
  late Animation<double> _fadeTop;     // marquee fades + slides up

  /// True while a FARM STATUS layer (GROWTH/WATER/SOIL/PESTS) is on the map.
  bool get _farmStatusLayerActive => _plotAnalysisTileUrls.isNotEmpty;

  LatLng? _userPos;

  // Navigation target selected by the farmer (a field mark).  This is kept
  // as geographic coordinates, never as a screen Offset, so it remains
  // locked to the exact map position through pan/zoom.
  FieldMarker? _navigationTargetMarker;
  double? _navigationDistanceM;

  bool _showingUserLoc = false; // toggles between user location and field
  double _bearing = 0;
  double _deviceHeading = 0; // device compass heading (like Google Maps arrow)
  bool _isMoving = false;     // true when walking speed > 0.5 m/s
  String? _distance;
  double? _lastFixAccuracyM;  // horizontal accuracy (m) of the last accepted GPS fix
  DateTime? _lastFixTime;     // when that fix was accepted — used to compute implied speed

  // ── Auto GPS path recording — last 5 paths ───────────────────────
  // Points accumulate whenever the user moves. After _pathIdleSeconds of
  // no movement (speed < 0.5 m/s) the session is saved automatically.
  final List<LatLng> _currentGpsPath = [];
  DateTime? _lastMovementTime;
  static const int _pathIdleSeconds = 60;  // save after 60s of stillness
  static const double _pathMinDistM  = 50; // only save if path > 50m
  final int _autoPathCounter = 0;

  // ── Manual "Start Path / End Path" recording (from Profile panel) ────
  // While active, GPS fixes accumulate here instead of the auto-idle
  // recorder above, so the user gets an explicit, deliberate recording
  // with its own start time, live distance, and an explicit end point.
  bool _manualPathRecording = false;
  DateTime? _manualPathStart;
  double _manualPathDistance = 0.0;
  final List<LatLng> _manualPathPoints = [];

  // ── Footprint trail ──────────────────────────────────────────────
  final List<LatLng> _footprintTrail = [];
  final List<double> _footprintOpacity = [];
  static const int _maxFootprints = 200; // max trail length (longer history)

  // ── Weather ──────────────────────────────────────────────────────
  WeatherData? _weather;
  double? _cropOTempC; // canonical displayed temperature from CropO
  int _unreadNotifCount = 0;
  Timer? _notifPollTimer;
  bool _weatherLoading = true;
  bool _showDebug = false;       // API debug panel

  // ── Water remain badge (GET /water-remain-per-day) ───────────────
  double? _waterRemainLiters;
  bool _waterRemainLoading = false;

  // ── Field score badge (GET /field_score?plot_name=X) ─────────────
  double? _fieldScore;
  bool _fieldScoreLoading = false;
  int    _fieldScoreFetchGen = 0;

  // ── Grape stage shortcut under the active-field name ──────────────
  // Grapes-only (see DiaryCalendarScreen._plotIsGrapes for the same
  // check) — a short "current stage" label that deep-links straight
  // into the Stages tab of the calendar when tapped.
  String? _grapeStageLabel;
  int     _grapeStageFetchGen = 0;

  bool get _isGrapesField =>
      classifyCropFamily(widget.field.crop, widget.field.name) == CropFamily.grape;

  Future<void> _loadGrapeStageSummary() async {
    if (!_isGrapesField) {
      if (mounted) setState(() => _grapeStageLabel = null);
      return;
    }
    final gen = ++_grapeStageFetchGen;
    final plotName = widget.field.plotNameForAnalysis.trim().isNotEmpty
        ? widget.field.plotNameForAnalysis.trim()
        : widget.field.name.trim();
    try {
      final result = await CropStageApi.fetchStages(plotName: plotName);
      if (!mounted || gen != _grapeStageFetchGen) return;
      setState(() => _grapeStageLabel = result.titleText);
    } catch (_) {
      // Silent on the dashboard shortcut -- the full Stages tab already
      // shows a real error if the farmer taps through, no need to clutter
      // this small label with one too.
      if (mounted && gen == _grapeStageFetchGen) setState(() => _grapeStageLabel = null);
    }
  }

  // ── Cluster FAB state ─────────────────────────────────────────
  String? _openCluster; // 'ai_help' | 'farm_board' | 'map_layers' | null
  bool _showClusterFabs = false; // gear/cross toggle: false = hidden, true = visible

  // Single-FAB cycle: which cluster the green-house FAB currently represents.
  // 0 = AI HELP, 1 = FARM BOARD, 2 = FARM STATUS. Double-tap advances it.
  final List<String> _clusterCycle = const ['ai_help', 'farm_board', 'map_layers'];
  int _activeClusterIdx = 0;
  String get _activeClusterKey => _clusterCycle[_activeClusterIdx];

  void _cycleActiveCluster() {
    setState(() {
      _activeClusterIdx = (_activeClusterIdx + 1) % _clusterCycle.length;
      // Switching cluster collapses any open options for the previous one.
      _openCluster = null;
      _showClusterFabs = true; // keep cluster row visible
    });
  }

  /// Toggle map between the user's current location and their plot/field.
  /// Used by the FAB "My Field" item AND the bottom-bar AskO icon.
  void _toggleUserLocation() {
    setState(() => _showingUserLoc = !_showingUserLoc);
    if (_showingUserLoc) {
      if (_userPos != null) _mapCtrl.move(_userPos!, 18);
    } else {
      final poly = widget.field.polygon
          .map((p) => LatLng(p[0], p[1])).toList();
      if (poly.length >= 3) {
        final lats = poly.map((p) => p.latitude).toList();
        final lngs = poly.map((p) => p.longitude).toList();
        _mapCtrl.fitCamera(CameraFit.bounds(
          bounds: LatLngBounds(
            LatLng(lats.reduce((a, b) => a < b ? a : b),
                   lngs.reduce((a, b) => a < b ? a : b)),
            LatLng(lats.reduce((a, b) => a > b ? a : b),
                   lngs.reduce((a, b) => a > b ? a : b)),
          ),
          padding: const EdgeInsets.all(80), maxZoom: 22));
      } else {
        _mapCtrl.move(
          LatLng(widget.field.center[0], widget.field.center[1]), 18);
      }
    }
  }


  // ── Crop visualization (maize tiles, vector crops, etc.) ──────
  final bool _showCrops = true;

  /// Railway analysis raster overlays (GROWTH / WATER / SOIL / PESTS tile URLs)
  static const _plotLayerOrder = ['GROWTH', 'WATER', 'SOIL', 'PESTS'];
  final Map<String, String> _plotAnalysisTileUrls = {};
  PlotLayerResponse? _activePlotLayerResponse;
  bool _showLayerTiles = false;
  Timer? _layerTileRevealTimer;

  // ── Live environment animations ────────────────────────────────
  late AnimationController _pulseCtrl;
  late AnimationController _fenceBreatheCtrl; // glowing fence "breathing" pulse
  late AnimationController _scanCtrl; // "AI scanning" sweep while a Farm Status layer loads

  // ── Main map field-data popup ────────────────────────────────────
  bool _showFieldPopup    = false;
  DateTime _lastInteractionTime = DateTime.now();  // for 1-min idle check

  // ── Field markers (well, pump, tree, etc.) — loaded per-plot from
  // on-device storage; see FieldMarkerService.
  List<FieldMarker> _fieldMarkers = [];
  // Alert pin — shown on map when farmer taps an alert card
  LatLng? _alertPinPos;
  String? _alertPinType;
  String? _alertMsg;  // pest|water|soil|growth|weather|harvest
  bool _loadingFieldPopup = false;
  Map<String, String> _fieldPopupValues = {};
  // Pre-fetched compact values (icon → numeric string) ready before tap
  Map<String, String> _bgValues = {};
  bool _bgFetching = false;
  bool _bgReady    = false;
  /// Incremented on plot switch — stale API responses are ignored.
  int _bgFetchGen = 0;
  int _waterFetchGen = 0;
  int _layerFetchGen = 0;
  Timer? _layerPreviewAutoLockTimer;
  // Tap position for the floating popup
  Offset _popupTapPos = Offset.zero;
  int _popupShowGen = 0;
  // Tapped lat/lng for pixel-status API call
  LatLng? _popupTapLatLng;
  Timer? _popupDismissTimer;
  // Dynamic engagement popup — new comic bubble system
  Timer? _engageTimer;
  Timer? _layerReminderTimer;   // fires 10 min after a layer is applied
  FarmBubbleConfig? _bubbleConfig;
  // ── Pixel-status live data for the tapped point ──────────────────
  Map<String, dynamic>? _plotPixelGrid;
  bool _plotPixelGridLoading = false;
  int _plotPixelGridGen = 0;
  PixelStatusResult? _pixelStatus;
  bool _pixelStatusLoading = false;
  String? _pixelStatusError;
  LatLng? _lastPixelTap; // prevents refetch when tapping same spot


  // ── DRONE / CINEMATIC VIEW ────────────────────────────────────────
  bool   _droneMode    = false;
  final double _droneBearing = 30.0;
  double _droneTilt    = 0.38;   // Google-Maps-like 22° (0.38 rad). Slider: 0→0.62
  AnimationController? _flightAnim;
  double _fLat = 0, _fLng = 0, _fZoom = 2, _fRot = 0;
  double _tLat = 0, _tLng = 0, _tZoom = 18, _tRot = 0;

  // ── Farmer animation states ───────────────────────────────────────
  bool _showFarmerSplash   = true;   // walk-in splash on open
  bool _showFarmerGreeting = false;  // hi bubble from bottom bar
  bool _showAppTour        = false;  // app tour
  final bool _showPostTourAnim   = false;  // health GIF shown 2-3s after tour ends
  bool _showTodaysPlanIntro = false; // Today's Plan card shown once, right after tour

  // ── Tour spotlight GlobalKeys — used to get exact render positions ─
  final GlobalKey _tourKeyActiveField = GlobalKey();
  final GlobalKey _tourKeyWeather     = GlobalKey();
  final GlobalKey _tourKeyGear        = GlobalKey();
  final GlobalKey _tourKeyAiHelp      = GlobalKey();
  final GlobalKey _tourKeyFarmBoard   = GlobalKey();
  final GlobalKey _tourKeyMapLayers   = GlobalKey();
  final GlobalKey _tourKeyMyLands     = GlobalKey();
  final GlobalKey _tourKeyDroneView    = GlobalKey();
  final GlobalKey _tourKeyLeftFab      = GlobalKey();
  final GlobalKey _tourKeyAskO         = GlobalKey();
  final GlobalKey _tourKeyAssist       = GlobalKey();

  // ── Google Earth zoom-in animation ───────────────────────────────
  late AnimationController _zoomInCtrl;
  late Animation<double>   _zoomAnim;
  late Animation<double>   _latAnim;
  late Animation<double>   _lngAnim;
  bool _zoomInDone = false;
  /// False during Earth fly-in / fit-bounds so stray pointer events do not
  /// open Field Stats or call /pixel-status on first dashboard paint.
  bool _mapTapsEnabled = false;
  Timer? _mapTapEnableTimer;
  LatLng? _zoomTarget;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    // ✅ MIXPANEL: Track dashboard screen view
    _trackDashboardView();
    _cinemaCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 320));
    _slideLeft  = Tween<Offset>(begin: Offset.zero, end: const Offset(-1.5, 0))
        .animate(CurvedAnimation(parent: _cinemaCtrl, curve: Curves.easeInOut));
    _slideRight = Tween<Offset>(begin: Offset.zero, end: const Offset(1.5, 0))
        .animate(CurvedAnimation(parent: _cinemaCtrl, curve: Curves.easeInOut));
    _fadeTop    = Tween<double>(begin: 1.0, end: 0.0)
        .animate(CurvedAnimation(parent: _cinemaCtrl, curve: Curves.easeInOut));
    unawaited(FirebaseLiveLocationService.instance.init());
    // Warm the feature-lock cache so most requireFeature() checks (chatbot,
    // etc.) resolve instantly from cache instead of a network round-trip
    // on the very first tap.
    unawaited(_warmSubscriptionCache());
    _startLocationWatch();
    // Fetch weather for the field center immediately
    _fetchWeather(widget.field.center[0], widget.field.center[1]);
    _fetchWaterRemain();
    _loadFieldMarkers();
    ApiService.getFarmerProfile().then((profile) {
      if (mounted && profile != null) {
        setState(() => _profilePhotoUrl = profile['profile_picture_url']?.toString());
      }
    });
    _fetchFieldScore();
    _loadGrapeStageSummary();
    _refreshUnreadCount();
    // Keeps the bell badge live while the dashboard stays open — otherwise
    // a new quotation/booking update would only ever show up on the next
    // full app restart.
    _notifPollTimer = Timer.periodic(const Duration(seconds: 45), (_) => _refreshUnreadCount());

    // ── Drone view flight animation ───────────────────────────────
    _flightAnim = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1800),
    )..addListener(_onFlightTick);

    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 3),
    )..repeat(reverse: true);

    _fenceBreatheCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2200),
    )..repeat(reverse: true);

    _scanCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1900),
    );

    // Google Earth zoom-in — 5-second fly-in from whole earth to field
    _zoomTarget = LatLng(widget.field.center[0], widget.field.center[1]);
    _zoomInCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 8500),
    );
    // Zoom: starts at 2 (whole earth), ends at 18 (field level)
    // Uses a custom easeIn curve — slow at start, accelerates as it "falls"
    _zoomAnim = Tween<double>(begin: 2.0, end: 18.0).animate(
      CurvedAnimation(parent: _zoomInCtrl,
          curve: const _EarthZoomCurve()),
    );
    // Lat/Lng: fly from near (0,0) centre of earth toward the field
    _latAnim = Tween<double>(
      begin: 20.5937,  // India geographic centre
      end:   widget.field.center[0],
    ).animate(CurvedAnimation(parent: _zoomInCtrl,
        curve: const Interval(0.20, 1.0, curve: Curves.easeInOutCubic)));
    _lngAnim = Tween<double>(
      begin: 78.9629,  // India geographic centre
      end:   widget.field.center[1],
    ).animate(CurvedAnimation(parent: _zoomInCtrl,
        curve: const Interval(0.20, 1.0, curve: Curves.easeInOutCubic)));

    // Trigger the fly-in after the map is ready
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _startZoomIn(widget.field);
      // Sync mini-map to main map only while a layer is active.
      _mapSyncSub = _mapCtrl.mapEventStream.listen(_onMainMapStreamEvent);
    });

    WidgetsBinding.instance.addPostFrameCallback((_) {
      _scheduleBgBarWarm();
      _loadPlotPixelGrid();
    });

    // Show streak celebration toast on the first frame if this is a new day open
    if (widget.isNewDayOpen && widget.streak > 0) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          setState(() => _showStreakToast = true);
          Future.delayed(const Duration(seconds: 4), () {
            if (mounted) setState(() => _showStreakToast = false);
          });
        }
      });
    }

    // Nudge toward the Carbon Credit calculator on rice fields — shown a
    // few seconds after load (after the streak toast has had its moment),
    // and only when this field is actually recognised as rice, so it
    // never shows up as a confusing non-sequitur on other crops.
    if (classifyCropFamily(widget.field.crop, widget.field.name) == CropFamily.rice) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        Future.delayed(const Duration(seconds: 3), () {
          if (mounted) setState(() => _showCarbonCreditPopup = true);
        });
      });
    }

    // ── Handle alert tap — zoom to exact plant-level hotspot + show pin ──
    if (widget.pendingAlert != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        Future.delayed(const Duration(milliseconds: 600), () {
          if (!mounted) return;
          final a = widget.pendingAlert!;

          if (a.hotspotLat != null && a.hotspotLng != null) {
            final pinPos = LatLng(a.hotspotLat!, a.hotspotLng!);
            setState(() {
              _alertPinPos  = pinPos;
              _alertPinType = a.type;
              _alertMsg     = '${a.title} — ${a.message}';
            });
            _mapCtrl.move(pinPos, 22.0);
          } else if (a.polygon.isNotEmpty) {
            final lats = a.polygon.map((p) => p[0]).toList();
            final lngs = a.polygon.map((p) => p[1]).toList();
            _mapCtrl.fitCamera(CameraFit.bounds(
              bounds: LatLngBounds(
                LatLng(lats.reduce(min), lngs.reduce(min)),
                LatLng(lats.reduce(max), lngs.reduce(max)),
              ),
              padding: const EdgeInsets.all(40),
              maxZoom: 22,
            ));
          }
        });
      });
    }

    // ── Dynamic engagement popups every 10-30 seconds ────────────────
    _scheduleNextEngagePopup();

    // ── Farmer greeting bubble — show 4s after splash vanishes ───────
    // Only show greeting when tour is NOT shown
    if (!widget.isFirstTime) {
      Future.delayed(const Duration(milliseconds: 4500), () {
        if (mounted) setState(() => _showFarmerGreeting = true);
      });
    }

    // ── App tour — shows ONCE per app launch, not on every plot switch ────
    if (!_tourDone) {
      Future.delayed(const Duration(milliseconds: 3500), () {
        if (mounted) {
          setState(() {
          _showFarmerSplash   = false;
          _showFarmerGreeting = false;
          _showAppTour        = true;
          _tourDone           = true;
        });
        }
      });
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) {
      unawaited(_warmSubscriptionCache());
    }
  }

  // Called by tour when it reaches the gear/cluster steps — auto-opens FABs
  void _tourOpenClusterFabs() {
    if (mounted) setState(() => _showClusterFabs = true);
  }

  void _tourCloseClusterFabs() {
    if (mounted) setState(() { _showClusterFabs = false; _openCluster = null; });
  }

  void _scheduleNextEngagePopup() {
    _engageTimer = Timer(const Duration(seconds: 20), () {
      if (!mounted) return;
      // Only show if user has been idle (no interaction) for at least 20s
      final idleSecs = DateTime.now().difference(_lastInteractionTime).inSeconds;
      if (idleSecs >= 19) {
        _showEngagePopup();
      }
      _scheduleNextEngagePopup();
    });
  }

  void _showEngagePopup() {
    // ── Never show popups during the app tour or splash ──────────────
    if (_showAppTour || _showFarmerSplash) return;
    // ── Don't interrupt if user is actively using any feature ─────────
    if (_showProfile || _showMapSettings) return;
    if (_openCluster != null || _showClusterFabs) return;
    if (_farmStatusLayerActive) return;
    // Double-check idle time (at least 16s without interaction)
    if (DateTime.now().difference(_lastInteractionTime).inSeconds < 16) return;
    final rng  = Random();
    final crop = widget.field.crop.isNotEmpty ? widget.field.crop : 'your crop';

    final messages = [
      // ── Weather → appears below active field badge ─────────────────
      FarmBubbleConfig(
        id: 'weather_${DateTime.now().millisecondsSinceEpoch}',
        icon: Icons.wb_sunny_rounded,
        accentColor: const Color(0xFFF57C00),
        typeLabel: 'Weather',
        title: '${(_cropOTempC ?? _weather?.tempC)?.toStringAsFixed(0) ?? '—'}°C — Check Forecast',
        message: tr('Tap to see humidity, wind, and 7-day weather for your field.'),
        ctaLabel: 'View Forecast',
        onCta: _openWeatherSheet,
        source: BubbleSource.weather,
        gifAsset: 'assets/images/animals/duck.gif',
      ),

      // ── Water uptake → from FARM STATUS ────────────────────────────
      FarmBubbleConfig(
        id: 'water_${DateTime.now().millisecondsSinceEpoch}',
        icon: Icons.water_drop_rounded,
        accentColor: const Color(0xFF0288D1),
        typeLabel: 'Irrigation',
        title: 'Soil Moisture Low',
        message: tr('Water uptake dropping — tap to open soil moisture layer.'),
        ctaLabel: 'Open Water Layer',
        onCta: () => _openEngageLayer('WATER'),
        source: BubbleSource.farmStatus,
      ),

      // ── Pest → from FARM STATUS ─────────────────────────────────────
      FarmBubbleConfig(
        id: 'pest_${DateTime.now().millisecondsSinceEpoch}',
        icon: Icons.bug_report_rounded,
        accentColor: const Color(0xFFE53935),
        typeLabel: 'Pest Risk',
        title: 'Pest Activity Detected',
        message: tr('High-risk zone found near field boundary. Tap to open pest layer.'),
        ctaLabel: 'Open Pest Layer',
        onCta: () => _openEngageLayer('PESTS'),
        source: BubbleSource.farmStatus,
        gifAsset: 'assets/images/animals/female_chicken.gif',
      ),

      // ── Growth → from FARM STATUS ───────────────────────────────────
      FarmBubbleConfig(
        id: 'growth_${DateTime.now().millisecondsSinceEpoch}',
        icon: Icons.eco_rounded,
        accentColor: const Color(0xFF2E7D32),
        typeLabel: 'Growth',
        title: 'Canopy Stress Alert',
        message: '${tr('Growth stress detected in your ')}$crop${tr(' plot. Tap to view.')}',
        ctaLabel: 'Open Growth Layer',
        onCta: () => _openEngageLayer('GROWTH'),
        source: BubbleSource.farmStatus,
        gifAsset: 'assets/images/animals/lamb.gif',
      ),

      // ── Soil moisture → from FARM STATUS ────────────────────────────
      FarmBubbleConfig(
        id: 'soil_${DateTime.now().millisecondsSinceEpoch}',
        icon: Icons.terrain_rounded,
        accentColor: const Color(0xFF8D6E63),
        typeLabel: 'Soil',
        title: 'Moisture Dropped 1%',
        message: tr('Soil moisture below optimal range. Open soil layer to check.'),
        ctaLabel: 'Open Soil Layer',
        onCta: () => _openEngageLayer('SOIL'),
        source: BubbleSource.farmStatus,
        gifAsset: 'assets/images/animals/rabbit.gif',
      ),

      // ── Market price → from live mandi marquee ──────────────────────
      FarmBubbleConfig(
        id: 'mandi_${DateTime.now().millisecondsSinceEpoch}',
        icon: Icons.trending_up_rounded,
        accentColor: const Color(0xFF43A047),
        typeLabel: 'Mandi Prices',
        title: '$crop Price Update',
        message: tr('Latest mandi rates updated for your region. Tap to check.'),
        ctaLabel: 'Check Rates',
        onCta: () => setState(() => _panel = ActivePanel.market),
        source: BubbleSource.market,
        gifAsset: 'assets/images/animals/male_chicken.gif',
      ),

      // ── Chatbot → from AI HELP ──────────────────────────────────────
      FarmBubbleConfig(
        id: 'ai_${DateTime.now().millisecondsSinceEpoch}',
        icon: Icons.chat_bubble_rounded,
        accentColor: const Color(0xFF1565C0),
        typeLabel: 'CropO Assistant',
        title: 'Ask CropO',
        message: '${tr('Get personalised advice for ')}$crop${tr(' in Hindi, Marathi or English.')}',
        ctaLabel: 'Open Chat',
        onCta: () => showModalBottomSheet(
          context: context,
          isScrollControlled: true,
          backgroundColor: Colors.transparent,
          builder: (_) => SubscriptionService.isFeatureActive('ai_chatbot')
              ? AskOSheet(
                  field: widget.field,
                  weather: _weather,
                  alerts: widget.actionableAlerts,
                )
              : lockedChatSheet(context, featureLabel: 'AI Chatbot'),
        ),
        source: BubbleSource.aiHelp,
      ),

      // ── AI Camera scan → from AI HELP ───────────────────────────────
      FarmBubbleConfig(
        id: 'aicam_${DateTime.now().millisecondsSinceEpoch}',
        icon: Icons.camera_enhance_outlined,
        accentColor: const Color(0xFF7B1FA2),
        typeLabel: 'CropO Vision',
        title: 'Scan Your Crop',
        message: '${tr('Point camera at your ')}$crop${tr(' and let CropO detect disease or pests instantly.')}',
        ctaLabel: 'Open CropO Camera',
        onCta: () => _pushFullScreen(context, AiRecommendationCentre(
            field: widget.field,
            alerts: widget.actionableAlerts,
            onClose: () => Navigator.of(context).pop())),
        source: BubbleSource.aiCam,
      ),

      // ── Farm insights → from FARM BOARD ─────────────────────────────
      FarmBubbleConfig(
        id: 'insights_${DateTime.now().millisecondsSinceEpoch}',
        icon: Icons.map_rounded,
        accentColor: const Color(0xFF00897B),
        typeLabel: 'Field Insights',
        title: 'Explore Your Field',
        message: tr('Detailed soil, growth and irrigation analytics ready to view.'),
        ctaLabel: 'Open Insights',
        onCta: () => _pushFullScreen(context, InsightsFullScreen(
            soilData: widget.field.soilData,
            fieldLat: widget.field.center[0],
            fieldLon: widget.field.center[1],
            plotName: widget.field.plotNameForAnalysis,
            field: widget.field,
            actionableAlerts: widget.actionableAlerts)),
        source: BubbleSource.farmBoard,
        gifAsset: 'assets/images/animals/sheep.gif',
      ),
    ];

    final pick = messages[rng.nextInt(messages.length)];
    setState(() {
      _bubbleConfig = pick.copyWith(
        onDismiss: () {
          if (mounted) setState(() => _bubbleConfig = null);
        },
      );
    });
  }

  String _windDirLabel() {
    final deg = _weather?.windDeg ?? 270.0;
    const dirs = ['N','NNE','NE','ENE','E','ESE','SE','SSE',
                   'S','SSW','SW','WSW','W','WNW','NW','NNW'];
    return dirs[(deg / 22.5).round() % 16];
  }

  // ─── Live weather readout — fully transparent, floats over the map ───────
  // Replaces the old wind-toggle button: date header, big temperature on the
  // left, wind / humidity / solar readings stacked on the right.
  Widget _buildWeatherReadout() {
    final w = _weather;
    final tempLabel = _cropOTempC != null ? '${_cropOTempC!.toStringAsFixed(1)}°C' : '--°C';
    final windLabel = w != null ? '${w.windSpeedMs.toStringAsFixed(1)} m/s' : '-- m/s';
    final rhLabel = w != null ? 'RH ${w.humidity}%' : 'RH --%';
    final solarLabel = w != null ? w.solarRadiationLabel : '-- W/m²';
    final dateLabel = DateFormat('EEEE, MMMM d, y').format(DateTime.now());

    Widget shadowText(String text, {required double size, required FontWeight weight, Color color = Colors.white}) {
      return TX(text, style: TextStyle(
        fontSize: size, fontWeight: weight, color: color,
        shadows: [Shadow(color: Colors.black.withOpacity(0.45), blurRadius: 8, offset: const Offset(0, 1))],
      ));
    }

    Widget statRow(IconData icon, String label) => Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 13, color: Colors.white.withOpacity(0.9), shadows: [
          Shadow(color: Colors.black.withOpacity(0.45), blurRadius: 6),
        ]),
        const SizedBox(width: 5),
        shadowText(label, size: 12.5, weight: FontWeight.w600),
      ]),
    );

    return SizedBox(
      width: 260,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
        shadowText(dateLabel, size: 12.5, weight: FontWeight.w600, color: Colors.white.withOpacity(0.85)),
        const SizedBox(height: 6),
        Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
          Flexible(
            flex: 5,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: shadowText(tempLabel, size: 34, weight: FontWeight.w800),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            flex: 6,
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, mainAxisSize: MainAxisSize.min, children: [
              if (w != null)
                _AnimatedWindFlow(
                  windSpeedMs: w.windSpeedMs,
                  windFromDeg: w.windDeg,
                  textStyle: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Colors.white),
                )
              else
                statRow(Icons.air_rounded, windLabel),
              statRow(Icons.water_drop_outlined, rhLabel),
              statRow(Icons.wb_sunny_outlined, solarLabel),
            ]),
          ),
        ]),
      ]),
    );
  }

  // Fetch the analysis layer and apply the tile heatmap to the map
  // This is exactly what the FARM STATUS cluster buttons do
  String? _featureCodeForLayer(String layerLabel) {
    switch (layerLabel) {
      case 'WATER': return 'layer_water';
      case 'PESTS': return 'layer_pest';
      case 'GROWTH': return 'layer_growth';
      case 'SOIL': return 'layer_soil';
      default: return null;
    }
  }

  /// Gate for the map-overlay layers (Growth/Water/Pest/Soil tinting the
  /// whole field green on the map) — runs every time this layer is
  /// opened, not just once a day. The underlying tile/response data is
  /// already warmed into ApiResponseCache by PlotApiPrefetch at login,
  /// so repeat previews reuse that cached data rather than hitting the
  /// network fresh each time. Same overlay-can't-be-wrapped situation as
  /// TimedLayerPreview's doc comment — this can't reuse that component
  /// directly since it's spread across a PolygonLayer + GEE tile overlay
  /// + crop icons, not one child widget.
  /// Returns true if the caller should proceed to actually fetch/show
  /// the layer; false means it's locked and this method has already
  /// shown the upgrade prompt.
  Future<bool> _gateLayerPreview(String layerLabel) async {
    final featureCode = _featureCodeForLayer(layerLabel);
    if (featureCode == null || SubscriptionService.isFeatureActive(featureCode)) return true;
    if (!mounted) return false;
    await showUpgradeBottomSheet(
      context,
      featureCode: featureCode,
      requiredPlan: paywallPlanCode(kFeatureRequiredPlan[featureCode]),
    );
    return SubscriptionService.isFeatureActive(featureCode);
  }

  Future<void> _openEngageLayer(String layerLabel) async {
    if (!await _gateLayerPreview(layerLabel)) return;
    if (!mounted) return;
    final gen = ++_layerFetchGen;
    final fieldId = widget.field.id;
    final plot  = widget.field.plotNameForAnalysis;
    if (plot.isEmpty) return;
    final today = DateTime.now().toString().split(' ')[0];

    try {
      PlotLayerResponse res;
      switch (layerLabel) {
        case 'PESTS':
          res = await PlotLayerApi.fetchPest(plot, today);
          break;
        case 'SOIL':
          res = await PlotLayerApi.fetchSoil(plot, today);
          break;
        case 'WATER':
          res = await PlotLayerApi.fetchWater(plot);
          break;
        case 'GROWTH':
          res = await PlotLayerApi.fetchGrowth(plot);
          break;
        default: return;
      }

      final url = res.normalizedTileUrl;
      if (url == null || url.isEmpty) return;

      if (mounted &&
          gen == _layerFetchGen &&
          fieldId == widget.field.id) {
        setState(() {
          _plotAnalysisTileUrls.clear();
          _plotAnalysisTileUrls[layerLabel] = url;
          _activePlotLayerResponse = res;
          _showLayerTiles = false;
          _showMiniMapInset = true;
          _clearFieldPixelPopup();
        });
        _scheduleLayerTileReveal();
        final bounds = res.aoiBounds;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _plotAnalysisTileUrls.isEmpty) return;
          if (bounds != null) {
            _mapCtrl.fitCamera(CameraFit.bounds(
              bounds: bounds,
              padding: const EdgeInsets.all(48),
              maxZoom: 18,
            ));
          } else {
            final center = LatLng(
              widget.field.center[0],
              widget.field.center[1],
            );
            final zoom = _mapCtrl.camera.zoom.round().clamp(10, 18);
            _mapCtrl.move(center, zoom.toDouble());
          }
        });
      }
    } catch (e) {
      dev.log('_openEngageLayer $layerLabel error: $e');
    }
  }

  // ══════════════════════════════════════════════════════════════════════
  //  DRONE / CINEMATIC CAMERA
  //  flutter_map has no native tilt.  We achieve the effect by:
  //   1. Applying Matrix4 perspective + rotateX to the FlutterMap widget.
  //   2. Using moveAndRotate() for bearing so tiles rotate on-map (not CSS).
  //   3. Animating with a custom AnimationController for cinematic easing.
  //  Flutter's hit-test infrastructure applies the inverse transform during
  //  gesture dispatch, so onTap / pan / pinch all remain correct.
  // ══════════════════════════════════════════════════════════════════════

  /// Called every frame during a flight animation.
  void _onFlightTick() {
    if (!mounted) return;
    final t = Curves.easeInOutCubic.transform(_flightAnim!.value);
    final lat  = _fLat  + (_tLat  - _fLat)  * t;
    final lng  = _fLng  + (_tLng  - _fLng)  * t;
    final zoom = _fZoom + (_tZoom - _fZoom) * t;
    final rot  = _fRot  + (_tRot  - _fRot)  * t;
    _mapCtrl.moveAndRotate(LatLng(lat, lng), zoom, rot);
  }

  /// Smooth cinematic flight to [target].
  /// [zoom] defaults to 18.5 for drone view, 17 for flat.
  /// [bearing] is the map rotation in degrees (30 = slight diagonal).
  /// If [enableDrone] is true the perspective tilt is also activated.
  void _flyToPoint(LatLng target, {
    double zoom     = 18.5,
    double bearing  = 30.0,
    bool   enableDrone = true,
  }) {
    final cam = _mapCtrl.camera;
    _fLat  = cam.center.latitude;
    _fLng  = cam.center.longitude;
    _fZoom = cam.zoom;
    _fRot  = cam.rotation;
    _tLat  = target.latitude;
    _tLng  = target.longitude;
    _tZoom = zoom;
    _tRot  = bearing;

    if (enableDrone && !_droneMode) {
      setState(() => _droneMode = true);
    }
    _flightAnim!
      ..duration = const Duration(milliseconds: 1800)
      ..reset()
      ..forward();
  }

  /// Exit drone view — smoothly level the camera and reset rotation.
  void _toggleCinemaMode() {
    setState(() => _cinemaMode = !_cinemaMode);
    if (_cinemaMode) {
      _cinemaCtrl.forward();
    } else {
      _cinemaCtrl.reverse();
    }
  }

  void _exitDroneView() {
    final cam = _mapCtrl.camera;
    _fLat  = cam.center.latitude;
    _fLng  = cam.center.longitude;
    _fZoom = cam.zoom;
    _fRot  = cam.rotation;
    _tLat  = _fLat;
    _tLng  = _fLng;
    _tZoom = _fZoom;
    _tRot  = 0.0;  // level north
    setState(() => _droneMode = false);
    _flightAnim!
      ..duration = const Duration(milliseconds: 900)
      ..reset()
      ..forward();
  }

  /// Build the Matrix4 for perspective tilt.
  /// Uses Alignment.center so the farm stays centered while tilting.
  /// Perspective 0.0007 keeps all tiles visible (no behind-camera clipping).
  Matrix4 _droneMatrix() => Matrix4.identity()
      ..setEntry(3, 2, 0.0007)
      ..rotateX(-_droneTilt);

  void _openWeatherSheet() {
    if (_weather == null) {
      _fetchWeather(widget.field.center[0], widget.field.center[1]);
      return;
    }
    DiaryService.log(
      category: DiaryCategory.weather,
      title: 'Checked weather',
      detail: '${(_cropOTempC ?? _weather!.tempC).round()}°C, ${_weather!.description}, '
          'humidity ${_weather!.humidity}%',
      value: _cropOTempC ?? _weather!.tempC,
      unit: '°C',
    );
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _WeatherForecastSheet(
        weather: _weather!,
        plotName: widget.field.plotNameForAnalysis,
        fieldLat: widget.field.center[0],
        fieldLon: widget.field.center[1],
        initialCropOTempC: _cropOTempC,
      ),
    );
  }


  Future<void> _fetchWeather(double lat, double lon, {bool forceRefresh = false}) async {
    // OpenWeather remains the source for humidity, wind and condition/icon.
    // CropO is the single source for every temperature displayed in the UI.
    final results = await Future.wait([
      WeatherService.fetchByCoords(lat, lon, forceRefresh: forceRefresh),
      TemperatureApi.fetch(lat, lon, forceRefresh: forceRefresh),
    ]);
    final data = results[0] as WeatherData?;
    final crop = results[1] as TempForecastResult?;
    final cropTemp = crop?.currentTemperatureC ?? data?.tempC;
    if (mounted) {
      setState(() {
      _weather = data;
      _cropOTempC = cropTemp;
      _weatherLoading = false;
    });
    }
    if (data != null) {
      NotificationCenterService.refreshAll(weather: data)
          .then((_) => _refreshUnreadCount());
    }
  }

  Future<void> _refreshUnreadCount() async {
    final count = await NotificationCenterService.unreadCount();
    if (mounted) setState(() => _unreadNotifCount = count);
    unawaited(NotificationService.instance.pollDiaryInbox());
  }

  Future<void> _fetchWaterRemain() async {
    final gen = ++_waterFetchGen;
    final fieldId = widget.field.id;
    final plot = widget.field.plotNameForAnalysis.trim();
    if (plot.isEmpty) return;
    if (mounted) setState(() => _waterRemainLoading = true);
    try {
      final liters = await WaterRemainApi.fetchLiters(plotName: plot);
      if (!mounted || gen != _waterFetchGen || fieldId != widget.field.id) {
        return;
      }
      setState(() {
        _waterRemainLiters = liters;
        _waterRemainLoading = false;
      });
    } catch (_) {
      if (!mounted || gen != _waterFetchGen || fieldId != widget.field.id) {
        return;
      }
      setState(() {
        _waterRemainLiters = null;
        _waterRemainLoading = false;
      });
    }
  }

  /// Compact label for bottom bar — water_remain_liters from API.
  String get _waterRemainBarLabel {
    if (_waterRemainLoading) return '...';
    final v = _waterRemainLiters;
    if (v == null) return '–– L';
    final abs = v.abs();
    if (abs >= 1000000) {
      return '${(v / 1000000).toStringAsFixed(1)}M L';
    }
    if (abs >= 1000) {
      return '${(v / 1000).toStringAsFixed(0)}K L';
    }
    return '${v.toStringAsFixed(0)} L';
  }

  /// Field score label for bottom bar — from GET /field_score?plot_name=X
  String get _fieldScoreLabel {
    if (_fieldScoreLoading) return '...';
    final v = _fieldScore;
    if (v == null) return '––';
    return '${v.toStringAsFixed(1)}%';
  }

  Future<void> _fetchFieldScore() async {
    final gen  = ++_fieldScoreFetchGen;
    final plot = widget.field.plotNameForAnalysis.trim();
    if (plot.isEmpty) return;
    if (mounted) setState(() => _fieldScoreLoading = true);
    try {
      final uri = Uri.parse(
          '${AppEnv.plotLayerBaseUrl}/field_score').replace(
              queryParameters: {'plot_name': plot});
      final r = await http.get(uri, headers: AppEnv.jsonHeaders())
          .timeout(const Duration(seconds: 30));
      if (!mounted || gen != _fieldScoreFetchGen) return;
      if (r.statusCode == 200) {
        final j = jsonDecode(r.body) as Map<String, dynamic>;
        final score = (j['field_score'] as num?)?.toDouble();
        setState(() {
          _fieldScore        = score;
          _fieldScoreLoading = false;
        });
        if (score != null) {
          DiaryService.logIfChanged(
            category: DiaryCategory.fieldScore,
            title: 'Field score updated',
            detail: '${score.toStringAsFixed(0)}/100',
            value: score,
            unit: '/100',
          );
        }
      } else {
        setState(() {
          _fieldScore        = null;
          _fieldScoreLoading = false;
        });
      }
    } catch (_) {
      if (!mounted || gen != _fieldScoreFetchGen) return;
      setState(() {
        _fieldScore        = null;
        _fieldScoreLoading = false;
      });
    }
  }

  void _onMainMapStreamEvent(MapEvent event) {
    // Mini-map is a static inset — no MapController sync (prevents dispose crashes).
  }

  /// Safely remove FARM STATUS layer: hide mini-map first, then clear map overlays.
  void _deactivatePlotLayer(String layerLabel) {
    _cancelLayerTileReveal();
    _scanCtrl.stop();
    _miniMapSyncDebounce?.cancel();
    _layerReminderTimer?.cancel();

    void clearLayerState() {
      if (!mounted) return;
      setState(() {
        _plotAnalysisTileUrls.remove(layerLabel);
        if (_plotAnalysisTileUrls.isEmpty) {
          _activePlotLayerResponse = null;
          _showLayerTiles = false;
        }
        _clearFieldPixelPopup();
      });
    }

    if (_showMiniMapInset) {
      setState(() => _showMiniMapInset = false);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        Future.delayed(const Duration(milliseconds: 150), clearLayerState);
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => clearLayerState());
    }
  }

  void _clearFieldPixelPopup() {
    _popupDismissTimer?.cancel();
    _pixelStatus = null;
    _pixelStatusLoading = false;
    _pixelStatusError = null;
    _lastPixelTap = null;
    _showFieldPopup = false;
  }

  /// One HTTP call: GET /pixel-status?plot_name=… (full grid, no lat/lon/end_date).
  Future<void> _loadPlotPixelGrid() async {
    final plot = widget.field.plotNameForAnalysis.trim();
    if (plot.isEmpty) return;
    final gen = ++_plotPixelGridGen;
    if (mounted) {
      setState(() {
        _plotPixelGridLoading = true;
        if (_plotPixelGrid == null) _pixelStatusError = null;
      });
    }
    try {
      final grid = await PixelStatusApi.loadPlotGrid(plotName: plot);
      if (!mounted || gen != _plotPixelGridGen) return;
      setState(() {
        _plotPixelGrid = grid;
        _plotPixelGridLoading = false;
      });
    } catch (e) {
      dev.log('_loadPlotPixelGrid error: $e');
      if (!mounted || gen != _plotPixelGridGen) return;
      setState(() {
        _plotPixelGridLoading = false;
        if (_plotPixelGrid == null) {
          _pixelStatusError =
              e.toString().replaceFirst('Exception: ', '');
        }
      });
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _notifPollTimer?.cancel();
    _mapSyncSub?.cancel();
    _miniMapSyncDebounce?.cancel();
    _mapTapEnableTimer?.cancel();
    _popupDismissTimer?.cancel();
    _engageTimer?.cancel();
    _layerReminderTimer?.cancel();
    _layerTileRevealTimer?.cancel();
    _layerPreviewAutoLockTimer?.cancel();
    _pulseCtrl.dispose();
    _fenceBreatheCtrl.dispose();
    _scanCtrl.dispose();
    _zoomInCtrl.dispose();
    _flightAnim?.dispose();
    _cinemaCtrl.dispose();
    super.dispose();
  }

  @override
  void didUpdateWidget(DashboardScreen old) {
    super.didUpdateWidget(old);
    // Re-fetch background values whenever we switch to a different field
    if (old.field.id != widget.field.id) {
      _bgFetchGen++;
      _waterFetchGen++;
      _layerFetchGen++;
      _plotPixelGridGen++;
      // Plot caches cleared in main._selectField via PlotApiPrefetch.invalidate()
      _bgValues   = {};
      _bgReady    = false;
      _bgFetching = false;
      _plotPixelGrid = null;
      _scheduleBgBarWarm();
      _loadPlotPixelGrid();
      _waterRemainLiters = null;
      _waterRemainLoading = false;
      _fieldScore = null;
      _fieldScoreLoading = false;
      _fetchWaterRemain();
      _fetchFieldScore();
      _grapeStageLabel = null;
      _loadGrapeStageSummary();
      _clearFieldPixelPopup();
    }
    if (old.field.id != widget.field.id) {
      _cancelLayerTileReveal();
      _showMiniMapInset = false;
      _plotAnalysisTileUrls.clear();
      _activePlotLayerResponse = null;
      _showLayerTiles = false;
      _footprintTrail.clear();
      _footprintOpacity.clear();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _startZoomIn(widget.field);
      });
    }
  }

  // ── Google Earth fly-in animation ─────────────────────────────────
  // Called on app open and every time the farmer switches plots.
  // Starts at zoom=2 (whole earth), flies to zoom=18 (field level).
  void _startZoomIn(FieldModel field) {
    if (!mounted) return;
    _zoomTarget = LatLng(field.center[0], field.center[1]);

    // Re-create animations targeting the NEW field
    _zoomAnim = Tween<double>(begin: 2.0, end: 18.0).animate(
      CurvedAnimation(parent: _zoomInCtrl, curve: const _EarthZoomCurve()),
    );
    _latAnim = Tween<double>(
      begin: 20.5937, end: field.center[0],
    ).animate(CurvedAnimation(parent: _zoomInCtrl,
        curve: const Interval(0.15, 1.0, curve: Curves.easeInOutCubic)));
    _lngAnim = Tween<double>(
      begin: 78.9629, end: field.center[1],
    ).animate(CurvedAnimation(parent: _zoomInCtrl,
        curve: const Interval(0.15, 1.0, curve: Curves.easeInOutCubic)));

    _mapTapEnableTimer?.cancel();
    setState(() {
      _zoomInDone = false;
      _mapTapsEnabled = false;
    });
    _zoomInCtrl.reset();

    // Move map to starting position (whole earth view)
    _mapCtrl.move(const LatLng(20.5937, 78.9629), 2.0);

    // Animate on every tick
    void onTick() {
      if (!mounted) return;
      final zoom = _zoomAnim.value;
      final lat  = _latAnim.value;
      final lng  = _lngAnim.value;
      _mapCtrl.move(LatLng(lat, lng), zoom);
      if (_zoomInCtrl.isCompleted) {
        if (mounted && !_zoomInDone) {
          setState(() => _zoomInDone = true);
          // Final fit-to-bounds after fly-in
          final poly = field.polygon
              .map((p) => LatLng(p[0], p[1])).toList();
          if (poly.length >= 3) {
            final lats = poly.map((p) => p.latitude).toList();
            final lngs = poly.map((p) => p.longitude).toList();
            _mapCtrl.fitCamera(CameraFit.bounds(
              bounds: LatLngBounds(
                LatLng(lats.reduce((a,b) => a<b?a:b),
                       lngs.reduce((a,b) => a<b?a:b)),
                LatLng(lats.reduce((a,b) => a>b?a:b),
                       lngs.reduce((a,b) => a>b?a:b)),
              ),
              padding: const EdgeInsets.all(80),
              maxZoom: 22,
            ));
          }
          _mapTapEnableTimer?.cancel();
          _mapTapEnableTimer = Timer(const Duration(milliseconds: 1200), () {
            if (mounted) setState(() => _mapTapsEnabled = true);
          });
          // ── After the intro fly-in, automatically enter drone view ──
          // 600ms delay lets the fit-to-bounds settle first.
          if (_droneMode) {
            Future.delayed(const Duration(milliseconds: 600), () {
              if (mounted) {
                _flyToPoint(
                  LatLng(field.center[0], field.center[1]),
                  zoom:    18.5,
                  bearing: _droneBearing,
                  enableDrone: true,
                );
              }
            });
          }
        }
      }
    }

    _zoomInCtrl.addListener(onTick);
    _zoomInCtrl.forward().then((_) {
      _zoomInCtrl.removeListener(onTick);
    });
  }

  // ── Layer visualisation colours ────────────────────────────────────────
  Color _layerFillColor(String label) {
    switch (label.toUpperCase()) {
      case 'GROWTH': return const Color(0xFF43A047).withOpacity(0.45);
      case 'WATER':  return const Color(0xFF0288D1).withOpacity(0.45);
      case 'SOIL':   return const Color(0xFF8D6E63).withOpacity(0.45);
      case 'PESTS':  return const Color(0xFFE53935).withOpacity(0.45);
      default:       return const Color(0xFF9C27B0).withOpacity(0.40);
    }
  }

  Color _layerAccentColor(String label) {
    switch (label.toUpperCase()) {
      case 'GROWTH': return const Color(0xFF2E7D32);
      case 'WATER':  return const Color(0xFF01579B);
      case 'SOIL':   return const Color(0xFF6D4C41);
      case 'PESTS':  return const Color(0xFFC62828);
      default:       return const Color(0xFF7B1FA2);
    }
  }

  /// Show 3D crops on the tinted polygon first, then fade in GEE tiles underneath.
  void _scheduleLayerTileReveal() {
    _layerTileRevealTimer?.cancel();
    // Wait for the scan to finish at least one full sweep across the
    // plot before revealing the real tiles — previously this fired at a
    // fixed 900ms while the sweep took 1900ms, so the beam always got
    // cut off roughly halfway down the field, every single time.
    _layerTileRevealTimer = Timer(_scanCtrl.duration ?? const Duration(milliseconds: 1400), () {
      if (!mounted || _plotAnalysisTileUrls.isEmpty) return;
      setState(() => _showLayerTiles = true);
      _scanCtrl.stop();
    });
  }

  void _cancelLayerTileReveal() {
    _layerTileRevealTimer?.cancel();
    _layerTileRevealTimer = null;
  }

  void _onPlotAnalysisLayer(
    String layerLabel,
    bool active,
    PlotLayerResponse? response,
  ) {
    // Cluster FAB may call this from didUpdateWidget — never setState during build.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      _applyPlotAnalysisLayer(layerLabel, active, response);
    });
  }

  Future<void> _applyPlotAnalysisLayer(
    String layerLabel,
    bool active,
    PlotLayerResponse? response,
  ) async {
    if (active && !await _gateLayerPreview(layerLabel)) return;
    if (!mounted) return;
    final tileUrl = response?.normalizedTileUrl;
    if (active && tileUrl != null && tileUrl.isNotEmpty) {
      setState(() {
        _plotAnalysisTileUrls.clear();
        _plotAnalysisTileUrls[layerLabel] = tileUrl;
        _activePlotLayerResponse = response;
        _showLayerTiles = false;
        _showMiniMapInset = true;
        _clearFieldPixelPopup();
        // Keep the FARM STATUS trigger button visible, but do NOT force the
        // radial layer picker back open — it was just deliberately closed
        // by the tap that applied this layer. User taps FARM STATUS again
        // to reopen the picker and change/switch off the layer.
        _showClusterFabs = true;
      });
      DiaryService.log(
        category: DiaryCategory.layer,
        title: 'Farm Status layer applied',
        detail: '$layerLabel layer viewed on map',
      );
      _scanCtrl..reset()..repeat();
      _scheduleLayerTileReveal();

      // fitCamera/move emit map events — run after frame to avoid setState-during-build.
      final bounds = response?.aoiBounds;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || _plotAnalysisTileUrls.isEmpty) return;
        if (bounds != null) {
          _mapCtrl.fitCamera(CameraFit.bounds(
            bounds: bounds,
            padding: const EdgeInsets.all(48),
            maxZoom: 18,
          ));
        } else {
          final center = LatLng(
            widget.field.center[0],
            widget.field.center[1],
          );
          final zoom = _mapCtrl.camera.zoom.round().clamp(10, 18);
          _mapCtrl.move(center, zoom.toDouble());
        }
      });
    } else {
      _deactivatePlotLayer(layerLabel);
    }

    // ── Layer reminder timer ─────────────────────────────────────────
    _layerReminderTimer?.cancel();
    if (_plotAnalysisTileUrls.isNotEmpty) {
      // After 10 minutes, remind the farmer the analysis view is still on
      _layerReminderTimer = Timer(const Duration(minutes: 10), () {
        if (!mounted || _plotAnalysisTileUrls.isEmpty) return;
        final label = _plotAnalysisTileUrls.keys.first;
        final emoji = label == 'GROWTH' ? '🌱'
            : label == 'WATER'  ? '💧'
            : label == 'SOIL'   ? '🏔️'
            : '🐛';
        setState(() {
          _bubbleConfig = FarmBubbleConfig(
            id:          'layer_reminder_$label',
            icon:        Icons.layers_rounded,
            accentColor: label == 'GROWTH' ? const Color(0xFF43A047)
                : label == 'WATER'  ? const Color(0xFF0288D1)
                : label == 'SOIL'   ? const Color(0xFF8D6E63)
                : const Color(0xFFE53935),
            typeLabel:   'LAYER ACTIVE',
            title:       '$emoji $label Layer is still on',
            message:     tr('Your field\'s $label analysis is still visible. '
                'Tap to close the overlay.'),
            ctaLabel:    'Close Layer',
            onCta:       () {
              if (_plotAnalysisTileUrls.isNotEmpty) {
                _deactivatePlotLayer(_plotAnalysisTileUrls.keys.first);
              }
              if (mounted) setState(() => _bubbleConfig = null);
            },
            onDismiss:   () {
              if (mounted) setState(() => _bubbleConfig = null);
            },
            source:      BubbleSource.farmStatus,
            autoDismiss: const Duration(seconds: 8),
          );
        });
      });
    }
  }

  void _recenterOnActiveLayer() {
    final bounds = _activePlotLayerResponse?.aoiBounds;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (bounds != null) {
        _mapCtrl.fitCamera(CameraFit.bounds(
          bounds: bounds,
          padding: const EdgeInsets.all(48),
          maxZoom: 18,
        ));
      } else {
        _mapCtrl.move(
          LatLng(widget.field.center[0], widget.field.center[1]),
          _mapCtrl.camera.zoom.clamp(10.0, 18.0),
        );
      }
    });
  }

  void _closeActiveFarmLayer() {
    if (_plotAnalysisTileUrls.isEmpty) return;
    final label = _plotAnalysisTileUrls.keys.first;
    // Run after tap handling — avoids _elements.contains(element) crash.
    Future.microtask(() => _deactivatePlotLayer(label));
  }

  /// Warms APIs via [PlotApiPrefetch] and refreshes the bottom bar from cache only.
  void _scheduleBgBarWarm() {
    final gen = ++_bgFetchGen;
    final fieldId = widget.field.id;
    _refreshBgBarFromCache();
    if (!_bgReady && mounted) setState(() => _bgFetching = true);
    PlotApiPrefetch.schedulePrefetchForField(widget.field);
    unawaited(
      PlotApiPrefetch.prefetchForField(widget.field).whenComplete(() {
        if (!mounted || gen != _bgFetchGen || fieldId != widget.field.id) {
          return;
        }
        _refreshBgBarFromCache();
      }),
    );
  }

  // ── Bottom bar stats: cache-only — never duplicate GEE calls on the UI thread
  void _refreshBgBarFromCache() {
    if (!mounted) return;
    final plot = widget.field.plotNameForAnalysis;
    if (plot.isEmpty) return;

    final today = DateTime.now().toString().split(' ')[0];
    final pDate = widget.field.plantationDate?.trim();
    final plantationForApi =
        (pDate != null && pDate.isNotEmpty) ? pDate : null;

    String fmtSoil(SoilMoistureResult r) {
      if (r.stack.isNotEmpty) {
        return '${r.stack.last.soilMoisture.toStringAsFixed(2)}%';
      }
      return '${r.avgMoisture.toStringAsFixed(2)}%';
    }

    String fmtWater(PlotLayerResponse r) {
      final ok = r.waterOkPct;
      if (ok != null) return '${ok.toStringAsFixed(0)}% ok';
      final def = r.waterDeficientPct;
      if (def != null) return '${def.toStringAsFixed(0)}% low';
      return '--';
    }

    String fmtGrowth(PlotLayerResponse r) {
      final features = r.raw['features'] as List?;
      final props = features?.isNotEmpty == true
          ? features![0]['properties'] as Map?
          : null;
      if (props == null) return '--';
      final date = props['letest_image_date']
          ?? props['latest_image_date']
          ?? '';
      final count = (props['image_count']
              ?? props['image_count_in_range']
              ?? 0) as int;
      String shortDate = '--';
      if (date is String && date.length >= 10) {
        final parts = date.split('-');
        if (parts.length == 3) shortDate = '${parts[2]}/${parts[1]}';
      }
      return count > 0 ? '$count imgs ($shortDate)' : shortDate;
    }

    String fmtPest(PlotLayerResponse r) {
      final risk = r.pestRiskPct;
      if (risk != null && risk > 0) {
        final level = risk > 10 ? 'HIGH' : risk > 3 ? 'MOD' : 'LOW';
        return '${risk.toStringAsFixed(1)}% $level';
      }
      final healthy = r.pestHealthyPct;
      if (healthy != null) return '${healthy.toStringAsFixed(0)}% ok';
      return '--';
    }

    var soil = '--', water = '--', growth = '--', pest = '--', npk = '--';

    final soilR = SoilMoistureApi.peek(plot);
    if (soilR != null) soil = fmtSoil(soilR);

    final waterR = PlotLayerApi.peekWater(plot);
    if (waterR != null) water = fmtWater(waterR);

    final growthR = PlotLayerApi.peekGrowth(plot);
    if (growthR != null) growth = fmtGrowth(growthR);

    final pestR = PlotLayerApi.peekPest(plot, today);
    if (pestR != null) pest = fmtPest(pestR);

    final npkR = SoilParamApi.peekNpk(
      plotName: plot,
      plantationDate: plantationForApi,
      endDate: today,
    );
    if (npkR != null) {
      npk = 'N${npkR.soilN.toStringAsFixed(0)} P${npkR.soilP.toStringAsFixed(0)} '
          'K${npkR.soilK.toStringAsFixed(0)}';
    }

    final next = {
      '💧': soil,
      '🌊': water,
      '🌱': growth,
      '🐛': pest,
      '🌾': npk,
    };
    final anyReady = next.values.any((v) => v != '--');

    setState(() {
      _bgValues = next;
      _bgReady = anyReady;
      _bgFetching = !anyReady;
      if (_showFieldPopup && anyReady) {
        _fieldPopupValues = _expandedValues(_bgValues);
      }
    });
  }

  // Expand compact bg values into the full-label map used by the old popup
  Map<String, String> _expandedValues(Map<String, String> v) => {
    '💧 Soil Moisture':  v['💧'] ?? '--',
    '🌊 Water Uptake':   v['🌊'] ?? '--',
    '🌱 Growth (NDVI)':  v['🌱'] ?? '--',
    '🐛 Pest Risk':      v['🐛'] ?? '--',
    '🌾 N-P-K':          v['🌾'] ?? '--',
  };

  // ── Fetch all field values for main map popup ────────────────────────────
  // Show popup at a given screen-pixel position.
  // Stays visible until user dismisses (tap outside / close button).
  void _showPopupAt(Offset localPos, {LatLng? tapLatLng}) {
    if (!mounted) return;
    final dx = localPos.dx;
    final dy = localPos.dy;
    final safePos = (dx.isFinite && dy.isFinite)
        ? localPos
        : Offset(
            MediaQuery.sizeOf(context).width / 2,
            MediaQuery.sizeOf(context).height / 2,
          );
    // Update last interaction time
    _lastInteractionTime = DateTime.now();

    // Don't show popup when layers or cluster menus are active
    if (_showLayerTiles || _openCluster != null) return;

    setState(() {
      _popupTapPos     = safePos;
      _popupTapLatLng  = tapLatLng;
      _popupShowGen++;
      _showFieldPopup  = true;
      _pixelStatusError = null;
    });
    if (!_bgReady) _scheduleBgBarWarm();
    if (tapLatLng != null) {
      _fetchPixelStatus(tapLatLng);
    }
  }

  // ── Field markers (well, pump, tree, problem spot, etc.) ────────────
  // Uses widget.field.id (the real backend plot_id, confirmed the same
  // value main.dart gets from p['id']) — NOT plotNameForAnalysis, which
  // is a human-readable name used for the separate soil/NPK APIs and
  // would be the wrong identifier for this endpoint's <plot_id> path.
  Future<void> _loadFieldMarkers() async {
    final markers = await FieldMarkerService.load(widget.field.id);
    if (mounted) setState(() => _fieldMarkers = markers);
  }

  void _selectNavigationTarget(FieldMarker marker) {
    if (_userPos == null) {
      setState(() {
        _navigationTargetMarker = marker;
        _navigationDistanceM = null;
      });
      return;
    }
    final d = _calcDistanceM(
      _userPos!.latitude, _userPos!.longitude,
      marker.lat, marker.lng,
    );
    setState(() {
      _navigationTargetMarker = marker;
      _navigationDistanceM = d;
    });
  }

  void _clearNavigationTarget() {
    if (!mounted) return;
    setState(() {
      _navigationTargetMarker = null;
      _navigationDistanceM = null;
    });
  }

  String _formatNavigationDistance(double meters) {
    if (meters < 1000) return '${meters.round()} m';
    if (meters < 10000) return '${(meters / 1000).toStringAsFixed(2)} km';
    return '${(meters / 1000).toStringAsFixed(1)} km';
  }

  List<Marker> _buildNavigationDots() {
    final target = _navigationTargetMarker;
    final from = _userPos;
    if (target == null || from == null) return const [];

    final a = LatLng(from.latitude, from.longitude);
    final b = LatLng(target.lat, target.lng);
    final distance = _calcDistanceM(a.latitude, a.longitude, b.latitude, b.longitude);
    if (distance < 2) return const [];

    // Screen-independent geographic dots: each dot is itself anchored to a
    // LatLng.  Unlike drawing a dotted path in screen coordinates, these
    // dots stay attached to the same real-world positions when the map is
    // zoomed or panned.
    const spacingM = 4.0;
    final count = min((distance / spacingM).floor(), 300);
    return List.generate(count + 1, (i) {
      final t = (i + 1) / (count + 2);
      final point = LatLng(
        a.latitude + (b.latitude - a.latitude) * t,
        a.longitude + (b.longitude - a.longitude) * t,
      );
      return Marker(
        point: point,
        width: 5,
        height: 5,
        child: Container(
          width: 3.5,
          height: 3.5,
          decoration: const BoxDecoration(
            color: Colors.white,
            shape: BoxShape.circle,
          ),
        ),
      );
    });
  }

  Future<void> _addFieldMarker(LatLng at, FieldMarkerType type, String label) async {
    final marker = FieldMarker(
      id: DateTime.now().microsecondsSinceEpoch.toString(),
      plotName: widget.field.id,
      type: type,
      lat: at.latitude,
      lng: at.longitude,
      label: label,
      createdAt: DateTime.now(),
    );
    final markers = await FieldMarkerService.add(widget.field.id, marker);
    if (mounted) {
      FieldMarker? added;
      for (final m in markers) {
        if ((m.lat - marker.lat).abs() < 1e-8 &&
            (m.lng - marker.lng).abs() < 1e-8 &&
            m.type == marker.type) {
          added = m;
          break;
        }
      }
      final target = added ?? marker;
      setState(() {
        _fieldMarkers = markers;
        _navigationTargetMarker = target;
        _navigationDistanceM = _userPos == null
            ? null
            : _calcDistanceM(_userPos!.latitude, _userPos!.longitude,
                target.lat, target.lng);
      });
    }
  }

  Future<void> _deleteFieldMarker(String markerId) async {
    final markers = await FieldMarkerService.remove(widget.field.id, markerId);
    if (mounted) {
      setState(() {
        _fieldMarkers = markers;
        if (_navigationTargetMarker?.id == markerId) {
          _navigationTargetMarker = null;
          _navigationDistanceM = null;
        }
      });
    }
  }

  /// Build fence post markers every ~25m along the field boundary
  List<Marker> _buildFencePosts(List<LatLng> polygon, [double breathe = 1.0]) {
    if (polygon.length < 2) return [];
    const postSpacingM = 20.0;
    const R = 111320.0;
    final posts = <LatLng>[];
    final pts = [...polygon, polygon.first]; // close the ring

    for (int i = 0; i < pts.length - 1; i++) {
      final a = pts[i]; final b = pts[i + 1];
      final dLat = (b.latitude  - a.latitude)  * R;
      final dLng = (b.longitude - a.longitude) * R *
          cos(a.latitude * 3.14159 / 180);
      final segLen = sqrt(dLat * dLat + dLng * dLng);
      final steps = (segLen / postSpacingM).floor().clamp(1, 100);
      for (int s = 0; s < steps; s++) {
        final t = s / steps;
        posts.add(LatLng(
          a.latitude  + (b.latitude  - a.latitude)  * t,
          a.longitude + (b.longitude - a.longitude) * t,
        ));
      }
    }

    return posts.map((p) => Marker(
      point: p, width: 14, height: 20,
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        // Post cap — bright amber with a real blurred glow halo
        Container(width: 7, height: 3,
          decoration: BoxDecoration(
            color: const Color(0xFFFFD54F).withOpacity(breathe),
            borderRadius: BorderRadius.circular(1),
            boxShadow: [
              BoxShadow(color: const Color(0xFFFFC107).withOpacity(0.9 * breathe), blurRadius: 6, spreadRadius: 1),
              BoxShadow(color: const Color(0xFFFFECB3).withOpacity(0.6 * breathe), blurRadius: 10, spreadRadius: 2),
            ],
          )),
        // Post body — glowing amber, hot near-white core line down the middle
        Container(width: 5, height: 11,
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: [const Color(0xFFFFC107).withOpacity(breathe), const Color(0xFFFFF8E1).withOpacity(breathe), const Color(0xFFFFC107).withOpacity(breathe)],
              begin: Alignment.centerLeft, end: Alignment.centerRight),
            borderRadius: BorderRadius.circular(1),
            boxShadow: [
              BoxShadow(color: const Color(0xFFFFC107).withOpacity(0.85 * breathe), blurRadius: 6, spreadRadius: 1),
              BoxShadow(color: const Color(0xFFFFECB3).withOpacity(0.5 * breathe), blurRadius: 12, spreadRadius: 2),
            ],
          )),
      ]),
    )).toList();
  }

  /// Fetch /pixel-status for the given coordinate
  Future<void> _fetchPixelStatus(LatLng pos) async {
    if (!mounted) return;

    // If user taps the same point again, don't re-pick.
    if (_lastPixelTap != null) {
      final dLat = (pos.latitude  - _lastPixelTap!.latitude).abs();
      final dLon = (pos.longitude - _lastPixelTap!.longitude).abs();
      if (dLat < 0.00002 && dLon < 0.00002 && _pixelStatus != null) {
        return;
      }
    }

    _lastPixelTap = pos;
    if (mounted) {
      setState(() {
        _pixelStatusLoading = true;
        _pixelStatusError = null;
      });
    }
    try {
      var grid = _plotPixelGrid;
      if (grid == null) {
        final plot = widget.field.plotNameForAnalysis.trim();
        if (plot.isEmpty) {
          throw const PixelStatusApiException('Plot name missing');
        }
        grid = await PixelStatusApi.loadPlotGrid(plotName: plot);
        if (!mounted) return;
        setState(() => _plotPixelGrid = grid);
      }
      final result = PixelStatusApi.pickNearest(
        grid: grid,
        lat: pos.latitude,
        lon: pos.longitude,
      );
      if (mounted) {
        setState(() {
          _pixelStatus        = result;
          _pixelStatusLoading = false;
        });
      }
    } catch (e) {
      dev.log('_fetchPixelStatus error: $e');
      if (mounted) {
        setState(() {
          _pixelStatusLoading = false;
          _pixelStatusError = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  // ── Ray-casting point-in-polygon test ──────────────────────────────────
  bool _isPointInPolygon(LatLng point, List<LatLng> polygon) {
    if (polygon.length < 3) return false;
    int crossings = 0;
    final double px = point.longitude;
    final double py = point.latitude;
    for (int i = 0; i < polygon.length; i++) {
      final a = polygon[i];
      final b = polygon[(i + 1) % polygon.length];
      final double ax = a.longitude, ay = a.latitude;
      final double bx = b.longitude, by = b.latitude;
      if (((ay <= py && py < by) || (by <= py && py < ay)) &&
          px < (bx - ax) * (py - ay) / (by - ay) + ax) {
        crossings++;
      }
    }
    return crossings.isOdd;
  }

  Future<void> _fetchMainMapPopup() async {
    // If bg pre-fetch already has values, just show the compact pill instantly
    if (_bgReady) {
      setState(() { _showFieldPopup = true; });
      return;
    }
    if (_loadingFieldPopup) return;
    setState(() { _loadingFieldPopup = true; _showFieldPopup = true; _fieldPopupValues = {}; });

    final plot = widget.field.plotNameForAnalysis;
    if (plot.isEmpty) {
      setState(() { _loadingFieldPopup = false; _fieldPopupValues = {'Error': 'No plot name'}; });
      return;
    }

    final results = <String, String>{};

    try {
      final r = await SoilMoistureApi.fetch(plot);
      final avg = r.avgMoisture;
      final label = avg >= 80 ? '🔵 High' : avg >= 40 ? '🟢 Good' : '🟡 Low';
      results['💧 Soil Moisture'] = '\${avg.toStringAsFixed(1)}%  \$label';
      DiaryService.logIfChanged(
        category: DiaryCategory.soilMoisture,
        title: 'Soil moisture updated',
        detail: '${avg.toStringAsFixed(1)}% — $label',
        value: avg,
        unit: '%',
      );
    } catch (_) { results['💧 Soil Moisture'] = 'Unavailable'; }

    try {
      final r = await PlotLayerApi.fetchWater(plot);
      final ps = r.pixelSummary;
      if (ps != null) {
        final less = (ps['less_pixel_percentage'] as num?)?.toDouble() ?? 0;
        final adq  = (ps['adequat_pixel_percentage'] as num?)?.toDouble() ?? 0;
        final exc  = (ps['excellent_pixel_percentage'] as num?)?.toDouble() ?? 0;
        final icon = adq + exc > 50 ? '🟢' : less > 70 ? '🔴' : '🟡';
        results['🌊 Water Uptake'] = '\$icon  Adequate \${adq.toStringAsFixed(0)}%  Low \${less.toStringAsFixed(0)}%';
        DiaryService.logIfChanged(
          category: DiaryCategory.waterUptake,
          title: 'Water uptake updated',
          detail: 'Adequate ${adq.toStringAsFixed(0)}%, Low ${less.toStringAsFixed(0)}%, Excellent ${exc.toStringAsFixed(0)}%',
          value: adq,
          unit: '% adequate',
        );
      } else {
        results['🌊 Water Uptake'] = 'No data';
      }
    } catch (_) { results['🌊 Water Uptake'] = 'Unavailable'; }

    try {
      final r = await PlotLayerApi.fetchGrowth(plot);
      final features = r.raw['features'] as List?;
      final props = features?.isNotEmpty == true ? features![0]['properties'] as Map? : null;
      final date  = props?['letest_image_date'] ?? props?['latest_image_date'] ?? '—';
      final count = props?['image_count'] ?? props?['image_count_in_range'] ?? 0;
      results['🌱 Growth (NDVI)'] = 'Latest: \$date  Images: \$count';
    } catch (_) { results['🌱 Growth (NDVI)'] = 'Unavailable'; }

    try {
      final today = DateTime.now().toString().split(' ')[0];
      final r = await PlotLayerApi.fetchPest(plot, today);
      final ps = r.pixelSummary;
      if (ps != null && ps.isNotEmpty) {
        final score = (ps['mean'] ?? ps['score'] ?? ps['risk']) as num?;
        if (score != null) {
          final pct  = (score * 100).toStringAsFixed(0);
          final icon = score > 0.7 ? '🔴 HIGH' : score > 0.4 ? '🟡 MOD' : '🟢 LOW';
          results['🐛 Pest Risk'] = '\$icon  Score: \$pct%';
        } else {
          results['🐛 Pest Risk'] = 'Monitored';
        }
      } else {
        results['🐛 Pest Risk'] = 'Monitored';
      }
    } catch (_) { results['🐛 Pest Risk'] = 'Unavailable'; }

    try {
      final today = DateTime.now().toString().split(' ')[0];
      final pDate = widget.field.plantationDate?.trim();
      final plantationForApi =
          (pDate != null && pDate.isNotEmpty) ? pDate : null;
      final r = await SoilParamApi.fetchNpk(
        plotName: plot,
        plantationDate: plantationForApi,
        endDate: today,
      );
      results['🌾 N-P-K'] =
          'N: \${r.soilN.toStringAsFixed(0)} | P: \${r.soilP.toStringAsFixed(0)} | K: \${r.soilK.toStringAsFixed(0)} kg/ha';
    } catch (_) { results['🌾 N-P-K'] = 'Unavailable'; }

    if (mounted) setState(() { _fieldPopupValues = results; _loadingFieldPopup = false; });
  }

  void _startLocationWatch() async {
    try {
      if (!await Geolocator.isLocationServiceEnabled()) return;
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        return;
      }
      Geolocator.getPositionStream(
        // bestForNavigation asks the OS to fuse GPS with sensors more
        // aggressively — this stream drives the live position dot,
        // bearing, and path recording, which is exactly that use case.
        locationSettings: const LocationSettings(
            accuracy: LocationAccuracy.bestForNavigation),
      ).listen((pos) async {
        if (!mounted) return;

        // ── Accuracy gate ──────────────────────────────────────────────
        // pos.accuracy is the OS's own estimated horizontal error radius
        // in meters. Consumer GPS is commonly 5-15m off outdoors and can
        // be much worse near buildings (signal reflection/multipath) —
        // that's a hardware/environment limit no app can fully correct.
        // What we CAN do is stop the marker from jumping to a fix that's
        // clearly unreliable: reject anything worse than a fixed "good
        // enough" bound, unless we have no fix at all yet (so the marker
        // still appears promptly on a cold start instead of waiting
        // indefinitely for a perfect one). This is a fixed threshold, not
        // "best fix ever" — a ratcheting rule would freeze the dot in
        // place if accuracy legitimately worsens later (e.g. walking
        // under trees/indoors), which defeats live tracking entirely.
        const acceptableAccuracyM = 20.0;
        final acc = pos.accuracy;
        final hasFix = _userPos != null;
        if (hasFix && acc > acceptableAccuracyM) return;

        // ── Speed-plausibility gate ──────────────────────────────────────
        // The accuracy gate above only helps when the GPS chip itself
        // reports a bad fix as bad. In heavy multipath conditions (deep
        // indoors, especially multiple floors up in a concrete building),
        // chips commonly report a falsely confident LOW accuracy value
        // while the actual position is wildly wrong — the chip has no way
        // to know its signal bounced off walls. That's exactly the
        // "stationary but the marker keeps jumping around" pattern, and
        // the accuracy number alone can't catch it since it's lying.
        //
        // What CAN catch it: physical plausibility. A person can't
        // actually move faster than about running speed — so if a new
        // fix implies a speed no person could have covered in the time
        // since the last accepted fix, that fix is almost certainly a
        // multipath artifact, not real movement. Generous ceiling (8 m/s
        // ≈ 29 km/h) so this doesn't reject genuine fast walking/running
        // or being in a moving vehicle, just catches clearly-impossible
        // teleporting between fixes.
        if (hasFix && _lastFixTime != null) {
          final elapsedS = DateTime.now().difference(_lastFixTime!).inMilliseconds / 1000.0;
          if (elapsedS > 0.1) {
            final jumpM = _calcDistanceM(
                _userPos!.latitude, _userPos!.longitude, pos.latitude, pos.longitude);
            final impliedSpeed = jumpM / elapsedS;
            const maxPlausibleSpeedMs = 8.0;
            if (impliedSpeed > maxPlausibleSpeedMs) return;
          }
        }

        _lastFixAccuracyM = acc;
        _lastFixTime = DateTime.now();

        final bearing = _calcBearing(pos.latitude, pos.longitude,
            widget.field.center[0], widget.field.center[1]);
        final dist = _calcDistance(pos.latitude, pos.longitude,
            widget.field.center[0], widget.field.center[1]);
        final isFirst = _userPos == null;
        setState(() {
          final newPos = LatLng(pos.latitude, pos.longitude);
          // Add footprint dot if moved > 3m (avoids GPS jitter noise)
          if (_userPos != null && _calcDistanceM(
              _userPos!.latitude, _userPos!.longitude,
              newPos.latitude, newPos.longitude) > 1.5) {
            _footprintTrail.add(newPos);
            _footprintOpacity.add(1.0);
            if (_footprintTrail.length > _maxFootprints) {
              _footprintTrail.removeAt(0);
              _footprintOpacity.removeAt(0);
            }
            // Fade oldest → newest
            for (int i = 0; i < _footprintOpacity.length; i++) {
              _footprintOpacity[i] = (i + 1) / _footprintOpacity.length;
            }
          }
          _userPos = newPos;
          _bearing = bearing;
          _deviceHeading = (pos.heading >= 0)
              ? pos.heading
              : bearing;
          // Walking animation when speed > 0.5 m/s
          _isMoving = (pos.speed) > 0.5;
          _distance = dist;
          if (_navigationTargetMarker != null) {
            _navigationDistanceM = _calcDistanceM(
              newPos.latitude, newPos.longitude,
              _navigationTargetMarker!.lat, _navigationTargetMarker!.lng,
            );
          }

          // ── Manual path recording — accumulate live distance ─────
          if (_manualPathRecording) {
            if (_manualPathPoints.isEmpty) {
              _manualPathPoints.add(newPos);
            } else {
              final last = _manualPathPoints.last;
              final segM = _calcDistanceM(
                  last.latitude, last.longitude, newPos.latitude, newPos.longitude);
              if (segM >= 3) {
                _manualPathPoints.add(newPos);
                _manualPathDistance += segM;
              }
            }
          }
        });
        // Refresh weather using actual GPS on first fix
        if (isFirst) _fetchWeather(pos.latitude, pos.longitude);

        // Push to the live-tracking Firebase project at the same cadence
        // the local marker updates — this already passed the accuracy
        // gate above, so this doesn't push more often than the app
        // itself considers the position worth updating.
        if (ApiService.farmerId != null) {
          unawaited(FirebaseLiveLocationService.instance.pushLocation(
            siteId: widget.field.id,
            userId: ApiService.farmerId.toString(),
            latitude: pos.latitude,
            longitude: pos.longitude,
            heading: pos.heading >= 0 ? pos.heading : bearing,
            speed: pos.speed,
            accuracy: pos.accuracy,
          ));
        }
      });
    } catch (_) {}
  }

  // ── Manual "Start Path" / "End Path" control (Profile → Path Log) ────
  void _startManualPathRecording() {
    setState(() {
      _manualPathRecording = true;
      _manualPathStart = DateTime.now();
      _manualPathDistance = 0.0;
      _manualPathPoints.clear();
      if (_userPos != null) _manualPathPoints.add(_userPos!);
    });
  }

  Future<void> _stopManualPathRecording() async {
    if (!_manualPathRecording) return;
    final points = List<LatLng>.from(_manualPathPoints);
    final start  = _manualPathStart ?? DateTime.now();
    final dist   = _manualPathDistance;
    setState(() {
      _manualPathRecording = false;
      _manualPathStart = null;
      _manualPathDistance = 0.0;
      _manualPathPoints.clear();
    });
    if (points.length < 2) return; // nothing meaningful walked

    // Optional note — the farmer can describe what this walk was for
    // (e.g. "checked the north irrigation line") before it's saved.
    final noteCtrl = TextEditingController();
    String note = '';
    if (mounted) {
      note = await showDialog<String>(
            context: context,
            builder: (dialogCtx) => AlertDialog(
              title: const TX('Add a note? (optional)'),
              content: TextField(
                controller: noteCtrl,
                autofocus: true,
                maxLines: 3,
                decoration: InputDecoration(
                  hintText: tr('e.g. Checked north irrigation line'),
                  border: const OutlineInputBorder(),
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.of(dialogCtx).pop(''),
                  child: const TX('Skip'),
                ),
                ElevatedButton(
                  onPressed: () => Navigator.of(dialogCtx).pop(noteCtrl.text.trim()),
                  child: const TX('Save'),
                ),
              ],
            ),
          ) ??
          '';
    }

    await PathLogService.savePath(PathLogEntry(
      id:         'manual_${DateTime.now().millisecondsSinceEpoch}',
      timestamp:  start,
      distanceM:  dist,
      points:     points.map((ll) => [ll.latitude, ll.longitude]).toList(),
      label:      tr('Recorded Path'),
      note:       note,
    ));
    final distLabel = dist >= 1000
        ? '${(dist / 1000).toStringAsFixed(2)} km' : '${dist.toStringAsFixed(0)} m';
    await DiaryService.log(
      category: DiaryCategory.pathRecorded,
      title: 'Path recorded',
      detail: note.isNotEmpty ? '$distLabel walked — $note' : '$distLabel walked, ${points.length} points',
    );
  }

  double _calcBearing(
      double lat1, double lng1, double lat2, double lng2) {
    final y = sin((lng2 - lng1) * pi / 180) * cos(lat2 * pi / 180);
    final x = cos(lat1 * pi / 180) * sin(lat2 * pi / 180) -
        sin(lat1 * pi / 180) *
            cos(lat2 * pi / 180) *
            cos((lng2 - lng1) * pi / 180);
    return (atan2(y, x) * 180 / pi + 360) % 360;
  }

  String _calcDistance(
      double lat1, double lng1, double lat2, double lng2) {
    const R = 6371e3;
    final p1 = lat1 * pi / 180, p2 = lat2 * pi / 180;
    final dp = (lat2 - lat1) * pi / 180, dl = (lng2 - lng1) * pi / 180;
    final a = sin(dp / 2) * sin(dp / 2) +
        cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2);
    final d = R * 2 * atan2(sqrt(a), sqrt(1 - a));
    return d > 1000
        ? '${(d / 1000).toStringAsFixed(1)}KM'
        : '${d.round()}M';
  }

  // Returns raw metres between two coordinates
  double _calcDistanceM(double lat1, double lng1, double lat2, double lng2) {
    const R = 6371e3;
    final p1 = lat1 * pi / 180, p2 = lat2 * pi / 180;
    final dp = (lat2 - lat1) * pi / 180, dl = (lng2 - lng1) * pi / 180;
    final a = sin(dp / 2) * sin(dp / 2) +
        cos(p1) * cos(p2) * sin(dl / 2) * sin(dl / 2);
    return R * 2 * atan2(sqrt(a), sqrt(1 - a));
  }

  String get _tileUrl {
    switch (_mapType) {
      case 'satellite':
        return 'http://mt1.google.com/vt/lyrs=s&x={x}&y={y}&z={z}';
      case 'hybrid':
        // Google Hybrid — satellite + road/village labels
        return 'https://mt1.google.com/vt/lyrs=y&x={x}&y={y}&z={z}';
      case 'esri':
        // ESRI World Imagery — sharp satellite, great fallback
        return 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Imagery/MapServer/tile/{z}/{y}/{x}';
      case 'terrain':
        // Google Terrain — elevation, contours, physical map
        return 'https://mt1.google.com/vt/lyrs=p&x={x}&y={y}&z={z}';
      case 'osm':
        // OpenStreetMap — village names, canals, field tracks
        return 'https://tile.openstreetmap.org/{z}/{x}/{y}.png';
      case 'mapbox':
        return 'https://server.arcgisonline.com/ArcGIS/rest/services/World_Street_Map/MapServer/tile/{z}/{y}/{x}';
      case 'google_satellite':
        return 'https://mt1.google.com/vt/lyrs=s&x={x}&y={y}&z={z}';
      case 'google_hybrid':
        return 'https://mt1.google.com/vt/lyrs=y&x={x}&y={y}&z={z}';
      default:
        return 'https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png';
    }
  }

  // ── Initials avatar ─────────────────────────────────────────────
  String get _initials {
    final parts = widget.userName.trim().split(' ');
    if (parts.length >= 2) {
      return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    }
    return widget.userName.isNotEmpty
        ? widget.userName[0].toUpperCase()
        : 'F';
  }

  // ── Full-screen swipe-up push (shared by all action buttons) ─────
  // No page-level locking here — a screen always opens when tapped now.
  // Individual paid features/cards WITHIN a screen show their own small
  // lock treatment instead (see lockedLayerCard / lockedFeatureCard) —
  // the whole-page dim+block was too aggressive and got explicitly
  // corrected: "don't lock the whole panels... let the page open then
  // show a lock icon on this feature". featureCode/featureLabel are kept
  // as parameters (many call sites still pass them) but are now unused
  // here — harmless to leave passed in, not read.
  void _pushFullScreen(BuildContext context, Widget child, {String? featureCode, String? featureLabel}) {
    Navigator.of(context).push(PageRouteBuilder(
      pageBuilder: (_, __, ___) => Scaffold(
        backgroundColor: Colors.white,
        body: Stack(children: [
          child,
          // ── AskO back-to-dashboard — fixed bottom-center ───────────
          const Positioned(
            bottom: 24,
            left: 0,
            right: 0,
            child: Center(child: _FloatingAskOBack()),
          ),
        ]),
      ),
      transitionsBuilder: (_, anim, __, page) {
        final curve =
            CurvedAnimation(parent: anim, curve: Curves.easeOutCubic);
        return SlideTransition(
          position: Tween<Offset>(
            begin: const Offset(0, 1),
            end: Offset.zero,
          ).animate(curve),
          child: page,
        );
      },
      transitionDuration: const Duration(milliseconds: 420),
      reverseTransitionDuration: const Duration(milliseconds: 300),
    ));
  }

  Future<void> _warmSubscriptionCache() async {
    try {
      // Force a fresh /me/ so a just-upgraded Premium plan is not missed
      // because of a stale in-memory Free/trial cache from earlier in the
      // process lifetime.
      await SubscriptionService.fetchMe(force: true);
      if (SubscriptionService.hasFullAccess) return;
      if (await SubscriptionService.shouldShowTrialExpiryNotice() && mounted) {
        _showTrialExpiredPopup();
      }
    } catch (_) {
      // Non-fatal — requireFeature() falls back to a live per-tap check
      // if the cache never got populated (e.g. offline at launch).
    }
  }

  void _showTrialExpiredPopup() {
    // Marked shown immediately, not after the dialog closes — so even
    // if the farmer backgrounds the app mid-dialog, it doesn't queue up
    // to reappear on the next launch too.
    SubscriptionService.markTrialExpiryNoticeShown();
    showDialog(
      context: context,
      barrierDismissible: true,
      builder: (dialogContext) => AlertDialog(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
        title: Row(children: [
          Container(
            width: 40, height: 40,
            decoration: BoxDecoration(color: Colors.orange.withOpacity(0.15), shape: BoxShape.circle),
            alignment: Alignment.center,
            child: const Icon(Icons.timer_off_rounded, color: Colors.orange, size: 22),
          ),
          const SizedBox(width: 12),
          const Expanded(child: TX('Your trial has ended', style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900))),
        ]),
        content: TX(
          'Your ${SubscriptionService.cachedTrial?.durationDays ?? 3}-day trial is over and those features are now locked. '
          'Pick a plan to keep using them.',
          style: const TextStyle(fontSize: 14, color: AppColors.textMedium, height: 1.4),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const TX('Not now', style: TextStyle(color: AppColors.textLight)),
          ),
          ElevatedButton(
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white),
            onPressed: () {
              Navigator.of(dialogContext).pop();
              Navigator.of(context).push(MaterialPageRoute(builder: (_) => const PaywallScreen()));
            },
            child: const TX('Try New Plans', style: TextStyle(fontWeight: FontWeight.w800)),
          ),
        ],
      ),
    );
  }

  double _fabClusterBox(BuildContext context, double base) {
    final shortest = MediaQuery.sizeOf(context).shortestSide;
    final scale = (shortest / 390).clamp(0.72, 1.0);
    return (base * scale).clamp(120.0, base);
  }

  // ✅ MIXPANEL: Track dashboard view with metrics
  Future<void> _trackDashboardView() async {
    try {
      await MixpanelEvents.trackScreenViewed(
        screenName: 'Dashboard',
        screenProperties: {
          'Plot Count': widget.fields.length,
          'Active Alerts': widget.alerts.length,
          'Current Plot': widget.field.name,
          'Streak': widget.streak,
          'Longest Streak': widget.longestStreak,
          'Is First Time': widget.isFirstTime,
          'Has Weather Data': _weather != null,
        },
      );
    } catch (e) {
      debugPrint('Mixpanel tracking error: $e');
    }
  }

  @override
  Widget build(BuildContext context) {
    final mq = MediaQuery.of(context);
    final fieldCenter =
        LatLng(widget.field.center[0], widget.field.center[1]);
    final polygon =
        widget.field.polygon.map((p) => LatLng(p[0], p[1])).toList();
    final hasAlerts = widget.alerts.isNotEmpty;
    // All three clusters share one box size so the morphing FAB stays put
    // (the trigger sits at the box's bottom-right; equal boxes = equal anchor).
    final fabAiHelp = _fabClusterBox(context, 220);
    final fabFarmBoard = fabAiHelp;
    final fabMapLayers = fabAiHelp;

    return Scaffold(
      backgroundColor: Colors.white,
      body: Stack(
        clipBehavior: Clip.none,   // allow tilted map to render outside bounds
        children: [

        // ─── MAP ─────────────────────────────────────────────────
        Positioned.fill(child: RepaintBoundary(child: OverflowBox(
            alignment: Alignment.center,
            maxWidth:  double.infinity,
            maxHeight: double.infinity,
            child: SizedBox(
              // In drone mode expand the map to 1.3×1.4 of screen so the
              // perspective transform never leaves empty corners visible.
              width:  MediaQuery.of(context).size.width  *
                  (_droneMode ? 1.30 : 1.0),
              height: MediaQuery.of(context).size.height *
                  (_droneMode ? 1.45 : 1.0),
              child: Transform(
            alignment: Alignment.center,
            transform: _droneMode ? _droneMatrix() : Matrix4.identity(),
            child: FlutterMap(
            mapController: _mapCtrl,
            options: MapOptions(
              initialCenter: const LatLng(20.5937, 78.9629),
              initialZoom: 2,
              minZoom: 10,
              // Cap zoom while a FARM STATUS layer is on, so the GEE tiles
              // (native up to z18, +1 level of overzoom) never zoom past the
              // point where they drop out. Full deep-zoom (22) returns once no
              // layer is applied.
              maxZoom: _plotAnalysisTileUrls.isNotEmpty ? 19.0 : 22.0,
              // ── Smooth interactive zoom/pan ──────────────────────
              interactionOptions: const InteractionOptions(
                // All the usual gestures EXCEPT rotate — the crop grid
                // is laid out true north/east-aligned so it always
                // reads as clean horizontal/vertical rows; letting the
                // map itself rotate (easy to trigger by accident with
                // a low threshold during normal pinch-zoom) would make
                // that same straight grid look tilted on screen.
                flags: InteractiveFlag.all & ~InteractiveFlag.rotate,
                pinchZoomThreshold: 0.1,      // very sensitive pinch-to-zoom
                scrollWheelVelocity: 0.005,   // smooth scroll wheel speed
                pinchMoveThreshold: 5.0,
              ),
              onMapReady: () {
                // Map ready — zoom-in animation is started by initState
                // via addPostFrameCallback, so nothing needed here.
              },
              onTap: (tapPos, latLng) {
                // Ignore taps during fly-in / tour — prevents /pixel-status on login.
                if (!_mapTapsEnabled || _showAppTour || _showFarmerSplash) {
                  return;
                }
                // Only show popup when tapping INSIDE the plot polygon
                if (polygon.isNotEmpty && _isPointInPolygon(latLng, polygon)) {
                  _showPopupAt(tapPos.relative ?? tapPos.global, tapLatLng: latLng);
                } else {
                  // Tap outside plot closes the Field Stats popup
                  if (_showFieldPopup) {
                    _popupDismissTimer?.cancel();
                    setState(() => _showFieldPopup = false);
                  }
                }
              },
            ),
            children: [
              TileLayer(
                urlTemplate: _tileUrl,
                tileProvider: cropoMapTileProvider(),
                maxZoom: 22,
                panBuffer: 2,     // pre-loads adjacent tiles for smooth panning
              ),

                // ── Fencing: glowing amber fence, breathing ──────────────
                // Polylines can't blur natively, so the glow is built the
                // standard way: several progressively wider, more
                // transparent lines stacked under a bright, near-white
                // core — the same layering trick used to fake bloom/glow
                // in any vector-based renderer. The whole stack's opacity
                // breathes smoothly in and out via _fenceBreatheCtrl.
                AnimatedBuilder(
                  animation: _fenceBreatheCtrl,
                  builder: (context, _) {
                    // 0.55..1.0 — dims but never fully disappears
                    final breathe = 0.55 + (_fenceBreatheCtrl.value * 0.45);
                    return Stack(children: [
                      // Outer glow (widest, faintest)
                      PolylineLayer(polylines: [
                        Polyline(points: [...polygon, polygon.first],
                            color: const Color(0xFFFFC107).withOpacity(0.12 * breathe), strokeWidth: 16.0),
                      ]),
                      PolylineLayer(polylines: [
                        Polyline(points: [...polygon, polygon.first],
                            color: const Color(0xFFFFC107).withOpacity(0.22 * breathe), strokeWidth: 10.0),
                      ]),
                      PolylineLayer(polylines: [
                        Polyline(points: [...polygon, polygon.first],
                            color: const Color(0xFFFFCA28).withOpacity(0.45 * breathe), strokeWidth: 6.0),
                      ]),
                      // Bright amber core
                      PolylineLayer(polylines: [
                        Polyline(points: [...polygon, polygon.first],
                            color: const Color(0xFFFFD54F).withOpacity(breathe), strokeWidth: 3.2),
                      ]),
                      // Hot near-white center line — the "filament" of the glow
                      PolylineLayer(polylines: [
                        Polyline(points: [...polygon, polygon.first],
                            color: const Color(0xFFFFF8E1).withOpacity(breathe), strokeWidth: 1.2),
                      ]),
                      // Fence posts — glowing amber picket posts every ~20m
                      MarkerLayer(
                        markers: _buildFencePosts(polygon, breathe),
                      ),
                    ]);
                  },
                ),
              // ── Navigation to selected field mark ───────────────────
              // The route is built entirely from LatLngs.  The line/dots
              // therefore follow the map projection automatically and the
              // target cannot drift when the farmer zooms or pans.
              // Dotted navigation guide. Every dot is geo-anchored to a
              // LatLng; there is deliberately no screen-space drawing here.
              if (_navigationTargetMarker != null && _userPos != null)
                MarkerLayer(markers: _buildNavigationDots()),

              // ── Field markers (well, pump, tree, problem spot, etc.) ──
              // Farmer-placed points of interest — always shown regardless
              // of which analysis layer is active.
              if (_fieldMarkers.isNotEmpty)
                MarkerLayer(
                  markers: _fieldMarkers.map((m) => Marker(
                    point: LatLng(m.lat, m.lng),
                    width: 38,
                    height: 46,
                    alignment: Alignment.bottomCenter,
                    // The marker is always geo-anchored at m.lat/m.lng.
                    // Zoom-aware sizing happens INSIDE the marker with a
                    // bottom-center transform, so the geographic tip never
                    // moves while the visual pin shrinks away.
                    child: _ZoomAwareFieldMarker(
                      marker: m,
                      onTap: () {
                        _selectNavigationTarget(m);
                        showFieldMarkerDetail(
                          context,
                          marker: m,
                          onDelete: () => _deleteFieldMarker(m.id),
                        );
                      },
                    ),
                  )).toList(),
                ),
              // ── Crop animation (normal field view — no analysis layer) ──
              if (_showCrops &&
                  polygon.length >= 3 &&
                  _plotAnalysisTileUrls.isEmpty)
                CropFieldLayer(
                    key:           ValueKey('${widget.field.id}_${widget.field.crop}'),
                    polygon:       polygon,
                    cropType:      widget.field.hasCrop ? widget.field.crop : '',
                    fieldName:     widget.field.name,
                    fieldId:       widget.field.id,
                    windSpeedMs:   _weather?.windSpeedMs ?? 0.0,
                    windDeg:       _weather?.windDeg     ?? 270.0,
                    heatmapActive: false,
                    rowSpacingM:    widget.field.rowSpacingM,
                    plantSpacingM:  widget.field.plantSpacingM,
                    plantationDate: widget.field.plantationDate,
                  ),

              // ── Plant buffer circles (translucent, spacing-based) ──
              // Only shown when crop animation is OFF — avoids green dots
              // appearing on top of the crop animation layer.
              if (!_showCrops && _plotAnalysisTileUrls.isEmpty)
                _PlantBufferLayer(
                  polygon:      polygon,
                  rowSpacingM:  widget.field.rowSpacingM,
                  plantSpacingM: widget.field.plantSpacingM,
                ),
              // ── Analysis overlay — polygon tint, then GEE tiles, crops on top ──
              if (_plotAnalysisTileUrls.isNotEmpty && polygon.length >= 3) ...[
                PolygonLayer(polygons: [
                  Polygon(
                    points:           polygon,
                    color:            _layerFillColor(_plotAnalysisTileUrls.keys.first)
                        .withOpacity(_showLayerTiles ? 0.22 : 0.38),
                    borderColor:      Colors.transparent,
                    borderStrokeWidth: 0,
                    isFilled:         true,
                  ),
                ]),
                // ── AI scanning sweep — plays while waiting for the real
                // GEE tiles, so the field is visibly "being scanned"
                // rather than just tinted and sitting still.
                if (!_showLayerTiles)
                  _FieldScanSweep(polygon: polygon, animation: _scanCtrl),
                if (_showLayerTiles)
                  _FieldGeeTileOverlay(
                    key: ValueKey(_plotAnalysisTileUrls.values.first),
                    mapController: _mapCtrl,
                    urlTemplate: _plotAnalysisTileUrls.values.first,
                    polygon: polygon,
                  ),
                if (_showCrops)
                  CropFieldLayer(
                    key: ValueKey(
                      'layer_${widget.field.id}_${widget.field.crop}_'
                      '${_plotAnalysisTileUrls.keys.first}',
                    ),
                    polygon:       polygon,
                    cropType:      widget.field.hasCrop ? widget.field.crop : '',
                    fieldName:     widget.field.name,
                    fieldId:       widget.field.id,
                    windSpeedMs:   _weather?.windSpeedMs ?? 0.0,
                    windDeg:       _weather?.windDeg     ?? 270.0,
                    heatmapActive: true,
                    rowSpacingM:    widget.field.rowSpacingM,
                    plantSpacingM:  widget.field.plantSpacingM,
                    plantationDate: widget.field.plantationDate,
                  ),
              ],


              // ── Farm-status heatmap clipped to polygon ─────────────────
              // Layer applied via PolygonLayer above

              // ── Google Maps style path trail ──────────────────────
              // Layer 1: Solid blue polyline (the path itself)
              if (_footprintTrail.length >= 2)
                PolylineLayer(polylines: [
                  // White border stroke (slightly wider, behind)
                  Polyline(
                    points: _footprintTrail,
                    color: Colors.white.withOpacity(0.90),
                    strokeWidth: 6.0,
                  ),
                  // Blue fill stroke (on top)
                  Polyline(
                    points: _footprintTrail,
                    color: const Color(0xFF1E88E5),
                    strokeWidth: 4.0,
                  ),
                ]),
              // Layer 2: Small glowing waypoint dots every 5 points
              if (_footprintTrail.length >= 2)
                MarkerLayer(
                  markers: List.generate(_footprintTrail.length, (i) {
                    // Only show a dot every 5th point — avoids clutter
                    if (i % 5 != 0 || i == _footprintTrail.length - 1) {
                      return Marker(
                          point: _footprintTrail[i],
                          width: 0, height: 0,
                          child: const SizedBox.shrink());
                    }
                    final opacity = _footprintOpacity[i].clamp(0.25, 0.85);
                    return Marker(
                      point: _footprintTrail[i],
                      width: 8, height: 8,
                      child: Opacity(
                        opacity: opacity,
                        child: Container(
                          width: 8, height: 8,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white,
                            border: Border.all(
                                color: const Color(0xFF1E88E5), width: 2),
                          ),
                        ),
                      ),
                    );
                  }),
                ),
              if (_userPos != null)
                MarkerLayer(markers: [
                  // Pulsing accuracy ring (Google Maps style blue halo)
                  Marker(
                    point: _userPos!,
                    width: 72, height: 72,
                    child: AnimatedBuilder(
                      animation: _pulseCtrl,
                      builder: (_, __) => Container(
                        width: 72, height: 72,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: const Color(0xFF1E88E5)
                              .withOpacity(0.08 + _pulseCtrl.value * 0.10),
                          border: Border.all(
                            color: const Color(0xFF1E88E5)
                                .withOpacity(0.25 + _pulseCtrl.value * 0.20),
                            width: 1.5,
                          ),
                        ),
                      ),
                    ),
                  ),
                  // Walking figure (smaller — 40x40 instead of 56x56)
                  Marker(
                    point: _userPos!,
                    width: 40, height: 40,
                    child: WalkingManMarker(
                      heading: _deviceHeading,
                      isMoving: _isMoving,
                    ),
                  ),
                ]),

              // ── Alert pin — shown when farmer taps an alert card ──
              if (_alertPinPos != null)
                MarkerLayer(markers: [
                  Marker(
                    point: _alertPinPos!,
                    width: 44,
                    height: 58,
                    alignment: Alignment.bottomCenter,
                    child: _AlertPin(type: _alertPinType ?? 'pest',
                        onDismiss: () => setState(() {
                          _alertPinPos  = null;
                          _alertPinType = null;
                        })),
                  ),
                ]),
            ],
          ),         // end FlutterMap
          ),         // end Transform (drone perspective)
          ),         // end SizedBox (expanded map)
          )),        // end OverflowBox + RepaintBoundary
        ),           // end Positioned.fill

        // Navigation distance is screen UI; the actual target remains a
        // LatLng marker on the map, so this label never affects map geometry.
        if (_navigationTargetMarker != null)
          Positioned(
            top: MediaQuery.of(context).padding.top + 128,
            left: 16,
            child: IgnorePointer(
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 9),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.95),
                  borderRadius: BorderRadius.circular(18),
                  boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 10, offset: Offset(0, 3))],
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.navigation_rounded, color: Color(0xFF1976D2), size: 18),
                  const SizedBox(width: 6),
                  Text(
                    _navigationDistanceM == null
                        ? 'Getting distance…'
                        : '${_formatNavigationDistance(_navigationDistanceM!)} to ${_navigationTargetMarker!.displayLabel}',
                    style: const TextStyle(color: Color(0xFF123A63), fontSize: 12.5, fontWeight: FontWeight.w800),
                  ),
                ]),
              ),
            ),
          ),

        // ─── ATMOSPHERIC DEPTH GRADIENT (drone mode only) ────────────
        if (_droneMode)
          Positioned(
            top: 0, left: 0, right: 0,
            height: 80,
            child: IgnorePointer(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withOpacity(0.28),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
          ),

        // ─── LIVE ENVIRONMENT OVERLAY (weather + time-of-day) ─────────
        Positioned.fill(
          child: LiveEnvironmentOverlay(
            weather: _weather,
            isLoading: _weatherLoading,
          ),
        ),

        // ─── RAIN OVERLAY (only when raining / thunderstorm) ──────────
        Positioned.fill(
          child: RainOverlay(weather: _weather),
        ),

        // ─── BASE GRADIENT (always-on vignette for UI legibility) ─────
        IgnorePointer(
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withOpacity(0.45),
                  Colors.transparent,
                  Colors.black.withOpacity(0.6),
                ],
                stops: const [0, 0.4, 1],
              ),
            ),
          ),
        ),

        // ─── WEATHER ALERT BANNER ────────────────────────────────────
        Positioned(
          top: 0, left: 0, right: 0,
          child: WeatherAlertBanner(weather: _weather),
        ),

        // ─── ENGAGEMENT POPUP — always center-screen ──────────────────
        // Hidden during the app tour so alerts don't distract from the walkthrough.
        // Every category shows AnimalPopupOverlay now, not just the ones with
        // an animal GIF — it already falls back to the plain Material icon
        // when a config's gifAsset is null, so Irrigation/AI Assistant/AI
        // Camera (no animal assigned) still look right, just icon-only.
        if (_bubbleConfig != null && !_showAppTour && !_showFarmerSplash)
          AnimalPopupOverlay(
            key: ValueKey(_bubbleConfig!.id),
            config: _bubbleConfig!,
            onDismissed: () => setState(() => _bubbleConfig = null),
          ),

        // ─── TOP-LEFT FIELD STATS INSET (per-pixel from cached grid) ─────
        // ─── WINDY ANIMATED OVERLAY ──────────────────────────────────

        // ─── LIVE WEATHER READOUT — transparent, sits directly over the map ───
        // Hidden while a farm notification (bubble popup or the Today's Plan
        // intro card) is on screen, so it doesn't visually compete with it —
        // reappears as soon as that notification is dismissed.
        Positioned(
          bottom: 122 + MediaQuery.of(context).padding.bottom, // moved down ~3cm
          left: 16, // moved right ~0.5cm
          child: SlideTransition(
            position: _slideLeft,
            child: IgnorePointer(
              ignoring: _bubbleConfig != null || _showTodaysPlanIntro,
              child: AnimatedOpacity(
                duration: const Duration(milliseconds: 250),
                opacity: (_bubbleConfig != null || _showTodaysPlanIntro) ? 0.0 : 1.0,
                child: _buildWeatherReadout(),
              ),
            ),
          ),
        ),



        // ─── 3D / 2D SLIDER TOGGLE — just below the profile avatar ──
        Positioned(
          top: 172,
          right: 16,
          child: GestureDetector(
            onTap: () {
              // Tap to toggle 3D/2D
              if (!_droneMode) {
                final center = widget.field.center;
                _flyToPoint(LatLng(center[0], center[1]),
                    zoom: 18.5, bearing: _droneBearing, enableDrone: true);
              } else {
                _exitDroneView();
              }
            },
            onHorizontalDragEnd: (details) {
              // Swipe left → 3D, swipe right → 2D
              if (details.primaryVelocity == null) return;
              if (details.primaryVelocity! < -50 && !_droneMode) {
                final center = widget.field.center;
                _flyToPoint(LatLng(center[0], center[1]),
                    zoom: 18.5, bearing: _droneBearing, enableDrone: true);
              } else if (details.primaryVelocity! > 50 && _droneMode) {
                _exitDroneView();
              }
            },
            child: AnimatedContainer(
              key: _tourKeyDroneView,
              duration: const Duration(milliseconds: 300),
              curve: Curves.easeInOut,
              width: 64, height: 30,
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.75),
                borderRadius: BorderRadius.circular(17),
                border: Border.all(
                  color: Colors.white.withOpacity(0.20), width: 1.2),
                boxShadow: [BoxShadow(
                  color: Colors.black.withOpacity(0.35),
                  blurRadius: 10, offset: const Offset(0, 3))],
              ),
              child: Stack(children: [
                // Sliding indicator
                AnimatedAlign(
                  duration: const Duration(milliseconds: 300),
                  curve: Curves.easeInOut,
                  alignment: _droneMode
                      ? Alignment.centerLeft
                      : Alignment.centerRight,
                  child: Container(
                    width: 30, height: 22,
                    margin: const EdgeInsets.all(4),
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: _droneMode
                            ? [AppColors.primary, AppColors.secondary]
                            : [const Color(0xFF37474F), const Color(0xFF546E7A)],
                        begin: Alignment.topLeft, end: Alignment.bottomRight),
                      borderRadius: BorderRadius.circular(13),
                      boxShadow: [BoxShadow(
                        color: (_droneMode ? AppColors.primary : Colors.black)
                            .withOpacity(0.35),
                        blurRadius: 6)],
                    ),
                  ),
                ),
                // Labels
                Row(children: [
                  Expanded(child: Center(child: TX('3D',
                      style: TextStyle(
                          fontSize: 10, fontWeight: FontWeight.w900,
                          color: _droneMode
                              ? Colors.white
                              : Colors.white.withOpacity(0.45))))),
                  Expanded(child: Center(child: TX('2D',
                      style: TextStyle(
                          fontSize: 10, fontWeight: FontWeight.w900,
                          color: !_droneMode
                              ? Colors.white
                              : Colors.white.withOpacity(0.45))))),
                ]),
              ]),
            ),
          ),
        ),

        // ─── TILT SLIDER (drone mode only) — below the 3D/2D toggle ──
        // Vertical pill — drag UP to increase tilt, DOWN to decrease.
        // The RotatedBox(quarterTurns:3) makes the horizontal Slider
        // vertical and inverts the drag direction so up = increase.
        if (_droneMode)
          Positioned(
            top: 172 + 30 + 14, // just below the (now smaller) 3D/2D toggle
            right: 28, // roughly centered under the 64-wide toggle
            child: SizedBox(
              height: 200,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // ↑ hint
                  Icon(Icons.keyboard_arrow_up_rounded,
                      color: Colors.white.withOpacity(0.7), size: 16),
                  Expanded(
                    child: Container(
                      width: 32,
                      decoration: BoxDecoration(
                        color: Colors.black.withOpacity(0.55),
                        borderRadius: BorderRadius.circular(16),
                        border: Border.all(
                            color: AppColors.primary.withOpacity(0.4),
                            width: 1.2),
                        boxShadow: [BoxShadow(
                          color: AppColors.primary.withOpacity(0.2),
                          blurRadius: 8,
                        )],
                      ),
                      child: RotatedBox(
                        quarterTurns: 3,
                        child: SliderTheme(
                          data: SliderTheme.of(context).copyWith(
                            trackHeight: 3,
                            thumbShape: const RoundSliderThumbShape(
                                enabledThumbRadius: 6),
                            overlayShape: const RoundSliderOverlayShape(
                                overlayRadius: 10),
                            activeTrackColor: AppColors.primary,
                            inactiveTrackColor:
                                Colors.white.withOpacity(0.15),
                            thumbColor: Colors.white,
                            overlayColor: AppColors.primary.withOpacity(0.2),
                          ),
                          child: Slider(
                            value: _droneTilt,
                            min: 0.0,
                            max: 0.62,
                            onChanged: (v) =>
                                setState(() => _droneTilt = v),
                          ),
                        ),
                      ),
                    ),
                  ),
                  // ↓ hint
                  Icon(Icons.keyboard_arrow_down_rounded,
                      color: Colors.white.withOpacity(0.7), size: 16),
                ],
              ),
            ),
          ),

              // ── Wind animation toggle ───────────────────────────
        // ─── MARKET MARQUEE – pinned to very top of screen ───────────
        Positioned(
          top: 0, left: 0, right: 0,
          child: SlideTransition(
            position: _slideRight,
            child: FadeTransition(
              opacity: _fadeTop,
              child: SafeArea(
                bottom: false,
                child: MarketMarqueeWidget(
                  onTap: () => setState(() => _panel = ActivePanel.market),
                  lat: widget.field.center[0],
                  lon: widget.field.center[1],
                ),
              ),
            ),
          ),
        ),

        // ─── TOP LEFT: ACTIVE FIELD badge ──────────────────────────────
        // Hidden when a farm-status layer panel is open (panel covers it).
        if (_plotAnalysisTileUrls.isEmpty)
        Positioned(
          top: 108, left: 12, right: 82,
          child: GestureDetector(
              onTap: () => setState(() => _panel = ActivePanel.lands),
              onDoubleTap: _toggleCinemaMode,
              child: Container(
            key: _tourKeyActiveField,
                        padding: const EdgeInsets.symmetric(
                            horizontal: 16, vertical: 9),
                        decoration: const BoxDecoration(),
                        child: Row(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Active plot info — Flexible so a long
                              // field name wraps onto a second line
                              // instead of pushing the weather chip off
                              // the Positioned's bounded width and
                              // overlapping it.
                              Flexible(
                                child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Row(mainAxisSize: MainAxisSize.min, children: [
                                    Container(
                                      width: 6, height: 6,
                                      decoration: const BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: Color(0xFF69F0AE),
                                      ),
                                    ),
                                    const SizedBox(width: 5),
                                    Builder(builder: (ctx) => Text(AppStrings.of(ctx).activeField,
                                        style: const TextStyle(
                                            fontSize: 12,
                                            fontWeight: FontWeight.w900,
                                            color: Color(0xFFF59E0B),
                                            letterSpacing: 1.5))),
                                  ]),
                                  const SizedBox(height: 2),
                                  TX(widget.field.name,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                          fontSize: 18,
                                          fontWeight: FontWeight.w900,
                                          color: Colors.white,
                                          letterSpacing: -0.5)),
                                  // Grapes-only current-stage shortcut —
                                  // its own GestureDetector so a tap here
                                  // opens Stages directly instead of the
                                  // lands panel the rest of this card opens.
                                  if (_isGrapesField && _grapeStageLabel != null) ...[
                                    const SizedBox(height: 3),
                                    GestureDetector(
                                      behavior: HitTestBehavior.opaque,
                                      onTap: () => Navigator.of(context).push(MaterialPageRoute(
                                          builder: (_) => DiaryCalendarScreen(
                                              field: widget.field, startInStagesMode: true))),
                                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                                        const Text('🍇', style: TextStyle(fontSize: 11)),
                                        const SizedBox(width: 4),
                                        Flexible(
                                          child: Text(_grapeStageLabel!,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                  fontSize: 12.5,
                                                  fontWeight: FontWeight.w700,
                                                  color: Colors.white,
                                                  decoration: TextDecoration.underline,
                                                  decorationColor: Colors.white70)),
                                        ),
                                        const SizedBox(width: 2),
                                        const Icon(Icons.chevron_right_rounded, size: 15, color: Colors.white70),
                                      ]),
                                    ),
                                  ],
                                ],
                              ),
                              ),
                              // Weather chip — in cinema mode it slides
                              // completely off the right edge of the
                              // screen (not just its own width), leaving
                              // only the active-field name + 2D/3D toggle.
                              ...[
                                const SizedBox(width: 10),
                                AnimatedBuilder(
                                  animation: _cinemaCtrl,
                                  builder: (context, child) {
                                    final screenW =
                                        MediaQuery.of(context).size.width;
                                    final dx = _cinemaCtrl.value * screenW;
                                    return Transform.translate(
                                      offset: Offset(dx, 0),
                                      child: Opacity(
                                        opacity: 1.0 - _cinemaCtrl.value,
                                        child: IgnorePointer(
                                          ignoring: _cinemaMode,
                                          child: child,
                                        ),
                                      ),
                                    );
                                  },
                                  child: LiveWeatherFlipBadge(
                                    key: _tourKeyWeather,
                                    weather: _weather,
                                    isLoading: _weatherLoading,
                                    onTap: _openWeatherSheet,
                                  ),
                                ),
                              ],
                              // Notification bell — laid out as a normal
                              // Row sibling right after the weather chip,
                              // rather than a separately fixed-position
                              // element elsewhere on screen. Two
                              // independently-positioned widgets guessing
                              // at each other's coordinates is exactly
                              // what let them overlap before (the bell
                              // sat at a hardcoded screen offset with no
                              // idea how wide the weather chip actually
                              // rendered); a Row lays out its children
                              // left-to-right and physically cannot
                              // overlap them.
                              const SizedBox(width: 10),
                              SlideTransition(
                                position: _slideRight,
                                child: GestureDetector(
                                  onTap: () async {
                                    setState(() => _unreadNotifCount = 0); // instant feedback
                                    await Navigator.of(context).push(MaterialPageRoute(
                                        builder: (_) => const NotificationCenterScreen()));
                                    _refreshUnreadCount(); // picks up anything new that arrived meanwhile
                                  },
                                  child: Stack(clipBehavior: Clip.none, children: [
                                    Container(
                                      width: 44, height: 44,
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        color: Colors.black.withOpacity(0.35),
                                        border: Border.all(color: Colors.white.withOpacity(0.25)),
                                        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.25), blurRadius: 8)],
                                      ),
                                      child: const Icon(Icons.notifications_rounded, color: Colors.white, size: 22),
                                    ),
                                    if (_unreadNotifCount > 0)
                                      Positioned(
                                        top: -3, right: -3,
                                        child: Container(
                                          padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                                          constraints: const BoxConstraints(minWidth: 18, minHeight: 18),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFE53935),
                                            borderRadius: BorderRadius.circular(9),
                                            border: Border.all(color: Colors.white, width: 1.5),
                                          ),
                                          alignment: Alignment.center,
                                          child: TX(_unreadNotifCount > 9 ? '9+' : '$_unreadNotifCount',
                                              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Colors.white)),
                                        ),
                                      ),
                                  ]),
                                ),
                              ),
                            ]),
                      ),
            ), // end GestureDetector active field tap
        ),

        // ─── Crop suggestion banner — shown only when this plot has no
        // crop registered yet. Uses real soil data + current season;
        // see crop_suggestion_service.dart for exactly what it does and
        // does not account for. ──────────────────────────────────────
        if (!widget.field.hasCrop)
          Positioned(
            top: 170, left: 12, right: 12,
            child: Builder(builder: (context) {
              final suggestions = CropSuggestionService.suggest(widget.field.soilData);
              final season = CropSuggestionService.currentSeason();
              if (suggestions.isEmpty) return const SizedBox.shrink();
              return Container(
                padding: const EdgeInsets.all(14),
                decoration: BoxDecoration(
                  color: const Color(0xFF1B5E20).withOpacity(0.92),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: Colors.white24),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    const Icon(Icons.eco_rounded, color: Colors.white, size: 16),
                    const SizedBox(width: 6),
                    TX('SUGGESTED FOR THIS FIELD · ${CropSuggestionService.seasonLabel(season)}',
                        style: const TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800,
                            color: Colors.white, letterSpacing: 0.6)),
                  ]),
                  const SizedBox(height: 8),
                  ...suggestions.map((s) => Padding(
                    padding: const EdgeInsets.only(bottom: 4),
                    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const TX('•  ', style: TextStyle(color: Colors.white, fontWeight: FontWeight.w900)),
                      Expanded(child: Text.rich(TextSpan(children: [
                        TextSpan(text: s.name, style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 13)),
                        TextSpan(text: '  —  ${s.reason}', style: const TextStyle(color: Colors.white70, fontSize: 12)),
                      ]))),
                    ]),
                  )),
                  const SizedBox(height: 4),
                  const TX(
                    'Based on this field\'s soil and the current season — not a substitute '
                    'for your local agricultural officer\'s recommendation. Regional crop '
                    'trends aren\'t factored in yet.',
                    style: TextStyle(fontSize: 10, color: Colors.white54, height: 1.3),
                  ),
                ]),
              );
            }),
          ),

        // ─── FLOATING LAYER POLYGON — just below mandi bar ──────────
        // Moved from top:162 to top:62 so it sits below the market ticker
        // but ABOVE the active field badge, covering it when a layer is on.
        // ─── TOP LEFT: MINI-MAP (shown when layer active) ────────────────
        if (_plotAnalysisTileUrls.isNotEmpty &&
            _showMiniMapInset &&
            widget.field.polygon.length >= 3)
          Positioned(
            top: _MapInsetLayout.top(context),
            left: _MapInsetLayout.left,
            width: _MapInsetLayout.width(context),
            height: _MapInsetLayout.height(context),
            child: _SyncedMiniMap(
              key:         ValueKey('farm_layer_minimap_${_plotAnalysisTileUrls.values.first}'),
              polygon:     widget.field.polygon,
              layerColor:  _layerFillColor(_plotAnalysisTileUrls.keys.first),
              borderColor: _layerAccentColor(_plotAnalysisTileUrls.keys.first),
              tileUrl:     _plotAnalysisTileUrls.values.first,
              onRecenter:  _recenterOnActiveLayer,
              onClose:     _closeActiveFarmLayer,
            ),
          ),

        // ─── TOP RIGHT: PROFILE AVATAR — always visible ──
        Positioned(
          top: 110, right: 16,
          child: AnimatedOpacity(
            duration: const Duration(milliseconds: 200),
            opacity: 1.0,
            child: IgnorePointer(
              ignoring: false,
              child: SlideTransition(
            position: _slideRight,
            child: GestureDetector(
            onTap: () => setState(() => _showProfile = true),
            onLongPress: kDebugMode
                ? () => setState(() => _showDebug = true)
                : null,
            child: Stack(
              clipBehavior: Clip.none,
              children: [
                Container(
                  width: 54, height: 54,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: const LinearGradient(
                      colors: [AppColors.primary, AppColors.secondary],
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                    ),
                    border: Border.all(color: Colors.white, width: 2),
                    boxShadow: [
                      BoxShadow(
                          color: Colors.black.withOpacity(0.3),
                          blurRadius: 10)
                    ],
                  ),
                  child: ClipOval(
                    child: (_profilePhotoUrl != null && _profilePhotoUrl!.isNotEmpty)
                        ? Image.network(_profilePhotoUrl!, fit: BoxFit.cover, width: 54, height: 54,
                            errorBuilder: (_, __, ___) => Center(
                                child: TX(_initials,
                                    style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w900,
                                        fontSize: 19))))
                        : Center(
                            child: TX(_initials,
                                style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w900,
                                    fontSize: 19)),
                          ),
                  ),
                ),
                // Streak flame badge — shown only when streak > 0
                if (widget.streak > 0)
                  Positioned(
                    right: -4, bottom: -4,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 5, vertical: 2),
                      decoration: BoxDecoration(
                        color: widget.streak >= 7
                            ? const Color(0xFFFF6D00)
                            : const Color(0xFFFFA000),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(color: Colors.white, width: 1.5),
                        boxShadow: [
                          BoxShadow(
                              color: Colors.orange.withOpacity(0.5),
                              blurRadius: 6)
                        ],
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          TX(
                            StreakService.streakEmoji(widget.streak),
                            style: const TextStyle(fontSize: 12),
                          ),
                          const SizedBox(width: 2),
                          TX(
                            '${widget.streak}',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.w900,
                              fontSize: 12,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            ),
          ),
            ), // end SlideTransition profile
            ), // IgnorePointer
          ), // AnimatedOpacity
        ),

        // ─── STREAK CELEBRATION TOAST ─────────────────────────────
        if (_showStreakToast)
          Positioned(
            top: 140, left: 16, right: 16,
            child: _StreakToast(
              streak: widget.streak,
              onDismiss: () => setState(() => _showStreakToast = false),
            ),
          ),

        // ─── CARBON CREDIT NUDGE ────────────────────────────────────
        if (_showCarbonCreditPopup && !_showStreakToast)
          Positioned(
            top: 140, left: 16, right: 16,
            child: _CarbonCreditPopup(
              field: widget.field,
              onDismiss: () => setState(() => _showCarbonCreditPopup = false),
            ),
          ),

        // map btn moved into unified left column above
        // nav arrow moved into unified left column above

        // ─── RIGHT: CLUSTER FABs + GEAR/CROSS TOGGLE ─────────────
        Positioned(
          right: 16 + mq.padding.right,
          top: mq.padding.top + 4,
          bottom: mq.padding.bottom + 4,
          child: SlideTransition(
            position: _slideRight,
            child: Center(
            child: TapRegion(
              onTapOutside: (_) {
                // While a layer is on, ignore outside taps (map drags were
                // collapsing the cluster and turning the layer off).
                if (_farmStatusLayerActive) return;
                if (_openCluster != null) {
                  setState(() => _openCluster = null);
                }
              },
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  // ── The active cluster IS the morphing FAB (always shown) ──
                  // No AnimatedSize: clusters share one fixed box, so swapping
                  // them does not move the trigger button.
                  KeyedSubtree(
                    key: _tourKeyGear,
                    child: AnimatedOpacity(
                      opacity: _bubbleConfig != null ? 0.0 : 1.0,
                      duration: const Duration(milliseconds: 250),
                      child: IgnorePointer(
                        ignoring: _bubbleConfig != null,
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            // ── AI HELP cluster (AI Scan, Assist, AI Cam) ──
                            if (_activeClusterKey == 'ai_help')
                            ClusterFab(
                                key: _tourKeyAiHelp,
                                clusterName: 'CROPO HELP',
                                clusterIcon: Icons.auto_awesome,
                                clusterImage: 'assets/images/ai_help.png',
                                clusterColor: const Color(0xFF2E7D32),
                                isOpen: _openCluster == 'ai_help',
                                onToggle: () { _lastInteractionTime = DateTime.now(); setState(() =>
                                    _openCluster =
                                        _openCluster == 'ai_help' ? null : 'ai_help'); },
                                onDoubleTap: () { _lastInteractionTime = DateTime.now(); _cycleActiveCluster(); },
                                onClose: () => setState(() => _openCluster = null),
                                arcStartDeg: 176.0,
                                arcEndDeg:   268.0,
                                arcRadius:   fabAiHelp * 0.42,
                                sizeBox:     fabAiHelp,
                                items: [
                                  ClusterFabItem(
                                    icon: Icons.document_scanner,
                                    iconImage: 'assets/images/ai_scan.png',
                                    label: tr('CROPO SCAN'),
                                    color: AppColors.accent,
                                    onTap: () => _pushFullScreen(context,
                                        ScanPanel(
                                            onClose: () => Navigator.of(context).pop()),
                                        featureCode: 'pest_disease', featureLabel: 'CROPO Scan'),
                                  ),

                                  ClusterFabItem(
                                    icon: Icons.straighten_rounded,
                                    label: tr('MEASURE'),
                                    color: const Color(0xFF0288D1),
                                    // measurement is always free on every plan — no lock needed
                                    onTap: () => _pushFullScreen(context,
                                        MeasureScreen(
                                          fieldCenter: LatLng(
                                              widget.field.center[0],
                                              widget.field.center[1]),
                                          initialZoom:    _mapCtrl.camera.zoom,
                                          tileUrl:        _tileUrl,
                                          fieldName:      widget.field.name,
                                          polygon:        widget.field.polygon,
                                          crop:           widget.field.crop,
                                          rowSpacingM:    widget.field.rowSpacingM,
                                          plantSpacingM:  widget.field.plantSpacingM,
                                          plantationDate: widget.field.plantationDate,
                                        )),
                                  ),

                                  ClusterFabItem(
                                    icon: Icons.camera_enhance_outlined,
                                    iconImage: 'assets/images/ai_cam.png',
                                    label: tr('CROPO CAM'),
                                    color: const Color(0xFF7C3AED),
                                    onTap: () => _pushFullScreen(context,
                                        GrapeCountPanel(
                                            cropName: widget.field.crop,
                                            fieldArea: widget.field.area,
                                            onClose: () => Navigator.of(context).pop()),
                                        featureCode: 'fruit_counter', featureLabel: 'CROPO Cam'),
                                  ),
                                ],
                              ),

                              // ── FARM BOARD cluster (Insights, Soil) ──────
                              if (_activeClusterKey == 'farm_board')
                              ClusterFab(
                                key: _tourKeyFarmBoard,
                                clusterName: 'FARM BOARD',
                                clusterIcon: Icons.dashboard_outlined,
                                clusterImage: 'assets/images/farmboard.png',
                                clusterColor: const Color(0xFF2E7D32),
                                isOpen: _openCluster == 'farm_board',
                                onToggle: () => setState(() =>
                                    _openCluster =
                                        _openCluster == 'farm_board' ? null : 'farm_board'),
                                onDoubleTap: () { _lastInteractionTime = DateTime.now(); _cycleActiveCluster(); },
                                onClose: () => setState(() => _openCluster = null),
                                arcStartDeg: 190.0,
                                arcEndDeg:   268.0,
                                arcRadius:   fabFarmBoard * 0.42,
                                sizeBox:     fabFarmBoard,
                                items: [
                                  ClusterFabItem(
                                    icon: Icons.lightbulb_outline,
                                    label: tr('INSIGHTS'),
                                    color: const Color(0xFFFBC02D),
                                    onTap: () => _pushFullScreen(context,
                                        InsightsFullScreen(
                                          soilData: widget.field.soilData,
                                          fieldLat: widget.field.center[0],
                                          fieldLon: widget.field.center[1],
                                          plotName: widget.field.plotNameForAnalysis,
                              field: widget.field,
                              actionableAlerts: widget.actionableAlerts,
                                        ),
                                        featureCode: 'field_score', featureLabel: 'Insights'),
                                  ),
                                  ClusterFabItem(
                                    icon: Icons.terrain,
                                    label: tr('SOIL'),
                                    color: AppColors.secondary,
                                    onTap: () => _pushFullScreen(context,
                                        SoilDashboardScreen(
                                        soilData:       widget.field.soilData,
                                        polygon:        widget.field.polygon,
                                        center:         widget.field.center,
                                        plotName:       widget.field.plotNameForAnalysis,
                                        plantationDate: widget.field.plantationDate,
                                        fieldDisplayName: widget.field.name,
                                        cropType: widget.field.crop,
                                        cropVariety: widget.field.cropVariety,
                                        cropStage: widget.field.stage,
                                        areaText: widget.field.area,
                                        onClose: () => Navigator.of(context).pop(),
                                      ),
                                      featureCode: 'nutrient_uptake', featureLabel: 'Soil Nutrients Analytics'),
                                  ),
                                  ClusterFabItem(
                                    icon: Icons.storefront_rounded,
                                    label: tr('MARKET'),
                                    color: const Color(0xFF1565C0),
                                    onTap: () => _pushFullScreen(context,
                                        MarketStorageScreen(
                                          fieldLat:  widget.field.center[0],
                                          fieldLon:  widget.field.center[1],
                                          fieldName: widget.field.name,
                                        ),
                                        featureCode: 'market_storage', featureLabel: 'Market & Storage'),
                                  ),

                                ],
                              ),

                              // ── FARM STATUS cluster (NDVI/NDWI/Pest layers) ──
                              if (_activeClusterKey == 'map_layers')
                              MapLayersCluster(
                                key: _tourKeyMapLayers,
                                isOpen: _openCluster == 'map_layers',
                                onToggle: () => setState(() =>
                                    _openCluster =
                                        _openCluster == 'map_layers' ? null : 'map_layers'),
                                onDoubleTap: () { _lastInteractionTime = DateTime.now(); _cycleActiveCluster(); },
                                plotName: widget.field.plotNameForAnalysis,
                                analysisEndDate:
                                    DateFormat('yyyy-MM-dd').format(DateTime.now()),
                                onAnalysisLayer: _onPlotAnalysisLayer,
                                sizeBox: fabMapLayers,
                              ),

                              const SizedBox(height: 6),
                          ],
                        ),
                      ),
                    ),
                  ),

                ],
              ),
            ),
          ),
            ), // end SlideTransition right FABs
        ),

        // ── BOTTOM BAR: drop + asko + leaf + chatbot ──────────────
        Positioned(
          bottom: 24, left: 16, right: 16,
          child: SlideTransition(
            position: _slideLeft,
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.center,
              children: [

                // ── Pill 1: Drop icon + "Soil Moisture" label (no bar) ────
                Expanded(
                  child: GestureDetector(
                    onTap: () => _pushFullScreen(context, InsightsFullScreen(
                      soilData: widget.field.soilData,
                      fieldLat: widget.field.center[0],
                      fieldLon: widget.field.center[1],
                      plotName: widget.field.plotNameForAnalysis,
                      field: widget.field,
                      actionableAlerts: widget.actionableAlerts,
                      initialSection: 'moisture',
                    ), featureCode: 'irrigation', featureLabel: 'Soil Moisture'),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.water_drop_rounded, size: 24, color: Color(0xFF4FC3F7)),
                      const SizedBox(height: 2),
                      TX((_bgFetching && !_bgReady) ? '...' : (_bgValues['💧'] ?? '––'),
                          style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 13,
                              color: Colors.white)),
                      const SizedBox(height: 1),
                      const TX('Soil Moisture', style: TextStyle(fontSize: 11,
                          fontWeight: FontWeight.w600, color: Colors.white70)),
                    ]),
                  ),
                ),

                // ── AskO directly in middle — no pill, bigger ─────────────
                Padding(
                  key: _tourKeyAskO,
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: _BottomBarAskO(
                    field: widget.field,
                    weather: _weather,
                    alerts: widget.actionableAlerts,
                    onTap: _toggleUserLocation,
                  ),
                ),

                // ── Pill 2: Leaf icon + "Field Score" label (no bar) ──────
                Expanded(
                  child: GestureDetector(
                    onTap: () => InsightsFullScreen.pushNutrientDetail(
                      context,
                      soilData: widget.field.soilData,
                      plotName: widget.field.plotNameForAnalysis,
                      crop: widget.field.crop,
                      actionableAlerts: widget.actionableAlerts,
                      plotArea: widget.field.area,
                    ),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const Icon(Icons.eco_rounded, size: 24, color: Color(0xFF81C784)),
                      const SizedBox(height: 2),
                      TX(_fieldScoreLabel, style: const TextStyle(
                          fontWeight: FontWeight.w900, fontSize: 13, color: Colors.white)),
                      const SizedBox(height: 1),
                      const TX('Field Score', style: TextStyle(fontSize: 11,
                          fontWeight: FontWeight.w600, color: Colors.white70)),
                    ]),
                  ),
                ),

                // ── Chatbot FAB — floating animated AskO chatbot ──
                Expanded(
                  key: _tourKeyAssist,
                  child: GestureDetector(
                    onTap: () => showModalBottomSheet(
                      context: context,
                      isScrollControlled: true,
                      backgroundColor: Colors.transparent,
                      builder: (_) => SubscriptionService.isFeatureActive('ai_chatbot')
                          ? AskOSheet(
                              field:   widget.field,
                              weather: _weather,
                              alerts:  widget.actionableAlerts,
                            )
                          : lockedChatSheet(context, featureLabel: 'AI Chatbot'),
                    ),
                    child: const _FloatingAskOBot(),
                  ),
                ),

              ],
            ),
          ), // end SlideTransition bottom bar
        ),

        // ─── MAP SETTINGS MODAL ───────────────────────────────────
        if (_showMapSettings)
          GestureDetector(
            onTap: () =>
                setState(() => _showMapSettings = false),
            child: Container(
              color: Colors.black54,
              child: Center(
                child: GestureDetector(
                  onTap: () {},
                  child: Container(
                    margin: const EdgeInsets.all(24),
                    padding: const EdgeInsets.all(24),
                    decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(32)),
                    child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(children: [
                            const Expanded(
                              child: TX('Map Details',
                                  style: TextStyle(
                                      fontSize: 20,
                                      fontWeight: FontWeight.w900)),
                            ),
                            IconButton(
                                onPressed: () => setState(
                                    () => _showMapSettings = false),
                                icon: const Icon(Icons.close)),
                          ]),
                          const SizedBox(height: 16),
                          Text(AppStrings.of(context).mapType,
                              style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w900)),
                          const SizedBox(height: 12),
                          Row(children: [
                            _mapTypeBtn('default', 'Default', '🗺️'),
                            const SizedBox(width: 12),
                            _mapTypeBtn('satellite', 'Satellite', '🛰️'),
                          ]),
                          const SizedBox(height: 12),
                          Row(children: [
                            _mapTypeBtn('mapbox', 'Streets', '🛣️'),
                            const SizedBox(width: 12),
                            _mapTypeBtn('google_satellite', 'Google Sat', '🌍'),
                          ]),
                          const SizedBox(height: 12),
                          Row(children: [
                            _mapTypeBtn('google_hybrid', 'Google Hybrid', '🔀'),
                            const SizedBox(width: 12),
                            const Expanded(child: SizedBox()),
                          ]),
                          const SizedBox(height: 20),
                          Text(AppStrings.of(context).layers,
                              style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w900)),
                          const SizedBox(height: 12),
                        ]),
                  ),
                ),
              ),
            ),
          ),

        // ─── PROFILE / SETTINGS PANEL ─────────────────────────────
        if (_showProfile)
          Positioned.fill(
            child: _ProfilePanel(
              userName:      widget.userName,
              plotCount:     widget.fields.length,
              streak:        widget.streak,
              longestStreak: widget.longestStreak,
              loggingOut:    _loggingOut,
              currentField:  widget.field,
              isPathRecording:        _manualPathRecording,
              pathRecordingStartTime: _manualPathStart,
              pathRecordingDistanceM: _manualPathDistance,
              onStartPathRecording:   _startManualPathRecording,
              onStopPathRecording:    _stopManualPathRecording,
              onClose: () => setState(() => _showProfile = false),
              onLogout: () async {
                setState(() => _loggingOut = true);
                DiaryService.log(category: DiaryCategory.account, title: 'Signed out');
                await widget.onLogout();
                if (mounted) setState(() => _loggingOut = false);
              },
              onProfilePhotoChanged: (url) => setState(() => _profilePhotoUrl = url),
            ),
          ),

        // ─── ALERT PIN BANNER + CLEAR PIN BUTTON ─────────────────────
        if (_alertPinPos != null)
          Positioned(
            bottom: 90, left: 12, right: 12,
            child: Row(children: [
              Expanded(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF1B2E1B).withOpacity(0.96),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(color: Colors.white12),
                  ),
                  child: TX(
                    '📍 ${_alertMsg ?? 'Alert detected'}',
                    style: const TextStyle(color: Colors.white, fontSize: 14, height: 1.4),
                    maxLines: 2, overflow: TextOverflow.ellipsis,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              GestureDetector(
                onTap: () => setState(() {
                  _alertPinPos  = null;
                  _alertPinType = null;
                  _alertMsg     = null;
                }),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: const Color(0xFF2E7D32).withOpacity(0.96),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                        color: const Color(0xFF69F0AE).withOpacity(0.4)),
                  ),
                  child: Text(AppStrings.of(context).clearPin,
                      style: const TextStyle(
                          color: Color(0xFF69F0AE),
                          fontSize: 14,
                          fontWeight: FontWeight.w700)),
                ),
              ),
            ]),
          ),

        // ─── SIDE PANELS ─────────────────────────────────────────
        if (_panel != ActivePanel.none)
          Positioned.fill(
            child: SidePanelController(
              type: _panel,
              onClose: () =>
                  setState(() => _panel = ActivePanel.none),
              onDoubleTapField: (id) {
                widget.onSelectField(id);
                setState(() => _panel = ActivePanel.none);
                // Enter cinema mode: slides everything away, only map+plot visible
                _toggleCinemaMode();
              },
              soilData: widget.field.soilData,
              alerts: widget.alerts,
              fields: widget.fields,
              selectedFieldId: widget.field.id,
              onSelectField: widget.onSelectField,
              onDeleteField: widget.onDeleteField,
              onRenameField: widget.onRenameField,
              onEditField: widget.onEditField,
              onAddNewField: widget.onAddNewField,
              onResolveAlert: widget.onResolveAlert,
              fieldLat: widget.field.center[0],
              fieldLon: widget.field.center[1],
            ),
          ),

        // Debug-only panel (long-press avatar). Hidden in release/Play builds.
        if (kDebugMode && _showDebug)
          Positioned.fill(
            child: GestureDetector(
              onTap: () => setState(() => _showDebug = false),
              child: Container(
                color: Colors.black.withOpacity(0.65),
                child: Center(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.all(16),
                    child: ApiDebugPanel(
                      onClose: () => setState(() => _showDebug = false),
                    ),
                  ),
                ),
              ),
            ),
          ),

        // ─── FARMER SPLASH OVERLAY (dashboard open animation) ─────────
        if (_showFarmerSplash)
          FarmerSplashOverlay(
            onDone: () {
              if (mounted) setState(() => _showFarmerSplash = false);
            },
          ),

        // ─── FARMER GREETING BUBBLE (pops from bottom) ────────────────
        if (_showFarmerGreeting && !_showFarmerSplash && !_showAppTour)
          FarmerGreetingBubble(
            onDismiss: () {
              if (mounted) setState(() => _showFarmerGreeting = false);
            },
          ),

        // ─── APP TOUR (every session, skippable) ─────────────────────
        if (_showAppTour)
          TourWrapper(
            tourKeys: TourKeys(
              activeField: _tourKeyActiveField,
              weather:     _tourKeyWeather,
              gear:        _tourKeyGear,
              aiHelp:      _tourKeyAiHelp,
              farmBoard:   _tourKeyFarmBoard,
              mapLayers:   _tourKeyMapLayers,
              myLands:     _tourKeyMyLands,
              droneView:   _tourKeyDroneView,
              leftFab:     _tourKeyLeftFab,
              askO:        _tourKeyAskO,
              assist:      _tourKeyAssist,
            ),
            onStepChanged: (stepId) {
              // Keep the FAB cluster visible while its steps are explained.
              if (stepId == 'fab_double' || stepId == 'fab_single') {
                _tourOpenClusterFabs();
              } else {
                _tourCloseClusterFabs();
              }
            },
            onComplete: () {
              _tourCloseClusterFabs();
              if (mounted) setState(() => _showAppTour = false);
              // Give the dashboard a beat to settle, then introduce Today's
              // Plan — it later "minimizes" into the profile avatar.
              Future.delayed(const Duration(milliseconds: 500), () {
                if (mounted) setState(() => _showTodaysPlanIntro = true);
              });
            },
          ),

        // ─── TODAY'S PLAN — shown once right after the tour, then
        //     genie-minimizes into the profile avatar ────────────────
        if (_showTodaysPlanIntro)
          _TodaysPlanIntroOverlay(
            field: widget.field,
            onDismiss: () {
              if (mounted) setState(() => _showTodaysPlanIntro = false);
            },
          ),
        if (_showFieldPopup)
          Positioned.fill(
            child: _FloatingFieldPopup(
            key: ValueKey('popup_$_popupShowGen'),
            useInsetLayout:    false,
            tapPos:            _popupTapPos,  // natural tap position
            values:            _bgReady ? _bgValues : null,
            isLoading:         _bgFetching || _loadingFieldPopup || _plotPixelGridLoading,
            pixelStatus:       _pixelStatus,
            pixelStatusLoading: _pixelStatusLoading || (_plotPixelGrid == null && _plotPixelGridLoading),
            pixelStatusError:  _pixelStatusError,
            onDismiss: () {
              _popupDismissTimer?.cancel();
              setState(() => _showFieldPopup = false);
            },
            onAddMark: _popupTapLatLng == null ? null : () {
              debugPrint('[Add a Mark] tapped — lat=${_popupTapLatLng!.latitude} '
                  'lng=${_popupTapLatLng!.longitude}');
              final at = _popupTapLatLng!;
              _popupDismissTimer?.cancel();
              setState(() => _showFieldPopup = false);
              showFieldMarkerTypePicker(context, onPicked: (type, label) {
                debugPrint('[Add a Mark] type picked: $type, label: tr("$label"');
                _addFieldMarker(at, type, label);
              });
            },
            onRetry: () {
              setState(() {
                _bgReady = false;
                _bgFetching = false;
                _bgValues = {};
                _plotPixelGrid = null;
              });
              _scheduleBgBarWarm();
              _loadPlotPixelGrid();
            },
            onNavigate: (panel) {
              _popupDismissTimer?.cancel();
              setState(() => _showFieldPopup = false);
              switch (panel) {
                case ActivePanel.soilMoisture:
                  // Soil Moisture → Soil Summary graph in InsightsFullScreen
                  _pushFullScreen(context, InsightsFullScreen(
                    soilData: widget.field.soilData,
                    fieldLat: widget.field.center[0],
                    fieldLon: widget.field.center[1],
                    plotName: widget.field.plotNameForAnalysis,
                field: widget.field,
                actionableAlerts: widget.actionableAlerts,
                    initialSection: ')moisture',
                  ), featureCode: 'irrigation', featureLabel: 'Soil Moisture');
                  break;
                case ActivePanel.waterUptake:
                  // Water Uptake → Irrigation Depth Analysis
                  _pushFullScreen(context, InsightsFullScreen(
                    soilData: widget.field.soilData,
                    fieldLat: widget.field.center[0],
                    fieldLon: widget.field.center[1],
                    plotName: widget.field.plotNameForAnalysis,
                field: widget.field,
                actionableAlerts: widget.actionableAlerts,
                    initialSection: 'water',
                  ), featureCode: 'irrigation', featureLabel: 'Water Uptake');
                  break;
                case ActivePanel.pestRisk:
                  // Pest Risk → Entomological Forecast
                  _pushFullScreen(context, InsightsFullScreen(
                    soilData: widget.field.soilData,
                    fieldLat: widget.field.center[0],
                    fieldLon: widget.field.center[1],
                    plotName: widget.field.plotNameForAnalysis,
                field: widget.field,
                actionableAlerts: widget.actionableAlerts,
                    initialSection: 'pest',
                  ), featureCode: 'pest_disease', featureLabel: 'Pest Risk');
                  break;
                case ActivePanel.soil:
                  // N-P-K → Soil Nutrients panel
                  _pushFullScreen(context, SoilDashboardScreen(
                    soilData: widget.field.soilData,
                    polygon:  widget.field.polygon,
                    center:   widget.field.center,
                    plotName: widget.field.plotNameForAnalysis,
                    plantationDate: widget.field.plantationDate,
                    fieldDisplayName: widget.field.name,
                    cropType: widget.field.crop,
                    cropVariety: widget.field.cropVariety,
                    cropStage: widget.field.stage,
                    areaText: widget.field.area,
                    onClose: () => Navigator.of(context).pop(),
                  ), featureCode: 'nutrient_uptake', featureLabel: 'Soil Nutrients Analytics');
                  break;
                default:
                  setState(() => _panel = panel);
              }
            },
          ),
          ),

      ]),
    );
  }

  // ── Post-tour health overlay — no GIF, just score badge ────────────────
  Widget _buildPostTourAnim() {
    final score = _fieldScore;
    final Color scoreColor = score == null ? AppColors.primary
        : score >= 70 ? const Color(0xFF00C853)
        : score >= 40 ? const Color(0xFFFBC02D)
        : const Color(0xFFE53935);
    return Positioned.fill(
      child: IgnorePointer(
        child: AnimatedOpacity(
          opacity: _showPostTourAnim ? 1.0 : 0.0,
          duration: const Duration(milliseconds: 400),
          child: Center(
            child: Column(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Container(
                  width: 160, height: 160,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.black.withOpacity(0.65),
                    border: Border.all(
                        color: scoreColor.withOpacity(0.7), width: 2.5),
                    boxShadow: [
                      BoxShadow(
                          color: scoreColor.withOpacity(0.35),
                          blurRadius: 30, spreadRadius: 4),
                    ],
                  ),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                      Icon(
                        score == null ? Icons.eco_rounded
                            : score >= 70 ? Icons.sentiment_satisfied_alt_rounded
                            : score >= 40 ? Icons.sentiment_neutral_rounded
                            : Icons.sentiment_dissatisfied_rounded,
                        color: scoreColor, size: 52,
                      ),
                      const SizedBox(height: 6),
                      TX(
                        score != null ? '${score.toStringAsFixed(0)}%' : '--',
                        style: TextStyle(
                            color: scoreColor,
                            fontSize: 26,
                            fontWeight: FontWeight.w900),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 14),
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 20, vertical: 8),
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.65),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                        color: scoreColor.withOpacity(0.4)),
                  ),
                  child: TX(
                    score != null
                        ? 'Field Health: ${score.toStringAsFixed(0)}%'
                        : 'Welcome! 🌾',
                    style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _mapBtn({
    required IconData icon,
    required bool active,
    required VoidCallback onTap,
    required String tooltip,
  }) =>
      GestureDetector(
        onTap: onTap,
        child: Container(
          width: 48, height: 48,
          decoration: BoxDecoration(
            color: active
                ? AppColors.primary
                : Colors.white.withOpacity(0.9),
            borderRadius: BorderRadius.circular(14),
            boxShadow: [
              BoxShadow(
                  color: Colors.black.withOpacity(0.2), blurRadius: 8)
            ],
          ),
          child: Icon(icon,
              color: active ? Colors.white : AppColors.textDark,
              size: 22),
        ),
      );

  Widget _mapTypeBtn(String val, String label, String emoji) =>
      Expanded(
        child: GestureDetector(
          onTap: () => setState(() => _mapType = val),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 12),
            decoration: BoxDecoration(
              color: _mapType == val
                  ? AppColors.greenLight
                  : Colors.grey.shade50,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                  color: _mapType == val
                      ? AppColors.primary
                      : AppColors.borderLight,
                  width: 2),
            ),
            child: Column(children: [
              TX(emoji, style: const TextStyle(fontSize: 24)),
              const SizedBox(height: 4),
              TX(label,
                  style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w900,
                      color: _mapType == val
                          ? AppColors.primary
                          : AppColors.textLight)),
            ]),
          ),
        ),
      );
}

// ═══════════════════════════════════════════════════════════════════
// PROFILE PANEL
// ═══════════════════════════════════════════════════════════════════
// ═══════════════════════════════════════════════════════════════════════════
//  FLOATING ASKO BACK BUTTON
//  Injected into every _pushFullScreen scaffold.
//  Tapping pops all routes back to the root DashboardScreen.
// ═══════════════════════════════════════════════════════════════════════════
class _FloatingAskOBack extends StatefulWidget {
  const _FloatingAskOBack();
  @override State<_FloatingAskOBack> createState() => _FloatingAskOBackState();
}

class _FloatingAskOBackState extends State<_FloatingAskOBack>
    with SingleTickerProviderStateMixin {
  late AnimationController _pulse;
  late Animation<double> _anim;

  @override
  void initState() {
    super.initState();
    _pulse = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1800))
      ..repeat(reverse: true);
    _anim = Tween<double>(begin: 1.0, end: 1.10)
        .animate(CurvedAnimation(parent: _pulse, curve: Curves.easeInOut));
  }

  @override void dispose() { _pulse.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => Navigator.of(context, rootNavigator: true)
          .popUntil((route) => route.isFirst),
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
//  BOTTOM BAR ASKO BUTTON — "Back to Dashboard" nav button
//  Tapping pops all pushed routes back to the root dashboard screen.
// ═══════════════════════════════════════════════════════════════════════════
// ── Floating green chatbot FAB with rotating popup messages ───────────────
class _FloatingChatbot extends StatefulWidget {
  final FieldModel field;
  final WeatherData? weather;
  final List<ActionableAlert> alerts;
  const _FloatingChatbot({
    required this.field,
    this.weather,
    this.alerts = const [],
  });
  @override State<_FloatingChatbot> createState() => _FloatingChatbotState();
}

class _FloatingChatbotState extends State<_FloatingChatbot>
    with TickerProviderStateMixin {
  static const _messages = [
    "I'm CropO 👋 Ask me anything!",
    "Let me help with your field 🌱",
    "I can help you with this crop 🌾",
    "Ask me about soil, pests, or weather 🌤️",
    "CropO is here! 🌱",
  ];

  int _msgIdx = 0;
  final bool _showBubble = true;
  late AnimationController _bubbleCtrl;
  late Animation<double> _bubbleFade;
  late AnimationController _pulseCtrl;
  late Animation<double> _pulse;
  late Timer _timer;

  @override
  void initState() {
    super.initState();
    _bubbleCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 350));
    _bubbleFade = CurvedAnimation(parent: _bubbleCtrl, curve: Curves.easeOut);
    _bubbleCtrl.forward();

    _pulseCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1600))
      ..repeat(reverse: true);
    _pulse = Tween<double>(begin: 1.0, end: 1.10)
        .animate(CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut));

    // Cycle message every 4 seconds
    _timer = Timer.periodic(const Duration(seconds: 4), (_) {
      if (!mounted) return;
      _bubbleCtrl.reverse().then((_) {
        if (!mounted) return;
        setState(() => _msgIdx = (_msgIdx + 1) % _messages.length);
        _bubbleCtrl.forward();
      });
    });
  }

  @override
  void dispose() {
    _timer.cancel();
    _bubbleCtrl.dispose();
    _pulseCtrl.dispose();
    super.dispose();
  }

  void _openChat() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => SubscriptionService.isFeatureActive('ai_chatbot')
          ? AskOSheet(
              field: widget.field,
              weather: widget.weather,
              alerts: widget.alerts,
            )
          : lockedChatSheet(context, featureLabel: 'AI Chatbot'),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        // ── Speech bubble ──────────────────────────────────────────────
        FadeTransition(
          opacity: _bubbleFade,
          child: GestureDetector(
            onTap: _openChat,
            child: Container(
              constraints: const BoxConstraints(maxWidth: 190),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: const BorderRadius.only(
                  topLeft: Radius.circular(16),
                  topRight: Radius.circular(16),
                  bottomLeft: Radius.circular(16),
                  bottomRight: Radius.circular(4),
                ),
                boxShadow: [BoxShadow(
                  color: Colors.black.withOpacity(0.14),
                  blurRadius: 12, offset: const Offset(0, 4))],
              ),
              child: TX(_messages[_msgIdx],
                style: const TextStyle(
                  fontSize: 14, fontWeight: FontWeight.w600,
                  color: Color(0xFF1A2E1B), height: 1.35),
              ),
            ),
          ),
        ),
        const SizedBox(height: 8),
        // ── Green FAB ─────────────────────────────────────────────────
        GestureDetector(
          onTap: _openChat,
          child: AnimatedBuilder(
            animation: _pulse,
            builder: (_, child) => Transform.scale(
              scale: _pulse.value,
              child: child,
            ),
            child: Container(
              width: 56, height: 56,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: const LinearGradient(
                  colors: [Color(0xFF2E9E5B), Color(0xFF1B5E20)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                boxShadow: [
                  BoxShadow(color: const Color(0xFF2E7D32).withOpacity(0.45),
                      blurRadius: 16, offset: const Offset(0, 6)),
                ],
              ),
              child: const Center(
                child: TX('🤖', style: TextStyle(fontSize: 26)),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ─── Floating AskO Chatbot Animation for bottom bar Assist slot ───────────────
class _FloatingAskOBot extends StatefulWidget {
  const _FloatingAskOBot();
  @override State<_FloatingAskOBot> createState() => _FloatingAskOBotState();
}

class _FloatingAskOBotState extends State<_FloatingAskOBot>
    with TickerProviderStateMixin {
  late AnimationController _floatCtrl;
  late AnimationController _pulseCtrl;
  late AnimationController _msgCtrl;
  late AnimationController _dotCtrl;
  late Animation<double> _floatAnim;
  late Animation<double> _pulseAnim;
  late Animation<double> _msgFade;
  late Animation<double> _dotAnim;

  int _msgIndex = 0;
  bool _showMsg = false;

  static const List<String> _messages = [
    "I'm CropO!\nAsk me anything 🌱",
    "Let me help\nwith your field 🌾",
    "I can help you\nwith this! 💡",
    "How's your crop\ndoing today? 🚜",
  ];

  @override
  void initState() {
    super.initState();

    // Gentle float up-down
    _floatCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1600))
      ..repeat(reverse: true);
    _floatAnim = Tween<double>(begin: 0, end: -6)
        .animate(CurvedAnimation(parent: _floatCtrl, curve: Curves.easeInOut));

    // Subtle glow pulse
    _pulseCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 2000))
      ..repeat(reverse: true);
    _pulseAnim = Tween<double>(begin: 0.6, end: 1.0)
        .animate(CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut));

    // Message fade in/out
    _msgCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 400));
    _msgFade = CurvedAnimation(parent: _msgCtrl, curve: Curves.easeOut);

    // Typing dots
    _dotCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 700))
      ..repeat();
    _dotAnim = CurvedAnimation(parent: _dotCtrl, curve: Curves.linear);

    _scheduleMsgCycle();
  }

  void _scheduleMsgCycle() async {
    // Wait 2 minutes before showing the next popup
    await Future.delayed(const Duration(seconds: 120));
    if (!mounted) return;
    setState(() { _showMsg = true; });
    await _msgCtrl.forward();
    // Stay visible for 25 seconds (minus the ~400ms fade-in)
    await Future.delayed(const Duration(milliseconds: 24600));
    if (!mounted) return;
    await _msgCtrl.reverse();
    setState(() { _showMsg = false; _msgIndex = (_msgIndex + 1) % _messages.length; });
    if (mounted) _scheduleMsgCycle();
  }

  @override
  void dispose() {
    _floatCtrl.dispose();
    _pulseCtrl.dispose();
    _msgCtrl.dispose();
    _dotCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 70,
      child: Stack(
        clipBehavior: Clip.none,
        alignment: Alignment.bottomCenter,
        children: [
          // Speech bubble above — anchored right so it doesn't overflow
          if (_showMsg)
            Positioned(
              bottom: 58,
              right: 0,
              child: FadeTransition(
                opacity: _msgFade,
                child: Container(
                  constraints: const BoxConstraints(maxWidth: 150),
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0xFF1B5E20).withOpacity(0.95),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: const Color(0xFF66BB6A), width: 1),
                      boxShadow: [BoxShadow(
                        color: const Color(0xFF388E3C).withOpacity(0.4),
                        blurRadius: 8, offset: const Offset(0, 2))],
                    ),
                    child: TX(
                      _messages[_msgIndex],
                      textAlign: TextAlign.center,
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                        height: 1.4,
                    ),
                  ),
                ),
              ),
            ),

          // Bubble tail
          if (_showMsg)
            Positioned(
              bottom: 52,
              child: FadeTransition(
                opacity: _msgFade,
                child: CustomPaint(
                  size: const Size(10, 6),
                  painter: _BubbleTailPainter(),
                ),
              ),
            ),

          // Floating bot body
          AnimatedBuilder(
            animation: Listenable.merge([_floatAnim, _pulseAnim]),
            builder: (_, child) => Transform.translate(
              offset: Offset(0, _floatAnim.value),
              child: child,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                // CropO mascot icon — was hand-drawn in pure Flutter
                // (Container/BoxDecoration shapes, no image); replaced
                // with the actual mascot artwork.
                Container(
                  width: 46, height: 46,
                  decoration: const BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.transparent,
                  ),
                  child: ClipOval(
                    child: Image.asset('assets/images/cropo_assist_icon.png',
                        fit: BoxFit.cover),
                  ),
                ),
                const SizedBox(height: 2),
                const TX('Assist', style: TextStyle(
                    fontSize: 11, fontWeight: FontWeight.w600, color: Colors.white70)),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _Eye extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    return Container(
      width: 5, height: 5,
      decoration: const BoxDecoration(
        color: Color(0xFF1B5E20),
        shape: BoxShape.circle,
      ),
      child: Center(
        child: Container(
          width: 2, height: 2,
          decoration: const BoxDecoration(
            color: Colors.white,
            shape: BoxShape.circle,
          ),
        ),
      ),
    );
  }
}

class _BubbleTailPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = const Color(0xFF1B5E20).withOpacity(0.92);
    final path = ui.Path()
      ..moveTo(0, 0)
      ..lineTo(size.width / 2, size.height)
      ..lineTo(size.width, 0)
      ..close();
    canvas.drawPath(path, paint);
    final borderPaint = Paint()
      ..color = const Color(0xFF66BB6A)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    canvas.drawPath(path, borderPaint);
  }
  @override bool shouldRepaint(_) => false;
}

class _BottomBarAskO extends StatefulWidget {
  final FieldModel field;
  final WeatherData? weather;
  final List<ActionableAlert> alerts;
  final VoidCallback? onTap;   // location/plot toggle (moved here from My Field)
  const _BottomBarAskO({
    required this.field,
    this.weather,
    this.alerts = const [],
    this.onTap,
  });
  @override State<_BottomBarAskO> createState() => _BottomBarAskOState();
}

class _BottomBarAskOState extends State<_BottomBarAskO>
    with SingleTickerProviderStateMixin {
  late AnimationController _pulseCtrl;
  late Animation<double> _pulse;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1800))
      ..repeat(reverse: true);
    _pulse = Tween<double>(begin: 1.0, end: 1.08)
        .animate(CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut));
  }

  @override void dispose() { _pulseCtrl.dispose(); super.dispose(); }

  void _backToDashboard() {
    // Pop everything back to the root (DashboardScreen)
    Navigator.of(context, rootNavigator: true).popUntil((route) => route.isFirst);
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: widget.onTap ?? _backToDashboard,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6),
        child: AnimatedBuilder(
          animation: _pulse,
          builder: (_, child) => Transform.scale(
            scale: _pulse.value,
            child: child,
          ),
          child: Image.asset(
            'assets/images/asko_chatbot.gif',
            width: 62,
            height: 62,
            fit: BoxFit.contain,
          ),
        ),
      ),
    );
  }
}

class _ProfilePanel extends StatefulWidget {
  final String userName;
  final int plotCount;
  final int streak;
  final int longestStreak;
  final bool loggingOut;
  final VoidCallback onClose;
  final Future<void> Function() onLogout;
  final ValueChanged<String?>? onProfilePhotoChanged;
  final FieldModel? currentField;
  final bool isPathRecording;
  final DateTime? pathRecordingStartTime;
  final double pathRecordingDistanceM;
  final VoidCallback onStartPathRecording;
  final Future<void> Function() onStopPathRecording;

  const _ProfilePanel({
    required this.userName,
    required this.plotCount,
    this.streak       = 0,
    this.longestStreak = 0,
    required this.loggingOut,
    required this.onClose,
    required this.onLogout,
    this.onProfilePhotoChanged,
    this.currentField,
    this.isPathRecording = false,
    this.pathRecordingStartTime,
    this.pathRecordingDistanceM = 0.0,
    required this.onStartPathRecording,
    required this.onStopPathRecording,
  });

  @override
  State<_ProfilePanel> createState() => _ProfilePanelState();
}

class _ProfilePanelState extends State<_ProfilePanel>
    with SingleTickerProviderStateMixin {
  late AnimationController _anim;
  late Animation<Offset> _slide;
  late String _language;
  bool _showLangPicker = false;
  bool _showSettings   = false;
  List<PathLogEntry> _pathLogs = [];
  bool _pathLogsLoaded = false;
  Timer? _elapsedTicker;
  Duration _elapsed = Duration.zero;

  Future<void> _openFarmerCropJourney() async {
    // Refresh server-side entitlements before deciding whether to show the
    // premium gate. This also picks up plan changes made while the app was open.
    try {
      await SubscriptionService.fetchMe();
    } catch (_) {
      // Keep the last known plan available when the device is offline.
    }
    if (!mounted) return;
    final Widget destination = SubscriptionService.cachedPlan?.isPremium == true
        ? const FarmerCropJourneyScreen()
        : const LockedScreenOverlay(
            featureCode: 'blockchain_tracking',
            featureLabel: 'Blockchain Tracking',
            child: FarmerCropJourneyScreen(),
          );
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => destination));
  }

  // Profile photo — fetched from GET /api/farmers/profile/ on open.
  String? _profilePhotoUrl;
  bool _profileUploading = false;

  String _localeToLanguage(String code) {
    switch (code) {
      case 'hi': return 'हिंदी (Hindi)';
      case 'mr': return 'मराठी (Marathi)';
      case 'kn': return 'ಕನ್ನಡ (Kannada)';
      case 'ta': return 'தமிழ் (Tamil)';
      default:   return 'English';
    }
  }

  // 5 supported languages; each maps to a real locale code
  static const _languages = ['English', 'हिंदी (Hindi)', 'मराठी (Marathi)', 'ಕನ್ನಡ (Kannada)', 'தமிழ் (Tamil)', 'ଓଡ଼ିଆ (Odia)', 'తెలుగు (Telugu)'];
  static const _localeCodes = ['en', 'hi', 'mr', 'kn', 'ta', 'or', 'te'];

  @override
  void initState() {
    super.initState();

    _language = _localeToLanguage(appLocale.value.languageCode);
    PathLogService.getPaths().then((logs) {
      if (mounted) setState(() { _pathLogs = logs; _pathLogsLoaded = true; });
    });
    ApiService.getFarmerProfile().then((profile) {
      if (mounted && profile != null) {
        setState(() {
          _profilePhotoUrl = profile['profile_picture_url']?.toString();
        });
        widget.onProfilePhotoChanged?.call(_profilePhotoUrl);
      }
    });
    _anim = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 280));
    _slide = Tween<Offset>(
            begin: const Offset(1, 0), end: Offset.zero)
        .animate(
            CurvedAnimation(parent: _anim, curve: Curves.easeOutCubic));
    _anim.forward();

    if (widget.isPathRecording) _startElapsedTicker();
  }

  void _startElapsedTicker() {
    _elapsedTicker?.cancel();
    _elapsedTicker = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted || widget.pathRecordingStartTime == null) return;
      setState(() => _elapsed = DateTime.now().difference(widget.pathRecordingStartTime!));
    });
  }

  @override
  void didUpdateWidget(covariant _ProfilePanel old) {
    super.didUpdateWidget(old);
    if (widget.isPathRecording && !old.isPathRecording) {
      _startElapsedTicker();
    } else if (!widget.isPathRecording && old.isPathRecording) {
      _elapsedTicker?.cancel();
      _elapsed = Duration.zero;
      // Recording just stopped — refresh the saved path list.
      PathLogService.getPaths().then((logs) {
        if (mounted) setState(() { _pathLogs = logs; });
      });
    }
  }

  @override
  void dispose() {
    _anim.dispose();
    _elapsedTicker?.cancel();
    super.dispose();
  }

  String _fmtElapsed(Duration d) {
    final h = d.inHours;
    final m = d.inMinutes.remainder(60);
    final s = d.inSeconds.remainder(60);
    if (h > 0) {
      return '${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  String _fmtDistance(double meters) {
    if (meters >= 1000) return '${(meters / 1000).toStringAsFixed(2)} km';
    return '${meters.toStringAsFixed(0)} m';
  }

  Future<void> _close() async {
    await _anim.reverse();
    widget.onClose();
  }

  Future<void> _pickAndUploadProfilePhoto() async {
    final source = await showModalBottomSheet<ImageSource>(
      context: context,
      backgroundColor: Colors.transparent,
      builder: (_) => Container(
        margin: const EdgeInsets.all(16),
        padding: const EdgeInsets.symmetric(vertical: 8),
        decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(20)),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          ListTile(
            leading: const Icon(Icons.photo_camera_outlined, color: AppColors.primary),
            title: const TX('Take a photo'),
            onTap: () => Navigator.pop(context, ImageSource.camera),
          ),
          ListTile(
            leading: const Icon(Icons.photo_library_outlined, color: AppColors.primary),
            title: const TX('Choose from gallery'),
            onTap: () => Navigator.pop(context, ImageSource.gallery),
          ),
          const SizedBox(height: 8),
        ]),
      ),
    );
    if (source == null || !mounted) return;
    final picked = await ImagePicker().pickImage(source: source, imageQuality: 85, maxWidth: 1600);
    if (picked == null || !mounted) return;

    setState(() => _profileUploading = true);
    final result = await PhotoUploadService.upload(picked, purpose: 'farmer_profile');
    if (!mounted) return;

    if (result.s3Key == null) {
      setState(() => _profileUploading = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: TX(result.error ?? 'Photo upload failed.'),
          backgroundColor: Colors.red.shade700));
      return;
    }

    // Save the s3_key so it persists and syncs to wherever else it's shown
    // (e.g. the warehouse manager's farmer cards).
    final updated = await ApiService.updateFarmerProfile({'profile_picture': result.s3Key});
    if (!mounted) return;
    setState(() {
      _profileUploading = false;
      _profilePhotoUrl = updated?['profile_picture_url']?.toString() ?? result.url;
    });
    widget.onProfilePhotoChanged?.call(_profilePhotoUrl);
    if (updated == null) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: const TX('Photo uploaded, but saving it to your profile failed — '
              'it may not stick around after you close this screen.'),
          backgroundColor: Colors.orange.shade800));
    }
  }

  // Initials
  String get _initials {
    final parts = widget.userName.trim().split(' ');
    if (parts.length >= 2) {
      return '${parts[0][0]}${parts[1][0]}'.toUpperCase();
    }
    return widget.userName.isNotEmpty
        ? widget.userName[0].toUpperCase()
        : 'F';
  }

  // Circular profile avatar — shows the uploaded photo if set, falls back
  // to initials, has its own small edit badge, and an upload spinner
  // overlay while a new photo is being saved. Tapping anywhere on it
  // starts the pick-photo flow.
  Widget _profileAvatar() => GestureDetector(
    onTap: _profileUploading ? null : _pickAndUploadProfilePhoto,
    child: SizedBox(
      width: 56, height: 56,
      child: Stack(clipBehavior: Clip.none, children: [
        Container(
          width: 52, height: 52,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white.withOpacity(0.2),
            border: Border.all(color: Colors.white, width: 2),
          ),
          child: ClipOval(
            child: (_profilePhotoUrl != null && _profilePhotoUrl!.isNotEmpty)
                ? Image.network(_profilePhotoUrl!, fit: BoxFit.cover, width: 52, height: 52,
                    errorBuilder: (_, __, ___) => Center(
                        child: TX(_initials, style: const TextStyle(
                            color: Colors.white, fontWeight: FontWeight.w900, fontSize: 20))))
                : Center(
                    child: TX(_initials, style: const TextStyle(
                        color: Colors.white, fontWeight: FontWeight.w900, fontSize: 20))),
          ),
        ),
        if (_profileUploading)
          Positioned.fill(
            child: Container(
              decoration: const BoxDecoration(shape: BoxShape.circle, color: Colors.black45),
              child: const Center(child: SizedBox(width: 18, height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))),
            ),
          ),
        Positioned(
          right: -2, bottom: -2,
          child: Container(
            padding: const EdgeInsets.all(4),
            decoration: const BoxDecoration(color: AppColors.primary, shape: BoxShape.circle),
            child: const Icon(Icons.edit_rounded, size: 10, color: Colors.white),
          ),
        ),
      ]),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final t = AppStrings.of(context);
    return GestureDetector(
      onTap: _close,
      child: Container(
        color: Colors.black54,
        child: Align(
          alignment: Alignment.topRight,
          child: GestureDetector(
            onTap: () {}, // prevent close on panel tap
            child: SlideTransition(
              position: _slide,
              child: SafeArea(
                child: Container(
                  width: MediaQuery.of(context).size.width,
                  height: MediaQuery.of(context).size.height,
                  margin: EdgeInsets.zero,
                  decoration: const BoxDecoration(
                    color: Colors.white,
                  ),
                  child: ListView(
                      padding: EdgeInsets.zero,
                      children: [
                    // ── Header — plain gradient + editable profile photo ──
                    Container(
                      padding: const EdgeInsets.all(20),
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          colors: [AppColors.primary, AppColors.secondary],
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                        ),
                        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
                      ),
                      child: Row(children: [
                        _profileAvatar(),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                TX(widget.userName,
                                    style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w900,
                                        fontSize: 18)),
                                const SizedBox(height: 2),
                                TX(
                                  '${widget.plotCount} ${widget.plotCount == 1 ? 'Plot' : 'Plots'}',
                                  style: TextStyle(
                                      color: Colors.white.withOpacity(0.8),
                                      fontWeight: FontWeight.w600,
                                      fontSize: 14),
                                ),
                              ]),
                        ),
                        IconButton(
                          onPressed: _close,
                          icon: const Icon(Icons.close, color: Colors.white, size: 22),
                        ),
                      ]),
                    ),

                    // ── Streaks section header ──────────────────
                    const Padding(
                      padding: EdgeInsets.fromLTRB(20, 12, 20, 8),
                      child: TX('STREAKS',
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w900,
                              color: AppColors.textLight,
                              letterSpacing: 1.5)),
                    ),

                    // ── SUBSCRIPTION summary ─────────────────────
                    const Padding(
                      padding: EdgeInsets.fromLTRB(20, 8, 20, 8),
                      child: TX('BLOCKCHAIN TRACKING',
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w900,
                              color: AppColors.textLight,
                              letterSpacing: 1.5)),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                      child: GestureDetector(
                        onTap: _openFarmerCropJourney,
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: AppColors.borderLight),
                          ),
                          child: Row(children: [
                            Container(width: 38, height: 38,
                              decoration: BoxDecoration(
                                  color: const Color(0xFF8247E5).withOpacity(0.10),
                                  borderRadius: BorderRadius.circular(10)),
                              alignment: Alignment.center,
                              child: const TX('⛓️', style: TextStyle(fontSize: 18))),
                            const SizedBox(width: 12),
                            const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              TX("Track Your Crop's Journey",
                                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800,
                                      color: AppColors.textDark)),
                              TX('See its full farm-to-buyer journey on-chain',
                                  style: TextStyle(fontSize: 13, color: AppColors.textLight)),
                            ])),
                            const Icon(Icons.chevron_right_rounded, color: AppColors.textLight),
                          ]),
                        ),
                      ),
                    ),

                    // ── SUBSCRIPTION summary ─────────────────────
                    const Padding(
                      padding: EdgeInsets.fromLTRB(20, 8, 20, 8),
                      child: TX('SUBSCRIPTION',
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w900,
                              color: AppColors.textLight,
                              letterSpacing: 1.5)),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                      child: _SubscriptionSummaryCard(),
                    ),

                    // ── Streak Card ─────────────────────────────
                    _StreakCard(
                      streak:        widget.streak,
                      longestStreak: widget.longestStreak,
                    ),

                    // ── CARBON CREDITS reward section ────────────
                    const Padding(
                      padding: EdgeInsets.fromLTRB(20, 16, 20, 8),
                      child: TX('CARBON CREDITS',
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w900,
                              color: AppColors.textLight,
                              letterSpacing: 1.5)),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                      child: _CarbonCreditRewardCard(field: widget.currentField),
                    ),

                    // ── PATH LOG section ────────────────────────
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 8, 20, 8),
                      child: Row(children: [
                        Text(AppStrings.of(context).pathLog,
                            style: const TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w900,
                                color: AppColors.textLight,
                                letterSpacing: 1.5)),
                        const Spacer(),
                        GestureDetector(
                          onTap: widget.isPathRecording
                              ? () => widget.onStopPathRecording()
                              : widget.onStartPathRecording,
                          child: Container(
                            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                            decoration: BoxDecoration(
                              color: widget.isPathRecording
                                  ? Colors.red.shade50
                                  : AppColors.primary.withOpacity(0.10),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                  color: widget.isPathRecording
                                      ? Colors.red.shade300
                                      : AppColors.primary.withOpacity(0.35)),
                            ),
                            child: Row(mainAxisSize: MainAxisSize.min, children: [
                              Icon(
                                widget.isPathRecording
                                    ? Icons.stop_circle_outlined
                                    : Icons.play_circle_outline,
                                size: 14,
                                color: widget.isPathRecording
                                    ? Colors.red.shade700
                                    : AppColors.primary,
                              ),
                              const SizedBox(width: 5),
                              TX(
                                widget.isPathRecording ? 'End Path' : 'Start Path',
                                style: TextStyle(
                                    fontSize: 13,
                                    fontWeight: FontWeight.w800,
                                    color: widget.isPathRecording
                                        ? Colors.red.shade700
                                        : AppColors.primary),
                              ),
                            ]),
                          ),
                        ),
                      ]),
                    ),

                    // ── Live recording strip: time + distance while active ──
                    if (widget.isPathRecording)
                      Container(
                        margin: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        decoration: BoxDecoration(
                          color: Colors.red.shade50,
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(color: Colors.red.shade200),
                        ),
                        child: Row(children: [
                          Container(width: 7, height: 7,
                              decoration: const BoxDecoration(
                                  color: Colors.red, shape: BoxShape.circle)),
                          const SizedBox(width: 8),
                          TX(_fmtElapsed(_elapsed),
                              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800,
                                  color: Colors.red.shade700)),
                          const Spacer(),
                          Icon(Icons.route_outlined, size: 14, color: Colors.red.shade400),
                          const SizedBox(width: 4),
                          TX(_fmtDistance(widget.pathRecordingDistanceM),
                              style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700,
                                  color: Colors.red.shade700)),
                        ]),
                      ),

                    if (!_pathLogsLoaded)
                      const Center(child: Padding(
                        padding: EdgeInsets.all(12),
                        child: CircularProgressIndicator(strokeWidth: 2),
                      ))
                    else if (_pathLogs.isEmpty)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 0, 20, 12),
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: AppColors.background,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: AppColors.borderLight),
                          ),
                          child: Row(children: [
                            const Icon(Icons.route_outlined, color: AppColors.textLight, size: 18),
                            const SizedBox(width: 10),
                            Text('${AppStrings.of(context).noPathsSaved}${tr('\n')}${AppStrings.of(context).useMeasureTool}',
                                style: const TextStyle(fontSize: 14, color: AppColors.textLight, height: 1.4)),
                          ]),
                        ),
                      )
                    else
                      ...List.generate(_pathLogs.length, (i) {
                        final log = _pathLogs[i];
                        return _PathLogTile(
                          entry: log,
                          index: i + 1,
                          fieldCenter: LatLng(
                            log.points.first[0],
                            log.points.first[1],
                          ),
                        );
                      }),

                    // ── TODAY'S PLAN section ─────────────────────
                    _TodaysPlanSection(field: widget.currentField),

                    // ── PERSONAL DIARY section ───────────────────
                    const Padding(
                      padding: EdgeInsets.fromLTRB(20, 8, 20, 8),
                      child: TX('PERSONAL DIARY',
                          style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w900,
                              color: AppColors.textLight,
                              letterSpacing: 1.5)),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 0, 20, 8),
                      child: GestureDetector(
                        onTap: () => Navigator.of(context).push(MaterialPageRoute(
                            builder: (_) => DiaryCalendarScreen(field: widget.currentField))),
                        child: Container(
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(color: AppColors.borderLight),
                          ),
                          child: Row(children: [
                            Container(width: 38, height: 38,
                              decoration: BoxDecoration(
                                  color: AppColors.primary.withOpacity(0.10),
                                  borderRadius: BorderRadius.circular(10)),
                              alignment: Alignment.center,
                              child: const TX('📅', style: TextStyle(fontSize: 18))),
                            const SizedBox(width: 12),
                            const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                              TX('Calendar & diary',
                                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800,
                                      color: AppColors.textDark)),
                              TX('Tap a date to see & edit what happened that day',
                                  style: TextStyle(fontSize: 13, color: AppColors.textLight)),
                            ])),
                            const Icon(Icons.chevron_right_rounded, color: AppColors.textLight),
                          ]),
                        ),
                      ),
                    ),

                    // ── SETTINGS row (tappable → expands) ───────
                    _settingRow(
                      icon: Icons.settings_outlined,
                      label: AppStrings.of(context).settings,
                      trailing: Icon(
                        _showSettings ? Icons.expand_less : Icons.chevron_right,
                        color: AppColors.textLight, size: 18),
                      onTap: () => setState(() => _showSettings = !_showSettings),
                    ),

                    if (_showSettings) ...[
                      // Language picker
                      _settingRow(
                        icon: Icons.language_outlined,
                        label: t.language,
                        trailing: Row(children: [
                          TX(_language,
                              style: const TextStyle(
                                  fontSize: 14,
                                  fontWeight: FontWeight.w700,
                                  color: AppColors.textMedium)),
                          const SizedBox(width: 4),
                          const Icon(Icons.chevron_right,
                              color: AppColors.textLight, size: 18),
                        ]),
                        onTap: () =>
                            setState(() => _showLangPicker = true),
                      ),

                      if (_showLangPicker) ...[
                        Container(
                          margin: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 4),
                          decoration: BoxDecoration(
                            color: AppColors.background,
                            borderRadius: BorderRadius.circular(16),
                            border: Border.all(
                                color: AppColors.borderLight),
                          ),
                          child: Column(
                            children: _languages.map((lang) {
                              final sel = lang == _language;
                              return InkWell(
                                onTap: () {
                                  final idx = _languages.indexOf(lang);
                                  if (idx >= 0) {
                                    appLocale.value = Locale(_localeCodes[idx]);
                                    saveLocale(_localeCodes[idx]); // persist
                                    DiaryService.log(
                                      category: DiaryCategory.language,
                                      title: 'App language changed',
                                      detail: 'Switched to $lang',
                                    );
                                  }
                                  setState(() {
                                    _language = lang;
                                    _showLangPicker = false;
                                  });
                                },
                                borderRadius: BorderRadius.circular(16),
                                child: Padding(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 16, vertical: 11),
                                  child: Row(children: [
                                    Expanded(
                                      child: TX(lang,
                                          style: TextStyle(
                                              fontSize: 14,
                                              fontWeight: sel
                                                  ? FontWeight.w900
                                                  : FontWeight.w600,
                                              color: sel
                                                  ? AppColors.primary
                                                  : AppColors.textDark)),
                                    ),
                                    if (sel)
                                      const Icon(Icons.check_circle,
                                          color: AppColors.primary,
                                          size: 18),
                                  ]),
                                ),
                              );
                            }).toList(),
                          ),
                        ),
                      ],
                    ],

                    const SizedBox(height: 8),

                    // ── Sign Out ──────────────────────────────────
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: widget.loggingOut ? null : widget.onLogout,
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
                          child: Row(children: [
                            Icon(Icons.logout_rounded, size: 19, color: Colors.red.shade600),
                            const SizedBox(width: 12),
                            Expanded(
                              child: Text(t.signOut,
                                  style: TextStyle(
                                      fontSize: 15,
                                      fontWeight: FontWeight.w700,
                                      color: Colors.red.shade600)),
                            ),
                            if (widget.loggingOut)
                              SizedBox(width: 16, height: 16,
                                  child: CircularProgressIndicator(
                                      strokeWidth: 2, color: Colors.red.shade600)),
                          ]),
                        ),
                      ),
                    ),

                    // ── Delete Account ───────────────────────────
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 20),
                      child: InkWell(
                        borderRadius: BorderRadius.circular(12),
                        onTap: () => _confirmDeleteAccount(context),
                        child: Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 4),
                          child: Row(children: [
                            Icon(Icons.delete_outline_rounded, size: 19, color: Colors.red.shade300),
                            const SizedBox(width: 12),
                            TX('Delete Account',
                                style: TextStyle(
                                    fontSize: 15,
                                    fontWeight: FontWeight.w600,
                                    color: Colors.red.shade300)),
                          ]),
                        ),
                      ),
                    ),
                  ],
                ),   // ListView
            ),       // Container (panel)
          ),         // SafeArea
        ),           // SlideTransition
      ),             // GestureDetector (inner - prevent close)
    ),               // Align child
  ),                 // outer Container
);                   // outer GestureDetector
  }

  // ── Delete account confirmation dialog ────────────────────────────
  Future<void> _confirmDeleteAccount(BuildContext context) async {
    final pwCtrl = TextEditingController();
    bool deleting = false;
    String? error;

    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(builder: (ctx, setDlg) {
        return AlertDialog(
          shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20)),
          title: Row(children: [
            Icon(Icons.warning_rounded, color: Colors.red.shade600, size: 22),
            const SizedBox(width: 8),
            Text(AppStrings.of(context).deleteAccount, style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900)),
          ]),
          content: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            TX('Are you sure you want to permanently delete your account?',
                style: TextStyle(fontSize: 15, color: Colors.grey.shade700, height: 1.4)),
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.red.shade50,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.red.shade200),
              ),
              child: TX(
                'This action cannot be undone. All your data, settings, field plots, and activity will be permanently removed.',
                style: TextStyle(fontSize: 14, color: Colors.red.shade700, height: 1.4),
              ),
            ),
            const SizedBox(height: 16),
            Text(AppStrings.of(context).enterPasswordConfirm, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600)),
            const SizedBox(height: 8),
            TextField(
              controller: pwCtrl,
              obscureText: true,
              decoration: InputDecoration(
                hintText: tr('Current password'),
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                errorText: error,
              ),
              onChanged: (_) => setDlg(() => error = null),
            ),
          ]),
          actions: [
            TextButton(
              onPressed: deleting ? null : () => Navigator.pop(ctx, false),
              child: Text(AppStrings.of(context).cancel),
            ),
            ElevatedButton(
              onPressed: deleting ? null : () async {
                if (pwCtrl.text.trim().isEmpty) {
                  setDlg(() => error = 'Password required');
                  return;
                }
                setDlg(() => deleting = true);
                try {
                  await ApiService.deleteAccount(password: pwCtrl.text.trim());
                  DiaryService.log(category: DiaryCategory.account, title: 'Account deleted');
                  if (ctx.mounted) Navigator.pop(ctx, true);
                } catch (e) {
                  setDlg(() { deleting = false; error = e.toString().replaceAll('Exception: ', ''); });
                }
              },
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.red.shade600,
                foregroundColor: Colors.white,
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
              ),
              child: deleting
                  ? const SizedBox(width: 16, height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : Text(AppStrings.of(context).yesDelete, style: const TextStyle(fontWeight: FontWeight.w800)),
            ),
          ],
        );
      }),
    );

    if (confirmed == true && mounted) {
      widget.onClose();
      widget.onLogout();
    }
  }

  Widget _stat(String value, String label) => Column(children: [
        TX(value,
            style: const TextStyle(
                fontSize: 18,
                fontWeight: FontWeight.w900,
                color: AppColors.primary)),
        const SizedBox(height: 2),
        TX(label,
            style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppColors.textLight,
                letterSpacing: 0.5)),
      ]);

  Widget _settingRow({
    required IconData icon,
    required String label,
    required Widget trailing,
    required VoidCallback onTap,
  }) =>
      InkWell(
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(
              horizontal: 20, vertical: 14),
          child: Row(children: [
            Container(
              width: 36, height: 36,
              decoration: BoxDecoration(
                color: AppColors.greenLight,
                borderRadius: BorderRadius.circular(10),
              ),
              child: Icon(icon,
                  color: AppColors.primary, size: 18),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: TX(label,
                  style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w700,
                      color: AppColors.textDark)),
            ),
            trailing,
          ]),
        ),
      );
}

// ═══════════════════════════════════════════════════════════════════
// FACE ENROLL FROM PROFILE SETTINGS
// Shows face enroll screen as an overlay on the dashboard.
// ═══════════════════════════════════════════════════════════════════
class _FaceEnrollFromSettings extends StatelessWidget {
  final VoidCallback onDone;
  const _FaceEnrollFromSettings({required this.onDone});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.black87,
      child: Column(children: [
        // Header with close button
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: Row(children: [
              const TX(
                'Register Face ID',
                style: TextStyle(
                    color: Colors.white,
                    fontSize: 20,
                    fontWeight: FontWeight.w900),
              ),
              const Spacer(),
              IconButton(
                onPressed: onDone,
                icon: const Icon(Icons.close, color: Colors.white70),
              ),
            ]),
          ),
        ),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 20),
          child: TX(
            'Register your face to enable one-tap Face ID login in the future.',
            textAlign: TextAlign.center,
            style: TextStyle(color: Colors.white38, fontSize: 14),
          ),
        ),
        Expanded(
          child: FaceAuthScreen(
            mode: FaceAuthMode.enroll,
            onSuccess: onDone,
            onSkip: onDone,
          ),
        ),
      ]),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════
// Animated meteorological wind-flow indicator used by the map's lower
// weather readout. OpenWeather's wind.deg is the direction the wind comes
// FROM, so the arrow is intentionally reversed to show the direction of flow.
class _AnimatedWindFlow extends StatefulWidget {
  final double windSpeedMs;
  final double windFromDeg;
  final TextStyle textStyle;
  const _AnimatedWindFlow({
    required this.windSpeedMs,
    required this.windFromDeg,
    required this.textStyle,
  });

  @override
  State<_AnimatedWindFlow> createState() => _AnimatedWindFlowState();
}

class _AnimatedWindFlowState extends State<_AnimatedWindFlow>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  static const _dirs = <String>[
    'N','NNE','NE','ENE','E','ESE','SE','SSE',
    'S','SSW','SW','WSW','W','WNW','NW','NNW',
  ];

  String _dir(double deg) => _dirs[(deg / 22.5).round() % 16];

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1500),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final fromDeg = ((widget.windFromDeg % 360) + 360) % 360;
    final toDeg = (fromDeg + 180) % 360;
    final from = _dir(fromDeg);
    final to = _dir(toDeg);
    final arrowAngle = (toDeg * pi / 180) - (pi / 2);

    return Padding(
      padding: const EdgeInsets.only(bottom: 5),
      child: Row(mainAxisSize: MainAxisSize.max, children: [
        Icon(Icons.air_rounded, size: 13, color: Colors.white.withOpacity(0.9), shadows: [
          Shadow(color: Colors.black.withOpacity(0.45), blurRadius: 6),
        ]),
        const SizedBox(width: 5),
        Flexible(child: Text('${widget.windSpeedMs.toStringAsFixed(1)} m/s', maxLines: 1, overflow: TextOverflow.ellipsis, style: widget.textStyle)),
        const SizedBox(width: 4),
        AnimatedBuilder(
          animation: _controller,
          builder: (_, child) {
            final pulse = 0.92 + (_controller.value < 0.5
                ? _controller.value * 0.16
                : (1 - _controller.value) * 0.16);
            return Transform.scale(scale: pulse, child: child);
          },
          child: Transform.rotate(
            angle: arrowAngle,
            child: Icon(Icons.arrow_forward_rounded, size: 15, color: Colors.white,
                shadows: [Shadow(color: Colors.black.withOpacity(0.5), blurRadius: 5)]),
          ),
        ),
        const SizedBox(width: 3),
        Flexible(child: Text('$from→$to', maxLines: 1, overflow: TextOverflow.ellipsis, style: widget.textStyle)),
      ]),
    );
  }
}

//  MINI LAYER PREVIEW WINDOW  —  StatefulWidget with:
//  • Polygon fills entire window (tight CameraFit)
//  • Pinch-to-zoom + drag enabled
//  • Tap anywhere on map → popup with all layer values from APIs
// ═══════════════════════════════════════════════════════════════════
class _PopupRow extends StatelessWidget {
  final String label, value;
  final Color color;
  const _PopupRow({required this.label, required this.value, required this.color});
  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      TX(label, style: const TextStyle(
          fontSize: 12, fontWeight: FontWeight.w800, color: Colors.white70)),
      const SizedBox(width: 6),
      Expanded(child: TX(value, style: const TextStyle(
          fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white),
          textAlign: TextAlign.right)),
    ]),
  );
}
// ═══════════════════════════════════════════════════════════════════
// FOOTPRINT PAINTER — draws a simple boot-print shape
// ═══════════════════════════════════════════════════════════════════
// ═══════════════════════════════════════════════════════════════════════════
//  EARTH ZOOM CURVE  — custom easing for Google Earth fly-in
//  Slow at start (hovering over earth), accelerates through atmosphere,
//  then eases softly as it approaches the field.
// ═══════════════════════════════════════════════════════════════════════════
class _EarthZoomCurve extends Curve {
  const _EarthZoomCurve();

  @override
  double transformInternal(double t) {
    // Phase 1 (0–0.30): very slow pull — looking at the whole earth
    // Phase 2 (0.30–0.75): rapid acceleration — falling through atmosphere
    // Phase 3 (0.75–1.0): decelerate softly — landing on the field
    if (t < 0.30) {
      // Quadratic ease-in: starts almost still
      return (t / 0.30) * (t / 0.30) * 0.05;
    } else if (t < 0.75) {
      // Exponential burst
      final s = (t - 0.30) / 0.45;
      return 0.05 + s * s * s * 0.80;
    } else {
      // Ease-out landing
      final s = (t - 0.75) / 0.25;
      return 0.85 + (1 - (1 - s) * (1 - s)) * 0.15;
    }
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  GOOGLE MAPS STYLE NAVIGATION ARROW
//  Matches the provided reference image: cyan arrow on transparent bg,
//  pointing upward with a notched tail (the "A" / arrowhead shape).
// ═══════════════════════════════════════════════════════════════════════════
class _GoogleMapsArrowPainter extends CustomPainter {
  const _GoogleMapsArrowPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width;
    final h = size.height;

    // Drop-shadow
    final shadowPaint = Paint()
      ..color = Colors.black.withOpacity(0.30)
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);

    // Main arrow fill — cyan matching the reference
    final fillPaint = Paint()
      ..color = const Color(0xFF29B6F6)
      ..style = PaintingStyle.fill;

    // Build the Google Maps arrow path:
    //  • Tip: top-centre
    //  • Left side: curves down-left
    //  • Notch: concave cutout at bottom-centre (like reference image)
    //  • Right side: mirrors left
    final path = ui.Path();

    // Tip — top centre
    path.moveTo(w * 0.50, h * 0.04);

    // Left edge — sweep down and out
    path.cubicTo(
      w * 0.50, h * 0.04,
      w * 0.05, h * 0.72,
      w * 0.10, h * 0.78,
    );

    // Left wing bottom
    path.lineTo(w * 0.18, h * 0.72);

    // Inner notch — left side curves to bottom centre
    path.cubicTo(
      w * 0.28, h * 0.65,
      w * 0.38, h * 0.60,
      w * 0.50, h * 0.62,
    );

    // Inner notch — bottom centre to right side
    path.cubicTo(
      w * 0.62, h * 0.60,
      w * 0.72, h * 0.65,
      w * 0.82, h * 0.72,
    );

    // Right wing bottom
    path.lineTo(w * 0.90, h * 0.78);

    // Right edge — sweep up to tip
    path.cubicTo(
      w * 0.95, h * 0.72,
      w * 0.50, h * 0.04,
      w * 0.50, h * 0.04,
    );

    path.close();

    // Draw shadow slightly offset
    canvas.save();
    canvas.translate(0, 2);
    canvas.drawPath(path, shadowPaint);
    canvas.restore();

    // Draw main fill
    canvas.drawPath(path, fillPaint);

    // White outline for crisp edge
    final outlinePaint = Paint()
      ..color = Colors.white.withOpacity(0.90)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeJoin = StrokeJoin.round;
    canvas.drawPath(path, outlinePaint);
  }

  @override
  bool shouldRepaint(_GoogleMapsArrowPainter _) => false;
}

class _FootprintPainter extends CustomPainter {
  final bool isLeft;
  const _FootprintPainter({required this.isLeft});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.fill;

    final w = size.width;
    final h = size.height;

    // Mirror for right foot
    if (!isLeft) {
      canvas.translate(w, 0);
      canvas.scale(-1, 1);
    }

    // ── Foot silhouette matching reference image ───────────────────────
    // Drawn in a normalised 0→1 space then scaled to canvas size.
    // Shape: rounded heel at bottom, narrows at arch, widens at ball,
    // big toe curves up-left, smaller toes step down to the right.

    final path = ui.Path();

    // Helper to convert normalised coords to canvas coords
    Offset p(double nx, double ny) => Offset(nx * w, ny * h);

    // Start at heel bottom-left
    path.moveTo(p(0.35, 0.95).dx, p(0.35, 0.95).dy);

    // Heel — rounded bottom
    path.cubicTo(
      p(0.10, 0.95).dx, p(0.10, 0.95).dy,   // control 1
      p(0.05, 0.82).dx, p(0.05, 0.82).dy,   // control 2
      p(0.10, 0.72).dx, p(0.10, 0.72).dy,   // end: heel left side mid
    );

    // Arch — inner edge curves inward
    path.cubicTo(
      p(0.14, 0.58).dx, p(0.14, 0.58).dy,
      p(0.18, 0.48).dx, p(0.18, 0.48).dy,
      p(0.22, 0.40).dx, p(0.22, 0.40).dy,
    );

    // Ball of foot — widens
    path.cubicTo(
      p(0.20, 0.28).dx, p(0.20, 0.28).dy,
      p(0.18, 0.18).dx, p(0.18, 0.18).dy,
      p(0.22, 0.12).dx, p(0.22, 0.12).dy,
    );

    // Big toe — rounds up
    path.cubicTo(
      p(0.24, 0.04).dx, p(0.24, 0.04).dy,
      p(0.40, 0.01).dx, p(0.40, 0.01).dy,
      p(0.48, 0.06).dx, p(0.48, 0.06).dy,
    );

    // 2nd toe
    path.cubicTo(
      p(0.54, 0.10).dx, p(0.54, 0.10).dy,
      p(0.60, 0.05).dx, p(0.60, 0.05).dy,
      p(0.64, 0.09).dx, p(0.64, 0.09).dy,
    );

    // 3rd toe
    path.cubicTo(
      p(0.70, 0.13).dx, p(0.70, 0.13).dy,
      p(0.74, 0.09).dx, p(0.74, 0.09).dy,
      p(0.77, 0.14).dx, p(0.77, 0.14).dy,
    );

    // 4th toe
    path.cubicTo(
      p(0.82, 0.18).dx, p(0.82, 0.18).dy,
      p(0.84, 0.15).dx, p(0.84, 0.15).dy,
      p(0.86, 0.20).dx, p(0.86, 0.20).dy,
    );

    // 5th (little) toe — smallest
    path.cubicTo(
      p(0.89, 0.24).dx, p(0.89, 0.24).dy,
      p(0.90, 0.22).dx, p(0.90, 0.22).dy,
      p(0.91, 0.27).dx, p(0.91, 0.27).dy,
    );

    // Outer right edge of ball — curves down
    path.cubicTo(
      p(0.92, 0.34).dx, p(0.92, 0.34).dy,
      p(0.90, 0.42).dx, p(0.90, 0.42).dy,
      p(0.86, 0.50).dx, p(0.86, 0.50).dy,
    );

    // Outer edge — heel right
    path.cubicTo(
      p(0.88, 0.62).dx, p(0.88, 0.62).dy,
      p(0.88, 0.75).dx, p(0.88, 0.75).dy,
      p(0.82, 0.88).dx, p(0.82, 0.88).dy,
    );

    // Heel bottom-right
    path.cubicTo(
      p(0.76, 0.97).dx, p(0.76, 0.97).dy,
      p(0.58, 0.99).dx, p(0.58, 0.99).dy,
      p(0.35, 0.95).dx, p(0.35, 0.95).dy,
    );

    path.close();
    canvas.drawPath(path, paint);
  }

  @override
  bool shouldRepaint(_FootprintPainter old) => old.isLeft != isLeft;
}

// ═══════════════════════════════════════════════════════════════════════════
//  FIX 4 — WEATHER FORECAST SHEET
//  Full weather analytics shown when farmer taps the weather badge.
// ═══════════════════════════════════════════════════════════════════════════

// ── Hourly weather data point ────────────────────────────────────────────
class _DailyForecast {
  final String date;
  final double maxTempC;
  final double minTempC;
  final int    rainPct;
  final int    weatherCode;

  const _DailyForecast({
    required this.date,
    required this.maxTempC,
    required this.minTempC,
    required this.rainPct,
    required this.weatherCode,
  });

  /// WMO weather code → emoji icon
  String get icon {
    if (weatherCode == 0) return '☀️';
    if (weatherCode <= 3) return '⛅';
    if (weatherCode <= 49) return '🌫️';
    if (weatherCode <= 59) return '🌦️';
    if (weatherCode <= 69) return '🌧️';
    if (weatherCode <= 79) return '❄️';
    if (weatherCode <= 84) return '🌧️';
    if (weatherCode <= 94) return '⛈️';
    return '🌩️';
  }
}

class _HourlyWeather {
  final String time;
  final double tempC;
  final int rainPct;
  final int weatherCode;
  const _HourlyWeather(this.time, this.tempC, this.rainPct, this.weatherCode);

  String get hourLabel {
    try {
      final dt = DateTime.parse(time).toLocal();
      final h = dt.hour;
      final suffix = h >= 12 ? 'pm' : 'am';
      final h12 = h % 12 == 0 ? 12 : h % 12;
      return '$h12$suffix';
    } catch (_) { return time; }
  }
}

// ── ET hourly data point ─────────────────────────────────────────────────
class _EtHour {
  final int hour;
  final double etMm;
  const _EtHour(this.hour, this.etMm);
}

class _WeatherForecastSheet extends StatefulWidget {
  final WeatherData weather;
  final String plotName;
  final double fieldLat;
  final double fieldLon;
  final double? initialCropOTempC;
  const _WeatherForecastSheet({
    required this.weather,
    required this.plotName,
    required this.fieldLat,
    required this.fieldLon,
    this.initialCropOTempC,
  });
  @override
  State<_WeatherForecastSheet> createState() => _WeatherForecastSheetState();
}

class _WeatherForecastSheetState extends State<_WeatherForecastSheet> {
  // ── ET data ──────────────────────────────────────────────────────────────
  double?       _etMmPerDay;
  List<_EtHour> _etHourly = [];
  bool          _etLoading = true;

  // ── Hourly temperature from Open-Meteo (free, no key needed) ────────────
  List<_HourlyWeather> _hourlyWeather = [];
  bool _weatherLoading = true;
  String? _weatherError;

  // ── 7-day daily forecast from Open-Meteo ─────────────────────────────
  List<_DailyForecast> _dailyForecast = [];
  bool _dailyLoading = true;

  // ── Today's UV index (from the same Open-Meteo daily call) ───────────
  double? _uvIndexToday;
  LiveEnvironmentData? _liveEnvironment;
  bool _liveEnvironmentLoading = false;
  String? _liveEnvironmentError;

  // ── Forecast segmented control: 0 = Hourly, 1 = Weekly, 2 = Monthly ──
  int _forecastTab = 0;

  // ── Live current-conditions snapshot ─────────────────────────────────
  // widget.weather is only ever what was current the moment this sheet was
  // opened — with no refresh, the temp/wind/humidity/solar numbers just
  // froze there for as long as the sheet stayed open (the on-screen clock
  // kept ticking, which made the frozen weather numbers next to it more
  // noticeable, not less). This refetches periodically so they track
  // real conditions instead.
  late WeatherData _liveWeather;
  double? _liveCropOTempC;
  Timer? _weatherRefreshTimer;

  @override
  void initState() {
    super.initState();
    _liveWeather = widget.weather;
    _liveCropOTempC = widget.initialCropOTempC ?? widget.weather.tempC;
    final cached = EtComputeApi.peek(widget.plotName);
    if (cached != null) {
      _etMmPerDay = cached.etMmPerDay;
      _etHourly = cached.hourly.map((h) => _EtHour(h.hour, h.etMm)).toList();
      _etLoading = false;
    } else {
      _fetchEt();
    }
    _fetchHourlyWeather();
    _fetchDailyForecast();
    _fetchLiveEnvironment();
    _weatherRefreshTimer = Timer.periodic(
        const Duration(minutes: 5), (_) {
          _refreshLiveWeather();
          _fetchLiveEnvironment();
        });
  }

  Future<void> _fetchLiveEnvironment() async {
    if (mounted) setState(() { _liveEnvironmentLoading = true; _liveEnvironmentError = null; });
    try {
      final result = await LiveEnvironmentService.fetch(widget.fieldLat, widget.fieldLon);
      if (mounted) setState(() { _liveEnvironment = result; _liveEnvironmentLoading = false; });
    } catch (e) {
      if (mounted) setState(() { _liveEnvironmentError = e.toString(); _liveEnvironmentLoading = false; });
    }
  }

  void _showLiveEnvironmentDetails() {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (sheetContext) => StatefulBuilder(
        builder: (sheetContext, setSheetState) {
          final data = _liveEnvironment;
          return Container(
            margin: const EdgeInsets.all(12),
            padding: const EdgeInsets.fromLTRB(20, 18, 20, 24),
            decoration: BoxDecoration(
              color: const Color(0xFFF8FBFF),
              borderRadius: BorderRadius.circular(24),
            ),
            child: SafeArea(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  const Icon(Icons.wb_sunny_rounded, color: Color(0xFFF59E0B), size: 26),
                  const SizedBox(width: 10),
                  const Expanded(child: Text('Live UV & Solar Conditions', style: TextStyle(fontSize: 19, fontWeight: FontWeight.w800, color: Color(0xFF1F2937)))),
                  IconButton(onPressed: () async { await _fetchLiveEnvironment(); setSheetState(() {}); }, icon: const Icon(Icons.refresh_rounded)),
                ]),
                const SizedBox(height: 8),
                if (_liveEnvironmentLoading && data == null)
                  const Padding(padding: EdgeInsets.all(24), child: Center(child: CircularProgressIndicator()))
                else if (data == null)
                  Text(_liveEnvironmentError ?? 'Live data is currently unavailable. Check your connection and retry.', style: const TextStyle(color: Colors.redAccent))
                else ...[
                  Text('UV level: ${data.uvLevel ?? 'Unavailable'}', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w700, color: Color(0xFF64748B))),
                  const SizedBox(height: 12),
                  _LiveReadingRow(label: 'Temperature', value: _liveCropOTempC == null ? 'Unavailable' : '${_liveCropOTempC!.toStringAsFixed(1)} °C', icon: Icons.thermostat_rounded),
                  _LiveReadingRow(label: 'Humidity', value: '${_liveWeather.humidity}%', icon: Icons.water_drop_rounded),
                  _LiveReadingRow(label: 'UV Index', value: data.uvIndex?.toStringAsFixed(1) ?? 'Unavailable', icon: Icons.wb_sunny_rounded),
                  _LiveReadingRow(label: 'Solar Radiation', value: data.solarRadiation == null ? 'Unavailable' : '${data.solarRadiation!.toStringAsFixed(0)} ${data.solarRadiationUnit}', icon: Icons.bolt_rounded),
                  _LiveReadingRow(label: 'Lux', value: data.lux == null ? 'Not provided by weather source' : '${data.lux!.toStringAsFixed(0)} ${data.luxUnit}', icon: Icons.light_mode_rounded),
                  const SizedBox(height: 8),
                  const Text('Temperature uses the CropO reading shown elsewhere in the app. UV and solar radiation are refreshed from live weather data. Lux is shown only when the source provides it.', style: TextStyle(fontSize: 11, color: Color(0xFF7C8798))),
                ],
              ]),
            ),
          );
        },
      ),
    );
  }

  Future<void> _refreshLiveWeather() async {
    final results = await Future.wait([
      WeatherService.fetchByCoords(widget.fieldLat, widget.fieldLon, forceRefresh: true),
      TemperatureApi.fetch(widget.fieldLat, widget.fieldLon, forceRefresh: true),
    ]);
    final fresh = results[0] as WeatherData?;
    final crop = results[1] as TempForecastResult?;
    if (mounted) {
      setState(() {
        if (fresh != null) _liveWeather = fresh;
        _liveCropOTempC = crop?.currentTemperatureC ?? fresh?.tempC ?? _liveCropOTempC;
      });
    }
  }

  @override
  void dispose() {
    _weatherRefreshTimer?.cancel();
    super.dispose();
  }

  Future<void> _fetchEt() async {
    try {
      final w = widget.weather;
      final result = await EtComputeApi.fetch(widget.plotName);
      if (mounted) {
        setState(() {
        _etMmPerDay = result.etMmPerDay;
        _etHourly = result.hourly.map((h) => _EtHour(h.hour, h.etMm)).toList();
        _etLoading = false;
      });
      }
    } catch (_) {
      if (mounted) setState(() => _etLoading = false);
    }
  }

  Future<void> _fetchHourlyWeather() async {
    setState(() { _weatherLoading = true; _weatherError = null; });
    try {
      final lat = widget.fieldLat;
      final lon = widget.fieldLon;

      // Temperature is exclusively CropO data. Open-Meteo is used only for
      // the weather-condition code used by the hourly icons.
      final crop = await TemperatureApi.fetch(lat, lon);
      final uri = Uri.parse(
        'https://api.open-meteo.com/v1/forecast'
        '?latitude=$lat&longitude=$lon'
        '&hourly=weather_code'
        '&forecast_days=2&timezone=auto',
      );
      final r = await http.get(uri).timeout(const Duration(seconds: 15));

      final codeByTime = <String, int>{};
      if (r.statusCode == 200) {
        final j = jsonDecode(r.body) as Map<String, dynamic>;
        final hourly = j['hourly'] as Map<String, dynamic>;
        final times = (hourly['time'] as List).cast<String>();
        final codes = (hourly['weather_code'] as List)
            .map((e) => (e as num).toInt()).toList();
        for (var i = 0; i < times.length && i < codes.length; i++) {
          codeByTime[times[i]] = codes[i];
        }
      }

      final sourceHourly = crop?.todayHourly ?? const <TempHourPoint>[];
      if (sourceHourly.isEmpty) {
        if (mounted) {
          setState(() {
          _hourlyWeather = [];
          _weatherError = 'CropO temperature data unavailable';
          _weatherLoading = false;
        });
        }
        return;
      }

      final now = DateTime.now().toLocal();
      final currentHour = DateTime(now.year, now.month, now.day, now.hour);
      final list = <_HourlyWeather>[];
      for (final h in sourceHourly) {
        final dt = DateTime.tryParse(h.time)?.toLocal();
        if (dt == null || dt.isBefore(currentHour)) continue;
        // Rain probability remains the CropO value bundled with each
        // /current-temperature point.
        final code = codeByTime[h.time] ??
            (h.rainPct >= 70 ? 61 : h.rainPct >= 30 ? 3 : 0);
        list.add(_HourlyWeather(h.time, h.tempC, h.rainPct, code));
        if (list.length >= 24) break;
      }
      if (mounted) setState(() { _hourlyWeather = list; _weatherLoading = false; });
    } catch (e) {
      if (mounted) setState(() { _weatherError = e.toString(); _weatherLoading = false; });
    }
  }

  Future<void> _fetchDailyForecast() async {
    try {
      final lat = widget.fieldLat;
      final lon = widget.fieldLon;

      // Daily temperatures come from CropO. Open-Meteo supplies only the
      // non-temperature companion data here: rain probability, condition
      // icon code, and UV index.
      final crop = await TemperatureApi.fetch(lat, lon);
      final uri = Uri.parse(
        'https://api.open-meteo.com/v1/forecast'
        '?latitude=$lat&longitude=$lon'
        '&daily=precipitation_probability_max,weather_code,uv_index_max'
        '&forecast_days=7&timezone=auto',
      );
      final r = await http.get(uri).timeout(const Duration(seconds: 15));
      if (r.statusCode != 200 || crop == null || crop.days.isEmpty) {
        if (mounted) setState(() => _dailyLoading = false);
        return;
      }

      final j = jsonDecode(r.body) as Map<String, dynamic>;
      final daily = j['daily'] as Map<String, dynamic>;
      final dates = (daily['time'] as List).cast<String>();
      final rainP = (daily['precipitation_probability_max'] as List)
          .map((e) => (e as num).toInt()).toList();
      final wcode = (daily['weather_code'] as List)
          .map((e) => (e as num).toInt()).toList();
      final uvRaw = (daily['uv_index_max'] as List?)
          ?.map((e) => e == null ? null : (e as num).toDouble()).toList();

      final count = [dates.length, crop.days.length].reduce((a, b) => a < b ? a : b);
      final list = List.generate(count, (i) {
        final d = crop.days[i];
        return _DailyForecast(
          date: d.date,
          maxTempC: d.maxTempC ?? d.avgTempC,
          minTempC: d.minTempC ?? d.avgTempC,
          rainPct: i < rainP.length ? rainP[i] : d.avgRainPct.round(),
          weatherCode: i < wcode.length ? wcode[i] : 3,
        );
      });
      if (mounted) {
        setState(() {
          _dailyForecast = list;
          _uvIndexToday = (uvRaw != null && uvRaw.isNotEmpty) ? uvRaw[0] : null;
          _dailyLoading = false;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _dailyLoading = false);
    }
  }

  String _dayLabel() {
    final now = DateTime.now();
    final days = ['Monday','Tuesday','Wednesday','Thursday','Friday','Saturday','Sunday'];
    final months = ['Jan','Feb','Mar','Apr','May','Jun','Jul','Aug','Sep','Oct','Nov','Dec'];
    return '${days[now.weekday - 1]}, ${now.day} ${months[now.month - 1]}';
  }

  @override
  Widget build(BuildContext context) {
    final w = _liveWeather;
    final h = MediaQuery.of(context).size.height;
    return Container(
      height: h * 0.92,
      decoration: const BoxDecoration(
        color: Color(0xFFF8FBFF),
        borderRadius: BorderRadius.vertical(top: Radius.circular(28)),
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(children: [
        // ── Premium glassmorphic background: light-blue → white + blobs ──
        const Positioned.fill(child: _WeatherBackdrop()),
        Column(children: [
          // ── Drag handle ──
          Center(child: Container(
            margin: const EdgeInsets.only(top: 10, bottom: 4),
            width: 40, height: 4,
            decoration: BoxDecoration(
              color: const Color(0xFFB9CCE6),
              borderRadius: BorderRadius.circular(2)))),
          Expanded(child: SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
                18, 6, 18, 24 + MediaQuery.of(context).padding.bottom),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              // ── Header: location + date ──
              Row(children: [
                const Icon(Icons.location_on_rounded,
                    color: Color(0xFF5B8CFF), size: 18),
                const SizedBox(width: 4),
                Flexible(child: TX(
                  widget.weather.cityName.isNotEmpty
                      ? widget.weather.cityName
                      : 'Farm',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                      fontSize: 17, fontWeight: FontWeight.w800,
                      color: Color(0xFF1F2937)))),
              ]),
              const SizedBox(height: 2),
              TX(_dayLabel(),
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w500,
                      color: Color(0xFF7C8798))),
              const SizedBox(height: 16),

              // ── Large blue weather card (35–40% top) ──
              _HeroWeatherCard(
                weather: w,
                cropOTempC: _liveCropOTempC,
                plotName: widget.plotName,
                fieldLat: widget.fieldLat,
                fieldLon: widget.fieldLon,
              ),
              const SizedBox(height: 16),

              // ── 4 metric cards in one row ──
              Row(children: [
                Expanded(child: _MetricCard(
                  icon: '🌡️', value: '${(_liveCropOTempC ?? w.tempC).round()}°C',
                  label: tr('Temperature'))),
                const SizedBox(width: 10),
                Expanded(child: _MetricCard(
                  icon: '💧', value: '${w.humidity}%',
                  label: tr('Humidity'))),
                const SizedBox(width: 10),
                Expanded(child: _MetricCard(
                  icon: '🌧️',
                  value: '${(w.rainMmLastHour ?? 0.0).toStringAsFixed(1)}mm',
                  label: tr('Rain'))),
                const SizedBox(width: 10),
                Expanded(child: _MetricCard(
                  icon: '☀️',
                  value: _liveEnvironment?.uvIndex != null
                      ? _liveEnvironment!.uvIndex!.toStringAsFixed(0)
                      : (_uvIndexToday != null ? _uvIndexToday!.toStringAsFixed(0) : '—'),
                  label: tr('UV Index'),
                  onTap: _showLiveEnvironmentDetails,
                )),
              ]),
              const SizedBox(height: 16),

              // ── ET graph card (existing ET API) ──
              _EtGraphCard(
                hourly: _etHourly,
                etMmPerDay: _etMmPerDay,
                loading: _etLoading,
              ),
              const SizedBox(height: 18),

              // ── Forecast: iOS segmented control ──
              _SegmentedControl(
                segments: const ['Hourly', 'Weekly', 'Monthly'],
                selected: _forecastTab,
                onChanged: (i) {
                  // Hourly and Monthly stay Premium; Weekly is on Free.
                  final code = i == 0 ? 'weather_hourly' : i == 2 ? 'weather_monthly' : null;
                  if (code != null && !SubscriptionService.isFeatureActive(code)) {
                    showUpgradeBottomSheet(context, featureCode: code,
                        requiredPlan: paywallPlanCode(kFeatureRequiredPlan[code]));
                    return;
                  }
                  setState(() => _forecastTab = i);
                },
              ),
              const SizedBox(height: 14),

              // ── Forecast content (AnimatedSwitcher) ──
              AnimatedSwitcher(
                duration: const Duration(milliseconds: 280),
                transitionBuilder: (child, anim) => FadeTransition(
                  opacity: anim,
                  child: SizeTransition(
                    sizeFactor: anim, axisAlignment: -1, child: child),
                ),
                child: _buildForecastBody(),
              ),
            ]),
          )),
        ]),
      ]),
    );
  }

  Widget _buildForecastBody() {
    switch (_forecastTab) {
      case 1:
        return KeyedSubtree(
          key: const ValueKey('weekly'),
          child: _dailyLoading
              ? _loader()
              : _dailyForecast.isEmpty
                  ? _emptyForecast()
                  : _buildWeeklyCards(_dailyForecast));
      case 2:
        return KeyedSubtree(
          key: const ValueKey('monthly'),
          child: _dailyLoading
              ? _loader()
              : _dailyForecast.isEmpty
                  ? _emptyForecast()
                  : _buildMonthlyCards(_dailyForecast));
      default:
        return KeyedSubtree(
          key: const ValueKey('hourly'),
          child: _weatherLoading
              ? _loader()
              : (_weatherError != null || _hourlyWeather.isEmpty)
                  ? _buildFallbackHourly()
                  : _buildHourlyStrip(_hourlyWeather));
    }
  }

  Widget _loader() => const Center(child: Padding(
      padding: EdgeInsets.all(24),
      child: CircularProgressIndicator(color: Color(0xFF5B8CFF))));

  Widget _emptyForecast() => const Center(child: Padding(
      padding: EdgeInsets.all(16),
      child: TX('Forecast unavailable',
          style: TextStyle(color: Color(0xFF7C8798), fontSize: 14))));

  // ── Forecast card (blue gradient, white text) — reference style ──
  Widget _forecastCard({
    required String top,
    required String icon,
    required String temp,
    String? sub,
    bool highlight = false,
  }) {
    // Map icon string to an OWM conditionCode for WeatherData
    int iconToCode(String ic) {
      if (ic == '☀️') return 800;          // clear
      if (ic == '🌙') return 800;          // clear night
      if (ic == '⛅' || ic == '🌤') return 801; // partly cloudy
      if (ic == '☁️') return 804;          // cloudy
      if (ic == '🌧️' || ic == '🌦️') return 500; // rain
      if (ic == '⛈️') return 211;          // thunderstorm
      if (ic == '❄️') return 601;          // snow
      if (ic == '🌫️') return 741;          // fog
      return 801;
    }
    final animData = WeatherData(
      tempC: 25, feelsLikeC: 25,
      humidity: 60,
      windSpeedMs: icon == '⛈️' ? 12.0 : 3.0,
      windDeg: 0,
      description: icon,
      cityName: '',
      conditionCode: iconToCode(icon),
      isDay: icon != '🌙',
      cloudCoverPct: icon == '☀️' ? 5 : 60,
      rainMmLastHour: null,
    );
    return Container(
      width: 78,
      margin: const EdgeInsets.only(right: 10),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topCenter, end: Alignment.bottomCenter,
          colors: [Color(0xFF6DA8FF), Color(0xFF4A7DFF)]),
        borderRadius: BorderRadius.circular(20),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF4A7DFF).withOpacity(highlight ? 0.45 : 0.22),
            blurRadius: 14, offset: const Offset(0, 6)),
        ],
        border: highlight
            ? Border.all(color: Colors.white.withOpacity(0.9), width: 1.6)
            : null,
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(children: [
        // Live weather animation as subtle background
        Positioned.fill(child: Opacity(
          opacity: 0.75,
          child: WeatherAnimationOverlay(weather: animData))),
        // Content on top
        Padding(
          padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 8),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TX(top, style: const TextStyle(
                fontSize: 14, fontWeight: FontWeight.w700, color: Colors.white)),
            const SizedBox(height: 8),
            TX(icon, style: const TextStyle(fontSize: 22)),
            const SizedBox(height: 8),
            TX(temp, style: const TextStyle(
                fontSize: 16, fontWeight: FontWeight.w900, color: Colors.white)),
            if (sub != null) ...[
              const SizedBox(height: 3),
              TX(sub, style: TextStyle(
                  fontSize: 12, fontWeight: FontWeight.w600,
                  color: Colors.white.withOpacity(0.85))),
            ],
          ]),
        ),
      ]),
    );
  }

  String _weatherCodeIcon(int code, {int? hour}) {
    final night = hour != null && (hour < 6 || hour >= 19);
    if (code == 0) return night ? '🌙' : '☀️';
    if (code <= 3) return night ? '☁️' : '⛅';
    if (code <= 49) return '🌫️';
    if (code <= 59) return '🌦️';
    if (code <= 69) return '🌧️';
    if (code <= 79) return '❄️';
    if (code <= 84) return '🌧️';
    if (code <= 94) return '⛈️';
    return '🌩️';
  }

  Widget _buildHourlyStrip(List<_HourlyWeather> hours) {
    final display = hours.take(12).toList();
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: display.map((h) => _forecastCard(
        top: h.hourLabel,
        icon: _weatherCodeIcon(
          h.weatherCode,
          hour: DateTime.tryParse(h.time)?.toLocal().hour,
        ),
        temp: '${h.tempC.round()}°C',
        sub: null, // rain % removed
      )).toList()),
    );
  }

  Widget _buildWeeklyCards(List<_DailyForecast> days) {
    final dayNames = ['Mon','Tue','Wed','Thu','Fri','Sat','Sun'];
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: days.map((d) {
        final dt = DateTime.tryParse(d.date);
        final isToday = dt != null &&
            dt.day == DateTime.now().day && dt.month == DateTime.now().month;
        final name = isToday ? 'Today'
            : (dt != null ? dayNames[dt.weekday - 1] : '---');
        return _forecastCard(
          top: name,
          icon: d.icon,
          temp: '${d.maxTempC.round()}°C',
          sub: '${d.minTempC.round()}°C · ${d.rainPct}%',
          highlight: isToday,
        );
      }).toList()),
    );
  }

  // Monthly summary — derived purely from the existing 7-day daily data.
  Widget _buildMonthlyCards(List<_DailyForecast> days) {
    if (days.isEmpty) return _emptyForecast();
    final months = ['Jan','Feb','Mar','Apr','May','Jun',
                    'Jul','Aug','Sep','Oct','Nov','Dec'];
    final avgMax = days.map((d) => d.maxTempC).reduce((a, b) => a + b) / days.length;
    final avgMin = days.map((d) => d.minTempC).reduce((a, b) => a + b) / days.length;
    final avgRain = days.map((d) => d.rainPct).reduce((a, b) => a + b) / days.length;
    final peak = days.reduce((a, b) => a.maxTempC > b.maxTempC ? a : b);
    final wettest = days.reduce((a, b) => a.rainPct > b.rainPct ? a : b);
    final now = DateTime.now();
    final monthLabel = months[now.month - 1];

    Widget summary(String label, String value, String sub) => Expanded(
      child: Container(
        margin: const EdgeInsets.only(right: 10),
        padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 12),
        decoration: BoxDecoration(
          gradient: const LinearGradient(
            begin: Alignment.topLeft, end: Alignment.bottomRight,
            colors: [Color(0xFF6DA8FF), Color(0xFF4A7DFF)]),
          borderRadius: BorderRadius.circular(20),
          boxShadow: [BoxShadow(
            color: const Color(0xFF4A7DFF).withOpacity(0.22),
            blurRadius: 14, offset: const Offset(0, 6))],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          TX(label, style: const TextStyle(
              fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white70)),
          const SizedBox(height: 8),
          TX(value, style: const TextStyle(
              fontSize: 22, fontWeight: FontWeight.w900, color: Colors.white)),
          const SizedBox(height: 4),
          TX(sub, style: const TextStyle(
              fontSize: 12, fontWeight: FontWeight.w600, color: Colors.white70)),
        ]),
      ),
    );

    return Column(children: [
      Row(children: [
        summary('$monthLabel · Avg High', '${avgMax.round()}°C',
            'Low ${avgMin.round()}°C'),
        summary('Avg Rain Chance', '${avgRain.round()}%',
            'next ${days.length} days'),
      ]),
      const SizedBox(height: 4),
      Container(
        margin: const EdgeInsets.only(right: 10),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white.withOpacity(0.7),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: const Color(0xFFDCEBFF)),
        ),
        child: Row(children: [
          const TX('🌡️', style: TextStyle(fontSize: 20)),
          const SizedBox(width: 10),
          Expanded(child: Text(
            tr('Peak ${peak.maxTempC.round()}°C expected. '
            'Wettest day ahead: ${wettest.rainPct}% rain chance.'),
            style: const TextStyle(
                fontSize: 14, color: Color(0xFF1F2937), height: 1.4))),
        ]),
      ),
    ]);
  }

  Widget _buildFallbackHourly() {
    // Never synthesize future temperatures. If CropO hourly data is
    // unavailable, show only the current CropO temperature already merged
    // into WeatherData.
    final now = DateTime.now();
    final hour = now.hour;
    final suffix = hour >= 12 ? 'pm' : 'am';
    final h12 = hour % 12 == 0 ? 12 : hour % 12;
    return SingleChildScrollView(
      scrollDirection: Axis.horizontal,
      child: Row(children: [_forecastCard(
        top: '$h12$suffix',
        icon: _weatherCodeIcon(
          widget.weather.conditionCode == 800 ? 0 : 3,
          hour: DateTime.now().hour,
        ),
        temp: '${(_liveCropOTempC ?? widget.weather.tempC).round()}°C',
        sub: null,
      )]),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  WEATHER DETAIL — REDESIGN SUPPORT WIDGETS (reference-matched)
// ═══════════════════════════════════════════════════════════════════════════

/// Premium glassmorphic backdrop: very-light-blue → white gradient with
/// soft blurred floating circular blobs. Almost no green.
class _WeatherBackdrop extends StatelessWidget {
  const _WeatherBackdrop();
  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topCenter, end: Alignment.bottomCenter,
          colors: [Color(0xFFEAF2FF), Color(0xFFF8FBFF), Color(0xFFFFFFFF)],
          stops: [0.0, 0.45, 1.0],
        ),
      ),
      child: Stack(fit: StackFit.expand, children: [
        const SizedBox.expand(),
        Positioned(top: -50, right: -40, child: _blob(180, const Color(0xFFDCEBFF), 0.7)),
        Positioned(top: 120, left: -60, child: _blob(160, const Color(0xFFEAF2FF), 0.6)),
        Positioned(bottom: 80, right: -30, child: _blob(140, const Color(0xFFDCEBFF), 0.5)),
      ]),
    );
  }

  Widget _blob(double size, Color color, double opacity) => ImageFiltered(
    imageFilter: ui.ImageFilter.blur(sigmaX: 40, sigmaY: 40),
    child: Container(
      width: size, height: size,
      decoration: BoxDecoration(
        color: color.withOpacity(opacity), shape: BoxShape.circle),
    ),
  );
}

/// Large blue gradient hero card. Left: live Flutter weather animation
/// (no Lottie). Right: very large temperature + condition.
// ── Tiny ticking analog clock face for the weather card badge ─────────────
class _MiniAnalogClock extends StatelessWidget {
  final DateTime time;
  final double size;
  const _MiniAnalogClock({required this.time, this.size = 18});

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      width: size, height: size,
      child: CustomPaint(painter: _MiniAnalogClockPainter(time)),
    );
  }
}

class _MiniAnalogClockPainter extends CustomPainter {
  final DateTime time;
  _MiniAnalogClockPainter(this.time);

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final r = size.width / 2;

    // Face
    canvas.drawCircle(center, r, Paint()..color = Colors.white.withOpacity(0.92));

    // Tick marks at 12/3/6/9
    final tickPaint = Paint()
      ..color = Colors.black.withOpacity(0.35)
      ..strokeWidth = 0.8;
    for (int i = 0; i < 12; i += 3) {
      final angle = i * pi / 6;
      final outer = Offset(center.dx + r * 0.92 * sin(angle), center.dy - r * 0.92 * cos(angle));
      final inner = Offset(center.dx + r * 0.75 * sin(angle), center.dy - r * 0.75 * cos(angle));
      canvas.drawLine(inner, outer, tickPaint);
    }

    final seconds = time.second + time.millisecond / 1000.0;
    final minutes = time.minute + seconds / 60.0;
    final hours   = (time.hour % 12) + minutes / 60.0;

    final hourAngle = hours * pi / 6;
    final minAngle  = minutes * pi / 30;
    final secAngle  = seconds * pi / 30;

    void drawHand(double angle, double length, double width, Color color) {
      final end = Offset(center.dx + length * sin(angle), center.dy - length * cos(angle));
      canvas.drawLine(center, end, Paint()
        ..color = color
        ..strokeWidth = width
        ..strokeCap = StrokeCap.round);
    }

    drawHand(hourAngle, r * 0.5, 1.6, Colors.black87);
    drawHand(minAngle,  r * 0.72, 1.2, Colors.black87);
    drawHand(secAngle,  r * 0.8, 0.8, const Color(0xFFFF8F00));

    canvas.drawCircle(center, 1.0, Paint()..color = const Color(0xFFFF8F00));
  }

  @override
  bool shouldRepaint(_MiniAnalogClockPainter old) => old.time != time;
}

// ── Reverse geocode helper for the weather card's location chip ──────────
// Kept local to this file (Dart top-level identifiers with `_` are
// file-private, so this doesn't clash with the similarly-named helper in
// side_panels.dart).
final Map<String, String> _heroGeocodeCache = {};

Future<String> _heroCardReverseGeocode(double lat, double lon) async {
  final key = '${lat.toStringAsFixed(4)},${lon.toStringAsFixed(4)}';
  final cached = _heroGeocodeCache[key];
  if (cached != null) return cached;
  try {
    final uri = Uri.parse('https://nominatim.openstreetmap.org/reverse').replace(
      queryParameters: {'lat': lat.toString(), 'lon': lon.toString(), 'format': 'json'},
    );
    final res = await http.get(uri, headers: {'User-Agent': 'CropOApp/1.0'})
        .timeout(const Duration(seconds: 6));
    if (res.statusCode == 200) {
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final addr = data['address'] as Map<String, dynamic>?;
      if (addr != null) {
        final parts = <String>[];
        final area = addr['suburb'] ?? addr['hamlet'] ?? addr['neighbourhood'];
        final village = addr['village'] ?? addr['town'];
        final district = addr['district'] ?? addr['county'] ?? addr['state_district'];
        if (area != null) parts.add(area as String);
        if (village != null) parts.add(village as String);
        if (district != null) parts.add(district as String);
        if (parts.isNotEmpty) {
          final label = parts.take(3).join(', ');
          _heroGeocodeCache[key] = label;
          return label;
        }
      }
      final disp = data['display_name'] as String?;
      if (disp != null && disp.isNotEmpty) {
        final label = disp.split(',').take(3).join(',').trim();
        _heroGeocodeCache[key] = label;
        return label;
      }
    }
  } catch (_) {}
  return '';
}

class _HeroWeatherCard extends StatefulWidget {
  final WeatherData weather;
  final double? cropOTempC;
  final String plotName;
  final double? fieldLat;
  final double? fieldLon;
  const _HeroWeatherCard({
    required this.weather,
    this.cropOTempC,
    this.plotName = '', 
    this.fieldLat,
    this.fieldLon,
  });

  @override
  State<_HeroWeatherCard> createState() => _HeroWeatherCardState();
}

class _HeroWeatherCardState extends State<_HeroWeatherCard> {
  late DateTime _now;
  Timer? _clockTimer;
  String? _resolvedLocation;

  @override
  void initState() {
    super.initState();
    _now = DateTime.now();
    // Tick every second — the analog second-hand needs real per-second motion.
    _clockTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() => _now = DateTime.now());
    });
    _resolveLocation();
  }

  @override
  void didUpdateWidget(covariant _HeroWeatherCard old) {
    super.didUpdateWidget(old);
    if (old.fieldLat != widget.fieldLat || old.fieldLon != widget.fieldLon) {
      _resolvedLocation = null;
      _resolveLocation();
    }
  }

  Future<void> _resolveLocation() async {
    final lat = widget.fieldLat, lon = widget.fieldLon;
    if (lat == null || lon == null) return;
    final address = await _heroCardReverseGeocode(lat, lon);
    if (mounted && address.isNotEmpty) {
      setState(() => _resolvedLocation = address);
    }
  }

  @override
  void dispose() {
    _clockTimer?.cancel();
    super.dispose();
  }

  String get _timeLabel {
    final h = _now.hour % 12 == 0 ? 12 : _now.hour % 12;
    final m = _now.minute.toString().padLeft(2, '0');
    final ampm = _now.hour < 12 ? 'AM' : 'PM';
    return '$h:$m $ampm';
  }

  String get _locationLabel =>
      (_resolvedLocation != null && _resolvedLocation!.isNotEmpty)
          ? _resolvedLocation!
          : widget.plotName;

  @override
  Widget build(BuildContext context) {
    final weather = widget.weather;
    final cardH = (MediaQuery.of(context).size.height * 0.30).clamp(190.0, 280.0);
    return Container(
      height: cardH,
      width: double.infinity,
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          begin: Alignment.topLeft, end: Alignment.bottomRight,
          colors: [Color(0xFF6DA8FF), Color(0xFF4A7DFF)]),
        borderRadius: BorderRadius.circular(28),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF4A7DFF).withOpacity(0.28),
            blurRadius: 24, offset: const Offset(0, 12)),
        ],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(children: [
        // Live Flutter-only weather animation, contained inside the card
        Positioned.fill(child: Opacity(
          opacity: 0.95,
          child: WeatherAnimationOverlay(weather: weather))),
        // Soft inner light
        Positioned(top: -30, left: -20, child: Container(
          width: 140, height: 140,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white.withOpacity(0.12)))),
        // Top-left: current time (ticking analog clock)
        Positioned(
          top: 18, left: 20,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(0.22),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              _MiniAnalogClock(time: _now, size: 18),
              const SizedBox(width: 5),
              TX(_timeLabel,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white)),
            ]),
          ),
        ),
        // Top-right: plot location
        if (_locationLabel.isNotEmpty)
          Positioned(
            top: 18, right: 20,
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: MediaQuery.of(context).size.width * 0.45),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.22),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.location_on_rounded, size: 12, color: Colors.white),
                  const SizedBox(width: 4),
                  Flexible(child: TX(_locationLabel,
                      maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.white))),
                ]),
              ),
            ),
          ),
        // Content
        Padding(
          padding: const EdgeInsets.all(22),
          child: Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
            // Left — animated condition icon (bobs gently) over the live
            // weather animation layer behind it.
            Expanded(child: Align(
              alignment: Alignment.bottomLeft,
              child: _BobbingIcon(emoji: _emoji(weather.condition)))),
            // Right — big temperature + condition
            Column(
              mainAxisAlignment: MainAxisAlignment.end,
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text('${(widget.cropOTempC ?? weather.tempC).round()}${tr('°C')}',
                    style: const TextStyle(
                        fontSize: 64, height: 1.0,
                        fontWeight: FontWeight.w800, color: Colors.white)),
                const SizedBox(height: 4),
                TX(_titleCase(weather.description),
                    textAlign: TextAlign.right,
                    style: const TextStyle(
                        fontSize: 17, fontWeight: FontWeight.w600,
                        color: Colors.white)),
                const SizedBox(height: 2),
                Text('${tr('Feels like ')}${weather.feelsLikeC.round()}°',
                    style: TextStyle(
                        fontSize: 14, fontWeight: FontWeight.w500,
                        color: Colors.white.withOpacity(0.85))),
              ],
            ),
          ]),
        ),
      ]),
    );
  }

  String _titleCase(String s) => s.isEmpty ? s
      : s.split(' ').map((w) =>
          w.isEmpty ? w : '${w[0].toUpperCase()}${w.substring(1)}').join(' ');

  String _emoji(WeatherCondition c) {
    switch (c) {
      case WeatherCondition.clearDay: return '☀️';
      case WeatherCondition.clearNight: return '🌙';
      case WeatherCondition.partlyCloudyDay: return '⛅';
      case WeatherCondition.partlyCloudyNight: return '🌤️';
      case WeatherCondition.cloudy: return '☁️';
      case WeatherCondition.rain: return '🌧️';
      case WeatherCondition.thunderstorm: return '⛈️';
      case WeatherCondition.snow: return '❄️';
      case WeatherCondition.foggy: return '🌫️';
    }
  }
}

/// Gently bobbing/floating condition icon for the hero card.
class _BobbingIcon extends StatefulWidget {
  final String emoji;
  const _BobbingIcon({required this.emoji});
  @override
  State<_BobbingIcon> createState() => _BobbingIconState();
}

class _BobbingIconState extends State<_BobbingIcon>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _dy;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
        vsync: this, duration: const Duration(seconds: 3))
      ..repeat(reverse: true);
    _dy = Tween<double>(begin: -5.0, end: 5.0).animate(
        CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut));
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _dy,
      builder: (context, child) =>
          Transform.translate(offset: Offset(0, _dy.value), child: child),
      child: TX(widget.emoji, style: const TextStyle(fontSize: 72)),
    );
  }
}

class _LiveReadingRow extends StatelessWidget {
  final String label;
  final String value;
  final IconData icon;
  const _LiveReadingRow({required this.label, required this.value, required this.icon});

  @override
  Widget build(BuildContext context) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 8),
    child: Row(children: [
      Container(width: 36, height: 36, decoration: BoxDecoration(color: const Color(0xFFE6F0FF), borderRadius: BorderRadius.circular(12)), child: Icon(icon, color: const Color(0xFF3979C9), size: 20)),
      const SizedBox(width: 12),
      Expanded(child: Text(label, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Color(0xFF475569)))),
      const SizedBox(width: 8),
      Flexible(child: Text(value, textAlign: TextAlign.right, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Color(0xFF1F2937)))),
    ]),
  );
}

/// Compact glassmorphism metric card (white bg, soft shadow, rounded).
class _MetricCard extends StatelessWidget {
  final String icon;
  final String value;
  final String label;
  final VoidCallback? onTap;
  const _MetricCard({
    required this.icon, required this.value, required this.label, this.onTap});
  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(20),
        child: Container(
      padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 6),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.85),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFEAF2FF)),
        boxShadow: const [
          BoxShadow(color: Color(0x14000000),
              blurRadius: 12, offset: Offset(0, 4)),
        ],
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        TX(icon, style: const TextStyle(fontSize: 20)),
        const SizedBox(height: 6),
        FittedBox(child: TX(value, style: const TextStyle(
            fontSize: 15, fontWeight: FontWeight.w900,
            color: Color(0xFF1F2937)))),
        const SizedBox(height: 2),
        TX(label, textAlign: TextAlign.center,
            style: const TextStyle(
                fontSize: 12, fontWeight: FontWeight.w600,
                color: Color(0xFF7C8798))),
      ]),
        ),
      ),
    );
  }
}

/// Full-width ET graph card: white, rounded, animated curved line with
/// gradient fill, tooltip, and the current hour highlighted.
/// Animated, gently pulsing/glowing ET value (the "3.7 mm/day" highlight).
class _PulsingEtValue extends StatefulWidget {
  final double value;
  final Color color;
  const _PulsingEtValue({required this.value, required this.color});
  @override
  State<_PulsingEtValue> createState() => _PulsingEtValueState();
}

class _PulsingEtValueState extends State<_PulsingEtValue>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl;
  late final Animation<double> _scale;
  late final Animation<double> _glow;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1300))
      ..repeat(reverse: true);
    _scale = Tween<double>(begin: 1.0, end: 1.10).animate(
        CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut));
    _glow = Tween<double>(begin: 0.10, end: 0.28).animate(
        CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut));
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
        decoration: BoxDecoration(
          color: widget.color.withOpacity(_glow.value * 0.5),
          borderRadius: BorderRadius.circular(12),
          boxShadow: [
            BoxShadow(
              color: widget.color.withOpacity(_glow.value),
              blurRadius: 14, spreadRadius: 1),
          ],
        ),
        child: Column(mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.end, children: [
          Transform.scale(
            scale: _scale.value,
            alignment: Alignment.centerRight,
            child: TX(widget.value.toStringAsFixed(1),
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900,
                    color: widget.color)),
          ),
          const TX('mm/day', style: TextStyle(fontSize: 12,
              fontWeight: FontWeight.w600, color: Color(0xFF7C8798))),
        ]),
      ),
    );
  }
}

/// Green is used ONLY here (ET values), per spec.
class _EtGraphCard extends StatelessWidget {
  final List<_EtHour> hourly;
  final double? etMmPerDay;
  final bool loading;
  const _EtGraphCard({
    required this.hourly, required this.etMmPerDay, required this.loading});

  static const _etGreen = Color(0xFF1565C0);  // blue for ETo
  static const _etDotColor = Color(0xFF29B6F6); // distinct lighter blue for current hour dot

  @override
  Widget build(BuildContext context) {
    final nowHour = DateTime.now().hour;
    final sorted = [...hourly]..sort((a, b) => a.hour.compareTo(b.hour));
    final maxEt = sorted.isEmpty ? 0.5
        : sorted.map((h) => h.etMm).reduce((a, b) => a > b ? a : b);
    final yMax = (maxEt * 1.3).clamp(0.1, double.infinity);

    return Container(
      padding: const EdgeInsets.fromLTRB(18, 16, 18, 16),
      decoration: BoxDecoration(
        color: Colors.white.withOpacity(0.9),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFFEAF2FF)),
        boxShadow: const [
          BoxShadow(color: Color(0x14000000),
              blurRadius: 16, offset: Offset(0, 6)),
        ],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(width: 34, height: 34,
            decoration: BoxDecoration(
              color: _etGreen.withOpacity(0.12),
              borderRadius: BorderRadius.circular(10)),
            child: const Center(child: TX('🌿',
                style: TextStyle(fontSize: 17)))),
          const SizedBox(width: 10),
          const Expanded(child: Column(
            crossAxisAlignment: CrossAxisAlignment.start, children: [
              TX('Evapotranspiration',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800,
                      color: Color(0xFF1F2937))),
              TX('Hourly ET₀ · today',
                  style: TextStyle(fontSize: 13, fontWeight: FontWeight.w500,
                      color: Color(0xFF7C8798))),
            ])),
          if (etMmPerDay != null)
            _PulsingEtValue(value: etMmPerDay!, color: _etGreen),
        ]),
        const SizedBox(height: 14),
        if (loading)
          const SizedBox(height: 150, child: Center(
            child: CircularProgressIndicator(color: _etGreen)))
        else if (sorted.isEmpty)
          const SizedBox(height: 150, child: Center(
            child: TX('No ET data available',
                style: TextStyle(color: Color(0xFF7C8798), fontSize: 14))))
        else
          SizedBox(height: 170, child: LineChart(LineChartData(
            minX: sorted.first.hour.toDouble(),
            maxX: sorted.last.hour.toDouble(),
            minY: 0, maxY: yMax,
            lineTouchData: LineTouchData(
              enabled: true,
              touchTooltipData: LineTouchTooltipData(
                getTooltipColor: (_) => const Color(0xFF1A2E1B),
                tooltipRoundedRadius: 8,
                getTooltipItems: (spots) => spots.map((s) => LineTooltipItem(
                  '${s.x.toInt().toString().padLeft(2, '0')}:00\n'
                  '${s.y.toStringAsFixed(2)} mm',
                  const TextStyle(color: Colors.white, fontSize: 13,
                      fontWeight: FontWeight.w700),
                )).toList(),
              ),
            ),
            titlesData: FlTitlesData(
              topTitles: const AxisTitles(
                  sideTitles: SideTitles(showTitles: false)),
              rightTitles: const AxisTitles(
                  sideTitles: SideTitles(showTitles: false)),
              leftTitles: AxisTitles(sideTitles: SideTitles(
                showTitles: true, reservedSize: 34, interval: yMax / 3,
                getTitlesWidget: (v, _) => TX(v.toStringAsFixed(1),
                    style: const TextStyle(fontSize: 11,
                        color: Color(0xFF9CA3AF), fontWeight: FontWeight.w600)),
              )),
              bottomTitles: AxisTitles(sideTitles: SideTitles(
                showTitles: true, reservedSize: 22, interval: 4,
                getTitlesWidget: (v, _) {
                  final hh = v.toInt();
                  if (hh % 4 != 0) return const SizedBox.shrink();
                  return Padding(padding: const EdgeInsets.only(top: 4),
                    child: Text('$hh${tr('h')}', style: const TextStyle(fontSize: 12,
                        color: Color(0xFF9CA3AF), fontWeight: FontWeight.w600)));
                },
              )),
            ),
            gridData: FlGridData(
              show: true, drawVerticalLine: false,
              horizontalInterval: yMax / 3,
              getDrawingHorizontalLine: (_) => FlLine(
                  color: Colors.grey.withOpacity(0.10), strokeWidth: 1),
            ),
            borderData: FlBorderData(show: false),
            lineBarsData: [LineChartBarData(
              spots: sorted.map((h) =>
                  FlSpot(h.hour.toDouble(), h.etMm)).toList(),
              isCurved: true,
              curveSmoothness: 0.32,
              color: _etGreen,
              barWidth: 1.5,
              isStrokeCapRound: true,
              dotData: FlDotData(
                show: true,
                checkToShowDot: (spot, _) => spot.x.toInt() == nowHour,
                getDotPainter: (spot, _, __, ___) => FlDotCirclePainter(
                  radius: 6, color: const Color(0xFF0D47A1),
                  strokeWidth: 0, strokeColor: Colors.transparent),
              ),
              belowBarData: BarAreaData(
                show: true,
                gradient: LinearGradient(
                  begin: Alignment.topCenter, end: Alignment.bottomCenter,
                  colors: [_etGreen.withOpacity(0.22), _etGreen.withOpacity(0.02)]),
              ),
            )],
          ))),
        // Daily ETo footer removed per user request
      ]),
    );
  }
}

/// iOS-style segmented control with an animated sliding selection pill.
class _SegmentedControl extends StatelessWidget {
  final List<String> segments;
  final int selected;
  final ValueChanged<int> onChanged;
  const _SegmentedControl({
    required this.segments, required this.selected, required this.onChanged});
  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, c) {
      final segW = c.maxWidth / segments.length;
      return Container(
        height: 40,
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          color: const Color(0xFFE7EFFB),
          borderRadius: BorderRadius.circular(14),
        ),
        child: Stack(children: [
          AnimatedAlign(
            duration: const Duration(milliseconds: 260),
            curve: Curves.easeOutCubic,
            alignment: Alignment(
                segments.length == 1 ? 0
                  : -1 + (2 * selected / (segments.length - 1)), 0),
            child: Container(
              width: segW - 8, height: 32,
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(11),
                boxShadow: const [BoxShadow(
                    color: Color(0x1F000000), blurRadius: 6,
                    offset: Offset(0, 2))],
              ),
            ),
          ),
          Row(children: List.generate(segments.length, (i) => Expanded(
            child: GestureDetector(
              behavior: HitTestBehavior.opaque,
              onTap: () => onChanged(i),
              child: Center(child: TX(segments[i],
                  style: TextStyle(
                      fontSize: 15,
                      fontWeight: i == selected
                          ? FontWeight.w800 : FontWeight.w600,
                      color: i == selected
                          ? const Color(0xFF1F2937)
                          : const Color(0xFF7C8798)))),
            ),
          ))),
        ]),
      );
    });
  }
}


// ═══════════════════════════════════════════════════════════════════════════
//  TODAY'S PLAN — shown inside _ProfilePanel
//  Shows applied recommendations + AI-generated daily tasks for the field.
// ═══════════════════════════════════════════════════════════════════════════

// ═══════════════════════════════════════════════════════════════════════════
//  TODAY'S PLAN — INTRO OVERLAY
//  Shown once, right after the app tour finishes. After a short hold (or a
//  tap), it "genie-minimizes" — shrinking and sliding into the profile
//  avatar, like an iOS app minimizing into the dock — to hint that the full
//  plan lives in Profile → Today's Plan from then on.
// ═══════════════════════════════════════════════════════════════════════════
class _TodaysPlanIntroOverlay extends StatefulWidget {
  final FieldModel? field;
  final VoidCallback onDismiss;
  const _TodaysPlanIntroOverlay({required this.field, required this.onDismiss});

  @override
  State<_TodaysPlanIntroOverlay> createState() => _TodaysPlanIntroOverlayState();
}

class _TodaysPlanIntroOverlayState extends State<_TodaysPlanIntroOverlay>
    with TickerProviderStateMixin {
  late final AnimationController _inCtrl;
  late final AnimationController _outCtrl;
  bool _dismissing = false;
  Timer? _autoTimer;

  static const double _cardW = 300;
  static const double _cardH = 300;

  List<Map<String, dynamic>>? _liveTasks;

  @override
  void initState() {
    super.initState();
    _inCtrl  = AnimationController(vsync: this, duration: const Duration(milliseconds: 420))..forward();
    _outCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 480));
    _autoTimer = Timer(const Duration(seconds: 6), _dismiss);
    _loadCachedPlan();
  }

  // Local-only read (no network) — if a live plan was already generated for
  // today (e.g. Profile was opened earlier), show it here instead of the
  // generic static preview. If nothing's cached yet, the static preview
  // below stays as the fallback — this popup auto-dismisses in 6s, so it
  // never waits on a network call or a Gemini round-trip.
  Future<void> _loadCachedPlan() async {
    final plot = widget.field?.plotNameForAnalysis.trim() ?? '';
    if (plot.isEmpty) return;
    final cached = await TodaysPlanService.peekCached(plot);
    if (cached == null || cached.tasks.isEmpty || !mounted) return;
    setState(() {
      _liveTasks = cached.tasks.take(4).map((t) => {
        'time': t.time,
        'task': t.task,
        'color': _categoryColor(t.category),
        'icon': _categoryIcon(t.category),
      }).toList();
    });
  }

  Color _categoryColor(String cat) {
    switch (cat) {
      case 'Irrigation':   return const Color(0xFF0288D1);
      case 'Nutrition':    return const Color(0xFF2E7D32);
      case 'Pest Control': return const Color(0xFFD32F2F);
      case 'Analytics':    return const Color(0xFF6A1B9A);
      case 'Record':       return const Color(0xFF00838F);
      case 'Monitoring':
      default:             return const Color(0xFFF57C00);
    }
  }

  IconData _categoryIcon(String cat) {
    switch (cat) {
      case 'Irrigation':   return Icons.water_drop_outlined;
      case 'Nutrition':    return Icons.eco_outlined;
      case 'Pest Control': return Icons.bug_report_outlined;
      case 'Analytics':    return Icons.bar_chart_rounded;
      case 'Record':       return Icons.edit_note_rounded;
      case 'Monitoring':
      default:             return Icons.wb_twilight_rounded;
    }
  }

  @override
  void dispose() {
    _inCtrl.dispose();
    _outCtrl.dispose();
    _autoTimer?.cancel();
    super.dispose();
  }

  void _dismiss() {
    if (_dismissing) return;
    _autoTimer?.cancel();
    setState(() => _dismissing = true);
    _outCtrl.forward().whenCompleteOrCancel(() {
      if (mounted) widget.onDismiss();
    });
  }

  List<Map<String, dynamic>> _tasksPreview() {
    if (_liveTasks != null && _liveTasks!.isNotEmpty) {
      return _liveTasks!.take(3).toList();
    }
    final rawCrop = widget.field?.crop;
    final crop = (rawCrop == null || rawCrop.isEmpty) ? 'Your Crop' : rawCrop;
    return [
      {
        'time': '6:00 AM',
        'task': 'Morning field walk — inspect $crop for pest signs',
        'color': const Color(0xFFF57C00),
        'icon': Icons.wb_twilight_rounded,
      },
      {
        'time': '7:00 AM',
        'task': 'Check soil moisture at root zone before irrigation decision',
        'color': const Color(0xFF0288D1),
        'icon': Icons.water_drop_outlined,
      },
      {
        'time': '9:00 AM',
        'task': 'Foliar spray window open — low wind, optimal humidity',
        'color': const Color(0xFF2E7D32),
        'icon': Icons.eco_outlined,
      },
    ];
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    // Target: the profile avatar's on-screen center (top:110, right:16, 54×54).
    final target = Offset(size.width - 16 - 27, 110 + 27);
    final startCenter = Offset(size.width / 2, size.height * 0.42);

    return AnimatedBuilder(
      animation: Listenable.merge([_inCtrl, _outCtrl]),
      builder: (context, _) {
        final inT  = Curves.easeOutBack.transform(_inCtrl.value.clamp(0.0, 1.0));
        final outT = Curves.easeInOutCubic.transform(_outCtrl.value);

        final scale = _dismissing
            ? (1.0 - outT * 0.96)
            : (0.82 + 0.18 * inT);
        final opacity = _dismissing
            ? (1.0 - outT).clamp(0.0, 1.0)
            : inT.clamp(0.0, 1.0);
        final backdropOpacity = _dismissing
            ? (0.55 * (1 - outT))
            : (0.55 * _inCtrl.value).clamp(0.0, 0.55);
        final center = _dismissing
            ? Offset.lerp(startCenter, target, outT)!
            : startCenter;

        return Positioned.fill(
          child: Stack(children: [
            Positioned.fill(child: GestureDetector(
              onTap: _dismiss,
              child: Container(color: Colors.black.withOpacity(backdropOpacity)),
            )),
            Positioned(
              left: center.dx - _cardW / 2,
              top:  center.dy - _cardH / 2,
              width: _cardW,
              child: IgnorePointer(
                ignoring: _dismissing,
                child: Opacity(
                  opacity: opacity,
                  child: Transform.scale(scale: scale, child: _buildCard()),
                ),
              ),
            ),
          ]),
        );
      },
    );
  }

  Widget _buildCard() {
    final tasks = _tasksPreview();
    return Stack(
      clipBehavior: Clip.none,
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(22),
            boxShadow: [BoxShadow(
                color: Colors.black.withOpacity(0.25),
                blurRadius: 30, offset: const Offset(0, 12))],
          ),
          child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Container(width: 30, height: 30,
                  decoration: const BoxDecoration(color: Color(0xFF1B5E20), shape: BoxShape.circle),
                  child: const Center(child: TX('📋', style: TextStyle(fontSize: 15)))),
              const SizedBox(width: 10),
              const Expanded(child: TX("TODAY'S PLAN",
                  style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900,
                      color: AppColors.textDark, letterSpacing: 0.8))),
              GestureDetector(onTap: _dismiss,
                  child: const Icon(Icons.close_rounded, size: 18, color: AppColors.textLight)),
            ]),
            const SizedBox(height: 4),
            const TX("CropO's daily tasks are ready",
                style: TextStyle(fontSize: 14, color: AppColors.textLight, fontWeight: FontWeight.w600)),
            const SizedBox(height: 14),
            ...tasks.map((t) => Padding(
              padding: const EdgeInsets.only(bottom: 10),
              child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Container(width: 26, height: 26, margin: const EdgeInsets.only(top: 1),
                    decoration: BoxDecoration(
                        color: (t['color'] as Color).withOpacity(0.12), shape: BoxShape.circle),
                    child: Icon(t['icon'] as IconData, size: 14, color: t['color'] as Color)),
                const SizedBox(width: 10),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  TX(t['time'] as String,
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: t['color'] as Color)),
                  const SizedBox(height: 2),
                  TX(t['task'] as String,
                      style: const TextStyle(fontSize: 14, color: AppColors.textDark, height: 1.3)),
                ])),
              ]),
            )),
            const SizedBox(height: 4),
            GestureDetector(
              onTap: _dismiss,
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 10),
                decoration: BoxDecoration(
                    color: AppColors.primary.withOpacity(0.08), borderRadius: BorderRadius.circular(12)),
                child: const Center(child: TX('View full plan in Profile',
                    style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: AppColors.primary))),
              ),
            ),
          ]),
        ),
        // Small mascot GIF, background removed — peeks above the card so it
        // doesn't collide with the header row or the close button.
        Positioned(
          top: -92, right: -14,
          child: IgnorePointer(
            child: Image.asset(
              'assets/images/animals/male_chicken.gif',
              width: 192,
              errorBuilder: (_, __, ___) => const SizedBox.shrink(),
            ),
          ),
        ),
      ],
    );
  }
}

class _TodaysPlanSection extends StatefulWidget {
  final FieldModel? field;
  const _TodaysPlanSection({this.field});

  @override
  State<_TodaysPlanSection> createState() => _TodaysPlanSectionState();
}

class _TodaysPlanSectionState extends State<_TodaysPlanSection> {
  String get _todayKey {
    final n = DateTime.now();
    return '${n.year}-${n.month.toString().padLeft(2,'0')}-${n.day.toString().padLeft(2,'0')}';
  }

  bool _isDone(String task) => completedRoutineTasks.contains('$_todayKey|$task');

  void _toggleTask(String task) {
    final key = '$_todayKey|$task';
    setState(() {
      if (completedRoutineTasks.contains(key)) {
        completedRoutineTasks.remove(key);
      } else {
        completedRoutineTasks.add(key);
        DiaryService.log(
          category: DiaryCategory.routine,
          title: 'Routine task completed',
          detail: task,
        );
      }
    });
  }

  TodaysPlanResult? _result;
  bool _loading = true;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _TodaysPlanSection oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.field?.plotNameForAnalysis != widget.field?.plotNameForAnalysis) {
      _load();
    }
  }

  Future<void> _load({bool forceRefresh = false}) async {
    final field = widget.field;
    if (field == null) {
      if (mounted) setState(() { _loading = false; _result = null; _error = null; });
      return;
    }
    setState(() { _loading = true; _error = null; });
    try {
      final result = await TodaysPlanService.generate(field: field, forceRefresh: forceRefresh);
      if (mounted) setState(() { _result = result; _loading = false; });
    } catch (_) {
      if (mounted) setState(() { _error = "Couldn't build today's plan — check your connection."; _loading = false; });
    }
  }

  Color _categoryColor(String cat) {
    switch (cat) {
      case 'Irrigation':   return const Color(0xFF0288D1);
      case 'Nutrition':    return const Color(0xFF2E7D32);
      case 'Pest Control': return const Color(0xFFD32F2F);
      case 'Analytics':    return const Color(0xFF6A1B9A);
      case 'Record':       return const Color(0xFF00838F);
      case 'Monitoring':
      default:             return const Color(0xFFF57C00);
    }
  }

  // Live, field-specific tasks — built from real-time soil/water/pest/NPK/
  // weather data and worded by Gemini (see TodaysPlanService), converted to
  // the Map shape _taskTile() already renders.
  List<Map<String, dynamic>> _tasksFromResult() {
    final result = _result;
    if (result == null) return [];
    return result.tasks.map((t) => {
      'icon': t.emoji,
      'time': t.time,
      'task': t.task,
      'cat': t.category,
      'color': _categoryColor(t.category),
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    // Import applied recs from insights screen global store
    final applied = appliedRecommendations;
    final tasks   = _tasksFromResult();
    final hasApplied = applied.isNotEmpty;

    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // Section header
        Row(children: [
          Container(
            width: 28, height: 28,
            decoration: const BoxDecoration(
              color: Color(0xFF1B5E20),
              shape: BoxShape.circle,
            ),
            child: const Center(child: TX('📋', style: TextStyle(fontSize: 14))),
          ),
          const SizedBox(width: 8),
          const TX("TODAY'S PLAN", style: TextStyle(
              fontSize: 12, fontWeight: FontWeight.w900,
              color: AppColors.textLight, letterSpacing: 1.5)),
          const Spacer(),
          GestureDetector(
            onTap: _loading ? null : () => _load(forceRefresh: true),
            child: Container(
              width: 26, height: 26,
              margin: const EdgeInsets.only(right: 6),
              decoration: BoxDecoration(
                color: const Color(0xFF2E7D32).withOpacity(0.08),
                shape: BoxShape.circle,
              ),
              child: _loading
                  ? const Padding(
                      padding: EdgeInsets.all(6),
                      child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF2E7D32)))
                  : const Icon(Icons.refresh_rounded, size: 16, color: Color(0xFF2E7D32)),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: const Color(0xFF2E7D32).withOpacity(0.1),
              borderRadius: BorderRadius.circular(8),
            ),
            child: TX(
              _loading ? '...' : '${applied.length + tasks.length} tasks',
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700,
                  color: Color(0xFF2E7D32)),
            ),
          ),
        ]),
        if (!_loading && _result != null) ...[
          const SizedBox(height: 6),
          Row(children: [
            Icon(_result!.aiGenerated ? Icons.auto_awesome : Icons.insights_rounded,
                size: 12, color: Colors.grey.shade500),
            const SizedBox(width: 5),
            TX(
              _result!.aiGenerated
                  ? 'Personalized from your field\'s live data'
                  : 'Built from live field data',
              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w600, color: Colors.grey.shade500),
            ),
          ]),
        ],
        const SizedBox(height: 10),

        if (_loading)
          Container(
            padding: const EdgeInsets.symmetric(vertical: 28),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: const Color(0xFF2E7D32).withOpacity(0.15)),
            ),
            child: const Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
              CircularProgressIndicator(color: Color(0xFF2E7D32), strokeWidth: 2.4),
              SizedBox(height: 12),
              TX('Reading soil, water, pest & weather data…',
                  style: TextStyle(fontSize: 13, color: AppColors.textLight, fontWeight: FontWeight.w600)),
            ])),
          )
        else if (_error != null)
          Container(
            padding: const EdgeInsets.all(20),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(color: const Color(0xFF2E7D32).withOpacity(0.15)),
            ),
            child: Column(children: [
              TX(_error!, textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 13, color: AppColors.textLight, fontWeight: FontWeight.w600)),
              const SizedBox(height: 10),
              TextButton(onPressed: () => _load(forceRefresh: true), child: const TX('Try again')),
            ]),
          )
        else
          Container(
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            border: Border.all(color: const Color(0xFF2E7D32).withOpacity(0.15)),
            boxShadow: [BoxShadow(
                color: Colors.black.withOpacity(0.04),
                blurRadius: 10, offset: const Offset(0, 3))],
          ),
          child: Column(children: [

            // ── Applied recommendations ────────────────────────────
            if (hasApplied) ...[
              const Padding(
                padding: EdgeInsets.fromLTRB(14, 12, 14, 4),
                child: Row(children: [
                  Icon(Icons.check_circle_rounded,
                      color: Color(0xFF2E7D32), size: 14),
                  SizedBox(width: 6),
                  TX('Applied Recommendations',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800,
                          color: Color(0xFF2E7D32))),
                ]),
              ),
              ...applied.entries.map((e) => _appliedTile(e.key, e.value)),
              const Divider(height: 1, thickness: 0.5,
                  indent: 14, endIndent: 14,
                  color: Color(0xFFE0E0E0)),
            ],

            // ── AI generated daily tasks ───────────────────────────
            const Padding(
              padding: EdgeInsets.fromLTRB(14, 10, 14, 4),
              child: Row(children: [
                Icon(Icons.auto_awesome, color: Color(0xFF1565C0), size: 12),
                SizedBox(width: 6),
                TX("CropO's Daily Tasks",
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800,
                        color: Color(0xFF1565C0))),
              ]),
            ),
            ...tasks.asMap().entries.map((e) => _taskTile(
                e.value, e.key == tasks.length - 1)),
          ]),
        ),
      ]),
    );
  }

  Widget _appliedTile(String title, String time) => Padding(
    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
    child: Row(children: [
      Container(
        width: 7, height: 7,
        decoration: const BoxDecoration(
          color: Color(0xFF2E7D32), shape: BoxShape.circle),
      ),
      const SizedBox(width: 10),
      Expanded(child: TX(title, style: const TextStyle(
          fontSize: 14, fontWeight: FontWeight.w700,
          color: AppColors.textDark,
          decoration: TextDecoration.lineThrough,
          decorationColor: Color(0xFF2E7D32)))),
      TX(time, style: const TextStyle(
          fontSize: 12, color: AppColors.textLight,
          fontWeight: FontWeight.w600)),
    ]),
  );

  Widget _taskTile(Map<String, dynamic> t, bool isLast) {
    final task = t['task'] as String;
    final done = _isDone(task);
    return GestureDetector(
      onTap: () => _toggleTask(task),
      behavior: HitTestBehavior.opaque,
      child: Padding(
        padding: EdgeInsets.fromLTRB(14, 7, 14, isLast ? 12 : 0),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Column(children: [
            Container(
              width: 28, height: 28,
              decoration: BoxDecoration(
                  color: done ? const Color(0xFF2E7D32).withOpacity(0.12)
                      : (t['color'] as Color).withOpacity(0.10),
                  shape: BoxShape.circle),
              child: Center(child: done
                  ? const Icon(Icons.check_rounded, size: 15, color: Color(0xFF2E7D32))
                  : TX(t['icon'] as String, style: const TextStyle(fontSize: 14))),
            ),
            if (!isLast)
              Container(width: 1.5, height: 20,
                  color: const Color(0xFFE0E0E0)),
          ]),
          const SizedBox(width: 10),
          Expanded(child: Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                TX(t['time'] as String, style: TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w800,
                    color: t['color'] as Color)),
                const SizedBox(width: 6),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                  decoration: BoxDecoration(
                    color: (t['color'] as Color).withOpacity(0.08),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: TX(t['cat'] as String, style: TextStyle(
                      fontSize: 11, fontWeight: FontWeight.w800,
                      color: t['color'] as Color, letterSpacing: 0.4)),
                ),
              ]),
              const SizedBox(height: 2),
              TX(task, style: TextStyle(
                  fontSize: 13, color: done ? AppColors.textLight : AppColors.textMedium,
                  fontWeight: FontWeight.w500, height: 1.35,
                  decoration: done ? TextDecoration.lineThrough : null,
                  decorationColor: const Color(0xFF2E7D32))),
            ]),
          )),
        ]),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  STREAK CARD — shown inside _ProfilePanel
// ═══════════════════════════════════════════════════════════════════════════

class _CarbonCreditPopup extends StatelessWidget {
  final FieldModel field;
  final VoidCallback onDismiss;
  const _CarbonCreditPopup({required this.field, required this.onDismiss});

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Colors.transparent,
      child: GestureDetector(
        onTap: () {
          onDismiss();
          Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => CarbonCreditScreen(field: field)));
        },
        child: Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            gradient: const LinearGradient(colors: [AppColors.primary, Color(0xFF1B5E20)],
                begin: Alignment.topLeft, end: Alignment.bottomRight),
            borderRadius: BorderRadius.circular(16),
            boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.18), blurRadius: 10, offset: const Offset(0, 4))],
          ),
          child: Row(children: [
            Container(width: 36, height: 36,
              decoration: BoxDecoration(color: Colors.white.withOpacity(0.18), borderRadius: BorderRadius.circular(10)),
              alignment: Alignment.center,
              child: const TX('🌾', style: TextStyle(fontSize: 17))),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                TX('Earn carbon credits from this rice field',
                    style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: Colors.white)),
                TX('Cut water use & methane — tap to estimate your reward',
                    style: TextStyle(fontSize: 12, color: Colors.white70)),
              ]),
            ),
            GestureDetector(
              onTap: onDismiss,
              child: const Padding(
                padding: EdgeInsets.all(4),
                child: Icon(Icons.close_rounded, color: Colors.white70, size: 18),
              ),
            ),
          ]),
        ),
      ),
    );
  }
}

class _SubscriptionSummaryCard extends StatelessWidget {
  @override
  Widget build(BuildContext context) {
    final plan = SubscriptionService.cachedPlan;
    final days = plan?.daysRemaining;

    return GestureDetector(
      onTap: () => Navigator.of(context).push(MaterialPageRoute(
          builder: (_) => const OffersScreen())),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: (plan == null || plan.isFree) ? Colors.white : null,
          gradient: (plan != null && !plan.isFree)
              ? LinearGradient(colors: plan.code == 'premium'
                      ? [const Color(0xFFB8860B), const Color(0xFF7A5A00)]
                      : [AppColors.primary, const Color(0xFF1B5E20)],
                  begin: Alignment.topLeft, end: Alignment.bottomRight)
              : null,
          borderRadius: BorderRadius.circular(16),
          border: (plan == null || plan.isFree) ? Border.all(color: AppColors.borderLight) : null,
        ),
        child: Row(children: [
          TX(plan == null || plan.isFree ? '🌱' : plan.code == 'premium' ? '👑' : '⭐',
              style: const TextStyle(fontSize: 20)),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              TX(
                plan == null || plan.isFree ? 'Cropo Free' : plan.name,
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800,
                    color: (plan == null || plan.isFree) ? AppColors.textDark : Colors.white),
              ),
              TX(
                plan == null || plan.isFree
                    ? 'Explore plans to unlock more tools'
                    : (days != null ? '$days ${days == 1 ? 'day' : 'days'} remaining' : 'Active'),
                style: TextStyle(fontSize: 12.5,
                    color: (plan == null || plan.isFree) ? AppColors.textLight : Colors.white70),
              ),
            ]),
          ),
          Icon(Icons.chevron_right_rounded,
              color: (plan == null || plan.isFree) ? AppColors.textLight : Colors.white70),
        ]),
      ),
    );
  }
}

class _CarbonCreditRewardCard extends StatefulWidget {
  final FieldModel? field;
  const _CarbonCreditRewardCard({required this.field});

  @override
  State<_CarbonCreditRewardCard> createState() => _CarbonCreditRewardCardState();
}

class _CarbonCreditRewardCardState extends State<_CarbonCreditRewardCard> {
  CarbonCreditEstimate? _saved;
  bool _loaded = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant _CarbonCreditRewardCard old) {
    super.didUpdateWidget(old);
    if (old.field?.id != widget.field?.id) _load();
  }

  Future<void> _load() async {
    final field = widget.field;
    if (field == null) {
      setState(() { _saved = null; _loaded = true; });
      return;
    }
    final result = await CarbonCreditService.loadResult(field.id);
    if (!mounted) return;
    setState(() { _saved = result; _loaded = true; });
  }

  Future<void> _open() async {
    final field = widget.field;
    if (field == null) return;
    await Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => CarbonCreditScreen(field: field)));
    _load(); // refresh in case a new estimate was just calculated
  }

  @override
  Widget build(BuildContext context) {
    if (widget.field == null || !_loaded) return const SizedBox.shrink();

    final saved = _saved;
    return GestureDetector(
      onTap: _open,
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: saved != null ? null : Colors.white,
          gradient: saved != null
              ? const LinearGradient(colors: [AppColors.primary, Color(0xFF1B5E20)],
                  begin: Alignment.topLeft, end: Alignment.bottomRight)
              : null,
          borderRadius: BorderRadius.circular(16),
          border: saved != null ? null : Border.all(color: AppColors.borderLight),
        ),
        child: Row(children: [
          Container(width: 38, height: 38,
            decoration: BoxDecoration(
                color: saved != null ? Colors.white.withOpacity(0.18) : AppColors.primary.withOpacity(0.10),
                borderRadius: BorderRadius.circular(10)),
            alignment: Alignment.center,
            child: const TX('🌾', style: TextStyle(fontSize: 18))),
          const SizedBox(width: 12),
          Expanded(
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              TX(
                saved != null
                    ? '₹${saved.farmerRevenueInr.toStringAsFixed(0)} estimated / season'
                    : 'Calculate your carbon credit reward',
                style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800,
                    color: saved != null ? Colors.white : AppColors.textDark),
              ),
              TX(
                saved != null
                    ? '${saved.tCO2eTotal.toStringAsFixed(2)} tCO₂e from cutting water & methane — tap to recalculate'
                    : 'Cut water use & methane, earn a revenue share',
                style: TextStyle(fontSize: 12.5,
                    color: saved != null ? Colors.white.withOpacity(0.85) : AppColors.textLight),
              ),
            ]),
          ),
          Icon(Icons.chevron_right_rounded,
              color: saved != null ? Colors.white.withOpacity(0.85) : AppColors.textLight),
        ]),
      ),
    );
  }
}

class _StreakCard extends StatefulWidget {
  final int streak;
  final int longestStreak;

  const _StreakCard({required this.streak, required this.longestStreak});

  @override
  State<_StreakCard> createState() => _StreakCardState();
}

class _StreakCardState extends State<_StreakCard>
    with SingleTickerProviderStateMixin {
  late AnimationController _flicker;
  late Animation<double> _glow;

  @override
  void initState() {
    super.initState();

    _flicker = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);
    _glow = Tween<double>(begin: 0.6, end: 1.0).animate(
      CurvedAnimation(parent: _flicker, curve: Curves.easeInOut),
    );
  }

  @override
  void dispose() {
    _flicker.dispose();
    super.dispose();
  }

  // Progress toward next milestone (0.0 – 1.0)
  double _progress(int streak) {
    final milestones = [1, 3, 7, 14, 30, 100, 365];
    for (final m in milestones) {
      if (streak < m) {
        final prev = milestones[milestones.indexOf(m) - 1 < 0
            ? 0
            : milestones.indexOf(m) - 1];
        return (streak - prev) / (m - prev).clamp(1, 999).toDouble();
      }
    }
    return 1.0;
  }

  int _nextMilestone(int streak) {
    for (final m in [1, 3, 7, 14, 30, 100, 365]) {
      if (streak < m) return m;
    }
    return streak + 1;
  }

  @override
  Widget build(BuildContext context) {
    final streak  = widget.streak;
    final emoji   = StreakService.streakEmoji(streak);
    final label   = StreakService.streakLabel(streak);

    // Colour theme: cold (grey) when no streak, warm (orange→red) as it grows
    final Color cardBg;
    final Color flameColor;
    final Color textColor;
    if (streak == 0) {
      cardBg     = const Color(0xFFF5F5F5);
      flameColor = Colors.grey.shade400;
      textColor  = Colors.grey.shade600;
    } else if (streak < 7) {
      cardBg     = const Color(0xFFFFF8E1);
      flameColor = const Color(0xFFFFA000);
      textColor  = const Color(0xFFE65100);
    } else if (streak < 30) {
      cardBg     = const Color(0xFFFFF3E0);
      flameColor = const Color(0xFFFF6D00);
      textColor  = const Color(0xFFBF360C);
    } else {
      cardBg     = const Color(0xFFFFEBEE);
      flameColor = const Color(0xFFD50000);
      textColor  = const Color(0xFFB71C1C);
    }

    return Container(
      margin: const EdgeInsets.fromLTRB(16, 0, 16, 12),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      decoration: BoxDecoration(
        color: cardBg,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: streak > 0 ? flameColor.withOpacity(0.35) : Colors.grey.shade200,
          width: 1.5,
        ),
      ),
      child: Row(
        children: [
          // Animated flame emoji
          AnimatedBuilder(
            animation: _glow,
            builder: (_, child) => Transform.scale(
              scale: streak > 0 ? (0.92 + 0.08 * _glow.value) : 1.0,
              child: child,
            ),
            child: TX(emoji, style: TextStyle(fontSize: streak > 0 ? 30 : 24)),
          ),
          const SizedBox(width: 12),
          Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              TX(
                '$streak',
                style: TextStyle(
                  fontSize: 26,
                  fontWeight: FontWeight.w900,
                  color: streak > 0 ? textColor : Colors.grey.shade400,
                  height: 1.0,
                ),
              ),
              Padding(
                padding: const EdgeInsets.only(bottom: 4, left: 4),
                child: TX(
                  streak == 1 ? 'day streak' : 'days streak',
                  style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: textColor.withOpacity(0.7),
                  ),
                ),
              ),
            ],
          ),
          const Spacer(),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
              color: streak > 0 ? flameColor.withOpacity(0.15) : Colors.grey.shade200,
              borderRadius: BorderRadius.circular(8),
            ),
            child: TX(
              label,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: streak > 0 ? flameColor : Colors.grey.shade500,
                letterSpacing: 0.4,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

// ── Milestone chip ─────────────────────────────────────────────────────────

class _MilestoneChip extends StatelessWidget {
  final int days;
  final bool achieved;
  final bool isCurrent;
  final Color flameColor;

  const _MilestoneChip({
    required this.days,
    required this.achieved,
    required this.isCurrent,
    required this.flameColor,
  });

  String _label(int d) {
    if (d >= 365) return '1yr';
    if (d >= 30)  return '${d}d';
    return '${d}d';
  }

  String _emoji(int d) {
    if (d >= 365) return '🏆';
    if (d >= 100) return '💎';
    if (d >= 30)  return '🌟';
    if (d >= 14)  return '🔥';
    if (d >= 7)   return '⚡';
    if (d >= 3)   return '🌿';
    return '🌱';
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(right: 8),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
      decoration: BoxDecoration(
        color: achieved
            ? flameColor.withOpacity(0.15)
            : isCurrent
                ? flameColor.withOpacity(0.06)
                : Colors.grey.shade100,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(
          color: achieved
              ? flameColor.withOpacity(0.5)
              : isCurrent
                  ? flameColor.withOpacity(0.3)
                  : Colors.grey.shade300,
          width: isCurrent ? 1.5 : 1.0,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          TX(_emoji(days), style: TextStyle(
            fontSize: 14,
            color: achieved ? null : const Color(0x88000000),
          )),
          const SizedBox(width: 4),
          TX(
            _label(days),
            style: TextStyle(
              fontSize: 13,
              fontWeight: FontWeight.w800,
              color: achieved
                  ? flameColor
                  : isCurrent
                      ? flameColor.withOpacity(0.7)
                      : Colors.grey.shade400,
            ),
          ),
          if (achieved) ...[
            const SizedBox(width: 3),
            Icon(Icons.check_circle_rounded,
                size: 11, color: flameColor),
          ],
        ],
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  STREAK TOAST — animated celebration shown on new-day open
// ═══════════════════════════════════════════════════════════════════════════

class _StreakToast extends StatefulWidget {
  final int streak;
  final VoidCallback onDismiss;

  const _StreakToast({required this.streak, required this.onDismiss});

  @override
  State<_StreakToast> createState() => _StreakToastState();
}

class _StreakToastState extends State<_StreakToast>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _scale;
  late Animation<double> _opacity;

  @override
  void initState() {
    super.initState();

    _ctrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 500));
    _scale = Tween<double>(begin: 0.7, end: 1.0).animate(
        CurvedAnimation(parent: _ctrl, curve: Curves.elasticOut));
    _opacity = Tween<double>(begin: 0.0, end: 1.0).animate(
        CurvedAnimation(parent: _ctrl, curve: const Interval(0, 0.4)));
    _ctrl.forward();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  String get _message {
    final s = widget.streak;
    if (s == 1)       return "First day! Let's build that streak 🌱";
    if (s < 7)        return '$s days in a row! Keep going! 💪';
    if (s == 7)       return "One full week! You're on fire! 🔥";
    if (s < 14)       return '$s days strong! Amazing dedication! ⚡';
    if (s == 14)      return "Two weeks! You're a true farmer! 🌾";
    if (s < 30)       return '$s day streak! Nothing stops you! 🌟';
    if (s == 30)      return 'One month streak! Legendary! 🏆';
    if (s < 100)      return '$s days! Your crops feel the love 💎';
    if (s == 100)     return '100 DAYS! Diamond farmer! 💎👑';
    if (s >= 365)     return "365 days! You're a Crop O Legend! 🏆";
    return '$s day streak! Incredible! 🔥';
  }

  @override
  Widget build(BuildContext context) {
    final emoji = StreakService.streakEmoji(widget.streak);
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (_, child) => Opacity(
        opacity: _opacity.value,
        child: Transform.scale(scale: _scale.value, child: child),
      ),
      child: GestureDetector(
        onTap: widget.onDismiss,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFFFF6D00), Color(0xFFFFA000)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(20),
            boxShadow: [
              BoxShadow(
                color: Colors.orange.withOpacity(0.45),
                blurRadius: 18,
                offset: const Offset(0, 6),
              ),
            ],
          ),
          child: Row(
            children: [
              TX(emoji, style: const TextStyle(fontSize: 32)),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(children: [
                      const TX(
                        '🔥 STREAK',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w900,
                          fontSize: 13,
                          letterSpacing: 1.5,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 7, vertical: 2),
                        decoration: BoxDecoration(
                          color: Colors.white.withOpacity(0.25),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: TX(
                          '${widget.streak} ${widget.streak == 1 ? "DAY" : "DAYS"}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontWeight: FontWeight.w900,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ]),
                    const SizedBox(height: 3),
                    TX(
                      _message,
                      style: const TextStyle(
                        color: Colors.white,
                        fontWeight: FontWeight.w700,
                        fontSize: 14,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 8),
              const Icon(Icons.close, color: Colors.white70, size: 18),
            ],
          ),
        ),
      ),
    );
  }
}

// Top-left inset — sized to match the user’s red-mark reference on the dashboard.
class _MapInsetLayout {
  static const double left = 8;
  static const double mandiBarHeight = 52;
  static const double gapBelowMandi = 6;
  // Increased from 0.58 — this inset is what shows the actual Irrigation
  // (Water) and Pest Activity layers when a farm-status bubble is
  // tapped, and it was reading too small to see clearly.
  static const double widthFraction = 0.72;
  /// Red line on reference — trim ~bottom third of the inset (keep top ~65%).
  // Increased from 0.65, same reasoning as widthFraction above.
  static const double heightKeepFraction = 0.80;

  static double top(BuildContext context) =>
      MediaQuery.paddingOf(context).top + mandiBarHeight + gapBelowMandi;

  static double width(BuildContext context) {
    final sw = MediaQuery.sizeOf(context).width;
    // Raised the ceiling from 0.62 to 0.80 so widthFraction's increase
    // isn't just immediately clamped back down to the old size.
    return (sw * widthFraction).clamp(200.0, sw * 0.80);
  }

  static double height(BuildContext context) {
    final sh = MediaQuery.sizeOf(context).height;
    final t = top(context);
    final fullToMid = sh * 0.50 - t - 4;
    // Raised the ceiling from 0.30 to 0.40, same reasoning.
    return (fullToMid * heightKeepFraction).clamp(150.0, sh * 0.40);
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  _FloatingFieldPopup
//  Small vertical card that appears exactly at the tap point.
//  Shows live API values: Soil Moisture, Water Uptake, Growth, Pest, NPK.
//  Auto-dismisses after 7 s. Tap outside to close early.
// ═══════════════════════════════════════════════════════════════════════════

class _FloatingFieldPopup extends StatefulWidget {
  final Offset tapPos;
  final bool useInsetLayout;
  final Map<String, String>? values;
  final bool isLoading;
  final VoidCallback onDismiss;
  final VoidCallback onRetry;
  final void Function(ActivePanel) onNavigate;
  // Pixel-wise status from /pixel-status API
  final PixelStatusResult? pixelStatus;
  final bool pixelStatusLoading;
  final String? pixelStatusError;
  // Null when the tap didn't resolve to a real lat/lng (shouldn't normally
  // happen since this popup only opens from an in-polygon map tap, but
  // kept nullable defensively) — button is hidden rather than crashing.
  final VoidCallback? onAddMark;

  const _FloatingFieldPopup({
    super.key,
    required this.tapPos,
    this.useInsetLayout = false,
    required this.values,
    required this.isLoading,
    required this.onDismiss,
    required this.onRetry,
    required this.onNavigate,
    this.pixelStatus,
    this.pixelStatusLoading = false,
    this.pixelStatusError,
    this.onAddMark,
  });

  @override
  State<_FloatingFieldPopup> createState() => _FloatingFieldPopupState();
}

class _FloatingFieldPopupState extends State<_FloatingFieldPopup>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _scale;
  late Animation<double> _fade;

  static const double _cardW  = 190;
  static const double _cardH  = 285;
  static const double _margin = 12;

  double _panelWidth(BuildContext context) {
    if (!widget.useInsetLayout) return _cardW;
    return _MapInsetLayout.width(context);
  }

  double _panelHeight(BuildContext context) {
    if (!widget.useInsetLayout) return MediaQuery.sizeOf(context).height * 0.42;
    return _MapInsetLayout.height(context);
  }

  // Metric definitions: (emoji key, label, target panel)
  // All four values are now sourced from GET /pixel-status (per-tap-point).
  // N-P-K removed — pixel API returns NDVI/growth, not per-pixel NPK.
  static const _rows = [
    ('💧', 'Soil Moisture', ActivePanel.soilMoisture),
    ('🌊', 'Water Uptake',  ActivePanel.waterUptake),
    ('🌤️', 'ET',           ActivePanel.soilMoisture),
    ('🐛', 'Pest Risk',     ActivePanel.pestRisk),
    ('🌱', 'NDVI / Growth', ActivePanel.soil),
  ];

  @override
  void initState() {
    super.initState();

    _ctrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 240));
    _scale = Tween<double>(begin: 0.78, end: 1.0).animate(
        CurvedAnimation(parent: _ctrl, curve: Curves.easeOutBack));
    _fade  = Tween<double>(begin: 0.0,  end: 1.0).animate(
        CurvedAnimation(parent: _ctrl, curve: const Interval(0, 0.4)));
    _ctrl.forward();
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  double _safeClamp(double value, double min, double max) {
    if (min > max) return min;
    return value.clamp(min, max);
  }

  Offset _clampedPos(Size screen) {
    final tapDx = widget.tapPos.dx.isFinite ? widget.tapPos.dx : screen.width / 2;
    final tapDy = widget.tapPos.dy.isFinite ? widget.tapPos.dy : screen.height / 2;
    double left = tapDx - _cardW / 2;
    double top  = tapDy - _cardH - 14;
    if (top < _margin) top = tapDy + 16;
    left = _safeClamp(left, _margin, screen.width - _cardW - _margin);
    top = _safeClamp(top, _margin, screen.height - _cardH - _margin);
    return Offset(left, top);
  }

  // Colour-code value text based on content
  Color _valueColor(String emoji, String val) {
    if (val == '--') return Colors.grey.shade400;
    switch (emoji) {
      case '💧': // soil moisture: <40 bad, 40-80 ok, >80 high
        final n = double.tryParse(val.replaceAll('%', '').trim());
        if (n == null) return const Color(0xFF1A2E1B);
        if (n >= 60) return const Color(0xFF0288D1);  // good — blue
        if (n >= 30) return const Color(0xFF2E7D32);  // ok — green
        return const Color(0xFFE65100);               // low — orange
      case '🌊': // water: higher adequate = greener
        final n = double.tryParse(val.split('%').first.trim());
        if (n == null) return const Color(0xFF1A2E1B);
        if (n >= 60) return const Color(0xFF0288D1);
        if (n >= 30) return const Color(0xFF2E7D32);
        return const Color(0xFFE65100);
      case '🐛': // pest: HIGH=red MOD=amber LOW=green
        if (val.contains('HIGH')) return const Color(0xFFD32F2F);
        if (val.contains('MOD'))  return const Color(0xFFE65100);
        if (val.contains('LOW'))  return const Color(0xFF2E7D32);
        return const Color(0xFF1A2E1B);
      default:
        return const Color(0xFF1A2E1B);
    }
  }

  Widget _row(String emoji, String label, String? rawVal, ActivePanel panel,
      {bool loading = false}) {
    final val   = rawVal ?? '--';
    final color = _valueColor(emoji, val);
    return GestureDetector(
      onTap: () => widget.onNavigate(panel),
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 4.0),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.center,
          children: [
            Container(
              width: 26, height: 26,
              decoration: BoxDecoration(
                color: AppColors.greenLight,
                borderRadius: BorderRadius.circular(7),
              ),
              child: Center(
                child: TX(emoji, style: const TextStyle(fontSize: 14)),
              ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: TX(label,
                style: const TextStyle(
                  color: Color(0xFF555555),
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  letterSpacing: 0.1,
                ),
              ),
            ),
            const SizedBox(width: 4),
            if (loading)
              const SizedBox(width: 12, height: 12,
                child: CircularProgressIndicator(
                    strokeWidth: 1.8, color: AppColors.primary))
            else
              Flexible(
                child: TX(val,
                  textAlign: TextAlign.right,
                  style: TextStyle(
                    color: color,
                    fontSize: 13,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.2,
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            const SizedBox(width: 4),
            Icon(Icons.chevron_right_rounded,
                color: Colors.grey.shade300, size: 12),
          ],
        ),
      ),
    );
  }

  bool get _allMissing =>
      widget.pixelStatus == null && !widget.pixelStatusLoading &&
      (widget.values == null || widget.values!.values.every((v) => v == '--'));

  String _pixelStatusHeadline(PixelStatusResult ps) {
    final status = ps.status?.trim();
    if (status != null && status.isNotEmpty) {
      return status.toUpperCase();
    }
    final growth = ps.growthClass?.trim();
    if (growth != null && growth.isNotEmpty) return growth.toUpperCase();
    return 'Pixel data';
  }

  /// Returns the per-pixel value string for a given row emoji key.
  /// Pixel-status values take priority over field-wide background values.
  String? _pixelValueFor(String emoji) {
    final ps = widget.pixelStatus;
    if (ps == null) return widget.values?[emoji];
    switch (emoji) {
      case '💧': return ps.moistureLabel;
      case '🌊': return ps.waterLabel;
      case '🌤️': return '${ps.etLabel} mm';
      case '🐛': return ps.pestLabel;
      case '🌱': return ps.growthLabel;
      default:   return widget.values?[emoji];
    }
  }

  Widget _cardContent(BuildContext context) {
    final panelW = _panelWidth(context);
    final maxH = _panelHeight(context);
    return AnimatedBuilder(
            animation: _ctrl,
            builder: (_, child) => Opacity(
              opacity: _fade.value,
              child: Transform.scale(scale: _scale.value, child: child),
            ),
            child: GestureDetector(
              onTap: () {},
              child: ConstrainedBox(
                constraints: BoxConstraints(
                  maxWidth: panelW,
                  maxHeight: maxH,
                ),
                child: SingleChildScrollView(
                  child: Container(
                padding: const EdgeInsets.fromLTRB(12, 10, 12, 12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(
                    color: AppColors.primary.withOpacity(0.25),
                    width: 1.2,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: Colors.black.withOpacity(0.18),
                      blurRadius: 20,
                      offset: const Offset(0, 6),
                    ),
                    BoxShadow(
                      color: AppColors.primary.withOpacity(0.08),
                      blurRadius: 12,
                      spreadRadius: 1,
                    ),
                  ],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Header
                    Row(children: [
                      Container(
                        width: 20, height: 20,
                        decoration: BoxDecoration(
                          color: AppColors.primary.withOpacity(0.10),
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: const Center(child: TX('📊', style: TextStyle(fontSize: 13))),
                      ),
                      const SizedBox(width: 6),
                      Text(AppStrings.of(context).fieldStats,
                        style: const TextStyle(
                          color: Color(0xFF1A2E1B),
                          fontSize: 13,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.3,
                        ),
                      ),
                      const Spacer(),
                      GestureDetector(
                        onTap: widget.onDismiss,
                        child: Icon(Icons.close_rounded, color: Colors.grey.shade400, size: 14),
                      ),
                    ]),
                    const SizedBox(height: 6),
                    Divider(height: 1, color: Colors.grey.shade100),
                    const SizedBox(height: 6),

                    // ── Per-pixel rows — values from GET /pixel-status ──────
                    // Each tap fetches the exact pixel coordinate; values
                    // differ for every point tapped on the field.
                    for (final r in _rows)
                      _row(r.$1, r.$2,
                        widget.pixelStatusLoading ? null : _pixelValueFor(r.$1),
                        r.$3,
                        loading: widget.pixelStatusLoading,
                      ),
                    if (_allMissing)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: TX('Tap anywhere on your field',
                          style: TextStyle(fontSize: 11,
                              color: Colors.grey.shade500,
                              fontWeight: FontWeight.w500)),
                      ),

                    // ── Satellite image metadata footer ────────────────────
                    if (widget.pixelStatus != null) ...[
                      const SizedBox(height: 8),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF0F9FF),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFF0288D1).withOpacity(0.20)),
                        ),
                        child: Row(children: [
                          const TX('📍', style: TextStyle(fontSize: 12)),
                          const SizedBox(width: 4),
                          Expanded(child: TX(
                            _pixelStatusHeadline(widget.pixelStatus!),
                            style: const TextStyle(fontSize: 11,
                                fontWeight: FontWeight.w900,
                                color: Color(0xFF0288D1),
                                letterSpacing: 0.4),
                          )),
                          if (widget.pixelStatus!.pixelDate != null)
                            TX(widget.pixelStatus!.pixelDate!,
                              style: TextStyle(fontSize: 11,
                                  color: Colors.grey.shade500,
                                  fontWeight: FontWeight.w600)),
                        ]),
                      ),
                    ] else if (widget.pixelStatusError != null) ...[
                      const SizedBox(height: 8),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFF3E0),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFFE65100).withOpacity(0.25)),
                        ),
                        child: TX(
                          widget.pixelStatusError!,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            fontSize: 11,
                            color: Color(0xFFE65100),
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ] else if (widget.pixelStatusLoading) ...[
                      const SizedBox(height: 8),
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
                        decoration: BoxDecoration(
                          color: const Color(0xFFF0F9FF),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: const Color(0xFF0288D1).withOpacity(0.20)),
                        ),
                        child: const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                          SizedBox(width: 10, height: 10,
                            child: CircularProgressIndicator(strokeWidth: 1.5, color: Color(0xFF0288D1))),
                          SizedBox(width: 8),
                          TX('Reading pixel…',
                            style: TextStyle(fontSize: 11,
                                color: Color(0xFF0288D1),
                                fontWeight: FontWeight.w700)),
                        ]),
                      ),
                    ],
                    // ── Add a Mark — well/pump/tree/problem spot, etc. ────
                    if (widget.onAddMark != null) ...[
                      const SizedBox(height: 8),
                      GestureDetector(
                        onTap: widget.onAddMark,
                        child: Container(
                          width: double.infinity,
                          padding: const EdgeInsets.symmetric(vertical: 8),
                          decoration: BoxDecoration(
                            color: const Color(0xFF2E7D32).withOpacity(0.08),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: const Color(0xFF2E7D32).withOpacity(0.3)),
                          ),
                          child: const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                            Icon(Icons.add_location_alt_rounded, size: 14, color: Color(0xFF2E7D32)),
                            SizedBox(width: 6),
                            TX('Add a Mark', style: TextStyle(
                                fontSize: 12, fontWeight: FontWeight.w800, color: Color(0xFF2E7D32))),
                          ]),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
                ),
              ),
            ),
          );
  }

  @override
  Widget build(BuildContext context) {
    final panelW = _panelWidth(context);

    if (widget.useInsetLayout) {
      return Material(
        color: Colors.transparent,
        child: SizedBox.expand(
          child: _cardContent(context),
        ),
      );
    }

    final screen = MediaQuery.of(context).size;
    final pos    = _clampedPos(screen);

    return Stack(
      children: [
        Positioned.fill(
          child: GestureDetector(
            behavior: HitTestBehavior.translucent,
            onTap: widget.onDismiss,
          ),
        ),
        Positioned(
          left: pos.dx,
          top:  pos.dy,
          width: panelW,
          child: _cardContent(context),
        ),
      ],
    );
  }

  Widget _pixelRow(String emoji, String label, String val) => Padding(
    padding: const EdgeInsets.only(bottom: 2.5),
    child: Row(children: [
      TX(emoji, style: const TextStyle(fontSize: 12)),
      const SizedBox(width: 4),
      TX(label, style: TextStyle(fontSize: 11, fontWeight: FontWeight.w600, color: Colors.grey.shade600)),
      const Spacer(),
      Flexible(child: TX(val,
        textAlign: TextAlign.right,
        style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800, color: Color(0xFF1A2E1B)),
        maxLines: 1, overflow: TextOverflow.ellipsis)),
    ]),
  );
}


// ═══════════════════════════════════════════════════════════════════════════
//  MAP LAYERS BUTTON
//  Single button above the nav arrow. Tap to expand 3 map options:
//    • Satellite  — Google high-res satellite (best for farming, field detail)
//    • Terrain    — Google Terrain (elevation, contours, great for slope view)
//    • Street     — OpenStreetMap standard (road labels, offline-friendly)
//
//  Best free tile options used:
//    Satellite : Google Maps lyrs=s  — clearest imagery, no key needed
//    Terrain   : Google Maps lyrs=p  — physical terrain with labels
//    Street    : OpenStreetMap.org   — open-source, always free, great detail
// ═══════════════════════════════════════════════════════════════════════════
class _MapLayersButton extends StatefulWidget {
  final String current;
  final ValueChanged<String> onChanged;

  const _MapLayersButton({required this.current, required this.onChanged});

  @override
  State<_MapLayersButton> createState() => _MapLayersButtonState();
}

class _MapLayersButtonState extends State<_MapLayersButton>
    with SingleTickerProviderStateMixin {
  bool _expanded = false;
  late final AnimationController _ctrl;
  late final Animation<double> _fade;
  late final Animation<Offset> _slide;

  static const _options = [
    ('satellite', '🛰️', 'Satellite', 'Google high-res imagery'),
    ('esri',      '🌍', 'ESRI',      'World imagery, sharp tiles'),
    ('terrain',   '🏔️', 'Terrain',   'Elevation & contour lines'),
  ];

  @override
  void initState() {
    super.initState();

    _ctrl = AnimationController(vsync: this,
        duration: const Duration(milliseconds: 220));
    _fade  = CurvedAnimation(parent: _ctrl, curve: Curves.easeOut);
    _slide = Tween<Offset>(begin: const Offset(-0.3, 0), end: Offset.zero)
        .animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeOut));
  }

  @override
  void dispose() { _ctrl.dispose(); super.dispose(); }

  void _toggle() {
    setState(() => _expanded = !_expanded);
    _expanded ? _ctrl.forward() : _ctrl.reverse();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        // ── Expanded options (slide in from left) ──────────────────
        if (_expanded)
          FadeTransition(
            opacity: _fade,
            child: SlideTransition(
              position: _slide,
              child: Container(
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.all(6),
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.72),
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.white.withOpacity(0.12)),
                  boxShadow: [BoxShadow(
                    color: Colors.black.withOpacity(0.30),
                    blurRadius: 16, offset: const Offset(0, 4),
                  )],
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    // Header label
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                      child: TX('MAP TYPE',
                          style: TextStyle(
                            fontSize: 11,
                            fontWeight: FontWeight.w900,
                            color: Colors.white.withOpacity(0.45),
                            letterSpacing: 1.5,
                          )),
                    ),
                    const SizedBox(height: 4),
                    ..._options.map((opt) {
                      final (type, emoji, label, desc) = opt;
                      final active = widget.current == type;
                      return GestureDetector(
                        onTap: () {
                          widget.onChanged(type);
                          _toggle(); // close after selection
                        },
                        child: AnimatedContainer(
                          duration: const Duration(milliseconds: 180),
                          margin: const EdgeInsets.only(bottom: 3),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 10, vertical: 7),
                          decoration: BoxDecoration(
                            color: active
                                ? AppColors.primary.withOpacity(0.88)
                                : Colors.white.withOpacity(0.06),
                            borderRadius: BorderRadius.circular(11),
                            border: Border.all(
                              color: active
                                  ? AppColors.primary
                                  : Colors.white.withOpacity(0.08),
                              width: active ? 1.5 : 1,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              TX(emoji,
                                  style: const TextStyle(fontSize: 18)),
                              const SizedBox(width: 8),
                              Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  TX(label,
                                      style: TextStyle(
                                        fontSize: 14,
                                        fontWeight: FontWeight.w800,
                                        color: active
                                            ? Colors.white
                                            : Colors.white70,
                                      )),
                                  TX(desc,
                                      style: TextStyle(
                                        fontSize: 12,
                                        color: active
                                            ? Colors.white70
                                            : Colors.white38,
                                      )),
                                ],
                              ),
                              if (active) ...[
                                const SizedBox(width: 8),
                                const Icon(Icons.check_circle_rounded,
                                    color: Colors.white, size: 14),
                              ],
                            ],
                          ),
                        ),
                      );
                    }),
                  ],
                ),
              ),
            ),
          ),

        // ── Single trigger button ───────────────────────────────────
        GestureDetector(
          onTap: _toggle,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(14),
            child: BackdropFilter(
              filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 200),
                width: 52, height: 52,
                decoration: BoxDecoration(
                  color: _expanded
                      ? AppColors.primary.withOpacity(0.85)
                      : Colors.black.withOpacity(0.45),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: _expanded
                        ? AppColors.primary
                        : Colors.white.withOpacity(0.15),
                    width: 1.5,
                  ),
                  boxShadow: _expanded ? [
                    BoxShadow(color: AppColors.primary.withOpacity(0.40),
                        blurRadius: 12, offset: const Offset(0, 4)),
                  ] : [],
                ),
                child: Column(
                  mainAxisAlignment: MainAxisAlignment.center,
                  children: [
                    Icon(
                      _expanded ? Icons.close_rounded : Icons.layers_rounded,
                      color: Colors.white,
                      size: 22,
                    ),
                    const SizedBox(height: 2),
                    TX(
                      _expanded ? 'CLOSE' : 'LAYERS',
                      style: const TextStyle(
                        fontSize: 11,
                        fontWeight: FontWeight.w900,
                        color: Colors.white,
                        letterSpacing: 0.8,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}




// ═══════════════════════════════════════════════════════════════════════════
//  _SyncedMiniMap
//  Compact FlutterMap pinned top-left that shows when a farm-status layer
//  is active. Stays perfectly in sync with the main map because its
//  MapController is driven by the main map's mapEventStream (every event,
//  not just gesture-end — so zoom/pan are reflected instantly).
//  Uses only PolygonLayer (no TileLayer) for the layer overlay so it never
//  needs to reload tiles when the main map is zoomed in or out.
// ═══════════════════════════════════════════════════════════════════════════
// ── Dismissable bubble wrapper ─────────────────────────────────────────────
// Owns dismissed state. When user taps ×, sets dismissed=true AND calls
// onDismissed() on the parent — clearing _bubbleConfig permanently.
class _DismissableBubble extends StatefulWidget {
  final FarmBubbleConfig config;
  final VoidCallback onDismissed;
  const _DismissableBubble({required this.config, required this.onDismissed});
  @override
  State<_DismissableBubble> createState() => _DismissableBubbleState();
}

class _DismissableBubbleState extends State<_DismissableBubble> {
  bool _dismissed = false;

  void _close() {
    if (_dismissed) return;
    setState(() => _dismissed = true);
    widget.onDismissed();            // clears _bubbleConfig in dashboard
    widget.config.onDismiss?.call(); // any extra callback in config
  }

  @override
  Widget build(BuildContext context) {
    if (_dismissed) return const SizedBox.shrink();
    return FarmBubblePopup(
      config: widget.config.copyWith(onDismiss: _close),
    );
  }
}

class _SyncedMiniMap extends StatelessWidget {
  final List<List<double>> polygon;
  final Color              layerColor;
  final Color              borderColor;
  final String?            tileUrl;      // GEE tile URL — real satellite analysis
  final VoidCallback       onRecenter;
  final VoidCallback       onClose;

  const _SyncedMiniMap({
    super.key,
    required this.polygon,
    required this.layerColor,
    required this.borderColor,
    this.tileUrl,
    required this.onRecenter,
    required this.onClose,
  });

  @override
  Widget build(BuildContext context) {
    if (polygon.length < 3) return const SizedBox.shrink();

    final pts  = polygon.map((p) => LatLng(p[0], p[1])).toList();
    final lats = polygon.map((p) => p[0]).toList();
    final lngs = polygon.map((p) => p[1]).toList();
    final center = LatLng(
      (lats.reduce((a, b) => a + b)) / lats.length,
      (lngs.reduce((a, b) => a + b)) / lngs.length,
    );

    final panelW = _MapInsetLayout.width(context);
    final btnSize = (panelW * 0.13).clamp(30.0, 40.0);

    return RepaintBoundary(
      child: SizedBox.expand(
        child: Stack(
          clipBehavior: Clip.hardEdge,
          children: [
            Positioned.fill(
              child: AbsorbPointer(
                child: Container(
                  decoration: BoxDecoration(
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                      color: borderColor.withOpacity(0.75),
                      width: 2,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: Colors.black.withOpacity(0.35),
                        blurRadius: 8,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(10),
                    child: FlutterMap(
                      options: MapOptions(
                        initialCenter: center,
                        initialZoom: 15.0,
                        initialCameraFit: CameraFit.bounds(
                          bounds: LatLngBounds.fromPoints(pts),
                          padding: EdgeInsets.zero,
                        ),
                        interactionOptions: const InteractionOptions(
                          flags: InteractiveFlag.none,
                        ),
                        backgroundColor: const Color(0xFF1A2E1A),
                      ),
                      children: [
                        TileLayer(
                          urlTemplate:
                              'http://mt1.google.com/vt/lyrs=s&x={x}&y={y}&z={z}',
                          tileProvider: cropoMapTileProvider(),
                          userAgentPackageName: 'com.example.cropo',
                          maxZoom: 22,
                          panBuffer: 0,
                        ),
                        // ── Real GEE analysis layer — same tiles as main map ──
                        if (tileUrl != null && tileUrl!.isNotEmpty)
                          Opacity(
                            opacity: 0.75,
                            child: TileLayer(
                              urlTemplate: tileUrl,
                              tileProvider: cropoMapTileProvider(),
                              userAgentPackageName: 'com.example.cropo',
                              maxZoom: 22,
                              panBuffer: 0,
                            ),
                          ),
                        // Field boundary outline
                        PolygonLayer(polygons: [
                          Polygon(
                            points: pts,
                            color: Colors.transparent,
                            borderColor: borderColor.withOpacity(0.90),
                            borderStrokeWidth: 2.0,
                            isFilled: false,
                          ),
                        ]),
                      ],
                    ),
                  ),
                ),
              ),
            ),
            Positioned(
              top: 8,
              left: 8,
              child: _MiniMapIconBtn(
                icon: Icons.my_location_rounded,
                color: const Color(0xFF81D4FA),
                onTap: onRecenter,
                size: btnSize,
              ),
            ),
            Positioned(
              top: 8,
              right: 8,
              child: _MiniMapIconBtn(
                icon: Icons.close_rounded,
                color: Colors.white70,
                onTap: onClose,
                size: btnSize,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _MiniMapIconBtn extends StatelessWidget {
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  final double size;

  const _MiniMapIconBtn({
    required this.icon,
    required this.color,
    required this.onTap,
    this.size = 22,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: Container(
        width: size,
        height: size,
        decoration: BoxDecoration(
          color: Colors.black.withOpacity(0.78),
          shape: BoxShape.circle,
          boxShadow: const [
            BoxShadow(
              color: Colors.black38,
              blurRadius: 6,
              offset: Offset(0, 2),
            ),
          ],
        ),
        child: Icon(icon, size: size * 0.64, color: color),
      ),
    );
  }
}

//  _AlertPin  —  pulsing map pin shown at plant-level alert location
// ═══════════════════════════════════════════════════════════════════════════
class _AlertPin extends StatefulWidget {
  final String       type;
  final VoidCallback onDismiss;
  const _AlertPin({required this.type, required this.onDismiss});
  @override State<_AlertPin> createState() => _AlertPinState();
}

class _AlertPinState extends State<_AlertPin>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double>   _bounce;

  // Type/emoji no longer drive the pin's look — this is now a single,
  // deliberately plain dark-red downward arrow marking the exact spot,
  // not a colored/type-specific badge. widget.type is unused now but
  // kept on the constructor since dashboard_screen.dart already passes
  // it — removing the parameter isn't necessary for this change.
  static const _color = Color(0xFFB71C1C); // dark red

  @override
  void initState() {
    super.initState();

    _ctrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 750))
      ..repeat(reverse: true);
    _bounce = Tween<double>(begin: 0.0, end: -6.0).animate(
        CurvedAnimation(parent: _ctrl, curve: Curves.easeInOut));
  }

  @override
  void dispose() { _ctrl.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: widget.onDismiss,
      child: AnimatedBuilder(
        animation: _bounce,
        builder: (_, __) => Transform.translate(
          offset: Offset(0, _bounce.value),
          child: const CustomPaint(
            size: Size(36, 48),
            painter: _DownArrowPainter(color: _color),
          ),
        ),
      ),
    );
  }
}

/// A single large, plain downward-pointing arrow — deliberately simple
/// (no emoji, no type-coloring) so it reads unambiguously as "the exact
/// spot is right at this tip," bouncing gently for attention.
class _DownArrowPainter extends CustomPainter {
  final Color color;
  const _DownArrowPainter({required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final fill = Paint()
      ..color = color
      ..style = PaintingStyle.fill;
    final shadow = Paint()
      ..color = Colors.black.withOpacity(0.35)
      ..style = PaintingStyle.fill
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 4);

    // Shaft (top rectangle) + arrowhead (bottom triangle), classic
    // downward-arrow silhouette, sized to read clearly at map scale.
    final shaftWidth = w * 0.30;
    final shaftHeight = h * 0.55;
    final headWidth = w * 0.78;
    final headHeight = h * 0.45;

    ui.Path arrowPath(double dx, double dy) {
      final cx = w / 2 + dx;
      return ui.Path()
        ..moveTo(cx - shaftWidth / 2, dy)
        ..lineTo(cx + shaftWidth / 2, dy)
        ..lineTo(cx + shaftWidth / 2, dy + shaftHeight)
        ..lineTo(cx + headWidth / 2, dy + shaftHeight)
        ..lineTo(cx, dy + shaftHeight + headHeight)
        ..lineTo(cx - headWidth / 2, dy + shaftHeight)
        ..lineTo(cx - shaftWidth / 2, dy + shaftHeight)
        ..close();
    }

    // Soft drop shadow, offset slightly, then the solid arrow on top.
    canvas.drawPath(arrowPath(1.5, 3), shadow);
    canvas.drawPath(arrowPath(0, 0), fill);
    canvas.drawPath(arrowPath(0, 0), Paint()
      ..color = Colors.white.withOpacity(0.6)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5);
  }

  @override
  bool shouldRepaint(_DownArrowPainter old) => old.color != color;
}

// ═══════════════════════════════════════════════════════════════════════════
//  _ExpandableFab — single FAB that expands upward to show:
//    1. LAYERS  2. WIND toggle  3. Location/Field toggle
// ═══════════════════════════════════════════════════════════════════════════
class _ExpandableFab extends StatefulWidget {
  final bool          windEnabled;
  final bool          showingUserLoc;
  final String?       distance;
  final double        deviceHeading;
  final String        mapType;
  final VoidCallback  onWindToggle;
  final VoidCallback  onLocationToggle;
  final ValueChanged<String> onMapTypeChanged;

  const _ExpandableFab({
    required this.windEnabled,
    required this.showingUserLoc,
    required this.distance,
    required this.deviceHeading,
    required this.mapType,
    required this.onWindToggle,
    required this.onLocationToggle,
    required this.onMapTypeChanged,
  });

  @override
  State<_ExpandableFab> createState() => _ExpandableFabState();
}

class _ExpandableFabState extends State<_ExpandableFab>
    with SingleTickerProviderStateMixin {
  bool _open = false;
  late final AnimationController _ctrl;
  late final Animation<double> _scale;
  late final Animation<double> _fade;

  @override
  void initState() {
    super.initState();

    _ctrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 280));
    _scale = CurvedAnimation(parent: _ctrl, curve: Curves.easeOutBack);
    _fade  = CurvedAnimation(parent: _ctrl, curve: Curves.easeOut);
  }

  @override
  void dispose() { _ctrl.dispose(); super.dispose(); }

  void _toggle() {
    setState(() => _open = !_open);
    _open ? _ctrl.forward() : _ctrl.reverse();
  }

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        // ── Expanded items (appear above main FAB) ─────────────────
        FadeTransition(
          opacity: _fade,
          child: ScaleTransition(
            scale: _scale,
            alignment: Alignment.bottomLeft,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // ── Wind toggle ─────────────────────────────────────
                _FabItem(
                  onTap: widget.onWindToggle,
                  bgColor: widget.windEnabled
                      ? const Color(0xFF0288D1).withOpacity(0.9)
                      : Colors.black.withOpacity(0.65),
                  glowColor: widget.windEnabled
                      ? const Color(0xFF0288D1)
                      : Colors.transparent,
                  border: Border.all(
                      color: widget.windEnabled
                          ? const Color(0xFF81D4FA)
                          : Colors.white24,
                      width: 1.5),
                  label: widget.windEnabled
                      ? (() {
                          final weather = context
                              .findAncestorStateOfType<_DashboardScreenState>()
                              ?._weather;
                          final speed = weather?.windSpeedMs.toStringAsFixed(1) ?? '--';
                          final deg = weather?.windDeg ?? 270.0;
                          const dirs = [
                            'N', 'NNE', 'NE', 'ENE', 'E', 'ESE', 'SE', 'SSE',
                            'S', 'SSW', 'SW', 'WSW', 'W', 'WNW', 'NW', 'NNW'
                          ];
                          // Meteorological wind direction is the direction the
                          // wind comes FROM. The arrow should point where it
                          // actually travels TO, i.e. 180° opposite.
                          final from = dirs[(deg / 22.5).round() % 16];
                          final to = dirs[((deg + 180) / 22.5).round() % 16];
                          return '$speed m/s  $from → $to';
                        })()
                      : 'WIND OFF',
                  labelColor: widget.windEnabled
                      ? Colors.white
                      : Colors.white54,
                  labelBg: Colors.black.withOpacity(0.6),
                  child: AnimatedRotation(
                    // windDeg is the direction the wind comes FROM; rotate the
                    // flow arrow by 180° so it points in the direction it blows.
                    turns: widget.windEnabled
                        ? (((context
                                    .findAncestorStateOfType<_DashboardScreenState>()
                                    ?._weather?.windDeg ?? 270) +
                                180) %
                            360) /
                        360
                        : 270 / 360,
                    duration: const Duration(milliseconds: 700),
                    curve: Curves.easeInOut,
                    child: Icon(Icons.navigation_rounded,
                        color: widget.windEnabled
                            ? Colors.white
                            : Colors.white38,
                        size: 22),
                  ),
                ),

                const SizedBox(height: 8),

                const SizedBox(height: 4),
              ],
            ),
          ),
        ),

        // ── Main FAB ───────────────────────────────────────────────
        GestureDetector(
          onTap: _toggle,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 250),
            width: 52, height: 52,
            decoration: BoxDecoration(
              color: _open
                  ? const Color(0xFF1B2E1B)
                  : Colors.black.withOpacity(0.75),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(
                  color: _open ? AppColors.primary : Colors.white24,
                  width: 1.5),
              boxShadow: [BoxShadow(
                  color: _open
                      ? AppColors.primary.withOpacity(0.35)
                      : Colors.black.withOpacity(0.3),
                  blurRadius: 12, offset: const Offset(0, 4))],
            ),
            child: AnimatedRotation(
              turns: 0,
              duration: const Duration(milliseconds: 280),
              child: AnimatedSwitcher(
                duration: const Duration(milliseconds: 220),
                transitionBuilder: (child, anim) =>
                    ScaleTransition(scale: anim, child: child),
                child: _open
                    ? const Icon(Icons.close_rounded,
                        key: ValueKey('exp_fab_close'),
                        color: Colors.white, size: 24)
                    : const Icon(Icons.menu_rounded,
                        key: ValueKey('exp_fab_menu'),
                        color: Colors.white, size: 24),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

// ── Reusable FAB item ────────────────────────────────────────────────────
class _FabItem extends StatelessWidget {
  final VoidCallback onTap;
  final Color bgColor;
  final Color glowColor;
  final BoxBorder? border;
  final Widget child;
  final String label;
  final Color labelColor;
  final Color? labelBg;

  const _FabItem({
    required this.onTap,
    required this.bgColor,
    required this.glowColor,
    required this.child,
    required this.label,
    required this.labelColor,
    this.border,
    this.labelBg,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 200),
          width: 52, height: 52,
          decoration: BoxDecoration(
            color: bgColor,
            borderRadius: BorderRadius.circular(16),
            border: border,
            boxShadow: glowColor != Colors.transparent ? [BoxShadow(
                color: glowColor.withOpacity(0.4),
                blurRadius: 12)] : [],
          ),
          child: Center(child: child),
        ),
        const SizedBox(width: 8),
        ConstrainedBox(
          constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width < 420 ? 190 : 240),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
              color: labelBg ?? Colors.white.withOpacity(0.92),
              borderRadius: BorderRadius.circular(10),
              boxShadow: [BoxShadow(
                  color: Colors.black.withOpacity(0.12), blurRadius: 4)],
            ),
            child: TX(label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w900,
                    color: labelColor, letterSpacing: 0.5)),
          ),
        ),
      ]),
    );
  }
}



/// Keeps farmer-placed pins visually tied to their geographic anchor while
/// zooming out.  FlutterMap positions the Marker itself from LatLng, and the
/// child is scaled around its bottom tip so that tip never shifts away from
/// that coordinate.
class _ZoomAwareFieldMarker extends StatelessWidget {
  final FieldMarker marker;
  final VoidCallback onTap;

  const _ZoomAwareFieldMarker({
    required this.marker,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final zoom = MapCamera.of(context).zoom;

    // Normal field view is around z18.5.  Over the next four zoom levels
    // the pin progressively shrinks: 100% -> 75% -> 50% -> 25% -> gone.
    // This prevents a large screen-sized pin from visually floating away
    // from its real-world point when the satellite map is zoomed out.
    const fullSizeZoom = 18.5;
    const hideZoom = 14.5;
    final scale = ((zoom - hideZoom) / (fullSizeZoom - hideZoom))
        .clamp(0.0, 1.0);

    if (scale <= 0.0) return const SizedBox.shrink();

    return Transform.scale(
      scale: scale,
      alignment: Alignment.bottomCenter,
      child: FieldMarkerPin(
        type: marker.type,
        onTap: onTap,
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  GEE tiles clipped to field — stable on zoom/pan using reactive MapCamera
// ═══════════════════════════════════════════════════════════════════════════
// A horizontal "AI scanning" beam that sweeps top-to-bottom across a
// field's bounding box while a Farm Status layer is loading. Built with
// plain geographic-coordinate PolylineLayers (not manual screen-space
// projection) so it inherits flutter_map's own correct handling of
// rotation/zoom automatically, the same way the fence polylines do.
class _FieldScanSweep extends StatelessWidget {
  final List<LatLng> polygon;
  final Animation<double> animation;
  const _FieldScanSweep({required this.polygon, required this.animation});

  @override
  Widget build(BuildContext context) {
    if (polygon.length < 3) return const SizedBox.shrink();
    final lats = polygon.map((p) => p.latitude);
    final lngs = polygon.map((p) => p.longitude);
    final minLat = lats.reduce(min), maxLat = lats.reduce(max);
    final minLng = lngs.reduce(min), maxLng = lngs.reduce(max);
    final latSpan = (maxLat - minLat).clamp(0.000001, double.infinity);
    final lngSpan = (maxLng - minLng).clamp(0.000001, double.infinity);

    return AnimatedBuilder(
      animation: animation,
      builder: (context, _) {
        // 0..1 sweep progress, top to bottom, full range each cycle
        final t = animation.value;
        final beamLat = maxLat - latSpan * t;
        // A continuously-advancing phase (wall-clock, not tied to the
        // sweep's own 0..1 reset) so the wave shimmers smoothly regardless
        // of where the sweep currently is in its cycle.
        final phase = DateTime.now().millisecondsSinceEpoch / 220.0;
        final amplitude = latSpan * 0.012;
        const pointCount = 28;
        final wavyPoints = List.generate(pointCount + 1, (i) {
          final frac = i / pointCount;
          final lng = minLng + lngSpan * frac;
          final wave = amplitude * sin((frac * 3 * 2 * pi) + phase);
          return LatLng(beamLat + wave, lng);
        });
        return PolylineLayer(polylines: [
          // Soft white glow, wide and faint
          Polyline(points: wavyPoints, color: Colors.white.withOpacity(0.18), strokeWidth: 12.0),
          Polyline(points: wavyPoints, color: Colors.white.withOpacity(0.35), strokeWidth: 6.0),
          // Bright white core
          Polyline(points: wavyPoints, color: Colors.white, strokeWidth: 2.2),
        ]);
      },
    );
  }
}


class _FieldGeeTileOverlay extends StatelessWidget {
  final MapController mapController;
  final String urlTemplate;
  final List<LatLng> polygon;

  static const int _geeMinNativeZoom = 10;
  static const int _geeMaxNativeZoom = 18;

  const _FieldGeeTileOverlay({
    super.key,
    required this.mapController,
    required this.urlTemplate,
    required this.polygon,
  });

  // Projects each polygon vertex to a SCREEN-SPACE offset that matches how
  // flutter_map actually paints the (clipped) GEE TileLayer.
  //
  // The GEE TileLayer is a native flutter_map layer, so it is wrapped in a
  // MobileLayerTransformer that ROTATES the tiles by the camera bearing and
  // positions them relative to the *non-rotated* pixel origin. The previous
  // implementation projected the clip path with the UN-rotated projection and
  // a `size / 2` origin. That happened to line up in 2D (bearing == 0 and
  // size == nonRotatedSize), but the moment a bearing was applied — 3D / drone
  // mode flies in at 30° — the clip no longer matched the rotated tiles, so
  // the layer appeared half-cut, drifted, or vanished while zooming.
  //
  // This now mirrors flutter_map's own latLngToScreenPoint(): project →
  // rotate about the map centre by the bearing → offset by the non-rotated
  // pixel origin. The clip stays locked to the plot in both 2D and 3D, and the
  // outer perspective transform then tilts the clip and the tiles together as
  // a single unit.
  List<Offset> _polygonScreenPoints(MapCamera camera) {
    final centerPx = camera.project(camera.center, camera.zoom);
    final origin   = centerPx - camera.nonRotatedSize / 2.0;
    final rot      = camera.rotationRad;
    final cosA     = cos(rot);
    final sinA     = sin(rot);
    final cx       = centerPx.x.toDouble();
    final cy       = centerPx.y.toDouble();
    final ox       = origin.x.toDouble();
    final oy       = origin.y.toDouble();

    return polygon.map((ll) {
      final p   = camera.project(ll, camera.zoom);
      double px = p.x.toDouble();
      double py = p.y.toDouble();
      if (rot != 0.0) {
        final dx = px - cx;
        final dy = py - cy;
        px = cx + dx * cosA - dy * sinA;
        py = cy + dx * sinA + dy * cosA;
      }
      return Offset(px - ox, py - oy);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    // MapCamera.of(context) rebuilds automatically on every pan/zoom
    // — no debounce, no lag, layer stays perfectly locked to the field
    final camera = MapCamera.of(context);
    final mapW = camera.nonRotatedSize.x;
    final mapH = camera.nonRotatedSize.y;
    if (mapW <= 0 || mapH <= 0) return const SizedBox.shrink();

    return IgnorePointer(
      child: SizedBox(
        width: mapW,
        height: mapH,
        child: ClipPath(
          // hardEdge avoids the saveLayer that Clip.antiAlias forces. That
          // offscreen layer rasterised poorly under the 3D perspective
          // transform and left part of the plot unrendered (the missing
          // quarter). A hard-edge clip is composited directly.
          clipBehavior: Clip.hardEdge,
          clipper: _FieldPolygonClipper(_polygonScreenPoints(camera)),
          child: TileLayer(
            urlTemplate: urlTemplate,
            tileProvider: cropoMapTileProvider(),
            maxZoom: 20,
            minZoom: 8,
            minNativeZoom: _geeMinNativeZoom,
            maxNativeZoom: _geeMaxNativeZoom,
            userAgentPackageName: 'com.example.cropo',
            // Load ONLY the plot's own tiles. Cranking panBuffer high flooded
            // the (slow) GEE tile source with far more simultaneous requests
            // than it could serve, so most failed and only a corner of the
            // plot ever loaded. Restricting to the plot bounds means a small,
            // reliable set of requests that fill the whole field — in 2D and
            // 3D — and the ClipPath above trims them to the exact polygon.
            tileBounds: LatLngBounds.fromPoints(polygon),
            panBuffer: 3,
            keepBuffer: 4,
          ),
        ),
      ),
    );
  }
}

class _FieldPolygonClipper extends CustomClipper<ui.Path> {
  final List<Offset> points;
  const _FieldPolygonClipper(this.points);

  @override
  ui.Path getClip(Size size) {
    if (points.isEmpty) return ui.Path();
    final path = ui.Path()
      ..fillType = ui.PathFillType.nonZero
      ..moveTo(points.first.dx, points.first.dy);
    for (final p in points.skip(1)) {
      path.lineTo(p.dx, p.dy);
    }
    return path..close();
  }

  @override
  bool shouldReclip(covariant _FieldPolygonClipper old) {
    if (old.points.length != points.length) return true;
    for (var i = 0; i < points.length; i++) {
      if (old.points[i] != points[i]) return true;
    }
    return false;
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  Plant Buffer Circles — translucent circles showing predicted crop positions
//  Based on row spacing × plant spacing grid inside the field polygon.
//  No buttons, no state changes, no tap changes — purely visual.
// ═══════════════════════════════════════════════════════════════════════════
class _PlantBufferLayer extends StatefulWidget {
  final List<LatLng> polygon;
  final double rowSpacingM;
  final double plantSpacingM;
  const _PlantBufferLayer({
    required this.polygon,
    required this.rowSpacingM,
    required this.plantSpacingM,
  });
  @override
  State<_PlantBufferLayer> createState() => _PlantBufferLayerState();
}

class _PlantBufferLayerState extends State<_PlantBufferLayer> {
  List<CircleMarker> _circles = [];
  String _lastKey = '';

  @override
  void didUpdateWidget(_PlantBufferLayer old) {
    super.didUpdateWidget(old);
    _rebuild();
  }

  @override
  void initState() {
    super.initState();

    _rebuild();
  }
  void _rebuild() {
    final key = '${widget.polygon.length}_${widget.rowSpacingM}_${widget.plantSpacingM}';
    if (key == _lastKey) return;
    _lastKey = key;

    final poly  = widget.polygon;
    if (poly.length < 3) return;
    // Clamp to 2 m minimum so dense spacing never generates thousands of circles
    final rowM   = widget.rowSpacingM.clamp(2.0, 20.0);
    final plantM = widget.plantSpacingM.clamp(2.0, 20.0);

    // Bounding box
    double minLat = poly[0].latitude,  maxLat = poly[0].latitude;
    double minLon = poly[0].longitude, maxLon = poly[0].longitude;
    for (final p in poly) {
      if (p.latitude  < minLat) minLat = p.latitude;
      if (p.latitude  > maxLat) maxLat = p.latitude;
      if (p.longitude < minLon) minLon = p.longitude;
      if (p.longitude > maxLon) maxLon = p.longitude;
    }

    final midLat = (minLat + maxLat) / 2;
    final dLat   = rowM   / 111000.0;
    final dLon   = plantM / (111000.0 * cos(midLat * pi / 180));

    const rM = 0.8; // fixed 0.8 m radius — visible without being heavy

    final List<CircleMarker> circles = [];
    var lat = minLat + dLat / 2;
    while (lat <= maxLat && circles.length < 200) {  // hard cap: max 200 circles
      var lon = minLon + dLon / 2;
      while (lon <= maxLon && circles.length < 200) {
        final pt = LatLng(lat, lon);
        if (_inPolygon(pt, poly)) {
          circles.add(CircleMarker(
            point:             pt,
            radius:            rM,
            useRadiusInMeter:  true,
            color:             const Color(0x2666BB6A),
            borderColor:       const Color(0x5543A047),
            borderStrokeWidth: 0.6,
          ));
        }
        lon += dLon;
      }
      lat += dLat;
    }

    if (mounted) setState(() => _circles = circles);
  }

  bool _inPolygon(LatLng pt, List<LatLng> poly) {
    bool inside = false;
    int j = poly.length - 1;
    for (int i = 0; i < poly.length; j = i++) {
      final xi = poly[i].longitude, yi = poly[i].latitude;
      final xj = poly[j].longitude, yj = poly[j].latitude;
      if ((yi > pt.latitude) != (yj > pt.latitude) &&
          pt.longitude < (xj - xi) * (pt.latitude - yi) / (yj - yi) + xi) {
        inside = !inside;
      }
    }
    return inside;
  }

  @override
  Widget build(BuildContext context) =>
      CircleLayer(circles: _circles);
}

// ═══════════════════════════════════════════════════════════════════════════
//  PATH LOG TILE — shown in profile panel
// ═══════════════════════════════════════════════════════════════════════════
class _PathLogTile extends StatelessWidget {
  final PathLogEntry entry;
  final int index;
  final LatLng fieldCenter;

  const _PathLogTile({
    required this.entry,
    required this.index,
    required this.fieldCenter,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: () => Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => _PathMapViewer(entry: entry),
        ),
      ),
      child: Container(
        margin: const EdgeInsets.fromLTRB(16, 0, 16, 8),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          border: Border.all(color: AppColors.borderLight, width: 1.5),
          boxShadow: [
            BoxShadow(
              color: AppColors.primary.withOpacity(0.06),
              blurRadius: 8,
              offset: const Offset(0, 2),
            ),
          ],
        ),
        child: Row(children: [
          // Index badge
          Container(
            width: 36, height: 36,
            decoration: const BoxDecoration(
              shape: BoxShape.circle,
              gradient: LinearGradient(
                colors: [AppColors.primary, AppColors.secondary],
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
              ),
            ),
            child: Center(
              child: TX('$index',
                  style: const TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w900,
                      fontSize: 15)),
            ),
          ),
          const SizedBox(width: 12),

          // Info
          Expanded(child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TX(entry.label,
                  style: const TextStyle(
                      fontWeight: FontWeight.w800,
                      fontSize: 14,
                      color: AppColors.textDark),
                  overflow: TextOverflow.ellipsis),
              const SizedBox(height: 3),
              TX(entry.formattedDate,
                  style: const TextStyle(
                      fontSize: 13,
                      color: AppColors.textLight,
                      fontWeight: FontWeight.w500)),
              if (entry.note.isNotEmpty) ...[
                const SizedBox(height: 3),
                TX(entry.note,
                    style: const TextStyle(
                        fontSize: 12.5,
                        color: AppColors.textLight,
                        fontStyle: FontStyle.italic),
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis),
              ],
            ],
          )),
          const SizedBox(width: 8),

          // Distance chip
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: AppColors.greenLight,
              borderRadius: BorderRadius.circular(10),
            ),
            child: Row(mainAxisSize: MainAxisSize.min, children: [
              const Icon(Icons.route_rounded,
                  size: 12, color: AppColors.primary),
              const SizedBox(width: 4),
              TX(entry.formattedDistance,
                  style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w900,
                      color: AppColors.primary)),
            ]),
          ),
          const SizedBox(width: 6),
          const Icon(Icons.chevron_right_rounded,
              color: AppColors.textLight, size: 18),
        ]),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  PATH MAP VIEWER — full screen map showing a saved path
// ═══════════════════════════════════════════════════════════════════════════
class _PathMapViewer extends StatelessWidget {
  final PathLogEntry entry;
  const _PathMapViewer({required this.entry});

  @override
  Widget build(BuildContext context) {
    final points = entry.points
        .map((p) => LatLng(p[0], p[1]))
        .toList();

    // Compute bounds center
    final avgLat = points.map((p) => p.latitude).reduce((a,b) => a+b) / points.length;
    final avgLon = points.map((p) => p.longitude).reduce((a,b) => a+b) / points.length;

    return Scaffold(
      backgroundColor: const Color(0xFF080F09),
      body: Stack(children: [
        // Map
        FlutterMap(
          options: MapOptions(
            initialCenter: LatLng(avgLat, avgLon),
            initialZoom: 17,
          ),
          children: [
            TileLayer(
              urlTemplate:
                  'https://mt{s}.google.com/vt/lyrs=s&x={x}&y={y}&z={z}',
              subdomains: const ['0','1','2','3'],
              userAgentPackageName: 'com.cropeye.app',
            ),
            // Path polyline
            PolylineLayer(polylines: [
              Polyline(
                points: points,
                color: const Color(0xFF00E676),
                strokeWidth: 4,
                strokeCap: StrokeCap.round,
                strokeJoin: StrokeJoin.round,
              ),
            ]),
            // Start/end markers
            MarkerLayer(markers: [
              if (points.isNotEmpty)
                Marker(
                  point: points.first,
                  width: 32, height: 32,
                  child: Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: const Color(0xFF00E676),
                      border: Border.all(color: Colors.white, width: 2),
                    ),
                    child: const Icon(Icons.play_arrow_rounded,
                        color: Colors.white, size: 16),
                  ),
                ),
              if (points.length > 1)
                Marker(
                  point: points.last,
                  width: 32, height: 32,
                  child: Container(
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.red,
                      border: Border.all(color: Colors.white, width: 2),
                    ),
                    child: const Icon(Icons.stop_rounded,
                        color: Colors.white, size: 16),
                  ),
                ),
            ]),
          ],
        ),

        // Header bar
        Positioned(
          top: 0, left: 0, right: 0,
          child: SafeArea(
            child: Container(
              margin: const EdgeInsets.all(12),
              padding: const EdgeInsets.symmetric(
                  horizontal: 16, vertical: 12),
              decoration: BoxDecoration(
                color: Colors.black.withOpacity(0.72),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(
                    color: const Color(0xFF00E676).withOpacity(0.3)),
              ),
              child: Row(children: [
                GestureDetector(
                  onTap: () => Navigator.pop(context),
                  child: Container(
                    width: 36, height: 36,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.white.withOpacity(0.1),
                    ),
                    child: const Icon(Icons.arrow_back_ios_new,
                        color: Colors.white, size: 16),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  TX(entry.label,
                      style: const TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w900,
                          fontSize: 15),
                      overflow: TextOverflow.ellipsis),
                  TX(entry.formattedDate,
                      style: TextStyle(
                          color: Colors.white.withOpacity(0.6),
                          fontSize: 13)),
                  if (entry.note.isNotEmpty)
                    Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: TX(entry.note,
                          style: TextStyle(
                              color: Colors.white.withOpacity(0.75),
                              fontSize: 12.5,
                              fontStyle: FontStyle.italic),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis),
                    ),
                ])),
                // Distance badge
                Container(
                  padding: const EdgeInsets.symmetric(
                      horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: const Color(0xFF00E676).withOpacity(0.18),
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                        color: const Color(0xFF00E676).withOpacity(0.5)),
                  ),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    const Icon(Icons.route_rounded,
                        size: 13, color: Color(0xFF00E676)),
                    const SizedBox(width: 5),
                    TX(entry.formattedDistance,
                        style: const TextStyle(
                            color: Color(0xFF00E676),
                            fontWeight: FontWeight.w900,
                            fontSize: 14)),
                  ]),
                ),
              ]),
            ),
          ),
        ),

        // Stats bottom card
        Positioned(
          bottom: 24, left: 12, right: 12,
          child: Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: Colors.black.withOpacity(0.75),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(
                  color: const Color(0xFF00E676).withOpacity(0.25)),
            ),
            child: Row(
                mainAxisAlignment: MainAxisAlignment.spaceAround,
                children: [
              _statItem(Icons.route_rounded,
                  entry.formattedDistance, 'Distance'),
              Container(width: 1, height: 36,
                  color: Colors.white12),
              _statItem(Icons.location_on_rounded,
                  '${entry.points.length}', 'Points'),
              Container(width: 1, height: 36,
                  color: Colors.white12),
              _statItem(Icons.access_time_rounded,
                  entry.formattedDate.split('  ').last, 'Time'),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _statItem(IconData icon, String value, String label) {
    return Column(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, color: const Color(0xFF00E676), size: 16),
      const SizedBox(height: 4),
      TX(value,
          style: const TextStyle(
              color: Colors.white,
              fontWeight: FontWeight.w900,
              fontSize: 14)),
      TX(label,
          style: const TextStyle(
              color: Colors.white54, fontSize: 12,
              fontWeight: FontWeight.w600)),
    ]);
  }
}
