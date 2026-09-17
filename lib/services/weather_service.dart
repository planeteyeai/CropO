import 'dart:convert';
import 'dart:math' as math;
import 'package:http/http.dart' as http;

import '../config/app_env.dart';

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

  /// Estimated solar irradiance for display purposes — modeled from time-of-day
  /// (sine curve between ~6am and ~7pm, peaking near solar noon) and reduced by
  /// cloud cover. Not a measured sensor value; OpenWeatherMap doesn't provide one.
  double get solarRadiationWm2 {
    final now = DateTime.now();
    final hourFraction = now.hour + now.minute / 60.0;
    if (!isDay || hourFraction < 6 || hourFraction > 19) return 0.0;
    const dayLength = 13.0; // 6am to 7pm
    final t = ((hourFraction - 6) / dayLength).clamp(0.0, 1.0);
    final clearSky = 950.0 * math.sin(math.pi * t).clamp(0.0, 1.0);
    final cloudFactor = 1 - (cloudCoverPct.clamp(0, 100) / 100) * 0.75;
    return (clearSky * cloudFactor).clamp(0.0, 1200.0);
  }

  String get solarRadiationLabel => '${solarRadiationWm2.toStringAsFixed(1)} W/m\u00b2';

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

  static Future<WeatherData?> fetchByCoords(double lat, double lon) async {
    final key = _coordKey(lat, lon);
    if (_cache.containsKey(key)) return _cache[key];

    final apiKey = AppEnv.openWeatherApiKey;
    if (apiKey.isEmpty) {
      final mock = mockForNow(windDeg: ((lat + lon) * 37) % 360);
      _cache[key] = mock;
      return mock;
    }
    try {
      final uri = Uri.parse(
          '$_baseUrl/weather?lat=$lat&lon=$lon&appid=$apiKey');
      final res = await http.get(uri).timeout(const Duration(seconds: 10));
      if (res.statusCode == 200) {
        final data = WeatherData.fromJson(json.decode(res.body));
        _cache[key] = data;
        return data;
      }
      final mock = mockForNow();
      _cache[key] = mock;
      return mock;
    } catch (_) {
      final mock = mockForNow();
      _cache[key] = mock;
      return mock;
    }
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
    time:    j['time']                as String,
    tempC:   (j['temperature_celsius'] as num).toDouble(),
    rainPct: (j['rainfall_percentage'] as num).toInt(),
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
    return TempDayForecast(
      date:       j['date']                          as String,
      avgTempC:   (j['average_temperature_celsius']  as num).toDouble(),
      avgRainPct: (j['average_rainfall_percentage']  as num).toDouble(),
      minTempC:   (j['min_temperature_celsius']       as num?)?.toDouble(),
      maxTempC:   (j['max_temperature_celsius']       as num?)?.toDouble(),
      hourly:     rawHourly.map((e) => TempHourPoint.fromJson(e as Map<String, dynamic>)).toList(),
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

  /// Fetches both /current-temperature (today hourly) and
  /// /temperature-forecast (7-day) and merges them.
  static Future<TempForecastResult?> fetch(double lat, double lon) async {
    final key = _key(lat, lon);
    if (_cache.containsKey(key)) return _cache[key];
    try {
      // 1. Hourly today
      final uriHourly = Uri.parse('$_base/current-temperature?lat=$lat&lon=$lon');
      final resForecast = await http.get(
        Uri.parse('$_base/temperature-forecast?lat=$lat&lon=$lon'),
      ).timeout(const Duration(seconds: 12));

      List<TempDayForecast> days = [];

      if (resForecast.statusCode == 200) {
        final j = json.decode(resForecast.body) as Map<String, dynamic>;
        final rawDays = j['data'] as List? ?? [];
        days = rawDays
            .map((e) => TempDayForecast.fromJson(e as Map<String, dynamic>))
            .toList();
      }

      // 2. Hourly for today — inject into first day
      final resHourly = await http.get(uriHourly)
          .timeout(const Duration(seconds: 10));
      if (resHourly.statusCode == 200) {
        final raw = json.decode(resHourly.body);
        List<TempHourPoint> hourly = [];
        // Response may be a list directly or a map with 'data'
        if (raw is List) {
          hourly = raw.map((e) => TempHourPoint.fromJson(e as Map<String, dynamic>)).toList();
        } else if (raw is Map && raw.containsKey('data')) {
          final data = raw['data'] as List? ?? [];
          // First element may be a day object with 'hourly' key
          if (data.isNotEmpty && (data.first as Map).containsKey('hourly')) {
            final firstDay = data.first as Map<String, dynamic>;
            hourly = (firstDay['hourly'] as List? ?? [])
                .map((e) => TempHourPoint.fromJson(e as Map<String, dynamic>))
                .toList();
          } else {
            hourly = data.map((e) => TempHourPoint.fromJson(e as Map<String, dynamic>)).toList();
          }
        }
        if (hourly.isNotEmpty && days.isNotEmpty) {
          // Replace first day's hourly with live data
          days[0] = TempDayForecast(
            date:       days[0].date,
            avgTempC:   days[0].avgTempC,
            avgRainPct: days[0].avgRainPct,
            minTempC:   days[0].minTempC,
            maxTempC:   days[0].maxTempC,
            hourly:     hourly,
          );
        } else if (hourly.isNotEmpty) {
          // No forecast yet — create a day from hourly only
          final avg = hourly.map((h) => h.tempC).reduce((a, b) => a + b) / hourly.length;
          final minT = hourly.map((h) => h.tempC).reduce((a, b) => a < b ? a : b);
          final maxT = hourly.map((h) => h.tempC).reduce((a, b) => a > b ? a : b);
          final avgR = hourly.map((h) => h.rainPct.toDouble()).reduce((a, b) => a + b) / hourly.length;
          final today = DateTime.now();
          days = [TempDayForecast(
            date: '${today.year}-${today.month.toString().padLeft(2,'0')}-${today.day.toString().padLeft(2,'0')}',
            avgTempC: avg, avgRainPct: avgR, minTempC: minT, maxTempC: maxT, hourly: hourly,
          )];
        }
      }

      if (days.isEmpty) { _cache[key] = null; return null; }
      final result = TempForecastResult(days: days);
      _cache[key] = result;
      return result;
    } catch (e) {
      _cache[key] = null;
      return null;
    }
  }

  static void clearCache() => _cache.clear();
}
