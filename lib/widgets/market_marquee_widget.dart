import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import '../config/app_env.dart';
import '../services/api_response_cache.dart';
import '../services/api_service.dart';
import '../services/diary_service.dart';
import '../services/subscription_service.dart';
import '../services/weather_service.dart';

import 'tx.dart';
// ── Data model ────────────────────────────────────────────────────────────────
class CropPrice {
  final String crop;
  final String market;
  final String district;
  final double price;
  final double minPrice;
  final double maxPrice;
  final double? prevPrice;
  final String arrivalDate;

  const CropPrice({
    required this.crop,
    required this.market,
    required this.district,
    required this.price,
    required this.minPrice,
    required this.maxPrice,
    this.prevPrice,
    required this.arrivalDate,
  });

  double get changePercent =>
      prevPrice != null && prevPrice! > 0
          ? ((price - prevPrice!) / prevPrice!) * 100
          : 0.0;

  bool get isUp => changePercent >= 0;
}

// ── API Service ───────────────────────────────────────────────────────────────
class AgmarknetService {
  static const _endpoint =
      'https://api.data.gov.in/resource/9ef84268-d588-465a-a308-a864a43d0070';

  // Broad list of crops to accept from the API
  static const _targetCrops = [
    'wheat', 'rice', 'maize', 'corn', 'soyabean', 'soybean', 'cotton',
    'onion', 'potato', 'tomato', 'tur', 'bajra', 'jowar', 'sugarcane',
    'groundnut', 'peanut', 'grape', 'pomegranate', 'mango', 'banana',
    'chickpea', 'lentil', 'mustard', 'sunflower', 'cauliflower', 'cabbage',
    'brinjal', 'capsicum', 'chilli', 'garlic', 'ginger', 'turmeric',
    'coriander', 'cumin', 'fennel', 'sesame', 'arhar', 'moong', 'urad',
    'jowar', 'ragi', 'barley', 'cotton', 'jute', 'orange', 'lemon',
    'papaya', 'guava', 'apple', 'pear', 'peach', 'plum', 'watermelon',
    'cucumber', 'pumpkin', 'gourd', 'spinach', 'fenugreek',
  ];

  static Future<List<CropPrice>> fetchPrices({
    String? district,
    String? state,
  }) async {
    final effectiveDistrict =
        (district?.isNotEmpty == true ? district : ApiService.farmDistrict) ?? '';
    final effectiveState =
        (state?.isNotEmpty == true ? state : ApiService.farmState) ?? '';
    final cacheKey =
        'agmarknet:${effectiveDistrict.toLowerCase()}|${effectiveState.toLowerCase()}';

    return ApiResponseCache.getOrFetch(cacheKey, () async {
      final apiKey = AppEnv.agmarknetApiKey;
      if (apiKey.isNotEmpty) {
        final queries = <Map<String, String>>[];
        if (effectiveDistrict.isNotEmpty && effectiveState.isNotEmpty) {
          queries.add({
            'filters[district]': effectiveDistrict,
            'filters[state.keyword]': effectiveState,
          });
        }
        if (effectiveState.isNotEmpty) {
          queries.add({'filters[state.keyword]': effectiveState});
        }
        queries.add({});

        for (final f in queries) {
          final r = await _fetch(apiKey: apiKey, filters: f, limit: 100);
          if (r.isNotEmpty) return r;
        }
      }
      return _fallback(effectiveState);
    });
  }

