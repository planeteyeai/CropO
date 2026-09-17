import 'package:flutter/material.dart';

import '../services/plot_layer_api.dart'
    show SoilMoistureApi, SoilMoistureDay, SoilMoistureApiException;
import 'tx.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  SOIL MOISTURE GRAPH — redesigned cross-section view (plant + roots +
//  water-fill soil column per day, horizontal scroll, selected-day detail).
//
//  All values below come from SoilMoistureApi.fetch() — the same live
//  backend endpoint already used elsewhere in this app for the MOISTURE
//  tile — no mock/sample data. Two things from the original mockup this
//  design was adapted from are NOT wired to fake numbers here, on purpose:
//   • The mockup's three depth layers (topsoil/root-zone/subsoil) assume
//     a multi-depth moisture sensor. The real API returns one moisture
//     reading per day, so the stat row below shows that reading plus
//     rainfall and evapotranspiration (all real) instead of invented
//     depth values.
//   • The mockup's "irrigation liters" event badge assumes a logged
//     irrigation amount per day. There's no such record in this API, so
//     the event badge shows rainfall (real) when it rained, or ET (real,
//     as a "how dry was the air" indicator) otherwise.
// ═══════════════════════════════════════════════════════════════════════════

/// General agronomic reference band for a crop — same spirit as the
/// static "N optimal: 250–425 kg/ha" style bands already shown elsewhere
/// in this app: a reference range, not a live per-field measurement.
class _MoistureBand {
  final double minOptimal, maxOptimal, wiltingPoint, saturationPoint;
  const _MoistureBand({
    required this.minOptimal,
    required this.maxOptimal,
    required this.wiltingPoint,
    required this.saturationPoint,
  });
}

const _defaultBand = _MoistureBand(
    minOptimal: 40, maxOptimal: 65, wiltingPoint: 22, saturationPoint: 82);

_MoistureBand _bandFor(String crop) {
  final c = crop.toLowerCase();
  if (c.contains('tomato')) {
    return const _MoistureBand(minOptimal: 40, maxOptimal: 65, wiltingPoint: 22, saturationPoint: 82);
  }
  if (c.contains('maize') || c.contains('corn')) {
    return const _MoistureBand(minOptimal: 45, maxOptimal: 70, wiltingPoint: 25, saturationPoint: 85);
  }
  if (c.contains('strawberr') || c.contains('berr')) {
    return const _MoistureBand(minOptimal: 50, maxOptimal: 72, wiltingPoint: 30, saturationPoint: 88);
  }
  if (c.contains('wheat')) {
    return const _MoistureBand(minOptimal: 35, maxOptimal: 60, wiltingPoint: 18, saturationPoint: 78);
  }
  if (c.contains('rice') || c.contains('paddy')) {
    return const _MoistureBand(minOptimal: 55, maxOptimal: 80, wiltingPoint: 35, saturationPoint: 92);
  }
  if (c.contains('cotton')) {
    return const _MoistureBand(minOptimal: 35, maxOptimal: 60, wiltingPoint: 18, saturationPoint: 78);
  }
  if (c.contains('sugarcane')) {
    return const _MoistureBand(minOptimal: 45, maxOptimal: 70, wiltingPoint: 25, saturationPoint: 85);
  }
  if (c.contains('soy')) {
    return const _MoistureBand(minOptimal: 40, maxOptimal: 65, wiltingPoint: 22, saturationPoint: 82);
  }
  if (c.contains('grape')) {
    return const _MoistureBand(minOptimal: 35, maxOptimal: 58, wiltingPoint: 20, saturationPoint: 80);
  }
  return _defaultBand;
}

class SoilMoistureGraphWidget extends StatefulWidget {
  final String plotName;
  final String crop;
  const SoilMoistureGraphWidget({
    super.key,
    required this.plotName,
    this.crop = '',
  });

  @override
  State<SoilMoistureGraphWidget> createState() => _SoilMoistureGraphWidgetState();
}

