import 'dart:convert';
import 'package:http/http.dart' as http;

import '../config/app_env.dart';


/// Current environmental readings from Open-Meteo's live/current conditions.
/// Lux is not supplied by this endpoint, so it intentionally remains null
/// rather than being estimated or fabricated.
class LiveEnvironmentData {
  final double? temperatureC;
  final int? humidity;
  final double? uvIndex;
  final String? uvLevel;
  final double? solarRadiation;
  final String solarRadiationUnit;
  final double? lux;
  final String luxUnit;

  const LiveEnvironmentData({
    this.temperatureC,
    this.humidity,
    this.uvIndex,
    this.uvLevel,
    this.solarRadiation,
    this.solarRadiationUnit = 'W/m2',
    this.lux,
    this.luxUnit = 'lx',
  });

  factory LiveEnvironmentData.fromCurrentJson(Map<String, dynamic> json) {
    final current = (json['current'] as Map<String, dynamic>?) ?? json;
    final temp = (current['temperature_2m'] as num?)?.toDouble();
    final humidity = (current['relative_humidity_2m'] as num?)?.toInt();
    final uv = (current['uv_index'] as num?)?.toDouble();
    final solar = (current['shortwave_radiation'] as num?)?.toDouble();
    String? level;
    if (uv != null) {
      level = uv < 3 ? 'Low' : uv < 6 ? 'Moderate' : uv < 8 ? 'High' : uv < 11 ? 'Very High' : 'Extreme';
    }
    return LiveEnvironmentData(
      temperatureC: temp,
      humidity: humidity,
      uvIndex: uv,
      uvLevel: level,
      solarRadiation: solar,
      solarRadiationUnit: (current['shortwave_radiation'] == null) ? 'W/m2' : 'W/m2',
      lux: (current['lux'] as num?)?.toDouble(),
      luxUnit: 'lx',
    );
  }
}

class LiveEnvironmentService {
  /// Current temperature, humidity, UV index and shortwave radiation.
  /// Open-Meteo has no lux variable; lux therefore displays as unavailable.
  static Future<LiveEnvironmentData> fetch(double lat, double lon) async {
    final uri = Uri.https('api.open-meteo.com', '/v1/forecast', {
      'latitude': '$lat',
      'longitude': '$lon',
      'current': 'temperature_2m,relative_humidity_2m,uv_index,shortwave_radiation',
      'timezone': 'auto',
    });
    final response = await http.get(uri).timeout(const Duration(seconds: 12));
    if (response.statusCode != 200) {
      throw Exception('Live environmental data unavailable (${response.statusCode})');
    }
    return LiveEnvironmentData.fromCurrentJson(
      json.decode(response.body) as Map<String, dynamic>,
    );
  }
}

/// Weather condition categories for UI rendering
enum WeatherCondition {
  clearDay,
  clearNight,
  partlyCloudyDay,
  partlyCloudyNight,
  cloudy,
  rain,
  thunderstorm,
  snow,
  foggy,
}

class WeatherData {
  final double tempC;
  final double feelsLikeC;
  final int humidity;
  final double windSpeedMs;
  final double windDeg;
  final String description;
  final String cityName;
  final int conditionCode;  // OWM code
  final bool isDay;
  final double cloudCoverPct;
  final double? rainMmLastHour;
  /// Solar radiation supplied by Open-Meteo (W/m²). Null means unavailable.
  final double? externalSolarRadiationWm2;

  const WeatherData({
    required this.tempC,
    required this.feelsLikeC,
    required this.humidity,
    required this.windSpeedMs,
    required this.windDeg,
    required this.description,
    required this.cityName,
    required this.conditionCode,
    required this.isDay,
    required this.cloudCoverPct,
    this.rainMmLastHour,
    this.externalSolarRadiationWm2,
  });