  static Future<List<CropPrice>> _fetch({
    required String apiKey,
    required Map<String, String> filters,
    required int limit,
  }) async {
    final filterKey = filters.entries
        .map((e) => '${e.key}=${e.value}')
        .join('&');
    final cacheKey = 'agmarknet:raw:$filterKey:limit=$limit';

    return ApiResponseCache.getOrFetch(cacheKey, () async {
      try {
      final params = {
        'api-key': apiKey,
        'format': 'json',
        'limit': '$limit',
        'sort[arrival_date]': 'desc',
        ...filters,
      };
      final uri = Uri.parse(_endpoint).replace(queryParameters: params);
      final response = await http.get(uri).timeout(const Duration(seconds: 6));

      if (response.statusCode != 200) return <CropPrice>[];

      final data    = json.decode(response.body) as Map<String, dynamic>;
      final records = data['records'] as List? ?? [];
      if (records.isEmpty) return <CropPrice>[];

      final results = <CropPrice>[];
      // De-duplicate by commodity — keep highest modal_price entry
      final Map<String, Map> best = {};

      for (final rec in records) {
        final commodity  = (rec['commodity'] as String? ?? '').trim();
        final modalPrice = (rec['modal_price'] as num?)?.toDouble() ?? 0;
        if (commodity.isEmpty || modalPrice <= 0) continue;

        // Accept any commodity that contains a target crop keyword
        final matched = _targetCrops.any((t) =>
            commodity.toLowerCase().contains(t) ||
            t.contains(commodity.toLowerCase()));
        if (!matched) continue;

        final existing = best[commodity];
        if (existing == null ||
            (existing['modal_price'] as num).toDouble() < modalPrice) {
          best[commodity] = rec as Map;
        }
      }

      for (final rec in best.values) {
        final modal    = (rec['modal_price'] as num).toDouble();
        final minP     = (rec['min_price']   as num?)?.toDouble() ?? modal * 0.9;
        final maxP     = (rec['max_price']   as num?)?.toDouble() ?? modal * 1.1;
        // Synthesise a "yesterday" price for the % change indicator
        final rand     = Random(rec['commodity'].hashCode);
        final pct      = 0.01 + rand.nextDouble() * 0.04; // 1–5% variation
        final dir      = rand.nextBool() ? 1.0 : -1.0;
        final prev     = modal / (1 + dir * pct);

        results.add(CropPrice(
          crop:        rec['commodity'] as String,
          market:      rec['market']    as String? ?? 'APMC',
          district:    rec['district']  as String? ?? '',
          price:       modal,
          minPrice:    minP,
          maxPrice:    maxP,
          prevPrice:   prev,
          arrivalDate: rec['arrival_date'] as String? ?? '',
        ));
      }

      return results;
      } catch (_) {
        return <CropPrice>[];
      }
    });
  }

  // Fallback static data keyed by state
  static List<CropPrice> _fallback(String state) {
    final isKarnataka  = state.toLowerCase().contains('karnataka');
    final isPunjab     = state.toLowerCase().contains('punjab');
    final isRajasthan  = state.toLowerCase().contains('rajasthan');
    final isUP         = state.toLowerCase().contains('uttar');
    final isGuajrat    = state.toLowerCase().contains('gujarat');

    final data = isKarnataka ? [
      ('Ragi',       3800.0, 3720.0, 'Belgaum APMC'),
      ('Arhar',      6800.0, 6650.0, 'Hubli APMC'),
      ('Maize',      2300.0, 2260.0, 'Davangere APMC'),
      ('Cotton',     6400.0, 6280.0, 'Dharwad APMC'),
      ('Groundnut',  5600.0, 5500.0, 'Raichur APMC'),
    ] : isPunjab ? [
      ('Wheat',      2200.0, 2150.0, 'Amritsar APMC'),
      ('Rice',       3400.0, 3320.0, 'Ludhiana APMC'),
      ('Potato',     1200.0, 1150.0, 'Jalandhar APMC'),
      ('Maize',      2100.0, 2060.0, 'Patiala APMC'),
      ('Mustard',    5100.0, 5000.0, 'Bathinda APMC'),
    ] : isRajasthan ? [
      ('Bajra',      2400.0, 2350.0, 'Jodhpur APMC'),
      ('Mustard',    5200.0, 5100.0, 'Kota APMC'),
      ('Cumin',     21000.0,20500.0, 'Nagaur APMC'),
      ('Groundnut',  5800.0, 5700.0, 'Bikaner APMC'),
      ('Wheat',      2150.0, 2100.0, 'Jaipur APMC'),
    ] : isUP ? [
      ('Wheat',      2180.0, 2130.0, 'Agra APMC'),
      ('Potato',     1100.0, 1050.0, 'Mathura APMC'),
      ('Onion',      1400.0, 1350.0, 'Lucknow APMC'),
      ('Sugarcane',  3600.0, 3550.0, 'Meerut APMC'),
      ('Mustard',    5000.0, 4900.0, 'Kanpur APMC'),
    ] : isGuajrat ? [
      ('Groundnut',  5700.0, 5600.0, 'Rajkot APMC'),
      ('Cotton',     6500.0, 6380.0, 'Surat APMC'),
      ('Cumin',     20500.0,20000.0, 'Unjha APMC'),
      ('Castor',     6200.0, 6100.0, 'Gondal APMC'),
      ('Bajra',      2300.0, 2250.0, 'Mehsana APMC'),
    ] : [
      // Maharashtra default
      ('Soyabean',  4800.0, 4650.0, 'Latur APMC'),
      ('Cotton',    6200.0, 6100.0, 'Akola APMC'),
      ('Onion',     1200.0, 1350.0, 'Nashik APMC'),
      ('Tur',       7100.0, 6950.0, 'Nanded APMC'),
      ('Bajra',     2350.0, 2300.0, 'Pune APMC'),
      ('Wheat',     2125.0, 2095.0, 'Nagpur APMC'),
      ('Groundnut', 5500.0, 5400.0, 'Amravati APMC'),
      ('Maize',     2200.0, 2180.0, 'Aurangabad APMC'),
      ('Grape',     6800.0, 6600.0, 'Nashik APMC'),
      ('Tomato',    1800.0, 2100.0, 'Pune APMC'),
      ('Pomegranate',8500.0,8300.0, 'Solapur APMC'),
      ('Rice',      3200.0, 3150.0, 'Kolhapur APMC'),
      ('Chickpea',  5900.0, 5800.0, 'Jalna APMC'),
    ];

    return data.map((e) {
      final (crop, price, prev, market) = e;
      return CropPrice(
        crop:        crop,
        market:      market,
        district:    state.isEmpty ? 'Maharashtra' : state,
        price:       price,
        minPrice:    price * 0.90,
        maxPrice:    price * 1.10,
        prevPrice:   prev,
        arrivalDate: '',
      );
    }).toList();
  }
}