class _SoilMoistureGraphWidgetState extends State<SoilMoistureGraphWidget> {
  bool _loading = true;
  String? _error;
  List<SoilMoistureDay> _days = const [];
  String _selectedDay = '';
  late final _MoistureBand _band = _bandFor(widget.crop);

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final result = await SoilMoistureApi.fetch(widget.plotName);
      if (!mounted) return;
      setState(() {
        _days = result.stack;
        _selectedDay = _days.isNotEmpty ? _days.last.day : '';
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = e is SoilMoistureApiException ? e.message : '$e';
        _loading = false;
      });
    }
  }

  bool _isToday(String dayStr) {
    final d = DateTime.tryParse(dayStr);
    if (d == null) return false;
    final now = DateTime.now();
    return d.year == now.year && d.month == now.month && d.day == now.day;
  }

  static const _weekdayNames = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  String _weekday(String dayStr) {
    final d = DateTime.tryParse(dayStr);
    return d == null ? '' : _weekdayNames[d.weekday - 1];
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      margin: const EdgeInsets.symmetric(vertical: 6),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        border: Border.all(color: Colors.grey.shade200),
        boxShadow: [
          BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 10, offset: const Offset(0, 4)),
        ],
      ),
      child: _loading
          ? const Padding(
              padding: EdgeInsets.symmetric(vertical: 40),
              child: Center(child: CircularProgressIndicator(color: Color(0xFF2563EB))),
            )
          : _error != null
              ? Padding(
                  padding: const EdgeInsets.all(20),
                  child: Column(children: [
                    Icon(Icons.cloud_off_rounded, color: Colors.grey.shade400, size: 28),
                    const SizedBox(height: 8),
                    TX('Could not load soil moisture data',
                        style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Colors.grey.shade600)),
                    const SizedBox(height: 10),
                    GestureDetector(
                      onTap: () { setState(() => _loading = true); _load(); },
                      child: TX('Retry', style: const TextStyle(
                          fontSize: 13, fontWeight: FontWeight.w800, color: Color(0xFF2563EB))),
                    ),
                  ]),
                )
              : _days.isEmpty
                  ? Padding(
                      padding: const EdgeInsets.all(24),
                      child: TX('No soil moisture readings yet for this plot',
                          style: TextStyle(fontSize: 13, color: Colors.grey.shade500)),
                    )
                  : _buildLoaded(),
    );
  }

  Widget _buildLoaded() {
    final today = _days.firstWhere((d) => _isToday(d.day), orElse: () => _days.last);
    final selected = _days.firstWhere((d) => d.day == _selectedDay, orElse: () => today);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeader(today),
        _buildLegend(),
        const Divider(height: 1, color: Color(0xFFF1F5F9)),
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 16),
          child: Row(children: _days.map((day) => _buildDayCard(day)).toList()),
        ),
        _buildDayDetailCard(selected),
      ],
    );
  }

  Widget _buildDayCard(SoilMoistureDay day) {
    final isSelected = day.day == _selectedDay;
    final inOptimal = day.soilMoisture >= _band.minOptimal && day.soilMoisture <= _band.maxOptimal;

    return GestureDetector(
      onTap: () => setState(() => _selectedDay = day.day),
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 200),
        width: 76,
        margin: const EdgeInsets.only(right: 8),
        decoration: BoxDecoration(
          color: isSelected ? const Color(0xFFEFF6FF) : const Color(0xFFF8FAFC),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(
            color: isSelected ? const Color(0xFF2563EB) : Colors.grey.shade300,
            width: isSelected ? 2 : 1,
          ),
        ),
        child: Column(children: [
          _buildEventBadge(day),
          _buildSoilColumn(day),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
            decoration: BoxDecoration(
              color: isSelected ? const Color(0xFF2563EB) : Colors.white,
              borderRadius: const BorderRadius.vertical(bottom: Radius.circular(12)),
            ),
            child: Column(children: [
              Text('${tr(day.shortLabel)}${_weekday(day.day).isNotEmpty ? ' · ${tr(_weekday(day.day))}' : ''}',
                  style: TextStyle(fontSize: 10, color: isSelected ? Colors.white70 : Colors.grey.shade600)),
              const SizedBox(height: 2),
              Text(tr('${day.soilMoisture.toInt()}%'), style: TextStyle(
                  fontSize: 14, fontWeight: FontWeight.bold,
                  color: isSelected ? Colors.white : (inOptimal ? const Color(0xFF2563EB) : const Color(0xFFD97706)))),
            ]),
          ),
        ]),
      ),
    );
  }

  Widget _buildHeader(SoilMoistureDay today) {
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
        Row(children: [
          Container(
            width: 36, height: 36,
            decoration: BoxDecoration(color: const Color(0xFFEFF6FF), borderRadius: BorderRadius.circular(10)),
            child: const Icon(Icons.water_drop, color: Color(0xFF2563EB), size: 20),
          ),
          const SizedBox(width: 10),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            TX('Root-Zone Moisture', style: const TextStyle(fontSize: 15, fontWeight: FontWeight.bold, color: Color(0xFF0F172A))),
            Text('${tr('Last 7 Days')}${widget.crop.isNotEmpty ? ' · ${tr(widget.crop)}' : ''}',
                style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
          ]),
        ]),
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          TX('Today', style: TextStyle(fontSize: 10, color: Colors.grey.shade500, fontWeight: FontWeight.w600)),
          Text(tr('${today.soilMoisture.toInt()}%'),
              style: const TextStyle(fontSize: 18, fontWeight: FontWeight.bold, color: Color(0xFF2563EB))),
        ]),
      ]),
    );
  }

  Widget _buildLegend() {
    return Container(
      color: const Color(0xFFF8FAFC),
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
      child: Row(children: [
        Container(width: 8, height: 8, decoration: const BoxDecoration(color: Color(0xFF10B981), shape: BoxShape.circle)),
        const SizedBox(width: 4),
        Text('${tr('Optimal')} ${tr('(${_band.minOptimal.toInt()}-${_band.maxOptimal.toInt()}%)')}',
            style: const TextStyle(fontSize: 11, color: Color(0xFF334155))),
        const Spacer(),
        Container(width: 8, height: 8, decoration: const BoxDecoration(color: Color(0xFFF59E0B), shape: BoxShape.circle)),
        const SizedBox(width: 4),
        Text('${tr('Dry')} ${tr('(<${_band.wiltingPoint.toInt()}%)')}', style: const TextStyle(fontSize: 11, color: Color(0xFF334155))),
      ]),
    );
  }

  /// Rain, if any fell that day — otherwise evapotranspiration, as a
  /// rough "how much moisture the air pulled out" indicator. Both are
  /// real per-day values from the same API response; nothing invented.
  Widget _buildEventBadge(SoilMoistureDay day) {
    String label;
    IconData icon;
    Color iconColor;
    if (day.rainfallMm > 0) {
      label = '${tr('${day.rainfallMm.toStringAsFixed(0)}')}${tr('mm')}';
      icon = Icons.grain;
      iconColor = const Color(0xFF0284C7);
    } else {
      label = '${tr('${day.etMeanMm.toStringAsFixed(1)}')}${tr('mm')}';
      icon = Icons.wb_sunny_outlined;
      iconColor = const Color(0xFFD97706);
    }
    return Container(
      padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 6),
      child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
        Icon(icon, size: 12, color: iconColor),
        const SizedBox(width: 2),
        Text(label, style: TextStyle(fontSize: 10, color: Colors.grey.shade700, fontWeight: FontWeight.bold)),
      ]),
    );
  }

  Widget _buildSoilColumn(SoilMoistureDay day) {
    final moisture = day.soilMoisture;
    final isDry = moisture < _band.minOptimal;

    return Container(
      height: 180,
      width: double.infinity,
      color: const Color(0xFFF0F9FF),
      child: Stack(children: [
        Positioned(
          top: 0, left: 0, right: 0, height: 75,
          child: CustomPaint(painter: _PlantAboveGroundPainter(isDry: isDry)),
        ),
        Positioned(top: 75, left: 0, right: 0, height: 2, child: Container(color: const Color(0xFF44403C))),
        Positioned(
          top: 77, left: 0, right: 0, bottom: 0,
          child: Container(
            color: const Color(0xFFA87853),
            child: Stack(children: [
              Align(
                alignment: Alignment.bottomCenter,
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 500),
                  curve: Curves.easeOut,
                  height: 103 * (moisture.clamp(10, 100) / 100),
                  width: double.infinity,
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter, end: Alignment.bottomCenter,
                      colors: [Color(0xFF60A5FA), Color(0xFF1D4ED8)],
                    ),
                  ),
                ),
              ),
              const Positioned.fill(child: CustomPaint(painter: _RootSystemPainter())),
            ]),
          ),
        ),
      ]),
    );
  }

  Widget _buildDayDetailCard(SoilMoistureDay day) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: const BoxDecoration(color: Color(0xFFF8FAFC), borderRadius: BorderRadius.vertical(bottom: Radius.circular(20))),
      child: Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
        _buildStatPill('Soil Moisture', '${tr('${day.soilMoisture.toInt()}')}%', isPrimary: true),
        _buildStatPill('Rainfall', '${tr('${day.rainfallMm.toStringAsFixed(1)}')} ${tr('mm')}'),
        _buildStatPill('Evapotranspiration', '${tr('${day.etMeanMm.toStringAsFixed(1)}')} ${tr('mm')}'),
      ]),
    );
  }

  Widget _buildStatPill(String title, String value, {bool isPrimary = false}) {
    return Column(children: [
      TX(title, style: TextStyle(fontSize: 10, color: Colors.grey.shade600)),
      const SizedBox(height: 2),
      Text(value, style: TextStyle(
          fontSize: 13, fontWeight: FontWeight.bold,
          color: isPrimary ? const Color(0xFF2563EB) : const Color(0xFF0F172A))),
    ]);
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  CUSTOM PAINTERS — plant above ground + root system below. Pure visual,
//  the only data dependency is whether today counts as "dry" for this
//  crop's reference band, which nudges the leaf color slightly.
// ═══════════════════════════════════════════════════════════════════════════
class _PlantAboveGroundPainter extends CustomPainter {
  final bool isDry;
  const _PlantAboveGroundPainter({required this.isDry});

  @override
  void paint(Canvas canvas, Size size) {
    final leafColor = isDry ? const Color(0xFF84CC16) : const Color(0xFF16A34A);

    final stemPaint = Paint()
      ..color = const Color(0xFF15803D)
      ..strokeWidth = 3.0
      ..style = PaintingStyle.stroke;
    final leafPaint = Paint()..color = leafColor..style = PaintingStyle.fill;
    final flowerPaint = Paint()..color = const Color(0xFFF59E0B)..style = PaintingStyle.fill;

    final cx = size.width / 2;
    final bottomY = size.height;

    final path = Path();
    path.moveTo(cx, bottomY);
    path.cubicTo(cx, bottomY - 30, isDry ? cx - 6 : cx, bottomY - 50, cx, 18);
    canvas.drawPath(path, stemPaint);

    canvas.drawOval(Rect.fromLTWH(cx - 22, bottomY - 35, 18, 9), leafPaint);
    canvas.drawOval(Rect.fromLTWH(cx + 4, bottomY - 35, 18, 9), leafPaint);
    canvas.drawOval(Rect.fromLTWH(cx - 20, bottomY - 52, 16, 8), leafPaint);
    canvas.drawOval(Rect.fromLTWH(cx + 4, bottomY - 52, 16, 8), leafPaint);

    canvas.drawCircle(Offset(cx, 16), 5.5, flowerPaint);
    canvas.drawCircle(Offset(cx, 16), 2.5, Paint()..color = const Color(0xFFFEF08A));
  }

  @override
  bool shouldRepaint(covariant _PlantAboveGroundPainter oldDelegate) => oldDelegate.isDry != isDry;
}

class _RootSystemPainter extends CustomPainter {
  const _RootSystemPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final rootPaint = Paint()
      ..color = const Color(0xFF3E2723)
      ..strokeWidth = 1.8
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round;

    final cx = size.width / 2;

    canvas.drawLine(Offset(cx, 0), Offset(cx, size.height * 0.7), rootPaint);
    canvas.drawLine(Offset(cx, 15), Offset(cx - 18, 32), rootPaint);
    canvas.drawLine(Offset(cx, 22), Offset(cx + 18, 40), rootPaint);
    canvas.drawLine(Offset(cx, 38), Offset(cx - 24, 60), rootPaint);
    canvas.drawLine(Offset(cx, 44), Offset(cx + 22, 68), rootPaint);

    final nodePaint = Paint()..color = const Color(0xFF38BDF8);
    canvas.drawCircle(Offset(cx - 18, 32), 2.0, nodePaint);
    canvas.drawCircle(Offset(cx + 18, 40), 2.0, nodePaint);
    canvas.drawCircle(Offset(cx - 24, 60), 2.0, nodePaint);
  }

  @override
  bool shouldRepaint(covariant CustomPainter oldDelegate) => false;
}
