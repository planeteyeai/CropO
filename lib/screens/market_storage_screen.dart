import 'dart:convert';
import 'dart:math' show sqrt, sin, cos, atan2, pi;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import '../constants/app_strings.dart';
import 'package:flutter/services.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../config/app_env.dart';
import '../constants/app_constants.dart';
import '../services/api_service.dart';
import 'farmer_rack_booking_screen.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  MARKET & STORAGE FINDER  —  powered by OpenStreetMap / Overpass API
//  No API key required. Completely free.
// ═══════════════════════════════════════════════════════════════════════════

class PlaceResult {
  final String placeId, name, address;
  final double lat, lng;
  final List<String> types;
  final bool?   openNow;
  final double? rating;
  final String? photoRef;
  final String? phone;
  final String? capacity;
  final String? storageType;

  const PlaceResult({
    required this.placeId, required this.name, required this.address,
    required this.lat, required this.lng, this.types = const [],
    this.openNow, this.rating, this.photoRef,
    this.phone, this.capacity, this.storageType,
  });

  double distanceKm(double lat2, double lng2) {
    const r = 6371.0;
    final dL = (lat2 - lat) * pi / 180;
    final dN = (lng2 - lng) * pi / 180;
    final a = sin(dL/2)*sin(dL/2) +
        cos(lat*pi/180)*cos(lat2*pi/180)*sin(dN/2)*sin(dN/2);
    return r * 2 * atan2(sqrt(a), sqrt(1-a));
  }
}

// ── Google Places Nearby Search service ──────────────────────────────────
class _PlacesService {
  static String get _key => AppEnv.googlePlacesApiKey;

  // Maps our category label → Google Places keyword
  static String _keyword(String category) {
    switch (category) {
      case 'Warehouse':     return 'warehouse storage godown';
      case 'Cold Storage':  return 'cold storage refrigerated';
      case 'Grain Storage': return 'grain storage silo godown';
      case 'Mandi / APMC':  return 'APMC mandi market';
      case 'Fertilizer':    return 'fertilizer krishi agro seeds';
      case 'Transport':     return 'agricultural transport logistics carrier';
      default:              return 'warehouse cold storage mandi godown agro';
    }
  }

  static Future<List<PlaceResult>> search(
      double lat, double lng, int radiusM, String category,
      {String customKeyword = ''}) async {
    if (_key.isEmpty) throw Exception('Google Places API key not set in .env');

    final keyword = customKeyword.isNotEmpty ? customKeyword : _keyword(category);
    final uri = Uri.https('maps.googleapis.com',
        '/maps/api/place/nearbysearch/json', {
      'location':   '$lat,$lng',
      'radius':     '$radiusM',
      'keyword':    keyword,
      'key':        _key,
    });

    final r = await http.get(uri).timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) throw Exception('Places API: HTTP ${r.statusCode}');

    final j = jsonDecode(r.body) as Map<String, dynamic>;
    final status = j['status'] as String? ?? '';
    if (status == 'REQUEST_DENIED') {
      throw Exception('API key rejected: ${j['error_message'] as String? ?? status}');
    }
    if (status == 'ZERO_RESULTS') return [];
    if (status != 'OK') throw Exception('Places API: $status');

    final raw = j['results'] as List? ?? [];
    return raw.map((e) {
      final el    = e as Map<String, dynamic>;
      final loc   = (el['geometry'] as Map)['location'] as Map;
      final hours = el['opening_hours'] as Map?;
      final photos = el['photos'] as List?;
      return PlaceResult(
        placeId:     el['place_id']  as String? ?? '',
        name:        el['name']      as String? ?? 'Unknown',
        address:     el['vicinity']  as String? ?? '',
        lat:         (loc['lat'] as num).toDouble(),
        lng:         (loc['lng'] as num).toDouble(),
        types:       (el['types'] as List?)?.map((t) => t.toString()).toList() ?? [],
        openNow:     hours?['open_now'] as bool?,
        rating:      (el['rating'] as num?)?.toDouble(),
        photoRef:    photos?.isNotEmpty == true
            ? (photos!.first as Map)['photo_reference'] as String? : null,
      );
    }).toList()
      ..sort((a, b) => a.distanceKm(lat, lng).compareTo(b.distanceKm(lat, lng)));
  }
}


// ── OSM Overpass — finds warehouses, mandis, cold storage near a location ──
class _OverpassService {
  static const _endpoints = [
    'https://overpass-api.de/api/interpreter',
    'https://overpass.kumi.systems/api/interpreter',
    'https://maps.mail.ru/osm/tools/overpass/api/interpreter',
  ];

  static String _nameKw(String keyword) {
    switch (keyword) {
      case 'Warehouse':     return 'warehouse|godown|storage|stor|shed';
      case 'Cold Storage':  return 'cold|refrigerat|chilll';
      case 'Grain Storage': return 'grain|silo|godown|dal.mill|rice.mill';
      case 'Mandi / APMC':  return 'mandi|apmc|krishi|market|bazar|sabzi';
      case 'Fertilizer':    return 'fertilizer|fertiliser|krishi|agro|seeds|nursery';
      case 'Transport':     return 'transport|logistics|carrier|truck|freight';
      default:              return 'warehouse|godown|storage|mandi|agro';
    }
  }

  static String _buildQuery(double lat, double lng, double radiusM, String keyword) {
    final r   = radiusM.round();
    final kw  = _nameKw(keyword);
    return '[out:json][timeout:28];'
        '('
        'node["building"="warehouse"](around:$r,$lat,$lng);'
        'way["building"="warehouse"](around:$r,$lat,$lng);'
        'node["amenity"="marketplace"](around:$r,$lat,$lng);'
        'way["amenity"="marketplace"](around:$r,$lat,$lng);'
        'node["man_made"="silo"](around:$r,$lat,$lng);'
        'way["man_made"="silo"](around:$r,$lat,$lng);'
        'node["shop"="agrarian"](around:$r,$lat,$lng);'
        'way["shop"="agrarian"](around:$r,$lat,$lng);'
        'node["name"~"$kw",i](around:$r,$lat,$lng);'
        'way["name"~"$kw",i](around:$r,$lat,$lng);'
        ');'
        'out center tags 50;';
  }

  static Future<List<PlaceResult>> search(
      double lat, double lng, double radiusM, String keyword) async {
    final q    = _buildQuery(lat, lng, radiusM, keyword);

    Object? lastErr;
    for (final ep in _endpoints) {
      try {
        // Use GET (not POST) — GET requests have no CORS preflight on web.
        // Overpass supports GET via ?data= query parameter.
        final uri = Uri.parse(ep).replace(queryParameters: {'data': q});
        final r = await http.get(uri,
            headers: {'Accept': 'application/json'})
            .timeout(const Duration(seconds: 30));
        if (r.statusCode != 200) continue;
        final j     = jsonDecode(r.body) as Map<String, dynamic>;
        final elems = j['elements'] as List? ?? [];
        if (elems.isEmpty) continue;
        return _parse(elems, lat, lng);
      } catch (e) {
        lastErr = e;
      }
    }
    throw lastErr ?? Exception('Could not reach Overpass — check your connection');
  }

  static List<PlaceResult> _parse(List elems, double fLat, double fLng) {
    final seen = <String>{};
    final out  = <PlaceResult>[];

    for (final el in elems) {
      final tags = (el['tags'] as Map?)?.cast<String, dynamic>() ?? {};
      final name = ((tags['name'] ?? tags['operator'] ?? tags['brand'] ?? '') as String).trim();
      if (name.isEmpty) continue;

      final id = '${el["type"]}_${el["id"]}';
      if (!seen.add(id)) continue;

      double? eLat, eLng;
      if (el['type'] == 'node') {
        eLat = (el['lat'] as num?)?.toDouble();
        eLng = (el['lon'] as num?)?.toDouble();
      } else {
        eLat = (el['center']?['lat'] as num?)?.toDouble();
        eLng = (el['center']?['lon'] as num?)?.toDouble();
      }
      if (eLat == null || eLng == null) continue;

      final city   = (tags['addr:city'] ?? tags['addr:town'] ?? tags['addr:district'] ?? '') as String;
      final street = (tags['addr:street'] ?? '') as String;
      final addr   = [street, city].where((s) => s.isNotEmpty).join(', ');

      out.add(PlaceResult(
        placeId:     id,
        name:        name,
        address:     addr.isNotEmpty ? addr : 'OpenStreetMap',
        lat:         eLat,
        lng:         eLng,
        types: [
          if (tags['building'] != null) tags['building'] as String,
          if (tags['amenity']  != null) tags['amenity']  as String,
          if (tags['man_made'] != null) tags['man_made'] as String,
          if (tags['shop']     != null) tags['shop']     as String,
        ],
        phone:       tags['phone']        as String?,
        capacity:    tags['capacity']     as String?,
        storageType: (tags['cold_storage:type'] ?? tags['storage:type']) as String?,
      ));
    }

    out.sort((a, b) =>
        a.distanceKm(fLat, fLng).compareTo(b.distanceKm(fLat, fLng)));
    return out;
  }
}
class _PlaceCat {
  final String label, emoji, keyword;
  const _PlaceCat(this.label, this.emoji, this.keyword);
}

const _kCats = [
  _PlaceCat('All',           '🏭', 'All'),
  _PlaceCat('Warehouse',     '📦', 'Warehouse'),
  _PlaceCat('Cold Storage',  '❄️', 'Cold Storage'),
  _PlaceCat('Grain Storage', '🌾', 'Grain Storage'),
  _PlaceCat('Mandi / APMC',  '🛒', 'Mandi / APMC'),
  _PlaceCat('Fertilizer',    '🌱', 'Fertilizer'),
  _PlaceCat('Transport',     '🚛', 'Transport'),
];

// ═══════════════════════════════════════════════════════════════════════════
class MarketStorageScreen extends StatefulWidget {
  final double fieldLat, fieldLon;
  final String fieldName;
  const MarketStorageScreen({super.key, required this.fieldLat,
      required this.fieldLon, required this.fieldName});
  @override
  State<MarketStorageScreen> createState() => _MarketStorageScreenState();
}