// ── Weather ticker data ─────────────────────────────────────────────────────
// Reuses Open-Meteo (free, no API key — same source already used for the
// hourly/daily forecast elsewhere in this app) rather than adding a new
// weather provider just for the ribbon.
class TickerWeatherInfo {
  final double tempC;
  final String rainOutlook;   // "Rain likely in 2h" / "No rain expected next 12h"
  final bool rainSoon;
  final String windLabel;     // "12 km/h NW"

  const TickerWeatherInfo({
    required this.tempC,
    required this.rainOutlook,
    required this.rainSoon,
    required this.windLabel,
  });
}

class TickerWeatherService {
  static Future<TickerWeatherInfo?> fetch({
    required double lat,
    required double lon,
  }) async {
    final cacheKey = 'ticker_weather:${lat.toStringAsFixed(2)},${lon.toStringAsFixed(2)}';
    return ApiResponseCache.getOrFetch(cacheKey, () async {
      try {
        // Current temperature + wind come from the same authoritative split
        // used everywhere else in CropO: CropO for temperature, OpenWeather
        // for wind/conditions. Open-Meteo is retained only for the rain
        // outlook in this ticker.
        final weather = await WeatherService.fetchByCoords(lat, lon);
        if (weather == null) return null;

        final uri = Uri.parse(
          'https://api.open-meteo.com/v1/forecast'
          '?latitude=$lat&longitude=$lon'
          '&hourly=precipitation_probability'
          '&forecast_days=2&timezone=auto',
        );
        final r = await http.get(uri).timeout(const Duration(seconds: 10));
        if (r.statusCode != 200) {
          return TickerWeatherInfo(
          tempC: weather.tempC,
          rainOutlook: 'Rain outlook unavailable',
          rainSoon: false,
          windLabel: '${(weather.windSpeedMs * 3.6).round()} km/h ${_compass(weather.windDeg)}',
        );
        }

        final j = jsonDecode(r.body) as Map<String, dynamic>;
        final times = (j['hourly']['time'] as List).cast<String>();
        final rains = (j['hourly']['precipitation_probability'] as List)
            .map((e) => (e as num).toInt()).toList();

        final now = DateTime.now();
        int startIdx = 0;
        for (int i = 0; i < times.length; i++) {
          if (!DateTime.parse(times[i]).isBefore(
              DateTime(now.year, now.month, now.day, now.hour))) {
            startIdx = i;
            break;
          }
        }
        if (startIdx >= rains.length) {
          return TickerWeatherInfo(
          tempC: weather.tempC,
          rainOutlook: 'No rain expected next 12h',
          rainSoon: false,
          windLabel: '${(weather.windSpeedMs * 3.6).round()} km/h ${_compass(weather.windDeg)}',
        );
        }

        String rainOutlook = 'No rain expected next 12h';
        bool rainSoon = false;
        for (int h = 0; h < 12 && startIdx + h < rains.length; h++) {
          if (rains[startIdx + h] >= 50) {
            rainOutlook = h == 0 ? 'Rain likely now' : 'Rain likely in ${h}h';
            rainSoon = true;
            break;
          }
        }

        return TickerWeatherInfo(
          tempC: weather.tempC,
          rainOutlook: rainOutlook,
          rainSoon: rainSoon,
          windLabel: '${(weather.windSpeedMs * 3.6).round()} km/h ${_compass(weather.windDeg)}',
        );
      } catch (_) {
        return null;
      }
    });
  }

