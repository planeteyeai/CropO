import 'dart:async';
import '../utils/mixpanel_events.dart';
import 'dart:convert';
import 'dart:developer' as dev;
import 'dart:math' show sqrt, sin, cos, atan2, pi;
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../constants/app_strings.dart';
import 'package:flutter/services.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';

import '../config/app_env.dart';
import '../services/subscription_service.dart';
import '../constants/app_constants.dart';
import '../services/api_service.dart';
import '../services/diary_service.dart';
import '../services/crop_journey_service.dart';
import '../utils/vehicle_helpers.dart';
import 'chat_thread_screen.dart';
import '../services/chat_service.dart';
import 'farmer_rack_booking_screen.dart' show FarmerRackBookingScreen;
import '../widgets/photo_picker_field.dart';
import '../widgets/crop_batch_dropdown.dart';
import 'warehouse_manager_screen.dart' show WarehouseManagerScreen, WMView;

import '../widgets/tx.dart';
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
    if (_key.isEmpty) {
      throw Exception('Location search is temporarily unavailable.');
    }

    final keyword = customKeyword.isNotEmpty ? customKeyword : _keyword(category);
    final uri = Uri.https('maps.googleapis.com',
        '/maps/api/place/nearbysearch/json', {
      'location':   '$lat,$lng',
      'radius':     '$radiusM',
      'keyword':    keyword,
      'key':        _key,
    });

    final r = await http.get(uri).timeout(const Duration(seconds: 20));
    if (r.statusCode != 200) {
      throw Exception('Location search failed. Please try again.');
    }

    final j = jsonDecode(r.body) as Map<String, dynamic>;
    final status = j['status'] as String? ?? '';
    if (status == 'REQUEST_DENIED') {
      throw Exception('Location search is temporarily unavailable.');
    }
    if (status == 'ZERO_RESULTS') return [];
    if (status != 'OK') {
      throw Exception('Location search failed. Please try again.');
    }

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

  // PageView for the two main panels (0 = Warehouses, 1 = Vehicles)
  final PageController _pageCtrl = PageController();
  int _pageIdx = 0;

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
    // Track screen view
    MixpanelEvents.trackScreenViewed(screenName: 'Market Storage');
    
    _entryCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 700))..forward();
    _fetchPlaces();
    _fetchHistory();
    _fetchRegisteredWarehouses();
    _loadNotifCount();
    _pageCtrl.addListener(() {
      final page = _pageCtrl.page?.round() ?? 0;
      if (page != _pageIdx && mounted) setState(() => _pageIdx = page);
    });
  }

  Future<void> _loadNotifCount() async {
    try {
      final list = await ApiService.getAllFarmerNotifications();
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
      final list = await ApiService.getWarehouseList(search: search);
      if (mounted) setState(() { _regWarehouses = list; _regLoading = false; });

        // ── Diagnostic: log the raw fields for the first warehouse so we can
        // see exactly what (if anything) the backend returns for photos.
        // Remove once photo display is confirmed working.
        if (list.isNotEmpty) {
          final w = list.first;
          final photoKeys = w.keys.where((k) =>
              k.toLowerCase().contains('picture') ||
              k.toLowerCase().contains('image') ||
              k.toLowerCase().contains('photo')).toList();
          dev.log('📷 Warehouse list — first entry "${w['warehouse_name'] ?? w['name']}": '
              'all keys = ${w.keys.toList()}');
          if (photoKeys.isEmpty) {
            dev.log('📷 Warehouse list — photo-related fields found: NONE');
          } else {
            final photoValues = <String, dynamic>{};
            for (final k in photoKeys) {
              photoValues[k] = w[k];
            }
            dev.log('📷 Warehouse list — photo-related fields found: $photoValues');
          }
        }
    } catch (e) {
      dev.log('Failed to load registered warehouses: $e');
      if (mounted) setState(() => _regLoading = false);
    }
  }

  @override
  void dispose() {
    _entryCtrl.dispose();
    _pageCtrl.dispose();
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
      SnackBar(content: TX(m), behavior: SnackBarBehavior.floating));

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

  Widget _buildBody() {
    return PageView(
      controller: _pageCtrl,
      onPageChanged: (i) => setState(() => _pageIdx = i),
      children: [
        // Page 0: Warehouse owners list
        _WarehouseListPage(
          warehouses: _regWarehouses,
          loading: _regLoading,
          mapResults: _results,
          mapLoading: _loading,
          mapError: _error,
          history: _history,
          histLoading: _histLoading,
          histError: _histError,
          histDays: _histDays,
          scrollCtrl: _scrollCtrl,
          entryCtrl: _entryCtrl,
          fieldLat: widget.fieldLat,
          fieldLon: widget.fieldLon,
          onFetchHistory: (d) { setState(() => _histDays = d); _fetchHistory(); },
          onOpenDetail: _openDetail,
          onOpenMaps: _openMaps,
        ),
        // Page 1: Vehicles only
        const _VehicleListPage(),
        // Page 2: Unified My Bookings (rack + vehicle)
        const _MyBookingsPage(),
      ],
    );
  }

  Widget _buildHeader(double top) => Container(
    padding: EdgeInsets.fromLTRB(16, top + 12, 16, 16),
    decoration: const BoxDecoration(
      color: Colors.white,
      border: Border(bottom: BorderSide(color: Color(0xFFF0F0F0))),
    ),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        GestureDetector(onTap: () => Navigator.of(context).pop(),
          child: Container(width: 36, height: 36,
            decoration: const BoxDecoration(shape: BoxShape.circle,
                color: Color(0xFFF5F5F5)),
            child: const Icon(Icons.close, color: Color(0xFF1A1A2E), size: 18))),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
            children: [
          Text(AppStrings.of(context).marketStorage, style: const TextStyle(fontSize: 20,
              fontWeight: FontWeight.w900, color: Color(0xFF1A1A2E))),
          Text('${tr('Near ')}${widget.fieldName}', style: const TextStyle(
              fontSize: 13, color: Colors.black45, fontWeight: FontWeight.w600)),
        ])),
        Row(mainAxisSize: MainAxisSize.min, children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
            decoration: BoxDecoration(color: const Color(0xFFF5F5F5),
                borderRadius: BorderRadius.circular(6)),
            child: Text(AppStrings.of(context).places, style: const TextStyle(fontSize: 12,
                color: Colors.black54, fontWeight: FontWeight.w700))),
          const SizedBox(width: 8),
          GestureDetector(
            onTap: () => showModalBottomSheet(
              context: context, backgroundColor: Colors.transparent,
              builder: (_) => _RadiusPicker(current: _radius,
                  onPick: (r) { setState(() => _radius = r); _fetchPlaces(); })),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                  color: const Color(0xFFF5F5F5),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: const Color(0xFFEBEBEB))),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.radar, color: Color(0xFFFF385C), size: 14),
                const SizedBox(width: 4),
                Text('$_radius${tr(' km')}', style: const TextStyle(fontSize: 13,
                    color: Color(0xFF1A1A2E), fontWeight: FontWeight.w700)),
                const Icon(Icons.arrow_drop_down, color: Color(0xFF1A1A2E), size: 14),
              ]))),
          const SizedBox(width: 8),
          // Bell — farmer booking notifications (accept/reject)
          GestureDetector(
            onTap: () => _showFarmerNotificationsSheet(),
            child: Stack(clipBehavior: Clip.none, children: [
              Container(
                width: 34, height: 34,
                decoration: const BoxDecoration(
                  color: Color(0xFFF5F5F5),
                  shape: BoxShape.circle),
                child: const Icon(Icons.notifications_rounded,
                    color: Color(0xFFFF385C), size: 18)),
              if (_notifCount > 0)
                Positioned(right: 0, top: 0,
                  child: Container(
                    width: 14, height: 14,
                    decoration: const BoxDecoration(
                        color: Color(0xFFE53935), shape: BoxShape.circle),
                    child: Center(child: TX('$_notifCount',
                        style: const TextStyle(color: Colors.white,
                            fontSize: 11, fontWeight: FontWeight.w900))))),
            ])),
        ]),
      ]),
      const SizedBox(height: 14),
      Container(height: 42,
        decoration: BoxDecoration(color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: const Color(0xFFEBEBEB)),
            boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04),
                blurRadius: 8, offset: const Offset(0,2))]),
        child: Row(children: [
          const SizedBox(width: 12),
          const Icon(Icons.search_rounded, color: Color(0xFFFF385C), size: 20),
          const SizedBox(width: 8),
          Expanded(child: TextField(controller: _searchCtrl,
            style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600),
            decoration: InputDecoration(
              hintText: tr('Search warehouses, cold storage...'),
              hintStyle: const TextStyle(color: Color(0xFF9CA3AF), fontSize: 14),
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
              decoration: const BoxDecoration(color: Color(0xFFFF385C),
                  borderRadius: BorderRadius.horizontal(
                      right: Radius.circular(12))),
              child: const Center(child: TX('Go', style: TextStyle(
                  fontSize: 14, fontWeight: FontWeight.w900, color: Colors.white))))),
        ])),
    ]),
  );


  Widget _buildCategoryBar() {
    return Container(
      color: Colors.white,
      child: Row(children: [
        _pageTab(0, '🏭 Warehouses',  const Color(0xFFFF385C)),
        _pageTab(1, '🚛 Vehicles',    const Color(0xFFFF385C)),
        _pageTab(2, '📋 My Bookings', const Color(0xFFFF385C)),
      ]),
    );
  }

  Widget _pageTab(int idx, String label, Color color) {
    final active = _pageIdx == idx;
    return Expanded(
      child: GestureDetector(
        onTap: () => _pageCtrl.animateToPage(idx,
            duration: const Duration(milliseconds: 300), curve: Curves.easeInOut),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 12),
          decoration: BoxDecoration(
            color: active ? color : Colors.white,
            border: Border(bottom: BorderSide(
                color: active ? color : Colors.grey.shade200, width: 2.5)),
          ),
          child: TX(label, textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800,
              color: active ? Colors.white : Colors.black54)),
        ),
      ),
    );
  }

  void _showWarehouseOwnersSheet() {}

  void _showAvailableRacksSheet() {
    showModalBottomSheet(
      context: context, isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const _AvailableRacksSheet());
  }
}

// -- Page 0: Warehouse list panel ------------------------------------------
class _WarehouseListPage extends StatelessWidget {
  final List<Map<String,dynamic>> warehouses;
  final bool loading;
  final List<PlaceResult> mapResults;
  final bool mapLoading;
  final String? mapError;
  final MarketHistoryResult? history;
  final bool histLoading;
  final String? histError;
  final int histDays;
  final ScrollController scrollCtrl;
  final AnimationController entryCtrl;
  final double fieldLat, fieldLon;
  final void Function(int days) onFetchHistory;
  final void Function(PlaceResult) onOpenDetail;
  final void Function(PlaceResult) onOpenMaps;
  const _WarehouseListPage({
    required this.warehouses, required this.loading,
    required this.mapResults, required this.mapLoading, required this.mapError,
    required this.history, required this.histLoading, required this.histError,
    required this.histDays, required this.scrollCtrl, required this.entryCtrl,
    required this.fieldLat, required this.fieldLon,
    required this.onFetchHistory, required this.onOpenDetail, required this.onOpenMaps,
  });
  @override
  Widget build(BuildContext context) {
    // Show registered warehouses FIRST without waiting for OSM/Places
    if (warehouses.isEmpty && loading) {
      return const Center(child: CircularProgressIndicator(color: AppColors.primary));
    }
    return ListView.builder(
      controller: scrollCtrl,
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 32),
      itemCount: mapResults.length + 2,
      itemBuilder: (_, i) {
        if (i == 0) return _WarehouseOwnersList(warehouses: warehouses, loading: loading);
        if (i == 1) {
          if (mapLoading) {
            return const Padding(padding: EdgeInsets.symmetric(vertical: 16),
            child: Center(child: CircularProgressIndicator(color: AppColors.primary)));
          }
          if (mapError != null) return const SizedBox.shrink();
          if (mapResults.isEmpty) return const SizedBox.shrink();
          return const SizedBox.shrink();
        }
        if (mapLoading || i - 2 >= mapResults.length) return const SizedBox.shrink();
        final p = mapResults[i - 2];
        return _PlaceCard(place: p, distance: p.distanceKm(fieldLat, fieldLon),
          onTap: () => onOpenDetail(p), onNav: () => onOpenMaps(p),
          index: i - 2, entryCtrl: entryCtrl);
      });
  }
}

// -- Warehouse owners inline list (tappable -> owner profile) ---------------
class _WarehouseOwnersList extends StatefulWidget {
  final List<Map<String,dynamic>> warehouses;
  final bool loading;
  const _WarehouseOwnersList({required this.warehouses, required this.loading});
  @override
  State<_WarehouseOwnersList> createState() => _WarehouseOwnersListState();
}

class _WarehouseOwnersListState extends State<_WarehouseOwnersList> {
  String _filter = 'All'; // 'All' | 'Normal' | 'Cold'
  List<Map<String,dynamic>> _invitations = [];
  bool _loadingInvites = true;
  Set<String> _respondedIds = {};
  static const _respondedIdsKey = 'invitations_responded_ids_v1';

  @override
  void initState() {
    super.initState();
    // Track screen view
    MixpanelEvents.trackScreenViewed(screenName: 'Market Storage');
    
    _loadRespondedIds().then((_) => _loadInvitations());
  }

  Future<void> _loadRespondedIds() async {
    final prefs = await SharedPreferences.getInstance();
    _respondedIds = (prefs.getStringList(_respondedIdsKey) ?? []).toSet();
  }

  Future<void> _markResponded(String id) async {
    _respondedIds.add(id);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setStringList(_respondedIdsKey, _respondedIds.toList());
  }

  Future<void> _loadInvitations() async {
    try {
      final invites = await ApiService.getReceivedInvitations(status: 'pending');
      // Filter out anything already responded to on this device — a
      // safety net against a stale "still pending" read if the backend
      // hasn't fully committed the accept/decline yet by the time the
      // farmer navigates back to this tab.
      final filtered = invites.where((inv) {
        final id = inv['id']?.toString();
        return id == null || !_respondedIds.contains(id);
      }).toList();
      if (mounted) setState(() { _invitations = filtered; _loadingInvites = false; });
    } catch (_) {
      if (mounted) setState(() => _loadingInvites = false);
    }
  }