class _MarketStorageScreenState extends State<MarketStorageScreen>
    with SingleTickerProviderStateMixin {

  final _searchCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();
  late  AnimationController _entryCtrl;

  final int               _catIdx   = 0;
  List<PlaceResult> _results  = [];
  bool              _loading  = false;
  String?           _error;
  int               _radius   = 20;

  // Registered warehouses from cropO backend
  List<Map<String,dynamic>> _regWarehouses = [];
  bool _regLoading = true;
  int _notifCount = 0;

  MarketHistoryResult? _history;
  bool                 _histLoading = true;
  String?              _histError;
  int                  _histDays    = 7;

  @override
  void initState() {
    super.initState();
    _entryCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 700))..forward();
    _fetchPlaces();
    _fetchHistory();
    _fetchRegisteredWarehouses();
    _loadNotifCount();
  }

  Future<void> _loadNotifCount() async {
    try {
      final list = await ApiService.getFarmerNotifications();
      final unread = list.where((n) => n['is_read'] == false).length;
      if (mounted) setState(() => _notifCount = unread);
    } catch (_) {}
  }

  void _showFarmerNotificationsSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _FarmerNotificationsSheet(
        onRead: () => _loadNotifCount()),
    );
  }

  Future<void> _fetchRegisteredWarehouses({String? search}) async {
    if (mounted) setState(() => _regLoading = true);
    try {
      // Uses the hosted backend. NOTE: /api/farmers/warehouse/list/ must be
      // deployed there for this to return data (it returns empty until then).
      final base = AppEnv.apiBaseUrl;
      final q = (search ?? '').trim();
      final uri = Uri.parse('$base/api/farmers/warehouse/list/'
          '${q.isNotEmpty ? '?search=${Uri.encodeQueryComponent(q)}' : ''}');
      final r = await http.get(
        uri,
        headers: {
          'Accept': 'application/json',
          if (ApiService.accessToken != null)
            'Authorization': 'Bearer ${ApiService.accessToken}',
        },
      ).timeout(const Duration(seconds: 15));
      if (r.statusCode == 200) {
        final j = jsonDecode(r.body);
        List<Map<String,dynamic>> list = [];
        if (j is List) {
          list = j.map((e) => Map<String,dynamic>.from(e as Map)).toList();
        } else if (j is Map && j['data'] is List) {
          list = (j['data'] as List).map((e) => Map<String,dynamic>.from(e as Map)).toList();
        } else if (j is Map && j['results'] is List) {
          list = (j['results'] as List).map((e) => Map<String,dynamic>.from(e as Map)).toList();
        }
        if (mounted) setState(() { _regWarehouses = list; _regLoading = false; });
      } else {
        if (mounted) setState(() => _regLoading = false);
      }
    } catch (_) {
      if (mounted) setState(() => _regLoading = false);
    }
  }

  @override
  void dispose() {
    _entryCtrl.dispose();
    _searchCtrl.dispose();
    _scrollCtrl.dispose();
    super.dispose();
  }

  Future<void> _fetchHistory({String? cropOverride}) async {
    final raw  = (cropOverride ?? widget.fieldName).toLowerCase();
    final crop = raw.replaceAll(RegExp(r'[0-9 ]'), '').trim();
    setState(() { _histLoading = true; _histError = null; });
    try {
      final res = await MarketHistoryService.fetchHistory(
          crop: crop.isNotEmpty ? crop : 'tomato', days: _histDays);
      if (mounted) setState(() { _history = res; _histLoading = false; });
    } catch (e) {
      // 404 = endpoint not yet available on backend — show quietly
      final msg = e.toString();
      if (mounted) {
        setState(() {
        _histError = msg.contains('404') ? null : // silent on 404
            msg.replaceAll(RegExp(r'^[A-Za-z]+Exception:\s*'), '').trim();
        _history   = msg.contains('404') ? null : _history;
        _histLoading = false;
      });
      }
    }
  }

  Future<void> _fetchPlaces() async {
    setState(() { _loading = true; _error = null; });
    try {
      final cat     = _kCats[_catIdx];
      final keyword = _searchCtrl.text.trim();
      final key     = AppEnv.googlePlacesApiKey;

      List<PlaceResult> results = [];

      // Google Places only works on Android/iOS — CORS blocks it on web/Chrome.
      // On web we skip straight to Overpass which has no CORS restriction.
      if (key.isNotEmpty && !kIsWeb) {
        try {
          final url = Uri.https('maps.googleapis.com',
              '/maps/api/place/nearbysearch/json', {
            'location': '${widget.fieldLat},${widget.fieldLon}',
            'radius': '${_radius * 1000}',
            'keyword': keyword.isNotEmpty ? keyword : cat.keyword,
            'key': key,
          });
          final r = await http.get(url, headers: {'Accept': 'application/json'})
              .timeout(const Duration(seconds: 20));
          if (r.statusCode == 200) {
            final j = jsonDecode(r.body) as Map<String,dynamic>;
            final list = (j['results'] as List? ?? []);
            results = list.map((p) {
              final geo  = p['geometry']?['location'];
              final phot = (p['photos'] as List?)?.isNotEmpty == true
                  ? p['photos'][0]['photo_reference'] as String? : null;
              return PlaceResult(
                placeId: p['place_id']?.toString() ?? '',
                name:    p['name']?.toString() ?? '',
                address: p['vicinity']?.toString() ?? '',
                lat:     (geo?['lat'] as num?)?.toDouble() ?? widget.fieldLat,
                lng:     (geo?['lng'] as num?)?.toDouble() ?? widget.fieldLon,
                types:   (p['types'] as List?)?.cast<String>() ?? [],
                openNow: p['opening_hours']?['open_now'] as bool?,
                rating:  (p['rating'] as num?)?.toDouble(),
                photoRef: phot,
              );
            }).toList();
          }
        } catch (_) {
          // Google Places failed (CORS, network, quota) — fall through to Overpass
        }
      }

      // Fallback to Overpass if Places blocked (Chrome CORS) or key missing
      if (results.isEmpty) {
        results = await _OverpassService.search(
            widget.fieldLat, widget.fieldLon, (_radius * 1000).toDouble(), cat.label);
        if (keyword.isNotEmpty) {
          final q = keyword.toLowerCase();
          results = results.where((p) =>
              p.name.toLowerCase().contains(q) ||
              p.address.toLowerCase().contains(q)).toList();
        }
      }

      if (mounted) setState(() { _results = results; _loading = false; });
    } catch (e) {
      final msg = e.toString().replaceAll(RegExp(r'^[A-Za-z]+Exception:\s*'), '');
      if (mounted) setState(() { _error = msg; _loading = false; });
    }
  }

  void _openMaps(PlaceResult p) => launchUrl(
      Uri.parse('https://www.google.com/maps/dir/?api=1'
          '&origin=${widget.fieldLat},${widget.fieldLon}'
          '&destination=${p.lat},${p.lng}'
          '&travelmode=driving'),
      mode: LaunchMode.externalApplication);

  void _snack(String m) => ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(m), behavior: SnackBarBehavior.floating));

  void _openDetail(PlaceResult p) => showModalBottomSheet(
    context: context, isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (_) => _PlaceDetailSheet(
      place: p, fieldLat: widget.fieldLat, fieldLon: widget.fieldLon,
      onNav: () => _openMaps(p),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final top = MediaQuery.of(context).padding.top;
    return Scaffold(
      backgroundColor: const Color(0xFFF0F4F0),
      body: Column(children: [
        _buildHeader(top),
        _buildCategoryBar(),
        Expanded(child: _buildBody()),
      ]),
    );
  }

  Widget _buildHeader(double top) => Container(
    padding: EdgeInsets.fromLTRB(16, top + 12, 16, 16),
    decoration: const BoxDecoration(gradient: LinearGradient(
      colors: [Color(0xFF1B5E20), Color(0xFF388E3C)],
      begin: Alignment.topLeft, end: Alignment.bottomRight)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        GestureDetector(onTap: () => Navigator.of(context).pop(),
          child: Container(width: 36, height: 36,
            decoration: BoxDecoration(shape: BoxShape.circle,
                color: Colors.white.withOpacity(0.18)),
            child: const Icon(Icons.close, color: Colors.white, size: 18))),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
            children: [
          Text(AppStrings.of(context).marketStorage, style: const TextStyle(fontSize: 20,
              fontWeight: FontWeight.w900, color: Colors.white)),
          Text('Near ${widget.fieldName}', style: const TextStyle(
              fontSize: 11, color: Colors.white60, fontWeight: FontWeight.w600)),
        ])),
        Row(mainAxisSize: MainAxisSize.min, children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            decoration: BoxDecoration(color: Colors.white.withOpacity(0.15),
                borderRadius: BorderRadius.circular(6)),
            child: Text(AppStrings.of(context).places, style: const TextStyle(fontSize: 9,
                color: Colors.white70, fontWeight: FontWeight.w700))),
          const SizedBox(width: 8),
          GestureDetector(
            onTap: () => showModalBottomSheet(
              context: context, backgroundColor: Colors.transparent,
              builder: (_) => _RadiusPicker(current: _radius,
                  onPick: (r) { setState(() => _radius = r); _fetchPlaces(); })),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.18),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: Colors.white30)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.radar, color: Colors.white, size: 14),
                const SizedBox(width: 4),
                Text('$_radius km', style: const TextStyle(fontSize: 11,
                    color: Colors.white, fontWeight: FontWeight.w700)),
                const Icon(Icons.arrow_drop_down, color: Colors.white, size: 14),
              ]))),
          const SizedBox(width: 8),
          // Bell — farmer booking notifications (accept/reject)
          GestureDetector(
            onTap: () => _showFarmerNotificationsSheet(),
            child: Stack(clipBehavior: Clip.none, children: [
              Container(
                width: 34, height: 34,
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.18),
                  shape: BoxShape.circle),
                child: const Icon(Icons.notifications_rounded,
                    color: Colors.white, size: 18)),
              if (_notifCount > 0)
                Positioned(right: 0, top: 0,
                  child: Container(
                    width: 14, height: 14,
                    decoration: const BoxDecoration(
                        color: Colors.red, shape: BoxShape.circle),
                    child: Center(child: Text('$_notifCount',
                        style: const TextStyle(color: Colors.white,
                            fontSize: 8, fontWeight: FontWeight.w900))))),
            ])),
        ]),
      ]),
      const SizedBox(height: 14),
      Container(height: 42,
        decoration: BoxDecoration(color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.08),
                blurRadius: 8, offset: const Offset(0,2))]),
        child: Row(children: [
          const SizedBox(width: 12),
          const Icon(Icons.search_rounded, color: Color(0xFF9CA3AF), size: 20),
          const SizedBox(width: 8),
          Expanded(child: TextField(controller: _searchCtrl,
            style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
            decoration: const InputDecoration(
              hintText: 'Search warehouses, cold storage...',
              hintStyle: TextStyle(color: Color(0xFF9CA3AF), fontSize: 13),
              border: InputBorder.none, isDense: true,
              contentPadding: EdgeInsets.zero),
            onSubmitted: (_) { _fetchPlaces(); _fetchRegisteredWarehouses(search: _searchCtrl.text); },
            textInputAction: TextInputAction.search)),
          if (_searchCtrl.text.isNotEmpty)
            GestureDetector(onTap: () { _searchCtrl.clear(); _fetchPlaces(); _fetchRegisteredWarehouses(); },
              child: const Padding(padding: EdgeInsets.all(8),
                  child: Icon(Icons.close, color: Color(0xFF9CA3AF), size: 16))),
          GestureDetector(onTap: () { _fetchPlaces(); _fetchRegisteredWarehouses(search: _searchCtrl.text); },
            child: Container(height: 42,
              padding: const EdgeInsets.symmetric(horizontal: 14),
              decoration: const BoxDecoration(color: Color(0xFF2E7D32),
                  borderRadius: BorderRadius.horizontal(
                      right: Radius.circular(12))),
              child: const Center(child: Text('Go', style: TextStyle(
                  fontSize: 12, fontWeight: FontWeight.w900, color: Colors.white))))),
        ])),
    ]),
  );

  Widget _buildCategoryBar() => Container(
    color: Colors.white,
    child: Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 12),
      child: Row(children: [
        // ── Warehouses button ───────────────────────────────────────
        Expanded(
          child: GestureDetector(
            onTap: () => _showWarehouseOwnersSheet(),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                    colors: [Color(0xFF1B5E20), Color(0xFF2E7D32)]),
                borderRadius: BorderRadius.circular(20),
                boxShadow: [BoxShadow(
                    color: const Color(0xFF2E7D32).withOpacity(0.3),
                    blurRadius: 8, offset: const Offset(0, 2))]),
              child: const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Text('🏭', style: TextStyle(fontSize: 14)),
                SizedBox(width: 6),
                Text('Warehouses',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800,
                        color: Colors.white)),
                SizedBox(width: 4),
                Icon(Icons.chevron_right_rounded, color: Colors.white, size: 16),
              ]),
            ),
          ),
        ),
        const SizedBox(width: 10),
        // ── Vehicles button ─────────────────────────────────────────
        Expanded(
          child: GestureDetector(
            onTap: () => Navigator.of(context).push(MaterialPageRoute(
                builder: (_) => const FarmerRackBookingScreen())),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                    colors: [Color(0xFF1565C0), Color(0xFF1976D2)]),
                borderRadius: BorderRadius.circular(20),
                boxShadow: [BoxShadow(
                    color: const Color(0xFF1565C0).withOpacity(0.3),
                    blurRadius: 8, offset: const Offset(0, 2))]),
              child: const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Text('🚛', style: TextStyle(fontSize: 14)),
                SizedBox(width: 6),
                Text('Vehicles',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800,
                        color: Colors.white)),
                SizedBox(width: 4),
                Icon(Icons.chevron_right_rounded, color: Colors.white, size: 16),
              ]),
            ),
          ),
        ),
      ]),
    ));
  

  void _showWarehouseOwnersSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _WarehouseOwnersSheet(),
    );
  }

  // Keep for internal use (available racks booking)
  void _showAvailableRacksSheet() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const _AvailableRacksSheet(),
    );
  }

  Widget _buildBody() {
    if (_loading) {
      return const Center(child: Column(
      mainAxisSize: MainAxisSize.min, children: [
        CircularProgressIndicator(color: AppColors.primary),
        SizedBox(height: 12),
        Text('Searching OpenStreetMap...', style: TextStyle(
            color: AppColors.textMedium, fontWeight: FontWeight.w600)),
      ]));
    }

    if (_error != null) {
      return Center(child: Padding(
      padding: const EdgeInsets.all(32),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Text('⚠️', style: TextStyle(fontSize: 40)),
        const SizedBox(height: 12),
        Text(_error!, textAlign: TextAlign.center, style: const TextStyle(
            fontSize: 13, color: AppColors.textMedium, height: 1.5)),
        const SizedBox(height: 16),
        ElevatedButton(onPressed: _fetchPlaces,
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.primary,
                foregroundColor: Colors.white),
            child: Text(AppStrings.of(context).retry)),
      ])));
    }

    return ListView.builder(
      controller: _scrollCtrl,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
      itemCount: _results.length + 3,
      itemBuilder: (_, i) {
        if (i == 0) {
          return _PriceHistoryChart(
          history: _history, loading: _histLoading, error: _histError,
          days: _histDays, onRefresh: () => _fetchHistory(),
          onChangeDays: (d) { setState(() => _histDays = d); _fetchHistory(); });
        }
        // ── Registered warehouses section ──────────────────────────────
        if (i == 1) {
          return _RegisteredWarehousesSection(
            warehouses: _regWarehouses, loading: _regLoading);
        }
        if (i == 2) {
          if (_results.isEmpty) {
            return Padding(padding: const EdgeInsets.all(24),
              child: Column(children: [
                const Text('🔍', style: TextStyle(fontSize: 36)),
                const SizedBox(height: 8),
                Text(AppStrings.of(context).noWarehousesFound,
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800,
                        color: AppColors.textDark)),
                const SizedBox(height: 4),
                Text(AppStrings.of(context).noWarehousesRegistered,
                    style: const TextStyle(fontSize: 12, color: Colors.grey),
                    textAlign: TextAlign.center),
              ]));
          }
          return Padding(padding: const EdgeInsets.only(bottom: 8),
            child: Text('${_results.length} warehouses registered in cropO',
                style: const TextStyle(fontSize: 11, color: AppColors.textMedium,
                    fontWeight: FontWeight.w600)));
        }
        final p = _results[i-3];
        return _PlaceCard(place: p,
          distance: p.distanceKm(widget.fieldLat, widget.fieldLon),
          onTap: () => _openDetail(p), onNav: () => _openMaps(p),
          index: i-3, entryCtrl: _entryCtrl);
      });
  }
}