  /// Derive a high-level condition for animation
  WeatherCondition get condition {
    // Thunderstorm — reported directly by the provider; there's no local
    // "measured" signal to cross-check lightning against, unlike rain.
    if (conditionCode >= 200 && conditionCode < 300) {
      return WeatherCondition.thunderstorm;
    }
    // Rain / drizzle — this code range (300-599) spans everything from
    // very light "drizzle" (300-321, which can just mean a damp/hazy
    // forecast for the wider area with nothing actually falling) to
    // genuinely heavy rain (500-531). Classifying purely off that code
    // caused false positives — showing "Rain" when the field itself
    // wasn't getting any. When this weather call also reports a measured
    // rainMmLastHour, use that real number to confirm it instead of
    // trusting the forecast code alone:
    if (conditionCode >= 300 && conditionCode < 600) {
      if (rainMmLastHour != null) {
        // >0.2mm/hr is a light-but-real threshold — enough to rule out
        // sensor noise/rounding, not so high that genuine light rain gets
        // dismissed as nothing.
        return rainMmLastHour! > 0.2 ? WeatherCondition.rain : WeatherCondition.cloudy;
      }
      // No measured figure came back this call — fall back to the code,
      // since it's the only signal available.
      return WeatherCondition.rain;
    }
    // Snow
    if (conditionCode >= 600 && conditionCode < 700) {
      return WeatherCondition.snow;
    }
    // Fog / mist
    if (conditionCode >= 700 && conditionCode < 800) {
      return WeatherCondition.foggy;
    }
    // Clear sky
    if (conditionCode == 800) {
      // Windy clear?
      
      return isDay ? WeatherCondition.clearDay : WeatherCondition.clearNight;
    }
    // Few clouds
    if (conditionCode == 801 || conditionCode == 802) {
      return isDay
          ? WeatherCondition.partlyCloudyDay
          : WeatherCondition.partlyCloudyNight;
    }
    // Heavy clouds
    return WeatherCondition.cloudy;
  }

  String get tempLabel => '${tempC.round()}°C';
  String get windLabel => '${windSpeedMs.toStringAsFixed(1)} m/s';
  String get humidityLabel => '$humidity%';

  /// Solar radiation from the external radiation/weather source.
  /// This is no longer estimated from time-of-day or cloud cover.
  double get solarRadiationWm2 => externalSolarRadiationWm2 ?? 0.0;

  String get solarRadiationLabel => externalSolarRadiationWm2 == null
      ? '-- W/m\u00b2'
      : '${externalSolarRadiationWm2!.toStringAsFixed(1)} W/m\u00b2';

  WeatherData copyWith({
    double? tempC,
    double? externalSolarRadiationWm2,
  }) => WeatherData(
    tempC: tempC ?? this.tempC,
    feelsLikeC: feelsLikeC,
    humidity: humidity,
    windSpeedMs: windSpeedMs,
    windDeg: windDeg,
    description: description,
    cityName: cityName,
    conditionCode: conditionCode,
    isDay: isDay,
    cloudCoverPct: cloudCoverPct,
    rainMmLastHour: rainMmLastHour,
    externalSolarRadiationWm2: externalSolarRadiationWm2 ?? this.externalSolarRadiationWm2,
  );

  factory WeatherData.fromJson(Map<String, dynamic> json) {
    final weather = json['weather'][0];
    final main = json['main'];
    final wind = json['wind'];
    final clouds = json['clouds'];
    final sys = json['sys'];
    final rain = json['rain'];

    final now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    final sunrise = sys['sunrise'] as int;
    final sunset = sys['sunset'] as int;
    final isDay = now >= sunrise && now < sunset;

    return WeatherData(
      tempC: (main['temp'] as num).toDouble() - 273.15,
      feelsLikeC: (main['feels_like'] as num).toDouble() - 273.15,
      humidity: main['humidity'] as int,
      windSpeedMs: (wind['speed'] as num).toDouble(),
      windDeg: ((wind['deg'] ?? 0) as num).toDouble(),
      description: weather['description'] as String,
      cityName: json['name'] as String,
      conditionCode: weather['id'] as int,
      isDay: isDay,
      cloudCoverPct: ((clouds['all'] ?? 0) as num).toDouble(),
      rainMmLastHour: rain != null ? (rain['1h'] as num?)?.toDouble() : null,
    );
  }
}