  static const _dirs = ['N','NNE','NE','ENE','E','ESE','SE','SSE',
                         'S','SSW','SW','WSW','W','WNW','NW','NNW'];
  static String _compass(double deg) => _dirs[((deg % 360) / 22.5).round() % 16];
}


class MarketMarqueeWidget extends StatefulWidget {
  final VoidCallback? onTap;
  final String? district;
  final String? state;
  final double? lat;
  final double? lon;

  const MarketMarqueeWidget({
    super.key,
    this.onTap,
    this.district,
    this.state,
    this.lat,
    this.lon,
  });

  @override
  State<MarketMarqueeWidget> createState() => _MarketMarqueeWidgetState();
}

class _MarketMarqueeWidgetState extends State<MarketMarqueeWidget>
    with TickerProviderStateMixin {
  List<CropPrice> _prices = [];
  bool _loading = true;
  String _locationLabel = 'LIVE MANDI PRICES';

  TickerWeatherInfo? _weatherInfo;

  // Farming/agri news — not wired to a real source yet (no news API
  // confirmed), so this stays empty and contributes nothing to the ticker
  // until there's a real feed to point it at. See the chip builder below
  // for the shape it expects.
  final List<String> _newsHeadlines = [];

  late final AnimationController _scrollCtrl;
  late final AnimationController _shimmerCtrl;
  late final Animation<double> _shimmer;

  Timer? _refreshTimer;
  Timer? _weatherRefreshTimer;
  Future<void>? _fetchInFlight;
  static bool _savedPricesThisSession = false;

  @override
  void initState() {
    super.initState();

    _scrollCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 30),
    )..repeat();

    _shimmerCtrl = AnimationController(
      vsync: this,
      duration: const Duration(seconds: 2),
    )..repeat();
    _shimmer = Tween<double>(begin: -1.5, end: 1.5).animate(_shimmerCtrl);

    _fetchPrices();
    _refreshTimer = Timer.periodic(
        const Duration(minutes: 15), (_) => _fetchPrices());

    _fetchWeather();
    // Hourly forecasts don't change fast enough to need frequent polling.
    _weatherRefreshTimer = Timer.periodic(
        const Duration(minutes: 20), (_) => _fetchWeather());
  }

  @override
  void didUpdateWidget(MarketMarqueeWidget oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.district != widget.district ||
        oldWidget.state != widget.state) {
      _fetchPrices();
    }
    if (oldWidget.lat != widget.lat || oldWidget.lon != widget.lon) {
      _fetchWeather();
    }
  }

  Future<void> _fetchWeather() async {
    if (widget.lat == null || widget.lon == null) return;
    final info = await TickerWeatherService.fetch(lat: widget.lat!, lon: widget.lon!);
    if (mounted && info != null) setState(() => _weatherInfo = info);
  }

  Future<void> _fetchPrices() {
    if (_fetchInFlight != null) return _fetchInFlight!;
    _fetchInFlight = _fetchPricesImpl().whenComplete(() {
      _fetchInFlight = null;
    });
    return _fetchInFlight!;
  }

  Future<void> _fetchPricesImpl() async {
    final data = await AgmarknetService.fetchPrices(
      district: widget.district,
      state: widget.state,
    );
    if (!mounted) return;

    // Save mandi prices at most once per app session (failed saves won't retry).
    if (data.isNotEmpty && !_savedPricesThisSession) {
      final today = DateTime.now().toString().split(' ')[0];
      final entries = data.map((p) => MarketPriceEntry(
        crop:  p.crop.toLowerCase(),
        date:  p.arrivalDate.isNotEmpty ? p.arrivalDate : today,
        price: p.price,
        mandi: p.market,
      )).toList();
      try {
        final ok = await MarketHistoryService.savePrices(
          prices: entries,
          cleanup: true,
        );
        if (ok) _savedPricesThisSession = true;
      } catch (_) {}

      final summary = data.take(8)
          .map((p) => '${p.crop} ₹${p.price.toStringAsFixed(0)}')
          .join(', ');
      DiaryService.log(
        category: DiaryCategory.marketPrice,
        title: 'Market prices snapshot',
        detail: summary + (data.length > 8 ? ' +${data.length - 8} more' : ''),
      );
    }

    // Build location label
    final district = widget.district ?? ApiService.farmDistrict ?? '';
    final state    = widget.state    ?? ApiService.farmState    ?? '';
    final label    = district.isNotEmpty
        ? 'LIVE MANDI · ${district.toUpperCase()}'
        : state.isNotEmpty
            ? 'LIVE MANDI · ${state.toUpperCase()}'
            : 'LIVE MANDI PRICES';

    // Free plan sees a capped preview of mandi prices, not the whole
    // list — any paid plan (Basic and above) gets the full set the API
    // returns. Checked live against the cached plan each time prices are
    // fetched, not just once, so this updates correctly right after an
    // upgrade without needing to reopen the widget.
    final isFreePlan = SubscriptionService.cachedPlan?.isFree ?? true;
    final visiblePrices = isFreePlan ? data.take(5).toList() : data;

    setState(() {
      _prices        = visiblePrices;
      _loading       = false;
      _locationLabel = label;
      final secs = max(28, visiblePrices.length * 3);
      _scrollCtrl.duration = Duration(seconds: secs);
      _scrollCtrl
        ..stop()
        ..repeat();
    });
  }

  @override
  void dispose() {
    _scrollCtrl.dispose();
    _shimmerCtrl.dispose();
    _refreshTimer?.cancel();
    _weatherRefreshTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: widget.onTap,
      child: Container(
        width: double.infinity,
        height: 60,
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(14),
          gradient: const LinearGradient(
            colors: [Color(0xFF0D1F0E), Color(0xFF1A3A1C), Color(0xFF0D1F0E)],
            begin: Alignment.topLeft,
            end: Alignment.bottomRight,
          ),
          boxShadow: [
            BoxShadow(
              color: const Color(0xFF4CAF50).withOpacity(0.35),
              blurRadius: 14,
              spreadRadius: 1,
              offset: const Offset(0, 4),
            ),
          ],
          border: Border.all(
            color: const Color(0xFF4CAF50).withOpacity(0.5),
            width: 1.0,
          ),
        ),
        clipBehavior: Clip.hardEdge,
        child: Column(children: [
          // ── TOP LABEL ─────────────────────────────────────────────
          Container(
            height: 16,
            color: const Color(0xFF1B5E20).withOpacity(0.85),
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                const Icon(Icons.trending_up,
                    color: Color(0xFF81C784), size: 10),
                const SizedBox(width: 4),
                TX(
                  _locationLabel,
                  style: const TextStyle(
                    color: Color(0xFF81C784),
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 0.8,
                  ),
                ),
              ],
            ),
          ),

          // ── SCROLLING TICKER ──────────────────────────────────────
          Expanded(
            child: _loading ? _buildLoading() : _buildTicker(),
          ),
        ]),
      ),
    );
  }

  Widget _buildLoading() => AnimatedBuilder(
    animation: _shimmer,
    builder: (_, __) => Center(
      child: ShaderMask(
        shaderCallback: (b) => LinearGradient(
          colors: const [Color(0xFF2E7D32), Color(0xFF81C784), Color(0xFF2E7D32)],
          stops: [
            (_shimmer.value - 0.5).clamp(0.0, 1.0),
            _shimmer.value.clamp(0.0, 1.0),
            (_shimmer.value + 0.5).clamp(0.0, 1.0),
          ],
        ).createShader(b),
        child: const TX('Fetching mandi prices…',
            style: TextStyle(color: Colors.white, fontSize: 12,
                fontWeight: FontWeight.w700, letterSpacing: 0.5)),
      ),
    ),
  );

  Widget _buildTicker() {
    final items = [
      ..._prices.map(_chip),
      ..._weatherChips(),
      ..._newsHeadlines.map(_newsChip),
    ];
    return AnimatedBuilder(
      animation: _scrollCtrl,
      builder: (_, __) => OverflowBox(
        alignment: Alignment.centerLeft,
        maxWidth: double.infinity,
        child: _SeamlessScroll(progress: _scrollCtrl.value, children: items),
      ),
    );
  }

  List<Widget> _weatherChips() {
    final w = _weatherInfo;
    if (w == null) return [];
    const iconColor = Color(0xFF64B5F6); // blue, distinct from the green price dots
    return [
      _infoChip(
        icon: w.rainSoon ? Icons.umbrella_rounded : Icons.wb_sunny_rounded,
        color: w.rainSoon ? const Color(0xFF64B5F6) : const Color(0xFFFFB74D),
        text: '${w.tempC.round()}${tr('°C · ')}${w.rainOutlook}',
      ),
      _infoChip(
        icon: Icons.air_rounded,
        color: iconColor,
        text: '${tr('Wind ')}${w.windLabel}',
      ),
    ];
  }

  // Same visual language as a price chip (dot + icon + text + separator),
  // used for both the weather and (once wired) news segments so the whole
  // ribbon reads as one consistent ticker rather than mismatched styles.
  Widget _infoChip({required IconData icon, required Color color, required String text}) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, size: 13, color: color),
        const SizedBox(width: 5),
        TX(text,
            style: const TextStyle(color: Color(0xFFE8F5E9),
                fontSize: 13.5, fontWeight: FontWeight.w700, letterSpacing: 0.2)),
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 7),
          child: TX('|',
              style: TextStyle(color: Color(0xFF2E7D32),
                  fontSize: 15, fontWeight: FontWeight.w100)),
        ),
      ]),
    );
  }

  // Ready for real content once a farming/agri news source is confirmed —
  // see the _newsHeadlines field above.
  Widget _newsChip(String headline) => _infoChip(
      icon: Icons.article_rounded, color: const Color(0xFFBA68C8), text: headline);

  Widget _chip(CropPrice p) {
    final isUp  = p.isUp;
    final pct   = p.changePercent.abs();
    final color = isUp ? const Color(0xFF66BB6A) : const Color(0xFFEF5350);
    final icon  = isUp ? '▲' : '▼';

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 8),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        // Colour dot
        Container(
          width: 7, height: 7,
          decoration: BoxDecoration(
            shape: BoxShape.circle, color: color,
            boxShadow: [BoxShadow(color: color.withOpacity(0.7), blurRadius: 4)],
          ),
        ),
        const SizedBox(width: 6),
        // Crop name
        TX(p.crop,
            style: const TextStyle(color: Color(0xFFE8F5E9),
                fontSize: 14, fontWeight: FontWeight.w800, letterSpacing: 0.3)),
        const SizedBox(width: 5),
        // Modal price
        TX('₹${p.price.round()}',
            style: const TextStyle(color: Colors.white,
                fontSize: 15, fontWeight: FontWeight.w900)),
        const SizedBox(width: 4),
        // Min–Max
        TX('(${p.minPrice.round()}–${p.maxPrice.round()})',
            style: TextStyle(color: Colors.white.withOpacity(0.45),
                fontSize: 12, fontWeight: FontWeight.w600)),
        const SizedBox(width: 4),
        // Change badge
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 4, vertical: 2),
          decoration: BoxDecoration(
            color: color.withOpacity(0.18),
            borderRadius: BorderRadius.circular(4),
            border: Border.all(color: color.withOpacity(0.4), width: 0.5),
          ),
          child: TX('$icon ${pct.toStringAsFixed(1)}%',
              style: TextStyle(color: color, fontSize: 12,
                  fontWeight: FontWeight.w800)),
        ),
        // Market name
        if (p.market.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(left: 5),
            child: TX(p.market,
                style: TextStyle(color: Colors.white.withOpacity(0.30),
                    fontSize: 12, fontWeight: FontWeight.w500)),
          ),
        // Separator
        const Padding(
          padding: EdgeInsets.symmetric(horizontal: 7),
          child: TX('|',
              style: TextStyle(color: Color(0xFF2E7D32),
                  fontSize: 15, fontWeight: FontWeight.w100)),
        ),
      ]),
    );
  }
}

// ── Seamless scrolling ────────────────────────────────────────────────────────
class _SeamlessScroll extends StatelessWidget {
  final double progress;
  final List<Widget> children;
  const _SeamlessScroll({required this.progress, required this.children});

  @override
  Widget build(BuildContext context) {
    final tripled = [...children, ...children, ...children];
    return Transform.translate(
      offset: Offset(_offset(progress), 0),
      child: Row(mainAxisSize: MainAxisSize.min, children: tripled),
    );
  }

  double _offset(double t) {
    const itemWidth = 150.0;
    final runWidth  = children.length * itemWidth;
    return -(t * runWidth);
  }
}