// ── Registered Warehouses from cropO backend ─────────────────────────────
class _RegisteredWarehousesSection extends StatelessWidget {
  final List<Map<String,dynamic>> warehouses;
  final bool loading;
  const _RegisteredWarehousesSection(
      {required this.warehouses, required this.loading});

  @override
  Widget build(BuildContext context) {
    if (loading) {
      return Padding(
      padding: const EdgeInsets.symmetric(vertical: 8),
      child: Container(
        margin: const EdgeInsets.symmetric(horizontal: 0),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: Colors.white,
            borderRadius: BorderRadius.circular(16)),
        child: Row(children: [
          const SizedBox(width: 16, height: 16,
              child: CircularProgressIndicator(strokeWidth: 2,
                  color: AppColors.primary)),
          const SizedBox(width: 12),
          Text(AppStrings.of(context).loadingWarehouses,
              style: const TextStyle(fontSize: 12, color: AppColors.textMedium)),
        ])));
    }

    if (warehouses.isEmpty) return const SizedBox.shrink();

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Row(children: [
          Container(padding: const EdgeInsets.all(6),
            decoration: BoxDecoration(color: AppColors.primary.withOpacity(0.10),
                borderRadius: BorderRadius.circular(8)),
            child: const Icon(Icons.verified_rounded,
                color: AppColors.primary, size: 16)),
          const SizedBox(width: 8),
          Text(AppStrings.of(context).trustedWarehouses,
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900,
                  color: AppColors.textDark)),
          const SizedBox(width: 6),
          Container(padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(color: AppColors.primary,
                borderRadius: BorderRadius.circular(10)),
            child: Text('${warehouses.length}',
                style: const TextStyle(fontSize: 10,
                    fontWeight: FontWeight.w900, color: Colors.white))),
        ])),
      ...warehouses.map((w) => _WarehouseCard(w)),
      const Divider(height: 24),
    ]);
  }
}

class _WarehouseCard extends StatelessWidget {
  final Map<String,dynamic> w;
  const _WarehouseCard(this.w);

  @override
  Widget build(BuildContext context) {
    final name     = w['warehouse_name']?.toString() ?? w['name']?.toString() ?? 'Warehouse';
    final phone    = w['phone']?.toString() ?? w['phone_number']?.toString() ?? '';
    final location = w['location']?.toString() ?? w['address']?.toString() ?? '';
    final type     = w['storage_type']?.toString() ?? '';
    final capacity = w['capacity']?.toString() ?? w['capacity_tons']?.toString() ?? '';
    final gst      = w['gst_number']?.toString() ?? '';
    final owner    = [
      w['first_name']?.toString() ?? '',
      w['last_name']?.toString() ?? '',
    ].where((s) => s.isNotEmpty).join(' ').trim();
    final typeIcon = type == 'cold' ? '❄️' : '📦';
    final typeLabel= type == 'cold' ? 'Cold Storage' : 'Normal Storage';

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: AppColors.primary.withOpacity(0.15)),
        boxShadow: [BoxShadow(
            color: AppColors.primary.withOpacity(0.06), blurRadius: 8)],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
                color: AppColors.primary.withOpacity(0.10),
                borderRadius: BorderRadius.circular(10)),
            child: const Icon(Icons.warehouse_rounded,
                color: AppColors.primary, size: 20)),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
              children: [
            Text(name, style: const TextStyle(fontSize: 14,
                fontWeight: FontWeight.w800, color: AppColors.textDark)),
            if (owner.isNotEmpty)
              Text('Owner: $owner', style: const TextStyle(
                  fontSize: 11, fontWeight: FontWeight.w600,
                  color: AppColors.textMedium)),
            if (location.isNotEmpty)
              Text(location, style: const TextStyle(
                  fontSize: 11, color: AppColors.textMedium)),
          ])),
          Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
                color: type == 'cold'
                    ? Colors.blue.withOpacity(0.10)
                    : Colors.orange.withOpacity(0.10),
                borderRadius: BorderRadius.circular(8)),
            child: Text('$typeIcon $typeLabel',
                style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800,
                    color: type == 'cold' ? Colors.blue : Colors.orange))),
        ]),
        if (capacity.isNotEmpty || phone.isNotEmpty) ...[
          const SizedBox(height: 10),
          const Divider(height: 1, color: Color(0xFFF0F0F0)),
          const SizedBox(height: 8),
          Row(children: [
            if (capacity.isNotEmpty) ...[
              const Icon(Icons.scale_rounded, size: 13, color: AppColors.textMedium),
              const SizedBox(width: 4),
              Text('$capacity tons', style: const TextStyle(
                  fontSize: 11, fontWeight: FontWeight.w700,
                  color: AppColors.textMedium)),
              const SizedBox(width: 12),
            ],
            if (gst.isNotEmpty) ...[
              const Icon(Icons.receipt_long_rounded, size: 13, color: AppColors.textMedium),
              const SizedBox(width: 4),
              Flexible(child: Text(gst, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600,
                      color: AppColors.textMedium))),
              const SizedBox(width: 12),
            ],
            if (phone.isNotEmpty)
              Expanded(child: GestureDetector(
                onTap: () {},
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 7),
                  decoration: BoxDecoration(
                      color: AppColors.primary.withOpacity(0.08),
                      borderRadius: BorderRadius.circular(8)),
                  child: Row(mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                    const Icon(Icons.phone_rounded,
                        size: 13, color: AppColors.primary),
                    const SizedBox(width: 5),
                    Text(phone, style: const TextStyle(fontSize: 12,
                        fontWeight: FontWeight.w700, color: AppColors.primary)),
                  ])))),
          ]),
        ],
      ]));
  }
}

// ── Radius Picker ─────────────────────────────────────────────────────────
class _RadiusPicker extends StatelessWidget {
  final int current; final ValueChanged<int> onPick;
  const _RadiusPicker({required this.current, required this.onPick});
  @override
  Widget build(BuildContext context) {
    const radii = [5, 10, 20, 50, 100];
    return Container(
      margin: const EdgeInsets.fromLTRB(12,0,12,24), padding: const EdgeInsets.all(20),
      decoration: const BoxDecoration(color: Colors.white,
          borderRadius: BorderRadius.all(Radius.circular(20))),
      child: Column(mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(AppStrings.of(context).searchRadius, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900)),
        const SizedBox(height: 14),
        ...radii.map((r) => GestureDetector(
          onTap: () { Navigator.of(context).pop(); onPick(r); },
          child: Container(
            width: double.infinity, margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 16),
            decoration: BoxDecoration(
              color: current==r ? AppColors.greenLight : Colors.grey.shade50,
              borderRadius: BorderRadius.circular(10),
              border: Border.all(color: current==r
                  ? AppColors.primary : Colors.grey.shade200)),
            child: Row(children: [
              Icon(Icons.radar, size: 16, color: current==r
                  ? AppColors.primary : Colors.grey.shade400),
              const SizedBox(width: 10),
              Text('$r km', style: TextStyle(fontWeight: FontWeight.w700,
                  color: current==r ? AppColors.primary : AppColors.textDark)),
              if (current==r) ...const [Spacer(),
                Icon(Icons.check_circle_rounded, color: AppColors.primary, size: 18)],
            ]))))
      ]));
  }
}

// ── Place Card ────────────────────────────────────────────────────────────
class _PlaceCard extends StatelessWidget {
  final PlaceResult place;
  final double distance;
  final VoidCallback onTap, onNav;
  final int index;
  final AnimationController entryCtrl;
  const _PlaceCard({required this.place, required this.distance,
      required this.onTap, required this.onNav,
      required this.index, required this.entryCtrl});

  String _typeLabel() {
    if (place.types.contains('warehouse')) return 'Warehouse';
    if (place.types.contains('marketplace')) return 'Market';
    if (place.types.contains('agrarian')) return 'Agro Shop';
    if (place.types.contains('silo')) return 'Grain Silo';
    if (place.types.contains('logistics')) return 'Transport';
    return 'Facility';
  }

  Color _typeColor() {
    switch (_typeLabel()) {
      case 'Warehouse':  return const Color(0xFF6A1B9A);
      case 'Market':     return const Color(0xFFF57C00);
      case 'Agro Shop':  return const Color(0xFF2E7D32);
      case 'Grain Silo': return const Color(0xFF8D6E63);
      default:           return const Color(0xFF0288D1);
    }
  }

  @override
  Widget build(BuildContext context) {
    final anim = CurvedAnimation(parent: entryCtrl, curve: Interval(
        (index*0.06).clamp(0.0,0.8), ((index*0.06)+0.4).clamp(0.0,1.0),
        curve: Curves.easeOut));
    return FadeTransition(opacity: anim, child: SlideTransition(
      position: Tween<Offset>(begin: const Offset(0,0.15), end: Offset.zero)
          .animate(anim),
      child: GestureDetector(onTap: onTap, child: Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: Colors.white,
            borderRadius: BorderRadius.circular(16),
            boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.06),
                blurRadius: 10, offset: const Offset(0,3))]),
        child: Row(children: [
          Container(width: 46, height: 46,
            decoration: BoxDecoration(
              color: _typeColor().withOpacity(0.10),
              borderRadius: BorderRadius.circular(12)),
            child: Icon(_typeIcon(), color: _typeColor(), size: 22)),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
              children: [
            Text(place.name, style: const TextStyle(fontSize: 13,
                fontWeight: FontWeight.w800, color: AppColors.textDark),
                maxLines: 2, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 3),
            Row(children: [
              Icon(Icons.location_on_rounded, size: 11,
                  color: Colors.grey.shade400), const SizedBox(width: 2),
              Expanded(child: Text(place.address, style: const TextStyle(
                  fontSize: 10.5, color: AppColors.textMedium,
                  fontWeight: FontWeight.w500),
                  maxLines: 1, overflow: TextOverflow.ellipsis)),
            ]),
            const SizedBox(height: 6),
            Row(children: [
              _b('📍 ${distance.toStringAsFixed(1)} km', const Color(0xFF4CAF50)),
              const SizedBox(width: 6),
              _b(_typeLabel(), _typeColor()),
            ]),
          ])),
          const SizedBox(width: 8),
          GestureDetector(onTap: onNav,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(
                color: const Color(0xFF1565C0).withOpacity(0.10),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: const Color(0xFF1565C0).withOpacity(0.25))),
              child: const Column(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.directions_rounded, size: 16, color: Color(0xFF1565C0)),
                SizedBox(height: 2),
                Text('Go', style: TextStyle(fontSize: 9,
                    fontWeight: FontWeight.w800, color: Color(0xFF1565C0))),
              ]))),
        ])))));
  }

  IconData _typeIcon() {
    switch (_typeLabel()) {
      case 'Warehouse':  return Icons.warehouse_rounded;
      case 'Market':     return Icons.storefront_rounded;
      case 'Agro Shop':  return Icons.agriculture_rounded;
      case 'Grain Silo': return Icons.grain_rounded;
      default:           return Icons.business_rounded;
    }
  }

  Widget _b(String t, Color c) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(color: c.withOpacity(0.10),
          borderRadius: BorderRadius.circular(6)),
      child: Text(t, style: TextStyle(fontSize: 9.5,
          fontWeight: FontWeight.w700, color: c)));
}

