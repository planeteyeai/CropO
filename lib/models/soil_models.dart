/// 5-tier status, based on where the real value sits relative to
/// [SoilMetric.optimalMin]/[optimalMax] — not just "higher is better":
/// a value can be too LOW or too HIGH of the optimal band.
enum MetricStatus { optimal, low, criticalLow, high, excessive }

class SoilMetric {
  final String id;
  final String name;
  final String code;
  final String symbol;
  final double value;
  final String unit;
  final double optimalMin;
  final double optimalMax;
  final MetricStatus status;
  final String trend;       // 'up' | 'down' | 'steady'
  final double changeVsPrevious; // change vs the previous reading in the trend history (NOT 24h — see note below)
  final String description;
  final String? actionRequired;
  final List<double> history;
  final List<String> historyDates;

  const SoilMetric({
    required this.id,
    required this.name,
    required this.code,
    required this.symbol,
    required this.value,
    required this.unit,
    required this.optimalMin,
    required this.optimalMax,
    required this.status,
    required this.trend,
    required this.changeVsPrevious,
    required this.description,
    this.actionRequired,
    required this.history,
    this.historyDates = const [],
  });

  /// 1.0 = squarely in the optimal band, decaying toward 0 the further the
  /// value sits outside it in either direction. Used for the overall
  /// SoilPlot health score.
  double get score {
    if (value >= optimalMin && value <= optimalMax) return 1.0;
    if (value < optimalMin) {
      return optimalMin <= 0 ? 0.0 : (value / optimalMin).clamp(0.0, 1.0);
    }
    final over = (value - optimalMax) / optimalMax;
    return (1.0 - over).clamp(0.0, 1.0);
  }
}

class SoilPlot {
  final String id;
  final String name;
  final int number;
  final String cropType;
  final String cropStage;
  final String areaHa;
  final int healthScore;
  final String healthStatus;
  final Map<String, SoilMetric> metrics;

  const SoilPlot({
    required this.id,
    required this.name,
    required this.number,
    required this.cropType,
    required this.cropStage,
    required this.areaHa,
    required this.healthScore,
    required this.healthStatus,
    required this.metrics,
  });
}