  Future<void> _respond(Map<String,dynamic> invite, String status) async {
    final id = invite['id'] as int? ?? int.tryParse(invite['id']?.toString() ?? '');
    if (id == null) return;
    setState(() => _invitations.remove(invite)); // optimistic — feels instant
    await _markResponded(id.toString()); // persisted immediately — never reappears on this device
    try {
      final res = await ApiService.respondToInvitation(invitationId: id, status: status);
      final ok = res['success'] as bool? ?? true; // some backends omit this on PATCH; don't block on it
      if (ok && status == 'accepted' && mounted) {
        // Straight into "ask for quotation" for the exact rack that was
        // offered — the invitation already carries everything needed to
        // build the warehouse context, so there's no re-searching involved.
        final warehouse = {
          'id':                invite['warehouse_user_id'] ?? invite['warehouse_id'],
          'warehouse_name':    invite['warehouse_name'],
          'location':          invite['warehouse_location'],
        };
        showModalBottomSheet(context: context, isScrollControlled: true,
          backgroundColor: Colors.transparent,
          builder: (_) => _WarehouseOwnerDetailSheet(
            warehouse: warehouse,
            autoOpenRackCode: invite['rack_code']?.toString(),
          ),
        );
      }
    } catch (_) {
      // Network call itself failed — put the card back so the farmer can
      // retry, and un-persist the "responded" mark since nothing was
      // actually recorded server-side.
      if (mounted) setState(() => _invitations.add(invite));
      _respondedIds.remove(id.toString());
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_respondedIdsKey, _respondedIds.toList());
    }
  }

  Widget _invitationsBanner() {
    if (_loadingInvites || _invitations.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 0, 4, 14),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.mail_rounded, size: 16, color: Color(0xFFFF385C)),
          const SizedBox(width: 6),
          Text('${tr('Warehouse Invitations (')}${_invitations.length})',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: Color(0xFF1A1A2E))),
        ]),
        const SizedBox(height: 10),
        ..._invitations.map((inv) {
          final whName = inv['warehouse_name']?.toString() ?? 'A warehouse';
          final location = inv['warehouse_location']?.toString() ?? '';
          final rackCode = inv['rack_code']?.toString() ?? '';
          final message = inv['message']?.toString() ?? '';
          return Container(
            margin: const EdgeInsets.only(bottom: 10),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: const Color(0xFFFFF1F2),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: const Color(0xFFFFE4E6)),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              TX(whName, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900)),
              if (location.isNotEmpty || rackCode.isNotEmpty)
                Padding(padding: const EdgeInsets.only(top: 2),
                    child: TX([if (location.isNotEmpty) location, if (rackCode.isNotEmpty) 'Rack $rackCode'].join(' · '),
                        style: const TextStyle(fontSize: 12, color: Colors.black54))),
              if (message.isNotEmpty)
                Padding(padding: const EdgeInsets.only(top: 6),
                    child: TX(message, style: const TextStyle(fontSize: 13, fontStyle: FontStyle.italic, color: Colors.black87))),
              const SizedBox(height: 10),
              Row(children: [
                Expanded(child: OutlinedButton(
                  onPressed: () => _respond(inv, 'declined'),
                  style: OutlinedButton.styleFrom(
                      foregroundColor: Colors.black54,
                      side: const BorderSide(color: Color(0xFFE5E7EB)),
                      padding: const EdgeInsets.symmetric(vertical: 10)),
                  child: const TX('Decline', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                )),
                const SizedBox(width: 8),
                Expanded(child: ElevatedButton(
                  onPressed: () => _respond(inv, 'accepted'),
                  style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFFF385C), foregroundColor: Colors.white,
                      elevation: 0, padding: const EdgeInsets.symmetric(vertical: 10)),
                  child: const TX('Accept', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                )),
              ]),
            ]),
          );
        }),
      ]),
    );
  }

  void _openOwnerDetail(BuildContext ctx, Map<String,dynamic> w) =>
    showModalBottomSheet(context: ctx, isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _WarehouseOwnerDetailSheet(warehouse: w));

  void _openAddWarehouse(BuildContext context) {
    Navigator.of(context).push(MaterialPageRoute(
      builder: (_) => WarehouseManagerScreen(
        onBack: () => Navigator.of(context).pop(),
        startView: WMView.register,
      ),
    ));
  }

  Widget _filterChip(String label) {
    final active = _filter == label;
    return GestureDetector(
      onTap: () => setState(() => _filter = label),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
        decoration: BoxDecoration(
          color: active ? const Color(0xFF111827) : Colors.white,
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: active ? const Color(0xFF111827) : const Color(0xFFE5E7EB)),
        ),
        child: TX(label, style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800,
            color: active ? Colors.white : const Color(0xFF4B5563))),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (widget.loading) {
      return const Padding(padding: EdgeInsets.all(24),
      child: Center(child: CircularProgressIndicator(color: AppColors.primary)));
    }
    if (widget.warehouses.isEmpty) return const SizedBox.shrink();

    final filtered = _filter == 'All' ? widget.warehouses : widget.warehouses.where((w) {
      final type = w['storage_type']?.toString() ?? '';
      return _filter == 'Cold' ? type == 'cold' : type != 'cold';
    }).toList();

    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      _invitationsBanner(),
      // Filter Storage row
      Padding(padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
        child: Row(children: [
          const TX('FILTER STORAGE:', style: TextStyle(fontSize: 10,
              fontWeight: FontWeight.w800, color: Color(0xFF6B7280))),
          const Spacer(),
          _filterChip('All'),
          const SizedBox(width: 6),
          _filterChip('Normal'),
          const SizedBox(width: 6),
          _filterChip('Cold'),
        ]),
      ),
      // Section title + Add Warehouse
      Padding(padding: const EdgeInsets.fromLTRB(4, 0, 4, 12),
        child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(AppStrings.of(context).trustedWarehouses,
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900,
                  color: Color(0xFF1A1A2E))),
            const SizedBox(height: 2),
            const TX('Verified agricultural storage hosts in your region',
                style: TextStyle(fontSize: 11, color: Color(0xFF6B7280), height: 1.2)),
          ])),
          const SizedBox(width: 8),
          ElevatedButton.icon(
            onPressed: () => _openAddWarehouse(context),
            icon: const Icon(Icons.add, size: 16, color: Colors.white),
            label: const TX('Add Warehouse',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.bold, color: Colors.white)),
            style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFFFF385C),
              elevation: 0,
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
            ),
          ),
        ]),
      ),
      if (filtered.isEmpty)
        Padding(padding: const EdgeInsets.symmetric(vertical: 24),
          child: Center(child: Text('${tr('No ')}${_filter.toLowerCase()}${tr(' storage warehouses nearby.')}',
              style: const TextStyle(color: Colors.black45, fontSize: 13)))),
      ...filtered.map((w) {
        final name     = w['warehouse_name']?.toString() ?? w['name']?.toString() ?? 'Warehouse';
        final location = w['location']?.toString() ?? w['address']?.toString() ?? '';
        final type     = w['storage_type']?.toString() ?? '';
        final capacity = w['capacity']?.toString() ?? w['capacity_tons']?.toString() ?? '';
        final rate     = w['rate_per_ton']?.toString() ?? w['rate']?.toString() ?? '';
        final isCold   = type == 'cold';
        final owner    = [
          w['first_name']?.toString() ?? '',
          w['last_name']?.toString() ?? '',
        ].where((s) => s.isNotEmpty).join(' ').trim();
        // Photo fields — not yet provided by the backend; these keys are a
        // Display MUST use the presigned *_url fields — warehouse_picture /
        // warehouse_profile_picture are bare S3 keys (e.g. "Warehouse/12/x.jpg"),
        // not loadable URLs, per the backend's photo API spec.
        final coverUrl   = w['warehouse_picture_url']?.toString() ?? w['cover_image_url']?.toString() ?? w['image_url']?.toString();
        final profileUrl = w['warehouse_profile_picture_url']?.toString() ?? w['profile_image_url']?.toString() ?? w['owner_image_url']?.toString();
        final initials   = owner.isNotEmpty
            ? owner.trim().split(RegExp(r'\s+')).map((s) => s[0]).take(2).join().toUpperCase()
            : name.isNotEmpty ? name[0].toUpperCase() : '?';

        return GestureDetector(
          onTap: () => _openOwnerDetail(context, w),
          child: Container(
            margin: const EdgeInsets.only(bottom: 14),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: const Color(0xFFEBEBEB)),
              boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 10, offset: const Offset(0, 3))],
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Stack(clipBehavior: Clip.none, children: [
                PhotoDisplay(url: coverUrl, height: 150, placeholderIcon: Icons.warehouse_rounded,
                    useDummyWarehousePhoto: true, seed: name),
                Positioned(
                  top: 12, left: 12,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                    decoration: BoxDecoration(color: Colors.white.withOpacity(0.95), borderRadius: BorderRadius.circular(20)),
                    child: TX(isCold ? 'COLD STORAGE' : 'NORMAL STORAGE',
                        style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800,
                            color: isCold ? const Color(0xFF0369A1) : const Color(0xFF7A4D00))),
                  ),
                ),
                Positioned(
                  bottom: -18, right: 16,
                  child: Container(
                    padding: const EdgeInsets.all(2),
                    decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                    child: PhotoDisplay(url: profileUrl, shape: PhotoFieldShape.circle,
                        width: 44, height: 44, initials: initials),
                  ),
                ),
              ]),
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 22, 14, 14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  TX(name, style: const TextStyle(fontSize: 15,
                      fontWeight: FontWeight.w800, color: Color(0xFF1A1A2E))),
                  if (location.isNotEmpty) ...[
                    const SizedBox(height: 3),
                    Row(children: [
                      const Icon(Icons.location_on_rounded, size: 13, color: Color(0xFFFF385C)),
                      const SizedBox(width: 3),
                      Expanded(child: TX(location, maxLines: 1, overflow: TextOverflow.ellipsis,
                          style: const TextStyle(fontSize: 12.5, color: Colors.black45))),
                    ]),
                  ],
                  if (owner.isNotEmpty) ...[
                    const SizedBox(height: 6),
                    Row(children: [
                      const TX('Host: ', style: TextStyle(fontSize: 11, color: Colors.grey)),
                      Container(
                        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                        decoration: BoxDecoration(color: Colors.grey.shade100, borderRadius: BorderRadius.circular(6)),
                        child: TX(owner, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700)),
                      ),
                    ]),
                  ],
                  const Divider(height: 20, color: Color(0xFFF0F0F0)),
                  Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
                    Row(children: [
                      if (rate.isNotEmpty)
                        RichText(text: TextSpan(children: [
                          TextSpan(text: '₹$rate', style: const TextStyle(fontSize: 15,
                              fontWeight: FontWeight.w900, color: Color(0xFF1A1A2E))),
                          TextSpan(text: tr(' /ton/mo'), style: const TextStyle(fontSize: 11, color: Colors.black45)),
                        ]))
                      else if (capacity.isNotEmpty)
                        Text('$capacity${tr(' tons capacity')}', style: const TextStyle(
                            fontSize: 13, fontWeight: FontWeight.w700, color: Colors.black54)),
                    ]),
                    const Icon(Icons.chevron_right_rounded, color: Colors.black26),
                  ]),
                ]),
              ),
            ]),
          ),
        );
      }),
      const SizedBox(height: 8),
    ]);
  }
}

class _VehicleBookingFormSheet extends StatefulWidget {
  final Map<String,dynamic> vehicle;
  const _VehicleBookingFormSheet({required this.vehicle});
  @override
  State<_VehicleBookingFormSheet> createState() => _VehicleBookingFormSheetState();
}

class _VehicleBookingFormSheetState extends State<_VehicleBookingFormSheet> {
  static const _green = Color(0xFF2E7D32);
  late DateTime _date;
  TimeOfDay _from = const TimeOfDay(hour: 10, minute: 0);
  TimeOfDay _to = const TimeOfDay(hour: 12, minute: 0);
  final _noteCtrl = TextEditingController();
  final _pickupLocationCtrl = TextEditingController();
  final _destinationLocationCtrl = TextEditingController();
  String? _batchId;

  @override
  void initState() {
    super.initState();
    // Track screen view
    MixpanelEvents.trackScreenViewed(screenName: 'Market Storage');
    
    final avail = widget.vehicle['available_date']?.toString();
    _date = DateTime.tryParse(avail ?? '') ?? DateTime.now();
  }

  @override
  void dispose() {
    _noteCtrl.dispose();
    _pickupLocationCtrl.dispose();
    _destinationLocationCtrl.dispose();
    super.dispose();
  }

  String _d(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2,'0')}-${d.day.toString().padLeft(2,'0')}';
  String _t(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2,'0')}:${t.minute.toString().padLeft(2,'0')}:00';

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    final number = widget.vehicle['vehicle_number']?.toString() ?? '';
    return Container(
      decoration: const BoxDecoration(color: Color(0xFFF6F4F0),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + bottom),
      child: SafeArea(top: false, child: Column(
        mainAxisSize: MainAxisSize.min, children: [
        Center(child: Container(
          margin: const EdgeInsets.only(bottom: 14),
          width: 40, height: 4,
          decoration: BoxDecoration(color: Colors.grey.shade400,
              borderRadius: BorderRadius.circular(2)))),
        Row(children: [
          const Icon(Icons.local_shipping_rounded, color: _green),
          const SizedBox(width: 8),
          Expanded(child: Text('${tr('Book ')}$number',
              style: const TextStyle(fontSize: 17, fontWeight: FontWeight.w900,
                  color: Color(0xFF1B5E20)))),
          IconButton(icon: const Icon(Icons.close_rounded),
              onPressed: () => Navigator.pop(context)),
        ]),
        const SizedBox(height: 8),
        _tile(Icons.calendar_today_rounded, 'Date', _d(_date), () async {
          final p = await showDatePicker(context: context, initialDate: _date,
            firstDate: DateTime.now().subtract(const Duration(days: 1)),
            lastDate: DateTime.now().add(const Duration(days: 365)));
          if (p != null) setState(() => _date = p);
        }),
        _tile(Icons.schedule_rounded, 'From', _from.format(context), () async {
          final p = await showTimePicker(context: context, initialTime: _from);
          if (p != null) setState(() => _from = p);
        }),
        _tile(Icons.schedule_outlined, 'To', _to.format(context), () async {
          final p = await showTimePicker(context: context, initialTime: _to);
          if (p != null) setState(() => _to = p);
        }),
        const SizedBox(height: 4),
        CropBatchDropdown(
          value: _batchId,
          onChanged: (value) => setState(() => _batchId = value),
        ),
        const SizedBox(height: 10),
        TextField(controller: _pickupLocationCtrl,
          decoration: InputDecoration(
            labelText: tr('Pickup location (optional)'),
            filled: true, fillColor: Colors.white,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)))),
        const SizedBox(height: 8),
        TextField(controller: _destinationLocationCtrl,
          decoration: InputDecoration(
            labelText: tr('Destination (optional)'),
            filled: true, fillColor: Colors.white,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)))),
        const SizedBox(height: 8),
        TextField(controller: _noteCtrl, maxLines: 2,
          decoration: InputDecoration(
            labelText: tr('Note (optional)'),
            filled: true, fillColor: Colors.white,
            border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)))),
        const SizedBox(height: 16),
        SizedBox(width: double.infinity, child: ElevatedButton(
          onPressed: _batchId == null ? null : () => Navigator.pop(context, {
            'date': _d(_date), 'from': _t(_from), 'to': _t(_to),
            'note': _noteCtrl.text.trim(),
            'batch_id': _batchId!,
            'pickup_location': _pickupLocationCtrl.text.trim(),
            'destination_location': _destinationLocationCtrl.text.trim(),
          }),
          style: ElevatedButton.styleFrom(backgroundColor: _green,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(vertical: 16),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14))),
          child: const TX('Send booking request',
              style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)))),
      ])),
    );
  }

  Widget _tile(IconData icon, String label, String value, VoidCallback onTap) =>
    Padding(padding: const EdgeInsets.only(bottom: 10),
      child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          decoration: BoxDecoration(color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.grey.shade200)),
          child: Row(children: [
            Icon(icon, size: 18, color: _green),
            const SizedBox(width: 12),
            TX(label, style: const TextStyle(fontWeight: FontWeight.w600,
                color: Color(0xFF1B5E20))),
            const Spacer(),
            TX(value, style: const TextStyle(fontWeight: FontWeight.w800)),
            const Icon(Icons.chevron_right_rounded, color: Colors.grey),
          ]))));
}