// ── Place Detail Sheet ────────────────────────────────────────────────────
class _PlaceDetailSheet extends StatelessWidget {
  final PlaceResult place;
  final double fieldLat, fieldLon;
  final VoidCallback onNav;
  const _PlaceDetailSheet({required this.place, required this.fieldLat,
      required this.fieldLon, required this.onNav});

  @override
  Widget build(BuildContext context) {
    final dist = place.distanceKm(fieldLat, fieldLon);
    return DraggableScrollableSheet(
      initialChildSize: 0.50, minChildSize: 0.35, maxChildSize: 0.80,
      builder: (_, ctrl) => Container(
        decoration: const BoxDecoration(color: Colors.white,
            borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
        child: Column(children: [
          const SizedBox(height: 10),
          Container(width: 40, height: 4, decoration: BoxDecoration(
              color: Colors.grey.shade300, borderRadius: BorderRadius.circular(2))),
          Expanded(child: ListView(controller: ctrl,
            padding: const EdgeInsets.fromLTRB(20,16,20,32), children: [
            Text(place.name, style: const TextStyle(fontSize: 20,
                fontWeight: FontWeight.w900, color: AppColors.textDark)),
            const SizedBox(height: 6),
            Row(children: [
              const Icon(Icons.location_on_rounded, size: 14, color: AppColors.textMedium),
              const SizedBox(width: 4),
              Expanded(child: Text(place.address, style: const TextStyle(
                  fontSize: 12, color: AppColors.textMedium, fontWeight: FontWeight.w500))),
            ]),
            const SizedBox(height: 12),
            _chip('📍 ${dist.toStringAsFixed(1)} km away', const Color(0xFF4CAF50)),
            const SizedBox(height: 20), const Divider(), const SizedBox(height: 16),
            Row(children: [
              Expanded(child: ElevatedButton.icon(onPressed: onNav,
                icon: const Icon(Icons.directions_rounded, size: 18),
                label: Text(AppStrings.of(context).navigate, style: const TextStyle(fontWeight: FontWeight.w800)),
                style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF1565C0),
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12))))),
            ]),
            const SizedBox(height: 10),
            OutlinedButton.icon(
              onPressed: () {
                Clipboard.setData(ClipboardData(text: '${place.name}\n${place.address}'));
                ScaffoldMessenger.of(context).showSnackBar(SnackBar(
                    content: Text(AppStrings.of(context).addressCopied), behavior: SnackBarBehavior.floating,
                    duration: const Duration(seconds: 2)));
              },
              icon: const Icon(Icons.copy_rounded, size: 16),
              label: Text(AppStrings.of(context).copyAddress, style: const TextStyle(fontWeight: FontWeight.w700)),
              style: OutlinedButton.styleFrom(foregroundColor: AppColors.primary,
                  side: const BorderSide(color: AppColors.primary),
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)))),
            const SizedBox(height: 16),
            Container(padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(color: Colors.grey.shade50,
                  borderRadius: BorderRadius.circular(10)),
              child: const Row(children: [
                Icon(Icons.info_outline, size: 14, color: AppColors.textMedium),
                SizedBox(width: 8),
                Expanded(child: Text('Data from OpenStreetMap contributors.',
                    style: TextStyle(fontSize: 10, color: AppColors.textMedium))),
              ])),
          ])),
        ])));
  }
  Widget _chip(String t, Color c) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(color: c.withOpacity(0.10),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: c.withOpacity(0.25))),
      child: Text(t, style: TextStyle(fontSize: 11,
          fontWeight: FontWeight.w700, color: c)));
}

// ── Price History Chart ───────────────────────────────────────────────────
class _PriceHistoryChart extends StatelessWidget {
  final MarketHistoryResult? history;
  final bool loading; final String? error;
  final int days; final VoidCallback onRefresh;
  final ValueChanged<int> onChangeDays;
  const _PriceHistoryChart({required this.history, required this.loading,
      required this.error, required this.days, required this.onRefresh,
      required this.onChangeDays});

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.only(bottom: 16),
      decoration: BoxDecoration(color: Colors.white,
          borderRadius: BorderRadius.circular(18),
          boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.07),
              blurRadius: 12, offset: const Offset(0,4))]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Padding(padding: const EdgeInsets.fromLTRB(16,14,12,0), child: Row(children: [
          const Text('📈', style: TextStyle(fontSize: 18)), const SizedBox(width: 8),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(history != null
                ? '${history!.crop.toUpperCase()} — Price History'
                : 'Crop Price History',
                style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900,
                    color: AppColors.textDark)),
            Text('Last $days days · ₹/quintal', style: const TextStyle(
                fontSize: 10, color: AppColors.textMedium, fontWeight: FontWeight.w600)),
          ])),
          Row(mainAxisSize: MainAxisSize.min,
              children: [7, 14, 30].map((d) => GestureDetector(
                onTap: () => onChangeDays(d),
                child: AnimatedContainer(duration: const Duration(milliseconds: 180),
                  margin: const EdgeInsets.only(left: 4),
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(
                    color: days==d ? AppColors.primary : Colors.grey.shade100,
                    borderRadius: BorderRadius.circular(8)),
                  child: Text('${d}d', style: TextStyle(fontSize: 10,
                      fontWeight: FontWeight.w800,
                      color: days==d ? Colors.white : Colors.grey.shade600)))
              )).toList()),
        ])),
        const SizedBox(height: 14),
        SizedBox(height: 160, child: Padding(
          padding: const EdgeInsets.fromLTRB(8,0,16,8),
          child: loading
              ? const Center(child: CircularProgressIndicator(
                  color: AppColors.primary, strokeWidth: 2))
              : error != null
                  ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                      const Text('⚠️', style: TextStyle(fontSize: 24)),
                      const SizedBox(height: 6),
                      Text(error!, textAlign: TextAlign.center, style: const TextStyle(
                          fontSize: 11, color: AppColors.textMedium)),
                      TextButton(onPressed: onRefresh, child: Text(AppStrings.of(context).retry)),
                    ]))
                  : (history==null || history!.history.isEmpty)
                      ? const Center(child: Text('No price history data',
                          style: TextStyle(color: AppColors.textMedium)))
                      : _chart())),
        if (history!=null && history!.history.isNotEmpty) _footer(),
        const SizedBox(height: 12),
      ]));
  }

  Widget _chart() {
    final pts = history!.history;
    final px  = pts.map((e) => e.price).toList();
    final mn  = px.reduce((a,b) => a<b?a:b);
    final mx  = px.reduce((a,b) => a>b?a:b);
    final pad = (mx-mn)*0.15+50;
    return LineChart(LineChartData(
      minY: mn-pad, maxY: mx+pad, clipData: const FlClipData.all(),
      gridData: FlGridData(show: true, drawVerticalLine: false,
        horizontalInterval: ((mx-mn)/3).clamp(100, double.infinity),
        getDrawingHorizontalLine: (_) => FlLine(
            color: Colors.grey.withOpacity(0.10), strokeWidth: 1)),
      borderData: FlBorderData(show: true, border: Border(
          bottom: BorderSide(color: Colors.grey.withOpacity(0.20)),
          left:   BorderSide(color: Colors.grey.withOpacity(0.20)))),
      titlesData: FlTitlesData(
        topTitles:   const AxisTitles(sideTitles: SideTitles(showTitles: false)),
        rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
        leftTitles:  AxisTitles(sideTitles: SideTitles(showTitles: true,
          reservedSize: 46,
          getTitlesWidget: (v,_) => Text('₹${v.toInt()}', style: const TextStyle(
              fontSize: 8, color: AppColors.textMedium, fontWeight: FontWeight.w600)))),
        bottomTitles: AxisTitles(sideTitles: SideTitles(showTitles: true,
          reservedSize: 22,
          getTitlesWidget: (v,_) {
            final i = v.toInt();
            if (i<0||i>=pts.length) return const SizedBox.shrink();
            if (i%2!=0 && pts.length>5) return const SizedBox.shrink();
            final p = pts[i].date.split('-');
            if (p.length<3) return const SizedBox.shrink();
            return Padding(padding: const EdgeInsets.only(top: 4),
                child: Text('${p[2]}/${p[1]}', style: const TextStyle(
                    fontSize: 8, color: AppColors.textMedium, fontWeight: FontWeight.w600)));
          }))),
      lineTouchData: LineTouchData(enabled: true,
        touchTooltipData: LineTouchTooltipData(
          getTooltipColor: (_) => const Color(0xFF1B5E20),
          tooltipRoundedRadius: 8,
          getTooltipItems: (s) => s.map((spot) {
            final i = spot.x.toInt();
            final m = i<pts.length ? pts[i].mandi : null;
            return LineTooltipItem(
                '₹${spot.y.toInt()}${m != null ? "\n$m" : ""}',
                const TextStyle(color: Colors.white,
                    fontSize: 11, fontWeight: FontWeight.w800));
          }).toList())),
      lineBarsData: [
        if (pts.any((e) => e.maxPrice != null))
          LineChartBarData(
            spots: List.generate(pts.length, (i) =>
                FlSpot(i.toDouble(), pts[i].maxPrice ?? pts[i].price)),
            isCurved: true, color: const Color(0xFF4CAF50).withOpacity(0.15),
            barWidth: 0,
            belowBarData: BarAreaData(show: true,
                color: const Color(0xFF4CAF50).withOpacity(0.08)),
            dotData: const FlDotData(show: false)),
        LineChartBarData(
          spots: List.generate(pts.length, (i) => FlSpot(i.toDouble(), pts[i].price)),
          isCurved: true, curveSmoothness: 0.35,
          color: const Color(0xFF1B5E20), barWidth: 2.5,
          belowBarData: BarAreaData(show: true, gradient: LinearGradient(
            begin: Alignment.topCenter, end: Alignment.bottomCenter,
            colors: [const Color(0xFF2E7D32).withOpacity(0.25),
                     const Color(0xFF2E7D32).withOpacity(0.02)])),
          dotData: FlDotData(show: true,
            getDotPainter: (_,__,___,____) => FlDotCirclePainter(
              radius: 3, color: const Color(0xFF1B5E20),
              strokeWidth: 2, strokeColor: Colors.white))),
      ]));
  }

  Widget _footer() {
    final h  = history!.history;
    final px = h.map((e) => e.price).toList();
    final lt = px.last;
    final pv = px.length>1 ? px[px.length-2] : lt;
    final ch = pv>0 ? ((lt-pv)/pv)*100 : 0.0;
    final up = ch >= 0;
    return Padding(padding: const EdgeInsets.fromLTRB(16,0,16,4),
      child: Row(children: [
        _fs('Latest', '₹${lt.toStringAsFixed(0)}', AppColors.primary),
        const SizedBox(width: 12),
        _fs('Change', '${up?"+":""}${ch.toStringAsFixed(1)}%',
            up ? const Color(0xFF2E7D32) : const Color(0xFFE53935)),
        const SizedBox(width: 12),
        _fs('Low', '₹${px.reduce((a,b)=>a<b?a:b).toStringAsFixed(0)}',
            const Color(0xFF0288D1)),
        const SizedBox(width: 12),
        _fs('High', '₹${px.reduce((a,b)=>a>b?a:b).toStringAsFixed(0)}',
            const Color(0xFFF57C00)),
      ]));
  }
  Widget _fs(String l, String v, Color c) =>
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(l, style: const TextStyle(fontSize: 8.5,
            color: AppColors.textMedium, fontWeight: FontWeight.w600)),
        Text(v, style: TextStyle(fontSize: 12,
            fontWeight: FontWeight.w900, color: c)),
      ]);
}