class WeatherService {
  static const String _baseUrl = 'https://api.openweathermap.org/data/2.5';

  static final Map<String, WeatherData?> _cache = {};

  static String _coordKey(double lat, double lng) =>
      '${lat.toStringAsFixed(3)}_${lng.toStringAsFixed(3)}';

  static void clearCache() => _cache.clear();

  /// Returns a realistic mock based on current time (for dev/no-key scenario)
  static WeatherData mockForNow({double windDeg = 225}) {
    final h = DateTime.now().hour;
    final isDay = h >= 6 && h < 19;
    return WeatherData(
      tempC: isDay ? 28.5 : 21.2,
      feelsLikeC: isDay ? 31.0 : 20.0,
      humidity: 65,
      windSpeedMs: 6.8,
      windDeg: windDeg,
      description: isDay ? 'partly cloudy' : 'clear sky',
      cityName: 'Farm',
      conditionCode: isDay ? 802 : 800,
      isDay: isDay,
      cloudCoverPct: isDay ? 45 : 5,
      rainMmLastHour: null,
    );
  }

  static Future<WeatherData?> fetchByCoords(double lat, double lon, {bool forceRefresh = false}) async {
    final key = _coordKey(lat, lon);
    if (!forceRefresh && _cache.containsKey(key)) return _cache[key];

    final apiKey = AppEnv.openWeatherApiKey;
    if (apiKey.isEmpty) {
      final mock = await _mergeCropOTemperatureAndSolar(
        mockForNow(windDeg: ((lat + lon) * 37) % 360), lat, lon, forceRefresh: forceRefresh);
      _cache[key] = mock;
      return mock;
    }
    try {
      final uri = Uri.parse(
          '$_baseUrl/weather?lat=$lat&lon=$lon&appid=$apiKey');
      final res = await http.get(uri).timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final data = WeatherData.fromJson(json.decode(res.body));
        final merged = await _mergeCropOTemperatureAndSolar(data, lat, lon, forceRefresh: forceRefresh);
        _cache[key] = merged;
        return merged;
      }
      final mock = await _mergeCropOTemperatureAndSolar(mockForNow(), lat, lon, forceRefresh: forceRefresh);
      _cache[key] = mock;
      return mock;
    } catch (_) {
      final mock = await _mergeCropOTemperatureAndSolar(mockForNow(), lat, lon, forceRefresh: forceRefresh);
      _cache[key] = mock;
      return mock;
    }
  }

  /// Keep OpenWeather as the source for humidity, wind, condition/icon and
  /// rain, but replace its air temperature with CropO's temperature API.
  /// Solar radiation comes from Open-Meteo rather than the old local estimate.
  static Future<WeatherData> _mergeCropOTemperatureAndSolar(
      WeatherData base, double lat, double lon, {bool forceRefresh = false}) async {
    TempForecastResult? tempResult;
    double? solar;

    try {
      tempResult = await TemperatureApi.fetch(lat, lon, forceRefresh: forceRefresh);
    } catch (_) {}
    try {
      solar = await _fetchSolarRadiation(lat, lon);
    } catch (_) {}

    return base.copyWith(
      tempC: tempResult?.currentTemperatureC ?? base.tempC,
      externalSolarRadiationWm2: solar ?? base.externalSolarRadiationWm2,
    );
  }

  /// Open-Meteo hourly shortwave solar radiation (GHI), in W/m².
  /// We use the value closest to the current local time.
  static Future<double?> _fetchSolarRadiation(double lat, double lon) async {
    final uri = Uri.parse(
      'https://api.open-meteo.com/v1/forecast'
      '?latitude=$lat&longitude=$lon'
      '&hourly=shortwave_radiation'
      '&past_days=1&forecast_days=1&timezone=auto',
    );
    final res = await http.get(uri).timeout(const Duration(seconds: 10));
    if (res.statusCode != 200) return null;

    final j = json.decode(res.body) as Map<String, dynamic>;
    final hourly = j['hourly'] as Map<String, dynamic>?;
    if (hourly == null) return null;
    final times = (hourly['time'] as List?)?.cast<String>() ?? const <String>[];
    final values = (hourly['shortwave_radiation'] as List?) ?? const [];
    if (times.isEmpty || values.isEmpty) return null;

    final now = DateTime.now();
    double? best;
    var bestDiff = const Duration(days: 9999);
    for (var i = 0; i < times.length && i < values.length; i++) {
      final value = values[i];
      if (value is! num) continue;
      final dt = DateTime.tryParse(times[i])?.toLocal();
      if (dt == null) continue;
      final diff = dt.difference(now).abs();
      if (diff < bestDiff) {
        bestDiff = diff;
        best = value.toDouble();
      }
    }
    return best;
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  TEMPERATURE API  — CropO backend (cropoappapis.up.railway.app)
//  GET /current-temperature?lat=&lon=   → hourly today (24 points)
//  GET /temperature-forecast?lat=&lon=  → 7-day daily summary
// ═══════════════════════════════════════════════════════════════════════════

class TempHourPoint {
  final String time;   // "2026-06-25T14:00"
  final double tempC;
  final int    rainPct;
  const TempHourPoint({required this.time, required this.tempC, required this.rainPct});
  factory TempHourPoint.fromJson(Map<String, dynamic> j) => TempHourPoint(
    time:    (j['time'] ?? '').toString(),
    // Hosted API may return null precipitation_probability for some hours.
    tempC:   (j['temperature_celsius'] as num?)?.toDouble() ?? 0,
    rainPct: (j['rainfall_percentage'] as num?)?.toInt() ?? 0,
  );
  // Hour label: "14:00"
  String get hourLabel => time.length >= 16 ? time.substring(11, 16) : time;
}

class TempDayForecast {
  final String date;           // "2026-06-26"
  final double avgTempC;
  final double avgRainPct;
  final double? minTempC;
  final double? maxTempC;
  final List<TempHourPoint> hourly;
  const TempDayForecast({
    required this.date, required this.avgTempC, required this.avgRainPct,
    this.minTempC, this.maxTempC, this.hourly = const [],
  });
  factory TempDayForecast.fromJson(Map<String, dynamic> j) {
    final rawHourly = j['hourly'] as List? ?? [];
    final hourly = <TempHourPoint>[];
    for (final e in rawHourly) {
      if (e is! Map) continue;
      try {
        hourly.add(TempHourPoint.fromJson(Map<String, dynamic>.from(e)));
      } catch (_) {}
    }
    final minT = (j['min_temperature_celsius'] as num?)?.toDouble();
    final maxT = (j['max_temperature_celsius'] as num?)?.toDouble();
    final avg = (j['average_temperature_celsius'] as num?)?.toDouble()
        ?? ((minT != null && maxT != null) ? (minT + maxT) / 2.0 : minT ?? maxT ?? 0);
    return TempDayForecast(
      date:       (j['date'] ?? '').toString(),
      avgTempC:   avg,
      avgRainPct: (j['average_rainfall_percentage'] as num?)?.toDouble() ?? 0,
      minTempC:   minT,
      maxTempC:   maxT,
      hourly:     hourly,
    );
  }
  // Short weekday label for 7-day bar
  String get dayLabel {
    try {
      final d = DateTime.parse(date);
      return ['Mon','Tue','Wed','Thu','Fri','Sat','Sun'][d.weekday - 1];
    } catch (_) { return date.substring(5); }
  }
}

class TempForecastResult {
  final List<TempDayForecast> days;
  const TempForecastResult({required this.days});
  // Today's hourly points (first day that has hourly data)
  List<TempHourPoint> get todayHourly =>
      days.isNotEmpty ? days.first.hourly : const [];

  /// CropO temperature closest to the current local time.
  double? get currentTemperatureC {
    final hourly = todayHourly;
    if (hourly.isEmpty) return null;
    final now = DateTime.now();
    TempHourPoint? best;
    var bestDiff = const Duration(days: 9999);
    for (final point in hourly) {
      final dt = DateTime.tryParse(point.time)?.toLocal();
      if (dt == null) continue;
      final diff = dt.difference(now).abs();
      if (diff < bestDiff) {
        bestDiff = diff;
        best = point;
      }
    }
    return best?.tempC;
  }
}

class TemperatureApi {
  // Was hardcoded directly here, completely bypassing AppEnv/.env — meant
  // switching backends required editing source instead of just the .env
  // file like every other service in this app. This is the same Railway
  // host PLOT_LAYER_BASE_URL already points at, so it reuses that value
  // rather than needing its own separate env var.
  static String get _base => AppEnv.plotLayerBaseUrl;

  static final Map<String, TempForecastResult?> _cache = {};

  static String _key(double lat, double lon) =>
      '${lat.toStringAsFixed(3)}_${lon.toStringAsFixed(3)}';

  /// Fetches both /current-temperature (today hourly + up to 7 daily rows)
  /// and /temperature-forecast (7-day daily summary) and merges them.
  ///
  /// CropO temperature endpoints require `ACCESS_TOKEN`. When that token is
  /// missing or the backend returns non-200, fall back to Open-Meteo so
  /// Weekly / Monthly / Hourly tabs still show live data instead of
  /// "unavailable".
  ///
  /// Important: hosted `/current-temperature` already returns 7 day objects
  /// in `data[]`. Older client logic only kept today's hourly and dropped
  /// days 2–7 whenever `/temperature-forecast` was missing (404), which made
  /// Weekly/Monthly look empty after language remounts re-hit the cache.
  static Future<TempForecastResult?> fetch(double lat, double lon, {bool forceRefresh = false}) async {
    final key = _key(lat, lon);
    if (!forceRefresh && _cache.containsKey(key)) {
      final cached = _cache[key];
      // Drop incomplete entries left by the old parser (today-only) so
      // Weekly/Monthly recover after language remount without app reinstall.
      if (cached != null && cached.days.length >= 2) return cached;
      _cache.remove(key);
    }
    try {
      final uriHourly = Uri.parse('$_base/current-temperature?lat=$lat&lon=$lon');
      final uriForecast = Uri.parse('$_base/temperature-forecast?lat=$lat&lon=$lon');
      final headers = AppEnv.jsonHeaders();

      final responses = await Future.wait([
        http.get(uriForecast, headers: headers).timeout(const Duration(seconds: 12)),
        http.get(uriHourly, headers: headers).timeout(const Duration(seconds: 12)),
      ]);
      final resForecast = responses[0];
      final resHourly = responses[1];

      List<TempDayForecast> days = [];

      if (resForecast.statusCode == 200) {
        try {
          final j = json.decode(resForecast.body) as Map<String, dynamic>;
          final rawDays = j['data'] as List? ?? [];
          for (final e in rawDays) {
            if (e is! Map) continue;
            try {
              final day = TempDayForecast.fromJson(Map<String, dynamic>.from(e));
              if (day.date.isNotEmpty) days.add(day);
            } catch (_) {}
          }
        } catch (_) {}
      }

      // /current-temperature returns { data: [ day, day, ... ] } with hourly
      // only on today. Parse every day so Weekly/Monthly still work when
      // /temperature-forecast is 404 on the host.
      if (resHourly.statusCode == 200) {
        final raw = json.decode(resHourly.body);
        final fromCurrent = _parseCurrentTemperaturePayload(raw);
        if (days.isEmpty) {
          days = fromCurrent.days;
        } else {
          days = _mergeDayLists(days, fromCurrent.days);
        }
        // Legacy flat hourly list with no day wrappers.
        if (days.isEmpty && fromCurrent.flatHourly.isNotEmpty) {
          final hourly = fromCurrent.flatHourly;
          final avg = hourly.map((h) => h.tempC).reduce((a, b) => a + b) / hourly.length;
          final minT = hourly.map((h) => h.tempC).reduce((a, b) => a < b ? a : b);
          final maxT = hourly.map((h) => h.tempC).reduce((a, b) => a > b ? a : b);
          final avgR = hourly.map((h) => h.rainPct.toDouble()).reduce((a, b) => a + b) / hourly.length;
          final today = DateTime.now();
          days = [TempDayForecast(
            date: '${today.year}-${today.month.toString().padLeft(2, '0')}-${today.day.toString().padLeft(2, '0')}',
            avgTempC: avg, avgRainPct: avgR, minTempC: minT, maxTempC: maxT, hourly: hourly,
          )];
        }
      }

      if (days.isEmpty) {
        final fallback = await _fetchOpenMeteoFallback(lat, lon);
        _cache[key] = fallback;
        return fallback;
      }
      final result = TempForecastResult(days: days);
      _cache[key] = result;
      return result;
    } catch (_) {
      final fallback = await _fetchOpenMeteoFallback(lat, lon);
      _cache[key] = fallback;
      return fallback;
    }
  }

  /// Parse hosted `/current-temperature` body without assuming forecast exists.
  static ({List<TempDayForecast> days, List<TempHourPoint> flatHourly})
      _parseCurrentTemperaturePayload(dynamic raw) {
    if (raw is List) {
      final hourly = <TempHourPoint>[];
      for (final e in raw) {
        if (e is! Map) continue;
        try {
          hourly.add(TempHourPoint.fromJson(Map<String, dynamic>.from(e)));
        } catch (_) {}
      }
      return (days: const <TempDayForecast>[], flatHourly: hourly);
    }
    if (raw is! Map || !raw.containsKey('data')) {
      return (days: const <TempDayForecast>[], flatHourly: const <TempHourPoint>[]);
    }
    final data = raw['data'] as List? ?? [];
    if (data.isEmpty) {
      return (days: const <TempDayForecast>[], flatHourly: const <TempHourPoint>[]);
    }

    final first = data.first;
    final looksLikeDay = first is Map &&
        (first.containsKey('date') ||
            first.containsKey('average_temperature_celsius') ||
            first.containsKey('hourly'));

    if (looksLikeDay) {
      final days = <TempDayForecast>[];
      for (final e in data) {
        if (e is! Map) continue;
        try {
          final day = TempDayForecast.fromJson(Map<String, dynamic>.from(e));
          if (day.date.isNotEmpty) days.add(day);
        } catch (_) {}
      }
      return (days: days, flatHourly: const <TempHourPoint>[]);
    }

    final hourly = <TempHourPoint>[];
    for (final e in data) {
      if (e is! Map) continue;
      try {
        hourly.add(TempHourPoint.fromJson(Map<String, dynamic>.from(e)));
      } catch (_) {}
    }
    return (days: const <TempDayForecast>[], flatHourly: hourly);
  }

  /// Prefer forecast daily rows; keep hourly / min-max from current-temperature.
  static List<TempDayForecast> _mergeDayLists(
    List<TempDayForecast> primary,
    List<TempDayForecast> secondary,
  ) {
    if (secondary.isEmpty) return primary;
    final byDate = <String, TempDayForecast>{
      for (final d in secondary) d.date: d,
    };
    final merged = <TempDayForecast>[];
    final seen = <String>{};

    for (final d in primary) {
      seen.add(d.date);
      final s = byDate[d.date];
      if (s == null) {
        merged.add(d);
        continue;
      }
      merged.add(TempDayForecast(
        date: d.date,
        avgTempC: d.avgTempC,
        avgRainPct: d.avgRainPct,
        minTempC: d.minTempC ?? s.minTempC,
        maxTempC: d.maxTempC ?? s.maxTempC,
        hourly: s.hourly.isNotEmpty ? s.hourly : d.hourly,
      ));
    }
    for (final s in secondary) {
      if (seen.contains(s.date)) continue;
      merged.add(s);
    }
    merged.sort((a, b) => a.date.compareTo(b.date));
    return merged;
  }

  /// Open-Meteo fallback for hourly + up to 16 daily points when CropO
  /// temperature APIs are unreachable / unauthenticated.
  static Future<TempForecastResult?> _fetchOpenMeteoFallback(
      double lat, double lon) async {
    try {
      final uri = Uri.parse(
        'https://api.open-meteo.com/v1/forecast'
        '?latitude=$lat&longitude=$lon'
        '&hourly=temperature_2m,precipitation_probability'
        '&daily=temperature_2m_max,temperature_2m_min,precipitation_probability_max'
        '&forecast_days=16&timezone=auto',
      );
      final res = await http.get(uri).timeout(const Duration(seconds: 15));
      if (res.statusCode != 200) return null;

      final j = json.decode(res.body) as Map<String, dynamic>;
      final daily = j['daily'] as Map<String, dynamic>?;
      final hourly = j['hourly'] as Map<String, dynamic>?;
      if (daily == null) return null;

      final dates = (daily['time'] as List?)?.cast<String>() ?? const <String>[];
      final maxT = (daily['temperature_2m_max'] as List?) ?? const [];
      final minT = (daily['temperature_2m_min'] as List?) ?? const [];
      final rain = (daily['precipitation_probability_max'] as List?) ?? const [];
      if (dates.isEmpty) return null;

      final hourlyByDate = <String, List<TempHourPoint>>{};
      if (hourly != null) {
        final times = (hourly['time'] as List?)?.cast<String>() ?? const <String>[];
        final temps = (hourly['temperature_2m'] as List?) ?? const [];
        final rains = (hourly['precipitation_probability'] as List?) ?? const [];
        for (var i = 0; i < times.length; i++) {
          final t = times[i];
          final date = t.length >= 10 ? t.substring(0, 10) : t;
          final temp = i < temps.length && temps[i] is num
              ? (temps[i] as num).toDouble()
              : null;
          if (temp == null) continue;
          final rainPct = i < rains.length && rains[i] is num
              ? (rains[i] as num).toInt()
              : 0;
          (hourlyByDate[date] ??= []).add(TempHourPoint(
            time: t,
            tempC: temp,
            rainPct: rainPct,
          ));
        }
      }

      final days = <TempDayForecast>[];
      for (var i = 0; i < dates.length; i++) {
        final date = dates[i];
        final hi = i < maxT.length && maxT[i] is num
            ? (maxT[i] as num).toDouble()
            : null;
        final lo = i < minT.length && minT[i] is num
            ? (minT[i] as num).toDouble()
            : null;
        if (hi == null && lo == null) continue;
        final avg = ((hi ?? lo!) + (lo ?? hi!)) / 2.0;
        final rainPct = i < rain.length && rain[i] is num
            ? (rain[i] as num).toDouble()
            : 0.0;
        days.add(TempDayForecast(
          date: date,
          avgTempC: avg,
          avgRainPct: rainPct,
          minTempC: lo,
          maxTempC: hi,
          hourly: hourlyByDate[date] ?? const [],
        ));
      }
      if (days.isEmpty) return null;
      return TempForecastResult(days: days);
    } catch (_) {
      return null;
    }
  }

  static void clearCache() => _cache.clear();
}