// -- Page 1: Vehicle list panel (VEHICLES only) ----------------------------
class _VehicleListPage extends StatefulWidget {
  const _VehicleListPage();
  @override State<_VehicleListPage> createState() => _VehicleListPageState();
}
class _VehicleListPageState extends State<_VehicleListPage> {
  static const _blue = Color(0xFFFF385C);
  List<Map<String,dynamic>> _vehicles = [];
  bool _loadingV = true;
  String? _errorV;
  int? _bookingAssetId;
  @override
  void initState() { super.initState();
    // Track screen view
    MixpanelEvents.trackScreenViewed(screenName: 'Market Storage');
     _loadVehicles(); }
  Future<void> _loadVehicles() async {
    setState(() { _loadingV = true; _errorV = null; });
    try {
      _vehicles = await ApiService.getAvailableVehicles();
      if (mounted) setState(() => _loadingV = false);
      // Diagnostic: see exactly what fields the backend returns for photos,
      // since vehicle_picture/vehicle_profile_picture are documented as
      // bare S3 keys — this shows whether a *_url variant actually exists.
      if (_vehicles.isNotEmpty) {
        final v = _vehicles.first;
        final photoKeys = v.keys.where((k) =>
            k.toLowerCase().contains('picture') ||
            k.toLowerCase().contains('image') ||
            k.toLowerCase().contains('photo')).toList();
        dev.log('🚚 Vehicle list — first entry "${v['vehicle_number']}": all keys = ${v.keys.toList()}');
        if (photoKeys.isEmpty) {
          dev.log('🚚 Vehicle list — photo-related fields found: NONE');
        } else {
          final photoValues = <String, dynamic>{};
          for (final k in photoKeys) {
            photoValues[k] = v[k];
          }
          dev.log('🚚 Vehicle list — photo-related fields found: $photoValues');
        }
      }
    }
    catch (e) { if (mounted) setState(() { _errorV = ApiService.friendlyError(e); _loadingV = false; }); }
  }
  Future<void> _book(Map<String,dynamic> v) async {
    final result = await showModalBottomSheet<Map<String,String>>(
      context: context, isScrollControlled: true, backgroundColor: Colors.transparent,
      builder: (_) => _VehicleBookingFormSheet(vehicle: v));
    if (result == null) return;
    final rawAssetId = v['asset_id'];
    final assetId = rawAssetId is num
        ? rawAssetId.toInt()
        : int.tryParse(rawAssetId?.toString() ?? '');
    if (assetId == null) return;
    setState(() => _bookingAssetId = assetId);
    try {
      await ApiService.createVehicleBooking(
        assetType: v['asset_type']?.toString() ?? 'warehouse', assetId: assetId,
        vehicleNumber: v['vehicle_number']?.toString() ?? '',
        bookingDate: result['date']!, startTime: result['from']!, endTime: result['to']!,
        farmerNote: result['note'] ?? '',
        pickupLocation: result['pickup_location'],
        destinationLocation: result['destination_location'],
        batchId: result['batch_id']!);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: TX('Booking request sent! Check My Bookings tab.'),
          backgroundColor: Color(0xFF2E7D32)));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: TX(ApiService.friendlyError(e)), backgroundColor: Colors.red));
      }
    } finally { if (mounted) setState(() => _bookingAssetId = null); }
  }

  Future<void> _showTransportDetails(Map<String, dynamic> vehicle) async {
    final rawId = vehicle['transport_id'] ?? vehicle['id'] ?? vehicle['asset_id'];
    final id = rawId is num ? rawId.toInt() : int.tryParse(rawId?.toString() ?? '');
    if (id == null || id <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: TX('This vehicle has no transport directory ID.')));
      return;
    }
    try {
      final detail = await ApiService.getTransportDirectoryVehicle(id);
      if (!mounted) return;
      final display = detail.entries.where((entry) => entry.value != null &&
          entry.value.toString().trim().isNotEmpty && entry.value is! Map &&
          entry.value is! List).toList();
      await showModalBottomSheet<void>(
        context: context,
        isScrollControlled: true,
        builder: (context) => SafeArea(child: Padding(
          padding: const EdgeInsets.all(20),
          child: Column(mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text('Transport profile · $id', style: const TextStyle(
                fontSize: 18, fontWeight: FontWeight.w800)),
            const SizedBox(height: 12),
            if (display.isEmpty)
              const TX('No profile details were returned.')
            else
              Flexible(child: ListView(shrinkWrap: true, children: display.map((entry) =>
                ListTile(dense: true,
                  title: TX(entry.key.replaceAll('_', ' ')),
                  subtitle: TX(entry.value.toString()),
                )).toList())),
          ]),
        )),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: TX(ApiService.friendlyError(e))));
      }
    }
  }
  @override
  Widget build(BuildContext context) {
    if (_loadingV) return const Center(child: CircularProgressIndicator(color: _blue));
    if (_errorV != null) {
      return Center(child: Padding(padding: const EdgeInsets.all(24),
        child: TX(_errorV!, textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.red))));
    }
    if (_vehicles.isEmpty) {
      return const Center(child: Column(mainAxisSize: MainAxisSize.min,
        children: [
          TX('🚛', style: TextStyle(fontSize: 48)),
          SizedBox(height: 12),
          TX('No vehicles available', style: TextStyle(fontSize: 15,
              fontWeight: FontWeight.w700, color: Colors.black54)),
          SizedBox(height: 6),
          TX('Drivers must publish active availability before vehicles appear.',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 12, color: Colors.black45)),
        ]));
    }
    return RefreshIndicator(onRefresh: _loadVehicles, color: _blue,
      child: ListView.builder(
        padding: const EdgeInsets.all(14),
        itemCount: _vehicles.length,
        itemBuilder: (_, i) {
          final v = _vehicles[i];
          final assetId = (v['asset_id'] is num) ? (v['asset_id'] as num).toInt() : null;
          final booking = assetId != null && _bookingAssetId == assetId;
          return _VehicleCard(vehicle: v, booking: booking, onBook: () => _book(v),
              onDetails: () => _showTransportDetails(v));
        }));
  }
}


// -- _VehicleCard (used by _VehicleListPage) --------------------------------
class _VehicleCard extends StatelessWidget {
  final Map<String,dynamic> vehicle;
  final bool booking;
  final VoidCallback onBook;
  final VoidCallback onDetails;
  const _VehicleCard({required this.vehicle, required this.booking,
      required this.onBook, required this.onDetails});
  static const _accent = Color(0xFFFF385C);
  @override
  Widget build(BuildContext context) {
    final number  = vehicle['vehicle_number']?.toString() ?? '--';
    final cat     = vehicle['vehicle_category']?.toString() ?? '';
    final capacity = vehicle['capacity']?.toString() ?? '';
    final owner   = vehicle['owner_name']?.toString() ?? '';
    final date    = vehicle['available_date']?.toString() ?? '';
    final from    = vehicle['available_from']?.toString() ?? '';
    final to      = vehicle['available_to']?.toString() ?? '';
    final location = vehicle['warehouse_location']?.toString() ?? vehicle['location']?.toString() ?? '';
    // Prefer *_url fields (matching the confirmed warehouse convention) —
    // vehicle_picture/vehicle_profile_picture alone are bare S3 keys per
    // the backend's photo API spec, not directly loadable.
    final photoUrl = vehicle['vehicle_picture_url']?.toString() ?? vehicle['vehicle_picture']?.toString() ?? vehicle['vehicle_image_url']?.toString() ?? vehicle['photo_url']?.toString();
    final driverPhotoUrl = vehicle['vehicle_profile_picture_url']?.toString() ?? vehicle['vehicle_profile_picture']?.toString();
    final ownerContact = vehicle['owner_contact'];
    final phone = (vehicle['owner_phone'] ?? vehicle['phone'] ??
            (ownerContact is Map
                ? (ownerContact['phone'] ?? ownerContact['phone_number'])
                : ownerContact))
        ?.toString() ?? '';

    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: const Color(0xFFEBEBEB)),
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 10, offset: const Offset(0, 3))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Stack(children: [
          PhotoDisplay(url: photoUrl, height: 150, placeholderIcon: vehicleCategoryIcon(cat)),
          Positioned(
            top: 12, left: 12,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(color: const Color(0xFF2E7D32), borderRadius: BorderRadius.circular(12)),
              child: const TX('AVAILABLE', style: TextStyle(fontSize: 10, fontWeight: FontWeight.w800, color: Colors.white)),
            ),
          ),
        ]),
        Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(color: const Color(0xFF1E293B), borderRadius: BorderRadius.circular(6)),
                child: TX(number, style: const TextStyle(fontSize: 10, color: Colors.white,
                    fontWeight: FontWeight.bold, letterSpacing: 0.3)),
              ),
            ]),
            const SizedBox(height: 8),
            Row(children: [
              Icon(vehicleCategoryIcon(cat), size: 17, color: _accent),
              const SizedBox(width: 6),
              Expanded(child: TX(vehicleCategoryLabel(cat), style: const TextStyle(
                  fontSize: 16, fontWeight: FontWeight.w900, color: _accent))),
            ]),
            if (location.isNotEmpty) ...[
              const SizedBox(height: 4),
              Row(children: [
                const Icon(Icons.location_on_outlined, size: 14, color: _accent),
                const SizedBox(width: 4),
                Expanded(child: TX(location, maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 12, color: Colors.black54))),
              ]),
            ],
            if (date.isNotEmpty) ...[
              const SizedBox(height: 6),
              Row(children: [
                const Icon(Icons.event_available_rounded, size: 13, color: Colors.black38),
                const SizedBox(width: 6),
                Expanded(child: TX('$date  $from – $to',
                    style: const TextStyle(fontSize: 12.5, color: Colors.black54))),
              ]),
            ],
            const SizedBox(height: 14),
            Row(children: [
              PhotoDisplay(url: driverPhotoUrl, shape: PhotoFieldShape.circle, width: 32, height: 32,
                  initials: owner.isNotEmpty ? owner[0].toUpperCase() : '?'),
              const SizedBox(width: 8),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const TX('Driver', style: TextStyle(fontSize: 10, color: Colors.grey)),
                TX(owner.isNotEmpty ? owner : '--', maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
              ])),
              if (phone.isNotEmpty)
                Container(
                  margin: const EdgeInsets.only(right: 8),
                  decoration: BoxDecoration(color: Colors.grey.shade100, shape: BoxShape.circle),
                  child: IconButton(
                    onPressed: () => launchUrl(Uri.parse('tel:$phone')),
                    icon: const Icon(Icons.phone_outlined, size: 18, color: Colors.black87),
                    padding: const EdgeInsets.all(8),
                    constraints: const BoxConstraints(),
                  ),
                ),
              if ((vehicle['asset_type'] ?? '').toString().toLowerCase() == 'transport')
                IconButton(
                  tooltip: 'View transport profile',
                  onPressed: onDetails,
                  icon: const Icon(Icons.info_outline_rounded, color: _accent),
                ),
              ElevatedButton.icon(
                onPressed: booking ? null : onBook,
                style: ElevatedButton.styleFrom(backgroundColor: _accent,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(20))),
                icon: booking
                    ? const SizedBox(width: 14, height: 14,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const SizedBox.shrink(),
                label: TX(booking ? 'Booking...' : 'Book Transit',
                    style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
              ),
            ]),
          ]),
        ),
      ]),
    );
  }
}