// ── Trusted Warehouses Bottom Sheet ──────────────────────────────────────────
class _TrustedWarehousesSheet extends StatefulWidget {
  @override
  State<_TrustedWarehousesSheet> createState() => _TrustedWarehousesSheetState();
}

class _TrustedWarehousesSheetState extends State<_TrustedWarehousesSheet> {
  List<Map<String,dynamic>> _warehouses = [];
  bool   _loading = true;
  String? _error;

  @override
  void initState() { super.initState(); _fetch(); }

  Future<void> _fetch() async {
    try {
      final base = AppEnv.apiBaseUrl;
      // Try the correct endpoint first, then fallbacks
      final endpoints = [
        '/api/farmers/warehouse/list/',
        '/api/farmers/warehouses/',
        '/api/farmers/warehouse/',
      ];
      for (final ep in endpoints) {
        try {
          final r = await http.get(Uri.parse('$base$ep'),
              headers: {
                'Accept': 'application/json',
                if (ApiService.accessToken != null)
                  'Authorization': 'Bearer ${ApiService.accessToken}',
              })
              .timeout(const Duration(seconds: 15));
          if (r.statusCode == 200) {
            final j = jsonDecode(r.body);
            List raw = j is List ? j
                : j is Map && j['data'] is List    ? j['data']    as List
                : j is Map && j['results'] is List ? j['results'] as List
                : [];
            if (mounted) {
              setState(() {
              _warehouses = raw.map((e) =>
                  Map<String,dynamic>.from(e as Map)).toList();
              _loading = false;
            });
            }
            return;
          }
        } catch (_) { continue; }
      }
      if (mounted) setState(() => _loading = false);
    } catch (e) {
      if (mounted) {
        setState(() {
        _error = e.toString().replaceAll(RegExp(r'^[A-Za-z]+Exception:\s*'), '');
        _loading = false;
      });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.75,
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      child: Column(children: [
        // Handle
        const SizedBox(height: 12),
        Container(width: 40, height: 4,
            decoration: BoxDecoration(color: Colors.grey.shade300,
                borderRadius: BorderRadius.circular(2))),
        const SizedBox(height: 16),
        // Header
        Padding(padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(children: [
            Container(padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(color: const Color(0xFF2E7D32).withOpacity(0.1),
                  borderRadius: BorderRadius.circular(10)),
              child: const Text('🏭', style: TextStyle(fontSize: 20))),
            const SizedBox(width: 12),
            const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
              children: [
              Text('Our Trusted Warehouses',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900,
                      color: Color(0xFF1A1A2E))),
              Text('Verified & registered on cropO',
                  style: TextStyle(fontSize: 11, color: Colors.black38)),
            ])),
            Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(color: const Color(0xFF2E7D32).withOpacity(0.1),
                  borderRadius: BorderRadius.circular(12)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.verified_rounded,
                    color: Color(0xFF2E7D32), size: 12),
                const SizedBox(width: 4),
                Text('${_warehouses.length} listed',
                    style: const TextStyle(fontSize: 10,
                        fontWeight: FontWeight.w800, color: Color(0xFF2E7D32))),
              ])),
          ])),
        const SizedBox(height: 12),
        const Divider(height: 1),
        // List
        Expanded(child: _loading
            ? const Center(child: CircularProgressIndicator(
                color: Color(0xFF2E7D32)))
            : _error != null
              ? Center(child: Text(_error!,
                  style: const TextStyle(color: Colors.red)))
              : _warehouses.isEmpty
                ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const Text('🏭', style: TextStyle(fontSize: 40)),
                    const SizedBox(height: 8),
                    Text(AppStrings.of(context).noWarehousesFound,
                        style: const TextStyle(fontSize: 14,
                            fontWeight: FontWeight.w700, color: Colors.black45)),
                  ]))
                : RefreshIndicator(
                    onRefresh: _fetch,
                    color: const Color(0xFF2E7D32),
                    child: ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: _warehouses.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (_, i) => _warehouseCard(_warehouses[i])))),
      ]));
  }

  Widget _warehouseCard(Map<String,dynamic> w) {
    final name     = w['warehouse_name']?.toString() ?? w['name']?.toString() ?? 'Warehouse';
    final location = w['location']?.toString() ?? w['address']?.toString() ?? '--';
    final phone    = w['phone']?.toString() ?? w['phone_number']?.toString();
    final type     = w['storage_type']?.toString() ?? '';
    final capacity = w['capacity']?.toString() ?? w['capacity_tons']?.toString() ?? '';
    final isCold   = type == 'cold';

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFF2E7D32).withOpacity(0.15)),
        boxShadow: [BoxShadow(
            color: Colors.black.withOpacity(0.04), blurRadius: 8)]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
                color: const Color(0xFF2E7D32).withOpacity(0.08),
                borderRadius: BorderRadius.circular(10)),
            child: const Icon(Icons.warehouse_rounded,
                color: Color(0xFF2E7D32), size: 20)),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
              children: [
            Text(name, style: const TextStyle(fontSize: 14,
                fontWeight: FontWeight.w800, color: Color(0xFF1A1A2E))),
            if (location != '--')
              Text(location, style: const TextStyle(
                  fontSize: 11, color: Colors.black45)),
          ])),
          Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
                color: isCold
                    ? Colors.blue.withOpacity(0.10)
                    : Colors.orange.withOpacity(0.10),
                borderRadius: BorderRadius.circular(8)),
            child: Text(isCold ? '❄️ Cold' : '📦 Normal',
                style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800,
                    color: isCold ? Colors.blue : Colors.orange))),
        ]),
        if (capacity.isNotEmpty || phone != null) ...[
          const SizedBox(height: 10),
          const Divider(height: 1, color: Color(0xFFF0F0F0)),
          const SizedBox(height: 8),
          Row(children: [
            if (capacity.isNotEmpty) ...[
              const Icon(Icons.scale_rounded, size: 13, color: Colors.black38),
              const SizedBox(width: 4),
              Text('$capacity tons',
                  style: const TextStyle(fontSize: 11,
                      fontWeight: FontWeight.w600, color: Colors.black54)),
              const SizedBox(width: 10),
            ],
            if (phone != null)
              Expanded(child: Container(
                padding: const EdgeInsets.symmetric(vertical: 7),
                decoration: BoxDecoration(
                    color: const Color(0xFF2E7D32).withOpacity(0.08),
                    borderRadius: BorderRadius.circular(8)),
                child: Row(mainAxisAlignment: MainAxisAlignment.center,
                    children: [
                  const Icon(Icons.phone_rounded, size: 13,
                      color: Color(0xFF2E7D32)),
                  const SizedBox(width: 5),
                  Text(phone, style: const TextStyle(fontSize: 12,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF2E7D32))),
                ]))),
          ]),
        ],
      ]));
  }
}

// ── Available racks for farmers (GET available-racks) ─────────────────────
class _AvailableRacksSheet extends StatefulWidget {
  const _AvailableRacksSheet();

  @override
  State<_AvailableRacksSheet> createState() => _AvailableRacksSheetState();
}

class _AvailableRacksSheetState extends State<_AvailableRacksSheet> {
  static const _purple = Color(0xFF7B1FA2);

  int _segment = 0; // 0 = available racks, 1 = my requests
  List<Map<String, dynamic>> _racks = [];
  List<Map<String, dynamic>> _myBookings = [];
  bool _loadingRacks = true;
  bool _loadingBookings = false;
  String? _error;
  String? _bookingsError;
  final Set<int> _bookingIds = {};

  @override
  void initState() {
    super.initState();
    _fetchAvailableRacks();
  }

