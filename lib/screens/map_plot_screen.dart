import 'dart:async';
import '../utils/mixpanel_events.dart';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:http/http.dart' as http;
import 'package:latlong2/latlong.dart';
import 'package:geolocator/geolocator.dart';
import '../config/app_env.dart';
import '../constants/app_constants.dart';
import '../utils/map_tile_provider.dart';

import '../widgets/tx.dart';
import '../utils/mixpanel_events.dart';
// ── Field Boundary Detector API ──────────────────────────────────────────
class _FieldBoundaryService {
  static String get _base => AppEnv.fieldBoundaryBaseUrl;

  static Future<List<LatLng>> detect(double lat, double lng) async {
    final uri = Uri.parse('$_base/detect');
    final body = jsonEncode({
      'lat':        lat,
      'lng':        lng,
      'zoom':       18,
      'tile_size':  1024,
      'simplify_m': 2,
      'smooth_m':   1.2,
    });
    final r = await http
        .post(uri,
            headers: {
              'Content-Type': 'application/json',
              'Accept':       'application/json',
            },
            body: body)
        .timeout(const Duration(seconds: 30));
    if (r.statusCode != 200) {
      throw Exception('Could not detect field boundary. Please try again.');
    }
    return _parseGeoJson(jsonDecode(r.body));
  }

  // Parses a GeoJSON FeatureCollection or Feature with Polygon geometry
  static List<LatLng> _parseGeoJson(dynamic j) {
    List? coords;

    if (j is Map) {
      final type = j['type'] as String? ?? '';
      if (type == 'FeatureCollection') {
        final features = j['features'] as List?;
        if (features != null && features.isNotEmpty) {
          j = features.first;
        }
      }
      if (j is Map && j['type'] == 'Feature') {
        j = j['geometry'];
      }
      if (j is Map) {
        final gType = j['type'] as String? ?? '';
        if (gType == 'Polygon') {
          // coords[0] = outer ring as [[lng, lat], ...]
          coords = (j['coordinates'] as List?)?.first as List?;
        } else if (gType == 'MultiPolygon') {
          coords = ((j['coordinates'] as List?)?.first as List?)?.first as List?;
        }
      }
    }

    if (coords == null || coords.isEmpty) {
      throw Exception('Could not find a field boundary in this image. Try again.');
    }

    // GeoJSON is [lng, lat] — convert to LatLng
    return coords
        .whereType<List>()
        .map((c) => LatLng(
              (c[1] as num).toDouble(),
              (c[0] as num).toDouble(),
            ))
        .toList();
  }
}

// ─── Nominatim result model ───────────────────────────────────────────────

class _PlaceResult {
  final String displayName;
  final String shortName;
  final double lat;
  final double lng;

  const _PlaceResult({
    required this.displayName,
    required this.shortName,
    required this.lat,
    required this.lng,
  });

  factory _PlaceResult.fromJson(Map<String, dynamic> j) {
    final full = j['display_name'] as String? ?? '';
    final parts = full.split(',');
    final short = parts.take(2).join(',').trim();
    return _PlaceResult(
      displayName: full,
      shortName: short,
      lat: double.tryParse(j['lat'] as String? ?? '') ?? 0,
      lng: double.tryParse(j['lon'] as String? ?? '') ?? 0,
    );
  }
}

// ─── Nominatim geocoding service ─────────────────────────────────────────

class _NominatimService {
  static const _base = 'https://nominatim.openstreetmap.org/search';

  static Future<List<_PlaceResult>> search(String query) async {
    if (query.trim().isEmpty) return [];
    final uri = Uri.parse(_base).replace(queryParameters: {
      'q': query,
      'format': 'json',
      'limit': '6',
      'addressdetails': '1',
    });
    try {
      final res = await http
          .get(uri, headers: {'User-Agent': 'CropOApp/1.0'})
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return [];
      final list = jsonDecode(res.body) as List<dynamic>;
      return list
          .map((e) => _PlaceResult.fromJson(e as Map<String, dynamic>))
          .toList();
    } catch (_) {
      return [];
    }
  }