// -- Page 2: Unified My Bookings (rack + vehicle) ---------------------------
class _MyBookingsPage extends StatefulWidget {
  const _MyBookingsPage();
  @override State<_MyBookingsPage> createState() => _MyBookingsPageState();
}
class _MyBookingsPageState extends State<_MyBookingsPage>
    with SingleTickerProviderStateMixin {
  static const _purple = Color(0xFFFF385C);
  static const _green  = Color(0xFF2E7D32);
  static const _blue   = Color(0xFF1565C0);

  late TabController _tabs;
  List<Map<String,dynamic>> _all      = [];
  bool    _loading   = true;
  String? _error;
  final Set<int> _cancellingIds = {};
  final Set<int> _respondingIds = {};
  final Set<int> _linkingBatchIds = {};

  List<Map<String,dynamic>> _acceptedInvites = [];
  bool _loadingAcceptedInvites = true;

  // Unread chat badge — booking_id -> unread count, refreshed periodically.
  Map<int,int> _unreadChatByBooking = {};
  Timer? _chatUnreadTimer;

  @override
  void initState() {
    super.initState();
    // Track screen view
    MixpanelEvents.trackScreenViewed(screenName: 'Market Storage');
    
    _tabs = TabController(length: 4, vsync: this);
    _load();
    _loadAcceptedInvites();
    _loadChatUnread();
    _chatUnreadTimer = Timer.periodic(const Duration(seconds: 30), (_) => _loadChatUnread());
  }
  @override void dispose() { _tabs.dispose(); _chatUnreadTimer?.cancel(); super.dispose(); }

  Future<void> _loadChatUnread() async {
    final authHeaders = {
      'Content-Type': 'application/json',
      'Accept': 'application/json',
      if (ApiService.accessToken != null) 'Authorization': 'Bearer ${ApiService.accessToken}',
    };
    final unread = await ChatService.getNotifications(
        authHeaders: authHeaders, pageSize: 100, isRead: false);
    if (!mounted) return;
    final counts = <int,int>{};
    for (final n in unread) {
      counts[n.bookingId] = (counts[n.bookingId] ?? 0) + 1;
    }
    setState(() => _unreadChatByBooking = counts);
  }

  Future<void> _loadAcceptedInvites() async {
    if (mounted) setState(() => _loadingAcceptedInvites = true);
    try {
      final list = await ApiService.getReceivedInvitations(status: 'accepted');
      if (mounted) setState(() { _acceptedInvites = list; _loadingAcceptedInvites = false; });
    } catch (_) {
      if (mounted) setState(() => _loadingAcceptedInvites = false);
    }
  }

  Future<void> _load() async {
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      List<Map<String,dynamic>> list;
      try {
        // Unified endpoint — returns both rack + vehicle
        list = await ApiService.getMyBookings();
      } catch (_) {
        // Fallback: merge both endpoints
        final racks    = await ApiService.getFarmerRackBookings();
        List<Map<String,dynamic>> vehicles = [];
        try { vehicles = await ApiService.getFarmerVehicleBookings(); } catch (_) {}
        list = [
          ...racks.map((r)    => {...r, 'type': 'rack'}),
          ...vehicles.map((v) => {...v, 'type': 'vehicle'}),
        ];
        // Sort newest first
        list.sort((a, b) {
          final da = a['created_at']?.toString() ?? a['requested_at']?.toString() ?? '';
          final db = b['created_at']?.toString() ?? b['requested_at']?.toString() ?? '';
          return db.compareTo(da);
        });
      }
      if (mounted) setState(() { _all = list; _loading = false; });
    } catch (e) {
      if (mounted) {
        setState(() {
        _error = ApiService.friendlyError(e); _loading = false; });
      }
    }
  }

  List<Map<String,dynamic>> get _pending  =>
      _all.where((b) => const {'pending', 'quoted', 'awaiting_confirmation'}
          .contains(b['status'])).toList();
  List<Map<String,dynamic>> get _accepted =>
      _all.where((b) => b['status'] == 'accepted').toList();
  List<Map<String,dynamic>> get _other    =>
      _all.where((b) => !const {'pending', 'quoted', 'awaiting_confirmation', 'accepted'}
          .contains(b['status'])).toList();

  Future<void> _cancel(Map<String,dynamic> b) async {
    final id = (b['id'] is num) ? (b['id'] as num).toInt() : null;
    if (id == null) return;
    setState(() => _cancellingIds.add(id));
    try {
      final type = b['type']?.toString() ?? 'rack';
      if (type == 'vehicle') {
        await ApiService.cancelVehicleBooking(id);
      } else {
        await ApiService.cancelRackBooking(id);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: TX('Booking cancelled.'),
          backgroundColor: _green, behavior: SnackBarBehavior.floating));
      _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: TX(ApiService.friendlyError(e)), backgroundColor: Colors.red));
      }
    } finally {
      if (mounted) setState(() => _cancellingIds.remove(id));
    }
  }

  void _confirmCancel(Map<String,dynamic> b) {
    showDialog(context: context, builder: (_) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: const TX('Cancel Booking', style: TextStyle(fontWeight: FontWeight.w900)),
      content: const TX('Cancel this pending booking request?'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const TX('Keep it')),
        ElevatedButton(
          onPressed: () { Navigator.pop(context); _cancel(b); },
          style: ElevatedButton.styleFrom(backgroundColor: Colors.red,
              foregroundColor: Colors.white),
          child: const TX('Yes, cancel')),
      ],
    ));
  }

  // ── Respond to a warehouse/provider's price quote (Step 3) ────────────────
  Future<void> _respondToQuote(Map<String,dynamic> b, {required bool book}) async {
    final id = (b['id'] is num) ? (b['id'] as num).toInt() : null;
    if (id == null) return;
    final type = b['type']?.toString() ?? 'rack';
    setState(() => _respondingIds.add(id));
    try {
      if (type == 'vehicle') {
        await ApiService.respondToVehicleQuote(bookingId: id, book: book);
      } else {
        await ApiService.respondToRackQuote(bookingId: id, book: book);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: TX(book
            ? 'Booking requested — waiting for the warehouse to confirm.'
            : 'Quote declined.'),
        backgroundColor: book ? _green : Colors.red.shade700,
        behavior: SnackBarBehavior.floating));
      DiaryService.log(
        category: DiaryCategory.booking,
        title: book ? 'Booked warehouse quote' : 'Declined warehouse quote',
        detail: '${b['rack_code'] ?? b['vehicle_number'] ?? ''}',
      );
      _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: TX(ApiService.friendlyError(e)), backgroundColor: Colors.red));
      }
    } finally {
      if (mounted) setState(() => _respondingIds.remove(id));
    }
  }

  void _confirmRejectQuote(Map<String,dynamic> b) {
    showDialog(context: context, builder: (_) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: const TX('Decline Quote', style: TextStyle(fontWeight: FontWeight.w900)),
      content: const TX('Decline this price and close the request?'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const TX('Go back')),
        ElevatedButton(
          onPressed: () { Navigator.pop(context); _respondToQuote(b, book: false); },
          style: ElevatedButton.styleFrom(backgroundColor: Colors.red,
              foregroundColor: Colors.white),
          child: const TX('Decline')),
      ],
    ));
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator(color: _purple));
    if (_error != null) {
      return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
      const TX('⚠️', style: TextStyle(fontSize: 36)),
      const SizedBox(height: 8),
      TX(_error!, textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 14, color: Colors.black45)),
      const SizedBox(height: 12),
      ElevatedButton(onPressed: _load,
          style: ElevatedButton.styleFrom(backgroundColor: _purple,
              foregroundColor: Colors.white),
          child: const TX('Retry')),
    ]));
    }

    return Column(children: [
      Container(
        decoration: const BoxDecoration(
            color: Colors.white,
            border: Border(bottom: BorderSide(color: Color(0xFFF0F0F0)))),
        child: TabBar(
        controller: _tabs,
        isScrollable: true,
        tabAlignment: TabAlignment.start,
        indicatorColor: _purple, labelColor: _purple,
        unselectedLabelColor: Colors.black45,
        labelStyle: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800),
        labelPadding: const EdgeInsets.symmetric(horizontal: 6),
        tabs: [
          Tab(text: '${tr('PENDING (')}${_pending.length})'),
          Tab(text: '${tr('ACCEPTED (')}${_accepted.length})'),
          Tab(text: tr('OTHER')),
          Tab(text: '${tr('INVITED (')}${_acceptedInvites.length})'),
        ])),
      Expanded(child: TabBarView(controller: _tabs, children: [
        _bookingList(_pending,  isPending: true),
        _bookingList(_accepted, isPending: false),
        _bookingList(_other,    isPending: false),
        _acceptedInvitesList(),
      ])),
    ]);
  }

  // Warehouses whose invitation this farmer has accepted — tap any card to
  // open that warehouse's profile and racks directly. This exists as a
  // reliable, always-reachable alternative to auto-opening the profile
  // the moment "Accept" is tapped, in case that direct hand-off doesn't
  // fire for any reason.
  Widget _acceptedInvitesList() {
    if (_loadingAcceptedInvites) return const Center(child: CircularProgressIndicator(color: _purple));
    if (_acceptedInvites.isEmpty) {
      return RefreshIndicator(onRefresh: _loadAcceptedInvites,
        child: ListView(padding: const EdgeInsets.all(24), children: [
          Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
            const TX('🏭', style: TextStyle(fontSize: 40)),
            const SizedBox(height: 8),
            const TX('No accepted invitations yet',
                style: TextStyle(fontSize: 15, color: Colors.black45, fontWeight: FontWeight.w700)),
            const SizedBox(height: 4),
            TX('Warehouses you\'ve accepted an invite from will show up here.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 12.5, color: Colors.grey.shade500)),
          ])),
        ]));
    }
    return RefreshIndicator(
      onRefresh: _loadAcceptedInvites,
      child: ListView.builder(
        padding: const EdgeInsets.all(14),
        itemCount: _acceptedInvites.length,
        itemBuilder: (_, i) {
          final inv = _acceptedInvites[i];
          final whName = inv['warehouse_name']?.toString() ?? 'Warehouse';
          final location = inv['warehouse_location']?.toString() ?? '';
          final rackCode = inv['rack_code']?.toString() ?? '';
          return GestureDetector(
            onTap: () {
              final warehouse = {
                'id':             inv['warehouse_user_id'] ?? inv['warehouse_id'],
                'warehouse_name': inv['warehouse_name'],
                'location':       inv['warehouse_location'],
              };
              showModalBottomSheet(context: context, isScrollControlled: true,
                backgroundColor: Colors.transparent,
                builder: (_) => _WarehouseOwnerDetailSheet(
                  warehouse: warehouse,
                  autoOpenRackCode: rackCode.isNotEmpty ? rackCode : null,
                ),
              );
            },
            child: Container(
              margin: const EdgeInsets.only(bottom: 12),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white, borderRadius: BorderRadius.circular(16),
                boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 8, offset: const Offset(0, 3))],
              ),
              child: Row(children: [
                CircleAvatar(radius: 22, backgroundColor: _purple.withOpacity(0.12),
                    child: const Icon(Icons.warehouse_rounded, color: _purple, size: 22)),
                const SizedBox(width: 12),
                Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  TX(whName, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
                  if (location.isNotEmpty || rackCode.isNotEmpty)
                    Padding(padding: const EdgeInsets.only(top: 2),
                        child: TX([if (location.isNotEmpty) location, if (rackCode.isNotEmpty) 'Rack $rackCode'].join(' · '),
                            style: const TextStyle(fontSize: 12.5, color: Colors.black54))),
                ])),
                Icon(Icons.chevron_right_rounded, color: Colors.grey.shade400),
              ]),
            ),
          );
        },
      ),
    );
  }

  Widget _bookingList(List<Map<String,dynamic>> items, {required bool isPending}) {
    if (items.isEmpty) {
      return RefreshIndicator(onRefresh: _load,
      child: ListView(padding: const EdgeInsets.all(24), children: [
        Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
          const TX('📋', style: TextStyle(fontSize: 40)),
          const SizedBox(height: 8),
          TX(isPending ? 'No pending bookings' : 'Nothing here yet',
              style: const TextStyle(fontSize: 15, color: Colors.black45,
                  fontWeight: FontWeight.w700)),
        ])),
      ]));
    }
    return RefreshIndicator(onRefresh: _load, color: _purple,
      child: ListView.builder(
        padding: const EdgeInsets.all(14),
        itemCount: items.length,
        itemBuilder: (_, i) => _bookingCard(items[i], isPending)));
  }

  Widget _bookingCard(Map<String,dynamic> b, bool isPending) {
    final type      = b['type']?.toString() ?? 'rack';
    final isVehicle = type == 'vehicle';
    final status    = b['status']?.toString() ?? 'pending';
    final id        = (b['id'] is num) ? (b['id'] as num).toInt() : null;
    final cancelling = id != null && _cancellingIds.contains(id);
    final responding = id != null && _respondingIds.contains(id);
    final color = status == 'accepted'  ? _green
        : status == 'rejected'  ? Colors.red.shade700
        : status == 'cancelled' ? Colors.grey
        : status == 'quoted'    ? const Color(0xFFFF385C)
        : status == 'awaiting_confirmation' ? _blue
        : const Color(0xFFFF8F00);
    final title = isVehicle
        ? (b['vehicle_number']?.toString() ?? '—')
        : (b['rack_code']?.toString()       ?? '—');
    final provider    = b['provider_name']?.toString() ?? '';
    final providerNote= (isVehicle ? b['provider_note'] : b['owner_note'])?.toString() ?? '';
    final cropName    = b['crop_name']?.toString() ?? '';
    final estPrice    = b['estimated_price'];
    final confPrice   = b['confirmed_price'];
    final originalPrice   = b['original_price'];
    final discountedPrice = b['discounted_price'];
    final finalPrice      = b['final_price'];
    final date        = b['booking_date']?.toString() ?? '';
    final from        = b['start_time']?.toString()   ?? '';
    final to          = b['end_time']?.toString()     ?? '';
    final batchId = CropJourneyService.batchId(b);

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 10, offset: const Offset(0, 3))],
      ),
      child: Padding(padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            CircleAvatar(radius: 18,
              backgroundColor: const Color(0xFFFFF1F2),
              child: Icon(isVehicle ? Icons.local_shipping_rounded : Icons.warehouse_rounded,
                  color: const Color(0xFFFF385C), size: 20)),
            const SizedBox(width: 10),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                _pill(isVehicle ? 'VEHICLE' : 'RACK', isVehicle ? _blue : _green),
                const SizedBox(width: 6),
                Flexible(child: TX(title, style: const TextStyle(
                    fontSize: 15, fontWeight: FontWeight.w900))),
              ]),
              if (provider.isNotEmpty)
                TX(provider, style: const TextStyle(fontSize: 13, color: Colors.black45)),
            ])),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(color: color.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: color.withOpacity(0.3))),
                child: TX(status.toUpperCase(),
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: color))),
              if (status == 'pending' && id != null) ...[
                const SizedBox(height: 5),
                GestureDetector(
                  onTap: cancelling ? null : () => _confirmCancel(b),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: Colors.red.withOpacity(0.08),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: Colors.red.withOpacity(0.3))),
                    child: cancelling
                        ? const SizedBox(width: 14, height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.red))
                        : const TX('Cancel', style: TextStyle(fontSize: 12,
                            fontWeight: FontWeight.w800, color: Colors.red)))),
              ],
            ]),
          ]),
          // Date / time for vehicles
          if (date.isNotEmpty || from.isNotEmpty) ...[
            const SizedBox(height: 6),
            TX([if (date.isNotEmpty) date, if (from.isNotEmpty) '$from – $to'].join('  ·  '),
                style: const TextStyle(fontSize: 13, color: Colors.black45)),
          ],
          // Crop name
          if (cropName.isNotEmpty) ...[
            const SizedBox(height: 6),
            Row(children: [
              const Icon(Icons.grass_rounded, size: 13, color: Colors.black45),
              const SizedBox(width: 5),
              TX(cropName, style: const TextStyle(fontSize: 14,
                  fontWeight: FontWeight.w700, color: Colors.black54)),
            ]),
          ],
          if (!isVehicle && batchId == null && id != null) ...[
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: TextButton.icon(
                onPressed: _linkingBatchIds.contains(id)
                    ? null
                    : () => _linkBatchToBooking(id),
                icon: _linkingBatchIds.contains(id)
                    ? const SizedBox(
                        width: 16,
                        height: 16,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.link),
                label: const Text('Link crop batch'),
              ),
            ),
          ] else if (batchId != null) ...[
            const SizedBox(height: 6),
            Text('Batch ID: $batchId',
                style: const TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w700)),
          ],
          // Price info — quote (original/discounted/final) takes priority
          // over the plain estimate/confirmed pair once a quote exists.
          if (!isVehicle && (originalPrice != null || estPrice != null || confPrice != null)) ...[
            const SizedBox(height: 8),
            Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
              decoration: BoxDecoration(color: color.withOpacity(0.05),
                  borderRadius: BorderRadius.circular(8)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                if (originalPrice != null) ...[
                  Row(children: [
                    const Icon(Icons.currency_rupee_rounded, size: 13, color: Color(0xFFFF385C)),
                    const SizedBox(width: 6),
                    if (discountedPrice != null) ...[
                      TX('₹$originalPrice',
                          style: const TextStyle(fontSize: 13, color: Colors.black38,
                              decoration: TextDecoration.lineThrough)),
                      const SizedBox(width: 6),
                      Text('₹$discountedPrice${tr(' quoted')}',
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900,
                              color: Color(0xFFFF385C))),
                    ] else
                      Text('₹$originalPrice${tr(' quoted')}',
                          style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900,
                              color: Color(0xFFFF385C))),
                  ]),
                  if (finalPrice != null && status == 'awaiting_confirmation') ...[
                    const SizedBox(height: 3),
                    Text('${tr('You booked at ₹')}$finalPrice',
                        style: TextStyle(fontSize: 13, color: Colors.blue.shade700,
                            fontWeight: FontWeight.w700)),
                  ],
                ] else if (confPrice != null)
                  Row(children: [
                    const Icon(Icons.currency_rupee_rounded, size: 13, color: _green),
                    const SizedBox(width: 6),
                    Text('${tr('Confirmed: ₹')}$confPrice', style: const TextStyle(
                        fontSize: 13, fontWeight: FontWeight.w800, color: _green)),
                  ])
                else if (estPrice != null)
                  Row(children: [
                    const Icon(Icons.currency_rupee_rounded, size: 13, color: Colors.black45),
                    const SizedBox(width: 6),
                    Text('${tr('Estimated: ₹')}$estPrice',
                        style: const TextStyle(fontSize: 13, color: Colors.black54)),
                  ]),
              ])),
          ],
          // Quote response — Book or Decline (Step 3)
          if (status == 'quoted' && id != null) ...[
            const SizedBox(height: 10),
            Row(children: [
              Expanded(child: OutlinedButton(
                onPressed: responding ? null : () => _confirmRejectQuote(b),
                style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.red.shade700,
                    side: BorderSide(color: Colors.red.shade300),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
                child: const TX('Decline', style: TextStyle(
                    fontWeight: FontWeight.w800, fontSize: 14)))),
              const SizedBox(width: 10),
              Expanded(flex: 2, child: ElevatedButton(
                onPressed: responding ? null : () => _respondToQuote(b, book: true),
                style: ElevatedButton.styleFrom(
                    backgroundColor: _green, foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
                child: responding
                    ? const SizedBox(width: 18, height: 18,
                        child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                    : const TX('Book', style: TextStyle(
                        fontWeight: FontWeight.w900, fontSize: 14)))),
            ]),
          ],
          // Awaiting confirmation banner
          if (status == 'awaiting_confirmation') ...[
            const SizedBox(height: 8),
            Container(width: double.infinity, padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: _blue.withOpacity(0.08),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(color: _blue.withOpacity(0.3))),
              child: const Row(children: [
                Icon(Icons.hourglass_top_rounded, size: 16, color: _blue),
                SizedBox(width: 8),
                Expanded(child: TX(
                    'Waiting for the warehouse to confirm your booking.',
                    style: TextStyle(fontSize: 13, height: 1.4,
                        fontWeight: FontWeight.w700, color: _blue))),
              ])),
          ],
          // Provider note
          if (providerNote.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(color: color.withOpacity(0.06),
                  borderRadius: BorderRadius.circular(8)),
              child: Row(children: [
                Icon(Icons.store_rounded, size: 13, color: color),
                const SizedBox(width: 6),
                Expanded(child: TX(providerNote,
                    style: TextStyle(fontSize: 13, color: color, fontWeight: FontWeight.w600))),
              ])),
          ],
          // Accepted / rejected banner
          if (status == 'accepted' || status == 'rejected') ...[
            const SizedBox(height: 8),
            Container(width: double.infinity, padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: status == 'accepted'
                    ? const Color(0xFFE8F5E9) : const Color(0xFFFFEBEE),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                    color: status == 'accepted' ? _green : Colors.red.shade300)),
              child: Row(children: [
                TX(status == 'accepted' ? '🎉' : '❌',
                    style: const TextStyle(fontSize: 18)),
                const SizedBox(width: 8),
                Expanded(child: TX(
                  status == 'accepted'
                      ? 'Booking accepted! The provider will contact you.'
                      : 'Booking rejected.${(status == "rejected" && b["rejected_by"] == "farmer") ? "" : (providerNote.isNotEmpty ? " $providerNote" : "")}',
                  style: TextStyle(fontSize: 13, height: 1.4,
                      fontWeight: FontWeight.w700,
                      color: status == 'accepted'
                          ? const Color(0xFF1B5E20) : Colors.red.shade800))),
              ])),
          ],
          // Chat — only for accepted RACK bookings (chat is scoped to
          // WarehouseRackBooking on the backend; vehicle bookings have no
          // chat room).
          if (status == 'accepted' && !isVehicle && id != null) ...[
            const SizedBox(height: 8),
            Stack(clipBehavior: Clip.none, children: [
              SizedBox(width: double.infinity, child: OutlinedButton.icon(
                onPressed: () => _openChat(b),
                icon: const Icon(Icons.chat_bubble_outline_rounded, size: 17),
                label: TX(
                    provider.isNotEmpty ? 'Chat with $provider' : 'Chat with warehouse',
                    overflow: TextOverflow.ellipsis),
                style: OutlinedButton.styleFrom(
                    foregroundColor: const Color(0xFFFF385C),
                    side: const BorderSide(color: Color(0xFFFF385C)),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10))),
              )),
              if ((_unreadChatByBooking[id] ?? 0) > 0)
                Positioned(
                  right: 8, top: -8,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                    decoration: BoxDecoration(color: Colors.red, borderRadius: BorderRadius.circular(10)),
                    child: TX('${_unreadChatByBooking[id]}',
                        style: const TextStyle(color: Colors.white, fontSize: 11, fontWeight: FontWeight.w800)),
                  ),
                ),
            ]),
          ],
        ])),
    );
  }

  Future<void> _linkBatchToBooking(int bookingId) async {
    String? selectedBatchId;
    final batchId = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Link crop batch'),
          content: CropBatchDropdown(
            value: selectedBatchId,
            onChanged: (value) =>
                setDialogState(() => selectedBatchId = value),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: selectedBatchId == null
                  ? null
                  : () => Navigator.pop(ctx, selectedBatchId),
              child: const Text('Link'),
            ),
          ],
        ),
      ),
    );
    if (batchId == null || !mounted) return;
    setState(() => _linkingBatchIds.add(bookingId));
    try {
      await CropJourneyService.linkRackBookingBatch(
        bookingId: bookingId,
        batchId: batchId,
        warehouse: false,
      );
      await _load();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: TX(ApiService.friendlyError(e))),
        );
      }
    } finally {
      if (mounted) setState(() => _linkingBatchIds.remove(bookingId));
    }
  }

  void _openChat(Map<String,dynamic> b) {
    final id = (b['id'] is num) ? (b['id'] as num).toInt() : null;
    if (id == null) return;
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatThreadScreen(
      bookingId: id,
      myRole: 'farmer',
      otherPartyLabel: b['provider_name']?.toString(),
      authHeaders: {
        'Content-Type': 'application/json',
        'Accept': 'application/json',
        if (ApiService.accessToken != null) 'Authorization': 'Bearer ${ApiService.accessToken}',
      },
    ))).then((_) => _loadChatUnread());
  }

  Widget _pill(String label, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
    decoration: BoxDecoration(color: color.withOpacity(0.12),
        borderRadius: BorderRadius.circular(20)),
    child: TX(label, style: TextStyle(fontSize: 11,
        fontWeight: FontWeight.w900, color: color)));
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
              style: const TextStyle(fontSize: 14, color: AppColors.textMedium)),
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
              style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900,
                  color: AppColors.textDark)),
          const SizedBox(width: 6),
          Container(padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            decoration: BoxDecoration(color: AppColors.primary,
                borderRadius: BorderRadius.circular(10)),
            child: TX('${warehouses.length}',
                style: const TextStyle(fontSize: 12,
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
            TX(name, style: const TextStyle(fontSize: 15,
                fontWeight: FontWeight.w800, color: AppColors.textDark)),
            if (owner.isNotEmpty)
              Text('${tr('Owner: ')}$owner', style: const TextStyle(
                  fontSize: 13, fontWeight: FontWeight.w600,
                  color: AppColors.textMedium)),
            if (location.isNotEmpty)
              TX(location, style: const TextStyle(
                  fontSize: 13, color: AppColors.textMedium)),
          ])),
          Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
                color: type == 'cold'
                    ? Colors.blue.withOpacity(0.10)
                    : Colors.orange.withOpacity(0.10),
                borderRadius: BorderRadius.circular(8)),
            child: TX('$typeIcon $typeLabel',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800,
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
              Text('$capacity${tr(' tons')}', style: const TextStyle(
                  fontSize: 13, fontWeight: FontWeight.w700,
                  color: AppColors.textMedium)),
              const SizedBox(width: 12),
            ],
            if (gst.isNotEmpty) ...[
              const Icon(Icons.receipt_long_rounded, size: 13, color: AppColors.textMedium),
              const SizedBox(width: 4),
              Flexible(child: TX(gst, overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600,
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
                    TX(phone, style: const TextStyle(fontSize: 14,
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
              Text('$r${tr(' km')}', style: TextStyle(fontWeight: FontWeight.w700,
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
            TX(place.name, style: const TextStyle(fontSize: 14,
                fontWeight: FontWeight.w800, color: AppColors.textDark),
                maxLines: 2, overflow: TextOverflow.ellipsis),
            const SizedBox(height: 3),
            Row(children: [
              Icon(Icons.location_on_rounded, size: 11,
                  color: Colors.grey.shade400), const SizedBox(width: 2),
              Expanded(child: TX(place.address, style: const TextStyle(
                  fontSize: 13, color: AppColors.textMedium,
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
                TX('Go', style: TextStyle(fontSize: 12,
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
      child: TX(t, style: TextStyle(fontSize: 12,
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
            TX(place.name, style: const TextStyle(fontSize: 20,
                fontWeight: FontWeight.w900, color: AppColors.textDark)),
            const SizedBox(height: 6),
            Row(children: [
              const Icon(Icons.location_on_rounded, size: 14, color: AppColors.textMedium),
              const SizedBox(width: 4),
              Expanded(child: TX(place.address, style: const TextStyle(
                  fontSize: 14, color: AppColors.textMedium, fontWeight: FontWeight.w500))),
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
                Expanded(child: TX('Data from OpenStreetMap contributors.',
                    style: TextStyle(fontSize: 12, color: AppColors.textMedium))),
              ])),
          ])),
        ])));
  }
  Widget _chip(String t, Color c) => Container(
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
      decoration: BoxDecoration(color: c.withOpacity(0.10),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(color: c.withOpacity(0.25))),
      child: TX(t, style: TextStyle(fontSize: 13,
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
          const TX('📈', style: TextStyle(fontSize: 18)), const SizedBox(width: 8),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            TX(history != null
                ? '${history!.crop.toUpperCase()} — Price History'
                : 'Crop Price History',
                style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900,
                    color: AppColors.textDark)),
            Text('${tr('Last ')}$days${tr(' days · ₹/quintal')}', style: const TextStyle(
                fontSize: 12, color: AppColors.textMedium, fontWeight: FontWeight.w600)),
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
                  child: Text('$d${tr('d')}', style: TextStyle(fontSize: 12,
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
                      const TX('⚠️', style: TextStyle(fontSize: 24)),
                      const SizedBox(height: 6),
                      TX(error!, textAlign: TextAlign.center, style: const TextStyle(
                          fontSize: 13, color: AppColors.textMedium)),
                      TextButton(onPressed: onRefresh, child: Text(AppStrings.of(context).retry)),
                    ]))
                  : (history==null || history!.history.isEmpty)
                      ? const Center(child: TX('No price history data',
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
          getTitlesWidget: (v,_) => TX('₹${v.toInt()}', style: const TextStyle(
              fontSize: 11, color: AppColors.textMedium, fontWeight: FontWeight.w600)))),
        bottomTitles: AxisTitles(sideTitles: SideTitles(showTitles: true,
          reservedSize: 22,
          getTitlesWidget: (v,_) {
            final i = v.toInt();
            if (i<0||i>=pts.length) return const SizedBox.shrink();
            if (i%2!=0 && pts.length>5) return const SizedBox.shrink();
            final p = pts[i].date.split('-');
            if (p.length<3) return const SizedBox.shrink();
            return Padding(padding: const EdgeInsets.only(top: 4),
                child: TX('${p[2]}/${p[1]}', style: const TextStyle(
                    fontSize: 11, color: AppColors.textMedium, fontWeight: FontWeight.w600)));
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
                    fontSize: 13, fontWeight: FontWeight.w800));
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
        TX(l, style: const TextStyle(fontSize: 11,
            color: AppColors.textMedium, fontWeight: FontWeight.w600)),
        TX(v, style: TextStyle(fontSize: 14,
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
  void initState() { super.initState();
    // Track screen view
    MixpanelEvents.trackScreenViewed(screenName: 'Market Storage');
     _fetch(); }

  Future<void> _fetch() async {
    try {
      final list = await ApiService.getWarehouseList();
      if (mounted) setState(() { _warehouses = list; _loading = false; });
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
              child: const TX('🏭', style: TextStyle(fontSize: 20))),
            const SizedBox(width: 12),
            const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
              children: [
              TX('Our Trusted Warehouses',
                  style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900,
                      color: Color(0xFF1A1A2E))),
              TX('Verified & registered on cropO',
                  style: TextStyle(fontSize: 13, color: Colors.black38)),
            ])),
            Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(color: const Color(0xFF2E7D32).withOpacity(0.1),
                  borderRadius: BorderRadius.circular(12)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.verified_rounded,
                    color: Color(0xFF2E7D32), size: 12),
                const SizedBox(width: 4),
                Text('${_warehouses.length}${tr(' listed')}',
                    style: const TextStyle(fontSize: 12,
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
              ? Center(child: TX(_error!,
                  style: const TextStyle(color: Colors.red)))
              : _warehouses.isEmpty
                ? Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                    const TX('🏭', style: TextStyle(fontSize: 40)),
                    const SizedBox(height: 8),
                    Text(AppStrings.of(context).noWarehousesFound,
                        style: const TextStyle(fontSize: 15,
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
            TX(name, style: const TextStyle(fontSize: 15,
                fontWeight: FontWeight.w800, color: Color(0xFF1A1A2E))),
            if (location != '--')
              TX(location, style: const TextStyle(
                  fontSize: 13, color: Colors.black45)),
          ])),
          Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
            decoration: BoxDecoration(
                color: isCold
                    ? Colors.blue.withOpacity(0.10)
                    : Colors.orange.withOpacity(0.10),
                borderRadius: BorderRadius.circular(8)),
            child: TX(isCold ? '❄️ Cold' : '📦 Normal',
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800,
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
              Text('$capacity${tr(' tons')}',
                  style: const TextStyle(fontSize: 13,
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
                  TX(phone, style: const TextStyle(fontSize: 14,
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
    // Track screen view
    MixpanelEvents.trackScreenViewed(screenName: 'Market Storage');
    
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
            child: TX(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 14,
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
          content: TX('Please login as a farmer to request rack storage'),
          backgroundColor: Color(0xFFE65100),
        ),
      );
      return;
    }

    final id = ApiService.resolveRackId(rack);
    if (id == null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: TX('Invalid rack — missing id')),
      );
      return;
    }

    final noteCtrl = TextEditingController();
    String? selectedBatchId;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
        title: Text(AppStrings.of(context).requestRackStorage),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${rack['warehouse_name'] ?? 'Warehouse'}${tr(' · Rack ')}${rack['rack_code'] ?? ''}',
              style: const TextStyle(
                  fontSize: 14, fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 12),
            CropBatchDropdown(
              value: selectedBatchId,
              onChanged: (value) =>
                  setDialogState(() => selectedBatchId = value),
            ),
            const SizedBox(height: 12),
            TextField(
              controller: noteCtrl,
              maxLines: 3,
              decoration: InputDecoration(
                labelText: tr('Note for warehouse (optional)'),
                hintText: tr('e.g. Need storage for 5 tons'),
                border: const OutlineInputBorder(),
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
            onPressed: selectedBatchId == null
                ? null
                : () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: _purple,
              foregroundColor: Colors.white,
            ),
            child: Text(AppStrings.of(context).submitRequest),
          ),
        ],
      )),
    );
    final farmerNote = noteCtrl.text.trim();
    noteCtrl.dispose();
    if (confirmed != true || !mounted) return;

    setState(() => _bookingIds.add(id));
    try {
      final res = await ApiService.createRackBooking(
        rackId: id,
        farmerNote: farmerNote,
        batchId: selectedBatchId!,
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
          content: TX(res['message']?.toString() ??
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
          content: TX(msg),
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
              tr('$msg\n\n'
              'The app sent the correct request to:\n'
              'POST /api/farmers/farmer/rack-bookings/\n\n'
              'HTTP 500 means the Railway backend crashed — '
              'this must be fixed on the server. '
              'Open DevTools → Network → rack-bookings → Response '
              'and share that with your backend team.'),
              style: const TextStyle(fontSize: 14, height: 1.4),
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
              child: const TX('📦', style: TextStyle(fontSize: 20)),
            ),
            const SizedBox(width: 12),
            const Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TX('Requested',
                      style: TextStyle(
                          fontSize: 16,
                          fontWeight: FontWeight.w900,
                          color: Color(0xFF1A1A2E))),
                  TX('Book racks or track your requests',
                      style: TextStyle(fontSize: 13, color: Colors.black38)),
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
                Text('${_racks.length}${tr(' open')}',
                    style: const TextStyle(
                        fontSize: 12,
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
                                TX(_error!,
                                    textAlign: TextAlign.center,
                                    style: TextStyle(
                                        color: Colors.red.shade700,
                                        fontSize: 14)),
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
                TX('📭', style: TextStyle(fontSize: 40)),
                SizedBox(height: 8),
                TX('No available racks right now',
                    style: TextStyle(
                        fontSize: 15,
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
              TX(_bookingsError!,
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.red.shade700, fontSize: 14)),
              const SizedBox(height: 8),
              const TX(
                'Make sure you are logged in as a farmer.',
                textAlign: TextAlign.center,
                style: TextStyle(fontSize: 13, color: Colors.black45),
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
            TX('📋', style: TextStyle(fontSize: 40)),
            SizedBox(height: 8),
            TX('No requests yet',
                style: TextStyle(
                    fontSize: 15,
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
                  TX(warehouse,
                      style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800)),
                  if (location.isNotEmpty)
                    TX(location,
                        style: const TextStyle(
                            fontSize: 13, color: Colors.black45)),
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
              child: TX(
                status.toUpperCase(),
                style: TextStyle(
                  fontSize: 12,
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
            Text('${tr('Your note: ')}$farmerNote',
                style: const TextStyle(fontSize: 13, color: Colors.black54)),
          ],
          if (ownerNote.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text('${tr('Warehouse: ')}$ownerNote',
                style: TextStyle(
                    fontSize: 13,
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
          : TX(
              status == 'filled' ? 'BOOK' : status.toUpperCase(),
              style: TextStyle(
                fontSize: 12,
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
                  TX(warehouse,
                      style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF1A1A2E))),
                  if (location.isNotEmpty && location != '--')
                    TX(location,
                        style: const TextStyle(
                            fontSize: 13, color: Colors.black45)),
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
                      fontSize: 13, fontWeight: FontWeight.w800),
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
          TX(text,
              style: const TextStyle(
                  fontSize: 13,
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
  void initState() { super.initState();
    // Track screen view
    MixpanelEvents.trackScreenViewed(screenName: 'Market Storage');
     _fetch(); }

  Future<void> _fetch() async {
    setState(() { _loading = true; _error = null; });
    try {
      final list = await ApiService.getWarehouseList();
      if (mounted) setState(() { _warehouses = list; _loading = false; });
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
              child: const TX('🏭', style: TextStyle(fontSize: 20))),
            const SizedBox(width: 12),
            const Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
              children: [
              TX('Warehouses',
                  style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900,
                      color: Color(0xFF1A1A2E))),
              TX('Tap a warehouse to view racks, vehicles & book',
                  style: TextStyle(fontSize: 13, color: Colors.black38)),
            ])),
          ])),
        const SizedBox(height: 12),
        const Divider(height: 1),
        Expanded(child: _loading
            ? const Center(child: CircularProgressIndicator(color: _green))
            : _error != null
              ? Center(child: TX(_error!,
                  style: const TextStyle(color: Colors.red)))
              : _warehouses.isEmpty
                ? const Center(child: Column(mainAxisSize: MainAxisSize.min,
                    children: [
                      TX('🏭', style: TextStyle(fontSize: 40)),
                      SizedBox(height: 8),
                      TX('No warehouses registered yet',
                          style: TextStyle(fontSize: 15, color: Colors.black45,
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
            TX(name, style: const TextStyle(fontSize: 15,
                fontWeight: FontWeight.w800, color: Color(0xFF1A1A2E))),
            if (location.isNotEmpty)
              TX(location, style: const TextStyle(
                  fontSize: 13, color: Colors.black45)),
            const SizedBox(height: 4),
            Row(children: [
              Container(padding: const EdgeInsets.symmetric(
                  horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: isCold ? Colors.blue.withOpacity(0.10)
                               : Colors.orange.withOpacity(0.10),
                  borderRadius: BorderRadius.circular(6)),
                child: TX(isCold ? '❄️ Cold' : '📦 Normal',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800,
                        color: isCold ? Colors.blue : Colors.orange))),
              if (capacity.isNotEmpty) ...[
                const SizedBox(width: 8),
                Text('$capacity${tr(' tons')}',
                    style: const TextStyle(fontSize: 12, color: Colors.black38,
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
  final String? autoOpenRackCode; // when set, jumps straight to Ask Quotation for this rack
  const _WarehouseOwnerDetailSheet({required this.warehouse, this.autoOpenRackCode});
  @override
  State<_WarehouseOwnerDetailSheet> createState() =>
      _WarehouseOwnerDetailSheetState();
}

class _WarehouseOwnerDetailSheetState extends State<_WarehouseOwnerDetailSheet>
    with SingleTickerProviderStateMixin {
  static const _green  = Color(0xFF2E7D32);
  static const _blue   = Color(0xFF1565C0);
  static const _purple = Color(0xFF7B1FA2);
  late TabController _tabs;

  // Price calculator (INFO tab)
  final double _calcTons = 1.0;
  final int    _calcDays = 7;

  // Racks
  List<Map<String,dynamic>> _racks          = [];
  bool _racksLoading    = true;
  String? _racksError;

  // Vehicles
  List<Map<String,dynamic>> _vehicles       = [];
  bool _vehiclesLoading = true;
  String? _vehiclesError;

  // My Bookings
  List<Map<String,dynamic>> _bookings       = [];
  bool _bookingsLoading = false;
  String? _bookingsError;

  // Notifications (bell badge)
  int  _notifUnread = 0;

  final Set<int> _pendingBookings = {};
  final Set<int> _cancellingIds   = {};

  // ── Helpers from warehouse map ────────────────────────────────────────────
  int    get _wid      { final v = widget.warehouse['id']; return v is num ? v.toInt() : int.tryParse(v?.toString() ?? '') ?? 0; }
  String get _whName   => widget.warehouse['warehouse_name']?.toString() ?? widget.warehouse['name']?.toString() ?? 'Warehouse';
  String get _hostName {
    final parts = [
      widget.warehouse['first_name']?.toString() ?? '',
      widget.warehouse['last_name']?.toString() ?? '',
    ].where((s) => s.isNotEmpty).join(' ').trim();
    return parts.isNotEmpty ? parts : 'Warehouse Host';
  }
  String get _location => widget.warehouse['location']?.toString() ?? '';
  String get _phone    => widget.warehouse['phone']?.toString() ?? widget.warehouse['phone_number']?.toString() ?? '';
  String get _gst      => widget.warehouse['gst_number']?.toString() ?? '';
  String get _type     => widget.warehouse['storage_type']?.toString() ?? 'normal';
  bool   get _isCold   => _type == 'cold';
  double get _capacity { final v = widget.warehouse['capacity']; return v is num ? v.toDouble() : double.tryParse(v?.toString() ?? '') ?? 0; }
  double get _baseRate { final v = widget.warehouse['base_rate_per_ton_per_day']; return v is num ? v.toDouble() : double.tryParse(v?.toString() ?? '') ?? 0; }
  double get _coldPrem { final v = widget.warehouse['cold_premium_per_ton_per_day']; return v is num ? v.toDouble() : double.tryParse(v?.toString() ?? '') ?? 0; }
  int    get _minDays  { final v = widget.warehouse['min_storage_days']; return v is num ? v.toInt() : int.tryParse(v?.toString() ?? '') ?? 0; }
  String get _license  => widget.warehouse['license_number']?.toString() ?? '';
  String get _certification => widget.warehouse['certification_details']?.toString() ?? '';
  bool   get _hasPricing => _baseRate > 0;
  double get _effectiveRate => _baseRate + (_isCold ? _coldPrem : 0);
  double get _estimatedTotal => _effectiveRate * _calcTons * _calcDays;

  @override
  void initState() {
    super.initState();
    // Track screen view
    MixpanelEvents.trackScreenViewed(screenName: 'Market Storage');
    
    // 3 tabs: INFO | RACKS | VEHICLES
    _tabs = TabController(length: 3, vsync: this);
    _tabs.addListener(() {
      if (!_tabs.indexIsChanging) {
        if (_tabs.index == 1 && _racks.isEmpty    && !_racksLoading)    _loadRacks();
        if (_tabs.index == 2 && _vehicles.isEmpty && !_vehiclesLoading) _loadVehicles();
      }
    });
    _loadRacks();
    _loadVehicles();
    _loadNotifCount();
  }

  @override
  void dispose() { _tabs.dispose(); super.dispose(); }

  // ── Data loaders ──────────────────────────────────────────────────────────

  Future<void> _loadRacks() async {
    setState(() { _racksLoading = true; _racksError = null; });
    try {
      List<Map<String,dynamic>> list;
      if (_wid > 0) {
        try {
          list = await ApiService.getWarehouseRacks(_wid);
        } catch (_) {
          list = await _fallbackRacks();
        }
      } else {
        list = await _fallbackRacks();
      }
      if (mounted) setState(() { _racks = list; _racksLoading = false; });
      if (widget.autoOpenRackCode != null) {
        // Land on the RACKS tab so the farmer sees everything actually
        // available right now and picks themselves — the invited rack
        // might not even be the best fit anymore (or could be gone),
        // so this browses rather than locking them into one choice.
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          _tabs.animateTo(1); // RACKS tab
        });
      }
    } catch (e) {
      if (mounted) setState(() { _racksError = ApiService.friendlyError(e); _racksLoading = false; });
    }
  }

  Future<List<Map<String,dynamic>>> _fallbackRacks() async {
    final all = await ApiService.getAvailableRacks();
    final wn  = _whName.toLowerCase();
    return all.where((r) => (r['warehouse_name']?.toString() ?? '').toLowerCase().contains(wn)).toList();
  }

  Future<void> _loadVehicles() async {
    setState(() { _vehiclesLoading = true; _vehiclesError = null; });
    try {
      List<Map<String,dynamic>> list;
      if (_wid > 0) {
        try {
          list = await ApiService.getWarehouseVehicles(_wid);
        } catch (_) {
          list = await _fallbackVehicles();
        }
      } else {
        list = await _fallbackVehicles();
      }
      if (mounted) setState(() { _vehicles = list; _vehiclesLoading = false; });
    } catch (e) {
      if (mounted) setState(() { _vehiclesError = ApiService.friendlyError(e); _vehiclesLoading = false; });
    }
  }

  Future<List<Map<String,dynamic>>> _fallbackVehicles() async {
    final all = await ApiService.getAvailableVehicles();
    final wn  = _whName.toLowerCase();
    return all.where((v) =>
        (v['owner_name']?.toString() ?? '').toLowerCase().contains(wn) ||
        (v['provider_name']?.toString() ?? '').toLowerCase().contains(wn)).toList();
  }

  Future<void> _loadBookings() async {
    setState(() { _bookingsLoading = true; _bookingsError = null; });
    try {
      List<Map<String,dynamic>> list;
      try {
        list = await ApiService.getMyBookings();
      } catch (_) {
        final racks    = await ApiService.getFarmerRackBookings();
        List<Map<String,dynamic>> vehicles = [];
        try { vehicles = await ApiService.getFarmerVehicleBookings(); } catch (_) {}
        list = [
          ...racks.map((r)    => {...r, 'type': 'rack'}),
          ...vehicles.map((v) => {...v, 'type': 'vehicle'}),
        ];
      }
      if (mounted) setState(() { _bookings = list; _bookingsLoading = false; });
    } catch (e) {
      if (mounted) setState(() { _bookingsError = ApiService.friendlyError(e); _bookingsLoading = false; });
    }
  }

  Future<void> _loadNotifCount() async {
    try {
      final list   = await ApiService.getAllFarmerNotifications();
      final unread = list.where((n) => n['is_read'] == false).length;
      if (mounted) setState(() => _notifUnread = unread);
    } catch (_) {}
  }

  // ── Actions ───────────────────────────────────────────────────────────────

  static const _kQuotedWarehousesKey = 'quoted_warehouse_names_v1';

  /// Local pre-check for the cumulative distinct-warehouse cap (Free: 5,
  /// paid: 20). Already-quoted warehouses don't count again.
  ///
  /// IMPORTANT: the BACKEND enforces its own cap and is the real authority —
  /// it counts every rack booking this farmer has EVER made (cancelled and
  /// rejected included) and answers HTTP 429 with a message when the limit
  /// is reached. This local check only saves a round-trip in the common
  /// case; it never decides on its own to spend a slot. A slot is recorded
  /// by _recordQuotedWarehouse() only AFTER the server accepted the request
  /// (it used to be recorded before sending, so a failed request still
  /// used up one of the farmer's slots).
  Future<bool> _gateQuotationRequest(String warehouseName) async {
    final isFreePlan = SubscriptionService.cachedPlan?.isFree ?? true;
    final limit = isFreePlan ? 5 : 20;
    try {
      final prefs = await SharedPreferences.getInstance();
      final quoted = prefs.getStringList(_kQuotedWarehousesKey)?.toSet() ?? <String>{};
      if (quoted.contains(warehouseName)) return true; // already counted, not a new one
      if (quoted.length >= limit) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: TX(isFreePlan
                ? "You've reached the 5-warehouse limit on Free — upgrade for up to 20."
                : "You've reached the 20-warehouse limit on this plan."),
            backgroundColor: Colors.orange.shade700,
          ));
        }
        return false;
      }
      return true;
    } catch (_) {
      return true; // Can't confirm the count — don't block a real request over a local-storage hiccup.
    }
  }

  /// Spend one local quota slot — call only after the server accepted the
  /// request.
  Future<void> _recordQuotedWarehouse(String warehouseName) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final quoted = prefs.getStringList(_kQuotedWarehousesKey)?.toSet() ?? <String>{};
      if (quoted.add(warehouseName)) {
        await prefs.setStringList(_kQuotedWarehousesKey, quoted.toList());
      }
    } catch (_) {}
  }

  Future<void> _requestRack(Map<String,dynamic> rack,
      {String? cropName, double? quantityTons, DateTime? startDate, DateTime? endDate,
       double? distanceKm, bool? coldStorage, required String batchId}) async {
    final id = rack['id'] is int ? rack['id'] as int
        : int.tryParse(rack['id']?.toString() ?? '');
    if (id == null) return;
    final warehouseName = rack['warehouse_name']?.toString() ?? 'Warehouse';
    if (!await _gateQuotationRequest(warehouseName)) return;
    if (!mounted) return;
    setState(() => _pendingBookings.add(id));
    try {
      String? fmt(DateTime? d) => d == null ? null
          : '${d.year}-${d.month.toString().padLeft(2,'0')}-${d.day.toString().padLeft(2,'0')}';
      final res = await ApiService.createRackBookingV2(
        rackId: id, farmerNote: '',
        cropName: cropName,
        quantityTons: quantityTons,
        startDate: fmt(startDate), endDate: fmt(endDate),
        distanceKm: distanceKm, coldStorage: coldStorage,
        batchId: batchId,
      );
      if (!mounted) return;
      final ok = res['success'] == true;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: TX(ok ? 'Quotation requested! The warehouse will send you a price.' : res['message']?.toString() ?? 'Failed'),
        backgroundColor: ok ? _green : Colors.red));
      if (ok) {
        await _recordQuotedWarehouse(warehouseName);
        _loadRacks(); _loadBookings();
        DiaryService.log(
          category: DiaryCategory.booking,
          title: 'Ask Quotation sent',
          detail: '${cropName ?? 'Crop'} — ${quantityTons ?? '?'} tons, '
              '${fmt(startDate) ?? '?'} to ${fmt(endDate) ?? '?'}',
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: TX(ApiService.friendlyError(e)),
          backgroundColor: Colors.red.shade700));
      }
    } finally {
      if (mounted) setState(() => _pendingBookings.remove(id));
    }
  }

  Future<void> _cancelBooking(Map<String,dynamic> b) async {
    final id = (b['id'] is num) ? (b['id'] as num).toInt() : null;
    if (id == null) return;
    setState(() => _cancellingIds.add(id));
    try {
      final type = (b['type'] ?? b['_kind'])?.toString() ?? 'rack';
      if (type == 'vehicle') {
        await ApiService.cancelVehicleBooking(id);
      } else {
        await ApiService.cancelRackBooking(id);
      }
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: TX('Booking cancelled.'),
          backgroundColor: _green, behavior: SnackBarBehavior.floating));
      _loadBookings();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: TX(ApiService.friendlyError(e)), backgroundColor: Colors.red));
      }
    } finally {
      if (mounted) setState(() => _cancellingIds.remove(id));
    }
  }

  void _showCancelDialog(Map<String,dynamic> b) {
    showDialog(context: context, builder: (_) => AlertDialog(
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      title: const TX('Cancel Booking', style: TextStyle(fontWeight: FontWeight.w900)),
      content: const TX('Cancel this pending booking request?'),
      actions: [
        TextButton(onPressed: () => Navigator.pop(context), child: const TX('Keep it')),
        ElevatedButton(
          onPressed: () { Navigator.pop(context); _cancelBooking(b); },
          style: ElevatedButton.styleFrom(backgroundColor: Colors.red, foregroundColor: Colors.white),
          child: const TX('Yes, cancel')),
      ],
    ));
  }

  // ── Build ─────────────────────────────────────────────────────────────────

  @override
  Widget build(BuildContext context) {
    const headerColor = Color(0xFFB0003A);
    const headerColor2 = Color(0xFFFF385C);
    return Container(
      height: MediaQuery.of(context).size.height * 0.88,
      decoration: const BoxDecoration(
        color: Color(0xFFF6F6F6),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      child: Column(children: [
        // Hero photo — gradient overlay + title/address on the image itself
        ClipRRect(
          borderRadius: const BorderRadius.vertical(top: Radius.circular(24)),
          child: Stack(children: [
            PhotoDisplay(
              url: widget.warehouse['warehouse_picture_url']?.toString() ?? widget.warehouse['cover_image_url']?.toString() ?? widget.warehouse['image_url']?.toString(),
              height: 200, placeholderIcon: Icons.warehouse_rounded,
              useDummyWarehousePhoto: true, seed: _whName,
            ),
            // Dark gradient for text legibility
            Container(height: 200,
              decoration: BoxDecoration(gradient: LinearGradient(
                begin: Alignment.topCenter, end: Alignment.bottomCenter,
                colors: [Colors.black.withOpacity(0.05), Colors.black.withOpacity(0.75)],
              )),
            ),
            Positioned(top: 14, left: 14, child: Row(children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(color: _isCold ? Colors.blue : Colors.orange,
                    borderRadius: BorderRadius.circular(16)),
                child: TX(_isCold ? 'COLD STORAGE' : 'NORMAL STORAGE',
                    style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w900, color: Colors.white)),
              ),
            ])),
            Positioned(top: 12, right: 12, child: GestureDetector(
              onTap: () => Navigator.pop(context),
              child: Container(
                width: 34, height: 34,
                decoration: const BoxDecoration(color: Colors.white, shape: BoxShape.circle),
                child: const Icon(Icons.close_rounded, color: Colors.black87, size: 18),
              ),
            )),
            Positioned(bottom: 14, left: 14, right: 14, child: Column(
              crossAxisAlignment: CrossAxisAlignment.start, children: [
                TX(_whName, style: const TextStyle(fontSize: 19,
                    fontWeight: FontWeight.w900, color: Colors.white)),
                if (_location.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Row(children: [
                    const Icon(Icons.location_on_rounded, size: 13, color: Color(0xFFFF385C)),
                    const SizedBox(width: 4),
                    Expanded(child: TX(_location, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12, color: Colors.white70))),
                  ]),
                ],
              ],
            )),
          ]),
        ),
        Container(width: 40, height: 4,
            margin: const EdgeInsets.symmetric(vertical: 6),
            decoration: BoxDecoration(color: Colors.grey.shade300,
                borderRadius: BorderRadius.circular(2))),
        // Header
        Container(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          decoration: const BoxDecoration(gradient: LinearGradient(
              colors: [headerColor, headerColor2])),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              const Expanded(child: SizedBox.shrink()),
              GestureDetector(
                onTap: () => showModalBottomSheet(
                  context: context, isScrollControlled: true,
                  backgroundColor: Colors.transparent,
                  builder: (_) => _FarmerNotificationsSheet(
                      onRead: () { setState(() => _notifUnread = 0); _loadNotifCount(); })),
                child: Stack(clipBehavior: Clip.none, children: [
                  const Icon(Icons.notifications_outlined, color: Colors.white, size: 24),
                  if (_notifUnread > 0) Positioned(right: -3, top: -3,
                    child: Container(width: 14, height: 14,
                      decoration: const BoxDecoration(color: Colors.red, shape: BoxShape.circle),
                      child: Center(child: TX('$_notifUnread',
                          style: const TextStyle(color: Colors.white, fontSize: 11,
                              fontWeight: FontWeight.w900))))),
                ])),
            ]),
            const SizedBox(height: 6),
            TabBar(
              controller: _tabs,
              isScrollable: true,
              tabAlignment: TabAlignment.start,
              indicatorColor: Colors.white,
              labelColor: Colors.white,
              unselectedLabelColor: Colors.white60,
              labelStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800),
              tabs: [
                Tab(text: tr('INFO')),
                Tab(text: tr('RACKS')),
                Tab(text: tr('VEHICLES')),
              ],
            ),
          ]),
        ),
        Expanded(child: TabBarView(controller: _tabs, children: [

          // ── INFO ──────────────────────────────────────────────────────
          SingleChildScrollView(padding: const EdgeInsets.all(16),
            child: Column(children: [
              // Host card — pink-tinted, matching the reference
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                  color: const Color(0xFFFFF1F2),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: const Color(0xFFFFE4E6)),
                ),
                child: Row(children: [
                  PhotoDisplay(
                    url: widget.warehouse['warehouse_profile_picture_url']?.toString() ?? widget.warehouse['profile_image_url']?.toString(),
                    shape: PhotoFieldShape.circle, width: 44, height: 44,
                    initials: _hostName.isNotEmpty ? _hostName[0].toUpperCase() : '?',
                  ),
                  const SizedBox(width: 12),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    const TX('WAREHOUSE HOST', style: TextStyle(fontSize: 9,
                        fontWeight: FontWeight.w900, color: Color(0xFF9CA3AF))),
                    TX(_hostName, style: const TextStyle(fontSize: 15,
                        fontWeight: FontWeight.w900, color: Colors.black87)),
                  ])),
                  if (_phone.isNotEmpty)
                    ElevatedButton.icon(
                      onPressed: () => launchUrl(Uri.parse('tel:$_phone')),
                      icon: const Icon(Icons.phone_outlined, size: 14, color: Colors.black87),
                      label: const TX('Call Host', style: TextStyle(
                          fontSize: 12, fontWeight: FontWeight.bold, color: Colors.black87)),
                      style: ElevatedButton.styleFrom(
                        backgroundColor: Colors.white, elevation: 0,
                        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16),
                            side: const BorderSide(color: Color(0xFFE5E7EB))),
                      ),
                    ),
                ]),
              ),
              const SizedBox(height: 14),
              // Capacity / Rate stat cards — 2 columns, matching the reference
              Row(children: [
                Expanded(child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF9FAFB), borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFFF3F4F6))),
                  child: Column(children: [
                    const TX('Total Capacity', style: TextStyle(fontSize: 12, color: Color(0xFF6B7280))),
                    const SizedBox(height: 4),
                    TX(_capacity > 0 ? '${_capacity.toStringAsFixed(0)} Tons' : '--',
                        style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: Colors.black)),
                  ]),
                )),
                const SizedBox(width: 12),
                Expanded(child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 12),
                  decoration: BoxDecoration(
                    color: const Color(0xFFF9FAFB), borderRadius: BorderRadius.circular(20),
                    border: Border.all(color: const Color(0xFFF3F4F6))),
                  child: Column(children: [
                    const TX('Est. Rate / Ton', style: TextStyle(fontSize: 12, color: Color(0xFF6B7280))),
                    const SizedBox(height: 4),
                    _hasPricing
                        ? RichText(text: TextSpan(children: [
                            TextSpan(text: '₹${_baseRate.toStringAsFixed(0)}', style: const TextStyle(
                                fontSize: 18, fontWeight: FontWeight.w900, color: Color(0xFFFF385C))),
                            TextSpan(text: tr('/day'), style: const TextStyle(fontSize: 12, color: Color(0xFF6B7280))),
                          ]))
                        : const TX('--', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: Colors.black)),
                  ]),
                )),
              ]),
              const SizedBox(height: 14),
              // Details card — everything else about the warehouse
              _infoCard(Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Wrap(spacing: 6, children: [
                    _pill(_isCold ? '❄️ Cold' : '📦 Normal',
                        _isCold ? Colors.blue : Colors.orange),
                  ]),
                ]),
                const Divider(height: 20),
                if (_location.isNotEmpty) _row(Icons.location_on_rounded, _location),
                if (_phone.isNotEmpty)    _row(Icons.phone_rounded, _phone),
                if (_license.isNotEmpty)  _row(Icons.verified_user_rounded, 'License: $_license'),
                if (_gst.isNotEmpty)      _row(Icons.receipt_long_rounded, 'GST: $_gst'),
                if (_certification.isNotEmpty)
                  _row(Icons.workspace_premium_rounded, _certification),
                if (_minDays > 0)         _row(Icons.calendar_today_rounded,
                    'Minimum storage: $_minDays days'),
                if (_hasPricing && _isCold && _coldPrem > 0)
                  _row(Icons.currency_rupee_rounded,
                      '+₹${_coldPrem.toStringAsFixed(0)}/ton/day cold premium'),
              ])),
            ])),

          // ── RACKS ──────────────────────────────────────────────────────
          _racksLoading
              ? const Center(child: CircularProgressIndicator(color: _green))
              : _racksError != null
                ? Center(child: TX(_racksError!, style: const TextStyle(color: Colors.red)))
                : _racks.isEmpty
                  ? const Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                      TX('🏭', style: TextStyle(fontSize: 40)),
                      SizedBox(height: 8),
                      TX('No racks available', style: TextStyle(
                          fontSize: 15, color: Colors.black45, fontWeight: FontWeight.w700)),
                    ]))
                  : RefreshIndicator(onRefresh: _loadRacks, color: _green,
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
                            onRequest: () => _showRackBookingSheet(rack));
                        })),

          // ── VEHICLES ──────────────────────────────────────────────────
          _vehiclesLoading
              ? const Center(child: CircularProgressIndicator(color: _green))
              : _vehiclesError != null
                ? Center(child: TX(_vehiclesError!, style: const TextStyle(color: Colors.red)))
                : _vehicles.isEmpty
                  ? const Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
                      TX('🚛', style: TextStyle(fontSize: 40)),
                      SizedBox(height: 8),
                      TX('No vehicles available', style: TextStyle(
                          fontSize: 15, color: Colors.black45, fontWeight: FontWeight.w700)),
                    ]))
                  : RefreshIndicator(onRefresh: _loadVehicles, color: _green,
                      child: ListView.builder(
                        padding: const EdgeInsets.all(14),
                        itemCount: _vehicles.length,
                        itemBuilder: (_, i) => _DetailVehicleCard(vehicle: _vehicles[i]))),
        ])),
      ]));
  }

  // ── Rack booking sheet with qty/duration/price ────────────────────────────
  void _showRackBookingSheet(Map<String,dynamic> rack) {
    double sheetTons = _calcTons;
    DateTime sheetStart = DateTime.now().add(const Duration(days: 1));
    DateTime sheetEnd   = sheetStart.add(Duration(days: _calcDays));
    final cropCtrl = TextEditingController();
    String? selectedBatchId;
    final distCtrl = TextEditingController();
    showModalBottomSheet(
      context: context, isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => StatefulBuilder(builder: (ctx, ss) {
        final days = sheetEnd.difference(sheetStart).inDays.clamp(1, 9999);
        final price = _effectiveRate * sheetTons * days;
        String fmtDate(DateTime d) => '${d.day.toString().padLeft(2,'0')}/${d.month.toString().padLeft(2,'0')}/${d.year}';

        Future<void> pickStart() async {
          final picked = await showDatePicker(
            context: ctx, initialDate: sheetStart,
            firstDate: DateTime.now(), lastDate: DateTime.now().add(const Duration(days: 365)));
          if (picked != null) {
            ss(() {
              sheetStart = picked;
              if (!sheetEnd.isAfter(sheetStart)) sheetEnd = sheetStart.add(const Duration(days: 7));
            });
          }
        }
        Future<void> pickEnd() async {
          final picked = await showDatePicker(
            context: ctx, initialDate: sheetEnd,
            firstDate: sheetStart.add(const Duration(days: 1)),
            lastDate: DateTime.now().add(const Duration(days: 365)));
          if (picked != null) ss(() => sheetEnd = picked);
        }

        return Padding(
          padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
          child: Container(
            decoration: const BoxDecoration(color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
            padding: const EdgeInsets.all(20),
            child: SingleChildScrollView(
              child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
              Center(child: Container(width: 40, height: 4,
                  decoration: BoxDecoration(color: Colors.grey.shade300,
                      borderRadius: BorderRadius.circular(2)))),
              const SizedBox(height: 14),
              Row(children: [
                const Icon(Icons.request_quote_rounded, color: _green),
                const SizedBox(width: 8),
                Expanded(child: Text('${tr('Ask Quotation — Rack ')}${rack['rack_code'] ?? ''}',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900,
                        color: Color(0xFF1B5E20)))),
                IconButton(icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.pop(ctx)),
              ]),
              const SizedBox(height: 4),
              const TX('Tell the warehouse what you need — they\'ll send back a price.',
                  style: TextStyle(fontSize: 14, color: Colors.black45)),
              const SizedBox(height: 14),
              const TX('Crop', style: TextStyle(fontSize: 14,
                  fontWeight: FontWeight.w700, color: Colors.black54)),
              const SizedBox(height: 6),
              TextField(
                controller: cropCtrl,
                decoration: InputDecoration(
                  hintText: tr('e.g. Wheat, Onion, Sugarcane'),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  filled: true, fillColor: const Color(0xFFF5F5F5),
                ),
              ),
              const SizedBox(height: 14),
              CropBatchDropdown(
                value: selectedBatchId,
                onChanged: (value) =>
                    ss(() => selectedBatchId = value),
              ),
              const SizedBox(height: 14),
              Row(children: [
                const TX('Quantity', style: TextStyle(fontSize: 14,
                    fontWeight: FontWeight.w700, color: Colors.black54)),
                const Spacer(),
                Text('${sheetTons.toStringAsFixed(1)}${tr(' tons')}',
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: _green)),
              ]),
              Slider(value: sheetTons, min: 0.5, max: 50, divisions: 99,
                activeColor: _green, inactiveColor: _green.withOpacity(0.15),
                onChanged: (v) => ss(() => sheetTons = double.parse(v.toStringAsFixed(1)))),
              const SizedBox(height: 6),
              const TX('Storage period', style: TextStyle(fontSize: 14,
                  fontWeight: FontWeight.w700, color: Colors.black54)),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(child: GestureDetector(
                  onTap: pickStart,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                    decoration: BoxDecoration(color: const Color(0xFFF5F5F5),
                        borderRadius: BorderRadius.circular(10)),
                    child: Row(children: [
                      const Icon(Icons.calendar_today_rounded, size: 14, color: Colors.black45),
                      const SizedBox(width: 8),
                      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const TX('Start', style: TextStyle(fontSize: 12, color: Colors.black45)),
                        TX(fmtDate(sheetStart), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
                      ]),
                    ]),
                  ),
                )),
                const SizedBox(width: 10),
                Expanded(child: GestureDetector(
                  onTap: pickEnd,
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
                    decoration: BoxDecoration(color: const Color(0xFFF5F5F5),
                        borderRadius: BorderRadius.circular(10)),
                    child: Row(children: [
                      const Icon(Icons.event_available_rounded, size: 14, color: Colors.black45),
                      const SizedBox(width: 8),
                      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const TX('End', style: TextStyle(fontSize: 12, color: Colors.black45)),
                        TX(fmtDate(sheetEnd), style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800)),
                      ]),
                    ]),
                  ),
                )),
              ]),
              const SizedBox(height: 6),
              Text('$days${tr(' day')}${days == 1 ? '' : 's'}${tr(' total')}',
                  style: TextStyle(fontSize: 13, color: Colors.grey.shade500)),
              const SizedBox(height: 10),
              const TX('Distance from your farm (km)', style: TextStyle(fontSize: 14,
                  fontWeight: FontWeight.w700, color: Colors.black54)),
              const SizedBox(height: 6),
              TextField(
                controller: distCtrl,
                // Whole kilometres only: the backend field is an integer and
                // answers 400 to a value like 12.5, which used to stop the
                // request from ever reaching the warehouse.
                keyboardType: TextInputType.number,
                inputFormatters: [FilteringTextInputFormatter.digitsOnly],
                decoration: InputDecoration(
                  hintText: tr('e.g. 12'),
                  isDense: true,
                  suffixText: tr('km'),
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  filled: true, fillColor: const Color(0xFFF5F5F5),
                ),
              ),
              if (_hasPricing) ...[
                const SizedBox(height: 12),
                Container(padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(color: _green.withOpacity(0.06),
                      borderRadius: BorderRadius.circular(10)),
                  child: Row(children: [
                    const Icon(Icons.info_outline_rounded, size: 14, color: _green),
                    const SizedBox(width: 6),
                    Expanded(child: Text('${tr('Ballpark: ₹')}${price.toStringAsFixed(0)}${tr(' — the warehouse will send you their actual price.')}',
                        style: const TextStyle(fontSize: 14,
                            fontWeight: FontWeight.w700, color: _green))),
                  ])),
              ],
              const SizedBox(height: 16),
              SizedBox(width: double.infinity, child: ElevatedButton(
                onPressed: selectedBatchId == null ? null : () {
                  Navigator.pop(ctx);
                  _requestRack(rack,
                      cropName: cropCtrl.text.trim().isEmpty ? null : cropCtrl.text.trim(),
                      quantityTons: sheetTons,
                      startDate: sheetStart, endDate: sheetEnd,
                      distanceKm: double.tryParse(distCtrl.text.trim()),
                      coldStorage: _isCold,
                      batchId: selectedBatchId!);
                },
                style: ElevatedButton.styleFrom(backgroundColor: _green,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                child: const TX('Ask Quotation',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900)))),
            ]),
          )),
        );
      }),
    );
  }

  // ── Booking card with cancel button ───────────────────────────────────────
  Widget _buildBookingCard(Map<String,dynamic> b) {
    final type      = (b['type'] ?? b['_kind'])?.toString() ?? 'rack';
    final isVehicle = type == 'vehicle';
    final status    = b['status']?.toString() ?? 'pending';
    final isPending = status == 'pending';
    final id        = (b['id'] is num) ? (b['id'] as num).toInt() : null;
    final isCancelling = id != null && _cancellingIds.contains(id);
    final color = status == 'accepted'  ? _green
        : status == 'rejected'  ? Colors.red.shade700
        : status == 'cancelled' ? Colors.grey
        : const Color(0xFFFF8F00);
    final title        = isVehicle ? (b['vehicle_number']?.toString() ?? '—')
                                   : (b['rack_code']?.toString()      ?? '—');
    final providerNote = (isVehicle ? b['provider_note'] : b['owner_note'])?.toString() ?? '';
    final estPrice     = b['estimated_price'];
    final confPrice    = b['confirmed_price'];

    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
      elevation: 2,
      child: Padding(padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Icon(isVehicle ? Icons.local_shipping_rounded : Icons.warehouse_rounded,
                color: color, size: 24),
            const SizedBox(width: 10),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                _pill(isVehicle ? 'VEHICLE' : 'RACK', isVehicle ? _blue : _green),
                const SizedBox(width: 6),
                Flexible(child: TX(title, style: const TextStyle(
                    fontSize: 15, fontWeight: FontWeight.w900))),
              ]),
              if ((b['provider_name']?.toString() ?? '').isNotEmpty)
                TX(b['provider_name'].toString(),
                    style: const TextStyle(fontSize: 13, color: Colors.black45)),
            ])),
            Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                decoration: BoxDecoration(color: color.withOpacity(0.12),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(color: color.withOpacity(0.3))),
                child: TX(status.toUpperCase(),
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: color))),
              if (isPending && id != null) ...[
                const SizedBox(height: 6),
                GestureDetector(
                  onTap: isCancelling ? null : () => _showCancelDialog(b),
                  child: Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                    decoration: BoxDecoration(color: Colors.red.withOpacity(0.08),
                        borderRadius: BorderRadius.circular(6),
                        border: Border.all(color: Colors.red.withOpacity(0.3))),
                    child: isCancelling
                        ? const SizedBox(width: 14, height: 14,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.red))
                        : const TX('Cancel', style: TextStyle(fontSize: 12,
                            fontWeight: FontWeight.w800, color: Colors.red)))),
              ],
            ]),
          ]),
          if (!isVehicle && (estPrice != null || confPrice != null)) ...[
            const SizedBox(height: 8),
            Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(color: _green.withOpacity(0.05),
                  borderRadius: BorderRadius.circular(8)),
              child: Row(children: [
                const Icon(Icons.currency_rupee_rounded, size: 13, color: _green),
                const SizedBox(width: 6),
                if (confPrice != null)
                  Text('${tr('Confirmed: ₹')}$confPrice', style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w800, color: _green))
                else if (estPrice != null)
                  Text('${tr('Estimated: ₹')}$estPrice', style: const TextStyle(
                      fontSize: 13, color: Colors.black54)),
              ])),
          ],
          if (providerNote.isNotEmpty) ...[
            const SizedBox(height: 8),
            Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(color: color.withOpacity(0.06),
                  borderRadius: BorderRadius.circular(8)),
              child: Row(children: [
                Icon(Icons.store_rounded, size: 13, color: color),
                const SizedBox(width: 6),
                Expanded(child: TX(providerNote,
                    style: TextStyle(fontSize: 13, color: color, fontWeight: FontWeight.w600))),
              ])),
          ],
          if (status == 'accepted' || status == 'rejected') ...[
            const SizedBox(height: 8),
            Container(width: double.infinity, padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: status == 'accepted' ? const Color(0xFFE8F5E9) : const Color(0xFFFFEBEE),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: status == 'accepted' ? _green : Colors.red.shade300)),
              child: Row(children: [
                TX(status == 'accepted' ? '🎉' : '❌', style: const TextStyle(fontSize: 18)),
                const SizedBox(width: 8),
                Expanded(child: TX(
                  status == 'accepted'
                      ? 'Booking accepted! The warehouse will contact you.'
                      : 'Booking rejected.${providerNote.isNotEmpty ? " $providerNote" : ""}',
                  style: TextStyle(fontSize: 13, height: 1.4, fontWeight: FontWeight.w700,
                      color: status == 'accepted' ? const Color(0xFF1B5E20) : Colors.red.shade800))),
              ])),
          ],
        ])),
    );
  }

  // ── Small helpers ─────────────────────────────────────────────────────────
  Widget _infoCard(Widget child) => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 8)]),
    child: child);

  Widget _row(IconData icon, String text) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(children: [
      Icon(icon, size: 15, color: _isCold ? _blue : _green),
      const SizedBox(width: 8),
      Expanded(child: TX(text, style: const TextStyle(fontSize: 14, color: Colors.black54))),
    ]));

  Widget _pill(String label, Color color) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
    decoration: BoxDecoration(color: color.withOpacity(0.12), borderRadius: BorderRadius.circular(6)),
    child: TX(label, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800, color: color)));

  Widget _priceRow(String label, String value, {bool bold = false, bool big = false}) =>
    Padding(padding: const EdgeInsets.symmetric(vertical: 2),
      child: Row(children: [
        Expanded(child: TX(label, style: TextStyle(
            fontSize: big ? 13 : 11,
            fontWeight: bold ? FontWeight.w700 : FontWeight.w500,
            color: bold ? const Color(0xFF1A1A2E) : Colors.black54))),
        TX(value, style: TextStyle(
            fontSize: big ? 15 : 11,
            fontWeight: bold ? FontWeight.w900 : FontWeight.w600,
            color: bold ? (_isCold ? _blue : _green) : Colors.black54)),
      ]));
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
    // The per-warehouse racks endpoint returns farmer-facing labels
    // (available/pending/booked), while other endpoints return raw
    // backend values (empty/reserved/filled) — accept either so the
    // "Ask Quotation" button actually shows up.
    final isEmpty  = status == 'empty' || status == 'available';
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
            Text('${tr('Rack ')}$code', style: const TextStyle(fontSize: 14,
                fontWeight: FontWeight.w800)),
            Text('$capacity${tr(' tons')}',
                style: const TextStyle(fontSize: 13, color: Colors.black45)),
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
                  : const TX('Ask Quotation', style: TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w800)))
          else
            Container(padding: const EdgeInsets.symmetric(
                horizontal: 8, vertical: 4),
              decoration: BoxDecoration(color: Colors.grey.shade100,
                  borderRadius: BorderRadius.circular(8)),
              child: TX(status.toUpperCase(),
                  style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800,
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
    final capacity = vehicle['capacity']?.toString() ?? '';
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
            TX(number, style: const TextStyle(fontSize: 14,
                fontWeight: FontWeight.w800)),
            if (cat.isNotEmpty)
              TX(cat, style: const TextStyle(fontSize: 13, color: Colors.black45)),
            if (capacity.isNotEmpty)
              TX('Capacity: $capacity', style: const TextStyle(fontSize: 12, color: Colors.black45)),
            if (date.isNotEmpty)
              TX('$date  $from – $to',
                  style: const TextStyle(fontSize: 12, color: Colors.black38)),
          ])),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
            decoration: BoxDecoration(
                color: const Color(0xFF2E7D32).withOpacity(0.10),
                borderRadius: BorderRadius.circular(8)),
            child: const TX('AVAILABLE', style: TextStyle(
                fontSize: 12, fontWeight: FontWeight.w800,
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
            TX(title, style: const TextStyle(fontSize: 14,
                fontWeight: FontWeight.w800)),
            if (sub.toString().isNotEmpty)
              TX(sub.toString(), style: const TextStyle(
                  fontSize: 13, color: Colors.black45)),
          ])),
          Container(padding: const EdgeInsets.symmetric(
              horizontal: 8, vertical: 4),
            decoration: BoxDecoration(color: color.withOpacity(0.12),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(color: color.withOpacity(0.3))),
            child: TX(status.toUpperCase(),
                style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800,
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
        Expanded(child: TX(notif['message']?.toString() ?? '',
            style: TextStyle(fontSize: 14,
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
  void initState() { super.initState();
    // Track screen view
    MixpanelEvents.trackScreenViewed(screenName: 'Market Storage');
     _load(); }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      _notifs = await ApiService.getAllFarmerNotifications();
      if (mounted) { setState(() => _loading = false); widget.onRead(); }
      // Best-effort: tell the backend these are now read, using the
      // correct endpoint per notification's source.
      for (final n in _notifs.where((n) => n['is_read'] != true)) {
        final rawId = n['id'];
        final id = rawId is int ? rawId : int.tryParse(rawId?.toString() ?? '');
        if (id == null) continue;
        if (n['_source'] == 'rack') {
          ApiService.markRackNotificationRead(id);
        } else {
          ApiService.markNotificationRead(id);
        }
      }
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
            Expanded(child: TX('Booking Notifications',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900,
                    color: Color(0xFF1A1A2E)))),
          ])),
        const SizedBox(height: 12),
        const Divider(height: 1),
        Expanded(child: _loading
            ? const Center(child: CircularProgressIndicator(
                color: Color(0xFF2E7D32)))
            : _error != null
              ? Center(child: TX(_error!,
                  style: const TextStyle(color: Colors.red)))
              : _notifs.isEmpty
                ? const Center(child: Column(mainAxisSize: MainAxisSize.min,
                    children: [
                      TX('🔔', style: TextStyle(fontSize: 40)),
                      SizedBox(height: 8),
                      TX('No notifications yet',
                          style: TextStyle(fontSize: 15, color: Colors.black45,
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
                                TX(n['message']?.toString() ?? '',
                                    style: TextStyle(fontSize: 14,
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