  /// GET available-racks only (on open)
  Future<void> _fetchAvailableRacks() async {
    setState(() { _loadingRacks = true; _error = null; });
    try {
      final racks = await ApiService.getAvailableRacks();
      if (!mounted) return;
      setState(() { _racks = racks; _loadingRacks = false; });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = ApiService.friendlyError(e);
        _loadingRacks = false;
      });
    }
  }

  /// GET /api/farmers/farmer/rack-bookings/ — only when My Requests tab opens
  Future<void> _fetchMyBookings() async {
    setState(() { _loadingBookings = true; _bookingsError = null; });
    try {
      final bookings = await ApiService.getFarmerRackBookings();
      if (!mounted) return;
      setState(() {
        _myBookings = bookings;
        _loadingBookings = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _bookingsError = ApiService.friendlyError(e);
        _loadingBookings = false;
      });
    }
  }

  void _selectSegment(int index) {
    setState(() => _segment = index);
    if (index == 1 && !_loadingBookings) {
      _fetchMyBookings();
    }
  }

  Widget _segmentBtn(int index, String label) {
    final active = _segment == index;
    return Expanded(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => _selectSegment(index),
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              color: active ? _purple : Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                  color: active ? _purple : Colors.grey.shade300),
            ),
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: active ? Colors.white : _purple,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _requestBooking(Map<String, dynamic> rack) async {
    if (ApiService.accessToken == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Please login as a farmer to request rack storage'),
          backgroundColor: Color(0xFFE65100),
        ),
      );
      return;
    }

    final id = ApiService.resolveRackId(rack);
    if (id == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Invalid rack — missing id')),
      );
      return;
    }

    final noteCtrl = TextEditingController();
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(AppStrings.of(context).requestRackStorage),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${rack['warehouse_name'] ?? 'Warehouse'} · Rack ${rack['rack_code'] ?? ''}',
              style: const TextStyle(
                  fontSize: 13, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: noteCtrl,
              maxLines: 3,
              decoration: const InputDecoration(
                labelText: 'Note for warehouse (optional)',
                hintText: 'e.g. Need storage for 5 tons',
                border: OutlineInputBorder(),
              ),
            ),
          ],
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(AppStrings.of(context).cancel),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: _purple,
              foregroundColor: Colors.white,
            ),
            child: Text(AppStrings.of(context).submitRequest),
          ),
        ],
      ),
    );
    final farmerNote = noteCtrl.text.trim();
    noteCtrl.dispose();
    if (confirmed != true || !mounted) return;

    setState(() => _bookingIds.add(id));
    try {
      final res = await ApiService.createRackBooking(
        rackId: id,
        farmerNote: farmerNote,
      );
      if (!mounted) return;
      final data = res['data'] as Map<String, dynamic>?;
      setState(() {
        _bookingIds.remove(id);
        final idx = _racks.indexWhere((r) {
          final rid = r['id'];
          final ri = rid is int ? rid : int.tryParse(rid?.toString() ?? '');
          return ri == id;
        });
        if (idx >= 0) {
          _racks[idx] = {
            ..._racks[idx],
            'status': data?['status']?.toString() ?? 'pending',
          };
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(res['message']?.toString() ??
              'Booking request submitted.'),
          backgroundColor: const Color(0xFF2E7D32),
        ),
      );
      await _fetchAvailableRacks();
      await _fetchMyBookings();
      if (mounted) setState(() => _segment = 1);
    } catch (e) {
      if (!mounted) return;
      setState(() => _bookingIds.remove(id));
      final msg = ApiService.friendlyError(e);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(msg),
          backgroundColor: Colors.red.shade700,
          duration: const Duration(seconds: 6),
        ),
      );
      if (msg.contains('500') || msg.contains('backend') || msg.contains('Server error')) {
        showDialog<void>(
          context: context,
          builder: (ctx) => AlertDialog(
            title: Text(AppStrings.of(context).bookingFailed),
            content: Text(
              '$msg\n\n'
              'The app sent the correct request to:\n'
              'POST /api/farmers/farmer/rack-bookings/\n\n'
              'HTTP 500 means the Railway backend crashed — '
              'this must be fixed on the server. '
              'Open DevTools → Network → rack-bookings → Response '
              'and share that with your backend team.',
              style: const TextStyle(fontSize: 13, height: 1.4),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(AppStrings.of(context).ok),
              ),
            ],
          ),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.75,
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      child: Column(children: [
        const SizedBox(height: 12),
        Container(
          width: 40,
          height: 4,
          decoration: BoxDecoration(
            color: Colors.grey.shade300,
            borderRadius: BorderRadius.circular(2),
          ),
        ),
        const SizedBox(height: 16),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: _purple.withOpacity(0.1),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Text('📦', style: TextStyle(fontSize: 20)),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Requested',
                      style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF1A1A2E))),
                  Text('Book racks or track your requests',
                      style: TextStyle(fontSize: 11, color: Colors.black38)),
                ],
              ),
            ),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: _purple.withOpacity(0.1),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.shelves, color: _purple, size: 12),
                const SizedBox(width: 4),
                Text('${_racks.length} open',
                    style: const TextStyle(
                        fontSize: 10,
                        fontWeight: FontWeight.w800,
                        color: _purple)),
              ]),
            ),
          ]),
        ),
        const SizedBox(height: 12),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(children: [
            _segmentBtn(0, 'Available'),
            const SizedBox(width: 10),
            _segmentBtn(1, 'My Requests'),
          ]),
        ),
        const SizedBox(height: 8),
        const Divider(height: 1),
        Expanded(
          child: _segment == 0
              ? (_loadingRacks
                  ? const Center(
                      child: CircularProgressIndicator(color: _purple))
                  : _error != null
                      ? Center(
                          child: Padding(
                            padding: const EdgeInsets.all(24),
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(_error!,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                        color: Colors.red.shade700,
                                        fontSize: 13)),
                                const SizedBox(height: 16),
                                ElevatedButton.icon(
                                  onPressed: _fetchAvailableRacks,
                                  icon: const Icon(Icons.refresh_rounded,
                                      size: 16),
                                  label: Text(AppStrings.of(context).retry),
                                  style: ElevatedButton.styleFrom(
                                    backgroundColor: _purple,
                                    foregroundColor: Colors.white,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        )
                      : _buildAvailableList())
              : _buildMyBookingsList(),
        ),
      ]),
    );
  }

  Widget _buildAvailableList() {
    return _racks.isEmpty
        ? const Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('📭', style: TextStyle(fontSize: 40)),
                SizedBox(height: 8),
                Text('No available racks right now',
                    style: TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: Colors.black45)),
              ],
            ),
          )
        : RefreshIndicator(
            onRefresh: _fetchAvailableRacks,
            color: _purple,
            child: ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: _racks.length,
              separatorBuilder: (_, __) => const SizedBox(height: 10),
              itemBuilder: (_, i) => _rackCard(_racks[i]),
            ),
          );
  }

  Widget _buildMyBookingsList() {
    if (_loadingBookings) {
      return const Center(
        child: CircularProgressIndicator(color: _purple),
      );
    }
    if (_bookingsError != null) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(_bookingsError!,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.red.shade700, fontSize: 13)),
              const SizedBox(height: 8),
              const Text(
                'Make sure you are logged in as a farmer.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 11, color: Colors.black45),
              ),
              const SizedBox(height: 16),
              ElevatedButton.icon(
                onPressed: _fetchMyBookings,
                icon: const Icon(Icons.refresh_rounded, size: 16),
                label: Text(AppStrings.of(context).retry),
                style: ElevatedButton.styleFrom(
                  backgroundColor: _purple,
                  foregroundColor: Colors.white,
                ),
              ),
            ],
          ),
        ),
      );
    }
    if (_myBookings.isEmpty) {
      return const Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('📋', style: TextStyle(fontSize: 40)),
            SizedBox(height: 8),
            Text('No requests yet',
                style: TextStyle(
                    fontSize: 14,
                    fontWeight: FontWeight.w700,
                    color: Colors.black45)),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: _fetchMyBookings,
      color: _purple,
      child: ListView.separated(
        padding: const EdgeInsets.all(16),
        itemCount: _myBookings.length,
        separatorBuilder: (_, __) => const SizedBox(height: 10),
        itemBuilder: (_, i) => _myBookingCard(_myBookings[i]),
      ),
    );
  }

  Widget _myBookingCard(Map<String, dynamic> booking) {
    final warehouse =
        booking['warehouse_name']?.toString() ?? 'Warehouse';
    final location =
        booking['warehouse_location']?.toString() ?? '';
    final rackCode = booking['rack_code']?.toString() ?? '--';
    final farmerNote = booking['farmer_note']?.toString() ?? '';
    final ownerNote = booking['owner_note']?.toString() ?? '';
    final requestedAt = booking['requested_at']?.toString() ?? '';
    final status = booking['status']?.toString().toLowerCase() ?? 'pending';

    Color statusBg;
    Color statusFg;
    switch (status) {
      case 'accepted':
        statusBg = const Color(0xFFE8F5E9);
        statusFg = const Color(0xFF2E7D32);
        break;
      case 'rejected':
        statusBg = const Color(0xFFFFEBEE);
        statusFg = Colors.red.shade700;
        break;
      default:
        statusBg = const Color(0xFFFFF3E0);
        statusFg = const Color(0xFFE65100);
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _purple.withOpacity(0.15)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(warehouse,
                      style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800)),
                  if (location.isNotEmpty)
                    Text(location,
                        style: const TextStyle(
                            fontSize: 11, color: Colors.black45)),
                ],
              ),
            ),
            Container(
              padding:
                  const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
              decoration: BoxDecoration(
                color: statusBg,
                borderRadius: BorderRadius.circular(8),
              ),
              child: Text(
                status.toUpperCase(),
                style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w800,
                  color: statusFg,
                ),
              ),
            ),
          ]),
          const SizedBox(height: 8),
          Row(children: [
            _rackChip(Icons.qr_code_rounded, 'Rack $rackCode'),
            if (requestedAt.isNotEmpty) ...[
              const SizedBox(width: 12),
              _rackChip(Icons.schedule_rounded, _formatRequestedAt(requestedAt)),
            ],
          ]),
          if (farmerNote.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('Your note: $farmerNote',
                style: const TextStyle(fontSize: 11, color: Colors.black54)),
          ],
          if (ownerNote.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text('Warehouse: $ownerNote',
                style: TextStyle(
                    fontSize: 11,
                    color: Colors.grey.shade600,
                    fontWeight: FontWeight.w600)),
          ],
        ],
      ),
    );
  }

  String _formatRequestedAt(String iso) {
    final dt = DateTime.tryParse(iso);
    if (dt == null) return iso.length > 10 ? iso.substring(0, 10) : iso;
    final local = dt.toLocal();
    final y = local.year;
    final m = local.month.toString().padLeft(2, '0');
    final d = local.day.toString().padLeft(2, '0');
    final h = local.hour.toString().padLeft(2, '0');
    final min = local.minute.toString().padLeft(2, '0');
    return '$d/$m/$y $h:$min';
  }

  Widget _rackCard(Map<String, dynamic> rack) {
    final warehouse =
        rack['warehouse_name']?.toString() ?? 'Warehouse';
    final location =
        rack['warehouse_location']?.toString() ?? '--';
    final code = rack['rack_code']?.toString() ?? '--';
    final capacity = rack['capacity_tons']?.toString() ?? '--';
    final status = rack['status']?.toString().toLowerCase() ?? 'empty';
    final rackId = rack['id'];
    final id = rackId is int ? rackId : int.tryParse(rackId?.toString() ?? '');
    final isEmpty = status == 'empty';
    final isPending = status == 'pending';
    final isBooking = id != null && _bookingIds.contains(id);

    Color statusBg;
    Color statusFg;
    if (isPending) {
      statusBg = const Color(0xFFFFF3E0);
      statusFg = const Color(0xFFE65100);
    } else if (isEmpty) {
      statusBg = const Color(0xFFE8F5E9);
      statusFg = const Color(0xFF2E7D32);
    } else {
      statusBg = Colors.grey.shade100;
      statusFg = Colors.grey.shade700;
    }

    Widget statusBadge = Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: statusBg,
        borderRadius: BorderRadius.circular(8),
        border: isEmpty
            ? Border.all(color: statusFg.withOpacity(0.35))
            : null,
      ),
      child: isBooking
          ? const SizedBox(
              width: 14,
              height: 14,
              child: CircularProgressIndicator(strokeWidth: 2),
            )
          : Text(
              status == 'filled' ? 'BOOK' : status.toUpperCase(),
              style: TextStyle(
                fontSize: 9,
                fontWeight: FontWeight.w800,
                color: statusFg,
              ),
            ),
    );

    if (isEmpty && !isBooking) {
      statusBadge = Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => _requestBooking(rack),
          borderRadius: BorderRadius.circular(8),
          child: statusBadge,
        ),
      );
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: _purple.withOpacity(0.15)),
        boxShadow: [
          BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 8),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            Container(
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: _purple.withOpacity(0.08),
                borderRadius: BorderRadius.circular(10),
              ),
              child: const Icon(Icons.inventory_2_rounded,
                  color: _purple, size: 20),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(warehouse,
                      style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF1A1A2E))),
                  if (location.isNotEmpty && location != '--')
                    Text(location,
                        style: const TextStyle(
                            fontSize: 11, color: Colors.black45)),
                ],
              ),
            ),
            statusBadge,
          ]),
          const SizedBox(height: 10),
          const Divider(height: 1, color: Color(0xFFF0F0F0)),
          const SizedBox(height: 8),
          Row(children: [
            _rackChip(Icons.qr_code_rounded, 'Rack $code'),
            const SizedBox(width: 12),
            _rackChip(Icons.scale_rounded, '$capacity tons'),
            const Spacer(),
            if (isEmpty && !isBooking)
              TextButton.icon(
                onPressed: () => _requestBooking(rack),
                icon: const Icon(Icons.send_rounded, size: 14),
                label: Text(AppStrings.of(context).request),
                style: TextButton.styleFrom(
                  foregroundColor: _purple,
                  textStyle: const TextStyle(
                      fontSize: 11, fontWeight: FontWeight.w800),
                ),
              ),
          ]),
        ],
      ),
    );
  }

  Widget _rackChip(IconData icon, String text) => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 13, color: Colors.black38),
          const SizedBox(width: 4),
          Text(text,
              style: const TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.w700,
                  color: Colors.black54)),
        ],
      );
}


// ─── Warehouse Owners Sheet ─────────────────────────────────────────────────
// Shows list of warehouse owners. Tapping one opens their detail sheet with
// tabs: Racks, Vehicles, My Bookings, Alerts.
class _WarehouseOwnersSheet extends StatefulWidget {
  @override
  State<_WarehouseOwnersSheet> createState() => _WarehouseOwnersSheetState();
}

class _WarehouseOwnersSheetState extends State<_WarehouseOwnersSheet> {
  static const _green = Color(0xFF2E7D32);
  List<Map<String,dynamic>> _warehouses = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() { super.initState(); _fetch(); }

  Future<void> _fetch() async {
    setState(() { _loading = true; _error = null; });
    try {
      final base = AppEnv.apiBaseUrl;
      for (final ep in [
        '/api/farmers/warehouse/list/',
        '/api/farmers/warehouses/',
        '/api/farmers/warehouse/',
      ]) {
        try {
          final r = await http.get(Uri.parse('$base$ep'),
              headers: {
                'Accept': 'application/json',
                if (ApiService.accessToken != null)
                  'Authorization': 'Bearer ${ApiService.accessToken}',
              }).timeout(const Duration(seconds: 15));
          if (r.statusCode == 200) {
            final j = jsonDecode(r.body);
            List raw = j is List ? j
                : j is Map && j['data'] is List    ? j['data']    as List
                : j is Map && j['results'] is List ? j['results'] as List
                : [];
            if (mounted) {
              setState(() {
              _warehouses = raw.map((e) => Map<String,dynamic>.from(e as Map)).toList();
              _loading = false;
            });
            }
            return;
          }
        } catch (_) { continue; }
      }
      if (mounted) setState(() => _loading = false);
    } catch (e) {
      if (mounted) {
        setState(() {
        _error = e.toString().replaceAll(RegExp(r'^[A-Za-z]+Exception:\s*'), '');
        _loading = false;
      });
      }
    }
  }