  /// Resolves a lat/lng back into a short place label (village/area,
  /// district) — used as a fallback so every plot gets a real location
  /// name even when the farmer draws directly without searching first.
  static Future<String?> reverse(double lat, double lng) async {
    final uri = Uri.parse('https://nominatim.openstreetmap.org/reverse')
        .replace(queryParameters: {
      'lat': lat.toString(),
      'lon': lng.toString(),
      'format': 'json',
    });
    try {
      final res = await http
          .get(uri, headers: {'User-Agent': 'CropOApp/1.0'})
          .timeout(const Duration(seconds: 8));
      if (res.statusCode != 200) return null;
      final j = jsonDecode(res.body) as Map<String, dynamic>;
      final addr = j['address'] as Map<String, dynamic>?;
      if (addr != null) {
        final area = addr['village'] ?? addr['town'] ?? addr['suburb'] ?? addr['hamlet'];
        final district = addr['county'] ?? addr['state_district'] ?? addr['district'];
        final parts = [if (area != null) area.toString(), if (district != null) district.toString()];
        if (parts.isNotEmpty) return parts.join(', ');
      }
      final disp = j['display_name'] as String?;
      if (disp != null && disp.isNotEmpty) return disp.split(',').take(2).join(',').trim();
    } catch (_) {}
    return null;
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  GOOGLE MAPS LINK PARSER
//
//  Lets a farmer paste a link copied from the Google Maps app/website
//  straight into the search box instead of re-finding the same spot by
//  name. Handles both link shapes Google actually produces:
//
//   • Long form, copied from the address bar while viewing a place:
//     https://www.google.com/maps/place/.../@20.5937,78.9629,17z/...
//     https://www.google.com/maps/@20.5937,78.9629,17z
//     https://www.google.com/maps?q=20.5937,78.9629
//     https://maps.google.com/maps?ll=20.5937,78.9629
//     (coordinates parsed straight out of the URL — no network call)
//
//   • Short form, produced by the phone app's Share -> Copy Link:
//     https://maps.app.goo.gl/XXXXXXXXXXXX
//     https://goo.gl/maps/XXXXXXXXXXXX
//     (these carry no coordinates themselves — they're a redirect to the
//     long form above, so this follows the redirect chain first)
// ═══════════════════════════════════════════════════════════════════════════
class _GoogleMapsLinkParser {
  /// Quick check so callers can tell "this looks like a link or raw
  /// coordinates, try to parse it" apart from "this is a place name, do
  /// a normal search" without needing to await anything.
  static bool looksLikeLink(String text) {
    final t = text.trim().toLowerCase();
    return t.startsWith('http://') ||
        t.startsWith('https://') ||
        _rawCoordPattern.hasMatch(text.trim());
  }

  /// Plain "lat, lng" text — exactly what Google Maps shows on the info
  /// card when you long-press to drop a pin (e.g. "20.593684, 78.962883"),
  /// and can be copied with no link or app involved at all. This is the
  /// single most reliable way to hand this screen a location: it needs
  /// no network call and can't be broken by Google changing how their
  /// short links resolve.
  static final RegExp _rawCoordPattern =
      RegExp(r'^\s*(-?\d{1,3}(?:\.\d+)?)\s*,\s*(-?\d{1,3}(?:\.\d+)?)\s*$');

  static bool _isShortLink(Uri uri) {
    final host = uri.host.toLowerCase();
    return host == 'maps.app.goo.gl' ||
        host == 'goo.gl' ||
        host == 'app.goo.gl';
  }

  /// Several patterns Google Maps URLs use for embedding a coordinate,
  /// roughly in order of how precise/specific they are — `!3d..!4d..` is
  /// the exact pin location when the link points at a specific place,
  /// while `@lat,lng` is just wherever the map view happened to be
  /// centered, which is a bit less exact if a place is also named.
  static final List<RegExp> _coordPatterns = [
    RegExp(r'!3d(-?\d+\.\d+)!4d(-?\d+\.\d+)'),
    RegExp(r'[?&]q=(-?\d+\.\d+),(-?\d+\.\d+)'),
    RegExp(r'[?&]ll=(-?\d+\.\d+),(-?\d+\.\d+)'),
    RegExp(r'@(-?\d+\.\d+),(-?\d+\.\d+)'),
  ];

  static LatLng? _extractFromUrlString(String url) {
    for (final pattern in _coordPatterns) {
      final m = pattern.firstMatch(url);
      if (m != null) {
        final a = double.tryParse(m.group(1)!);
        final b = double.tryParse(m.group(2)!);
        if (a != null && b != null) return LatLng(a, b);
      }
    }
    return null;
  }

  /// Resolves [input] to a coordinate if it's raw "lat, lng" text or a
  /// Google Maps link of either shape above, or returns null if it's
  /// none of those, or is a link but no coordinate could be found in it
  /// (e.g. a plain business-listing link with no lat/lng anywhere, or a
  /// short link that couldn't be resolved — no internet, or Google
  /// changed something). Never throws.
  ///
  /// Short-link resolution (below) is inherently best-effort: Google's
  /// infrastructure for these is JavaScript-driven and can change
  /// without notice, so nothing server-side here is guaranteed to keep
  /// working. Raw coordinates and long-form links, by contrast, are
  /// parsed directly with no network call and can't be broken this way
  /// — worth using those instead whenever they're available.
  static Future<LatLng?> resolve(String input) async {
    final text = input.trim();

    final rawMatch = _rawCoordPattern.firstMatch(text);
    if (rawMatch != null) {
      final a = double.tryParse(rawMatch.group(1)!);
      final b = double.tryParse(rawMatch.group(2)!);
      if (a != null && b != null) return LatLng(a, b);
    }

    if (!text.toLowerCase().startsWith('http://') &&
        !text.toLowerCase().startsWith('https://')) {
      return null;
    }

    Uri uri;
    try {
      uri = Uri.parse(text);
    } catch (_) {
      return null;
    }

    // Long-form link — coordinates are already right there.
    if (!_isShortLink(uri)) {
      return _extractFromUrlString(text);
    }

    // Short link. `maps.app.goo.gl` links are Firebase Dynamic Links,
    // not a plain redirect — they commonly answer with a 200 HTML page
    // that picks the real destination via JavaScript (checking whether
    // the Maps app is installed) rather than a clean HTTP 3xx with a
    // Location header. So at every hop: follow a Location header if
    // there is one, but if there isn't, fall back to scanning that
    // page's own body for the destination URL Google embedded in it —
    // it's there even on the JS-redirect page, just not in a header.
    // As one more attempt beyond that, Firebase Dynamic Links also
    // expose a debug endpoint (append ?d=1) that returns a preview page
    // describing the actual target instead of the JS-redirect page —
    // tried as a last resort if the normal hop-following comes up empty.
    //
    // One client reused across every hop (rather than a fresh one each
    // time) so connections don't pile up, with a realistic mobile
    // browser UA — some of Google's link-resolution behavior is known
    // to differ for requests that don't look like they came from a
    // browser at all.
    final client = http.Client();
    try {
      var current = uri;
      for (var hop = 0; hop < 8; hop++) {
        http.StreamedResponse streamed;
        try {
          final req = http.Request('GET', current)
            ..followRedirects = false
            ..headers['User-Agent'] =
                'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
                '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36'
            ..headers['Accept'] = 'text/html,application/xhtml+xml,*/*';
          streamed = await client.send(req).timeout(const Duration(seconds: 10));
        } catch (_) {
          return null;
        }

        final location = streamed.headers['location'];
        if (location != null && location.isNotEmpty) {
          // Drain the body before following the redirect — an unread
          // stream on this response can otherwise hold the connection
          // in a bad state for the next hop.
          try {
            await streamed.stream.drain<void>();
          } catch (_) {}
          final next = Uri.tryParse(location);
          if (next == null) return null;
          final foundInLocation = _extractFromUrlString(next.toString());
          if (foundInLocation != null) return foundInLocation;
          current = next.hasScheme ? next : current.resolveUri(next);
          continue;
        }

        // No redirect header — either the chain ended here, or (the
        // common case for maps.app.goo.gl) this IS the landing page and
        // it's a 200 HTML/JS response. Check this URL itself first,
        // then the actual page content for an embedded destination.
        final fromUrl = _extractFromUrlString(current.toString());
        if (fromUrl != null) return fromUrl;

        String body;
        try {
          body = await streamed.stream
              .transform(const Utf8Decoder(allowMalformed: true))
              .join()
              .timeout(const Duration(seconds: 10));
        } catch (_) {
          return null;
        }
        final fromBody = _extractFromUrlString(body);
        if (fromBody != null) return fromBody;
        break; // fall through to the debug-endpoint attempt below
      }

      // Last resort: Firebase Dynamic Links' own debug endpoint. Appending
      // ?d=1 to a short link returns a preview/diagnostic page describing
      // the link's actual target instead of the JS-redirect page — meant
      // for developers testing their own links, but it's a real,
      // documented endpoint and worth trying before giving up entirely.
      try {
        final debugUri = uri.replace(
          queryParameters: {...uri.queryParameters, 'd': '1'},
        );
        final res = await client
            .get(debugUri, headers: {
              'User-Agent':
                  'Mozilla/5.0 (Linux; Android 13) AppleWebKit/537.36 '
                  '(KHTML, like Gecko) Chrome/120.0.0.0 Mobile Safari/537.36',
            })
            .timeout(const Duration(seconds: 10));
        return _extractFromUrlString(res.body);
      } catch (_) {
        return null;
      }
    } finally {
      client.close();
    }
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  MAP PLOT SCREEN — draw plot boundary with location search
// ═══════════════════════════════════════════════════════════════════════════

class MapPlotScreen extends StatefulWidget {
  final void Function(List<LatLng>, String? locationLabel) onComplete;
  final VoidCallback onBack;
  final String title;
  /// Pre-loads the boundary editor with an existing polygon instead of
  /// starting empty — used when editing a plot's boundary rather than
  /// drawing a brand new one.
  final List<LatLng>? initialPoints;

  const MapPlotScreen({
    super.key,
    required this.onComplete,
    required this.onBack,
    this.title = 'Draw Your Plot',
    this.initialPoints,
  });

  @override
  State<MapPlotScreen> createState() => _MapPlotScreenState();
}

class _MapPlotScreenState extends State<MapPlotScreen>
    with TickerProviderStateMixin {
  final MapController _mapCtrl = MapController();
  final GlobalKey _mapKey = GlobalKey();

  List<LatLng> _pts = [];
  LatLng _gpsCenter = const LatLng(20.5937, 78.9629);
  bool _locating = true;

  // ── Auto-detect mode ──────────────────────────────────────────────────
  // When true, the next tap calls _FieldBoundaryService.detect() instead
  // of adding a manual point.  The farmer can then adjust the result.
  bool _autoDetectMode = false;
  bool _detecting = false;
  bool _finishing = false;
  String? _detectError;

  // Dragging
  int? _draggingIndex;
  bool _isDragging = false;

  // Animations
  late final AnimationController _pulseCtrl;
  late final Animation<double> _pulse;
  final List<AnimationController> _dotCtrl = [];
  final List<Animation<double>> _dotAnim = [];

  // ── Search state ──────────────────────────────────────────────────────
  final _searchCtrl = TextEditingController();
  final _searchFocus = FocusNode();
  bool _searchActive = false;
  bool _searching = false;
  /// Place name the farmer explicitly searched for and selected — passed
  /// straight through to the plot record if set, so the plot is named with
  /// a real place instead of only a generic crop-based label.
  String? _selectedLocationLabel;
  // The searched/resolved location itself — separate from the polygon
  // vertices in _pts. Shown as a standalone pin (matching how Google
  // Maps drops a red pin on a searched coordinate) so the farmer gets
  // clear visual confirmation this is the exact spot, before they've
  // tapped a single boundary point.
  LatLng? _searchResultPin;

  // Live/current GPS point used as the origin for the dotted navigation
  // guide to a pinned field location. Keep this separate from the map
  // centre so selecting a searched location does not overwrite the
  // farmer's actual GPS position.
  LatLng? _currentGpsLocation;
  double? _pinDistanceMeters;

  List<_PlaceResult> _suggestions = [];
  Timer? _debounce;
  /// True while a pasted Google Maps link is being resolved (parsed
  /// directly, or its redirect chain followed for a short link) — shown
  /// as a small inline spinner instead of the usual place-suggestion list,
  /// since a link has nothing to pick from until it resolves.
  bool _resolvingLink = false;

  static const int _minPoints = 3;

  // ── Init / dispose ────────────────────────────────────────────────────

  @override
  void initState() {
    super.initState();
    MixpanelEvents.trackScreenViewed(screenName: 'Plot Map');
    _pulseCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1400),
    )..repeat(reverse: true);
    _pulse = Tween<double>(begin: 0.6, end: 1.0)
        .animate(CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut));

    _searchFocus.addListener(() {
      setState(() => _searchActive = _searchFocus.hasFocus);
    });

    if (widget.initialPoints != null && widget.initialPoints!.isNotEmpty) {
      // Editing an existing plot's boundary — start from its real
      // points and centre the map on them, rather than a fresh GPS
      // fix which would put the farmer somewhere unrelated to the
      // plot they're actually trying to edit.
      _pts = List.of(widget.initialPoints!);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final lat = _pts.map((p) => p.latitude).reduce((a, b) => a + b) / _pts.length;
        final lng = _pts.map((p) => p.longitude).reduce((a, b) => a + b) / _pts.length;
        _mapCtrl.move(LatLng(lat, lng), 17);
        setState(() => _locating = false);
      });
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) => _locate());
    }
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    _debounce?.cancel();
    _searchCtrl.dispose();
    _searchFocus.dispose();
    for (final c in _dotCtrl) {
      c.dispose();
    }
    super.dispose();
  }

  // ── Search ────────────────────────────────────────────────────────────

  void _onSearchChanged(String query) {
    _debounce?.cancel();
    if (query.trim().isEmpty) {
      setState(() {
        _suggestions = [];
        _searching = false;
        _resolvingLink = false;
      });
      return;
    }

    // A pasted Google Maps link has nothing in common with a place-name
    // search — no point debouncing keystroke-by-keystroke or hitting
    // Nominatim with a URL. Resolve it directly instead.
    if (_GoogleMapsLinkParser.looksLikeLink(query)) {
      setState(() {
        _suggestions = [];
        _searching = false;
        _resolvingLink = true;
      });
      _debounce = Timer(const Duration(milliseconds: 300), () => _resolveMapsLink(query));
      return;
    }

    setState(() {
      _searching = true;
      _resolvingLink = false;
    });
    _debounce = Timer(const Duration(milliseconds: 450), () async {
      final results = await _NominatimService.search(query);
      if (mounted) {
        setState(() {
          _suggestions = results;
          _searching = false;
        });
      }
    });
  }

  Future<void> _setSearchResultPin(LatLng loc, {String? label}) async {
    // Refresh GPS at the moment the pin is selected so the guide starts
    // from the farmer's current position rather than an older map centre.
    await _refreshCurrentGps();
    if (!mounted) return;

    final distance = _currentGpsLocation == null
        ? null
        : Geolocator.distanceBetween(
            _currentGpsLocation!.latitude,
            _currentGpsLocation!.longitude,
            loc.latitude,
            loc.longitude,
          );

    setState(() {
      _searchResultPin = loc;
      _pinDistanceMeters = distance;
      _selectedLocationLabel = label;
    });
  }

  Future<void> _refreshCurrentGps() async {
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

      final pos = await _bestEffortFix(window: const Duration(seconds: 2));
      if (!mounted) return;
      setState(() {
        _currentGpsLocation = LatLng(pos.latitude, pos.longitude);
        _gpsCenter = _currentGpsLocation!;
      });
    } catch (_) {
      // The map continues to work even if a fresh GPS fix is unavailable.
    }
  }

  String _formatDistance(double meters) {
    if (meters < 1000) return '${meters.round()} m';
    if (meters < 10000) return '${(meters / 1000).toStringAsFixed(2)} km';
    return '${(meters / 1000).toStringAsFixed(1)} km';
  }

  Future<void> _resolveMapsLink(String query) async {
    final loc = await _GoogleMapsLinkParser.resolve(query);
    if (!mounted) return;

    if (loc == null) {
      setState(() => _resolvingLink = false);
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: const TX("Couldn't read a location from that link. Most reliable: "
            'in Google Maps, long-press the spot to drop a pin, then copy '
            'the "lat, lng" numbers shown on its card and paste those here '
            'directly — or paste the full (not shortened) Google Maps link.'),
        backgroundColor: Colors.red.shade700,
        behavior: SnackBarBehavior.floating,
        duration: const Duration(seconds: 6),
      ));
      return;
    }

    _mapCtrl.move(loc, 17);
    // Best-effort human-readable label for this spot — same reverse-geocode
    // fallback already used when a plot is drawn without a place search.
    final label = await _NominatimService.reverse(loc.latitude, loc.longitude);
    if (!mounted) return;
    await _setSearchResultPin(loc, label: label);
    if (!mounted) return;
    setState(() {
      _resolvingLink = false;
      _searchActive = false;
      _searchCtrl.text = label ?? tr('Pinned from link');
    });
    _searchFocus.unfocus();
  }

  Future<void> _selectPlace(_PlaceResult place) async {
    final loc = LatLng(place.lat, place.lng);
    _mapCtrl.move(loc, 16);
    await _setSearchResultPin(loc, label: place.shortName);
    if (!mounted) return;
    _searchCtrl.text = place.shortName;
    _searchFocus.unfocus();
    setState(() {
      _searchActive = false;
      _suggestions = [];
    });
  }

  void _clearSearch() {
    _searchCtrl.clear();
    setState(() {
      _suggestions = [];
      _searching = false;
      _resolvingLink = false;
    });
    _searchFocus.requestFocus();
  }

  Future<void> _useMyLocation() async {
    _searchFocus.unfocus();
    setState(() {
      _searchActive = false;
      _suggestions = [];
      _searching = false;
    });
    await _locate();
  }

  // ── GPS ───────────────────────────────────────────────────────────────

  Future<void> _locate() async {
    setState(() => _locating = true);
    try {
      if (!await Geolocator.isLocationServiceEnabled()) {
        setState(() => _locating = false);
        return;
      }
      var perm = await Geolocator.checkPermission();
      if (perm == LocationPermission.denied) {
        perm = await Geolocator.requestPermission();
      }
      if (perm == LocationPermission.denied ||
          perm == LocationPermission.deniedForever) {
        setState(() => _locating = false);
        return;
      }
      final pos = await _bestEffortFix();
      if (!mounted) return;
      final loc = LatLng(pos.latitude, pos.longitude);
      setState(() {
        _gpsCenter = loc;
        _currentGpsLocation = loc;
        _locating = false;
        if (_searchResultPin != null) {
          _pinDistanceMeters = Geolocator.distanceBetween(
            loc.latitude, loc.longitude,
            _searchResultPin!.latitude, _searchResultPin!.longitude,
          );
        }
      });
      _mapCtrl.move(loc, 18);
    } catch (_) {
      if (mounted) setState(() => _locating = false);
    }
  }

  /// A single getCurrentPosition() call often returns the FIRST fix the
  /// OS has on hand, which right after GPS wakes up (cold start, or just
  /// switching screens) is commonly the least accurate one of the bunch
  /// — a real problem here since this position becomes the starting
  /// point for drawing the field boundary itself. Instead, sample fixes
  /// for a short window and keep the most accurate one that arrived,
  /// falling back to a plain getCurrentPosition() if the stream doesn't
  /// produce anything in time.
  Future<Position> _bestEffortFix({
    Duration window = const Duration(seconds: 4),
  }) async {
    Position? best;
    final sub = Geolocator.getPositionStream(
      locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.bestForNavigation),
    ).listen((pos) {
      if (best == null || pos.accuracy < best!.accuracy) best = pos;
    }, onError: (_) {});

    final deadline = DateTime.now().add(window);
    while (DateTime.now().isBefore(deadline)) {
      // Good enough — stop sampling early rather than making the user wait
      // out the full window for no benefit.
      if (best != null && best!.accuracy <= 8.0) break;
      await Future.delayed(const Duration(milliseconds: 200));
    }
    await sub.cancel();

    if (best != null) return best!;
    return Geolocator.getCurrentPosition();
  }

  // ── Plot drawing ──────────────────────────────────────────────────────

  void _onTap(TapPosition _, LatLng ll) {
    if (_isDragging) return;
    if (_searchFocus.hasFocus) {
      _searchFocus.unfocus();
      setState(() {
        _searchActive = false;
        _suggestions = [];
      });
      return;
    }
    if (_autoDetectMode) {
      _runAutoDetect(ll);
      return;
    }
    setState(() => _pts = [..._pts, ll]);
    _addDotAnimation();
  }

  // ── Auto-detect field boundary ─────────────────────────────────────────
  Future<void> _runAutoDetect(LatLng tap) async {
    setState(() {
      _detecting    = true;
      _detectError  = null;
    });
    try {
      final boundary = await _FieldBoundaryService.detect(
          tap.latitude, tap.longitude);
      if (!mounted) return;
      if (boundary.length < 3) {
        throw Exception('Detected polygon has fewer than 3 points');
      }
      // Replace existing points with auto-detected boundary
      _clearDotAnimations();
      setState(() {
        _pts            = boundary;
        _detecting      = false;
        _autoDetectMode = false; // return to manual mode for adjustment
      });
      for (var i = 0; i < _pts.length; i++) {
        _addDotAnimation();
      }

      // Zoom to fit the detected polygon
      final lats = _pts.map((p) => p.latitude).toList();
      final lngs = _pts.map((p) => p.longitude).toList();
      _mapCtrl.fitCamera(CameraFit.bounds(
        bounds: LatLngBounds(
          LatLng(lats.reduce(min), lngs.reduce(min)),
          LatLng(lats.reduce(max), lngs.reduce(max)),
        ),
        padding: const EdgeInsets.all(60),
      ));

      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: TX('✅ Field boundary detected — drag dots to adjust'),
          backgroundColor: Color(0xFF2E7D32),
          behavior: SnackBarBehavior.floating,
          duration: Duration(seconds: 3),
        ));
      }
    } catch (e) {
      if (!mounted) return;
      final raw = e.toString();
      // "ClientException: Failed to fetch" → CORS on web
      // Clean up the error for display
      String msg;
      if (raw.contains('Failed to fetch') || raw.contains('XMLHttpRequest')) {
        msg = kIsWeb
            ? 'CORS blocked on Chrome.\nTest on Android/iOS, or run:\nflutter run --web-browser-flag="--disable-web-security"'
            : 'Network error — check connection';
      } else {
        // Strip leading "XxxException: " prefix cleanly
        msg = raw.replaceAll(RegExp(r'^[A-Za-z]+Exception:\s*'), '').trim();
        if (msg.isEmpty) msg = raw;
      }
      setState(() {
        _detecting   = false;
        _detectError = msg;
      });
    }
  }

  void _clearDotAnimations() {
    for (final c in _dotCtrl) {
      c.dispose();
    }
    _dotCtrl.clear();
    _dotAnim.clear();
  }

  void _addDotAnimation() {
    final ctrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 400));
    final anim = CurvedAnimation(parent: ctrl, curve: Curves.elasticOut);
    _dotCtrl.add(ctrl);
    _dotAnim.add(anim);
    ctrl.forward();
  }

  void _removeDotAnimation(int index) {
    if (index < _dotCtrl.length) {
      _dotCtrl[index].dispose();
      _dotCtrl.removeAt(index);
      _dotAnim.removeAt(index);
    }
  }

  void _undoLast() {
    if (_pts.isEmpty) return;
    _removeDotAnimation(_pts.length - 1);
    setState(() => _pts = _pts.sublist(0, _pts.length - 1));
  }

  void _reset() {
    for (final c in _dotCtrl) {
      c.dispose();
    }
    _dotCtrl.clear();
    _dotAnim.clear();
    setState(() => _pts = []);
  }

  Future<void> _finish() async {
    if (_pts.length < _minPoints) {
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content:
              Text('${tr('Mark at least ')}$_minPoints${tr(' points to define your plot.')}'),
          backgroundColor: AppColors.primary));
      return;
    }
    setState(() => _finishing = true);
    // Prefer the place the farmer explicitly searched for; otherwise
    // reverse-geocode the plot's centroid so it still gets a real place
    // name instead of being left unnamed.
    String? label = _selectedLocationLabel;
    if (label == null || label.isEmpty) {
      final centerLat = _pts.map((p) => p.latitude).reduce((a, b) => a + b) / _pts.length;
      final centerLng = _pts.map((p) => p.longitude).reduce((a, b) => a + b) / _pts.length;
      label = await _NominatimService.reverse(centerLat, centerLng);
    }
    if (mounted) setState(() => _finishing = false);
    widget.onComplete(_pts, label);
  }

  String get _statusText {
    if (_locating) return 'Getting your GPS location...';
    if (_detecting) return '🌱 CropO detecting field boundary...';
    if (_isDragging) return 'Drag to fine-tune point position';
    if (_autoDetectMode) return '🎯 Tap anywhere inside your field to auto-detect boundary';
    if (_pts.isEmpty) return '✨ Tap "Auto-detect" (bottom-left) or tap map corners manually';
    if (_pts.length < _minPoints) {
      final rem = _minPoints - _pts.length;
      return 'Add $rem more point${rem > 1 ? "s" : ""} (${_pts.length} added)';
    }
    return '${_pts.length} points · tap to add more or drag to adjust';
  }

  bool get _canFinish => _pts.length >= _minPoints;

  // ── Marker ────────────────────────────────────────────────────────────

  Marker _buildMarker(int idx, LatLng pt) {
    final isFirst = idx == 0;
    final isDraggingThis = _draggingIndex == idx;
    final baseColor = isFirst ? const Color(0xFF2E7D32) : AppColors.accent;
    final markerSize = isDraggingThis ? 52.0 : 36.0;

    Widget dotWidget = GestureDetector(
      behavior: HitTestBehavior.opaque,
      onPanStart: (_) =>
          setState(() { _draggingIndex = idx; _isDragging = true; }),
      onPanUpdate: (details) {
        if (_draggingIndex != idx) return;
        final RenderBox? mapBox =
            _mapKey.currentContext?.findRenderObject() as RenderBox?;
        if (mapBox == null) return;
        final local = mapBox.globalToLocal(details.globalPosition);
        final newLatLng =
            _mapCtrl.camera.pointToLatLng(Point(local.dx, local.dy));
        setState(() {
          final updated = List<LatLng>.from(_pts);
          updated[idx] = newLatLng;
          _pts = updated;
        });
      },
      onPanEnd: (_) =>
          setState(() { _draggingIndex = null; _isDragging = false; }),
      child: Center(
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 150),
          curve: Curves.easeOut,
          width: markerSize,
          height: markerSize,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: isDraggingThis ? Colors.white : baseColor,
            border: Border.all(
              color: isDraggingThis ? baseColor : Colors.white,
              width: isDraggingThis ? 3 : 2.5,
            ),
            boxShadow: [
              BoxShadow(
                color: baseColor.withOpacity(isDraggingThis ? 0.75 : 0.45),
                blurRadius: isDraggingThis ? 22 : 10,
                spreadRadius: isDraggingThis ? 5 : 2,
              ),
              if (isDraggingThis)
                const BoxShadow(
                    color: Colors.black38,
                    blurRadius: 12,
                    offset: Offset(0, 5)),
            ],
          ),
          child: Center(
            child: isDraggingThis
                ? Icon(Icons.open_with,
                    color: baseColor, size: markerSize * 0.42)
                : TX(
                    '${idx + 1}',
                    style: TextStyle(
                        color: Colors.white,
                        fontSize: markerSize * 0.30,
                        fontWeight: FontWeight.w900,
                        height: 1),
                  ),
          ),
        ),
      ),
    );

    if (!isDraggingThis) {
      dotWidget = AnimatedBuilder(
        animation: _pulse,
        builder: (_, child) => Transform.translate(
          offset: Offset(0, -3 + 6 * (1 - _pulse.value)),
          child: Stack(alignment: Alignment.center, children: [
            Container(
              width: markerSize + 18,
              height: markerSize + 18,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                border: Border.all(
                  color: baseColor.withOpacity(0.35 * _pulse.value),
                  width: 1.5,
                ),
              ),
            ),
            Container(
              width: markerSize + 10,
              height: markerSize + 10,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: baseColor.withOpacity(0.08 * _pulse.value),
              ),
            ),
            child!,
          ]),
        ),
        child: dotWidget,
      );
    }

    if (idx < _dotAnim.length) {
      return Marker(
        point: pt,
        width: markerSize + 40,
        height: markerSize + 40,
        child: AnimatedBuilder(
          animation: _dotAnim[idx],
          builder: (_, child) =>
              Transform.scale(scale: _dotAnim[idx].value, child: child),
          child: dotWidget,
        ),
      );
    }

    return Marker(
        point: pt,
        width: markerSize + 40,
        height: markerSize + 40,
        child: dotWidget);
  }

  // ── Search bar widget ─────────────────────────────────────────────────

  Widget _buildSearchBar() {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        // Input pill
        Container(
          height: 52,
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            boxShadow: [
              BoxShadow(
                  color: Colors.black.withOpacity(0.20),
                  blurRadius: 18,
                  offset: const Offset(0, 4)),
            ],
          ),
          child: Row(children: [
            const SizedBox(width: 14),
            AnimatedSwitcher(
              duration: const Duration(milliseconds: 250),
              child: (_searching || _resolvingLink)
                  ? const SizedBox(
                      key: ValueKey('spin'),
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(
                          strokeWidth: 2.2, color: AppColors.primary),
                    )
                  : Icon(
                      key: const ValueKey('icon'),
                      Icons.search_rounded,
                      color: _searchActive
                          ? AppColors.primary
                          : Colors.grey.shade500,
                      size: 22,
                    ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: TextField(
                controller: _searchCtrl,
                focusNode: _searchFocus,
                onChanged: _onSearchChanged,
                style: const TextStyle(
                    fontSize: 15,
                    fontWeight: FontWeight.w600,
                    color: Color(0xFF111111)),
                decoration: InputDecoration(
                  hintText: tr('Search place, paste coordinates, or a Maps link...'),
                  hintStyle: TextStyle(
                      fontSize: 14,
                      color: Colors.grey.shade400,
                      fontWeight: FontWeight.w500),
                  border: InputBorder.none,
                  isDense: true,
                  contentPadding: EdgeInsets.zero,
                ),
                textInputAction: TextInputAction.search,
                onSubmitted: (v) => _onSearchChanged(v),
              ),
            ),
            // Clear button
            AnimatedOpacity(
              opacity: _searchCtrl.text.isNotEmpty ? 1.0 : 0.0,
              duration: const Duration(milliseconds: 180),
              child: GestureDetector(
                onTap: _clearSearch,
                child: Padding(
                  padding: const EdgeInsets.only(right: 8),
                  child: Container(
                    width: 26,
                    height: 26,
                    decoration: BoxDecoration(
                        color: Colors.grey.shade200, shape: BoxShape.circle),
                    child: Icon(Icons.close_rounded,
                        size: 14, color: Colors.grey.shade600),
                  ),
                ),
              ),
            ),
            // GPS location button
            GestureDetector(
              onTap: _useMyLocation,
              child: Container(
                width: 36,
                height: 36,
                margin: const EdgeInsets.only(right: 8),
                decoration: BoxDecoration(
                  color: AppColors.greenLight,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: _locating
                    ? const Padding(
                        padding: EdgeInsets.all(9),
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: AppColors.primary),
                      )
                    : const Icon(Icons.my_location_rounded,
                        color: AppColors.primary, size: 18),
              ),
            ),
          ]),
        ),

        // Suggestions dropdown
        AnimatedSize(
          duration: const Duration(milliseconds: 220),
          curve: Curves.easeOut,
          child: (!_searchActive && _suggestions.isEmpty && !_searching && !_resolvingLink)
              ? const SizedBox.shrink()
              : Container(
                  margin: const EdgeInsets.only(top: 6),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(16),
                    boxShadow: [
                      BoxShadow(
                          color: Colors.black.withOpacity(0.14),
                          blurRadius: 20,
                          offset: const Offset(0, 6)),
                    ],
                  ),
                  child: ClipRRect(
                    borderRadius: BorderRadius.circular(16),
                    child: _resolvingLink
                        ? Padding(
                            padding: const EdgeInsets.symmetric(
                                vertical: 20, horizontal: 16),
                            child: Row(children: [
                              const SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2.2, color: AppColors.primary),
                              ),
                              const SizedBox(width: 12),
                              Expanded(
                                child: TX('Reading location from link…',
                                    style: TextStyle(
                                        fontSize: 13.5,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.grey.shade600)),
                              ),
                            ]),
                          )
                        : _searching && _suggestions.isEmpty
                        ? const Padding(
                            padding: EdgeInsets.symmetric(vertical: 20),
                            child: Center(
                              child: SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2.5,
                                    color: AppColors.primary),
                              ),
                            ),
                          )
                        : ListView.separated(
                            padding:
                                const EdgeInsets.symmetric(vertical: 6),
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            itemCount: _suggestions.length + 1,
                            separatorBuilder: (_, __) => Divider(
                                height: 1,
                                color: Colors.grey.shade100,
                                indent: 52,
                                endIndent: 16),
                            itemBuilder: (ctx, i) {
                              // First item: Use My Location
                              if (i == 0) {
                                return InkWell(
                                  onTap: _useMyLocation,
                                  splashColor: AppColors.greenLight,
                                  highlightColor:
                                      AppColors.greenLight.withOpacity(0.5),
                                  child: Padding(
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 14, vertical: 12),
                                    child: Row(children: [
                                      Container(
                                        width: 34,
                                        height: 34,
                                        decoration: BoxDecoration(
                                          color: AppColors.primary
                                              .withOpacity(0.12),
                                          borderRadius:
                                              BorderRadius.circular(9),
                                        ),
                                        child: const Icon(
                                            Icons.my_location_rounded,
                                            color: AppColors.primary,
                                            size: 18),
                                      ),
                                      const SizedBox(width: 12),
                                      const Expanded(
                                        child: Column(
                                            crossAxisAlignment:
                                                CrossAxisAlignment.start,
                                            children: [
                                          TX('Use My Current Location',
                                              style: TextStyle(
                                                  fontSize: 14,
                                                  fontWeight: FontWeight.w700,
                                                  color: AppColors.primary)),
                                          SizedBox(height: 2),
                                          TX('Navigate map to your GPS position',
                                              style: TextStyle(
                                                  fontSize: 13,
                                                  color: Color(0xFF888888),
                                                  fontWeight:
                                                      FontWeight.w500)),
                                        ]),
                                      ),
                                      const Icon(Icons.arrow_forward_ios_rounded,
                                          size: 12, color: AppColors.primary),
                                    ]),
                                  ),
                                );
                              }
                              final p = _suggestions[i - 1];
                              return _SuggestionTile(
                                  place: p, onTap: () => _selectPlace(p));
                            },
                          ),
                  ),
                ),
        ),
      ],
    );
  }

  // ── Build ─────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.of(context).padding.top;

    return Scaffold(
      body: Stack(children: [

        // ── Map ──────────────────────────────────────────────────────
        FlutterMap(
          key: _mapKey,
          mapController: _mapCtrl,
          options: MapOptions(
            initialCenter: _gpsCenter,
            initialZoom: 18,
            minZoom: 4,
            maxZoom: 22,
            onTap: _onTap,
            interactionOptions: InteractionOptions(
              flags: _isDragging
                  ? InteractiveFlag.none
                  : InteractiveFlag.all,
              pinchZoomThreshold: 0.1,
              scrollWheelVelocity: 0.005,
              rotationThreshold: 5.0,
              pinchMoveThreshold: 5.0,
            ),
          ),
          children: [
            TileLayer(
              // Hybrid: satellite imagery (needed to see actual field
              // boundaries/crop rows while drawing) PLUS road, area, and
              // landmark labels on top — plain "lyrs=s" satellite had no
              // names on it at all, making it hard to tell which farm/area
              // you're actually looking at while registering a plot.
              urlTemplate:
                  'http://mt1.google.com/vt/lyrs=y&x={x}&y={y}&z={z}',
              tileProvider: cropoMapTileProvider(),
              maxZoom: 22,
              panBuffer: 2,
            ),
            if (_pts.length >= 3)
              PolygonLayer(polygons: [
                Polygon(
                  points: _pts,
                  color: AppColors.accent.withOpacity(0.18),
                  borderColor: AppColors.accent,
                  borderStrokeWidth: 2.5,
                ),
              ]),
            if (_pts.length >= 2)
              PolylineLayer(polylines: [
                Polyline(
                  points: [..._pts, _pts.first],
                  color: AppColors.accent.withOpacity(0.85),
                  strokeWidth: 2,
                  isDotted: true,
                ),
              ]),

            // Navigation guide: a separate dotted line from the farmer's
            // latest GPS position to the selected/search pin. This is a
            // straight-line field guide, not a road-routing service.
            if (_currentGpsLocation != null && _searchResultPin != null)
              PolylineLayer(polylines: [
                Polyline(
                  points: [_currentGpsLocation!, _searchResultPin!],
                  color: const Color(0xFF1565C0),
                  strokeWidth: 4,
                  isDotted: true,
                ),
              ]),

            MarkerLayer(
              markers: [
                // Search-result pin — drawn first so the polygon's own
                // vertex markers layer on top of it if they end up at
                // the same spot, rather than hiding behind it.
                if (_currentGpsLocation != null)
                  Marker(
                    point: _currentGpsLocation!,
                    width: 34, height: 34,
                    child: Container(
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: const Color(0xFF1565C0),
                        border: Border.all(color: Colors.white, width: 3),
                        boxShadow: const [
                          BoxShadow(color: Colors.black38, blurRadius: 7),
                        ],
                      ),
                      child: const Icon(Icons.my_location, color: Colors.white, size: 17),
                    ),
                  ),
                if (_searchResultPin != null)
                  Marker(
                    point: _searchResultPin!,
                    width: 44, height: 44,
                    // bottomCenter, not the flutter_map default of
                    // center — Icons.location_on's visual pointer tip
                    // sits at the bottom of its bounding box, so the
                    // coordinate needs to align there too, or the pin
                    // would appear to float above the real spot rather
                    // than pointing down at it.
                    alignment: Alignment.bottomCenter,
                    child: const Icon(Icons.location_on, color: Color(0xFFEA4335), size: 44,
                        shadows: [Shadow(color: Colors.black26, blurRadius: 4, offset: Offset(0, 2))]),
                  ),
                ..._pts.asMap().entries.map((e) => _buildMarker(e.key, e.value)),
              ],
            ),
          ],
        ),

        // Top + bottom gradient scrim
        IgnorePointer(
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withOpacity(0.5),
                  Colors.transparent,
                  Colors.black.withOpacity(0.65),
                ],
                stops: const [0, 0.35, 1],
              ),
            ),
          ),
        ),

        // ── Search bar — always on top ────────────────────────────────
        Positioned(
          top: topPad + 10,
          left: 16,
          right: 16,
          child: _buildSearchBar(),
        ),

        // ── Info card (below search, hidden when search is active) ────
        Positioned(
          top: topPad + 72,
          left: 20,
          right: 20,
          child: AnimatedOpacity(
            opacity: _searchActive ? 0.0 : 1.0,
            duration: const Duration(milliseconds: 200),
            child: IgnorePointer(
              ignoring: _searchActive,
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.72),
                  borderRadius: BorderRadius.circular(22),
                  border: Border.all(
                      color: AppColors.accent.withOpacity(0.35), width: 1),
                  boxShadow: [
                    BoxShadow(
                        color: Colors.black.withOpacity(0.3),
                        blurRadius: 20),
                  ],
                ),
                child: Row(children: [
                  Container(
                    width: 36,
                    height: 36,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: _canFinish
                          ? AppColors.primary.withOpacity(0.2)
                          : Colors.white.withOpacity(0.1),
                    ),
                    child: Icon(
                      _isDragging
                          ? Icons.open_with
                          : (_canFinish
                              ? Icons.check_circle_outline
                              : Icons.touch_app_outlined),
                      color: _canFinish ? AppColors.accent : Colors.white70,
                      size: 18,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                      TX(widget.title,
                          style: const TextStyle(
                              fontSize: 15,
                              fontWeight: FontWeight.w900,
                              color: Colors.white,
                              letterSpacing: 0.3)),
                      const SizedBox(height: 2),
                      TX(_statusText,
                          style: TextStyle(
                              fontSize: 13,
                              fontWeight: FontWeight.w600,
                              color: Colors.white.withOpacity(0.7))),
                    ]),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: _canFinish
                          ? AppColors.primary.withOpacity(0.25)
                          : Colors.white.withOpacity(0.1),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                          color: _canFinish
                              ? AppColors.accent.withOpacity(0.5)
                              : Colors.white24),
                    ),
                    child: Text(
                      '${_pts.length}${tr(' pts')}',
                      style: TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w900,
                          color: _canFinish
                              ? AppColors.accent
                              : Colors.white60),
                    ),
                  ),
                ]),
              ),
            ),
          ),
        ),

        // Distance to the selected field pin. The value is calculated
        // with Geolocator.distanceBetween() from the latest GPS fix.
        if (_pinDistanceMeters != null && _searchResultPin != null && !_searchActive)
          Positioned(
            top: topPad + 150,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: Center(
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 9),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.94),
                    borderRadius: BorderRadius.circular(22),
                    boxShadow: const [
                      BoxShadow(color: Colors.black26, blurRadius: 12, offset: Offset(0, 3)),
                    ],
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(Icons.directions_walk_rounded, color: Color(0xFF1565C0), size: 19),
                      const SizedBox(width: 7),
                      Text(
                        '${_formatDistance(_pinDistanceMeters!)} to pinned point',
                        style: const TextStyle(
                          color: Color(0xFF123A63),
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),

        // GPS spinner
        if (_locating)
          Positioned(
            top: 180,
            left: 0,
            right: 0,
            child: Center(
              child: Container(
                padding: const EdgeInsets.symmetric(
                    horizontal: 20, vertical: 12),
                decoration: BoxDecoration(
                  color: Colors.black.withOpacity(0.7),
                  borderRadius: BorderRadius.circular(24),
                ),
                child: const Row(mainAxisSize: MainAxisSize.min, children: [
                  SizedBox(
                      width: 16,
                      height: 16,
                      child: CircularProgressIndicator(
                          strokeWidth: 2, color: Colors.white)),
                  SizedBox(width: 10),
                  TX('Locking GPS...',
                      style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w700,
                          fontSize: 14)),
                ]),
              ),
            ),
          ),

        // Drag hint
        if (_pts.isNotEmpty && !_isDragging && !_searchActive)
          Positioned(
            top: 200,
            left: 0,
            right: 0,
            child: IgnorePointer(
              child: Center(
                child: AnimatedBuilder(
                  animation: _pulse,
                  builder: (_, __) => Opacity(
                    opacity: _pulse.value * 0.85,
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 18, vertical: 10),
                      decoration: BoxDecoration(
                        color: const Color(0xFF1B5E20).withOpacity(0.88),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                            color: AppColors.accent.withOpacity(0.5)),
                      ),
                      child: const Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                        Icon(Icons.open_with, color: Colors.white, size: 14),
                        SizedBox(width: 8),
                        TX('Hold & drag any point to adjust',
                            style: TextStyle(
                                color: Colors.white,
                                fontWeight: FontWeight.w700,
                                fontSize: 14)),
                      ]),
                    ),
                  ),
                ),
              ),
            ),
          ),

        // Right-side FABs
        if (!kIsWeb)
          Positioned(
            bottom: 185,
            right: 18,
            child: Column(children: [
              _iconBtn(
                  icon: Icons.my_location,
                  color: AppColors.primary,
                  onTap: () => _mapCtrl.move(_gpsCenter, 18)),
              const SizedBox(height: 10),
              _iconBtn(
                  icon: Icons.undo,
                  color: _pts.isEmpty
                      ? Colors.grey.shade400
                      : Colors.orange.shade700,
                  onTap: _pts.isEmpty ? null : _undoLast),
            ]),
          ),

        // ── Auto-detect button ──────────────────────────────────────────
        Positioned(
          bottom: 185,
          left: 18,
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            // Error chip
            if (_detectError != null)
              Container(
                constraints: const BoxConstraints(maxWidth: 230),
                margin: const EdgeInsets.only(bottom: 8),
                padding: const EdgeInsets.symmetric(
                    horizontal: 12, vertical: 8),
                decoration: BoxDecoration(
                  color: Colors.red.shade800.withOpacity(0.93),
                  borderRadius: BorderRadius.circular(12),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const TX('⚠️', style: TextStyle(fontSize: 14)),
                    const SizedBox(width: 6),
                    Flexible(child: TX(_detectError!,
                        style: const TextStyle(
                            color: Colors.white, fontSize: 13,
                            fontWeight: FontWeight.w600, height: 1.4),
                        maxLines: 5)),
                  ],
                ),
              ),
            // Auto-detect toggle button
            GestureDetector(
              onTap: _detecting
                  ? null
                  : () => setState(() {
                    _autoDetectMode = !_autoDetectMode;
                    _detectError    = null;
                  }),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 220),
                padding: const EdgeInsets.symmetric(
                    horizontal: 14, vertical: 10),
                decoration: BoxDecoration(
                  gradient: _autoDetectMode
                      ? const LinearGradient(colors: [
                          Color(0xFF6A1B9A), Color(0xFF9C27B0)])
                      : LinearGradient(colors: [
                          Colors.black.withOpacity(0.80),
                          Colors.black.withOpacity(0.70),
                        ]),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                    color: _autoDetectMode
                        ? const Color(0xFFCE93D8)
                        : Colors.white.withOpacity(0.20),
                    width: 1.5,
                  ),
                  boxShadow: [
                    BoxShadow(
                      color: (_autoDetectMode
                          ? const Color(0xFF9C27B0)
                          : Colors.black).withOpacity(0.35),
                      blurRadius: 10, offset: const Offset(0, 4),
                    ),
                  ],
                ),
                child: _detecting
                    ? const SizedBox(width: 20, height: 20,
                        child: CircularProgressIndicator(
                            color: Colors.white, strokeWidth: 2))
                    : Row(mainAxisSize: MainAxisSize.min, children: [
                        TX(_autoDetectMode ? '🎯' : '✨',
                            style: const TextStyle(fontSize: 16)),
                        const SizedBox(width: 6),
                        TX(
                          _autoDetectMode
                              ? 'Tap your field'
                              : 'Auto-detect',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 14,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ]),
              ),
            ),
          ]),
        ),

        // Detecting overlay
        if (_detecting)
          IgnorePointer(
            child: Container(
              color: Colors.black.withOpacity(0.35),
              child: Center(
                child: Container(
                  padding: const EdgeInsets.all(24),
                  decoration: BoxDecoration(
                    color: Colors.black.withOpacity(0.80),
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const CircularProgressIndicator(
                        color: Color(0xFF9C27B0), strokeWidth: 3),
                    const SizedBox(height: 14),
                    const TX('Detecting field boundary…',
                        style: TextStyle(color: Colors.white,
                            fontWeight: FontWeight.w700, fontSize: 14)),
                    const SizedBox(height: 4),
                    TX('CropO analysis in progress',
                        style: TextStyle(color: Colors.white.withOpacity(0.6),
                            fontSize: 13)),
                  ]),
                ),
              ),
            ),
          ),

        // Bottom controls
        Positioned(
          bottom: 28,
          left: 20,
          right: 20,
          child: Column(children: [
            Row(children: [
              Expanded(child: _ghostBtn('Reset', _reset)),
              const SizedBox(width: 12),
              Expanded(child: _ghostBtn('Back', widget.onBack)),
            ]),
            const SizedBox(height: 12),
            SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                onPressed: (_canFinish && !_finishing) ? _finish : null,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _canFinish
                      ? AppColors.primary
                      : const Color(0xFF333333),
                  foregroundColor: _canFinish
                      ? Colors.white
                      : const Color(0xFF666666),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(32)),
                  padding: const EdgeInsets.symmetric(vertical: 20),
                  elevation: _canFinish ? 6 : 0,
                  shadowColor: AppColors.primary.withOpacity(0.4),
                ),
                child: _finishing
                    ? const SizedBox(
                        width: 20, height: 20,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : Row(
                    mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                  TX(
                    _canFinish
                        ? 'Confirm Plot  ·  ${_pts.length} points'
                        : 'Add at least $_minPoints points',
                    style: const TextStyle(
                        fontWeight: FontWeight.w900, fontSize: 15),
                  ),
                  if (_canFinish) ...const [
                    SizedBox(width: 10),
                    Icon(Icons.check_circle, size: 20),
                  ],
                ]),
              ),
            ),
          ]),
        ),
      ]),
    );
  }

  // ── Helper widgets ────────────────────────────────────────────────────

  Widget _iconBtn({
    required IconData icon,
    required Color color,
    VoidCallback? onTap,
    Color? bg,
  }) =>
      GestureDetector(
        onTap: onTap,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 180),
          width: 48,
          height: 48,
          decoration: BoxDecoration(
            color: bg ?? Colors.white,
            borderRadius: BorderRadius.circular(14),
            boxShadow: [
              BoxShadow(
                  color: Colors.black.withOpacity(0.2), blurRadius: 10),
            ],
          ),
          child: Icon(icon, color: color, size: 22),
        ),
      );

  Widget _ghostBtn(String label, VoidCallback onTap) => GestureDetector(
        onTap: onTap,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 18),
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.12),
            borderRadius: BorderRadius.circular(22),
            border: Border.all(color: Colors.white24),
          ),
          alignment: Alignment.center,
          child: TX(label.toUpperCase(),
              style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w900,
                  color: Colors.white,
                  letterSpacing: 1.5)),
        ),
      );
}

// ─── Suggestion tile ──────────────────────────────────────────────────────

class _SuggestionTile extends StatelessWidget {
  final _PlaceResult place;
  final VoidCallback onTap;

  const _SuggestionTile({required this.place, required this.onTap});

  @override
  Widget build(BuildContext context) {
    return InkWell(
      onTap: onTap,
      splashColor: AppColors.greenLight,
      highlightColor: AppColors.greenLight.withOpacity(0.5),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        child: Row(children: [
          Container(
            width: 34,
            height: 34,
            decoration: BoxDecoration(
              color: AppColors.greenLight,
              borderRadius: BorderRadius.circular(9),
            ),
            child: const Icon(Icons.location_on_rounded,
                color: AppColors.primary, size: 18),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
              TX(
                place.shortName,
                style: const TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: Color(0xFF111111)),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              const SizedBox(height: 2),
              TX(
                place.displayName,
                style: TextStyle(
                    fontSize: 13,
                    color: Colors.grey.shade500,
                    fontWeight: FontWeight.w500),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ]),
          ),
          const SizedBox(width: 6),
          Icon(Icons.north_west_rounded,
              size: 14, color: Colors.grey.shade400),
        ]),
      ),
    );
  }
}