  void _openOwnerDetail(Map<String,dynamic> w) {
    Navigator.pop(context); // close owners list
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _WarehouseOwnerDetailSheet(warehouse: w),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.80,
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      child: Column(children: [
        const SizedBox(height: 12),
        Container(width: 40, height: 4,
            decoration: BoxDecoration(color: Colors.grey.shade300,
                borderRadius: BorderRadius.circular(2))),
        const SizedBox(height: 16),
        Padding(padding: const EdgeInsets.symmetric(horizontal: 20),
          child: Row(children: [
            Container(padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(color: _green.withOpacity(0.1),
                  borderRadius: BorderRadius.circular(10)),
              child: const Text('🏭', style: TextStyle(fontSize: 20))),
            const SizedBox(width: 12),
            const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
              children: [
              Text('Warehouses',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900,
                      color: Color(0xFF1A1A2E))),
              Text('Tap a warehouse to view racks, vehicles & book',
                  style: TextStyle(fontSize: 11, color: Colors.black38)),
            ])),
          ])),
        const SizedBox(height: 12),
        const Divider(height: 1),
        Expanded(child: _loading
            ? const Center(child: CircularProgressIndicator(color: _green))
            : _error != null
              ? Center(child: Text(_error!,
                  style: const TextStyle(color: Colors.red)))
              : _warehouses.isEmpty
                ? const Center(child: Column(mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('🏭', style: TextStyle(fontSize: 40)),
                      SizedBox(height: 8),
                      Text('No warehouses registered yet',
                          style: TextStyle(fontSize: 14, color: Colors.black45,
                              fontWeight: FontWeight.w700)),
                    ]))
                : RefreshIndicator(
                    onRefresh: _fetch,
                    color: _green,
                    child: ListView.separated(
                      padding: const EdgeInsets.all(16),
                      itemCount: _warehouses.length,
                      separatorBuilder: (_, __) => const SizedBox(height: 10),
                      itemBuilder: (_, i) => _ownerTile(_warehouses[i])))),
      ]));
  }

  Widget _ownerTile(Map<String,dynamic> w) {
    final name     = w['warehouse_name']?.toString() ?? w['name']?.toString() ?? 'Warehouse';
    final location = w['location']?.toString() ?? w['address']?.toString() ?? '';
    final type     = w['storage_type']?.toString() ?? '';
    final capacity = w['capacity']?.toString() ?? w['capacity_tons']?.toString() ?? '';
    final isCold   = type == 'cold';
    return GestureDetector(
      onTap: () => _openOwnerDetail(w),
      child: Container(
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: _green.withOpacity(0.18)),
          boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04),
              blurRadius: 8)]),
        child: Row(children: [
          Container(padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(color: _green.withOpacity(0.10),
                borderRadius: BorderRadius.circular(12)),
            child: const Icon(Icons.warehouse_rounded, color: _green, size: 22)),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
              children: [
            Text(name, style: const TextStyle(fontSize: 14,
                fontWeight: FontWeight.w800, color: Color(0xFF1A1A2E))),
            if (location.isNotEmpty)
              Text(location, style: const TextStyle(
                  fontSize: 11, color: Colors.black45)),
            const SizedBox(height: 4),
            Row(children: [
              Container(padding: const EdgeInsets.symmetric(
                  horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: isCold ? Colors.blue.withOpacity(0.10)
                               : Colors.orange.withOpacity(0.10),
                  borderRadius: BorderRadius.circular(6)),
                child: Text(isCold ? '❄️ Cold' : '📦 Normal',
                    style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800,
                        color: isCold ? Colors.blue : Colors.orange))),
              if (capacity.isNotEmpty) ...[
                const SizedBox(width: 8),
                Text('$capacity tons',
                    style: const TextStyle(fontSize: 10, color: Colors.black38,
                        fontWeight: FontWeight.w600)),
              ],
            ]),
          ])),
          const Icon(Icons.chevron_right_rounded, color: Colors.black26),
        ]),
      ),
    );
  }
}

// ─── Warehouse Owner Detail Sheet ────────────────────────────────────────────
// Tabs: Racks (available) | Vehicles | My Bookings | Alerts
class _WarehouseOwnerDetailSheet extends StatefulWidget {
  final Map<String,dynamic> warehouse;
  const _WarehouseOwnerDetailSheet({required this.warehouse});
  @override
  State<_WarehouseOwnerDetailSheet> createState() =>
      _WarehouseOwnerDetailSheetState();
}

class _WarehouseOwnerDetailSheetState extends State<_WarehouseOwnerDetailSheet>
    with SingleTickerProviderStateMixin {
  static const _green  = Color(0xFF2E7D32);
  static const _purple = Color(0xFF7B1FA2);
  late TabController _tabs;

  // Racks
  List<Map<String,dynamic>> _racks     = [];
  bool _racksLoading = true;
  String? _racksError;

  // Vehicles
  List<Map<String,dynamic>> _vehicles  = [];
  bool _vehiclesLoading = true;
  String? _vehiclesError;

  // My Bookings
  List<Map<String,dynamic>> _bookings  = [];
  bool _bookingsLoading = false;
  String? _bookingsError;

  // Alerts
  List<Map<String,dynamic>> _notifs    = [];
  bool _notifsLoading  = false;
  String? _notifsError;
  int  _notifUnread    = 0;

  final Set<int> _pendingBookings = {};

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 4, vsync: this);
    _tabs.addListener(() {
      if (!_tabs.indexIsChanging) {
        if (_tabs.index == 2 && _bookings.isEmpty) _loadBookings();
        if (_tabs.index == 3 && _notifs.isEmpty)   _loadNotifs();
      }
    });
    _loadRacks();
    _loadVehicles();
  }

  @override
  void dispose() { _tabs.dispose(); super.dispose(); }

  Future<void> _loadRacks() async {
    setState(() { _racksLoading = true; _racksError = null; });
    try {
      final all = await ApiService.getAvailableRacks();
      // Filter by this warehouse if possible
      final whName = (widget.warehouse['warehouse_name'] ??
          widget.warehouse['name'] ?? '').toString().toLowerCase();
      final filtered = whName.isNotEmpty
          ? all.where((r) => (r['warehouse_name']?.toString() ?? '')
              .toLowerCase().contains(whName)).toList()
          : all;
      if (mounted) setState(() { _racks = filtered; _racksLoading = false; });
    } catch (e) {
      if (mounted) {
        setState(() {
        _racksError = ApiService.friendlyError(e); _racksLoading = false; });
      }
    }
  }

  Future<void> _loadVehicles() async {
    setState(() { _vehiclesLoading = true; _vehiclesError = null; });
    try {
      final all = await ApiService.getAvailableVehicles();
      final whName = (widget.warehouse['warehouse_name'] ??
          widget.warehouse['name'] ?? '').toString().toLowerCase();
      final filtered = whName.isNotEmpty
          ? all.where((v) => (v['owner_name']?.toString() ?? '')
              .toLowerCase().contains(whName) ||
              (v['provider_name']?.toString() ?? '')
              .toLowerCase().contains(whName)).toList()
          : all;
      if (mounted) setState(() { _vehicles = filtered; _vehiclesLoading = false; });
    } catch (e) {
      if (mounted) {
        setState(() {
        _vehiclesError = ApiService.friendlyError(e); _vehiclesLoading = false; });
      }
    }
  }

  Future<void> _loadBookings() async {
    setState(() { _bookingsLoading = true; _bookingsError = null; });
    try {
      final racks    = await ApiService.getFarmerRackBookings();
      List<Map<String,dynamic>> vehicles = [];
      try { vehicles = await ApiService.getFarmerVehicleBookings(); } catch (_) {}
      _bookings = [
        ...racks.map((r) => {...r, '_kind': 'rack'}),
        ...vehicles.map((v) => {...v, '_kind': 'vehicle'}),
      ];
      if (mounted) setState(() => _bookingsLoading = false);
    } catch (e) {
      if (mounted) {
        setState(() {
        _bookingsError = ApiService.friendlyError(e); _bookingsLoading = false; });
      }
    }
  }

  Future<void> _loadNotifs() async {
    setState(() { _notifsLoading = true; _notifsError = null; });
    try {
      _notifs = await ApiService.getFarmerNotifications();
      _notifUnread = _notifs.where((n) => n['is_read'] == false).length;
      if (mounted) setState(() => _notifsLoading = false);
    } catch (e) {
      if (mounted) {
        setState(() {
        _notifsError = ApiService.friendlyError(e); _notifsLoading = false; });
      }
    }
  }

  Future<void> _requestRack(Map<String,dynamic> rack) async {
    final id = rack['id'] is int ? rack['id'] as int
        : int.tryParse(rack['id']?.toString() ?? '');
    if (id == null) return;
    setState(() => _pendingBookings.add(id));
    try {
      final res = await ApiService.createRackBooking(rackId: id, farmerNote: '');
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(res['message']?.toString() ?? 'Booking request sent'),
        backgroundColor: _green));
      await _loadRacks();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(ApiService.friendlyError(e)),
        backgroundColor: Colors.red.shade700));
      }
    } finally {
      if (mounted) setState(() => _pendingBookings.remove(id));
    }
  }

  @override
  Widget build(BuildContext context) {
    final whName = widget.warehouse['warehouse_name']?.toString() ??
        widget.warehouse['name']?.toString() ?? 'Warehouse';
    return Container(
      height: MediaQuery.of(context).size.height * 0.85,
      decoration: const BoxDecoration(
        color: Color(0xFFF6F6F6),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      child: Column(children: [
        // Handle
        const SizedBox(height: 10),
        Container(width: 40, height: 4,
            decoration: BoxDecoration(color: Colors.grey.shade300,
                borderRadius: BorderRadius.circular(2))),
        // Header
        Container(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
                colors: [Color(0xFF1B5E20), Color(0xFF2E7D32)]),
            borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              GestureDetector(
                onTap: () => Navigator.pop(context),
                child: const Icon(Icons.close_rounded, color: Colors.white, size: 22)),
              const SizedBox(width: 10),
              Expanded(child: Text(whName,
                  style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900,
                      color: Colors.white),
                  overflow: TextOverflow.ellipsis)),
            ]),
            const SizedBox(height: 10),
            TabBar(
              controller: _tabs,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              indicatorColor: Colors.white,
              labelColor: Colors.white,
              unselectedLabelColor: Colors.white60,
              labelStyle: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800),
              tabs: [
                const Tab(text: 'RACKS'),
                const Tab(text: 'VEHICLES'),
                const Tab(text: 'MY BOOKINGS'),
                Tab(child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Text('ALERTS'),
                  if (_notifUnread > 0) ...[
                    const SizedBox(width: 4),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1),
                      decoration: BoxDecoration(color: Colors.red,
                          borderRadius: BorderRadius.circular(8)),
                      child: Text('$_notifUnread',
                          style: const TextStyle(fontSize: 8,
                              fontWeight: FontWeight.w900, color: Colors.white))),
                  ],
                ])),
              ],
            ),
          ]),
        ),
        Expanded(child: TabBarView(controller: _tabs, children: [
          // ── RACKS ──
          _racksLoading
              ? const Center(child: CircularProgressIndicator(color: _green))
              : _racksError != null
                ? Center(child: Text(_racksError!, style: const TextStyle(color: Colors.red)))
                : _racks.isEmpty
                  ? const Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text('🏭', style: TextStyle(fontSize: 40)),
                      SizedBox(height: 8),
                      Text('No racks available',
                          style: TextStyle(fontSize: 14, color: Colors.black45,
                              fontWeight: FontWeight.w700)),
                    ]))
                  : RefreshIndicator(
                      onRefresh: _loadRacks, color: _green,
                      child: ListView.builder(
                        padding: const EdgeInsets.all(14),
                        itemCount: _racks.length,
                        itemBuilder: (_, i) {
                          final rack = _racks[i];
                          final id = rack['id'] is int ? rack['id'] as int
                              : int.tryParse(rack['id']?.toString() ?? '');
                          final pending = id != null && _pendingBookings.contains(id);
                          return _DetailRackCard(
                            rack: rack, pending: pending,
                            onRequest: () => _requestRack(rack));
                        })),

          // ── VEHICLES ──
          _vehiclesLoading
              ? const Center(child: CircularProgressIndicator(color: _green))
              : _vehiclesError != null
                ? Center(child: Text(_vehiclesError!,
                    style: const TextStyle(color: Colors.red)))
                : _vehicles.isEmpty
                  ? const Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text('🚛', style: TextStyle(fontSize: 40)),
                      SizedBox(height: 8),
                      Text('No vehicles available',
                          style: TextStyle(fontSize: 14, color: Colors.black45,
                              fontWeight: FontWeight.w700)),
                    ]))
                  : RefreshIndicator(
                      onRefresh: _loadVehicles, color: _green,
                      child: ListView.builder(
                        padding: const EdgeInsets.all(14),
                        itemCount: _vehicles.length,
                        itemBuilder: (_, i) => _DetailVehicleCard(
                            vehicle: _vehicles[i]))),

          // ── MY BOOKINGS ──
          _bookingsLoading
              ? const Center(child: CircularProgressIndicator(color: _green))
              : _bookingsError != null
                ? Center(child: Text(_bookingsError!,
                    style: const TextStyle(color: Colors.red)))
                : _bookings.isEmpty
                  ? const Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text('📋', style: TextStyle(fontSize: 40)),
                      SizedBox(height: 8),
                      Text('No bookings yet',
                          style: TextStyle(fontSize: 14, color: Colors.black45,
                              fontWeight: FontWeight.w700)),
                    ]))
                  : RefreshIndicator(
                      onRefresh: _loadBookings, color: _green,
                      child: ListView.builder(
                        padding: const EdgeInsets.all(14),
                        itemCount: _bookings.length,
                        itemBuilder: (_, i) => _DetailBookingCard(
                            booking: _bookings[i]))),

          // ── ALERTS ──
          _notifsLoading
              ? const Center(child: CircularProgressIndicator(color: _green))
              : _notifsError != null
                ? Center(child: Text(_notifsError!,
                    style: const TextStyle(color: Colors.red)))
                : _notifs.isEmpty
                  ? const Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text('🔔', style: TextStyle(fontSize: 40)),
                      SizedBox(height: 8),
                      Text('No alerts yet',
                          style: TextStyle(fontSize: 14, color: Colors.black45,
                              fontWeight: FontWeight.w700)),
                    ]))
                  : RefreshIndicator(
                      onRefresh: _loadNotifs, color: _green,
                      child: ListView.builder(
                        padding: const EdgeInsets.all(14),
                        itemCount: _notifs.length,
                        itemBuilder: (_, i) => _DetailNotifCard(notif: _notifs[i]))),
        ])),
      ]));
  }
}

// ── Sub-cards for owner detail sheet ─────────────────────────────────────
class _DetailRackCard extends StatelessWidget {
  final Map<String,dynamic> rack;
  final bool pending;
  final VoidCallback onRequest;
  const _DetailRackCard({required this.rack, required this.pending,
      required this.onRequest});
  @override
  Widget build(BuildContext context) {
    final code     = rack['rack_code']?.toString() ?? '--';
    final capacity = rack['capacity_tons']?.toString() ?? '--';
    final status   = rack['status']?.toString().toLowerCase() ?? 'empty';
    final isEmpty  = status == 'empty';
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      elevation: 2,
      child: Padding(padding: const EdgeInsets.all(14),
        child: Row(children: [
          Container(padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: const Color(0xFF2E7D32).withOpacity(0.10),
                borderRadius: BorderRadius.circular(10)),
            child: const Icon(Icons.inventory_2_rounded,
                color: Color(0xFF2E7D32), size: 20)),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
              children: [
            Text('Rack $code', style: const TextStyle(fontSize: 13,
                fontWeight: FontWeight.w800)),
            Text('$capacity tons',
                style: const TextStyle(fontSize: 11, color: Colors.black45)),
          ])),
          if (isEmpty)
            ElevatedButton(
              onPressed: pending ? null : onRequest,
              style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFF2E7D32),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(10))),
              child: pending
                  ? const SizedBox(width: 14, height: 14,
                      child: CircularProgressIndicator(strokeWidth: 2,
                          color: Colors.white))
                  : const Text('Request', style: TextStyle(
                      fontSize: 11, fontWeight: FontWeight.w800)))
          else
            Container(padding: const EdgeInsets.symmetric(
                horizontal: 8, vertical: 4),
              decoration: BoxDecoration(color: Colors.grey.shade100,
                  borderRadius: BorderRadius.circular(8)),
              child: Text(status.toUpperCase(),
                  style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800,
                      color: Colors.grey.shade600))),
        ])));
  }
}

class _DetailVehicleCard extends StatelessWidget {
  final Map<String,dynamic> vehicle;
  const _DetailVehicleCard({required this.vehicle});
  @override
  Widget build(BuildContext context) {
    final number = vehicle['vehicle_number']?.toString() ?? '—';
    final cat    = vehicle['vehicle_category']?.toString() ?? '';
    final date   = vehicle['available_date']?.toString() ?? '';
    final from   = vehicle['available_from']?.toString() ?? '';
    final to     = vehicle['available_to']?.toString() ?? '';
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      elevation: 2,
      child: Padding(padding: const EdgeInsets.all(14),
        child: Row(children: [
          Container(padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(
                color: const Color(0xFF1565C0).withOpacity(0.10),
                borderRadius: BorderRadius.circular(10)),
            child: const Icon(Icons.local_shipping_rounded,
                color: Color(0xFF1565C0), size: 20)),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
              children: [
            Text(number, style: const TextStyle(fontSize: 13,
                fontWeight: FontWeight.w800)),
            if (cat.isNotEmpty)
              Text(cat, style: const TextStyle(fontSize: 11, color: Colors.black45)),
            if (date.isNotEmpty)
              Text('$date  $from – $to',
                  style: const TextStyle(fontSize: 10, color: Colors.black38)),
          ])),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
                color: const Color(0xFF2E7D32).withOpacity(0.10),
                borderRadius: BorderRadius.circular(8)),
            child: const Text('AVAILABLE', style: TextStyle(
                fontSize: 9, fontWeight: FontWeight.w800,
                color: Color(0xFF2E7D32)))),
        ])));
  }
}

class _DetailBookingCard extends StatelessWidget {
  final Map<String,dynamic> booking;
  const _DetailBookingCard({required this.booking});
  @override
  Widget build(BuildContext context) {
    final isVehicle = booking['_kind'] == 'vehicle';
    final title     = isVehicle
        ? (booking['vehicle_number']?.toString() ?? '—')
        : 'Rack ${booking['rack_code'] ?? '—'}';
    final sub       = isVehicle
        ? (booking['provider_name'] ?? booking['owner_name'] ?? '')
        : (booking['warehouse_name'] ?? '');
    final status    = booking['status']?.toString().toLowerCase() ?? 'pending';
    final color     = status == 'accepted' ? const Color(0xFF2E7D32)
        : status == 'rejected' ? Colors.red : const Color(0xFFFF8F00);
    return Card(
      margin: const EdgeInsets.only(bottom: 10),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      elevation: 2,
      child: Padding(padding: const EdgeInsets.all(14),
        child: Row(children: [
          Icon(isVehicle ? Icons.local_shipping_rounded
              : Icons.inventory_2_rounded, color: color, size: 26),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
              children: [
            Text(title, style: const TextStyle(fontSize: 13,
                fontWeight: FontWeight.w800)),
            if (sub.toString().isNotEmpty)
              Text(sub.toString(), style: const TextStyle(
                  fontSize: 11, color: Colors.black45)),
          ])),
          Container(padding: const EdgeInsets.symmetric(
              horizontal: 8, vertical: 4),
            decoration: BoxDecoration(color: color.withOpacity(0.12),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: color.withOpacity(0.3))),
            child: Text(status.toUpperCase(),
                style: TextStyle(fontSize: 9, fontWeight: FontWeight.w800,
                    color: color))),
        ])));
  }
}

class _DetailNotifCard extends StatelessWidget {
  final Map<String,dynamic> notif;
  const _DetailNotifCard({required this.notif});
  @override
  Widget build(BuildContext context) {
    final type  = notif['notification_type']?.toString() ?? '';
    final read  = notif['is_read'] == true;
    final color = type.contains('accept') ? const Color(0xFF2E7D32)
        : type.contains('reject') ? const Color(0xFFD32F2F)
        : const Color(0xFF0288D1);
    final icon  = type.contains('accept') ? Icons.check_circle_rounded
        : type.contains('reject') ? Icons.cancel_rounded
        : Icons.notifications_rounded;
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: read ? Colors.white : color.withOpacity(0.05),
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: read
            ? Colors.grey.shade200 : color.withOpacity(0.25))),
      child: Row(children: [
        Container(width: 38, height: 38,
          decoration: BoxDecoration(color: color.withOpacity(0.12),
              shape: BoxShape.circle),
          child: Icon(icon, color: color, size: 18)),
        const SizedBox(width: 12),
        Expanded(child: Text(notif['message']?.toString() ?? '',
            style: TextStyle(fontSize: 12,
                fontWeight: read ? FontWeight.w500 : FontWeight.w800))),
        if (!read)
          Container(width: 8, height: 8,
              decoration: BoxDecoration(color: color, shape: BoxShape.circle)),
      ]));
  }
}

// ─── Farmer Notifications Sheet (bell icon) ───────────────────────────────────
class _FarmerNotificationsSheet extends StatefulWidget {
  final VoidCallback onRead;
  const _FarmerNotificationsSheet({required this.onRead});
  @override
  State<_FarmerNotificationsSheet> createState() =>
      _FarmerNotificationsSheetState();
}

class _FarmerNotificationsSheetState
    extends State<_FarmerNotificationsSheet> {
  List<Map<String,dynamic>> _notifs = [];
  bool _loading = true;
  String? _error;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      _notifs = await ApiService.getFarmerNotifications();
      if (mounted) { setState(() => _loading = false); widget.onRead(); }
    } catch (e) {
      if (mounted) {
        setState(() {
        _error = ApiService.friendlyError(e); _loading = false; });
      }
    }
  }

  Color _color(String type) => type.contains('accept')
      ? const Color(0xFF2E7D32) : type.contains('reject')
      ? const Color(0xFFD32F2F) : const Color(0xFF0288D1);

  IconData _icon(String type) => type.contains('accept')
      ? Icons.check_circle_rounded : type.contains('reject')
      ? Icons.cancel_rounded : Icons.notifications_rounded;

  @override
  Widget build(BuildContext context) {
    return Container(
      height: MediaQuery.of(context).size.height * 0.70,
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      child: Column(children: [
        const SizedBox(height: 12),
        Container(width: 40, height: 4,
            decoration: BoxDecoration(color: Colors.grey.shade300,
                borderRadius: BorderRadius.circular(2))),
        const SizedBox(height: 16),
        const Padding(padding: EdgeInsets.symmetric(horizontal: 20),
          child: Row(children: [
            Icon(Icons.notifications_rounded,
                color: Color(0xFF2E7D32), size: 24),
            SizedBox(width: 10),
            Expanded(child: Text('Booking Notifications',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900,
                    color: Color(0xFF1A1A2E)))),
          ])),
        const SizedBox(height: 12),
        const Divider(height: 1),
        Expanded(child: _loading
            ? const Center(child: CircularProgressIndicator(
                color: Color(0xFF2E7D32)))
            : _error != null
              ? Center(child: Text(_error!,
                  style: const TextStyle(color: Colors.red)))
              : _notifs.isEmpty
                ? const Center(child: Column(mainAxisSize: MainAxisSize.min,
                    children: [
                      Text('🔔', style: TextStyle(fontSize: 40)),
                      SizedBox(height: 8),
                      Text('No notifications yet',
                          style: TextStyle(fontSize: 14, color: Colors.black45,
                              fontWeight: FontWeight.w700)),
                    ]))
                : RefreshIndicator(
                    onRefresh: _load,
                    color: const Color(0xFF2E7D32),
                    child: ListView.builder(
                      padding: const EdgeInsets.all(16),
                      itemCount: _notifs.length,
                      itemBuilder: (_, i) {
                        final n    = _notifs[i];
                        final type = n['notification_type']?.toString() ?? '';
                        final read = n['is_read'] == true;
                        final c    = _color(type);
                        return Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: read ? Colors.white : c.withOpacity(0.05),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(color: read
                                ? Colors.grey.shade200 : c.withOpacity(0.25))),
                          child: Row(children: [
                            Container(width: 38, height: 38,
                              decoration: BoxDecoration(
                                  color: c.withOpacity(0.12),
                                  shape: BoxShape.circle),
                              child: Icon(_icon(type), color: c, size: 18)),
                            const SizedBox(width: 12),
                            Expanded(child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(n['message']?.toString() ?? '',
                                    style: TextStyle(fontSize: 13,
                                        fontWeight: read
                                            ? FontWeight.w500
                                            : FontWeight.w800)),
                              ])),
                            if (!read)
                              Container(width: 8, height: 8,
                                decoration: BoxDecoration(
                                    color: c, shape: BoxShape.circle)),
                          ]));
                      }))),
      ]));
  }
}
