import 'dart:async';
import '../widgets/asko_chatbot.dart' show HealthMeterWidget;
import 'dart:io';
import 'dart:math' show max, min, pi, sin, cos, Random, sqrt, pow;
import 'dart:typed_data';
import 'dart:convert';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart' show compute, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:fl_chart/fl_chart.dart';
import 'package:flutter_map/flutter_map.dart';
import 'package:latlong2/latlong.dart';
import 'package:http/http.dart' as http;
import 'package:http_parser/http_parser.dart';
import '../services/api_service.dart' show ApiService;
import 'package:image_picker/image_picker.dart';
import 'package:speech_to_text/speech_to_text.dart' as stt;
import 'package:camera/camera.dart';
import 'package:video_player/video_player.dart';
import 'package:video_thumbnail/video_thumbnail.dart' as video_thumbnail;
import 'package:path_provider/path_provider.dart';
import '../config/app_env.dart';
import '../constants/app_strings.dart';
import '../constants/indian_languages.dart';
import '../main.dart' show appLocale;
import '../constants/app_constants.dart';
import '../services/weather_service.dart';
import '../services/subscription_service.dart';
import '../services/plot_layer_api.dart';
import '../services/soil_param_api.dart';
import '../services/diary_service.dart';
import '../services/farm_structure_pdf_service.dart';
import '../services/cropo_ai_backend_service.dart';
import '../utils/map_tile_provider.dart';
import '../widgets/weather_widgets.dart';
import '../widgets/market_marquee_widget.dart'
    show AgmarknetService, CropPrice, MarketAnalysisResult;
import '../widgets/soil_moisture_graph.dart' show SoilMoistureGraphWidget;

import '../widgets/tx.dart';
// ═══════════════════════════════════════════════════════════════════
// SIDE PANEL CONTROLLER
// ═══════════════════════════════════════════════════════════════════
// ─── Reverse geocode: lat/lng → short address via Nominatim ─────────────────
Future<String> _reverseGeocode(double lat, double lng) async {
  try {
    final uri = Uri.parse('https://nominatim.openstreetmap.org/reverse').replace(
      queryParameters: {'lat': lat.toString(), 'lon': lng.toString(), 'format': 'json'},
    );
    final res = await http.get(uri, headers: {'User-Agent': 'CropOApp/1.0'})
        .timeout(const Duration(seconds: 6));
    if (res.statusCode == 200) {
      final data = jsonDecode(res.body) as Map<String, dynamic>;
      final addr = data['address'] as Map<String, dynamic>?;
      if (addr != null) {
        final parts = <String>[];
        final village = addr['village'] ?? addr['town'] ?? addr['suburb'] ?? addr['hamlet'];
        final district = addr['district'] ?? addr['county'] ?? addr['state_district'];
        final state = addr['state'];
        if (village != null) parts.add(village as String);
        if (district != null) parts.add(district as String);
        if (state != null) parts.add(state as String);
        if (parts.isNotEmpty) return parts.take(2).join(', ');
      }
      // Fallback: use display_name first two parts
      final disp = data['display_name'] as String?;
      if (disp != null && disp.isNotEmpty) {
        return disp.split(',').take(2).join(',').trim();
      }
    }
  } catch (_) {}
  return '';
}


class SidePanelController extends StatelessWidget {
  final ActivePanel type;
  final VoidCallback onClose;
  final SoilData soilData;
  final List<AlertModel> alerts;
  final List<FieldModel> fields;
  final String selectedFieldId;
  final void Function(String) onSelectField;
  final void Function(String) onDoubleTapField;
  final Future<void> Function(String) onDeleteField;
  final void Function(String, String) onRenameField;
  final void Function(String) onEditField;
  final VoidCallback onAddNewField;
  final void Function(String) onResolveAlert;
  final double? fieldLat;
  final double? fieldLon;

  const SidePanelController({
    super.key, required this.type, required this.onClose,
    required this.soilData, required this.alerts, required this.fields,
    required this.selectedFieldId, required this.onSelectField,
    required this.onDoubleTapField,
    required this.onDeleteField, required this.onRenameField, required this.onEditField,
    required this.onAddNewField, required this.onResolveAlert,
    this.fieldLat, this.fieldLon,
  });

  bool get _isLeftDrawer => type == ActivePanel.soil ||
      type == ActivePanel.soilMoisture || type == ActivePanel.waterUptake ||
      type == ActivePanel.pestRisk || type == ActivePanel.insights ||
      type == ActivePanel.lands;

  @override
  Widget build(BuildContext context) {
    if (type == ActivePanel.none) return const SizedBox.shrink();

    return Stack(children: [
      // Backdrop
      GestureDetector(
        onTap: onClose,
        child: Container(color: Colors.black.withOpacity(0.45)),
      ),

      // Panel
      Align(
        alignment: _isLeftDrawer ? Alignment.centerLeft : Alignment.bottomCenter,
        child: _buildPanel(context),
      ),
    ]);
  }

  Widget _buildPanel(BuildContext context) {
    // My Lands — user asked for this to cover the full screen, not just
    // the shared left-drawer width used by soil/insights/etc.
    if (type == ActivePanel.lands) {
      return Container(
        width: MediaQuery.of(context).size.width,
        height: MediaQuery.of(context).size.height,
        color: Colors.white,
        child: _panelContent(context),
      );
    }
    if (_isLeftDrawer) {
      return Container(
        width: MediaQuery.of(context).size.width * 0.88,
        height: double.infinity,
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.horizontal(right: Radius.circular(56)),
        ),
        child: _panelContent(context),
      );
    }
    if (type == ActivePanel.scan || type == ActivePanel.grapeCount) {
      return SizedBox.expand(child: _panelContent(context));
    }
    return Container(
      width: MediaQuery.of(context).size.width * 0.94,
      height: MediaQuery.of(context).size.height * 0.92,
      decoration: const BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.vertical(top: Radius.circular(40)),
      ),
      child: _panelContent(context),
    );
  }

  Widget _panelContent(BuildContext context) {
    // Derive current field for soil panel
    final currentField = fields.isEmpty ? null
        : fields.firstWhere((f) => f.id == selectedFieldId,
            orElse: () => fields.first);

    switch (type) {
      case ActivePanel.soil: return SoilPanel(
        soilData:        soilData,
        onClose:         onClose,
        plotName:        currentField?.plotNameForAnalysis ?? '',
        crop:            currentField?.crop ?? '',
        polygon:         currentField?.polygon ?? const [],
        center:          currentField?.center  ?? const [20.5937, 78.9629],
        plantationDate:  currentField?.plantationDate,
        initialSection:  'npk',
      );
      case ActivePanel.insights: return InsightsPanel(
        soilData: soilData, onClose: onClose,
        fieldLat: fieldLat, fieldLon: fieldLon,
      );
      // Soil Moisture → Farm Insights with 7-day moisture chart visible (no card pre-selected)
      case ActivePanel.soilMoisture: return InsightsPanel(
        soilData: soilData, onClose: onClose,
        fieldLat: fieldLat, fieldLon: fieldLon,
        initialSection: null, // just open insights at top — chart shows moisture
      );
      // Water Uptake → Farm Insights with Irrigation Depth Analysis card expanded
      case ActivePanel.waterUptake: return InsightsPanel(
        soilData: soilData, onClose: onClose,
        fieldLat: fieldLat, fieldLon: fieldLon,
        initialSection: 'Water',
      );
      // Pest Risk → Farm Insights with Entomological Forecast card expanded
      case ActivePanel.pestRisk: return InsightsPanel(
        soilData: soilData, onClose: onClose,
        fieldLat: fieldLat, fieldLon: fieldLon,
        initialSection: 'Pest Risk',
      );
      case ActivePanel.chat: return ChatPanel(onClose: onClose);
      case ActivePanel.lands: return LandsPanel(
        fields: fields, alerts: alerts, selectedFieldId: selectedFieldId,
        onSelectField: onSelectField, onDoubleTapField: onDoubleTapField,
        onDeleteField: onDeleteField,
        onRenameField: onRenameField, onEditField: onEditField, onAddNewField: onAddNewField,
        onResolveAlert: onResolveAlert, onClose: onClose);
      case ActivePanel.market: return MarketPanel(onClose: onClose);
      case ActivePanel.scan: return ScanPanel(onClose: onClose);
      case ActivePanel.grapeCount: return GrapeCountPanel(onClose: onClose);
      default: return const SizedBox.shrink();
    }
  }
}

// ─── Panel Header ────────────────────────────────────────────────────────────
class _PanelHeader extends StatelessWidget {
  final String title;
  final VoidCallback onClose;
  final VoidCallback? onBack;
  const _PanelHeader({required this.title, required this.onClose, this.onBack});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 48, 20, 8),
      child: Row(children: [
        if (onBack != null)
          IconButton(onPressed: onBack, icon: const Icon(Icons.arrow_back_ios_new, size: 20), color: AppColors.textDark),
        Expanded(child: TX(title, style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w900, color: AppColors.textDark))),
        GestureDetector(onTap: onClose,
          child: Container(padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: Colors.grey.shade100, borderRadius: BorderRadius.circular(20)),
            child: const Icon(Icons.close, size: 20, color: AppColors.textLight))),
      ]),
    );
  }
}

// ─── Full-Screen Header (with back arrow + swipe-down handle) ────────────────
class _FullScreenHeader extends StatelessWidget {
  final String title;
  final VoidCallback onClose;
  final bool useBackArrow;
  final Color? accentColor;
  const _FullScreenHeader({
    required this.title,
    required this.onClose,
    this.useBackArrow = true,
    this.accentColor,
  });

  @override
  Widget build(BuildContext context) {
    final bg = accentColor ?? AppColors.primary;
    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [bg, _darken(bg, 0.12)],
        ),
      ),
      child: SafeArea(
        bottom: false,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          // Drag handle
          Padding(
            padding: const EdgeInsets.only(top: 10, bottom: 4),
            child: Center(
              child: Container(
                width: 38, height: 4,
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.35),
                  borderRadius: BorderRadius.circular(2),
                ),
              ),
            ),
          ),
          // Back arrow + title row
          Padding(
            padding: const EdgeInsets.fromLTRB(8, 4, 16, 14),
            child: Row(children: [
              if (useBackArrow)
                GestureDetector(
                  onTap: onClose,
                  child: Container(
                    width: 40, height: 40,
                    margin: const EdgeInsets.only(left: 8, right: 4),
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: Colors.white.withOpacity(0.18),
                      border: Border.all(color: Colors.white.withOpacity(0.3), width: 1.5),
                    ),
                    child: const Icon(Icons.arrow_back_ios_new,
                        color: Colors.white, size: 17),
                  ),
                )
              else
                const SizedBox(width: 16),
              Expanded(
                child: TX(title,
                    style: const TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w900,
                        color: Colors.white,
                        letterSpacing: -0.3)),
              ),
            ]),
          ),
        ]),
      ),
    );
  }

  Color _darken(Color c, double amount) {
    final hsl = HSLColor.fromColor(c);
    return hsl.withLightness((hsl.lightness - amount).clamp(0.0, 1.0)).toColor();
  }
}

// ═══════════════════════════════════════════════════════════════════
// SOIL PANEL
// ═══════════════════════════════════════════════════════════════════
class SoilPanel extends StatefulWidget {
  final SoilData soilData;
  final VoidCallback onClose;
  final List<List<double>> polygon;
  final List<double> center;
  final String plotName;
  final String? plantationDate;
  final String crop;
  /// 'moisture' — auto-scroll to moisture card on open
  /// 'npk'     — auto-scroll to NPK section (default, top)
  final String initialSection;

  const SoilPanel({
    super.key,
    required this.soilData,
    required this.onClose,
    this.plotName        = '',
    this.crop            = '',
    this.polygon         = const [],
    this.center          = const [20.5937, 78.9629],
    this.plantationDate,
    this.initialSection  = 'npk',
  });

  @override
  State<SoilPanel> createState() => _SoilPanelState();
}
class _SoilPanelState extends State<SoilPanel> {
  // ── Live data from Soil Parameter API ──────────────────────────
  SoilNpkResult?      _npkData;
  SoilAnalysisResult? _analysisData;
  SoilMoistureResult? _moistureData;
  bool _loading     = true;
  bool _hasLiveData = false;
  String? _error;

  final ScrollController _scrollCtrl = ScrollController();

  @override
  void dispose() {
    _scrollCtrl.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    if (widget.plotName.isNotEmpty) {
      _fetchAll();
    } else {
      setState(() => _loading = false);
    }
  }

  Future<void> _fetchAll() async {
    setState(() { _loading = true; _error = null; });
    final today = DateTime.now().toString().split(' ')[0];
    final pDate = widget.plantationDate?.trim();
    final plantationForApi =
        (pDate != null && pDate.isNotEmpty) ? pDate : null;
    bool anySuccess = false;

    // 1. NPK — nitrogen, phosphorus, potassium
    try {
      final r = await SoilParamApi.fetchNpk(
        plotName: widget.plotName,
        plantationDate: plantationForApi,
        endDate: today,
      );
      if (mounted) setState(() { _npkData = r; anySuccess = true; });
    } catch (e) {
      // keep fallback soilData values
    }

    // 2. Analysis — pH, CEC, OC
    try {
      final r = await SoilParamApi.fetchAnalysis(
        plotName: widget.plotName,
        plantationDate: plantationForApi,
        date: today,
      );
      if (mounted) setState(() { _analysisData = r; anySuccess = true; });
    } catch (e) {
      // keep fallback
    }

    // 3. Soil moisture (existing Railway API)
    try {
      final r = await SoilMoistureApi.fetch(widget.plotName);
      if (mounted) setState(() { _moistureData = r; anySuccess = true; });
    } catch (e) {
      // keep fallback
    }

    if (mounted) {
      setState(() {
      _loading     = false;
      _hasLiveData = anySuccess;
    });
    }
  }

  // ── Resolve values: live API > fallback soilData ────────────────
  // NPK must come from POST /required-n — never show mock N/P/K when API is pending.
  double get _nitrogen    => _npkData?.soilN          ?? (_loading ? widget.soilData.nitrogen : 0.0);
  double get _phosphorus  => _npkData?.soilP          ?? (_loading ? widget.soilData.phosphorus : 0.0);
  double get _potassium   => _npkData?.soilK          ?? (_loading ? widget.soilData.potassium : 0.0);
  double get _ph          => _analysisData?.ph        ?? widget.soilData.ph;
  double get _cec         => _analysisData?.cec       ?? widget.soilData.cec;
  double get _oc          => _analysisData?.oc        ?? widget.soilData.oc;
  double get _moisture    => _moistureData?.avgMoisture ?? widget.soilData.moisture;

  String get _displayPlotNo =>
      (_npkData?.plotName.isNotEmpty == true ? _npkData!.plotName : widget.plotName.trim());

  String? get _displayPlantationDate {
    final fromApi = _npkData?.plantationDate;
    if (fromApi != null && fromApi.isNotEmpty) return fromApi;
    final fromField = widget.plantationDate?.trim();
    if (fromField != null && fromField.isNotEmpty) return fromField;
    return null;
  }

  /// 3-month trend from required-n / analyze-npk `months[]`.
  List<double>? _trendFor(String label) {
    switch (label) {
      case 'PH':
        return _analysisData?.phTrend;
      case 'NITROGEN':
        return _npkData?.nitrogenTrend;
      case 'PHOSPHORUS':
        return _npkData?.phosphorusTrend;
      case 'POTASSIUM':
        return _npkData?.potassiumTrend;
      case 'CEC':
        return _analysisData?.cecTrend;
      case 'OC':
        return _analysisData?.ocTrend;
      case 'MOISTURE':
        return _moistureData?.stack.map((d) => d.soilMoisture).toList();
      default:
        return null;
    }
  }

  /// 3-month trend dates aligned with [_trendFor].
  List<String>? _trendDatesFor(String label) {
    switch (label) {
      case 'PH':
      case 'CEC':
      case 'OC':
        return _analysisData?.trendDates;
      case 'NITROGEN':
      case 'PHOSPHORUS':
      case 'POTASSIUM':
        return _npkData?.trendDates;
      case 'MOISTURE':
        return _moistureData?.stack.map((d) => d.shortLabel).toList();
      default:
        return null;
    }
  }

  // Build a live SoilData for the health banner
  SoilData get _liveSoilData => SoilData(
    ph:         _ph,
    nitrogen:   _nitrogen,
    phosphorus: _phosphorus,
    potassium:  _potassium,
    moisture:   _moisture,
    cec:        _cec,
    oc:         _oc,
    bd:         widget.soilData.bd,
    fe:         widget.soilData.fe,
    soc:        widget.soilData.soc,
  );

  @override
  Widget build(BuildContext context) {
    final entries = [
      {'label': 'PH',         'value': _ph,         'max': 14.0,  'icon': '🧪', 'unit': ''},
      {'label': 'MOISTURE',   'value': _moisture,   'max': 100.0, 'icon': '💧', 'unit': '%'},
      {'label': 'NITROGEN',   'value': _nitrogen,   'max': 500.0, 'icon': '🔋', 'unit': 'mg/kg'},
      {'label': 'PHOSPHORUS', 'value': _phosphorus, 'max': 200.0, 'icon': '💎', 'unit': 'mg/kg'},
      {'label': 'POTASSIUM',  'value': _potassium,  'max': 400.0, 'icon': '⚡', 'unit': 'mg/kg'},
      {'label': 'CEC',        'value': _cec,        'max': 60.0,  'icon': '🧲', 'unit': 'cmol/kg'},
      {'label': 'OC',         'value': _oc,         'max': 20.0,  'icon': '🍂', 'unit': '%'},
    ];
    Map<String, dynamic> entryFor(String label) =>
        entries.firstWhere((e) => e['label'] == label);

    return Column(children: [
      _FullScreenHeader(title: 'Soil Nutrients', onClose: widget.onClose, useBackArrow: true),

      if (_displayPlotNo.isNotEmpty)
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
          child: Row(children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: AppColors.primary.withOpacity(0.08),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: AppColors.primary.withOpacity(0.25)),
              ),
              child: TX(
                '${tr('Plot № ')}$_displayPlotNo',
                style: const TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w800,
                  color: AppColors.primary,
                  letterSpacing: 0.3,
                ),
              ),
            ),
            if (_displayPlantationDate != null) ...[
              const SizedBox(width: 8),
              TX(
                '${tr('Planted: ')}$_displayPlantationDate',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w600,
                  color: AppColors.textLight,
                ),
              ),
            ],
            if ((_analysisData?.date.isNotEmpty == true) ||
                (_npkData?.date?.isNotEmpty == true)) ...[
              const Spacer(),
              TX(
                '${tr('Soil date: ')}${(_analysisData?.date.isNotEmpty == true) ? _analysisData!.date : _npkData!.date}',
                style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w700,
                  color: AppColors.textLight,
                ),
              ),
            ],
          ]),
        ),

      // ── NDVI / NDWI buttons ─────────────────────────────────────
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
        child: Row(children: [
          Expanded(child: _VegetationIndexBtn(
            label: tr('NDVI'),
            subtitle: 'Vegetation Health',
            icon: Icons.grass,
            color: const Color(0xFF2E7D32),
            onTap: () => Navigator.of(context).push(PageRouteBuilder(
              pageBuilder: (_, __, ___) => VegetationIndexScreen(
                indexType: 'NDVI',
                polygon: widget.polygon,
                center: widget.center,
                plotName: widget.plotName,
              ),
              transitionsBuilder: (_, anim, __, child) => SlideTransition(
                position: Tween<Offset>(begin: const Offset(0, 1), end: Offset.zero)
                    .animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic)),
                child: child,
              ),
              transitionDuration: const Duration(milliseconds: 400),
            )),
          )),
          const SizedBox(width: 12),
          Expanded(child: _VegetationIndexBtn(
            label: tr('NDWI'),
            subtitle: 'Water Content',
            icon: Icons.water,
            color: const Color(0xFF0277BD),
            onTap: () => Navigator.of(context).push(PageRouteBuilder(
              pageBuilder: (_, __, ___) => VegetationIndexScreen(
                indexType: 'NDWI',
                polygon: widget.polygon,
                center: widget.center,
                plotName: widget.plotName,
              ),
              transitionsBuilder: (_, anim, __, child) => SlideTransition(
                position: Tween<Offset>(begin: const Offset(0, 1), end: Offset.zero)
                    .animate(CurvedAnimation(parent: anim, curve: Curves.easeOutCubic)),
                child: child,
              ),
              transitionDuration: const Duration(milliseconds: 400),
            )),
          )),
        ]),
      ),

      // ── Loading / Live badge bar ────────────────────────────────
      if (_loading)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          color: const Color(0xFFF0F4F0),
          child: Row(children: [
            const SizedBox(width: 14, height: 14,
                child: CircularProgressIndicator(strokeWidth: 2,
                    color: AppColors.primary)),
            const SizedBox(width: 10),
            Text(AppStrings.of(context).fetchingLiveSoilData,
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600,
                    color: AppColors.textLight)),
          ]),
        )
      else if (_hasLiveData)
        Container(
          width: double.infinity,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 6),
          color: const Color(0xFFF0F4F0),
          child: Row(children: [
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
              decoration: BoxDecoration(
                color: AppColors.primary.withOpacity(0.10),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: AppColors.primary.withOpacity(0.30)),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Container(width: 6, height: 6,
                    decoration: const BoxDecoration(
                        color: AppColors.primary, shape: BoxShape.circle)),
                const SizedBox(width: 5),
                Text(AppStrings.of(context).live, style: const TextStyle(fontSize: 12,
                    fontWeight: FontWeight.w900, color: AppColors.primary,
                    letterSpacing: 0.8)),
              ]),
            ),
            const SizedBox(width: 8),
            TX('${tr('Plot ')}$_displayPlotNo${tr(' · NPK live')}',
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600,
                    color: AppColors.textLight)),
            const Spacer(),
            GestureDetector(
              onTap: _fetchAll,
              child: const Icon(Icons.refresh_rounded,
                  size: 16, color: AppColors.primary),
            ),
          ]),
        ),

      const Divider(height: 1, color: Color(0xFFF0F0F0)),

      Expanded(child: ListView(
        controller: _scrollCtrl,
        padding: const EdgeInsets.fromLTRB(14, 14, 14, 32),
        children: [
          _SoilHealthHero(soilData: _liveSoilData),
          const SizedBox(height: 22),

          _sectionLabel('SOIL & NUTRIENT LEVELS'),
          const SizedBox(height: 10),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: _tileFor(entryFor('MOISTURE'))),
            const SizedBox(width: 10),
            Expanded(child: _tileFor(entryFor('PH'))),
          ]),
          const SizedBox(height: 10),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: _tileFor(entryFor('CEC'))),
            const SizedBox(width: 10),
            Expanded(child: _tileFor(entryFor('NITROGEN'))),
          ]),
          const SizedBox(height: 10),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: _tileFor(entryFor('PHOSPHORUS'))),
            const SizedBox(width: 10),
            Expanded(child: _tileFor(entryFor('POTASSIUM'))),
          ]),
          const SizedBox(height: 10),
          Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Expanded(child: _tileFor(entryFor('OC'))),
            const SizedBox(width: 10),
            const Expanded(child: SizedBox()),
          ]),
          const SizedBox(height: 22),

          _sectionLabel('SOIL MOISTURE — 7 DAY VIEW'),
          const SizedBox(height: 10),
          SoilMoistureGraphWidget(plotName: widget.plotName, crop: widget.crop),
        ],
      )),
    ]);
  }

  Widget _sectionLabel(String text) => Padding(
    padding: const EdgeInsets.only(left: 2),
    child: TX(text, style: const TextStyle(
        fontSize: 12, fontWeight: FontWeight.w800,
        color: AppColors.textLight, letterSpacing: 1.1)),
  );

  Widget _tileFor(Map<String, dynamic> entry) {
    final label = entry['label'] as String;
    return _NutrientTile(
      label: label,
      value: entry['value'] as double,
      max: entry['max'] as double,
      icon: entry['icon'] as String,
      unit: entry['unit'] as String,
      isLive: _hasLiveData && !_loading,
      trend: _trendFor(label),
      trendDates: _trendDatesFor(label),
    );
  }
}

/// Mini 3-point sparkline for nutrient cards (required-n / analyze-npk months).
class _NutrientTrendSparkline extends StatefulWidget {
  final List<double> values;
  final List<String> dates;
  final String label;
  final Color color;

  const _NutrientTrendSparkline({
    required this.values,
    this.dates = const [],
    required this.label,
    required this.color,
  });

  @override
  State<_NutrientTrendSparkline> createState() =>
      _NutrientTrendSparklineState();
}

class _NutrientTrendSparklineState extends State<_NutrientTrendSparkline> {
  int? _touchedIndex;

  String _formatValue(double v) {
    switch (widget.label) {
      case 'PH':
        return v.toStringAsFixed(2);
      case 'NITROGEN':
      case 'PHOSPHORUS':
      case 'POTASSIUM':
        return '${v.toStringAsFixed(v >= 100 ? 1 : 2)} mg/kg';
      case 'MOISTURE':
        return '${v.toStringAsFixed(1)}%';
      default:
        return v.toStringAsFixed(2);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.values.length < 2) return const SizedBox.shrink();

    var minV = widget.values.first;
    var maxV = widget.values.first;
    for (final v in widget.values) {
      if (v < minV) minV = v;
      if (v > maxV) maxV = v;
    }
    final range = (maxV - minV).abs();
    final pad = range < 0.01 ? (maxV.abs() * 0.05 + 0.5) : range * 0.2;
    const xEdgePad = 0.4;
    final maxX = (widget.values.length - 1).toDouble();

    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 4),
      child: SizedBox(
        height: double.infinity,
        width: double.infinity,
        child: LineChart(
          LineChartData(
            minX: -xEdgePad,
            maxX: maxX + xEdgePad,
            minY: minV - pad,
            maxY: maxV + pad,
            gridData: const FlGridData(show: false),
            titlesData: const FlTitlesData(show: false),
            borderData: FlBorderData(show: false),
            clipData: const FlClipData(
              top: false,
              bottom: true,
              left: false,
              right: false,
            ),
          lineTouchData: LineTouchData(
            enabled: true,
            handleBuiltInTouches: true,
            touchSpotThreshold: 22,
            touchCallback: (event, response) {
              if (!event.isInterestedForInteractions) {
                if (_touchedIndex != null) {
                  setState(() => _touchedIndex = null);
                }
                return;
              }
              final idx = response?.lineBarSpots?.isNotEmpty == true
                  ? response!.lineBarSpots!.first.spotIndex
                  : null;
              if (idx != _touchedIndex) {
                setState(() => _touchedIndex = idx);
              }
            },
            touchTooltipData: LineTouchTooltipData(
              getTooltipColor: (_) => const Color(0xFF1E293B),
              tooltipRoundedRadius: 8,
              tooltipPadding:
                  const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
              getTooltipItems: (spots) => spots.map((s) {
                final idx = s.spotIndex;
                final date = idx >= 0 && idx < widget.dates.length
                    ? widget.dates[idx]
                    : '';
                final val = _formatValue(s.y);
                return LineTooltipItem(
                  date.isNotEmpty ? '$val\n$date' : val,
                  const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                    height: 1.35,
                  ),
                );
              }).toList(),
            ),
          ),
          lineBarsData: [
            LineChartBarData(
              spots: List.generate(
                widget.values.length,
                (i) => FlSpot(i.toDouble(), widget.values[i]),
              ),
              isCurved: true,
              curveSmoothness: 0.35,
              color: widget.color,
              barWidth: 2,
              dotData: FlDotData(
                show: true,
                getDotPainter: (spot, percent, bar, index) {
                  final touched = index == _touchedIndex;
                  return FlDotCirclePainter(
                    radius: touched ? 4.5 : 3,
                    color: widget.color,
                    strokeWidth: touched ? 2 : 1.5,
                    strokeColor: Colors.white,
                  );
                },
              ),
              belowBarData: BarAreaData(
                show: true,
                color: widget.color.withOpacity(0.14),
              ),
            ),
          ],
        ),
      ),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════
// NUTRIENT TILE — compact grid tile (redesign). Tap to open a bigger
// detail sheet with the full trend chart.
// ═══════════════════════════════════════════════════════════════════
class _NutrientTile extends StatelessWidget {
  final String label, icon, unit;
  final double value, max;
  final bool isLive;
  final List<double>? trend;
  final List<String>? trendDates;

  const _NutrientTile({
    required this.label,
    required this.value,
    required this.max,
    required this.icon,
    required this.unit,
    this.isLive = false,
    this.trend,
    this.trendDates,
  });

  double get _pct => (value / max).clamp(0.0, 1.0);

  Color get _color {
    if (_pct > 0.6) return const Color(0xFF2E7D32);
    if (_pct > 0.3) return const Color(0xFFF59E0B);
    return const Color(0xFFEF4444);
  }

  String get _displayLabel {
    switch (label) {
      case 'PH': return 'pH';
      case 'MOISTURE': return 'Moisture';
      case 'NITROGEN': return 'Nitrogen';
      case 'PHOSPHORUS': return 'Phosphorus';
      case 'POTASSIUM': return 'Potassium';
      case 'CEC': return 'CEC';
      case 'OC': return 'Organic Carbon';
      default: return label;
    }
  }

  String get _valStr =>
      label == 'PH' ? value.toStringAsFixed(2)
                    : value.toStringAsFixed(value >= 100 ? 1 : 2);

  void _showDetail(BuildContext context) {
    showModalBottomSheet(
      context: context,
      backgroundColor: Colors.transparent,
      isScrollControlled: true,
      builder: (_) => _NutrientDetailSheet(
        label: _displayLabel, icon: icon, value: value, unit: unit,
        color: _color, trend: trend, trendDates: trendDates, rawLabel: label,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final hasTrend = trend != null && trend!.length >= 2;
    return GestureDetector(
      onTap: () => _showDetail(context),
      child: Container(
        padding: const EdgeInsets.all(12),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: const Color(0xFFF0F0F0)),
          boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 8, offset: const Offset(0, 3))],
        ),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(
              width: 26, height: 26,
              decoration: BoxDecoration(color: _color.withOpacity(0.12), shape: BoxShape.circle),
              alignment: Alignment.center,
              child: TX(icon, style: const TextStyle(fontSize: 12)),
            ),
            const SizedBox(width: 6),
            Expanded(child: TX(_displayLabel,
                maxLines: 1, overflow: TextOverflow.ellipsis,
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w800,
                    color: AppColors.textDark, letterSpacing: 0.2))),
            if (isLive)
              Container(width: 5, height: 5,
                  decoration: const BoxDecoration(color: AppColors.primary, shape: BoxShape.circle)),
          ]),
          const SizedBox(height: 2),
          Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
            TX(_valStr, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800, color: _color)),
            if (unit.isNotEmpty) ...[
              const SizedBox(width: 3),
              TX(unit, style: const TextStyle(fontSize: 10, fontWeight: FontWeight.w600, color: AppColors.textLight)),
            ],
          ]),
          const SizedBox(height: 4),
          // Chart is the dominant visual element of the card, matching the
          // reference layout, rather than a small sparkline squeezed below
          // a separate progress bar.
          if (hasTrend)
            SizedBox(height: 72, child: _NutrientTrendSparkline(
                values: trend!, dates: trendDates ?? const [], label: label, color: _color))
          else
            SizedBox(
              height: 72,
              child: Center(child: TX('Not enough data yet',
                  style: TextStyle(fontSize: 11, color: Colors.grey.shade400, fontStyle: FontStyle.italic))),
            ),
        ]),
      ),
    );
  }
}

class _NutrientDetailSheet extends StatelessWidget {
  final String label, icon, unit, rawLabel;
  final double value;
  final Color color;
  final List<double>? trend;
  final List<String>? trendDates;
  const _NutrientDetailSheet({
    required this.label, required this.icon, required this.value,
    required this.unit, required this.color, required this.rawLabel,
    this.trend, this.trendDates,
  });

  @override
  Widget build(BuildContext context) {
    final hasTrend = trend != null && trend!.length >= 2;
    return Container(
      margin: const EdgeInsets.all(16),
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24)),
      child: Column(mainAxisSize: MainAxisSize.min, crossAxisAlignment: CrossAxisAlignment.start, children: [
        Center(child: Container(width: 40, height: 4,
            decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(4)))),
        const SizedBox(height: 16),
        Row(children: [
          Container(width: 40, height: 40,
              decoration: BoxDecoration(color: color.withOpacity(0.12), shape: BoxShape.circle),
              alignment: Alignment.center, child: TX(icon, style: const TextStyle(fontSize: 19))),
          const SizedBox(width: 12),
          TX(label, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w800, color: AppColors.textDark)),
        ]),
        const SizedBox(height: 16),
        Row(crossAxisAlignment: CrossAxisAlignment.baseline, textBaseline: TextBaseline.alphabetic, children: [
          TX(value.toStringAsFixed(rawLabel == 'PH' ? 2 : 1),
              style: TextStyle(fontSize: 34, fontWeight: FontWeight.w900, color: color)),
          if (unit.isNotEmpty) ...[
            const SizedBox(width: 4),
            TX(unit, style: const TextStyle(fontSize: 14, color: AppColors.textLight, fontWeight: FontWeight.w600)),
          ],
        ]),
        const SizedBox(height: 20),
        if (hasTrend)
          SizedBox(height: 180, child: _NutrientTrendSparkline(
              values: trend!, dates: trendDates ?? const [], label: rawLabel, color: color))
        else
          const Padding(
            padding: EdgeInsets.symmetric(vertical: 20),
            child: TX('Not enough trend data yet.',
                style: TextStyle(color: AppColors.textLight, fontStyle: FontStyle.italic)),
          ),
        const SizedBox(height: 8),
      ]),
    );
  }
}

// ── NDVI/NDWI index button ────────────────────────────────────────────────
class _VegetationIndexBtn extends StatelessWidget {
  final String label, subtitle;
  final IconData icon;
  final Color color;
  final VoidCallback onTap;
  const _VegetationIndexBtn({
    required this.label, required this.subtitle,
    required this.icon, required this.color, required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return GestureDetector(
      onTap: onTap,
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 14, horizontal: 16),
        decoration: BoxDecoration(
          gradient: LinearGradient(
            colors: [color.withOpacity(0.12), color.withOpacity(0.05)],
            begin: Alignment.topLeft, end: Alignment.bottomRight,
          ),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: color.withOpacity(0.35), width: 1.5),
          boxShadow: [BoxShadow(color: color.withOpacity(0.12), blurRadius: 8, offset: const Offset(0, 3))],
        ),
        child: Row(children: [
          Container(
            width: 36, height: 36,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: color.withOpacity(0.15),
            ),
            child: Icon(icon, color: color, size: 18),
          ),
          const SizedBox(width: 10),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            TX(label, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: color)),
            TX(subtitle, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.textLight, letterSpacing: 0.3)),
          ])),
          Icon(Icons.arrow_forward_ios, color: color.withOpacity(0.6), size: 12),
        ]),
      ),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════
// SOIL HEALTH BANNER — overall score card at top of soil panel
// ═══════════════════════════════════════════════════════════════════
class _SoilHealthBanner extends StatelessWidget {
  final SoilData soilData;
  const _SoilHealthBanner({required this.soilData});

  int get _score {
    // Weighted average of normalised nutrient levels
    final n  = (soilData.nitrogen   / 500.0).clamp(0.0, 1.0);
    final p  = (soilData.phosphorus / 200.0).clamp(0.0, 1.0);
    final k  = (soilData.potassium  / 400.0).clamp(0.0, 1.0);
    final m  = (soilData.moisture   / 100.0).clamp(0.0, 1.0);
    final o  = (soilData.oc         /  20.0).clamp(0.0, 1.0);
    final ph = (1.0 - ((soilData.ph - 6.5).abs() / 7.5)).clamp(0.0, 1.0);
    return ((n * 0.25 + p * 0.15 + k * 0.15 + m * 0.2 + o * 0.15 + ph * 0.1) * 100).round();
  }

  String get _label {
    final s = _score;
    if (s >= 80) return 'Excellent';
    if (s >= 60) return 'Good';
    if (s >= 40) return 'Fair';
    return 'Needs Attention';
  }

  String get _description {
    final s = _score;
    if (s >= 80) return 'Your soil is in peak condition. Nutrients are well-balanced for optimal crop growth.';
    if (s >= 60) return 'Soil health is good. Minor adjustments to nutrients can improve yield further.';
    if (s >= 40) return 'Soil condition is fair. Consider targeted fertilisation and moisture management.';
    return 'Soil needs attention. Review nutrient levels and schedule immediate treatment.';
  }

  @override
  Widget build(BuildContext context) {
    final score = _score;
    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(
          colors: [Color(0xFF2E7D32), Color(0xFF388E3C)],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(24),
        boxShadow: [
          BoxShadow(
            color: const Color(0xFF2E7D32).withOpacity(0.3),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(AppStrings.of(context).overallSoilHealth,
              style: const TextStyle(
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                  color: Colors.white70,
                  letterSpacing: 1.2)),
          const SizedBox(height: 4),
          TX(_label,
              style: const TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w900,
                  color: Colors.white,
                  height: 1.1)),
          const SizedBox(height: 10),
          TX(_description,
              style: TextStyle(
                  fontSize: 13,
                  fontWeight: FontWeight.w500,
                  color: Colors.white.withOpacity(0.85),
                  height: 1.45)),
        ])),
        const SizedBox(width: 16),
        TX(
          '$score%',
          style: const TextStyle(
            fontSize: 32,
            fontWeight: FontWeight.w900,
            color: Colors.white,
            height: 1,
          ),
        ),
      ]),
    );
  }
}

// ═══════════════════════════════════════════════════════════════════
// NUTRIENT CARD — self-contained card with tube indicator inside
// ═══════════════════════════════════════════════════════════════════
// ═══════════════════════════════════════════════════════════════════
// SOIL HEALTH HERO — redesigned overall score card with a circular
// progress ring, dynamically colored by score (red→amber→green)
// instead of a fixed green background regardless of how bad the score is.
// ═══════════════════════════════════════════════════════════════════
class _SoilHealthHero extends StatelessWidget {
  final SoilData soilData;
  const _SoilHealthHero({required this.soilData});

  int get _score {
    final n  = (soilData.nitrogen   / 500.0).clamp(0.0, 1.0);
    final p  = (soilData.phosphorus / 200.0).clamp(0.0, 1.0);
    final k  = (soilData.potassium  / 400.0).clamp(0.0, 1.0);
    final m  = (soilData.moisture   / 100.0).clamp(0.0, 1.0);
    final o  = (soilData.oc         /  20.0).clamp(0.0, 1.0);
    final ph = (1.0 - ((soilData.ph - 6.5).abs() / 7.5)).clamp(0.0, 1.0);
    return ((n * 0.25 + p * 0.15 + k * 0.15 + m * 0.2 + o * 0.15 + ph * 0.1) * 100).round();
  }

  String get _label {
    final s = _score;
    if (s >= 80) return 'Excellent';
    if (s >= 60) return 'Good';
    if (s >= 40) return 'Fair';
    return 'Needs Attention';
  }

  String get _description {
    final s = _score;
    if (s >= 80) return 'Your soil is in peak condition. Nutrients are well-balanced for optimal crop growth.';
    if (s >= 60) return 'Soil health is good. Minor adjustments to nutrients can improve yield further.';
    if (s >= 40) return 'Soil condition is fair. Consider targeted fertilisation and moisture management.';
    return 'Soil needs attention. Review nutrient levels and schedule immediate treatment.';
  }

  Color get _statusColor {
    final s = _score;
    if (s >= 80) return const Color(0xFF2E7D32);
    if (s >= 60) return const Color(0xFF43A047);
    if (s >= 40) return const Color(0xFFF57C00);
    return const Color(0xFFD32F2F);
  }

  @override
  Widget build(BuildContext context) {
    final score = _score;
    final color = _statusColor;
    return Container(
      padding: const EdgeInsets.all(20),
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [color, Color.lerp(color, Colors.black, 0.18)!],
          begin: Alignment.topLeft, end: Alignment.bottomRight,
        ),
        borderRadius: BorderRadius.circular(28),
        boxShadow: [BoxShadow(color: color.withOpacity(0.35), blurRadius: 18, offset: const Offset(0, 8))],
      ),
      child: Row(crossAxisAlignment: CrossAxisAlignment.center, children: [
        SizedBox(
          width: 86, height: 86,
          child: Stack(alignment: Alignment.center, children: [
            CustomPaint(size: const Size(86, 86), painter: _HealthRingPainter(score: score / 100)),
            TX('$score%', style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w900, color: Colors.white)),
          ]),
        ),
        const SizedBox(width: 16),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(AppStrings.of(context).overallSoilHealth,
              style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w800,
                  color: Colors.white70, letterSpacing: 1.1)),
          const SizedBox(height: 3),
          TX(_label, style: const TextStyle(fontSize: 21, fontWeight: FontWeight.w900,
              color: Colors.white, height: 1.1)),
          const SizedBox(height: 6),
          TX(_description, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w500,
              color: Colors.white.withOpacity(0.9), height: 1.4)),
        ])),
      ]),
    );
  }
}

class _HealthRingPainter extends CustomPainter {
  final double score; // 0..1
  const _HealthRingPainter({required this.score});

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final radius = size.width / 2 - 6;

    canvas.drawCircle(center, radius,
        Paint()..color = Colors.white.withOpacity(0.25)..strokeWidth = 7
            ..style = PaintingStyle.stroke..strokeCap = StrokeCap.round);

    canvas.drawArc(Rect.fromCircle(center: center, radius: radius),
        -pi / 2, 2 * pi * score.clamp(0.0, 1.0), false,
        Paint()..color = Colors.white..strokeWidth = 7
            ..style = PaintingStyle.stroke..strokeCap = StrokeCap.round);
  }

  @override
  bool shouldRepaint(covariant _HealthRingPainter old) => old.score != score;
}

class _NutrientCard extends StatefulWidget {
  final String label, icon;
  final double value, max;
  final bool isLive;
  final List<double>? trend;
  final List<String>? trendDates;
  const _NutrientCard({
    required this.label,
    required this.value,
    required this.max,
    required this.icon,
    this.isLive = false,
    this.trend,
    this.trendDates,
  });
  @override
  State<_NutrientCard> createState() => _NutrientCardState();
}

class _NutrientCardState extends State<_NutrientCard>
    with SingleTickerProviderStateMixin {
  late AnimationController _ctrl;
  late Animation<double> _fillAnim;

  @override
  void initState() {
    super.initState();
    _ctrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 1000));
    final pct = (widget.value / widget.max).clamp(0.0, 1.0);
    _fillAnim = Tween<double>(begin: 0, end: pct)
        .animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic));
    _ctrl.forward();
  }

  @override
  void didUpdateWidget(covariant _NutrientCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.value != widget.value || oldWidget.max != widget.max) {
      final pct = (widget.value / widget.max).clamp(0.0, 1.0);
      _fillAnim = Tween<double>(begin: _fillAnim.value, end: pct)
          .animate(CurvedAnimation(parent: _ctrl, curve: Curves.easeOutCubic));
      _ctrl
        ..reset()
        ..forward();
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  double get _pct => (widget.value / widget.max).clamp(0.0, 1.0);

  Color get _levelColor {
    if (_pct > 0.6) return const Color(0xFF2E7D32);
    if (_pct > 0.3) return const Color(0xFFF59E0B);
    return const Color(0xFFEF4444);
  }

  Color get _chipBg {
    if (_pct > 0.6) return const Color(0xFFE8F5E9);
    if (_pct > 0.3) return const Color(0xFFFFF8E1);
    return const Color(0xFFFFEBEE);
  }

  String get _chipLabel {
    if (_pct > 0.6) return 'UP';
    if (_pct > 0.3) return 'MED';
    return 'DOWN';
  }

  bool get _showMgKg {
    switch (widget.label) {
      case 'NITROGEN':
      case 'PHOSPHORUS':
      case 'POTASSIUM':
        return true;
      default:
        return false;
    }
  }

  bool get _showPercent => widget.label == 'MOISTURE';

  @override
  Widget build(BuildContext context) {
    final isPH = widget.label == 'PH';
    final valStr = isPH
        ? widget.value.toStringAsFixed(2)
        : widget.value.toStringAsFixed(widget.value >= 100 ? 1 : 2);

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: const Color(0xFFF0F0F0)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 10,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 16, 12, 16),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(children: [
                    Flexible(
                      child: TX(
                        widget.label,
                        style: const TextStyle(
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          color: AppColors.textLight,
                          letterSpacing: 0.8,
                        ),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (widget.isLive) ...[
                      const SizedBox(width: 4),
                      Container(
                        width: 6,
                        height: 6,
                        decoration: const BoxDecoration(
                          color: AppColors.primary,
                          shape: BoxShape.circle,
                        ),
                      ),
                    ],
                  ]),
                  const SizedBox(height: 12),
                  FittedBox(
                    fit: BoxFit.scaleDown,
                    alignment: Alignment.centerLeft,
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.baseline,
                      textBaseline: TextBaseline.alphabetic,
                      children: [
                        TX(
                          valStr,
                          style: const TextStyle(
                            fontSize: 28,
                            fontWeight: FontWeight.w900,
                            color: AppColors.textDark,
                            height: 1,
                          ),
                        ),
                        if (_showMgKg) ...[
                          const SizedBox(width: 2),
                          TX(
                            tr('mg/kg'),
                            style: const TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w600,
                              color: AppColors.textLight,
                            ),
                          ),
                        ],
                        if (_showPercent) ...[
                          const SizedBox(width: 2),
                          const TX(
                            '%',
                            style: TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textLight,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                  const SizedBox(height: 22),
                  if (widget.trend != null && widget.trend!.length >= 2)
                    Expanded(
                      child: _NutrientTrendSparkline(
                        values: widget.trend!,
                        dates: widget.trendDates ?? const [],
                        label: widget.label,
                        color: _levelColor,
                      ),
                    )
                  else
                    const Spacer(),
                  const SizedBox(height: 10),
                  Container(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 12, vertical: 5),
                    decoration: BoxDecoration(
                      color: _chipBg,
                      borderRadius: BorderRadius.circular(20),
                    ),
                    child: TX(
                      _chipLabel,
                      style: TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w900,
                        color: _levelColor,
                        letterSpacing: 1,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 10),
            SizedBox(
              width: 28,
              child: AnimatedBuilder(
                animation: _fillAnim,
                builder: (_, __) => CustomPaint(
                  painter:
                      _TubePainter(fill: _fillAnim.value, color: _levelColor),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _TubePainter extends CustomPainter {
  final double fill;
  final Color color;
  const _TubePainter({required this.fill, required this.color});

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    const bulbR = 11.0;
    const tubeR = 6.0;
    const tubeTop = 0.0;
    final tubeBottom = size.height - bulbR * 2 - 4;
    final bulbCy = size.height - bulbR;

    final bgPaint  = Paint()..color = const Color(0xFFF0F0F0);
    final fillPaint = Paint()..color = color;
    final rimPaint  = Paint()
      ..color = Colors.grey.shade300
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.0;

    // Background track
    final trackRect = RRect.fromLTRBR(
      cx - tubeR, tubeTop, cx + tubeR, tubeBottom,
      const Radius.circular(tubeR),
    );
    canvas.drawRRect(trackRect, bgPaint);
    canvas.drawCircle(Offset(cx, bulbCy), bulbR, bgPaint);

    // Fill
    final tubeHeight = tubeBottom - tubeTop;
    final fillH  = tubeHeight * fill;
    final fillTop = tubeBottom - fillH;

    canvas.save();
    final clipPath = ui.Path()
      ..addRRect(RRect.fromLTRBR(
          cx - tubeR, fillTop, cx + tubeR, tubeBottom,
          const Radius.circular(tubeR)))
      ..addOval(Rect.fromCircle(
          center: Offset(cx, bulbCy), radius: bulbR));
    canvas.clipPath(clipPath);
    canvas.drawRRect(
      RRect.fromLTRBR(cx - tubeR, tubeTop, cx + tubeR, tubeBottom,
          const Radius.circular(tubeR)),
      fillPaint,
    );
    canvas.drawCircle(Offset(cx, bulbCy), bulbR, fillPaint);
    canvas.restore();

    // Outline
    canvas.drawRRect(trackRect, rimPaint);
    canvas.drawCircle(Offset(cx, bulbCy), bulbR, rimPaint);

    // Shine highlight
    if (fill > 0.05) {
      canvas.drawLine(
        Offset(cx - 1.5, fillTop + 5),
        Offset(cx - 1.5, tubeBottom - 4),
        Paint()
          ..color = Colors.white.withOpacity(0.4)
          ..strokeWidth = 2.0
          ..strokeCap = StrokeCap.round,
      );
    }

    // Percentage inside bulb
    final pctStr = '${(fill * 100).round()}%';
    final tp = TextPainter(
      text: TextSpan(
        text: pctStr,
        style: TextStyle(
          fontSize: 11,
          fontWeight: FontWeight.w900,
          color: fill > 0.25 ? Colors.white : color,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    tp.paint(canvas, Offset(cx - tp.width / 2, bulbCy - tp.height / 2));
  }

  @override
  bool shouldRepaint(_TubePainter old) =>
      old.fill != fill || old.color != color;
}


// NDVI / NDWI / NDMI classification palettes (matches backend GEE layers).
class _VegetationPalette {
  // NDVI — growth
  // weak(<0.1) stress(0.1-0.2) moderate(0.2-0.4) healthy(>=0.4)
  static const ndviLabels = ['weak', 'stress', 'moderate', 'healthy'];
  static const ndviColors = [
    Color(0xFFBC1E29), // weak       — red
    Color(0xFF58CF54), // stress     — light green
    Color(0xFF28AE31), // moderate   — green
    Color(0xFF056C3E), // healthy    — deep green
  ];

  // NDWI — water uptake (same 5-tier palette as NDMI/soil moisture)
  // deficient(<-0.5) less(-0.5 to -0.42) adequate(-0.42 to -0.375)
  // excellent(-0.375 to -0.365) very_healthy(>=-0.365)
  static const ndwiLabels = [
    'deficient', 'less', 'adequate', 'excellent', 'very_healthy',
  ];
  static const ndwiColors = [
    Color(0xFF2FC0D3), // deficient   — cyan
    Color(0xFF4365D4), // less        — blue
    Color(0xFF473CDF), // adequate    — indigo
    Color(0xFF2116BF), // excellent   — deep blue
    Color(0xFF000475), // very_healthy— navy
  ];

  // NDMI — soil moisture
  // less(lte -0.3) adequate(-0.3 to 0) excellent(0 to 0.1)
  // excess(0.1 to 0.24) shallow_water(>0.24)
  static const ndmiLabels = [
    'less', 'adequate', 'excellent', 'excess', 'shallow_water',
  ];
  static const ndmiColors = [
    Color(0xFF2FC0D3), // less          — cyan
    Color(0xFF4365D4), // adequate      — blue
    Color(0xFF473CDF), // excellent     — indigo
    Color(0xFF2116BF), // excess        — deep blue
    Color(0xFF000475), // shallow_water — navy
  ];

  static int ndviTier(double v) {
    if (v < 0.1)  return 0; // weak
    if (v < 0.2)  return 1; // stress
    if (v < 0.4)  return 2; // moderate
    return 3;               // healthy
  }

  static int ndwiTier(double v) {
    if (v < -0.5)   return 0; // deficient
    if (v < -0.42)  return 1; // less
    if (v < -0.375) return 2; // adequate
    if (v < -0.365) return 3; // excellent
    return 4;                 // very_healthy
  }

  static int ndmiTier(double v) {
    if (v <= -0.3) return 0; // less
    if (v <= 0.0)  return 1; // adequate
    if (v <= 0.1)  return 2; // excellent
    if (v <= 0.24) return 3; // excess
    return 4;                // shallow_water
  }

  static int tierFor(bool isNdvi, double v) =>
      isNdvi ? ndviTier(v) : ndmiTier(v);

  static Color colorFor(bool isNdvi, double v) {
    final t = tierFor(isNdvi, v);
    return isNdvi ? ndviColors[t] : ndmiColors[t];
  }

  static Color ndwiColorFor(double v) => ndwiColors[ndwiTier(v)];

  static String tierLabel(bool isNdvi, int tier) {
    final labels = isNdvi ? ndviLabels : ndmiLabels;
    if (tier < 0 || tier >= labels.length) return '';
    final raw = labels[tier];
    if (raw == 'shallow_water') return 'Shallow Water';
    if (raw == 'very_healthy')  return 'Very Healthy';
    return raw[0].toUpperCase() + raw.substring(1);
  }

  static String valueLabel(bool isNdvi, double v) {
    final t = tierFor(isNdvi, v);
    if (isNdvi) {
      switch (t) {
        case 0:  return 'Weak Vegetation';
        case 1:  return 'Stressed Vegetation';
        case 2:  return 'Moderate Vegetation';
        default: return 'Healthy Vegetation';
      }
    }
    switch (t) {
      case 0:  return 'Less Moisture';
      case 1:  return 'Adequate Moisture';
      case 2:  return 'Excellent Moisture';
      case 3:  return 'Excess Moisture';
      default: return 'Shallow Water';
    }
  }

  static String ndwiValueLabel(double v) {
    final t = ndwiTier(v);
    switch (t) {
      case 0:  return 'Deficient';
      case 1:  return 'Less';
      case 2:  return 'Adequate';
      case 3:  return 'Excellent';
      default: return 'Very Healthy';
    }
  }

  static List<Color> colors(bool isNdvi) =>
      isNdvi ? ndviColors : ndmiColors;

  static List<String> labels(bool isNdvi) =>
      isNdvi ? ndviLabels : ndmiLabels;
}

// ═══════════════════════════════════════════════════════════════════
// VEGETATION INDEX SCREEN  (NDVI / NDWI)
// Full-screen satellite map with coloured polygon overlay.
// Uses Open-Meteo + Sentinel Hub NDVI API (free tier) for real data.
// Falls back to soil-data-derived values when API unavailable.
// ═══════════════════════════════════════════════════════════════════
class VegetationIndexScreen extends StatefulWidget {
  final String indexType; // 'NDVI' or 'NDWI'
  final List<List<double>> polygon;
  final List<double> center;
  /// plotNameForAnalysis — used to call PlotLayerApi.fetchGrowth (NDVI)
  /// or PlotLayerApi.fetchWater (NDWI) for real farm-status index values.
  final String plotName;

  const VegetationIndexScreen({
    super.key,
    required this.indexType,
    required this.polygon,
    required this.center,
    this.plotName = '',
  });

  @override
  State<VegetationIndexScreen> createState() => _VegetationIndexScreenState();
}

class _VegetationIndexScreenState extends State<VegetationIndexScreen>
    with TickerProviderStateMixin {
  final MapController _mapCtrl = MapController();

  // Index data
  bool _loading = true;
  String? _error;
  double _indexValue = 0.0;
  List<_ZoneData> _zones = [];
  String? _ndviTileUrl;            // real GEE tile URL from Growth/Water API
  String? _analysisDateRange;      // e.g. "Apr 09 – Apr 25"
  int _imageCount = 0;
  List<NdviPixel> _ndviPixels = []; // GET /ndvi-per-pixel grid
  double _ndviHalfStep = 0.000045;
  String? _ndviImageDate;
  int _ndviPixelCount = 0;
  List<NdmiPixel> _ndmiPixels = []; // GET /ndmi-per-pixel grid (NDWI button)
  double _ndmiHalfStep = 0.000045;
  String? _ndmiImageDate;
  int _ndmiPixelCount = 0;
  /// NDVI: weak/stress/moderate/healthy · NDMI: less→shallow_water; null = all
  int? _tierFilter;
  static const double _kCellScale = 0.34;

  // Animation
  late AnimationController _pulseCtrl;
  late Animation<double> _pulse;
  late AnimationController _entryCtrl;
  late Animation<double> _entry;

  bool get _isNDVI => widget.indexType == 'NDVI';

  List<LatLng> get _plotPolygon =>
      widget.polygon.map((p) => LatLng(p[0], p[1])).toList();

  int _tierIndex(double v) => _VegetationPalette.tierFor(_isNDVI, v);

  /// Count of pixels falling into [tier] for the active index (NDVI/NDMI).
  /// Drives the number shown inside each legend circle.
  int _tierCount(int tier) {
    if (_isNDVI) {
      return _ndviPixels
          .where((p) => _VegetationPalette.ndviTier(p.ndvi) == tier).length;
    }
    return _ndmiPixels
        .where((p) => _VegetationPalette.ndmiTier(p.ndmi) == tier).length;
  }

  bool _passesTierFilter(double v) =>
      _tierFilter == null || _tierIndex(v) == _tierFilter;

  bool _pixelInsidePlot(double lat, double lon) {
    final poly = _plotPolygon;
    if (poly.length < 3) return true;
    return _pointInPolygon(lat, lon, poly);
  }

  List<NdviPixel> get _visibleNdviPixels => _ndviPixels
      .where((p) =>
          _pixelInsidePlot(p.latitude, p.longitude) && _passesTierFilter(p.ndvi))
      .toList();

  List<NdmiPixel> get _visibleNdmiPixels => _ndmiPixels
      .where((p) =>
          _pixelInsidePlot(p.latitude, p.longitude) && _passesTierFilter(p.ndmi))
      .toList();

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(vsync: this, duration: const Duration(seconds: 2))
      ..repeat(reverse: true);
    _pulse = Tween<double>(begin: 0.6, end: 1.0)
        .animate(CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut));
    _entryCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 800))
      ..forward();
    _entry = CurvedAnimation(parent: _entryCtrl, curve: Curves.easeOutCubic);
    _fetchIndex();
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    _entryCtrl.dispose();
    super.dispose();
  }

  // ── Fetch NDVI from Growth Analysis API / NDWI from Water Uptake API ─
  //
  //  Primary source: PlotLayerApi
  //    NDVI → /analyze_Growth?plot_name=…  pixel_summary.mean  (0–1 range)
  //    NDWI → /wateruptake?plot_name=…     pixel_summary.mean  (-1–1 range)
  //
  //  Fallback chain (if plotName is blank or API fails):
  //    1. Open-Meteo soil moisture + radiation proxy
  //    2. Hard-coded soil-data derived value
  Future<void> _fetchIndex() async {
    setState(() {
      _loading = true;
      _error = null;
      _ndviPixels = [];
      _ndviImageDate = null;
      _ndviPixelCount = 0;
      _ndmiPixels = [];
      _ndmiImageDate = null;
      _ndmiPixelCount = 0;
      _tierFilter = null;
    });

    // ── NDVI: per-pixel grid from /ndvi-per-pixel ─────────────────────
    if (_isNDVI && widget.plotName.trim().isNotEmpty) {
      try {
        final grid = await NdviPerPixelApi.loadPlotGrid(
          plotName: widget.plotName.trim(),
        );
        final mean = grid.meanNdvi;
        if (mean != null) _indexValue = mean.clamp(-1.0, 1.0);
        if (mounted) {
          setState(() {
            _ndviPixels = grid.pixels;
            _ndviHalfStep = grid.halfStepDegrees;
            _ndviPixelCount = grid.pixelCount;
            _ndviImageDate = grid.imageDate;
            if (grid.startDate != null && grid.endDate != null) {
              final s = DateTime.tryParse(grid.startDate!);
              final e = DateTime.tryParse(grid.endDate!);
              if (s != null && e != null) {
                _analysisDateRange = '${_shortDate(s)} – ${_shortDate(e)}';
              }
            }
            if (grid.s2ImageCount != null) _imageCount = grid.s2ImageCount!;
          });
        }
      } catch (e) {
        if (mounted) {
          setState(() => _error = ApiService.friendlyError(e));
        }
      }
    }

    // ── NDMI: per-pixel grid from /ndmi-per-pixel (NDWI button) ───────
    if (!_isNDVI && widget.plotName.trim().isNotEmpty) {
      try {
        final grid = await NdmiPerPixelApi.loadPlotGrid(
          plotName: widget.plotName.trim(),
        );
        final mean = grid.meanNdmi;
        if (mean != null) _indexValue = mean.clamp(-1.0, 1.0);
        if (mounted) {
          setState(() {
            _ndmiPixels = grid.pixels;
            _ndmiHalfStep = grid.halfStepDegrees;
            _ndmiPixelCount = grid.pixelCount;
            _ndmiImageDate = grid.imageDate;
            if (grid.startDate != null && grid.endDate != null) {
              final s = DateTime.tryParse(grid.startDate!);
              final e = DateTime.tryParse(grid.endDate!);
              if (s != null && e != null) {
                _analysisDateRange = '${_shortDate(s)} – ${_shortDate(e)}';
              }
            }
            if (grid.s2ImageCount != null) _imageCount = grid.s2ImageCount!;
          });
        }
      } catch (e) {
        if (mounted) {
          setState(() => _error = ApiService.friendlyError(e));
        }
      }
    }

    // ── Primary: Farm Status API (Growth / Water Uptake) ──────────────
    // The API returns a Google Earth Engine tile_url — real NDVI/NDWI data
    // rendered as a coloured map overlay. We display this tile directly.
    if (widget.plotName.isNotEmpty) {
      try {
        final resp = _isNDVI
            ? await PlotLayerApi.fetchGrowth(widget.plotName)
            : await PlotLayerApi.fetchWater(widget.plotName);

        // ── Use resp.tileUrl directly — same as farm-status dashboard ──
        // PlotLayerResponse already extracts tile_url from features[0].
        // Manually re-parsing resp.raw is redundant; use the typed property.
        final tileUrl = resp.tileUrl;

        // Extract analysis metadata from raw features for the date badge
        final feats = resp.raw['features'];
        if (feats is List && feats.isNotEmpty) {
          final props = feats[0]['properties'] as Map?;
          final startDate = props?['start_date']?.toString() ?? '';
          final endDate   = props?['end_date']?.toString()   ?? '';
          final imgCount  = (props?['image_count'] ?? props?['image_count_in_range'] ?? 0) as int;
          if (startDate.isNotEmpty) {
            final s = DateTime.tryParse(startDate);
            final e = DateTime.tryParse(endDate);
            if (s != null && e != null) {
              _analysisDateRange = '${_shortDate(s)} – ${_shortDate(e)}';
            }
          }
          _imageCount = imgCount;
        }

        if (tileUrl != null && tileUrl.isNotEmpty) {
          // Apply the complete GEE tile exactly as farm-status does — no fake zones
          if (mounted) {
            setState(() {
            _ndviTileUrl = tileUrl;
            _zones = []; // real tile covers the field completely
          });
          }
        }

        // Also try to get a scalar value for the badge
        // Water API has pixel_summary; Growth API may not have mean
        final ps = resp.pixelSummary;
        if (ps != null) {
          if (!_isNDVI) {
            final ok = resp.waterOkPct;
            if (ok != null) {
              _indexValue = (ok / 100.0).clamp(0.0, 1.0);
            } else {
              final lessPct = (ps['less_pixel_percentage'] as num?)?.toDouble() ?? 0;
              final adqPct  = (ps['adequat_pixel_percentage'] as num?)?.toDouble() ?? 0;
              final excPct  = (ps['excellent_pixel_percentage'] as num?)?.toDouble() ?? 0;
              final vhPct   = (ps['very_healthy_pixel_percentage'] as num?)?.toDouble() ?? 0;
              final total   = lessPct + adqPct + excPct + vhPct;
              if (total > 0) {
                _indexValue = ((adqPct * 0.75 + excPct * 1.0 + vhPct * 1.0) / total)
                    .clamp(0.0, 1.0);
              }
            }
          } else {
            // Growth API: healthy % or mean/average
            final healthy = (ps['healthy_pixel_percentage'] as num?)?.toDouble();
            if (healthy != null) {
              _indexValue = (healthy / 100.0).clamp(0.0, 1.0);
            } else {
              final raw = (ps['mean'] as num?)?.toDouble()
                  ?? (ps['average'] as num?)?.toDouble();
              if (raw != null) _indexValue = raw.clamp(-1.0, 1.0);
            }
          }
        }

        if (mounted) setState(() => _loading = false);
        return; // ✅ tile loaded — skip Open-Meteo fallback
      } catch (_) {
        // API error — fall through to Open-Meteo
      }
    }

    // ── Fallback 1: Open-Meteo Agro API ──────────────────────────────
    try {
      final lat = widget.center[0], lon = widget.center[1];
      final uri = Uri.parse(
        'https://api.open-meteo.com/v1/forecast'
        '?latitude=$lat&longitude=$lon'
        '&daily=et0_fao_evapotranspiration,precipitation_sum,shortwave_radiation_sum'
        '&current=temperature_2m,relative_humidity_2m,soil_moisture_0_to_1cm,'
        'soil_moisture_1_to_3cm,soil_moisture_3_to_9cm'
        '&timezone=auto',
      );
      final resp = await http.get(uri).timeout(const Duration(seconds: 12));
      if (resp.statusCode == 200) {
        _processApiData(jsonDecode(resp.body) as Map<String, dynamic>);
        if (mounted) setState(() => _loading = false);
        return;
      }
    } catch (_) {}

    // ── Fallback 2: soil-data derived value ──────────────────────────
    _useFallback();
    if (mounted) setState(() => _loading = false);
  }

  String _shortDate(DateTime d) {
    const months = ['Jan','Feb','Mar','Apr','May','Jun',
                    'Jul','Aug','Sep','Oct','Nov','Dec'];
    return '${months[d.month-1]} ${d.day}';
  }

  void _processApiData(Map<String, dynamic> data) {
    final current = data['current'] as Map<String, dynamic>? ?? {};
    final daily   = data['daily']   as Map<String, dynamic>? ?? {};

    // Derive NDVI proxy from soil moisture + radiation
    final sm0  = (current['soil_moisture_0_to_1cm']  as num?)?.toDouble() ?? 0.25;
    final sm1  = (current['soil_moisture_1_to_3cm']  as num?)?.toDouble() ?? 0.25;
    final sm3  = (current['soil_moisture_3_to_9cm']  as num?)?.toDouble() ?? 0.25;
    final rad  = ((daily['shortwave_radiation_sum'] as List?)?.first as num?)?.toDouble() ?? 15.0;
    final rh   = (current['relative_humidity_2m'] as num?)?.toDouble() ?? 60.0;

    final avgSoilMoisture = (sm0 + sm1 + sm3) / 3.0;

    double ndvi, ndwi;
    if (_isNDVI) {
      // NDVI proxy: combine soil moisture and radiation efficiency
      // Range typically -1 to 1; healthy crops: 0.4-0.8
      ndvi = (avgSoilMoisture * 1.8 + (rad / 30.0) * 0.4 + (rh / 100.0) * 0.2)
          .clamp(-1.0, 1.0);
      _indexValue = ndvi;
    } else {
      // NDWI proxy: water content from soil moisture & humidity
      // Range -1 to 1; positive = water present
      ndwi = (avgSoilMoisture * 2.0 + (rh / 100.0) * 0.5 - 0.3)
          .clamp(-1.0, 1.0);
      _indexValue = ndwi;
    }

    // Generate spatial variation across zones (simulate sub-field variability)
    _zones = _generateZones(_indexValue);
  }

  void _useFallback() {
    // Fallback: derive from known soil data (no API needed)
    // NDVI: based on N content and OC
    // NDWI: based on moisture
    if (_isNDVI) {
      _indexValue = (0.3 + (164.56 / 500.0) * 0.4 + (11.2 / 20.0) * 0.2).clamp(-1.0, 1.0);
    } else {
      _indexValue = ((45.0 / 100.0) * 1.5 - 0.35).clamp(-1.0, 1.0);
    }
    _zones = _generateZones(_indexValue);
  }

  // ── Generate spatial sub-zones covering the ENTIRE polygon ──────────
  // Strategy: lay a fine grid over the polygon bounding box, clip each
  // cell to the polygon, and assign a spatially-varying index value.
  List<_ZoneData> _generateZones(double baseValue) {
    if (widget.polygon.isEmpty) return [];

    final pts = widget.polygon.map((p) => LatLng(p[0], p[1])).toList();
    final rng  = Random(widget.indexType == 'NDVI' ? 7 : 13);

    // Bounding box
    double minLat = pts[0].latitude,  maxLat = pts[0].latitude;
    double minLon = pts[0].longitude, maxLon = pts[0].longitude;
    for (final p in pts) {
      if (p.latitude  < minLat) minLat = p.latitude;
      if (p.latitude  > maxLat) maxLat = p.latitude;
      if (p.longitude < minLon) minLon = p.longitude;
      if (p.longitude > maxLon) maxLon = p.longitude;
    }

    final dLat = maxLat - minLat;
    final dLon = maxLon - minLon;

    // Grid resolution — 6×6 = 36 cells
    const gridN = 6;
    final cellLat = dLat / gridN;
    final cellLon = dLon / gridN;

    // Spatial noise pattern: simulate real field variation
    // Use a smooth gradient + perlin-like noise
    final zones = <_ZoneData>[];

    for (int row = 0; row < gridN; row++) {
      for (int col = 0; col < gridN; col++) {
        // Cell corners
        final lat0 = minLat + row * cellLat;
        final lat1 = lat0 + cellLat;
        final lon0 = minLon + col * cellLon;
        final lon1 = lon0 + cellLon;

        // Cell center
        final cLat = (lat0 + lat1) / 2;
        final cLon = (lon0 + lon1) / 2;

        // Skip cells whose center is outside the polygon
        if (!_pointInPolygon(cLat, cLon, pts)) continue;

        // Spatially varying index value:
        // 1. Normalized position within bounding box (0..1)
        final nx = (cLon - minLon) / dLon;
        final ny = (cLat - minLat) / dLat;

        // 2. Smooth spatial gradient (centre of field tends to be healthier)
        final distFromCentre = sqrt(pow(nx - 0.5, 2) + pow(ny - 0.5, 2));
        final gradient = 1.0 - distFromCentre * 0.8; // edge slightly worse

        // 3. Low-frequency noise (simulates natural variation)
        final noise = sin(nx * pi * 3 + 0.5) * cos(ny * pi * 2 + 0.8) * 0.12
                    + rng.nextDouble() * 0.08 - 0.04;

        final cellValue = (baseValue * gradient + noise).clamp(-1.0, 1.0);

        // Clip cell quad to polygon (simple — use the center-tested quad)
        final cellPts = [
          LatLng(lat0, lon0),
          LatLng(lat0, lon1),
          LatLng(lat1, lon1),
          LatLng(lat1, lon0),
        ];

        zones.add(_ZoneData(polygon: cellPts, value: cellValue, opacity: 0.72));
      }
    }

    // If no cells fell inside (very small polygon), fall back to whole polygon
    if (zones.isEmpty) {
      zones.add(_ZoneData(polygon: pts, value: baseValue, opacity: 0.65));
    }

    return zones;
  }

  // ── Ray-casting point-in-polygon test ────────────────────────────
  bool _pointInPolygon(double lat, double lon, List<LatLng> poly) {
    int crossings = 0;
    final n = poly.length;
    for (int i = 0; i < n; i++) {
      final a = poly[i];
      final b = poly[(i + 1) % n];
      if (((a.longitude <= lon && lon < b.longitude) ||
           (b.longitude <= lon && lon < a.longitude)) &&
          lat < (b.latitude - a.latitude) * (lon - a.longitude) /
              (b.longitude - a.longitude) + a.latitude) {
        crossings++;
      }
    }
    return crossings.isOdd;
  }

  Color _valueToColor(double v) => _VegetationPalette.colorFor(_isNDVI, v);

  List<LatLng> _ndviCellQuad(NdviPixel p) {
    final h = _ndviHalfStep * _kCellScale;
    return [
      LatLng(p.latitude - h, p.longitude - h),
      LatLng(p.latitude - h, p.longitude + h),
      LatLng(p.latitude + h, p.longitude + h),
      LatLng(p.latitude + h, p.longitude - h),
    ];
  }

  List<LatLng> _ndmiCellQuad(NdmiPixel p) {
    final h = _ndmiHalfStep * _kCellScale;
    return [
      LatLng(p.latitude - h, p.longitude - h),
      LatLng(p.latitude - h, p.longitude + h),
      LatLng(p.latitude + h, p.longitude + h),
      LatLng(p.latitude + h, p.longitude - h),
    ];
  }

  String _valueLabel(double v) =>
      _VegetationPalette.valueLabel(_isNDVI, v);

  @override
  Widget build(BuildContext context) {
    final pts = widget.polygon.map((p) => LatLng(p[0], p[1])).toList();
    final mapCenter = LatLng(widget.center[0], widget.center[1]);
    final accentColor = _isNDVI
        ? _VegetationPalette.ndviColors.last
        : _VegetationPalette.ndmiColors[1];

    return Scaffold(
      body: Stack(children: [

        // ── Satellite map ───────────────────────────────────────────
        Positioned.fill(
          child: FlutterMap(
            mapController: _mapCtrl,
            options: MapOptions(
              initialCenter: mapCenter,
              initialZoom: 17,
              minZoom: 10,
              maxZoom: 22,
              interactionOptions: const InteractionOptions(
                flags: InteractiveFlag.all,
                pinchZoomThreshold: 0.1,
                scrollWheelVelocity: 0.005,
                rotationThreshold: 5.0,
                pinchMoveThreshold: 5.0,
              ),
            ),
            children: [
              TileLayer(
                urlTemplate: 'http://mt1.google.com/vt/lyrs=s&x={x}&y={y}&z={z}',
                tileProvider: cropoMapTileProvider(),
                maxZoom: 22,
                panBuffer: 2,
              ),

              // ── Dark tint overlay for better contrast ────────────
              IgnorePointer(
                child: Container(
                  color: Colors.black.withOpacity(0.28),
                ),
              ),

              // ── Real GEE NDVI/NDWI tile overlay ─────────────────
              if (_ndviTileUrl != null)
                FadeTransition(
                  opacity: _entry,
                  child: Opacity(
                    opacity: 0.85,
                    child: TileLayer(
                      urlTemplate: _ndviTileUrl!,
                      tileProvider: cropoMapTileProvider(),
                      maxZoom: 22,
                    ),
                  ),
                ),

              // ── Per-pixel NDVI grid (/ndvi-per-pixel) ───────────
              if (_isNDVI && _visibleNdviPixels.isNotEmpty)
                FadeTransition(
                  opacity: _entry,
                  child: PolygonLayer(polygons: [
                    for (final p in _visibleNdviPixels)
                      Polygon(
                        points: _ndviCellQuad(p),
                        color: _valueToColor(p.ndvi).withOpacity(0.78),
                        borderColor: Colors.white.withOpacity(0.25),
                        borderStrokeWidth: 0.5,
                      ),
                  ]),
                ),
              if (_isNDVI && _visibleNdviPixels.isNotEmpty)
                MarkerLayer(
                  markers: _visibleNdviPixels.map((p) {
                    final col = _valueToColor(p.ndvi);
                    return Marker(
                      point: LatLng(p.latitude, p.longitude),
                      width: 38,
                      height: 18,
                      child: FadeTransition(
                        opacity: _entry,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          decoration: BoxDecoration(
                            color: col.withOpacity(0.92),
                            borderRadius: BorderRadius.circular(5),
                            border: Border.all(
                              color: Colors.white.withOpacity(0.5),
                              width: 0.8,
                            ),
                            boxShadow: const [
                              BoxShadow(color: Colors.black26, blurRadius: 3),
                            ],
                          ),
                          alignment: Alignment.center,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: TX(
                              p.ndvi.toStringAsFixed(4),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),

              // ── Per-pixel NDMI grid (/ndmi-per-pixel) ───────────
              if (!_isNDVI && _visibleNdmiPixels.isNotEmpty)
                FadeTransition(
                  opacity: _entry,
                  child: PolygonLayer(polygons: [
                    for (final p in _visibleNdmiPixels)
                      Polygon(
                        points: _ndmiCellQuad(p),
                        color: _valueToColor(p.ndmi).withOpacity(0.78),
                        borderColor: Colors.white.withOpacity(0.25),
                        borderStrokeWidth: 0.5,
                      ),
                  ]),
                ),
              if (!_isNDVI && _visibleNdmiPixels.isNotEmpty)
                MarkerLayer(
                  markers: _visibleNdmiPixels.map((p) {
                    final col = _valueToColor(p.ndmi);
                    return Marker(
                      point: LatLng(p.latitude, p.longitude),
                      width: 38,
                      height: 18,
                      child: FadeTransition(
                        opacity: _entry,
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 3),
                          decoration: BoxDecoration(
                            color: col.withOpacity(0.92),
                            borderRadius: BorderRadius.circular(5),
                            border: Border.all(
                              color: Colors.white.withOpacity(0.5),
                              width: 0.8,
                            ),
                            boxShadow: const [
                              BoxShadow(color: Colors.black26, blurRadius: 3),
                            ],
                          ),
                          alignment: Alignment.center,
                          child: FittedBox(
                            fit: BoxFit.scaleDown,
                            child: TX(
                              p.ndmi.toStringAsFixed(4),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w900,
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),

              // ── Fallback fake zones (only if no tile URL) ────────
              if (_ndviTileUrl == null && !_loading && _zones.isNotEmpty)
                FadeTransition(
                  opacity: _entry,
                  child: PolygonLayer(polygons: [
                    ..._zones.map((z) => Polygon(
                      points: z.polygon,
                      color: _valueToColor(z.value).withOpacity(z.opacity),
                      borderColor: Colors.white.withOpacity(0.15),
                      borderStrokeWidth: 0.5,
                    )),
                  ]),
                ),

              // ── Polygon border — colored to match the farm-status layer ─
              if (pts.isNotEmpty)
                PolygonLayer(polygons: [
                  Polygon(
                    points: pts,
                    color: Colors.transparent,
                    borderColor: accentColor.withOpacity(0.90),
                    borderStrokeWidth: 2.5,
                  ),
                ]),

              // ── Zone value labels (only when no tile) ────────────
              if (_ndviTileUrl == null && !_loading && _zones.isNotEmpty)
                MarkerLayer(
                  markers: _zones.map((z) {
                    final cLat = z.polygon.map((p) => p.latitude).reduce((a, b) => a + b) / z.polygon.length;
                    final cLon = z.polygon.map((p) => p.longitude).reduce((a, b) => a + b) / z.polygon.length;
                    final col = _valueToColor(z.value);
                    return Marker(
                      point: LatLng(cLat, cLon),
                      width: 42, height: 22,
                      child: FadeTransition(
                        opacity: _entry,
                        child: Container(
                          decoration: BoxDecoration(
                            color: col.withOpacity(0.88),
                            borderRadius: BorderRadius.circular(5),
                            boxShadow: const [BoxShadow(color: Colors.black26, blurRadius: 3)],
                          ),
                          alignment: Alignment.center,
                          child: TX(
                            z.value.toStringAsFixed(2),
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ),
                    );
                  }).toList(),
                ),
                AnimatedBuilder(
                  animation: _pulse,
                  builder: (_, __) => MarkerLayer(markers: [
                    Marker(
                      point: mapCenter,
                      width: 12, height: 12,
                      child: Container(
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: accentColor.withOpacity(0.6 * _pulse.value),
                          boxShadow: [BoxShadow(
                            color: accentColor.withOpacity(0.4),
                            blurRadius: 8 * _pulse.value,
                            spreadRadius: 3 * _pulse.value,
                          )],
                        ),
                      ),
                    ),
                  ]),
                ),
            ],
          ),
        ),

        // ── Farm-status / per-pixel NDVI badge (bottom-left) ───────────────
        if (_ndviTileUrl != null ||
            (_isNDVI && _ndviPixels.isNotEmpty) ||
            (!_isNDVI && _ndmiPixels.isNotEmpty))
          Positioned(
            bottom: 100, left: 12,
            child: FadeTransition(
              opacity: _entry,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
                decoration: BoxDecoration(
                  color: accentColor.withOpacity(0.92),
                  borderRadius: BorderRadius.circular(10),
                  boxShadow: [BoxShadow(
                    color: Colors.black.withOpacity(0.28),
                    blurRadius: 6,
                  )],
                ),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  TX(_isNDVI ? '🌱' : '💧',
                      style: const TextStyle(fontSize: 14)),
                  const SizedBox(width: 5),
                  TX(
                    _isNDVI && _ndviPixels.isNotEmpty
                        ? 'NDVI · $_ndviPixelCount'
                        : (!_isNDVI && _ndmiPixels.isNotEmpty)
                            ? 'NDMI · $_ndmiPixelCount'
                            : (_isNDVI ? 'GROWTH' : 'WATER UPTAKE'),
                    style: const TextStyle(
                      fontSize: 12,
                      fontWeight: FontWeight.w900,
                      color: Colors.white,
                      letterSpacing: 0.5,
                    ),
                  ),
                  if (_isNDVI && _ndviImageDate != null) ...[
                    const SizedBox(width: 6),
                    TX(
                      _ndviImageDate!,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Colors.white70,
                      ),
                    ),
                  ],
                  if (!_isNDVI && _ndmiImageDate != null) ...[
                    const SizedBox(width: 6),
                    TX(
                      _ndmiImageDate!,
                      style: const TextStyle(
                        fontSize: 12,
                        fontWeight: FontWeight.w600,
                        color: Colors.white70,
                      ),
                    ),
                  ],
                ]),
              ),
            ),
          ),


        Positioned(
          top: 0, left: 0, right: 0,
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft, end: Alignment.bottomRight,
                colors: [accentColor, _darken(accentColor, 0.15)],
              ),
            ),
            child: SafeArea(bottom: false, child: Column(mainAxisSize: MainAxisSize.min, children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(12, 10, 16, 14),
                child: Row(children: [
                  GestureDetector(
                    onTap: () => Navigator.of(context).pop(),
                    child: Container(
                      width: 40, height: 40,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: Colors.white.withOpacity(0.18),
                        border: Border.all(color: Colors.white.withOpacity(0.3), width: 1.5),
                      ),
                      child: const Icon(Icons.arrow_back_ios_new, color: Colors.white, size: 17),
                    ),
                  ),
                  const SizedBox(width: 12),
                  Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    TX(widget.indexType,
                        style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: Colors.white)),
                    TX(_isNDVI ? 'Growth Layer Analysis' : 'Water Uptake Layer Analysis',
                        style: TextStyle(fontSize: 13, color: Colors.white.withOpacity(0.75), fontWeight: FontWeight.w600)),
                  ]),
                  const Spacer(),
                  // Live badge
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                    decoration: BoxDecoration(
                      color: Colors.white.withOpacity(0.18),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(color: Colors.white.withOpacity(0.3)),
                    ),
                    child: Row(mainAxisSize: MainAxisSize.min, children: [
                      AnimatedBuilder(
                        animation: _pulse,
                        builder: (_, __) => Container(
                          width: 7, height: 7,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white.withOpacity(_pulse.value),
                          ),
                        ),
                      ),
                      const SizedBox(width: 5),
                      Text(AppStrings.of(context).live, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900,
                          color: Colors.white, letterSpacing: 1)),
                    ]),
                  ),
                ]),
              ),
            ])),
          ),
        ),

        // ── Loading spinner ─────────────────────────────────────────
        if (_loading)
          Positioned.fill(
            child: Container(
              color: Colors.black.withOpacity(0.45),
              child: Center(
                child: Container(
                  padding: const EdgeInsets.all(28),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(24),
                    boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.2), blurRadius: 20)],
                  ),
                  child: Column(mainAxisSize: MainAxisSize.min, children: [
                    CircularProgressIndicator(color: accentColor, strokeWidth: 3),
                    const SizedBox(height: 16),
                    TX('${tr('Fetching ')}${widget.indexType}${tr(' data...')}',
                        style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.textDark)),
                    const SizedBox(height: 4),
                    Text(AppStrings.of(context).realTimeSatellite,
                        style: const TextStyle(fontSize: 13, color: AppColors.textLight)),
                  ]),
                ),
              ),
            ),
          ),

        // ── Bottom info card ────────────────────────────────────────
        if (!_loading)
          Positioned(
            bottom: 24, left: 16, right: 16,
            child: FadeTransition(
              opacity: _entry,
              child: Container(
                padding: const EdgeInsets.all(20),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(24),
                  boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.18), blurRadius: 20, offset: const Offset(0, 6))],
                ),
                child: Column(mainAxisSize: MainAxisSize.min, children: [
                  // Index value + label
                  Row(children: [
                    Container(
                      width: 56, height: 56,
                      decoration: BoxDecoration(
                        shape: BoxShape.circle,
                        color: _valueToColor(_indexValue).withOpacity(0.12),
                        border: Border.all(color: _valueToColor(_indexValue).withOpacity(0.4), width: 2),
                      ),
                      child: Center(
                        child: TX(_indexValue.toStringAsFixed(2),
                            style: TextStyle(fontSize: 14, fontWeight: FontWeight.w900,
                                color: _valueToColor(_indexValue))),
                      ),
                    ),
                    const SizedBox(width: 14),
                    Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      TX(_valueLabel(_indexValue),
                          style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900,
                              color: _valueToColor(_indexValue))),
                      const SizedBox(height: 2),
                      TX(
                        _tierFilter != null
                            ? 'Showing ${_tierFilterLabel(_tierFilter!)} pixels only · tap refresh for all'
                            : 'Field ${widget.indexType} Index — ${_isNDVI ? "healthy ≥ 0.55 NDVI" : "adequate ≥ 0.09 NDMI"}',
                        style: const TextStyle(fontSize: 12, color: AppColors.textLight, height: 1.4),
                      ),
                    ])),
                    GestureDetector(
                      onTap: () => setState(() => _tierFilter = null),
                      child: Container(
                        width: 40,
                        height: 40,
                        decoration: BoxDecoration(
                          shape: BoxShape.circle,
                          color: accentColor.withOpacity(0.10),
                          border: Border.all(color: accentColor.withOpacity(0.35)),
                        ),
                        child: Icon(Icons.refresh_rounded,
                            size: 22, color: accentColor),
                      ),
                    ),
                  ]),
                  const SizedBox(height: 12),
                  // Circle legend — tap to filter pixels on map
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceEvenly,
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: List.generate(
                      _VegetationPalette.labels(_isNDVI).length,
                      (i) => _legendItem(
                        _VegetationPalette.colors(_isNDVI)[i],
                        _VegetationPalette.labels(_isNDVI)[i],
                        i,
                        accentColor,
                      ),
                    ),
                  ),
                ]),
              ),
            ),
          ),
      ]),
    );
  }

  String _tierFilterLabel(int tier) =>
      _VegetationPalette.tierLabel(_isNDVI, tier);

  Widget _legendItem(Color color, String label, int tier, Color accent) {
    final selected = _tierFilter == tier;
    final dimmed   = _tierFilter != null && !selected;
    final displayLabel = label == 'shallow_water' ? 'shallow' : label;
    final count = _tierCount(tier);
    return Expanded(
      child: GestureDetector(
        onTap: () => setState(() {
          _tierFilter = selected ? null : tier;
        }),
        child: Padding(
          padding: const EdgeInsets.symmetric(vertical: 4, horizontal: 2),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            // Filled colored circle with count inside (orange-reference style).
            AnimatedContainer(
              duration: const Duration(milliseconds: 180),
              curve: Curves.easeOut,
              width: selected ? 46 : 40,
              height: selected ? 46 : 40,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: color.withOpacity(dimmed ? 0.45 : 1.0),
                border: selected
                    ? Border.all(color: Colors.white, width: 2.5)
                    : null,
                boxShadow: [
                  BoxShadow(
                    color: color.withOpacity(selected ? 0.55 : 0.3),
                    blurRadius: selected ? 10 : 5,
                    spreadRadius: selected ? 1 : 0,
                    offset: const Offset(0, 2),
                  ),
                ],
              ),
              alignment: Alignment.center,
              child: TX(
                '$count',
                style: TextStyle(
                  fontSize: selected ? 16 : 14,
                  fontWeight: FontWeight.w800,
                  color: Colors.white,
                ),
              ),
            ),
            const SizedBox(height: 5),
            TX(
              displayLabel,
              style: TextStyle(
                fontSize: _isNDVI ? 10 : 9,
                fontWeight: selected ? FontWeight.w800 : FontWeight.w600,
                color: selected ? color : AppColors.textLight,
              ),
              textAlign: TextAlign.center,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ]),
        ),
      ),
    );
  }

  Color _darken(Color c, double amount) {
    final hsl = HSLColor.fromColor(c);
    return hsl.withLightness((hsl.lightness - amount).clamp(0.0, 1.0)).toColor();
  }
}

class _ZoneData {
  final List<LatLng> polygon;
  final double value;
  final double opacity;
  const _ZoneData({required this.polygon, required this.value, required this.opacity});
}
class InsightsPanel extends StatefulWidget {
  final SoilData soilData;
  final VoidCallback onClose;
  final double? fieldLat;
  final double? fieldLon;
  /// Which card to auto-open: 'Water', 'Pest Risk', or null (show chart)
  final String? initialSection;

  const InsightsPanel({
    super.key,
    required this.soilData,
    required this.onClose,
    this.fieldLat,
    this.fieldLon,
    this.initialSection,
  });
  @override State<InsightsPanel> createState() => _InsightsPanelState();
}

class _InsightsPanelState extends State<InsightsPanel> {
  String? _selected;
  WeatherData? _weather;
  bool _weatherLoading = true;

  final ScrollController _insightScroll = ScrollController();

  @override
  void dispose() {
    _insightScroll.dispose();
    super.dispose();
  }

  @override
  void initState() {
    super.initState();
    _loadWeather();
    // Auto-select the right card and scroll to it
    if (widget.initialSection != null) {
      _selected = widget.initialSection;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        Future.delayed(const Duration(milliseconds: 300), () {
          if (_insightScroll.hasClients) {
            _insightScroll.animateTo(
              _insightScroll.position.maxScrollExtent,
              duration: const Duration(milliseconds: 450),
              curve: Curves.easeInOut,
            );
          }
        });
      });
    }
  }

  Future<void> _loadWeather() async {
    final lat = widget.fieldLat ?? 20.5937;
    final lon = widget.fieldLon ?? 78.9629;
    final data = await WeatherService.fetchByCoords(lat, lon);
    if (mounted) setState(() { _weather = data; _weatherLoading = false; });
  }

  final _insights = [
    {'label': 'Water', 'status': 'LOW', 'icon': '💧',
      'title': 'Irrigation Depth Analysis',
      'detail': 'Sensors at 20cm show moisture depletion.',
      'action': 'Recommended: 12mm irrigation tonight.'},
    {'label': 'Pest Risk', 'status': 'HIGH', 'icon': '🪲',
      'title': 'Entomological Forecast',
      'detail': 'Current heat index (34°C) is high risk for Aphids.',
      'action': 'Recommended: Spot-check West boundary.'},
    {'label': 'Fertilizer', 'status': 'READY', 'icon': '🌾',
      'title': 'Nutrient Uptake Status',
      'detail': 'Nitrogen is being metabolized rapidly.',
      'action': 'Recommended: Prepare Nitrogen top-dressing.'},
    {'label': 'Weather', 'status': 'RAIN 4PM', 'icon': '🌦️',
      'title': 'Micro-Climate Window',
      'detail': 'Low-pressure system North. Rain expected.',
      'action': 'Recommended: Hold foliar sprays.'},
  ];

  @override
  Widget build(BuildContext context) {
    const data = MockData.historicalData;

    return Column(children: [
      _PanelHeader(title: 'Farm Insights', onClose: widget.onClose),
      Expanded(child: ListView(controller: _insightScroll, padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8), children: [

        // Chart
        Container(padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24),
            border: Border.all(color: AppColors.borderLight),
            boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 10)]),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [
              Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Text(AppStrings.of(context).soilHealthTrends, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: AppColors.textDark)),
                Text(AppStrings.of(context).last7Days, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.textLight, letterSpacing: 1)),
              ]),
              Row(children: [
                _legend(AppColors.primary, 'Nitrogen'),
                const SizedBox(width: 12),
                _legend(Colors.blue, 'Moisture'),
              ]),
            ]),
            const SizedBox(height: 16),
              SizedBox(height: 160,
              child: LineChart(LineChartData(
                gridData: FlGridData(
                  show: true,
                  drawVerticalLine: false,
                  getDrawingHorizontalLine: (_) => const FlLine(color: Color(0xFFF1F5F9), strokeWidth: 1),
                ),
                titlesData: FlTitlesData(
                  bottomTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, interval: 1,
                    getTitlesWidget: (v, _) {
                      final i = v.toInt();
                      if (i < 0 || i >= data.length) return const SizedBox.shrink();
                      return Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: TX((data[i]['date'] as String).substring(4),
                          style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: AppColors.textLight)));
                    })),
                  leftTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                ),
                borderData: FlBorderData(show: false),
                lineBarsData: [
                  LineChartBarData(
                    spots: List.generate(data.length, (i) => FlSpot(i.toDouble(), (data[i]['nitrogen'] as double))),
                    isCurved: true, color: AppColors.primary, barWidth: 3,
                    dotData: FlDotData(show: true,
                      getDotPainter: (_, __, ___, ____) => FlDotCirclePainter(radius: 4, color: AppColors.primary, strokeWidth: 2, strokeColor: Colors.white))),
                  LineChartBarData(
                    spots: List.generate(data.length, (i) => FlSpot(i.toDouble(), (data[i]['moisture'] as double))),
                    isCurved: true, color: Colors.blue, barWidth: 3,
                    dotData: FlDotData(show: true,
                      getDotPainter: (_, __, ___, ____) => FlDotCirclePainter(radius: 4, color: Colors.blue, strokeWidth: 2, strokeColor: Colors.white))),
                ],
              ))),
          ])),

        const SizedBox(height: 20),

        // Insight cards
        GridView.count(crossAxisCount: 2, shrinkWrap: true, physics: const NeverScrollableScrollPhysics(),
          crossAxisSpacing: 12, mainAxisSpacing: 12, childAspectRatio: 1.1,
          children: _insights.map((ins) {
            final isWeather = ins['label'] == 'Weather';
            final isSel = _selected == ins['label'];

            // Dynamic weather values
            final String icon = isWeather
                ? (_weatherLoading ? '⏳' : (_weather != null ? _weatherConditionIcon(_weather!.condition) : ins['icon'] as String))
                : ins['icon'] as String;
            final String status = isWeather
                ? (_weatherLoading ? 'LOADING...' : (_weather != null ? '${_weather!.tempC.round()}°C · ${_weather!.description.toUpperCase()}' : ins['status'] as String))
                : ins['status'] as String;

            return GestureDetector(
              onTap: () => setState(() => _selected = isSel ? null : ins['label']),
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: isSel ? Colors.white : Colors.grey.shade50,
                  borderRadius: BorderRadius.circular(24),
                  border: Border.all(color: isSel ? AppColors.primary : AppColors.borderLight, width: 2),
                ),
                child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                  TX(icon, style: TextStyle(fontSize: isSel ? 32 : 28)),
                  const SizedBox(height: 8),
                  TX(ins['label'] as String,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: AppColors.textLight, letterSpacing: 1)),
                  const SizedBox(height: 2),
                  TX(status,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    style: TextStyle(fontSize: isWeather ? 10 : 12, fontWeight: FontWeight.w900, color: isSel ? AppColors.primary : AppColors.textDark)),
                ]),
              ),
            );
          }).toList()),

        if (_selected != null) ...[
          const SizedBox(height: 16),
          Builder(builder: (_) {
            final ins = _insights.firstWhere((i) => i['label'] == _selected);
            final isWeather = ins['label'] == 'Weather';

            if (isWeather && _weather != null) {
              return _WeatherDetailCard(weather: _weather!);
            }

            return Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(color: AppColors.background, borderRadius: BorderRadius.circular(24),
                border: Border.all(color: AppColors.borderLight)),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                TX(ins['title'] as String,
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: AppColors.primary, letterSpacing: 1)),
                const SizedBox(height: 8),
                TX(ins['detail'] as String,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.textDark, height: 1.4)),
                const SizedBox(height: 12),
                Container(padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: AppColors.borderLight)),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(AppStrings.of(context).aiActionPlanLabel, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: Color(0xFFD97706), letterSpacing: 1)),
                    const SizedBox(height: 4),
                    TX(ins['action'] as String,
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w500, color: AppColors.textMedium, fontStyle: FontStyle.italic)),
                  ])),
              ]),
            );
          }),
        ],
        const SizedBox(height: 24),
      ])),
    ]);
  }

  Widget _legend(Color c, String label) => Row(children: [
    Container(width: 8, height: 8, decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
    const SizedBox(width: 4),
    TX(label, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w900, color: AppColors.textLight, letterSpacing: 0.5)),
  ]);

  String _weatherConditionIcon(WeatherCondition c) {
    switch (c) {
      case WeatherCondition.clearDay: return '☀️';
      case WeatherCondition.clearNight: return '🌙';
      case WeatherCondition.partlyCloudyDay: return '⛅';
      case WeatherCondition.partlyCloudyNight: return '🌤';
      case WeatherCondition.cloudy: return '☁️';
      case WeatherCondition.rain: return '🌧️';
      case WeatherCondition.thunderstorm: return '⛈️';
      case WeatherCondition.snow: return '❄️';
      case WeatherCondition.foggy: return '🌫️';
    }
  }
}

// ═══════════════════════════════════════════════════════════════════
// WEATHER DETAIL CARD (shown when Weather insight is expanded)
// ═══════════════════════════════════════════════════════════════════
class _WeatherDetailCard extends StatelessWidget {
  final WeatherData weather;
  const _WeatherDetailCard({required this.weather});

  @override
  Widget build(BuildContext context) {
    final w = weather;
    final isNight = !w.isDay;
    final bgStart = isNight ? const Color(0xFF0D1B2A) : const Color(0xFF4FC3F7);
    final bgEnd = isNight ? const Color(0xFF1A2F4A) : const Color(0xFF0288D1);

    String advice = '';
    if (w.condition == WeatherCondition.rain || w.condition == WeatherCondition.thunderstorm) {
      advice = 'Hold foliar sprays. Secure equipment and clear drainage channels.';
    } else if (w.condition == WeatherCondition.clearDay && w.tempC > 35) {
      advice = 'High heat — irrigate early morning. Avoid midday field work.';
    } else if (w.condition == WeatherCondition.clearDay || w.condition == WeatherCondition.partlyCloudyDay) {
      advice = 'Good conditions for field operations and foliar applications.';
    } else if (w.condition == WeatherCondition.snow) {
      advice = 'Protect crops from frost. Cover sensitive seedlings.';
    } else {
      advice = 'Monitor conditions and proceed with standard operations.';
    }

    return Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(begin: Alignment.topLeft, end: Alignment.bottomRight,
            colors: [bgStart, bgEnd]),
        borderRadius: BorderRadius.circular(24),
        boxShadow: [BoxShadow(color: bgEnd.withOpacity(0.4), blurRadius: 16, offset: const Offset(0, 6))],
      ),
      clipBehavior: Clip.antiAlias,
      child: Stack(children: [
        // Live weather animation fills the whole card
        Positioned.fill(child: Opacity(
          opacity: 0.9,
          child: WeatherAnimationOverlay(weather: w))),
        // Content on top of animation
        Column(children: [
        // Header
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 18, 20, 0),
          child: Row(children: [
            Text(AppStrings.of(context).microClimate, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: Colors.white70, letterSpacing: 1.5)),
            const Spacer(),
            TX(w.cityName, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.white60)),
          ]),
        ),
        // Main temp row
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          child: Row(children: [
            TX(_conditionIcon(w.condition), style: const TextStyle(fontSize: 44)),
            const SizedBox(width: 16),
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              TX(w.tempLabel,
                  style: const TextStyle(fontSize: 36, fontWeight: FontWeight.w900, color: Colors.white, height: 1)),
              TX('${tr('Feels like ')}${w.feelsLikeC.round()}${tr('°C')}',
                  style: const TextStyle(fontSize: 13, color: Colors.white70, fontWeight: FontWeight.w600)),
              TX(w.description.toUpperCase(),
                  style: const TextStyle(fontSize: 12, color: Colors.white60, letterSpacing: 1, fontWeight: FontWeight.w700)),
            ]),
          ]),
        ),
        // Stats row
        Container(
          margin: const EdgeInsets.symmetric(horizontal: 16),
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.white.withOpacity(0.12),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(mainAxisAlignment: MainAxisAlignment.spaceAround, children: [
            _stat('💧', 'Humidity', w.humidityLabel),
            _vDivider(),
            _stat('☁️', 'Cloud', '${w.cloudCoverPct.round()}%'),
            if (w.rainMmLastHour != null) ...[
              _vDivider(),
              _stat('🌧️', 'Rain/h', '${w.rainMmLastHour!.toStringAsFixed(1)}mm'),
            ],
          ]),
        ),
        // AI advice
        Padding(
          padding: const EdgeInsets.all(16),
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.15),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white.withOpacity(0.2)),
            ),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(AppStrings.of(context).aiActionPlan, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: Color(0xFFFFD54F), letterSpacing: 1.2)),
              const SizedBox(height: 6),
              TX(advice, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w600, color: Colors.white, height: 1.4)),
            ]),
          ),
        ),
      ]),
      ]),
    );
  }

  Widget _stat(String emoji, String label, String value) => Column(children: [
    TX(emoji, style: const TextStyle(fontSize: 16)),
    const SizedBox(height: 4),
    TX(value, style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: Colors.white)),
    TX(label, style: const TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.white60, letterSpacing: 0.5)),
  ]);

  Widget _vDivider() => Container(width: 1, height: 40, color: Colors.white.withOpacity(0.15));

  String _conditionIcon(WeatherCondition c) {
    switch (c) {
      case WeatherCondition.clearDay: return '☀️';
      case WeatherCondition.clearNight: return '🌙';
      case WeatherCondition.partlyCloudyDay: return '⛅';
      case WeatherCondition.partlyCloudyNight: return '🌤';
      case WeatherCondition.cloudy: return '☁️';
      case WeatherCondition.rain: return '🌧️';
      case WeatherCondition.thunderstorm: return '⛈️';
      case WeatherCondition.snow: return '❄️';
      case WeatherCondition.foggy: return '🌫️';
    }
  }
}

// ═══════════════════════════════════════════════════════════════════
// CHAT PANEL
// ═══════════════════════════════════════════════════════════════════
class ChatPanel extends StatefulWidget {
  final VoidCallback onClose;
  const ChatPanel({super.key, required this.onClose});
  @override State<ChatPanel> createState() => _ChatPanelState();
}

class _ChatPanelState extends State<ChatPanel> {
  final _ctrl = TextEditingController();
  final _scroll = ScrollController();
  final List<Map<String, String>> _history = [
    {'role': 'a', 'text': "Hey! I'm CropO. How can I help with your field today?"}
  ];
  bool _loading = false;

  // ── Voice ────────────────────────────────────────────────────────
  final stt.SpeechToText _speech = stt.SpeechToText();
  bool _speechAvailable = false;
  bool _listening = false;
  String _voiceHint = '';

  @override
  void initState() {
    super.initState();
    _initSpeech();
  }

  Future<void> _initSpeech() async {
    _speechAvailable = await _speech.initialize(
      onError: (_) => setState(() => _listening = false),
      onStatus: (s) {
        if (s == 'done' || s == 'notListening') {
          setState(() => _listening = false);
          if (_voiceHint.trim().isNotEmpty) {
            _ctrl.text = _voiceHint;
            _voiceHint = '';
            _send();
          }
        }
      },
    );
    if (mounted) setState(() {});
  }

  Future<void> _toggleVoice() async {
    if (!_speechAvailable) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: TX('Microphone not available on this device.'),
          backgroundColor: AppColors.primary));
      return;
    }
    if (_listening) {
      await _speech.stop();
      setState(() => _listening = false);
    } else {
      setState(() { _listening = true; _voiceHint = ''; });
      await _speech.listen(
        onResult: (result) {
          setState(() {
            _voiceHint = result.recognizedWords;
            _ctrl.text = _voiceHint;
          });
        },
        listenFor: const Duration(seconds: 15),
        pauseFor: const Duration(seconds: 3),
        localeId: 'en_IN',
      );
    }
  }

  @override
  void dispose() {
    _ctrl.dispose();
    _scroll.dispose();
    _speech.stop();
    super.dispose();
  }

  void _send() {
    if (_ctrl.text.trim().isEmpty) return;
    final msg = _ctrl.text.trim();
    _ctrl.clear();
    setState(() { _history.add({'role': 'u', 'text': msg}); _loading = true; });
    _callGemini(msg);
  }

  Future<void> _callGemini(String userMessage) async {
    if (AppEnv.geminiApiKey.isEmpty) {
      if (mounted) {
        setState(() {
          _history.add({
            'role': 'a',
            'text':
                '🌾 AI assistant is temporarily unavailable. Please try again later.',
          });
          _loading = false;
        });
      }
      return;
    }
    try {
      // Build conversation history for context
      final contents = <Map<String, dynamic>>[];
      // Add system context
      contents.add({
        'role': 'user',
        'parts': [{'text':
          'You are CropO, an expert agricultural assistant for Indian farmers. '
          'Give concise, practical farming advice. Respond in plain text (no markdown). '
          'Keep responses under 3 sentences unless detail is needed.'
        }]
      });
      contents.add({'role': 'model', 'parts': [{'text': 'Understood. I\'m ready to help with your farming questions.'}]});
      // Add chat history
      for (final m in _history) {
        if (m['role'] == 'u') {
          contents.add({'role': 'user', 'parts': [{'text': m['text']}]});
        } else if (m['text'] != "Hey! I'm CropO. How can I help with your field today?") {
          contents.add({'role': 'model', 'parts': [{'text': m['text']}]});
        }
      }
      // Add current message
      contents.add({'role': 'user', 'parts': [{'text': userMessage}]});

      final res = await http.post(
        Uri.parse(AppEnv.geminiGenerateContentUrl()),
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode({'contents': contents}),
      ).timeout(const Duration(seconds: 20));

      String reply = '🌾 Sorry, I could not get a response right now. Please try again.';
      if (res.statusCode == 200) {
        final data = jsonDecode(res.body) as Map<String, dynamic>;
        final text = data['candidates']?[0]?['content']?['parts']?[0]?['text'] as String?;
        if (text != null && text.isNotEmpty) reply = text.trim();
      }
      if (mounted) {
        setState(() { _history.add({'role': 'a', 'text': reply}); _loading = false; });
        Future.delayed(const Duration(milliseconds: 100), () {
          if (_scroll.hasClients) {
            _scroll.animateTo(_scroll.position.maxScrollExtent,
              duration: const Duration(milliseconds: 300), curve: Curves.easeOut);
          }
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
        _history.add({'role': 'a', 'text': '🌾 Connection error. Please check your internet and try again.'});
        _loading = false;
      });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final canPop = Navigator.of(context).canPop();
    return Column(children: [
      _FullScreenHeader(title: 'CropO Assistant', onClose: widget.onClose, // brand: CropO (not CropEye)

          useBackArrow: canPop, accentColor: AppColors.primary),
      Expanded(child: ListView.builder(
        controller: _scroll,
        padding: const EdgeInsets.symmetric(horizontal: 16),
        itemCount: _history.length + (_loading ? 1 : 0),
        itemBuilder: (_, i) {
          if (i == _history.length) return _bubble('...', false);
          final m = _history[i];
          return _bubble(m['text']!, m['role'] == 'u');
        },
      )),

      // Voice hint banner while listening
      if (_listening)
        Container(
          margin: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          decoration: BoxDecoration(
            color: Colors.red.shade50,
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.red.shade200),
          ),
          child: Row(children: [
            const Icon(Icons.mic, color: Colors.red, size: 18),
            const SizedBox(width: 8),
            Expanded(
              child: TX(
                _voiceHint.isEmpty ? 'Listening...' : _voiceHint,
                style: TextStyle(
                    color: Colors.red.shade700,
                    fontWeight: FontWeight.w600,
                    fontSize: 14),
              ),
            ),
          ]),
        ),

      // Input row
      Container(
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 24),
        decoration: BoxDecoration(
          color: Colors.white,
          border: Border(top: BorderSide(color: Colors.grey.shade100))),
        child: Row(children: [
          // Voice button
          GestureDetector(
            onTap: _toggleVoice,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 200),
              width: 46, height: 46,
              decoration: BoxDecoration(
                color: _listening ? Colors.red : Colors.grey.shade100,
                shape: BoxShape.circle,
              ),
              child: Icon(
                _listening ? Icons.mic : Icons.mic_none,
                color: _listening ? Colors.white : AppColors.textMedium,
                size: 22,
              ),
            ),
          ),
          const SizedBox(width: 10),
          Expanded(child: TextField(
            controller: _ctrl,
            onSubmitted: (_) => _send(),
            decoration: InputDecoration(
              hintText: _listening ? 'Speak now...' : 'Ask anything...',
              hintStyle: const TextStyle(color: AppColors.textLight),
              filled: true,
              fillColor: Colors.grey.shade50,
              border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(30),
                  borderSide: BorderSide.none),
              enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(30),
                  borderSide: BorderSide.none),
              focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(30),
                  borderSide: BorderSide.none),
              contentPadding: const EdgeInsets.symmetric(
                  horizontal: 20, vertical: 14),
            ),
          )),
          const SizedBox(width: 10),
          GestureDetector(
            onTap: _send,
            child: Container(
              width: 46, height: 46,
              decoration: const BoxDecoration(
                  color: AppColors.primary, shape: BoxShape.circle),
              child: const Icon(Icons.auto_awesome,
                  color: Colors.white, size: 20)),
          ),
        ]),
      ),
    ]);
  }

  Widget _bubble(String text, bool isUser) => Align(
    alignment: isUser ? Alignment.centerRight : Alignment.centerLeft,
    child: Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
      constraints: BoxConstraints(
          maxWidth: MediaQuery.of(context).size.width * 0.75),
      decoration: BoxDecoration(
        color: isUser ? AppColors.primary : Colors.grey.shade100,
        borderRadius: BorderRadius.circular(22)),
      child: TX(text,
          style: TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w500,
              height: 1.4,
              color: isUser ? Colors.white : AppColors.textDark)),
    ),
  );
}

// ═══════════════════════════════════════════════════════════════════
// LANDS PANEL
// ═══════════════════════════════════════════════════════════════════
class LandsPanel extends StatefulWidget {
  final List<FieldModel> fields;
  final List<AlertModel> alerts;
  final String selectedFieldId;
  final void Function(String) onSelectField;
  final void Function(String) onDoubleTapField; // select + cinema mode
  final Future<void> Function(String) onDeleteField;
  final void Function(String, String) onRenameField;
  final void Function(String) onEditField;
  final VoidCallback onAddNewField;
  final void Function(String) onResolveAlert;
  final VoidCallback onClose;

  const LandsPanel({super.key, required this.fields, required this.alerts,
    required this.selectedFieldId, required this.onSelectField, required this.onDoubleTapField,
    required this.onDeleteField,
    required this.onRenameField, required this.onEditField, required this.onAddNewField, required this.onResolveAlert, required this.onClose});

  @override State<LandsPanel> createState() => _LandsPanelState();
}

class _LandsPanelState extends State<LandsPanel> {
  String? _editingId;
  late TextEditingController _renameCtrl;
  AlertModel? _solutionAlert;

  @override
  void initState() { super.initState(); _renameCtrl = TextEditingController(); }
  @override
  void dispose() { _renameCtrl.dispose(); super.dispose(); }

  @override
  Widget build(BuildContext context) {
    if (_solutionAlert != null) return _buildSolutionView(_solutionAlert!);

    return Column(children: [
      _PanelHeader(title: tr('My Lands'), onClose: widget.onClose),
      Expanded(child: ListView(padding: const EdgeInsets.symmetric(horizontal: 16), children: [
        // Add new field — moved to top for quick access
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: GestureDetector(
            onTap: widget.onAddNewField,
            child: Container(
              margin: const EdgeInsets.only(bottom: 16),
              padding: const EdgeInsets.symmetric(vertical: 18),
              decoration: BoxDecoration(
                color: AppColors.primary.withOpacity(0.06),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: AppColors.primary.withOpacity(0.35), width: 2, style: BorderStyle.solid)),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                const Icon(Icons.add_circle_outline, color: AppColors.primary),
                const SizedBox(width: 10),
                Text(AppStrings.of(context).registerNewPlot, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: AppColors.primary)),
              ]),
            ),
          ),
        ),
        ...widget.fields.map((f) {
          final isSel = f.id == widget.selectedFieldId;
          final fieldAlerts = widget.alerts.where((a) => a.fieldId == f.id).toList();

          return Container(
            margin: const EdgeInsets.only(bottom: 16),
            decoration: BoxDecoration(
              color: isSel ? Colors.white : Colors.grey.shade50,
              borderRadius: BorderRadius.circular(28),
              border: Border.all(color: isSel ? AppColors.primary : AppColors.borderLight, width: 2),
              boxShadow: isSel ? [BoxShadow(color: AppColors.primary.withOpacity(0.08), blurRadius: 16)] : null,
            ),
            child: Column(children: [
              Padding(padding: const EdgeInsets.all(18), child: Row(children: [
                GestureDetector(
                  onTap: () { widget.onSelectField(f.id); widget.onClose(); },
                  onDoubleTap: () { widget.onDoubleTapField(f.id); widget.onClose(); },
                  child: Row(children: [
                    Container(width: 48, height: 48,
                      decoration: BoxDecoration(color: isSel ? AppColors.primary : Colors.white, borderRadius: BorderRadius.circular(16),
                        border: Border.all(color: isSel ? AppColors.primary : AppColors.borderLight)),
                      child: Icon(Icons.landscape, color: isSel ? Colors.white : Colors.grey.shade300, size: 24)),
                    const SizedBox(width: 14),
                  ]),
                ),
                Expanded(child: GestureDetector(
                  onTap: () { widget.onSelectField(f.id); widget.onClose(); },
                  onDoubleTap: () { widget.onDoubleTapField(f.id); widget.onClose(); },
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if (_editingId == f.id)
                      TextField(controller: _renameCtrl, autofocus: true,
                        onSubmitted: (_) => _saveRename(f.id),
                        decoration: const InputDecoration(isDense: true, border: UnderlineInputBorder()),
                        style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 15))
                    else
                      TX(f.name, style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900,
                          color: isSel ? AppColors.primary : AppColors.textDark)),
                    const SizedBox(height: 4),
                    Wrap(spacing: 4, children: [
                      TX(f.crop, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.textLight, letterSpacing: 0.5)),
                      if (f.cropVariety != null) ...[
                        const TX('•', style: TextStyle(fontSize: 12, color: AppColors.textLight)),
                        TX(f.cropVariety!, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.primary)),
                      ],
                      const TX('•', style: TextStyle(fontSize: 12, color: AppColors.textLight)),
                      TX(f.area, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.textLight)),
                    ]),
                    if (f.plantationDate != null || f.irrigationType != null)
                      Padding(padding: const EdgeInsets.only(top: 4),
                        child: Row(children: [
                          if (f.plantationDate != null) TX('📅 ${f.plantationDate}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.textLight)),
                          if (f.plantationDate != null && f.irrigationType != null) const SizedBox(width: 8),
                          if (f.irrigationType != null) TX('💧 ${f.irrigationType}', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.textLight)),
                        ])),
                    if (f.rowSpacingM > 0 || f.plantSpacingM > 0)
                      Padding(
                        padding: const EdgeInsets.only(top: 4),
                        child: TX(
                          'Spacing  R ${(f.rowSpacingM > 0 ? f.rowSpacingM : PlotAreaCalculator.suggestedSpacingM(f.crop).$1).toStringAsFixed(2)} m'
                          ' × P ${(f.plantSpacingM > 0 ? f.plantSpacingM : PlotAreaCalculator.suggestedSpacingM(f.crop).$2).toStringAsFixed(2)} m',
                          style: const TextStyle(
                              fontSize: 11,
                              fontWeight: FontWeight.w700,
                              color: AppColors.textLight),
                        ),
                      ),
                    // Show stored location if this plot has one; only
                    // reverse-geocode live (one API call per view) for
                    // older plots registered before this field existed.
                    if (f.center.length >= 2)
                      _PlotAddressLine(lat: f.center[0], lng: f.center[1], storedLocation: f.location),
                  ]),
                )),
                Column(children: [
                  if (_editingId == f.id)
                    IconButton(onPressed: () => _saveRename(f.id),
                      icon: const Icon(Icons.check, color: AppColors.primary, size: 20))
                  else ...[
                    IconButton(
                      onPressed: () => _downloadFarmStructure(f),
                      tooltip: tr('Download 2D farm structure PDF'),
                      icon: const Icon(Icons.grid_on_rounded,
                          size: 18, color: AppColors.primary),
                    ),
                    IconButton(onPressed: () => setState(() { _editingId = f.id; _renameCtrl.text = f.name; }),
                      icon: const Icon(Icons.edit_outlined, size: 18, color: AppColors.textLight)),
                    IconButton(onPressed: () => widget.onEditField(f.id),
                      tooltip: tr('Edit plot details'),
                      icon: const Icon(Icons.tune_rounded, size: 18, color: AppColors.textLight)),
                    IconButton(
                      onPressed: () async {
                        // Confirmation dialog before deleting
                        final confirmed = await showDialog<bool>(
                          context: context,
                          barrierDismissible: false,
                          builder: (ctx) => AlertDialog(
                            shape: RoundedRectangleBorder(
                                borderRadius: BorderRadius.circular(20)),
                            backgroundColor: Colors.white,
                            title: Row(children: [
                              const Icon(Icons.warning_amber_rounded,
                                  color: Colors.red, size: 22),
                              const SizedBox(width: 8),
                              Text(AppStrings.of(context).deletePlot,
                                  style: const TextStyle(
                                      fontSize: 16,
                                      fontWeight: FontWeight.w900,
                                      color: AppColors.textDark)),
                            ]),
                            content: RichText(
                              text: TextSpan(
                                style: const TextStyle(
                                    color: AppColors.textMedium,
                                    fontSize: 14, height: 1.5),
                                children: [
                                  TextSpan(
                                      text: tr('Are you sure you want to delete ')),
                                  TextSpan(
                                    text: '"${f.name}"',
                                    style: const TextStyle(
                                        fontWeight: FontWeight.w900,
                                        color: AppColors.textDark),
                                  ),
                                  TextSpan(
                                      text: tr('?\n\nThis will permanently remove '
                                            'the plot from the server and cannot '
                                            'be undone.')),
                                ],
                              ),
                            ),
                            actions: [
                              TextButton(
                                onPressed: () => Navigator.of(ctx).pop(false),
                                child: Text(AppStrings.of(context).cancel,
                                    style: const TextStyle(
                                        color: AppColors.textMedium,
                                        fontWeight: FontWeight.w700)),
                              ),
                              ElevatedButton(
                                onPressed: () => Navigator.of(ctx).pop(true),
                                style: ElevatedButton.styleFrom(
                                  backgroundColor: Colors.red,
                                  foregroundColor: Colors.white,
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(12)),
                                ),
                                child: Text(AppStrings.of(context).delete,
                                    style: const TextStyle(fontWeight: FontWeight.w900)),
                              ),
                            ],
                          ),
                        );
                        if (confirmed == true) {
                          await widget.onDeleteField(f.id);
                        }
                      },
                      icon: const Icon(Icons.delete_outline,
                          size: 18, color: Colors.red)),
                  ],
                ]),
              ])),

              if (fieldAlerts.isNotEmpty)
                Padding(padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
                  child: Column(children: fieldAlerts.map((a) => _alertRow(a)).toList())),

              Padding(
                padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                child: GestureDetector(
                  onTap: () => _downloadFarmStructure(f),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.symmetric(vertical: 12, horizontal: 14),
                    decoration: BoxDecoration(
                      color: AppColors.primary.withOpacity(0.07),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(color: AppColors.primary.withOpacity(0.25)),
                    ),
                    child: const Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        Icon(Icons.download_rounded, size: 18, color: AppColors.primary),
                        SizedBox(width: 8),
                        TX('Download 2D farm structure',
                            style: TextStyle(
                                fontSize: 13,
                                fontWeight: FontWeight.w800,
                                color: AppColors.primary)),
                      ],
                    ),
                  ),
                ),
              ),
            ]),
          );
        }),
      ])),
    ]);
  }

  Widget _alertRow(AlertModel a) => Container(
    margin: const EdgeInsets.only(bottom: 8),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16),
      border: Border.all(color: AppColors.borderLight)),
    child: Row(children: [
      Container(width: 4, height: 40,
        decoration: BoxDecoration(
          color: a.severity == 'high' ? Colors.red : Colors.amber,
          borderRadius: BorderRadius.circular(2))),
      const SizedBox(width: 12),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        TX(a.message, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.textDark)),
        const SizedBox(height: 2),
        TX(a.time, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: AppColors.textLight, letterSpacing: 1)),
      ])),
      GestureDetector(
        onTap: () => setState(() => _solutionAlert = a),
        child: Container(padding: const EdgeInsets.all(8),
          decoration: BoxDecoration(color: a.severity == 'high' ? Colors.red : Colors.amber, borderRadius: BorderRadius.circular(12)),
          child: const Icon(Icons.arrow_forward, color: Colors.white, size: 16))),
    ]),
  );

  void _saveRename(String id) {
    if (_renameCtrl.text.trim().isNotEmpty) widget.onRenameField(id, _renameCtrl.text.trim());
    setState(() => _editingId = null);
  }

  Future<void> _downloadFarmStructure(FieldModel field) async {
    try {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: TX('Preparing 2D farm structure PDF…'),
        duration: Duration(seconds: 2),
      ));
      final saved = await FarmStructurePdfService.export(field);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(
          tr('2D farm report saved to {folder}')
              .replaceAll('{folder}', saved.locationLabel),
        ),
        duration: const Duration(seconds: 4),
      ));
    } catch (_) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
        content: TX('Could not save the 2D farm report. Please try again.'),
      ));
    }
  }

  Widget _buildSolutionView(AlertModel alert) {
    final solutions = {
      'pest': {'title': 'Pest Management Workflow', 'steps': ['Locate Zone 3 samples.', 'Inspect leaf undersides.', 'Apply Neem Oil solution.', 'Re-sync in 24 hours.']},
      'irrigation': {'title': 'Water Crisis Resolution', 'steps': ['Check Sector B valve.', 'Override pump timer.', 'Check soil sensors.', 'Verify reservoir.']},
      'weather': {'title': 'Weather Response Plan', 'steps': ['Cease foliar fertilizer.', 'Secure equipment.', 'Clear drainage channels.', "Wait for 'Clear' status."]},
    };
    final sol = solutions[alert.type] ?? {'title': 'General Guide', 'steps': ['Check field boundaries.', 'Contact support.']};
    final steps = sol['steps'] as List<String>;

    return Column(children: [
      _PanelHeader(title: 'Solution Guide', onClose: widget.onClose, onBack: () => setState(() => _solutionAlert = null)),
      Expanded(child: ListView(padding: const EdgeInsets.symmetric(horizontal: 16), children: [
        Container(padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(color: AppColors.greenLight, borderRadius: BorderRadius.circular(24),
            border: Border.all(color: AppColors.primary.withOpacity(0.2))),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(AppStrings.of(context).activeStrategy, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: AppColors.primary, letterSpacing: 1.5)),
            const SizedBox(height: 4),
            TX(sol['title'] as String, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: AppColors.textDark)),
          ])),
        const SizedBox(height: 16),
        ...List.generate(steps.length, (i) => Container(
          margin: const EdgeInsets.only(bottom: 12),
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(color: Colors.grey.shade50, borderRadius: BorderRadius.circular(20),
            border: Border.all(color: AppColors.borderLight)),
          child: Row(children: [
            Container(width: 32, height: 32,
              decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white,
                border: Border.all(color: AppColors.primary, width: 2)),
              alignment: Alignment.center,
              child: TX('${i + 1}', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w900, color: AppColors.primary))),
            const SizedBox(width: 14),
            Expanded(child: TX(steps[i], style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700, color: AppColors.textDark, height: 1.4))),
          ]),
        )),
        const SizedBox(height: 8),
        SizedBox(width: double.infinity,
          child: ElevatedButton(
            onPressed: () { widget.onResolveAlert(alert.id); setState(() => _solutionAlert = null); },
            style: ElevatedButton.styleFrom(backgroundColor: AppColors.primary, foregroundColor: Colors.white,
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(24)),
              padding: const EdgeInsets.symmetric(vertical: 18)),
            child: Text(AppStrings.of(context).markResolved, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16)))),
        const SizedBox(height: 24),
      ])),
    ]);
  }
}

// ═══════════════════════════════════════════════════════════════════
// MARKET PANEL
// ═══════════════════════════════════════════════════════════════════
class MarketPanel extends StatefulWidget {
  final VoidCallback onClose;
  const MarketPanel({super.key, required this.onClose});
  @override State<MarketPanel> createState() => _MarketPanelState();
}

class _MarketPanelState extends State<MarketPanel> {
  String? _selectedCrop;
  bool _loading = true;
  /// Gemini market analysis for village/district/state + app language.
  List<Map<String, dynamic>> _marketPrices = [];
  String _analysisText = '';
  String _recommendationText = '';
  String _locationLabel = '';
  late Map<String, List<double>> _trends = {};
  late Map<String, double> _momentum = {};      // % change across the 7 days
  late Map<String, double> _volatility = {};     // relative swing, lower = steadier
  late Map<String, double> _score = {};          // recommendation score
  late List<String> _rankedCrops = [];           // best → worst by score
  late Set<String> _compareCrops = {};           // crops shown on comparison chart

  // ── Price-change color scale ──────────────────────────────────────
  // A continuous grey → gold scale instead of a flat green/red split —
  // a crop barely moving reads as a muted grey-gold, a crop climbing
  // hard reads as a rich, vivid gold, and a falling price fades toward
  // plain grey. clampPct bounds how far the scale saturates — beyond
  // ±12% is already "as gold/as grey as it gets" rather than letting one
  // outlier crop wash out the whole scale's contrast for everyone else.
  static const double _heatClampPct = 12.0;
  static const Color _heatColorLow  = Color(0xFF9E9E9E); // muted grey — falling/flat
  static const Color _heatColorHigh = Color(0xFFD4A017); // rich gold — climbing

  static Color _priceHeatColor(double changePct) {
    final t = ((changePct + _heatClampPct) / (_heatClampPct * 2)).clamp(0.0, 1.0).toDouble();
    return Color.lerp(_heatColorLow, _heatColorHigh, t) ?? _heatColorLow;
  }

  // Generate 7-day price trend for a crop (uses live change pct as seed)
  List<double> _generateTrend(String cropName, double basePrice, double changePct) {
    final rng = Random(cropName.hashCode);
    final trend = <double>[];
    double price = basePrice * (1 - changePct / 100 * 3);
    for (int i = 0; i < 7; i++) {
      price += (rng.nextDouble() - 0.45) * basePrice * 0.015;
      trend.add(price.clamp(basePrice * 0.85, basePrice * 1.15));
    }
    trend[6] = basePrice; // today = actual price
    return trend;
  }

  /// One emoji per crop for the list/cards — falls back to a generic
  /// sheaf-of-wheat for anything not explicitly mapped, since Agmarknet
  /// (and its fallback) can surface far more crop names than a short
  /// hand-picked list could ever fully cover.
  String _emojiFor(String crop) {
    final c = crop.toLowerCase();
    const map = {
      'wheat': '🌾', 'rice': '🍚', 'maize': '🌽', 'corn': '🌽',
      'soyabean': '🌱', 'soybean': '🌱', 'cotton': '☁️', 'onion': '🧅',
      'potato': '🥔', 'tomato': '🍅', 'tur': '🫘', 'arhar': '🫘',
      'bajra': '🌾', 'jowar': '🌾', 'ragi': '🌾', 'sugarcane': '🎋',
      'groundnut': '🥜', 'peanut': '🥜', 'grape': '🍇', 'pomegranate': '🍎',
      'mango': '🥭', 'banana': '🍌', 'chickpea': '🫛', 'lentil': '🫘',
      'mustard': '🌼', 'sunflower': '🌻', 'cauliflower': '🥦', 'cabbage': '🥬',
      'brinjal': '🍆', 'capsicum': '🫑', 'chilli': '🌶️', 'garlic': '🧄',
      'ginger': '🫚', 'turmeric': '🫚', 'coriander': '🌿', 'cumin': '🌿',
      'sesame': '🌱', 'moong': '🫘', 'urad': '🫘', 'barley': '🌾',
      'jute': '🌿', 'orange': '🍊', 'lemon': '🍋', 'papaya': '🫛',
      'guava': '🍈', 'apple': '🍎', 'watermelon': '🍉', 'cucumber': '🥒',
      'pumpkin': '🎃', 'spinach': '🥬', 'castor': '🌱',
    };
    for (final entry in map.entries) {
      if (c.contains(entry.key)) return entry.value;
    }
    return '🌾';
  }

  Map<String, dynamic> _toMapShape(CropPrice p) => {
        'crop': p.crop,
        'price': '₹${p.price.toStringAsFixed(0).replaceAllMapped(
              RegExp(r'\B(?=(\d{3})+(?!\d))'), (m) => ',',
            )}',
        'change': '${p.isUp ? '+' : ''}${p.changePercent.toStringAsFixed(1)}%',
        'trend': p.isUp ? 'up' : 'down',
        'emoji': _emojiFor(p.crop),
      };

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    MarketAnalysisResult? analysis;
    List<CropPrice> prices = [];
    try {
      analysis = await AgmarknetService.fetchAnalysis(
        language: appLocale.value.languageCode,
      );
      prices = analysis.prices;
    } catch (_) {
      prices = [];
    }
    var source = prices.isNotEmpty
        ? prices.map(_toMapShape).toList()
        : MockData.marketPrices.map((e) => Map<String, dynamic>.from(e)).toList();

    // Same Free-plan cap as the dashboard ticker — this is a SEPARATE
    // widget with its own independent data load, so the ticker's limit
    // never applied here at all until now.
    final isFreePlan = SubscriptionService.cachedPlan?.isFree ?? true;
    if (isFreePlan) source = source.take(5).toList();

    final placeBits = [
      analysis?.village ?? ApiService.farmVillage ?? '',
      analysis?.district ?? ApiService.farmDistrict ?? '',
      analysis?.state ?? ApiService.farmState ?? '',
    ].where((s) => s.trim().isNotEmpty).toList();

    _computeDerivedData(source);
    if (mounted) {
      setState(() {
        _analysisText = analysis?.analysis ?? '';
        _recommendationText = analysis?.recommendation ?? '';
        _locationLabel = placeBits.join(', ');
        _loading = false;
      });
    }
  }

  void _computeDerivedData(List<Map<String, dynamic>> source) {
    _marketPrices = source;
    _trends = {};
    _momentum = {};
    _volatility = {};
    _score = {};

    for (final item in _marketPrices) {
      final crop = item['crop'] as String;
      final basePrice = double.tryParse(
          (item['price'] as String).replaceAll('₹', '').replaceAll(',', '')) ?? 2000;
      final changePct = double.tryParse(
          (item['change'] as String).replaceAll('%', '').replaceAll('+', '')) ?? 0;
      final trend = _generateTrend(crop, basePrice, changePct);
      _trends[crop] = trend;

      final momentumPct = ((trend.last - trend.first) / trend.first) * 100;
      _momentum[crop] = momentumPct;

      final avg = trend.reduce((a, b) => a + b) / trend.length;
      final variance = trend.map((v) => (v - avg) * (v - avg)).reduce((a, b) => a + b) / trend.length;
      final volatilityPct = (sqrt(variance) / avg) * 100;
      _volatility[crop] = volatilityPct;

      // Recommendation score: reward upward momentum, gently penalise choppiness.
      _score[crop] = momentumPct - (volatilityPct * 0.4);
    }

    _rankedCrops = _marketPrices.map((e) => e['crop'] as String).toList()
      ..sort((a, b) => (_score[b] ?? 0).compareTo(_score[a] ?? 0));

    // Default comparison view: top 3 by score (or all, if fewer than 3).
    _compareCrops = _rankedCrops.take(min(3, _rankedCrops.length)).toSet();
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return Column(children: [
        _PanelHeader(title: 'Market Prices', onClose: widget.onClose),
        const Expanded(
          child: Center(
            child: CircularProgressIndicator(color: AppColors.primary),
          ),
        ),
      ]);
    }

    final bestCrop = _rankedCrops.isNotEmpty ? _rankedCrops.first : null;

    return Column(children: [
      _PanelHeader(title: 'Market Analysis', onClose: widget.onClose),
      Expanded(child: ListView(padding: const EdgeInsets.symmetric(horizontal: 16), children: [
        const SizedBox(height: 4),

        if (_locationLabel.isNotEmpty) ...[
          Text(_locationLabel,
              style: const TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w700,
                color: AppColors.textLight,
              )),
          const SizedBox(height: 8),
        ],
        if (_analysisText.isNotEmpty || _recommendationText.isNotEmpty) ...[
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: AppColors.primary.withOpacity(0.08),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: AppColors.primary.withOpacity(0.2)),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const TX('Local market insight',
                    style: TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w900,
                      color: AppColors.primary,
                    )),
                const SizedBox(height: 4),
                const TX(
                    'AI estimates for guidance — not live mandi / real-time rates.',
                    style: TextStyle(
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                      color: AppColors.textLight,
                      height: 1.3,
                    )),
                if (_recommendationText.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(_recommendationText,
                      style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        color: AppColors.textDark,
                        height: 1.35,
                      )),
                ],
                if (_analysisText.isNotEmpty) ...[
                  const SizedBox(height: 8),
                  Text(_analysisText,
                      style: const TextStyle(
                        fontSize: 13,
                        fontWeight: FontWeight.w600,
                        color: AppColors.textDark,
                        height: 1.4,
                      )),
                ],
              ],
            ),
          ),
          const SizedBox(height: 16),
        ],

        // ── AI Recommendation hero card ─────────────────────────────
        if (bestCrop != null) _buildRecommendationCard(bestCrop),
        const SizedBox(height: 16),

        // ── Compare Crops — overlaid normalized trend chart ─────────
        _buildComparisonSection(),
        const SizedBox(height: 20),

        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: TX('ALL CROPS', style: TextStyle(
              fontSize: 12, fontWeight: FontWeight.w900, color: Colors.grey.shade500, letterSpacing: 1.2)),
        ),
        ..._marketPrices.map((item) {
          final crop = item['crop'] as String;
          final isSelected = _selectedCrop == crop;
          final priceStr = item['price'] as String;
          final changePct = double.tryParse((item['change'] as String).replaceAll('%','').replaceAll('+','')) ?? 0;
          final trend = _trends[crop]!;
          final isUp = (item['trend'] as String) == 'up';
          final rank = _rankedCrops.indexOf(crop) + 1;
          // Continuous grey→gold scale by how much the price actually
          // moved, replacing the old flat green/red split — a crop up
          // 8% reads meaningfully more "gold" than one up 0.5%.
          final heatColor = _priceHeatColor(changePct);

          return Column(children: [
            GestureDetector(
              onTap: () => setState(() => _selectedCrop = isSelected ? null : crop),
              child: Container(
                padding: const EdgeInsets.all(18),
                decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.only(
                    topLeft: const Radius.circular(20), topRight: const Radius.circular(20),
                    bottomLeft: Radius.circular(isSelected ? 0 : 20),
                    bottomRight: Radius.circular(isSelected ? 0 : 20)),
                  border: Border.all(color: isSelected ? (isUp ? Colors.green.shade300 : Colors.red.shade300) : AppColors.borderLight),
                  boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 8)]),
                child: Row(children: [
                  Stack(clipBehavior: Clip.none, children: [
                    Container(width: 44, height: 44,
                      decoration: BoxDecoration(color: Colors.grey.shade50, borderRadius: BorderRadius.circular(14)),
                      alignment: Alignment.center,
                      child: TX(item['emoji'] as String, style: const TextStyle(fontSize: 24))),
                    if (rank == 1)
                      Positioned(top: -6, right: -6, child: Container(
                        padding: const EdgeInsets.all(3),
                        decoration: const BoxDecoration(color: Color(0xFFFFA000), shape: BoxShape.circle),
                        child: const Icon(Icons.star_rounded, size: 12, color: Colors.white),
                      )),
                  ]),
                  const SizedBox(width: 14),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    TX(crop, style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w900, color: AppColors.textDark)),
                    Text(AppStrings.of(context).perQuintal, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.textLight, letterSpacing: 0.5)),
                  ])),
                  // Inline mini sparkline for at-a-glance trend
                  SizedBox(width: 46, height: 26,
                      child: CustomPaint(painter: _SparklinePainter(trend, heatColor))),
                  const SizedBox(width: 10),
                  Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
                    TX(priceStr, style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: heatColor)),
                    TX('${changePct >= 0 ? '+' : ''}${changePct.toStringAsFixed(1)}%',
                      style: TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: heatColor)),
                  ]),
                  const SizedBox(width: 6),
                  Icon(isSelected ? Icons.keyboard_arrow_up : Icons.keyboard_arrow_down,
                      color: Colors.grey, size: 20),
                ]),
              ),
            ),
            // 7-day chart — expanded when crop is tapped
            if (isSelected)
              Container(
                height: 190,
                padding: const EdgeInsets.fromLTRB(12, 12, 12, 8),
                decoration: BoxDecoration(
                  color: isUp ? Colors.green.shade50 : Colors.red.shade50,
                  borderRadius: const BorderRadius.only(
                    bottomLeft: Radius.circular(20), bottomRight: Radius.circular(20)),
                  border: Border.all(color: isUp ? Colors.green.shade200 : Colors.red.shade200),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    TX('7-Day Price Trend',
                        style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900,
                            color: isUp ? Colors.green.shade700 : Colors.red.shade700,
                            letterSpacing: 0.8)),
                    const Spacer(),
                    TX('${tr('Volatility ')}${_volatility[crop]!.toStringAsFixed(1)}%',
                        style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.grey.shade500)),
                  ]),
                  const SizedBox(height: 6),
                  Expanded(child: LineChart(LineChartData(
                    minY: trend.reduce((a,b) => a < b ? a : b) * 0.995,
                    maxY: trend.reduce((a,b) => a > b ? a : b) * 1.005,
                    gridData: const FlGridData(show: false),
                    borderData: FlBorderData(show: false),
                    titlesData: FlTitlesData(
                      topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                      rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                      leftTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                      bottomTitles: AxisTitles(sideTitles: SideTitles(
                        showTitles: true, reservedSize: 18, interval: 1,
                        getTitlesWidget: (v, _) {
                          final days = ['-6d','-5d','-4d','-3d','-2d','-1d','Today'];
                          final i = v.toInt();
                          if (i < 0 || i >= days.length) return const SizedBox.shrink();
                          return TX(days[i], style: TextStyle(fontSize: 11,
                              color: i == 6 ? (isUp ? Colors.green.shade700 : Colors.red.shade700) : Colors.grey,
                              fontWeight: i == 6 ? FontWeight.w900 : FontWeight.w500));
                        },
                      )),
                    ),
                    lineBarsData: [LineChartBarData(
                      spots: trend.asMap().entries.map((e) => FlSpot(e.key.toDouble(), e.value)).toList(),
                      isCurved: true, curveSmoothness: 0.3,
                      color: isUp ? Colors.green.shade600 : Colors.red.shade600,
                      barWidth: 2.5,
                      belowBarData: BarAreaData(show: true,
                        color: (isUp ? Colors.green : Colors.red).withOpacity(0.08)),
                      dotData: FlDotData(show: true,
                        getDotPainter: (spot, _, __, i) => FlDotCirclePainter(
                          radius: i == 6 ? 5 : 2.5,
                          color: i == 6 ? (isUp ? Colors.green.shade600 : Colors.red.shade600) : Colors.white,
                          strokeWidth: 2,
                          strokeColor: isUp ? Colors.green.shade600 : Colors.red.shade600)),
                    )],
                  ))),
                  Align(alignment: Alignment.centerRight,
                    child: TX('₹${trend.last.toStringAsFixed(0)}${tr('/q today')}',
                      style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900,
                          color: isUp ? Colors.green.shade700 : Colors.red.shade700))),
                ]),
              ),
            const SizedBox(height: 12),
          ]);
        }),
        const SizedBox(height: 24),
      ])),
    ]);
  }

  // ── AI Recommendation hero card ───────────────────────────────────────
  Widget _buildRecommendationCard(String bestCrop) {
    final item = _marketPrices.firstWhere((e) => e['crop'] == bestCrop);
    final momentum = _momentum[bestCrop] ?? 0;
    final volatility = _volatility[bestCrop] ?? 0;
    final steady = volatility < 3;
    final reasoning = momentum >= 0
        ? '$bestCrop shows the strongest 7-day momentum among tracked crops '
          '(${momentum.toStringAsFixed(1)}% over the week)'
          '${steady ? ', with a steady, low-volatility trend' : ', though with some day-to-day swing'}. '
          'Worth prioritising for your next planting or sale decision.'
        : 'All tracked crops are soft this week — $bestCrop is holding up the '
          'best of the group, but momentum is still negative overall. '
          'Consider waiting for a clearer upward signal before committing.';

    return Container(
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        gradient: const LinearGradient(colors: [Color(0xFF1B5E20), Color(0xFF2E7D32)],
            begin: Alignment.topLeft, end: Alignment.bottomRight),
        borderRadius: BorderRadius.circular(22),
        boxShadow: [BoxShadow(color: const Color(0xFF2E7D32).withOpacity(0.3), blurRadius: 16, offset: const Offset(0, 6))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(padding: const EdgeInsets.all(6),
              decoration: BoxDecoration(color: Colors.white.withOpacity(0.15), borderRadius: BorderRadius.circular(10)),
              child: const Icon(Icons.auto_awesome, color: Colors.white, size: 14)),
          const SizedBox(width: 8),
          const TX('RECOMMENDED NEXT CROP', style: TextStyle(
              fontSize: 12, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 1.1)),
        ]),
        const SizedBox(height: 14),
        Row(children: [
          TX(item['emoji'] as String, style: const TextStyle(fontSize: 34)),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            TX(bestCrop, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w900, color: Colors.white)),
            TX('${item['price']}${tr(' / quintal')}', style: TextStyle(fontSize: 14, color: Colors.white.withOpacity(0.8), fontWeight: FontWeight.w600)),
          ])),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(color: Colors.white.withOpacity(0.18), borderRadius: BorderRadius.circular(12)),
            child: TX('${momentum >= 0 ? '+' : ''}${momentum.toStringAsFixed(1)}${tr('% / 7d')}',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w900, color: Colors.white)),
          ),
        ]),
        const SizedBox(height: 12),
        TX(reasoning, style: TextStyle(fontSize: 14, color: Colors.white.withOpacity(0.92), height: 1.5)),
      ]),
    );
  }

  // ── Compare Crops — overlaid, normalized 7-day trend chart ────────────
  Widget _buildComparisonSection() {
    const colors = [Color(0xFF2E7D32), Color(0xFF1565C0), Color(0xFFEF6C00), Color(0xFF8E24AA), Color(0xFFC62828)];
    final cropList = _marketPrices.map((e) => e['crop'] as String).toList();

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: AppColors.borderLight),
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 8)],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        const Row(children: [
          Icon(Icons.compare_arrows_rounded, size: 15, color: AppColors.primary),
          SizedBox(width: 6),
          TX('COMPARE CROPS', style: TextStyle(
              fontSize: 13, fontWeight: FontWeight.w900, color: AppColors.textDark, letterSpacing: 0.8)),
        ]),
        const SizedBox(height: 3),
        TX('7-day % change, normalized so different price ranges compare fairly',
            style: TextStyle(fontSize: 13, color: Colors.grey.shade500)),
        const SizedBox(height: 12),

        // Crop toggle chips
        Wrap(spacing: 6, runSpacing: 6, children: cropList.map((crop) {
          final on = _compareCrops.contains(crop);
          final color = colors[cropList.indexOf(crop) % colors.length];
          return GestureDetector(
            onTap: () => setState(() {
              if (on) { _compareCrops.remove(crop); } else { _compareCrops.add(crop); }
            }),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: on ? color.withOpacity(0.12) : Colors.grey.shade100,
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: on ? color.withOpacity(0.6) : Colors.grey.shade300),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Container(width: 7, height: 7,
                    decoration: BoxDecoration(shape: BoxShape.circle, color: on ? color : Colors.grey.shade400)),
                const SizedBox(width: 5),
                TX(crop, style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800,
                    color: on ? color : Colors.grey.shade500)),
              ]),
            ),
          );
        }).toList()),
        const SizedBox(height: 14),

        SizedBox(
          height: 200,
          child: _compareCrops.isEmpty
              ? Center(child: TX('Select at least one crop to compare',
                  style: TextStyle(fontSize: 14, color: Colors.grey.shade400)))
              : Builder(builder: (context) {
                  // Compute the actual normalized range across every
                  // selected crop first, so the axis interval and bounds
                  // reflect real data instead of a fixed "every 2%" that
                  // crams way too many gridlines into a wide range (a
                  // 20+ point spread was rendering ~10 overlapping
                  // labels in a 170px-tall chart) or too few into a
                  // narrow one.
                  final allNormalized = _compareCrops.expand((crop) {
                    final trend = _trends[crop]!;
                    final base = trend.first;
                    return trend.map((v) => ((v - base) / base) * 100);
                  }).toList();
                  final dataMin = allNormalized.reduce((a, b) => a < b ? a : b);
                  final dataMax = allNormalized.reduce((a, b) => a > b ? a : b);
                  final span = (dataMax - dataMin).abs();
                  // Padding keeps lines from touching the very top/bottom
                  // edge, and a floor on span avoids a division blow-up
                  // when every selected crop happens to be dead flat.
                  final padding = (span * 0.15).clamp(1.0, double.infinity);
                  final minY = dataMin - padding;
                  final maxY = dataMax + padding;
                  // Aim for ~4 gridlines regardless of how wide the
                  // range is, rounded to a clean-looking step.
                  final rawInterval = (maxY - minY) / 4;
                  final interval = rawInterval <= 1
                      ? 1.0
                      : rawInterval <= 2.5 ? 2.0
                      : rawInterval <= 5 ? 5.0
                      : rawInterval <= 10 ? 10.0
                      : (rawInterval / 5).ceil() * 5.0;

                  return LineChart(LineChartData(
                  minY: minY, maxY: maxY,
                  gridData: FlGridData(show: true, drawVerticalLine: false,
                      horizontalInterval: interval, getDrawingHorizontalLine: (_) =>
                          FlLine(color: Colors.grey.shade100, strokeWidth: 1)),
                  borderData: FlBorderData(show: false),
                  titlesData: FlTitlesData(
                    topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                    rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                    leftTitles: AxisTitles(sideTitles: SideTitles(showTitles: true, reservedSize: 40, interval: interval,
                        getTitlesWidget: (v, _) => TX('${v.toStringAsFixed(0)}%',
                            style: TextStyle(fontSize: 11, color: Colors.grey.shade500)))),
                    bottomTitles: AxisTitles(sideTitles: SideTitles(
                      showTitles: true, reservedSize: 18, interval: 1,
                      getTitlesWidget: (v, _) {
                        final days = ['-6d','-5d','-4d','-3d','-2d','-1d','Today'];
                        final i = v.toInt();
                        if (i < 0 || i >= days.length) return const SizedBox.shrink();
                        return TX(days[i], style: TextStyle(fontSize: 11, color: Colors.grey.shade400));
                      },
                    )),
                  ),
                  lineBarsData: _compareCrops.map((crop) {
                    final trend = _trends[crop]!;
                    final base = trend.first;
                    final normalized = trend.map((v) => ((v - base) / base) * 100).toList();
                    final color = colors[cropList.indexOf(crop) % colors.length];
                    return LineChartBarData(
                      spots: normalized.asMap().entries.map((e) => FlSpot(e.key.toDouble(), e.value)).toList(),
                      isCurved: true, curveSmoothness: 0.3,
                      color: color, barWidth: 2.4,
                      dotData: const FlDotData(show: false),
                      belowBarData: BarAreaData(show: false),
                    );
                  }).toList(),
                ));
                }),
        ),
      ]),
    );
  }
}

class _SparklinePainter extends CustomPainter {
  final List<double> values;
  final Color color;
  _SparklinePainter(this.values, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    if (values.length < 2) return;
    final minV = values.reduce((a, b) => a < b ? a : b);
    final maxV = values.reduce((a, b) => a > b ? a : b);
    final range = (maxV - minV).clamp(0.0001, double.infinity);

    final path = ui.Path();
    for (int i = 0; i < values.length; i++) {
      final x = size.width * i / (values.length - 1);
      final y = size.height - ((values[i] - minV) / range) * size.height;
      if (i == 0) { path.moveTo(x, y); } else { path.lineTo(x, y); }
    }
    canvas.drawPath(path, Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6
      ..strokeCap = StrokeCap.round);

    final lastX = size.width;
    final lastY = size.height - ((values.last - minV) / range) * size.height;
    canvas.drawCircle(Offset(lastX, lastY), 2.2, Paint()..color = color);
  }

  @override
  bool shouldRepaint(_SparklinePainter old) => old.values != values || old.color != color;
}
// ═══════════════════════════════════════════════════════════════════
// SMART SCANNER  — Plant Health + Fruit Counter + Grape Counter
// ═══════════════════════════════════════════════════════════════════

enum _ScanMode { roots, stem, leaves, fruit }
enum _ScanStep { idle, scanning, result }

class ScanPanel extends StatefulWidget {
  final VoidCallback onClose;
  const ScanPanel({super.key, required this.onClose});
  @override
  State<ScanPanel> createState() => _ScanPanelState();
}

class _ScanPanelState extends State<ScanPanel>
    with TickerProviderStateMixin {

  _ScanMode _mode = _ScanMode.leaves;
  _ScanStep _step = _ScanStep.idle;
  String? _error;
  Map<String, dynamic>? _result;
  Uint8List? _imageBytes;
  String? _imageMime;

  // ── API configs ───────────────────────────────────────────────
  static String get _fruitImageUrl =>
      '${AppEnv.scannerApiBase}/fruits/image';
  static String get _grapeImageUrl =>
      '${AppEnv.scannerApiBase}/grape/image';

  // Part-specific health scan prompt — dynamically built per mode
  String get _geminiPrompt {
    final part = _modeLabel; // e.g. "LEAF HEALTH"
    final partLower = _mode.name; // roots / stem / leaves / fruit
    return
      'You are an expert agricultural plant pathologist. The farmer has photographed the '
      '$partLower of their crop. Analyze ONLY the $partLower visible in this image. '
      'Respond with ONLY a valid JSON object — no markdown, no backticks, no extra text. '
      'Use this exact structure:\n'
      '{"plantName":"","cropType":"vegetable|fruit|cereal|herb|tree|shrub|other",'
      '"partAnalyzed":"$partLower",'
      '"overallHealth":"Healthy|Mild Concern|Moderate Concern|Severe Concern",'
      '"healthScore":0,'
      '"summary":"",'
      '"issues":['
        '{"name":"","type":"Disease|Pest|Nutrient Deficiency|Physical Damage|Environmental Stress",'
        '"severity":"Low|Medium|High","description":"","symptoms":"","confidence":0}'
      '],'
      '"treatments":['
        '{"type":"Fungicide|Pesticide|Organic|Cultural|Nutritional|Preventive",'
        '"product":"","instructions":"","priority":"Urgent|High|Medium|Low"}'
      '],'
      '"immediateAction":"",'
      '"preventionTips":"",'
      '"generalAdvice":""}'
      '\n\nRules: '
      'healthScore 90-100=Healthy 70-89=Mild 40-69=Moderate 0-39=Severe. '
      'Focus ONLY on $partLower issues — do not analyze other plant parts. '
      'Empty arrays [] if no issues found. Return ONLY the JSON.';
  }

  // Fruit counter prompt — count, health analysis, and estimated weight via Gemini
  static const _geminifruitPrompt =
      'You are CropO, an expert agricultural assistant and fruit quality inspector. '
      'Carefully analyze this image and respond with ONLY a valid JSON object — '
      'no markdown, no backticks, no extra text. '
      'Use this exact structure:\n'
      '{'
      '"fruits":['
        '{"name":"<fruit name>","count":<integer>,"emoji":"<single emoji>",'
        '"health":{"overallHealth":"Excellent|Good|Fair|Poor","healthScore":<0-100>,'
        '"color":"<description of color — indicates ripeness>","texture":"<description>","defects":"<any visible defects or none>",'
        '"ripeness":"Unripe|Nearly Ripe|Ripe|Overripe","recommendation":"<1 sentence action>"},'
        '"weight":{"estimatedWeightGrams":<number>,"totalWeightKg":<number>,'
        '"weightBasis":"<how weight was estimated — e.g. average mango ~200g, adjusted up for large size in photo>"}}],'
      '"totalFruitCount":<sum of all counts>,'
      '"imageSummary":"<1-2 sentence overview of the image>","farmingTip":"<1 actionable farming tip>"}'
      '\n\nRules for counting and health: '
      'Count every visible fruit of each type separately. '
      'healthScore: 90-100=Excellent, 70-89=Good, 50-69=Fair, 0-49=Poor. '
      '\n\nRules for estimatedWeightGrams — this MUST be accurate and genuinely different '
      'per fruit type, not a generic guess. Anchor your estimate on these typical single-fruit '
      'reference weights (grams), then adjust up or down from that anchor based on the actual '
      'size, variety, and ripeness visible in THIS photo — do not just return the anchor value '
      'unadjusted, and do not return similar numbers for visibly different fruit types: '
      'mango ~200g, banana ~120g, chikoo/sapodilla ~100g, kiwi ~90g, guava ~150g, papaya ~900g, '
      'dragonfruit ~350g, pomegranate ~250g, apple ~150g, orange ~150g, lemon ~80g, '
      'watermelon ~4000g, strawberry ~20g, grape (single berry) ~5g, tomato ~100g, brinjal ~150g, '
      'okra ~15g, bell pepper ~150g, cucumber ~250g, pineapple ~1200g, coconut ~1500g, '
      'sweet lime ~120g, custard apple ~200g, jackfruit ~5000g, fig ~50g, lychee ~15g. '
      'If the fruit in the photo is not in this list, reason from a botanically similar fruit\'s '
      'typical weight rather than defaulting to a round number like 100 or 200. '
      'totalWeightKg = (count × estimatedWeightGrams) / 1000. '
      'If no fruits are visible return {"fruits":[],"totalFruitCount":0,"imageSummary":"No fruits detected.","farmingTip":""}. '
      'Return ONLY the JSON, nothing else.';

  // ── Animations ────────────────────────────────────────────────
  late AnimationController _pulseCtrl;
  late Animation<double>   _pulseAnim;
  late AnimationController _sweepCtrl;
  late Animation<double>   _sweepAnim;
  late AnimationController _glowCtrl;
  late Animation<double>   _glowAnim;

  @override
  void initState() {
    super.initState();
    _pulseCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 1500))
      ..repeat(reverse: true);
    _pulseAnim = Tween<double>(begin: 0.88, end: 1.0)
        .animate(CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut));

    _sweepCtrl = AnimationController(vsync: this, duration: const Duration(seconds: 2))
      ..repeat();
    _sweepAnim = Tween<double>(begin: 0, end: 1)
        .animate(CurvedAnimation(parent: _sweepCtrl, curve: Curves.linear));

    _glowCtrl = AnimationController(vsync: this, duration: const Duration(milliseconds: 800))
      ..repeat(reverse: true);
    _glowAnim = Tween<double>(begin: 0.4, end: 1.0)
        .animate(CurvedAnimation(parent: _glowCtrl, curve: Curves.easeInOut));
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    _sweepCtrl.dispose();
    _glowCtrl.dispose();
    super.dispose();
  }

  // ── Mode config ───────────────────────────────────────────────
  Color get _modeColor {
    switch (_mode) {
      case _ScanMode.roots:  return const Color(0xFF6D4C41); // brown
      case _ScanMode.stem:   return const Color(0xFF558B2F); // dark green
      case _ScanMode.leaves: return const Color(0xFF00C853); // bright green
      case _ScanMode.fruit:  return const Color(0xFFFF6F00); // orange
    }
  }

  String get _modeLabel {
    switch (_mode) {
      case _ScanMode.roots:  return 'ROOT HEALTH';
      case _ScanMode.stem:   return 'STEM HEALTH';
      case _ScanMode.leaves: return 'LEAF HEALTH';
      case _ScanMode.fruit:  return 'FRUIT HEALTH';
    }
  }

  String get _modeEmoji {
    switch (_mode) {
      case _ScanMode.roots:  return '🌱';
      case _ScanMode.stem:   return '🌿';
      case _ScanMode.leaves: return '🍃';
      case _ScanMode.fruit:  return '🍎';
    }
  }

  String get _modeDescription {
    switch (_mode) {
      case _ScanMode.roots:
        return 'Scan root health: rot, nutrient deficiency, waterlogging & structural issues';
      case _ScanMode.stem:
        return 'Scan stem health: canker, borer damage, wilting, discolouration & fungal disease';
      case _ScanMode.leaves:
        return 'Scan leaf health: disease spots, pest damage, nutrient deficiency & colour analysis';
      case _ScanMode.fruit:
        return 'Scan fruit health: ripeness, defects, fungal rot, pest damage & harvest readiness';
    }
  }

  // ── Pick + analyze ─────────────────────────────────────────
  Future<void> _pick(ImageSource source) async {
    try {
      final file = await ImagePicker().pickImage(
          source: source, imageQuality: 85, maxWidth: 1280);
      if (file == null) return;
      final bytes = await file.readAsBytes();
      final ext   = file.name.split('.').last.toLowerCase();
      final mime  = ext == 'png' ? 'image/png' : 'image/jpeg';
      setState(() {
        _imageBytes = bytes; _imageMime = mime;
        _step = _ScanStep.scanning; _error = null;
      });
      // All modes use Gemini Vision with part-specific prompts
      await _analyzeGemini(bytes, mime);
    } catch (e) {
      setState(() { _error = 'Could not open image. Please try again.'; _step = _ScanStep.idle; });
    }
  }

  // ── Plant Health scan via backend (api.crop-o.com) ──────────────
  // Switched from Gemini-direct to POST {plantHealthApiUrl}/plant-health/scan
  // — confirmed this is its own separate backend (api.crop-o.com), NOT
  // one of the Railway/plotLayerBaseUrl endpoints used everywhere else
  // in this file. Two things worth being upfront about: (1) the exact
  // response field names weren't confirmed against a real sample —
  // this maps onto the same schema _buildPlantResult already reads
  // (healthScore, plantName, overallHealth, diseases, pests,
  // treatments, generalAdvice, summary) plus a few common alternate
  // names, defensively, the same approach used for the pest-
  // recommendation switch. (2) 'file' as the upload field name matches
  // the convention every other multipart upload in this file already
  // uses, not a confirmed contract for this specific endpoint. Both
  // may need adjusting once tested against the real API.
  Future<void> _analyzeGemini(Uint8List bytes, String mime) async {
    try {
      final ext = mime == 'image/png' ? 'image.png' : 'image.jpg';
      final uri = Uri.parse('${AppEnv.plantHealthApiUrl}/plant-health/scan');
      // Contract: file (required), part (roots/leaves/stem/fruits),
      // language (code or English name — case-insensitive). Omit language
      // → English. Unsupported language → 422.
      final partParam = _mode == _ScanMode.fruit ? 'fruits' : _mode.name;
      final langCode = IndianLanguages.normalize(appLocale.value.languageCode);
      // Prefer ISO code (kn/hi/…) — API accepts code or full name.
      final languageField = langCode;

      http.Response? res;
      for (var attempt = 0; attempt < 2; attempt++) {
        final req = http.MultipartRequest('POST', uri)
          ..files.add(http.MultipartFile.fromBytes('file', bytes,
              filename: ext, contentType: MediaType.parse(mime)))
          ..fields['part'] = partParam
          ..fields['language'] = languageField;
        final streamed =
            await req.send().timeout(const Duration(seconds: 90));
        res = await http.Response.fromStream(streamed);
        // Gemini occasionally returns malformed JSON → 502. Retry once.
        if (res.statusCode == 502 && attempt == 0) {
          await Future<void>.delayed(const Duration(milliseconds: 700));
          continue;
        }
        break;
      }

      if (res == null) {
        setState(() {
          _error = 'Something went wrong. Please try again.';
          _step = _ScanStep.idle;
        });
        return;
      }

      if (res.statusCode == 200) {
        // Always decode as UTF-8 so Indic scripts (Kannada/Hindi/…) render.
        final bodyText = utf8.decode(res.bodyBytes, allowMalformed: true);
        final decoded = jsonDecode(bodyText);
        final raw = decoded is Map<String, dynamic>
            ? decoded
            : Map<String, dynamic>.from(decoded as Map);
        // Backend may return either:
        //   { "filename": "...", "language": "Kannada", "analysis": { ... } }
        // or the flat analysis object at the top level.
        final nested = raw['analysis'];
        final Map<String, dynamic> parsed;
        if (nested is Map<String, dynamic>) {
          parsed = nested;
        } else if (nested is Map) {
          parsed = Map<String, dynamic>.from(nested);
        } else if (raw.containsKey('crop_name') ||
            raw.containsKey('health_score') ||
            raw.containsKey('disease')) {
          parsed = raw;
        } else {
          parsed = {};
        }
        // Keep echoed language name for UI/debug (full name, not code).
        if (raw['language'] != null) {
          parsed['response_language'] = raw['language'].toString();
        }
        setState(() {
          _result = parsed;
          _step = _ScanStep.result;
        });
        final diseaseName =
            (parsed['disease'] as Map<String, dynamic>?)?['name']?.toString();
        final summary =
            diseaseName ?? parsed['crop_name']?.toString() ?? 'Scan complete';
        DiaryService.log(
          category: DiaryCategory.scan,
          title: 'Plant disease scan',
          detail: summary,
        );
      } else if (res.statusCode == 422) {
        setState(() {
          _error =
              'Unsupported language for plant scan. Try English or another supported Indian language.';
          _step = _ScanStep.idle;
        });
      } else if (res.statusCode == 503) {
        setState(() {
          _error = 'Plant scan service unavailable. Please try again later.';
          _step = _ScanStep.idle;
        });
      } else if (res.statusCode == 400) {
        final detail = _plantScanErrorDetail(res) ??
            'Missing or invalid scan input. Please try again.';
        setState(() {
          _error = detail;
          _step = _ScanStep.idle;
        });
      } else {
        setState(() {
          _error = 'CropO analysis unavailable. Please try again later.';
          _step = _ScanStep.idle;
        });
      }
    } catch (e) {
      setState(() {
        _error = 'Something went wrong. Please try again.';
        _step = _ScanStep.idle;
      });
    }
  }

  String? _plantScanErrorDetail(http.Response res) {
    try {
      final bodyText = utf8.decode(res.bodyBytes, allowMalformed: true);
      final decoded = jsonDecode(bodyText);
      if (decoded is Map) {
        final detail = decoded['detail'] ?? decoded['message'] ?? decoded['error'];
        if (detail is String && detail.trim().isNotEmpty) return detail.trim();
        if (detail is List && detail.isNotEmpty) return detail.first.toString();
      }
    } catch (_) {}
    return null;
  }

  // ── Fruit analysis via Gemini (count + health + weight) ────────────────
  Future<void> _analyzeFruitsGemini(Uint8List bytes, String mime) async {
    if (AppEnv.geminiApiKey.isEmpty) {
      setState(() {
        _error = 'Fruit analysis is temporarily unavailable. Please try again later.';
        _step = _ScanStep.idle;
      });
      return;
    }
    try {
      final body = jsonEncode({
        "contents": [{"parts": [
          {"text": _geminifruitPrompt},
          {"inline_data": {"mime_type": mime, "data": base64Encode(bytes)}}
        ]}],
        "generationConfig": {
          "temperature": 0.1,
          "maxOutputTokens": 8192,
          "responseMimeType": "application/json",
        }
      });
      final res = await http.post(
        Uri.parse(AppEnv.geminiGenerateContentUrl()),
        headers: {'Content-Type': 'application/json'},
        body: body,
      ).timeout(const Duration(seconds: 90));

      if (res.statusCode == 200) {
        final raw  = jsonDecode(res.body);
        final text = (raw['candidates']?[0]?['content']?['parts']?[0]?['text'] as String? ?? '');
        final parsed = _parseJson(text);
        setState(() { _result = parsed; _step = _ScanStep.result; });
        final count = parsed['count']?.toString()
            ?? parsed['total_fruits']?.toString()
            ?? parsed['fruit_count']?.toString();
        DiaryService.log(
          category: DiaryCategory.scan,
          title: 'CropO fruit scan',
          detail: count != null ? '$count fruits detected' : 'Scan complete',
        );
      } else {
        setState(() { _error = 'CropO analysis unavailable. Please try again later.'; _step = _ScanStep.idle; });
      }
    } catch (e) {
      setState(() { _error = 'Something went wrong. Please try again.'; _step = _ScanStep.idle; });
    }
  }

  // ── Fruit: YOLO annotated image + Gemini analysis (dual) ────
  Future<void> _analyzeFruitsYoloAndGemini(Uint8List bytes, String mime) async {
    if (AppEnv.geminiApiKey.isEmpty) {
      setState(() {
        _error = 'Fruit analysis is temporarily unavailable. Please try again later.';
        _step = _ScanStep.idle;
      });
      return;
    }

    // Determine the YOLO fruit endpoint based on selected crop slug
    // Falls back to /fruits/image (multi-class) if not matched
    const slug = 'fruits'; // unused — all modes use Gemini now
    final yoloUrl = '${AppEnv.scannerApiBase}/$slug/image';

    // Run YOLO + Gemini in parallel for speed
    try {
      final ext = mime == 'image/png' ? 'image.png' : 'image.jpg';

      Future<Uint8List?> fetchAnnotated() async {
        try {
          final req = http.MultipartRequest('POST', Uri.parse(yoloUrl))
            ..files.add(http.MultipartFile.fromBytes('file', bytes,
                filename: ext, contentType: MediaType.parse(mime)));
          final streamed = await req.send().timeout(const Duration(seconds: 120));
          if (streamed.statusCode == 200) {
            final contentType = streamed.headers['content-type'] ?? '';
            final bodyBytes = await streamed.stream.toBytes();
            // Case 1: API returns binary image directly (image/jpeg or image/png)
            if (contentType.contains('image/')) {
              return bodyBytes;
            }
            // Case 2: API returns JSON with base64-encoded annotated image
            try {
              final bodyStr = String.fromCharCodes(bodyBytes);
              final data = jsonDecode(bodyStr) as Map<String, dynamic>;
              final imgB64 = data['annotated_image_base64'] ??
                  data['annotated_image'] ?? data['image'] ?? data['result_image'];
              if (imgB64 is String && imgB64.isNotEmpty) {
                try { return base64Decode(imgB64); } catch (_) {}
              }
              // Case 3: JSON has no base64 but body bytes look like an image (JPEG magic bytes)
            } catch (_) {
              // Body wasn't valid JSON — check if raw bytes are a valid image
              if (bodyBytes.length > 4 &&
                  ((bodyBytes[0] == 0xFF && bodyBytes[1] == 0xD8) || // JPEG
                   (bodyBytes[0] == 0x89 && bodyBytes[1] == 0x50))) { // PNG
                return bodyBytes;
              }
            }
          }
        } catch (_) {}
        return null;
      }

      Future<Map<String, dynamic>> fetchGemini() async {
        final body = jsonEncode({
          "contents": [{"parts": [
            {"text": _geminifruitPrompt},
            {"inline_data": {"mime_type": mime, "data": base64Encode(bytes)}}
          ]}],
          "generationConfig": {
            "temperature": 0.1,
            "maxOutputTokens": 8192,
            "responseMimeType": "application/json",
          }
        });
        final res = await http.post(
          Uri.parse(AppEnv.geminiGenerateContentUrl()),
          headers: {'Content-Type': 'application/json'},
          body: body,
        ).timeout(const Duration(seconds: 90));
        if (res.statusCode == 200) {
          final raw = jsonDecode(res.body);
          final text = (raw['candidates']?[0]?['content']?['parts']?[0]?['text'] as String? ?? '');
          return _parseJson(text);
        }
        return {};
      }

      final results = await Future.wait([fetchAnnotated(), fetchGemini()]);
      final annotated = results[0] as Uint8List?;
      final geminiData = results[1] as Map<String, dynamic>;

      setState(() {
        _result = {
          ...geminiData,
          if (annotated != null) '_annotatedBytes': annotated,
        };
        _step = _ScanStep.result;
      });
    } catch (e) {
      // Fallback to Gemini-only if YOLO fails
      await _analyzeFruitsGemini(bytes, mime);
    }
  }

  // ── Detection API (Fruit / Grape) ─────────────────────────────
  Future<void> _analyzeDetection(Uint8List bytes, String mime, String url) async {
    try {
      final ext = mime == 'image/png' ? 'image.png' : 'image.jpg';
      final req = http.MultipartRequest('POST', Uri.parse(url))
        ..files.add(http.MultipartFile.fromBytes('file', bytes,
            filename: ext, contentType: MediaType.parse(mime)));
      final streamed = await req.send().timeout(const Duration(seconds: 300));
      if (streamed.statusCode == 200) {
        final contentType = streamed.headers['content-type'] ?? '';
        final bodyBytes = await streamed.stream.toBytes();
        Uint8List? annotated;
        Map<String, dynamic> data = {};

        if (contentType.contains('image/')) {
          // API returned binary image directly
          annotated = bodyBytes;
        } else {
          // Try parsing as JSON
          try {
            final bodyStr = String.fromCharCodes(bodyBytes);
            data = jsonDecode(bodyStr) as Map<String, dynamic>;
            final imgB64 = data['annotated_image_base64'] ?? data['annotated_image'] ?? data['image'] ?? data['result_image'];
            if (imgB64 is String && imgB64.isNotEmpty) {
              try { annotated = base64Decode(imgB64); } catch (_) {}
            }
            if (annotated == null && bodyBytes.length > 4 &&
                ((bodyBytes[0] == 0xFF && bodyBytes[1] == 0xD8) ||
                 (bodyBytes[0] == 0x89 && bodyBytes[1] == 0x50))) {
              annotated = bodyBytes;
            }
          } catch (_) {
            if (bodyBytes.length > 4 &&
                ((bodyBytes[0] == 0xFF && bodyBytes[1] == 0xD8) ||
                 (bodyBytes[0] == 0x89 && bodyBytes[1] == 0x50))) {
              annotated = bodyBytes;
            }
          }
        }

        setState(() {
          _result = {...data, if (annotated != null) '_annotatedBytes': annotated};
          _step = _ScanStep.result;
        });
      } else {
        final errBody = await streamed.stream.bytesToString();
        setState(() { _error = 'CropO error. Please try again.'; _step = _ScanStep.idle; });
      }
    } catch (e) {
      String msg = e.toString().contains('TimeoutException') || e.toString().contains('Future not completed')
          ? 'CropO is warming up. Please wait 30–60 seconds and try again.'
          : ApiService.friendlyError(e);
      setState(() { _error = msg; _step = _ScanStep.idle; });
    }
  }

  void _reset() => setState(() {
    _step = _ScanStep.idle; _error = null;
    _result = null; _imageBytes = null; _imageMime = null;
  });

  // ── JSON helpers ─────────────────────────────────────────────
  Map<String, dynamic> _parseJson(String raw) {
    String text = raw.trim();
    if (text.contains('```')) {
      final parts = text.split('```');
      text = parts.length >= 2 ? parts[1] : parts[0];
      if (text.startsWith('json')) text = text.substring(4);
      text = text.trim();
    }
    final start = text.indexOf('{');
    if (start != -1) {
      int depth = 0, end = -1;
      for (int i = start; i < text.length; i++) {
        if (text[i] == '{') {
          depth++;
        } else if (text[i] == '}') { depth--; if (depth == 0) { end = i; break; } }
      }
      if (end != -1) text = text.substring(start, end + 1);
    }
    try { return jsonDecode(text) as Map<String, dynamic>; }
    catch (_) { return {'error': 'Could not parse response'}; }
  }

  // ── Color helpers ─────────────────────────────────────────────
  Color _healthColor(int s) {
    if (s >= 80) return const Color(0xFF00C853);
    if (s >= 60) return const Color(0xFFF9A825);
    if (s >= 40) return const Color(0xFFE65100);
    return Colors.red.shade700;
  }

  Color _sevColor(String s) {
    switch (s.toLowerCase()) {
      case 'low':    return Colors.orange.shade400;
      case 'medium': return const Color(0xFFE65100);
      case 'high':   return Colors.red.shade600;
      default:       return Colors.grey;
    }
  }

  // ════════════════════════════════════════════════════════════════
  // BUILD
  // ════════════════════════════════════════════════════════════════
  @override
  Widget build(BuildContext context) {
    switch (_step) {
      case _ScanStep.scanning: return _buildScanning(context);
      case _ScanStep.result:   return _buildResult(context);
      case _ScanStep.idle:     return _buildIdle(context);
    }
  }

  // ════════════════════════════════════════════════════════════════
  // IDLE  —  Mode selector + glowing scan button
  // ════════════════════════════════════════════════════════════════
  Widget _buildIdle(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF080F09),
      body: SafeArea(child: Column(children: [

        // ── Top bar ──────────────────────────────────────────────
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
          child: Row(children: [
            GestureDetector(
              onTap: widget.onClose,
              child: Container(
                width: 40, height: 40,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withOpacity(0.08),
                  border: Border.all(color: Colors.white12, width: 1.5),
                ),
                child: const Icon(Icons.arrow_back_ios_new, color: Colors.white54, size: 16),
              ),
            ),
            const SizedBox(width: 12),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
              decoration: BoxDecoration(
                color: _modeColor.withOpacity(0.15),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: _modeColor.withOpacity(0.4)),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.document_scanner, color: _modeColor, size: 14),
                const SizedBox(width: 6),
                Text(AppStrings.of(context).smartScanner,
                    style: TextStyle(color: _modeColor,
                        fontWeight: FontWeight.w900, fontSize: 13, letterSpacing: 1.2)),
              ]),
            ),
            const Spacer(),
          ]),
        ),

        const SizedBox(height: 24),

        // ── Mode selector tabs ────────────────────────────────────
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Container(
            padding: const EdgeInsets.all(5),
            decoration: BoxDecoration(
              color: Colors.white.withOpacity(0.06),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: Colors.white10),
            ),
            child: Row(children: _ScanMode.values.map((m) {
              final active = _mode == m;
              final color = _modeColorFor(m);
              final emoji = _modeEmojiFor(m);
              final label = _modeLabelFor(m);
              return Expanded(
                child: GestureDetector(
                  onTap: () => setState(() { _mode = m; _error = null; }),
                  child: AnimatedContainer(
                    duration: const Duration(milliseconds: 220),
                    curve: Curves.easeOut,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    decoration: BoxDecoration(
                      color: active ? color.withOpacity(0.2) : Colors.transparent,
                      borderRadius: BorderRadius.circular(15),
                      border: active
                          ? Border.all(color: color.withOpacity(0.5), width: 1.5)
                          : Border.all(color: Colors.transparent),
                    ),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      TX(emoji, style: const TextStyle(fontSize: 18)),
                      const SizedBox(height: 4),
                      TX(label,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: active ? color : Colors.white38,
                            fontWeight: FontWeight.w800,
                            fontSize: 12, letterSpacing: 0.8,
                          )),
                    ]),
                  ),
                ),
              );
            }).toList()),
          ),
        ),

        const SizedBox(height: 6),

        // ── Mode description ──────────────────────────────────────
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 24),
          child: AnimatedSwitcher(
            duration: const Duration(milliseconds: 200),
            child: TX(
              _modeDescription,
              key: ValueKey(_mode),
              textAlign: TextAlign.center,
              style: TextStyle(
                color: _modeColor.withOpacity(0.7),
                fontSize: 14,
                fontWeight: FontWeight.w500,
                height: 1.5,
              ),
            ),
          ),
        ),

        const Spacer(),

        // ── Central glowing scan button ───────────────────────────
        AnimatedBuilder(
          animation: Listenable.merge([_pulseAnim, _sweepAnim, _glowAnim]),
          builder: (_, __) {
            return SizedBox(
              width: 260, height: 260,
              child: Stack(alignment: Alignment.center, children: [

                // Outer rotating ring
                Transform.rotate(
                  angle: _sweepAnim.value * 2 * 3.14159,
                  child: Container(
                    width: 250, height: 250,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: _modeColor.withOpacity(0.12), width: 1.5),
                    ),
                    child: CustomPaint(painter: _ArcPainter(_modeColor, _sweepAnim.value)),
                  ),
                ),

                // Middle pulsing ring
                Transform.scale(
                  scale: _pulseAnim.value,
                  child: Container(
                    width: 200, height: 200,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: _modeColor.withOpacity(0.25 * _glowAnim.value),
                        width: 2,
                      ),
                    ),
                  ),
                ),

                // Inner glow ring
                Container(
                  width: 160, height: 160,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    border: Border.all(
                      color: _modeColor.withOpacity(0.4 * _glowAnim.value),
                      width: 2.5,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: _modeColor.withOpacity(0.15 * _glowAnim.value),
                        blurRadius: 30,
                        spreadRadius: 10,
                      ),
                    ],
                  ),
                ),

                // Core button — emotion GIF fills the circle
                GestureDetector(
                  onTap: () => _pick(ImageSource.camera),
                  child: Container(
                    width: 128, height: 128,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      border: Border.all(
                        color: _modeColor.withOpacity(0.6 + 0.4 * _glowAnim.value),
                        width: 2.5,
                      ),
                      boxShadow: [
                        BoxShadow(
                          color: _modeColor.withOpacity(0.35 * _glowAnim.value),
                          blurRadius: 24, spreadRadius: 4,
                        ),
                      ],
                    ),
                    child: ClipOval(
                      child: Container(
                        width: 128, height: 128,
                        color: _modeColor.withOpacity(0.15),
                        child: Icon(
                          true // all modes now use health scan
                              ? Icons.eco_rounded
                              : Icons.camera_alt_rounded,
                          color: _modeColor.withOpacity(0.85),
                          size: 52,
                        ),
                      ),
                    ),
                  ),
                ),

                // Scan line sweep overlay
                SizedBox(
                  width: 128, height: 128,
                  child: CustomPaint(
                    painter: _ScanLinePainter(_sweepAnim.value, _modeColor),
                  ),
                ),

              ]),
            );
          },
        ),

        const SizedBox(height: 8),
        TX('$_modeEmoji  $_modeLabel',
            style: TextStyle(
              color: _modeColor,
              fontWeight: FontWeight.w900,
              fontSize: 15,
              letterSpacing: 1.5,
            )),

        const Spacer(),

        // ── Error banner ─────────────────────────────────────────
        if (_error != null) ...[
          Container(
            margin: const EdgeInsets.symmetric(horizontal: 24),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
              color: Colors.red.shade900.withOpacity(0.5),
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.red.shade700),
            ),
            child: Row(children: [
              const Icon(Icons.error_outline, color: Colors.redAccent, size: 18),
              const SizedBox(width: 10),
              Expanded(child: TX(_error!,
                  style: const TextStyle(color: Colors.white70,
                      fontSize: 14, fontWeight: FontWeight.w500, height: 1.4))),
            ]),
          ),
          const SizedBox(height: 12),
        ],

        // ── Action buttons ───────────────────────────────────────
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 12),
          child: Column(children: [

            // Camera
            GestureDetector(
              onTap: () => _pick(ImageSource.camera),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 18),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [_modeColor, _darken(_modeColor, 0.2)],
                    begin: Alignment.topLeft, end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(36),
                  boxShadow: [
                    BoxShadow(color: _modeColor.withOpacity(0.4),
                        blurRadius: 20, offset: const Offset(0, 8)),
                  ],
                ),
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  const Icon(Icons.camera_alt_rounded, color: Colors.white, size: 20),
                  const SizedBox(width: 10),
                  Text(AppStrings.of(context).takePhoto,
                      style: const TextStyle(color: Colors.white,
                          fontWeight: FontWeight.w900, fontSize: 16)),
                ]),
              ),
            ),
            const SizedBox(height: 10),

            // Gallery
            GestureDetector(
              onTap: () => _pick(ImageSource.gallery),
              child: Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(vertical: 17),
                decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.06),
                  borderRadius: BorderRadius.circular(36),
                  border: Border.all(color: Colors.white.withOpacity(0.15), width: 1.5),
                ),
                child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  const Icon(Icons.photo_library_outlined, color: Colors.white60, size: 20),
                  const SizedBox(width: 10),
                  Text(AppStrings.of(context).uploadFromGallery,
                      style: const TextStyle(color: Colors.white60,
                          fontWeight: FontWeight.w700, fontSize: 15)),
                ]),
              ),
            ),

            const SizedBox(height: 14),
            Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(Icons.auto_awesome, color: Colors.white.withOpacity(0.2), size: 11),
              const SizedBox(width: 5),
              TX(_poweredByLabel,
                  style: TextStyle(
                    color: Colors.white.withOpacity(0.2),
                    fontSize: 12, fontWeight: FontWeight.w600,
                  )),
            ]),
            const SizedBox(height: 8),
          ]),
        ),
      ])),
    );
  }

  String get _poweredByLabel {
    switch (_mode) {
      case _ScanMode.roots:
      case _ScanMode.stem:
      case _ScanMode.leaves:
      case _ScanMode.fruit:  return 'Powered by CropO';
    }
  }

  // ════════════════════════════════════════════════════════════════
  // SCANNING SCREEN
  // ════════════════════════════════════════════════════════════════
  Widget _buildScanning(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFF080F09),
    body: SafeArea(child: Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
        child: Row(children: [
          GestureDetector(
            onTap: _reset,
            child: Container(
              width: 40, height: 40,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: Colors.white.withOpacity(0.08),
                border: Border.all(color: Colors.white12, width: 1.5),
              ),
              child: const Icon(Icons.close, color: Colors.white54, size: 18),
            ),
          ),
          const Spacer(),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
            decoration: BoxDecoration(
              color: _modeColor.withOpacity(0.15),
              borderRadius: BorderRadius.circular(20),
              border: Border.all(color: _modeColor.withOpacity(0.4)),
            ),
            child: TX(_modeLabel,
                style: TextStyle(color: _modeColor,
                    fontWeight: FontWeight.w900, fontSize: 12, letterSpacing: 1.2)),
          ),
          const SizedBox(width: 16),
        ]),
      ),
      const Spacer(),

      // Image preview with scan overlay
      if (_imageBytes != null)
        AnimatedBuilder(
          animation: _pulseAnim,
          builder: (_, __) => Stack(alignment: Alignment.center, children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(28),
              child: Image.memory(_imageBytes!,
                  width: 250, height: 250, fit: BoxFit.cover),
            ),
            Container(
              width: 250, height: 250,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(28),
                color: Colors.black.withOpacity(0.4),
              ),
            ),
            Container(
              width: 250, height: 250,
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(28),
                border: Border.all(
                  color: _modeColor.withOpacity(0.35 + _pulseAnim.value * 0.5),
                  width: 2.5,
                ),
              ),
            ),
            // Horizontal scan line
            AnimatedBuilder(
              animation: _sweepAnim,
              builder: (_, __) => Positioned(
                top: 250 * _sweepAnim.value,
                child: Container(
                  width: 250, height: 2.5,
                  decoration: BoxDecoration(
                    gradient: LinearGradient(colors: [
                      Colors.transparent,
                      _modeColor.withOpacity(0.8),
                      Colors.transparent,
                    ]),
                  ),
                ),
              ),
            ),
            Column(mainAxisSize: MainAxisSize.min, children: [
              Container(
                width: 60, height: 60,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: _modeColor.withOpacity(0.2),
                  border: Border.all(color: _modeColor.withOpacity(0.7), width: 2),
                ),
                child: Icon(Icons.auto_awesome, color: _modeColor, size: 28),
              ),
              const SizedBox(height: 8),
              TX('Analyzing...', style: TextStyle(color: _modeColor,
                  fontWeight: FontWeight.w900, fontSize: 14)),
            ]),
          ]),
        ),

      const SizedBox(height: 36),
      SizedBox(
        width: 40, height: 40,
        child: CircularProgressIndicator(color: _modeColor, strokeWidth: 3),
      ),
      const SizedBox(height: 20),
      TX('${tr('CropO is analyzing your ')}$_modeEmoji',
          style: const TextStyle(color: Colors.white,
              fontWeight: FontWeight.w900, fontSize: 18)),
      const SizedBox(height: 8),
      TX(_scanningSubtitle,
          style: const TextStyle(color: Colors.white54, fontSize: 14, fontWeight: FontWeight.w500)),
      const Spacer(),
    ])),
  );

  String get _scanningSubtitle {
    switch (_mode) {
      case _ScanMode.roots:  return 'Analysing root health, rot & nutrient issues...';
      case _ScanMode.stem:   return 'Analysing stem health, canker & borer damage...';
      case _ScanMode.leaves: return 'Analysing leaf health, disease & pest damage...';
      case _ScanMode.fruit:  return 'Analysing fruit health, ripeness & defects...';
    }
  }

  // ════════════════════════════════════════════════════════════════
  // RESULT SCREEN
  // ════════════════════════════════════════════════════════════════
  Widget _buildResult(BuildContext context) {
    switch (_mode) {
      case _ScanMode.roots:
      case _ScanMode.stem:
      case _ScanMode.leaves:
      case _ScanMode.fruit:  return _buildPlantResult(context);
    }
  }

  // ── Plant Health result ───────────────────────────────────────
  // Returns a label describing which plant part was analysed
  String get _partAnalysedLabel {
    switch (_mode) {
      case _ScanMode.roots:  return '🌱 Root Analysis';
      case _ScanMode.stem:   return '🪴 Stem Analysis';
      case _ScanMode.leaves: return '🍃 Leaf Analysis';
      case _ScanMode.fruit:  return '🍎 Fruit Analysis';
    }
  }

  Widget _buildPlantResult(BuildContext context) {
    final r  = _result ?? {};
    final hs = (r['health_score'] as num?)?.toInt() ?? 0;
    final hc = _healthColor(hs);
    final disease = r['disease'] as Map<String, dynamic>?;
    final lighting = r['lighting'] as Map<String, dynamic>?;
    final fertilizer = r['fertilizer_suggestion'] as Map<String, dynamic>?;
    final recommendations = (r['additional_recommendations'] as List?)?.cast<dynamic>() ?? [];
    final cropConfidence = (r['crop_name_confidence'] as num?)?.toInt();

    return Scaffold(
      backgroundColor: const Color(0xFF080F09),
      body: SafeArea(child: Column(children: [
        // Header
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
          child: Row(children: [
            GestureDetector(
              onTap: _reset,
              child: Container(
                width: 40, height: 40,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withOpacity(0.08),
                  border: Border.all(color: Colors.white12, width: 1.5),
                ),
                child: const Icon(Icons.arrow_back_ios_new, color: Colors.white54, size: 16),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              // API may return Indic crop_name — use Text, not TX lookup.
              child: Text(r['crop_name']?.toString() ?? tr('Plant Scan'),
                  style: const TextStyle(color: Colors.white,
                      fontWeight: FontWeight.w900, fontSize: 20),
                  overflow: TextOverflow.ellipsis),
            ),
            // Health score badge
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: hc.withOpacity(0.18),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: hc.withOpacity(0.5)),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.favorite, color: hc, size: 14),
                const SizedBox(width: 5),
                TX('$hs%', style: TextStyle(color: hc,
                    fontWeight: FontWeight.w900, fontSize: 14)),
              ]),
            ),
          ]),
        ),

        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

              // ── Animated health meter ───────────────────────────────
              HealthMeterWidget(healthScore: hs),
              const SizedBox(height: 12),

              // Description card — replaces the old overallHealth/summary
              // card; this backend gives a plain visual description
              // instead of a separate health label, so the crop-name
              // confidence goes in the title instead.
              _resultCard(
                icon: Icons.eco, iconColor: const Color(0xFF00C853),
                title: cropConfidence != null
                    ? '${r['crop_name'] ?? tr('Plant')} · $cropConfidence% confident'
                    : tr('About This Plant'),
                // Server-translated description (Indic) — plain Text.
                child: Text(r['description']?.toString() ?? '',
                    style: const TextStyle(color: Colors.white70, fontSize: 14, height: 1.5)),
              ),
              const SizedBox(height: 12),

              // Disease — a single object here, not a list of multiple
              // possible diseases like the old schema assumed.
              if (disease != null) ...[
                _sectionHeader(Icons.coronavirus_outlined, 'Disease Check',
                    _sevColor(disease['severity']?.toString() ?? '')),
                Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.04),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: Colors.white.withOpacity(0.08)),
                  ),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Expanded(
                        child: Text(disease['name']?.toString() ?? '',
                            style: const TextStyle(color: Colors.white,
                                fontWeight: FontWeight.w800, fontSize: 15)),
                      ),
                      if (disease['confidence'] != null)
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                          decoration: BoxDecoration(
                            color: Colors.white.withOpacity(0.06),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Text('${disease['confidence']}%',
                              style: const TextStyle(color: Colors.white54,
                                  fontWeight: FontWeight.w700, fontSize: 13)),
                        ),
                    ]),
                    if (disease['evidence'] != null) ...[
                      const SizedBox(height: 6),
                      Text(disease['evidence'].toString(),
                          style: const TextStyle(color: Colors.white60,
                              fontSize: 14, height: 1.45)),
                    ],
                    if (disease['remedy'] != null && disease['remedy'].toString() != 'N/A') ...[
                      const SizedBox(height: 10),
                      const TX('REMEDY', style: TextStyle(color: Colors.white38,
                          fontWeight: FontWeight.w800, fontSize: 11, letterSpacing: 0.6)),
                      const SizedBox(height: 3),
                      Text(disease['remedy'].toString(),
                          style: const TextStyle(color: Colors.white70,
                              fontSize: 14, height: 1.45)),
                    ],
                  ]),
                ),
                const SizedBox(height: 12),
              ],

              // Lighting — condition enum stays English; recommendation is translated.
              if (lighting != null)
                _resultCard(
                  icon: Icons.wb_sunny_outlined, iconColor: Colors.amber,
                  title: '${tr('Lighting')} - ${lighting['condition'] ?? ''}',
                  child: Text(lighting['recommendation']?.toString() ?? '',
                      style: const TextStyle(color: Colors.white70, fontSize: 14, height: 1.5)),
                ),
              if (lighting != null) const SizedBox(height: 12),

              // Fertilizer suggestion — type/schedule/caution are translated.
              if (fertilizer != null)
                _resultCard(
                  icon: Icons.grass_outlined, iconColor: const Color(0xFF00C853),
                  title: fertilizer['type']?.toString() ?? tr('Fertilizer'),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    if (fertilizer['schedule'] != null)
                      Text(fertilizer['schedule'].toString(),
                          style: const TextStyle(color: Colors.white70, fontSize: 14, height: 1.5)),
                    if (fertilizer['caution'] != null) ...[
                      const SizedBox(height: 8),
                      Text(fertilizer['caution'].toString(),
                          style: TextStyle(color: Colors.orange.shade300, fontSize: 13, height: 1.4)),
                    ],
                  ]),
                ),
              if (fertilizer != null) const SizedBox(height: 12),

              // Additional recommendations — server-translated list items.
              if (recommendations.isNotEmpty)
                _resultCard(
                  icon: Icons.tips_and_updates, iconColor: Colors.amber,
                  title: tr('Additional Tips'),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start,
                    children: recommendations.map((tip) => Padding(
                      padding: const EdgeInsets.only(bottom: 8),
                      child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const Text('•  ', style: TextStyle(color: Colors.white70, fontSize: 14)),
                        Expanded(child: Text(tip.toString(),
                            style: const TextStyle(color: Colors.white70, fontSize: 14, height: 1.5))),
                      ]),
                    )).toList(),
                  ),
                ),

              const SizedBox(height: 24),
            ]),
          ),
        ),

        // Scan again button
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: GestureDetector(
            onTap: _reset,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 18),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFF00C853), Color(0xFF1B5E20)],
                ),
                borderRadius: BorderRadius.circular(36),
                boxShadow: [BoxShadow(
                    color: const Color(0xFF00C853).withOpacity(0.35),
                    blurRadius: 18, offset: const Offset(0, 6))],
              ),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                const Icon(Icons.refresh_rounded, color: Colors.white, size: 20),
                const SizedBox(width: 10),
                Text(AppStrings.of(context).scanAnother,
                    style: const TextStyle(color: Colors.white,
                        fontWeight: FontWeight.w900, fontSize: 16)),
              ]),
            ),
          ),
        ),
      ])),
    );
  }

  // ── Detection result (Fruit / Grape) ──────────────────────────
  Widget _buildDetectionResult(BuildContext context, String title) {
    final r = _result ?? {};
    final annotatedBytes = r['_annotatedBytes'] as Uint8List?;

    // Count extraction — try many possible field names
    int count = 0;
    for (final k in ['count','total_count','cluster_count','total_clusters',
                     'num_clusters','fruit_count','detected_count','num_detections','total','n']) {
      final v = r[k];
      if (v is int) { count = v; break; }
      if (v is num) { count = v.toInt(); break; }
    }
    if (count == 0) {
      final dets = r['detections'] ?? r['boxes'] ?? r['results'] ?? r['predictions'];
      if (dets is List) count = dets.length;
    }

    // Per-class breakdown if available
    final classCounts = <String, int>{};
    final dets = r['detections'] ?? r['boxes'] ?? r['results'] ?? r['predictions'];
    if (dets is List) {
      for (final d in dets) {
        if (d is Map) {
          final cls = (d['class'] ?? d['label'] ?? d['name'] ?? 'Item').toString();
          classCounts[cls] = (classCounts[cls] ?? 0) + 1;
        }
      }
    }

    final accentColor = _modeColor;

    return Scaffold(
      backgroundColor: const Color(0xFF080F09),
      body: SafeArea(child: Column(children: [

        // Header
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
          child: Row(children: [
            GestureDetector(
              onTap: _reset,
              child: Container(
                width: 40, height: 40,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withOpacity(0.08),
                  border: Border.all(color: Colors.white12, width: 1.5),
                ),
                child: const Icon(Icons.arrow_back_ios_new, color: Colors.white54, size: 16),
              ),
            ),
            const SizedBox(width: 12),
            TX(title, style: const TextStyle(color: Colors.white,
                fontWeight: FontWeight.w900, fontSize: 20)),
            const Spacer(),
          ]),
        ),

        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(16),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

              // Big count display
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(28),
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    colors: [accentColor.withOpacity(0.18), accentColor.withOpacity(0.05)],
                    begin: Alignment.topLeft, end: Alignment.bottomRight,
                  ),
                  borderRadius: BorderRadius.circular(28),
                  border: Border.all(color: accentColor.withOpacity(0.3), width: 1.5),
                ),
                child: Column(children: [
                  TX(_modeEmoji, style: const TextStyle(fontSize: 44)),
                  const SizedBox(height: 12),
                  TX('$count',
                      style: TextStyle(
                        color: accentColor,
                        fontWeight: FontWeight.w900,
                        fontSize: 72,
                        height: 1,
                      )),
                  const SizedBox(height: 6),
                  const TX('Fruits Detected',
                      style: TextStyle(color: Colors.white70,
                          fontWeight: FontWeight.w700, fontSize: 15)),
                ]),
              ),
              const SizedBox(height: 16),

              // Annotated image
              if (annotatedBytes != null) ...[
                _sectionHeader(Icons.image_outlined, 'Annotated Result', accentColor),
                ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: Image.memory(annotatedBytes, fit: BoxFit.contain,
                      width: double.infinity),
                ),
                const SizedBox(height: 16),
              ] else if (_imageBytes != null) ...[
                _sectionHeader(Icons.image_outlined, 'Scanned Image', accentColor),
                ClipRRect(
                  borderRadius: BorderRadius.circular(20),
                  child: Image.memory(_imageBytes!, fit: BoxFit.contain,
                      width: double.infinity),
                ),
                const SizedBox(height: 16),
              ],

              // Per-class breakdown
              if (classCounts.isNotEmpty) ...[
                _sectionHeader(Icons.bar_chart, 'Detection Breakdown', accentColor),
                ...classCounts.entries.map((e) => Container(
                  margin: const EdgeInsets.only(bottom: 8),
                  padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.04),
                    borderRadius: BorderRadius.circular(16),
                    border: Border.all(color: Colors.white.withOpacity(0.08)),
                  ),
                  child: Row(children: [
                    Container(
                      width: 36, height: 36,
                      decoration: BoxDecoration(
                        color: accentColor.withOpacity(0.15),
                        borderRadius: BorderRadius.circular(10),
                      ),
                      child: Center(
                        child: TX(_fruitEmoji(e.key),
                            style: const TextStyle(fontSize: 18)),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(child: TX(e.key,
                        style: const TextStyle(color: Colors.white,
                            fontWeight: FontWeight.w700, fontSize: 15))),
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
                      decoration: BoxDecoration(
                        color: accentColor.withOpacity(0.2),
                        borderRadius: BorderRadius.circular(12),
                      ),
                      child: TX('${e.value}',
                          style: TextStyle(color: accentColor,
                              fontWeight: FontWeight.w900, fontSize: 15)),
                    ),
                  ]),
                )),
                const SizedBox(height: 16),
              ],

              // Raw confidence/scores if present
              if (r['confidence'] != null || r['score'] != null)
                _cardBase(child: Row(children: [
                  const Icon(Icons.verified, color: Color(0xFF00C853), size: 18),
                  const SizedBox(width: 10),
                  Text(AppStrings.of(context).confidence,
                      style: const TextStyle(color: Colors.white70,
                          fontWeight: FontWeight.w700, fontSize: 14)),
                  const Spacer(),
                  TX('${((r['confidence'] ?? r['score'] as num) * 100).toStringAsFixed(1)}%',
                      style: const TextStyle(color: Color(0xFF00C853),
                          fontWeight: FontWeight.w900, fontSize: 15)),
                ])),

              const SizedBox(height: 24),
            ]),
          ),
        ),

        // Scan again
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: GestureDetector(
            onTap: _reset,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 18),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [accentColor, _darken(accentColor, 0.2)],
                ),
                borderRadius: BorderRadius.circular(36),
                boxShadow: [BoxShadow(
                    color: accentColor.withOpacity(0.35),
                    blurRadius: 18, offset: const Offset(0, 6))],
              ),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                const Icon(Icons.refresh_rounded, color: Colors.white, size: 20),
                const SizedBox(width: 10),
                Text(AppStrings.of(context).scanAnother,
                    style: const TextStyle(color: Colors.white,
                        fontWeight: FontWeight.w900, fontSize: 16)),
              ]),
            ),
          ),
        ),
      ])),
    );
  }

  // ── Shared UI helpers ─────────────────────────────────────────
  Widget _resultCard({
    required IconData icon,
    required Color iconColor,
    required String title,
    required Widget child,
  }) {
    return _cardBase(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Icon(icon, color: iconColor, size: 16),
        const SizedBox(width: 8),
        TX(title, style: TextStyle(color: iconColor,
            fontWeight: FontWeight.w800, fontSize: 14)),
      ]),
      const SizedBox(height: 10),
      child,
    ]));
  }


  // ── Fruit Gemini result — count + health + weight ─────────────────────
  Widget _buildFruitGeminiResult(BuildContext context) {
    final r = _result ?? {};
    const accent = Color(0xFFFF6F00);
    final fruits = (r['fruits'] as List?)?.cast<Map>() ?? [];
    final total  = (r['totalFruitCount'] as int?) ?? fruits.fold<int>(0, (s, f) => s + ((f['count'] as int?) ?? 0));
    final summary     = r['imageSummary']  as String? ?? '';
    final farmingTip  = r['farmingTip']    as String? ?? '';

    return Scaffold(
      backgroundColor: const Color(0xFF080F09),
      body: SafeArea(child: Column(children: [
        // Header
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
          child: Row(children: [
            GestureDetector(
              onTap: _reset,
              child: Container(
                width: 40, height: 40,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: Colors.white.withOpacity(0.08),
                  border: Border.all(color: Colors.white12, width: 1.5),
                ),
                child: const Icon(Icons.arrow_back_ios_new, color: Colors.white54, size: 16),
              ),
            ),
            const SizedBox(width: 12),
            Text(AppStrings.of(context).fruitAnalysis, style: const TextStyle(color: Colors.white,
                fontWeight: FontWeight.w900, fontSize: 20)),
            const Spacer(),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: accent.withOpacity(0.15),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: accent.withOpacity(0.4)),
              ),
              child: const TX('CropO', style: TextStyle(color: accent,
                  fontWeight: FontWeight.w800, fontSize: 13)),
            ),
          ]),
        ),

        Expanded(child: SingleChildScrollView(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [

            // Annotated or original scanned image
            Builder(builder: (_) {
              final annotated = _result?['_annotatedBytes'] as Uint8List?;
              final displayBytes = annotated ?? _imageBytes;
              if (displayBytes == null) return const SizedBox.shrink();
              return Column(children: [
                Stack(children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(20),
                    child: Image.memory(displayBytes, fit: BoxFit.cover,
                        width: double.infinity, height: 220),
                  ),
                  if (annotated != null)
                    Positioned(
                      top: 10, right: 10,
                      child: Container(
                        padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                        decoration: BoxDecoration(
                          color: Colors.black.withOpacity(0.6),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(color: accent.withOpacity(0.5)),
                        ),
                        child: const Row(mainAxisSize: MainAxisSize.min, children: [
                          Icon(Icons.auto_awesome, color: Color(0xFFFF6F00), size: 12),
                          SizedBox(width: 5),
                          TX('ANNOTATED', style: TextStyle(
                              color: Color(0xFFFF6F00),
                              fontWeight: FontWeight.w900, fontSize: 12,
                              letterSpacing: 1)),
                        ]),
                      ),
                    ),
                ]),
                const SizedBox(height: 16),
              ]);
            }),

            // Total count banner
            Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 20, horizontal: 24),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [accent.withOpacity(0.20), accent.withOpacity(0.05)],
                  begin: Alignment.topLeft, end: Alignment.bottomRight,
                ),
                borderRadius: BorderRadius.circular(24),
                border: Border.all(color: accent.withOpacity(0.35), width: 1.5),
              ),
              child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                const TX('🍎', style: TextStyle(fontSize: 36)),
                const SizedBox(width: 16),
                Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  TX('$total',
                      style: const TextStyle(color: accent, fontWeight: FontWeight.w900,
                          fontSize: 52, height: 1)),
                  Text(AppStrings.of(context).totalFruitsDetected,
                      style: const TextStyle(color: Colors.white60,
                          fontWeight: FontWeight.w700, fontSize: 14)),
                ]),
              ]),
            ),
            const SizedBox(height: 20),

            // Summary
            if (summary.isNotEmpty) ...[
              _sectionHeader(Icons.info_outline, 'Image Summary', accent),
              _cardBase(child: TX(summary,
                  style: const TextStyle(color: Colors.white70,
                      fontSize: 14, height: 1.6))),
              const SizedBox(height: 12),
            ],

            // Per-fruit cards
            if (fruits.isNotEmpty) ...[
              _sectionHeader(Icons.spa_outlined, 'Fruit-by-Fruit Analysis', accent),
              ...fruits.map((fruit) {
                final name    = fruit['name']  as String? ?? 'Unknown';
                final count   = fruit['count'] as int?    ?? 0;
                final emoji   = fruit['emoji'] as String? ?? '🍎';
                final health  = fruit['health']  as Map?  ?? {};
                final weight  = fruit['weight']  as Map?  ?? {};

                final healthLabel  = health['overallHealth'] as String? ?? 'Unknown';
                final healthScore  = health['healthScore']   as int?    ?? 0;
                final ripeness     = health['ripeness']      as String? ?? '';
                final color_       = health['color']         as String? ?? '';
                final defects      = health['defects']       as String? ?? 'None';
                final recommendation = health['recommendation'] as String? ?? '';

                final avgWeightG   = (weight['estimatedWeightGrams'] as num?)?.toDouble() ?? 0;
                final totalWeightKg = (weight['totalWeightKg'] as num?)?.toDouble() ?? 0;
                final weightBasis  = weight['weightBasis'] as String? ?? '';

                // Health score colour
                Color scoreColor;
                if (healthScore >= 90) {
                  scoreColor = const Color(0xFF00C853);
                } else if (healthScore >= 70) scoreColor = const Color(0xFF8BC34A);
                else if (healthScore >= 50) scoreColor = const Color(0xFFFBC02D);
                else                        scoreColor = const Color(0xFFE53935);

                return Container(
                  margin: const EdgeInsets.only(bottom: 16),
                  decoration: BoxDecoration(
                    color: Colors.white.withOpacity(0.04),
                    borderRadius: BorderRadius.circular(22),
                    border: Border.all(color: Colors.white.withOpacity(0.08)),
                  ),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    // Fruit header
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                      child: Row(children: [
                        Container(
                          width: 48, height: 48,
                          decoration: BoxDecoration(
                            color: accent.withOpacity(0.12),
                            borderRadius: BorderRadius.circular(14),
                          ),
                          child: Center(child: TX(emoji,
                              style: const TextStyle(fontSize: 26))),
                        ),
                        const SizedBox(width: 12),
                        Expanded(child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start, children: [
                          TX(name, style: const TextStyle(color: Colors.white,
                              fontWeight: FontWeight.w900, fontSize: 16)),
                          TX('$count${tr(' fruit')}${count == 1 ? "" : "s"}${tr(' detected')}',
                              style: const TextStyle(color: Colors.white54,
                                  fontSize: 14, fontWeight: FontWeight.w600)),
                        ])),
                        // Health badge
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                          decoration: BoxDecoration(
                            color: scoreColor.withOpacity(0.15),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(color: scoreColor.withOpacity(0.5)),
                          ),
                          child: TX(healthLabel,
                              style: TextStyle(color: scoreColor,
                                  fontWeight: FontWeight.w800, fontSize: 13)),
                        ),
                      ]),
                    ),

                    // Health score bar
                    Padding(
                      padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        Row(children: [
                          Text(AppStrings.of(context).healthScore, style: const TextStyle(color: Colors.white54,
                              fontSize: 14, fontWeight: FontWeight.w600)),
                          const Spacer(),
                          TX('$healthScore / 100',
                              style: TextStyle(color: scoreColor,
                                  fontWeight: FontWeight.w900, fontSize: 14)),
                        ]),
                        const SizedBox(height: 6),
                        ClipRRect(
                          borderRadius: BorderRadius.circular(6),
                          child: LinearProgressIndicator(
                            value: healthScore / 100.0,
                            backgroundColor: Colors.white12,
                            valueColor: AlwaysStoppedAnimation<Color>(scoreColor),
                            minHeight: 8,
                          ),
                        ),
                      ]),
                    ),

                    // Details grid
                    Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(children: [
                        _fruitDetailRow('🌈', 'Color / Appearance', color_),
                        if (ripeness.isNotEmpty)
                          _fruitDetailRow('⏱️', 'Ripeness', ripeness),
                        if (defects.isNotEmpty && defects.toLowerCase() != 'none')
                          _fruitDetailRow('⚠️', 'Defects', defects),
                        if (recommendation.isNotEmpty)
                          _fruitDetailRow('💡', 'Recommendation', recommendation),

                        // Weight section
                        const Divider(color: Colors.white12, height: 24),
                        _fruitDetailRow('⚖️', 'Avg Weight / Fruit',
                            '${avgWeightG.toStringAsFixed(0)} g'),
                        _fruitDetailRow('📦', 'Total Batch Weight',
                            '${totalWeightKg.toStringAsFixed(2)} kg'),
                        if (weightBasis.isNotEmpty)
                          _fruitDetailRow('ℹ️', 'Weight Basis', weightBasis),
                      ]),
                    ),
                  ]),
                );
              }),
              const SizedBox(height: 8),
            ],

            // Farming tip
            if (farmingTip.isNotEmpty) ...[
              _sectionHeader(Icons.tips_and_updates_outlined, 'Farming Tip', const Color(0xFF00C853)),
              _cardBase(child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const TX('🌾', style: TextStyle(fontSize: 20)),
                const SizedBox(width: 10),
                Expanded(child: TX(farmingTip,
                    style: const TextStyle(color: Colors.white70,
                        fontSize: 14, height: 1.6))),
              ])),
              const SizedBox(height: 24),
            ],
          ]),
        )),

        // Scan again button
        Padding(
          padding: const EdgeInsets.fromLTRB(20, 0, 20, 20),
          child: GestureDetector(
            onTap: _reset,
            child: Container(
              width: double.infinity,
              padding: const EdgeInsets.symmetric(vertical: 18),
              decoration: BoxDecoration(
                gradient: const LinearGradient(
                  colors: [Color(0xFFFF6F00), Color(0xFFE65100)],
                ),
                borderRadius: BorderRadius.circular(28),
                boxShadow: [BoxShadow(
                  color: const Color(0xFFFF6F00).withOpacity(0.35),
                  blurRadius: 16, offset: const Offset(0, 6),
                )],
              ),
              child: const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                Icon(Icons.camera_alt_outlined, color: Colors.white, size: 20),
                SizedBox(width: 10),
                TX('Scan Another Image',
                    style: TextStyle(color: Colors.white,
                        fontWeight: FontWeight.w900, fontSize: 15)),
              ]),
            ),
          ),
        ),
      ])),
    );
  }

  // Helper: detail row inside fruit card
  Widget _fruitDetailRow(String emoji, String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 8),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      TX(emoji, style: const TextStyle(fontSize: 15)),
      const SizedBox(width: 8),
      SizedBox(width: 110, child: TX(label,
          style: const TextStyle(color: Colors.white38,
              fontSize: 14, fontWeight: FontWeight.w600))),
      Expanded(child: TX(value,
          style: const TextStyle(color: Colors.white70,
              fontSize: 14, fontWeight: FontWeight.w700, height: 1.4))),
    ]),
  );

  Widget _cardBase({required Widget child}) => Container(
    margin: const EdgeInsets.only(bottom: 4),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(
      color: Colors.white.withOpacity(0.04),
      borderRadius: BorderRadius.circular(20),
      border: Border.all(color: Colors.white.withOpacity(0.08)),
    ),
    child: child,
  );

  Widget _sectionHeader(IconData icon, String label, Color color) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(children: [
      Icon(icon, color: color, size: 16),
      const SizedBox(width: 8),
      TX(label, style: TextStyle(color: color,
          fontWeight: FontWeight.w800, fontSize: 14, letterSpacing: 0.3)),
    ]),
  );

  Widget _issueChip(dynamic d, Color Function(String) colorFn) {
    final m = d as Map<String, dynamic>;
    final sev = m['severity']?.toString() ?? '';
    final color = colorFn(sev);
    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: color.withOpacity(0.06),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: color.withOpacity(0.25)),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Expanded(child: TX(m['name']?.toString() ?? '',
              style: const TextStyle(color: Colors.white,
                  fontWeight: FontWeight.w800, fontSize: 15))),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: color.withOpacity(0.18),
              borderRadius: BorderRadius.circular(10),
            ),
            child: TX(sev, style: TextStyle(color: color,
                fontWeight: FontWeight.w900, fontSize: 13)),
          ),
        ]),
        if (m['description'] != null) ...[
          const SizedBox(height: 6),
          TX(m['description'].toString(),
              style: const TextStyle(color: Colors.white60,
                  fontSize: 14, height: 1.45)),
        ],
        if (m['affectedParts'] != null) ...[
          const SizedBox(height: 4),
          TX('${tr('Parts: ')}${m['affectedParts']}',
              style: const TextStyle(color: Colors.white38, fontSize: 13)),
        ],
      ]),
    );
  }

  String _fruitEmoji(String cls) {
    final lower = cls.toLowerCase();
    if (lower.contains('apple')) return '🍎';
    if (lower.contains('orange')) return '🍊';
    if (lower.contains('pomegranate')) return '🫐';
    if (lower.contains('kiwi')) return '🥝';
    if (lower.contains('lime')) return '🍋';
    if (lower.contains('peach')) return '🍑';
    if (lower.contains('pear')) return '🍐';
    if (lower.contains('plum')) return '🫐';
    return '🍏';
  }

  // ── Static helpers for mode props ─────────────────────────────
  Color _modeColorFor(_ScanMode m) {
    switch (m) {
      case _ScanMode.roots:  return const Color(0xFF6D4C41);
      case _ScanMode.stem:   return const Color(0xFF558B2F);
      case _ScanMode.leaves: return const Color(0xFF00C853);
      case _ScanMode.fruit:  return const Color(0xFFFF6F00);
    }
  }
  String _modeEmojiFor(_ScanMode m) {
    switch (m) {
      case _ScanMode.roots:  return '🌱';
      case _ScanMode.stem:   return '🎋'; // bamboo stem — clearly represents a stem
      case _ScanMode.leaves: return '🍃';
      case _ScanMode.fruit:  return '🍎';
    }
  }
  String _modeLabelFor(_ScanMode m) {
    switch (m) {
      case _ScanMode.roots:  return 'ROOTS';
      case _ScanMode.stem:   return 'STEM';
      case _ScanMode.leaves: return 'LEAVES';
      case _ScanMode.fruit:  return 'FRUIT';
    }
  }
}

// ── Arc painter for rotating ring on idle screen ──────────────────
class _ArcPainter extends CustomPainter {
  final Color color;
  final double progress;
  const _ArcPainter(this.color, this.progress);

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = color.withOpacity(0.65)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5
      ..strokeCap = StrokeCap.round;

    final rect = Rect.fromLTWH(0, 0, size.width, size.height);
    canvas.drawArc(rect, -1.57 + progress * 6.28, 1.2, false, paint);

    final paint2 = Paint()
      ..color = color.withOpacity(0.3)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    canvas.drawArc(rect, -1.57 + progress * 6.28 + 3.14, 0.8, false, paint2);
  }

  @override
  bool shouldRepaint(_ArcPainter old) => old.progress != progress;
}

// ── Scan line sweep painter ────────────────────────────────────────
class _ScanLinePainter extends CustomPainter {
  final double progress;
  final Color color;
  const _ScanLinePainter(this.progress, this.color);

  @override
  void paint(Canvas canvas, Size size) {
    final y = size.height * progress;
    final paint = Paint()
      ..shader = LinearGradient(
        colors: [Colors.transparent, color.withOpacity(0.7), Colors.transparent],
      ).createShader(Rect.fromLTWH(0, y - 1, size.width, 2));
    canvas.drawRect(Rect.fromLTWH(0, y - 1, size.width, 2.5), paint);
  }

  @override
  bool shouldRepaint(_ScanLinePainter old) => old.progress != progress;
}

// ── Shared colour darken helper ───────────────────────────────────
Color _darken(Color c, double amount) {
  final hsl = HSLColor.fromColor(c);
  return hsl.withLightness((hsl.lightness - amount).clamp(0.0, 1.0)).toColor();
}

// ═══════════════════════════════════════════════════════════════════
// GRAPE COUNT PANEL  –  API-powered grape cluster counter
// API: https://planeteyefarm12-fruit-grape-counter.hf.space
// ═══════════════════════════════════════════════════════════════════
class GrapeCountPanel extends StatefulWidget {
  final VoidCallback onClose;
  /// Plot's crop name from the registration form. Used to resolve which of
  /// the 13 per-fruit detector endpoints to call. May be null when the panel
  /// is opened from a context that has no field (e.g. side-panel factory).
  final String? cropName;
  /// Plot's area string from the registration form (e.g. "5.2 acres"),
  /// used only to extrapolate the per-acre yield estimate to a whole-farm
  /// figure. Optional — the farm-total row just doesn't show if this isn't
  /// parseable or wasn't passed in.
  final String? fieldArea;
  const GrapeCountPanel({super.key, required this.onClose, this.cropName, this.fieldArea});
  @override
  State<GrapeCountPanel> createState() => _GrapeCountPanelState();
}

enum _GrapeMode { idle, camera, recording, video, processing }

/// Per-fruit counter routing.
///
/// api.crop-o.com exposes dedicated `/<fruit>/image` and `/<fruit>/video`
/// endpoints for trained models (mango, banana, guava, papaya, pomegranate,
/// lemon, orange, cabbage, chilli, plus generic /fruits). Which fruit is
/// chosen comes from the farmer's explicit pick (or plot cropName aliases).
///
/// Fruits without a dedicated model still appear in the picker and route
/// to `/fruits/image|video` via `_availableSlugs` fallback.
/// Parsed shape of every /*/image and /*/video response — confirmed against
/// the live Swagger docs: {"fruit":"...", "counts":{...}, "total":N,
/// "annotated_image_base64":"..."}. Same shape for dedicated (mango, banana,
/// guava, papaya) and merged (fruits.pt) endpoints alike.
/// Plays a list of independently-annotated frames back like a short video —
/// see the field comment on GrapeCountPanel's _annotatedVideoFrames for why
/// this is built from a real image sequence rather than a decoded video
/// file. Play/pause plus a scrub bar so a farmer can step through frames
/// slowly too, not just watch it auto-play.
class _AnnotatedFramePlayer extends StatefulWidget {
  final List<Uint8List> frames;
  const _AnnotatedFramePlayer({required this.frames});

  @override
  State<_AnnotatedFramePlayer> createState() => _AnnotatedFramePlayerState();
}

class _AnnotatedFramePlayerState extends State<_AnnotatedFramePlayer> {
  int _index = 0;
  bool _playing = true;
  Timer? _timer;
  static const _frameDuration = Duration(milliseconds: 500); // ~2 fps

  @override
  void initState() {
    super.initState();
    _startTimer();
  }

  void _startTimer() {
    _timer?.cancel();
    _timer = Timer.periodic(_frameDuration, (_) {
      if (!mounted || widget.frames.isEmpty) return;
      setState(() => _index = (_index + 1) % widget.frames.length);
    });
  }

  void _togglePlay() {
    setState(() => _playing = !_playing);
    if (_playing) {
      _startTimer();
    } else {
      _timer?.cancel();
    }
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (widget.frames.isEmpty) return const SizedBox.shrink();
    return Column(children: [
      ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Stack(alignment: Alignment.bottomRight, children: [
          Image.memory(widget.frames[_index], fit: BoxFit.contain, width: double.infinity,
              gaplessPlayback: true),
          Positioned(
            right: 10, bottom: 10,
            child: GestureDetector(
              onTap: _togglePlay,
              child: Container(
                width: 40, height: 40,
                decoration: BoxDecoration(color: Colors.black.withOpacity(0.55), shape: BoxShape.circle),
                child: Icon(_playing ? Icons.pause_rounded : Icons.play_arrow_rounded,
                    color: Colors.white, size: 22),
              ),
            ),
          ),
        ]),
      ),
      const SizedBox(height: 8),
      Row(children: [
        TX('${_index + 1}/${widget.frames.length}',
            style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Colors.grey.shade600)),
        const SizedBox(width: 8),
        Expanded(
          child: SliderTheme(
            data: SliderTheme.of(context).copyWith(
              trackHeight: 3,
              thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 6),
              activeTrackColor: const Color(0xFF9333EA),
              thumbColor: const Color(0xFF9333EA),
              inactiveTrackColor: Colors.grey.shade300,
            ),
            child: Slider(
              value: _index.toDouble(),
              min: 0,
              max: (widget.frames.length - 1).toDouble(),
              divisions: widget.frames.length > 1 ? widget.frames.length - 1 : null,
              onChanged: (v) {
                _timer?.cancel();
                setState(() { _playing = false; _index = v.round(); });
              },
            ),
          ),
        ),
      ]),
    ]);
  }
}

class _FruitCountResult {
  final String fruit;
  final Map<String, int> counts;
  final int total;
  final Uint8List? annotatedImageBytes;
  const _FruitCountResult({
    required this.fruit,
    required this.counts,
    required this.total,
    this.annotatedImageBytes,
  });
}

class _FruitDetector {
  /// Canonical fruit slug used in the URL (e.g. `mango`, `dragonfruit`).
  final String slug;
  /// Display name shown in the UI (e.g. `Mango`).
  final String display;
  /// Single-character emoji used in chips/headers.
  final String emoji;
  const _FruitDetector(this.slug, this.display, this.emoji);

  /// Master list — UI options for CROPO Cam. Dedicated `/<slug>/image|video`
  /// routing is controlled by `_availableSlugs` (must match api.crop-o.com).
  static const all = <_FruitDetector>[
    _FruitDetector('mango',        'Mango',        '🥭'),
    _FruitDetector('chikoo',       'Chikoo',       '🟤'),
    _FruitDetector('banana',       'Banana',       '🍌'),
    _FruitDetector('kiwi',         'Kiwi',         '🥝'),
    _FruitDetector('guava',        'Guava',        '🟢'),
    _FruitDetector('papaya',       'Papaya',       '🍈'),
    _FruitDetector('dragonfruit',  'Dragon Fruit', '🐲'),
    _FruitDetector('pomegranate',  'Pomegranate',  '🔴'),
    _FruitDetector('apple',        'Apple',        '🍎'),
    _FruitDetector('orange',       'Orange',       '🍊'),
    _FruitDetector('lemon',        'Lemon',        '🍋'),
    _FruitDetector('cabbage',      'Cabbage',      '🥬'),
    _FruitDetector('chilli',       'Chilli',       '🌶️'),
    _FruitDetector('watermelon',   'Watermelon',   '🍉'),
    _FruitDetector('strawberry',   'Strawberry',   '🍓'),
    // Grapes is the legacy detector — kept under the same routing so the
    // image/video endpoint resolution is uniform.
    _FruitDetector('grape',        'Grape',        '🍇'),
  ];

  /// Resolves a free-form crop name from the registration form. Handles
  /// plurals, hyphens, and a few common Indian/regional aliases. Returns
  /// null when no supported detector matches.
  static _FruitDetector? resolve(String? cropName) {
    if (cropName == null) return null;
    final key = cropName.trim().toLowerCase()
        .replaceAll(RegExp(r'[\s\-_]+'), '');
    if (key.isEmpty) return null;
    const aliases = <String, String>{
      // mango
      'mango': 'mango', 'mangoes': 'mango', 'mangos': 'mango',
      'aam': 'mango', 'hapus': 'mango', 'alphonso': 'mango',
      'kesar': 'mango', 'dasheri': 'mango', 'langra': 'mango',
      // chikoo / sapodilla
      'chikoo': 'chikoo', 'chiku': 'chikoo', 'sapota': 'chikoo',
      'sapodilla': 'chikoo',
      // banana
      'banana': 'banana', 'bananas': 'banana', 'kela': 'banana',
      'plantain': 'banana',
      // kiwi
      'kiwi': 'kiwi', 'kiwis': 'kiwi', 'kiwifruit': 'kiwi',
      // guava
      'guava': 'guava', 'guavas': 'guava', 'amrud': 'guava', 'peru': 'guava',
      // papaya
      'papaya': 'papaya', 'papayas': 'papaya', 'papita': 'papaya',
      // dragonfruit
      'dragonfruit': 'dragonfruit', 'dragon': 'dragonfruit',
      'pitaya': 'dragonfruit', 'pitahaya': 'dragonfruit',
      // pomegranate
      'pomegranate': 'pomegranate', 'pomegranates': 'pomegranate',
      'anar': 'pomegranate', 'dalim': 'pomegranate',
      // apple
      'apple': 'apple', 'apples': 'apple', 'seb': 'apple',
      // orange
      'orange': 'orange', 'oranges': 'orange', 'santra': 'orange',
      'mandarin': 'orange', 'kinnow': 'orange',
      // lemon / lime
      'lemon': 'lemon', 'lemons': 'lemon', 'nimbu': 'lemon',
      'lime': 'lemon', 'limes': 'lemon',
      // cabbage
      'cabbage': 'cabbage', 'cabbages': 'cabbage',
      'bandgobhi': 'cabbage', 'patagobhi': 'cabbage', 'gobhi': 'cabbage',
      // chilli / chili / pepper
      'chilli': 'chilli', 'chili': 'chilli', 'chillies': 'chilli',
      'chilis': 'chilli', 'mirchi': 'chilli', 'mirch': 'chilli',
      'lalmirch': 'chilli', 'greenchilli': 'chilli', 'redchilli': 'chilli',
      // watermelon
      'watermelon': 'watermelon', 'watermelons': 'watermelon',
      'tarbooz': 'watermelon', 'tarbuj': 'watermelon',
      // strawberry
      'strawberry': 'strawberry', 'strawberries': 'strawberry',
      // grape (legacy)
      'grape': 'grape', 'grapes': 'grape', 'angoor': 'grape',
    };
    final slug = aliases[key];
    if (slug == null) return null;
    return all.firstWhere((d) => d.slug == slug);
  }
}

/// Typical reference figures per fruit — average single-fruit weight,
/// typical yield per mature plant/vine/tree per season, and a typical
/// planting density. These are commonly-cited horticultural ballparks for
/// a healthy plant under normal growing conditions, NOT measured from any
/// specific farm — used only for the "reference" side of the Yield
/// Overview dashboard, clearly separate from the actual detection count.
/// Static and offline by design — no AI call needed to look these up.
class _FruitReference {
  final double avgWeightG;
  final double yieldPerPlantKg;
  final double plantsPerAcre;
  const _FruitReference(this.avgWeightG, this.yieldPerPlantKg, this.plantsPerAcre);
}

const Map<String, _FruitReference> _fruitReferenceFigures = {
  'mango':        _FruitReference(200, 80,  70),
  'chikoo':       _FruitReference(100, 150, 70),
  'banana':       _FruitReference(120, 25,  600),
  'kiwi':         _FruitReference(90,  25,  500),
  'guava':        _FruitReference(150, 50,  300),
  'papaya':       _FruitReference(900, 40,  800),
  'dragonfruit':  _FruitReference(350, 10,  1200),
  'pomegranate':  _FruitReference(250, 50,  300),
  'apple':        _FruitReference(150, 40,  200),
  'orange':       _FruitReference(150, 60,  150),
  'lemon':        _FruitReference(80,  40,  200),
  'cabbage':      _FruitReference(1200, 2,   12000),
  'chilli':       _FruitReference(8,   0.8, 12000),
  'watermelon':   _FruitReference(4000, 15, 1000),
  'strawberry':   _FruitReference(20,  0.4, 15000),
  // Grapes are counted by cluster, not individual berry.
  'grape':        _FruitReference(300, 15,  700),
};

/// Single bar in the Yield Overview bar chart — `measured: true` marks
/// figures that combine a real detection count with Gemini's reference
/// weight/rate, vs. plain reference-only figures.
class _YieldBarItem {
  final String label;
  final double kg;
  final bool measured;
  const _YieldBarItem(this.label, this.kg, this.measured);
}

class _GrapeCountPanelState extends State<GrapeCountPanel>
    with TickerProviderStateMixin {

  // ── User-selected fruit detector ─────────────────────────────────────
  // First page of this panel is always fruit selection — no auto-detect,
  // no API key needed for it. The plot's registered crop (if resolvable)
  // is pre-highlighted as a suggestion, but the farmer always picks
  // explicitly before any capture UI is reachable.
  _FruitDetector? _detector;
  bool _fruitPageConfirmed = false;
  // Off by default — ticking this is the ONLY way Gemini gets called from
  // this panel. Unticked: plain YOLO count + a normal message, no network
  // AI call, no yield/quality dashboard. Ticked: also runs a Gemini vision
  // pass on the captured photo (or a video's first frame) for a
  // quality/ripeness read plus reference weight/yield figures.
  bool _yieldAnalysisEnabled = false;

  // A DIFFERENT feature from the ripeness/quality toggle above — this
  // takes the plot's area and extrapolates the counted fruit density
  // into a total yield figure for the whole plot, via a real backend
  // endpoint (not Gemini). Kept as its own separate checkbox rather
  // than folded into _yieldAnalysisEnabled, since that one is about
  // per-photo ripeness/quality, not plot-wide yield extrapolation —
  // conflating the two under one toggle would make both harder to
  // reason about.
  bool _getTotalYieldEnabled = false;
  final _plotAreaCtrl = TextEditingController();

  bool get _isSupported => _detector != null;
  bool get _isGrape => _detector?.slug == 'grape';

  // ── HF API endpoints ──────────────────────────────────────────────────
  static String get _apiBase => AppEnv.scannerApiBase;
  // Dedicated models currently live on https://api.crop-o.com/docs
  // (/<slug>/image + /<slug>/video). Anything else falls back to /fruits.
  static const Set<String> _availableSlugs = {
    'mango',
    'banana',
    'guava',
    'papaya',
    'pomegranate',
    'lemon',
    'orange',
    'cabbage',
    'chilli',
  };
  String get _resolvedSlug {
    final slug = _detector?.slug ?? '';
    // Use the dedicated endpoint only if that fruit actually has a .pt file.
    // Anything else (including a fruit Gemini correctly identifies but we
    // have no model for) falls back to the generic fruits.pt detector.
    return _availableSlugs.contains(slug) ? slug : 'fruits';
  }
  String get _imageEndpoint => '$_apiBase/$_resolvedSlug/image';
  String get _annotatedVideoEndpoint => '$_apiBase/$_resolvedSlug/video';
  String get _countVideoEndpoint => '$_apiBase/$_resolvedSlug/video';
  String get _frameEndpoint => _imageEndpoint;

  // Server default is conf=0.35, which misses grape clusters on typical
  // phone photos (same image: 6 at 0.35, 9 at 0.20). Grape uses the lower
  // threshold; other fruits get a milder bump.
  Uri _countUri(String endpoint) {
    final uri = Uri.parse(endpoint);
    if (uri.queryParameters.containsKey('conf')) return uri;
    return uri.replace(queryParameters: {
      ...uri.queryParameters,
      'conf': _isGrape ? '0.2' : '0.25',
    });
  }
  // Only an ngrok tunnel needs this header (it skips ngrok's interstitial
  // page). The scanner now lives on api.crop-o.com, where it does nothing —
  // but on Flutter WEB, any custom request header turns every upload into a
  // CORS "preflighted" request that the server must explicitly allow. If it
  // doesn't, Chrome blocks the call and the app reports "Unable to connect"
  // even though the server is up. Phones don't enforce CORS, so it only ever
  // fails in the browser. Sending it only to ngrok hosts removes that risk;
  // a plain multipart upload needs no preflight.
  static Map<String, String> get _ngrokHeader =>
      _apiBase.contains('ngrok')
          ? const {'ngrok-skip-browser-warning': 'true'}
          : const {};

  // ── UI label adapters ─────────────────────────────────────────────────
  String get _unitSingular =>
      _isGrape ? 'cluster' : (_detector?.display.toLowerCase() ?? 'fruit');
  String _unitWord(int n) => '$_unitSingular${n == 1 ? '' : 's'}';

  // Row for the Yield Overview dashboard — `measured: true` gives it a
  // subtle highlighted pill, for the figures that combine a real detection
  // count with Gemini's reference weight/rate (as opposed to the plain
  // reference-only rows).
  Color _qualityColor(String q) {
    switch (q.toLowerCase()) {
      case 'excellent': return const Color(0xFF2E7D32);
      case 'good':       return const Color(0xFF43A047);
      case 'fair':       return const Color(0xFFF57C00);
      case 'poor':       return const Color(0xFFD32F2F);
      default:           return Colors.grey;
    }
  }

  IconData _qualityIcon(String q) {
    switch (q.toLowerCase()) {
      case 'excellent': return Icons.sentiment_very_satisfied_rounded;
      case 'good':       return Icons.sentiment_satisfied_rounded;
      case 'fair':       return Icons.sentiment_neutral_rounded;
      case 'poor':       return Icons.sentiment_dissatisfied_rounded;
      default:           return Icons.help_outline_rounded;
    }
  }

  Widget _yieldRow(String label, String value, {bool measured = false}) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 5),
    child: Row(children: [
      Expanded(child: TX(label,
          style: TextStyle(fontSize: 13.5, color: Colors.grey.shade700, fontWeight: FontWeight.w600))),
      Container(
        padding: measured
            ? const EdgeInsets.symmetric(horizontal: 8, vertical: 3)
            : EdgeInsets.zero,
        decoration: measured
            ? BoxDecoration(color: const Color(0xFF9333EA).withOpacity(0.1),
                borderRadius: BorderRadius.circular(8))
            : null,
        child: TX(value, style: TextStyle(fontSize: 14.5, fontWeight: FontWeight.w800,
            color: measured ? const Color(0xFF6B21A8) : Colors.black87)),
      ),
    ]),
  );

  // ── Small legend dot used under the yield bar chart ────────────────
  Widget _legendDot(Color c) => Container(
      width: 9, height: 9,
      decoration: BoxDecoration(color: c, shape: BoxShape.circle));

  // ── Horizontal gauge row (single scalar vs. a fixed scale) — used for
  // "Weight per Fruit" which doesn't share a unit with the kg figures. ──
  Widget _gaugeRow(String label, double value, double maxScale, String unit) {
    final frac = maxScale > 0 ? (value / maxScale).clamp(0.0, 1.0) : 0.0;
    return Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        Expanded(child: TX(label, style: TextStyle(
            fontSize: 12.5, color: Colors.grey.shade700, fontWeight: FontWeight.w600))),
        TX('${value.toStringAsFixed(0)} $unit', style: const TextStyle(
            fontSize: 13, fontWeight: FontWeight.w800, color: Color(0xFF6B21A8))),
      ]),
      const SizedBox(height: 6),
      ClipRRect(
        borderRadius: BorderRadius.circular(8),
        child: Stack(children: [
          Container(height: 10, color: const Color(0xFF9333EA).withOpacity(0.08)),
          FractionallySizedBox(
            widthFactor: frac,
            child: Container(
              height: 10,
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                    colors: [Color(0xFF6B21A8), Color(0xFFA855F7)]),
              ),
            ),
          ),
        ]),
      ),
    ]);
  }

  // ── Per-class detection breakdown — donut chart + colour-keyed legend,
  // replacing the plain "label: count" chip row. ─────────────────────────
  static const _chartPalette = <Color>[
    Color(0xFF9333EA), Color(0xFFEC4899), Color(0xFFF59E0B),
    Color(0xFF10B981), Color(0xFF3B82F6), Color(0xFFEF4444),
    Color(0xFF14B8A6), Color(0xFFF43F5E),
  ];

  Widget _breakdownChart() {
    final entries = _counts.entries.toList();
    final total = entries.fold<int>(0, (s, e) => s + e.value);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFF9333EA).withOpacity(0.12)),
        boxShadow: [BoxShadow(color: const Color(0xFF9333EA).withOpacity(0.08),
            blurRadius: 18, offset: const Offset(0, 8))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 30, height: 30,
            decoration: BoxDecoration(
                color: const Color(0xFF9333EA).withOpacity(0.1), shape: BoxShape.circle),
            child: const Icon(Icons.pie_chart_rounded, color: Color(0xFF7C3AED), size: 16),
          ),
          const SizedBox(width: 10),
          const TX('DETECTION BREAKDOWN', style: TextStyle(
              fontSize: 12.5, fontWeight: FontWeight.w900,
              color: Color(0xFF4B3B63), letterSpacing: 1.1)),
        ]),
        const SizedBox(height: 16),
        SizedBox(
          height: 172,
          child: Stack(alignment: Alignment.center, children: [
            PieChart(
              PieChartData(
                sectionsSpace: 3,
                centerSpaceRadius: 46,
                sections: List.generate(entries.length, (i) {
                  final e = entries[i];
                  final pct = total > 0 ? e.value / total * 100 : 0.0;
                  return PieChartSectionData(
                    value: e.value.toDouble(),
                    color: _chartPalette[i % _chartPalette.length],
                    title: entries.length == 1 ? '' : '${pct.toStringAsFixed(0)}%',
                    radius: 42,
                    titlePositionPercentageOffset: 0.62,
                    titleStyle: const TextStyle(fontSize: 12,
                        fontWeight: FontWeight.w800, color: Colors.white),
                  );
                }),
              ),
              swapAnimationDuration: const Duration(milliseconds: 500),
              swapAnimationCurve: Curves.easeOutCubic,
            ),
            // Total count, centred in the donut hole
            Column(mainAxisSize: MainAxisSize.min, children: [
              TX('$total', style: const TextStyle(fontSize: 26,
                  fontWeight: FontWeight.w900, color: Color(0xFF1E1230), height: 1)),
              TX('total', style: TextStyle(fontSize: 10.5,
                  fontWeight: FontWeight.w700, color: Colors.grey.shade500, letterSpacing: 0.5)),
            ]),
          ]),
        ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 8, runSpacing: 8,
          children: List.generate(entries.length, (i) {
            final e = entries[i];
            final pct = total > 0 ? e.value / total * 100 : 0.0;
            final c = _chartPalette[i % _chartPalette.length];
            return Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(
                color: c.withOpacity(0.08),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: c.withOpacity(0.25)),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                Container(width: 9, height: 9,
                    decoration: BoxDecoration(color: c, shape: BoxShape.circle)),
                const SizedBox(width: 6),
                TX(e.key, style: const TextStyle(
                    fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF4B3B63))),
                const SizedBox(width: 5),
                TX('${e.value}', style: TextStyle(
                    fontSize: 12.5, fontWeight: FontWeight.w900, color: c)),
                if (entries.length > 1) ...[
                  TX(' · ${pct.toStringAsFixed(0)}%', style: TextStyle(
                      fontSize: 11.5, fontWeight: FontWeight.w600, color: Colors.grey.shade500)),
                ],
              ]),
            );
          }),
        ),
      ]),
    );
  }

  // ── Yield Overview — bar chart for the kg-scale figures + a gauge row
  // for weight-per-fruit (grams, different unit so kept separate). ───────
  Widget _yieldOverviewChart() {
    final barItems = <_YieldBarItem>[
      if (_totalWeightDetectedKg != null)
        _YieldBarItem('Detected\nWeight', _totalWeightDetectedKg!, true),
      if (_typicalYieldPerPlantKg != null)
        _YieldBarItem('Per\nPlant', _typicalYieldPerPlantKg!, false),
      if (_typicalYieldPerAcreKg != null)
        _YieldBarItem('Per\nAcre', _typicalYieldPerAcreKg!, false),
      if (_estimatedFarmYieldKg != null)
        _YieldBarItem('Farm\nTotal', _estimatedFarmYieldKg!, true),
    ];
    final maxVal = barItems.isEmpty
        ? 1.0
        : barItems.map((b) => b.kg).reduce(max) * 1.3;

    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: const Color(0xFF9333EA).withOpacity(0.12)),
        boxShadow: [BoxShadow(color: const Color(0xFF9333EA).withOpacity(0.08),
            blurRadius: 18, offset: const Offset(0, 8))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 30, height: 30,
            decoration: BoxDecoration(
                color: const Color(0xFF9333EA).withOpacity(0.1), shape: BoxShape.circle),
            child: const Icon(Icons.bar_chart_rounded, color: Color(0xFF7C3AED), size: 16),
          ),
          const SizedBox(width: 10),
          const TX('YIELD OVERVIEW', style: TextStyle(
              fontSize: 12.5, fontWeight: FontWeight.w900,
              color: Color(0xFF4B3B63), letterSpacing: 1.1)),
        ]),
        const SizedBox(height: 16),
        if (_avgFruitWeightG != null) ...[
          _gaugeRow('Weight per Fruit (est.)', _avgFruitWeightG!, 500, 'g'),
          const SizedBox(height: 20),
        ],
        if (barItems.isNotEmpty)
          SizedBox(
            height: 204,
            child: BarChart(
              BarChartData(
                alignment: BarChartAlignment.spaceAround,
                maxY: maxVal,
                gridData: FlGridData(
                  show: true,
                  drawVerticalLine: false,
                  horizontalInterval: maxVal / 4,
                  getDrawingHorizontalLine: (v) => FlLine(
                      color: Colors.grey.shade100, strokeWidth: 1),
                ),
                borderData: FlBorderData(show: false),
                titlesData: FlTitlesData(
                  leftTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  rightTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  topTitles: const AxisTitles(sideTitles: SideTitles(showTitles: false)),
                  bottomTitles: AxisTitles(sideTitles: SideTitles(
                    showTitles: true,
                    getTitlesWidget: (v, meta) {
                      final i = v.toInt();
                      if (i < 0 || i >= barItems.length) return const SizedBox.shrink();
                      final it = barItems[i];
                      return Padding(
                        padding: const EdgeInsets.only(top: 6),
                        child: Column(mainAxisSize: MainAxisSize.min, children: [
                          TX(it.kg.toStringAsFixed(it.kg >= 100 ? 0 : 1),
                              style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w900,
                                  color: it.measured
                                      ? const Color(0xFF6B21A8)
                                      : Colors.grey.shade500),
                              maxLines: 1, overflow: TextOverflow.visible),
                          const SizedBox(height: 2),
                          TX(it.label, textAlign: TextAlign.center,
                              style: TextStyle(fontSize: 9.5, height: 1.15,
                                  fontWeight: FontWeight.w700, color: Colors.grey.shade600),
                              maxLines: 2),
                        ]),
                      );
                    },
                    reservedSize: 62,
                  )),
                ),
                barTouchData: BarTouchData(
                  touchTooltipData: BarTouchTooltipData(
                    getTooltipItem: (group, groupIdx, rod, rodIdx) => BarTooltipItem(
                      '${rod.toY.toStringAsFixed(2)} kg',
                      const TextStyle(color: Colors.white, fontWeight: FontWeight.w700),
                    ),
                  ),
                ),
                barGroups: List.generate(barItems.length, (i) {
                  final it = barItems[i];
                  return BarChartGroupData(x: i, barRods: [
                    BarChartRodData(
                      toY: it.kg,
                      width: 30,
                      borderRadius: BorderRadius.circular(8),
                      gradient: LinearGradient(
                        begin: Alignment.bottomCenter, end: Alignment.topCenter,
                        colors: it.measured
                            ? [const Color(0xFF6B21A8), const Color(0xFFA855F7)]
                            : [const Color(0xFFE9D8FD), const Color(0xFFD8B4FE)],
                      ),
                      backDrawRodData: BackgroundBarChartRodData(
                        show: true, toY: maxVal, color: Colors.grey.shade50,
                      ),
                    ),
                  ]);
                }),
              ),
            ),
          ),
        const SizedBox(height: 14),
        Row(children: [
          _legendDot(const Color(0xFFD8B4FE)),
          const SizedBox(width: 4),
          TX('reference', style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
          const SizedBox(width: 14),
          _legendDot(const Color(0xFF6B21A8)),
          const SizedBox(width: 4),
          TX('measured from this scan', style: TextStyle(fontSize: 11, color: Colors.grey.shade600)),
        ]),
        const SizedBox(height: 10),
        TX(
          tr('Weight/fruit and the two "Typical" rates are general '
          'reference figures for this crop — not measured from your actual '
          'plants. Highlighted bars combine that reference with your '
          'real detection count from this scan.'),
          style: TextStyle(fontSize: 10.5, color: Colors.grey.shade500, height: 1.3),
        ),
      ]),
    );
  }

  // ── Health — segmented gauge (Poor → Excellent) instead of a plain
  // label, so the position on the scale is visible at a glance. ─────────
  Widget _healthGaugeCard() {
    const levels = ['Poor', 'Fair', 'Good', 'Excellent'];
    final idx = levels.indexWhere((l) => l.toLowerCase() == (_quality ?? '').toLowerCase());
    final activeIdx = idx < 0 ? 0 : idx;
    final color = _qualityColor(_quality!);
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(18),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: color.withOpacity(0.18)),
        boxShadow: [BoxShadow(color: color.withOpacity(0.1),
            blurRadius: 18, offset: const Offset(0, 8))],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 42, height: 42,
            decoration: BoxDecoration(
              gradient: RadialGradient(colors: [color.withOpacity(0.22), color.withOpacity(0.08)]),
              shape: BoxShape.circle,
            ),
            child: Icon(_qualityIcon(_quality!), color: color, size: 21),
          ),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const TX('PLANT HEALTH', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900,
                color: Color(0xFF4B3B63), letterSpacing: 1.1)),
            const SizedBox(height: 2),
            TX(_quality!, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: color)),
          ])),
        ]),
        const SizedBox(height: 18),
        Row(
          children: List.generate(levels.length, (i) {
            final on = i <= activeIdx;
            final segColor = on ? _qualityColor(levels[i]) : Colors.grey.shade200;
            return Expanded(child: Container(
              margin: EdgeInsets.only(right: i == levels.length - 1 ? 0 : 5),
              height: 12,
              decoration: BoxDecoration(
                gradient: on
                    ? LinearGradient(colors: [segColor.withOpacity(0.6), segColor])
                    : null,
                color: on ? null : Colors.grey.shade200,
                borderRadius: BorderRadius.circular(6),
                boxShadow: on
                    ? [BoxShadow(color: segColor.withOpacity(0.35), blurRadius: 5,
                        offset: const Offset(0, 2))]
                    : null,
              ),
            ));
          }),
        ),
        const SizedBox(height: 8),
        Row(
          children: levels.map((l) => Expanded(child: TX(l,
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700,
                  color: l.toLowerCase() == (_quality ?? '').toLowerCase()
                      ? color : Colors.grey.shade400)))).toList(),
        ),
        if (_qualityNote != null && _qualityNote!.isNotEmpty) ...[
          const SizedBox(height: 14),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: color.withOpacity(0.06),
              borderRadius: BorderRadius.circular(12),
            ),
            child: TX(_qualityNote!, style: TextStyle(fontSize: 12.5, color: Colors.grey.shade700, height: 1.35)),
          ),
        ],
      ]),
    );
  }

  String get _unitLabelUpper =>
      _isGrape ? 'CLUSTERS DETECTED'
               : '${_detector?.display.toUpperCase() ?? 'FRUITS'} DETECTED';
  String get _countTitle =>
      _detector == null
          ? 'Auto-Detect Counter'
          : 'Count ${_detector!.display}s';
  String get _countSubtitle =>
      'Upload an image or video — the fruit will be auto-detected '
      'and counted for you. '
      '${_detector != null ? "(Current: ${_detector!.display})" : "Or tap a fruit chip to set manually."}';

  // ── Guard helpers ────────────────────────────────────────────────────
  bool _guardUnsupported() {
    // Never block. If no fruit is selected yet, Gemini will detect it from
    // the image/video before the count call. If Gemini can't tell, or no
    // detector is set, `_resolvedSlug` already falls back to the generic
    // fruits.pt endpoint — no need to fake a specific fruit here (we used
    // to default to 'apple', which has no trained model and just 404'd).
    return false;
  }

  bool _isModelNotActive(int statusCode, String body) {
    // 502/503/504 are gateway/availability codes — this is exactly what a
    // sleeping Hugging Face Space returns while it wakes up (common after
    // ~15 min idle). FOUND THE BUG: this used to require the body to
    // contain a phrase like "model unavailable" before treating a 503 as
    // "not ready" — but HF's own gateway error page for a cold Space is
    // often just a handful of bytes ("503 Service Unavailable") with none
    // of those phrases in it. That meant a real cold-start 503 was falling
    // through to `return false`, the video-count fetch quietly returned an
    // empty map instead of retrying, and the scan looked like it found
    // nothing instead of showing "server waking up, try again." Treat
    // these three codes as "not ready" unconditionally — no body text
    // required.
    if (statusCode == 502 || statusCode == 503 || statusCode == 504) {
      return true;
    }
    // 400/404 are more ambiguous (could be a genuine bad request or wrong
    // route) — only call these "model not active" if the body actually
    // says so, same as before.
    if (statusCode == 400 || statusCode == 404) {
      final b = body.toLowerCase();
      return b.contains('not loaded') ||
             b.contains('not active') ||
             b.contains('no model')   ||
             b.contains('model unavailable');
    }
    return false;
  }

  void _showModelNotTrained() {
    final name = _detector?.display ?? widget.cropName ?? 'this fruit';
    _showErr("Detector not yet trained for $name.");
  }

  _GrapeMode _mode = _GrapeMode.idle;
  bool   _apiReady  = false;
  String? _apiError;

  // ── Camera ────────────────────────────────────────────────────
  CameraController? _camCtrl;
  bool _camReady        = false;
  bool _detecting       = false;
  int  _lastSentMs      = 0;

  // ── Video ─────────────────────────────────────────────────────
  VideoPlayerController? _vidCtrl;
  bool _vidReady   = false;
  bool _vidPlaying = false;


  // ── Local video save ──────────────────────────────────────────
  String? _savedVideoPath;   // local path after recording or picking
  bool    _isRecording = false;

  // ── Results ───────────────────────────────────────────────────
  int                _count          = 0;
  Map<String, int>   _counts         = {}; // per-class breakdown from new API
  List<_Detect>      _dets           = [];
  Uint8List?         _annotatedImage; // annotated JPEG from API
  Size?              _annotatedSize;  // pixel size of the annotated image
  double        _detSrcW        = 640; // width the bbox coords are relative to

  // ── Annotated "video" — the backend's /video endpoint only ever
  // returns ONE annotated frame, not an actual video file (confirmed
  // against the API directly — there is no server-side capability to
  // produce a real annotated MP4). Rather than silently doing nothing
  // with a picked/recorded video beyond that one frame, this extracts
  // several frames client-side and sends each through the SAME
  // per-image annotation endpoint already used for photo counting,
  // then plays the annotated frames back in-app as a slideshow — a
  // genuine multi-frame annotated review, just not an exportable MP4
  // file (that would need server-side video encoding this backend
  // doesn't have).
  List<Uint8List> _annotatedVideoFrames = [];
  bool _annotatingVideoFrames = false;
  int _annotatedFrameProgress = 0;
  int _annotatedFrameTarget = 0;

  // ── Yield estimate — a static per-fruit reference table (see
  // _fruitReferenceFigures below), applied the moment a fruit is picked
  // on the selection page. These are typical/general figures for a
  // healthy plant of this type — NOT measured from this farm's actual
  // plants — so the yield dashboard below labels them clearly as
  // reference/typical figures, kept separate from _count (which IS a
  // real measured detection).
  double? _avgFruitWeightG;
  double? _typicalYieldPerPlantKg;
  double? _typicalPlantsPerAcre;
  // Per-photo quality/ripeness call — this used to come from an AI vision
  // read of the actual photo. Without that, there's no reliable way to
  // assess ripeness/blemishes from a static table, so this stays null and
  // the health gauge card simply doesn't render (see _quality != null
  // guard below) rather than showing a faked assessment.
  String? _quality;
  String? _qualityNote;

  /// Real measured figure: weight of every fruit actually detected in the
  /// scan, using Gemini's per-fruit weight estimate as the multiplier.
  double? get _totalWeightDetectedKg {
    if (_avgFruitWeightG == null || _count <= 0) return null;
    return (_avgFruitWeightG! * _count) / 1000;
  }

  /// Reference figure: typical yield rate for this crop, not specific to
  /// this farm's measured plants.
  double? get _typicalYieldPerAcreKg {
    if (_typicalYieldPerPlantKg == null || _typicalPlantsPerAcre == null) return null;
    return _typicalYieldPerPlantKg! * _typicalPlantsPerAcre!;
  }

  /// Reference figure extrapolated to this specific field's registered
  /// area — only shown when that area string actually parses to a number.
  double? get _estimatedFarmYieldKg {
    final perAcre = _typicalYieldPerAcreKg;
    final acres = _parseAcres(widget.fieldArea);
    if (perAcre == null || acres == null) return null;
    return perAcre * acres;
  }

  /// Defensive parse of a free-form area string like "5.2 acres", "2 ha",
  /// "1.5 hectares" — returns null (rather than guessing) for anything it
  /// can't confidently read, so an unparseable area just hides the
  /// farm-total row instead of showing a wrong number.
  double? _parseAcres(String? raw) {
    if (raw == null || raw.trim().isEmpty) return null;
    final m = RegExp(r'([\d.]+)').firstMatch(raw);
    if (m == null) return null;
    final n = double.tryParse(m.group(1)!);
    if (n == null) return null;
    final lower = raw.toLowerCase();
    if (lower.contains('ha') || lower.contains('hectare')) return n * 2.471;
    return n; // assume acres — this app's other yield figures are acre-based
  }
  double        _detSrcH        = 640; // height the bbox coords are relative to

  // ── Animation ─────────────────────────────────────────────────
  late AnimationController _pulseCtrl;
  late Animation<double>   _pulseAnim;

  @override
  void initState() {
    super.initState();
    // Pre-select fruit from the plot's registered crop if supported
    _detector = _FruitDetector.resolve(widget.cropName);
    _pulseCtrl = AnimationController(
        vsync: this, duration: const Duration(milliseconds: 900))
      ..repeat(reverse: true);
    _pulseAnim = Tween<double>(begin: 0.85, end: 1.0).animate(
        CurvedAnimation(parent: _pulseCtrl, curve: Curves.easeInOut));
    _checkApi();
  }

  @override
  void dispose() {
    _pulseCtrl.dispose();
    _stopCamera(); // fire-and-forget is fine in dispose
    _vidCtrl?.dispose();
    _plotAreaCtrl.dispose();
    super.dispose();
  }

  // Browser-only CORS guard: some image detectors live on external HF/Cloudflare
  // hosts and fail immediately from localhost Chrome because the browser blocks
  // the cross-origin request before the request even reaches the server. We
  // surface a clear message instead of a raw "blocked by CORS policy" error.
  String? _webCorsMessage(String endpoint) {
    if (!kIsWeb) return null;
    final uri = Uri.tryParse(endpoint);
    if (uri == null) return null;
    final host = uri.host.toLowerCase();
    final isExternalHost = host.isNotEmpty &&
        !host.contains('localhost') &&
        !host.contains('127.0.0.1') &&
        !host.endsWith('.local');
    if (!isExternalHost) return null;
    if (host.endsWith('.hf.space') ||
        host.contains('huggingface') ||
        host.contains('trycloudflare') ||
        host.contains('ngrok') ||
        host.contains('cloudflare')) {
      return 'This browser request is blocked by CORS. Use the Android/iOS app or deploy a proxy backend with CORS enabled for $host.';
    }
    return null;
  }

  // ── Health check — non-blocking, runs silently in background ──
  // We mark _apiReady = true immediately so the UI is never blocked.
  // The background ping just updates the status badge.
  Future<void> _checkApi() async {
    final webCorsMessage = _webCorsMessage(_apiBase);
    if (webCorsMessage != null && mounted) {
      setState(() { _apiError = webCorsMessage; _apiReady = false; });
      return;
    }
    // Don't gate the UI — mark ready immediately so uploads work
    if (mounted) setState(() { _apiError = null; _apiReady = true; });
    try {
      final res = await http.get(
        Uri.parse(_apiBase),
        headers: _ngrokHeader,
      ).timeout(const Duration(seconds: 60));
      if (mounted) {
        if (res.statusCode == 200 || res.statusCode == 422) {
          setState(() { _apiError = null; _apiReady = true; });
        }
        // Non-200 is logged but doesn't block the UI
      }
    } catch (_) {
      // Ignore — HF space may still be waking; user can still try uploading
    }
  }

  // ── Shared multipart POST helper ──────────────────────────────
  // The HF per-fruit endpoints return EITHER:
  //   • A binary annotated JPEG/PNG (content-type: image/*) with the count
  //     in the X-Count / X-Fruit-Count response header, OR
  //   • A JSON body with the count and optionally a base64 annotated image.
  // This helper normalises both shapes into the same Map<String, dynamic>
  // that the rest of the panel already knows how to consume.
  Future<Map<String, dynamic>?> _callApi(
    String endpoint, Uint8List bytes, String filename, String mime,
    {Duration timeout = const Duration(seconds: 120)}
  ) async {
    final webCorsMessage = _webCorsMessage(endpoint);
    if (webCorsMessage != null) {
      throw Exception(webCorsMessage);
    }

    final req = http.MultipartRequest('POST', _countUri(endpoint))
      ..headers.addAll(_ngrokHeader)
      ..files.add(http.MultipartFile.fromBytes(
        'file', bytes,
        filename: filename,
        contentType: MediaType.parse(mime),
      ));
    final streamed = await req.send().timeout(timeout);
    final bodyBytes = await streamed.stream.toBytes();

    if (streamed.statusCode == 200) {
      final ct = streamed.headers['content-type'] ?? '';
      if (ct.startsWith('image/')) {
        // Binary annotated image — extract count from response headers
        int count = 0;
        for (final key in [
          'x-count', 'x-fruit-count', 'x-total', 'x-detections',
          'x-cluster-count', 'x-grape-count', 'x-total-count',
        ]) {
          final v = streamed.headers[key];
          if (v != null) { count = int.tryParse(v) ?? 0; if (count > 0) break; }
        }
        return {
          'count': count,
          'total': count,
          'annotated_image_bytes': bodyBytes,  // raw binary
        };
      }
      // JSON response — utf8, not Latin-1 fromCharCodes (that can scramble
      // a payload and make jsonDecode fail, which used to look like count 0).
      final bodyStr = utf8.decode(bodyBytes, allowMalformed: true);
      try {
        final decoded = jsonDecode(bodyStr);
        if (decoded is! Map) {
          throw const FormatException('Detector response is not a JSON object');
        }
        // Scanner deployments have returned the same payload both at the
        // top level and wrapped in `data`, `result`, or `prediction`. Merge
        // the wrapper into the top level so count, detections, and image
        // parsing all see one consistent response shape.
        final result = Map<String, dynamic>.from(decoded);
        for (final key in const ['data', 'result', 'prediction', 'output']) {
          final nested = result[key];
          if (nested is Map) {
            final nestedMap = Map<String, dynamic>.from(nested);
            for (final entry in nestedMap.entries) {
              result.putIfAbsent(entry.key, () => entry.value);
            }
          }
        }
        debugPrint('[CROPO CAM] ${result['fruit']} total=${result['total']} counts=${result['counts']}');
        return result;
      } catch (e) {
        debugPrint('[CROPO CAM] JSON parse failed: $e body=${bodyStr.substring(0, bodyStr.length < 200 ? bodyStr.length : 200)}');
        return {'count': 0, 'total': 0};
      }
    }
    final bodyStr = utf8.decode(bodyBytes, allowMalformed: true);
    if (_isModelNotActive(streamed.statusCode, bodyStr)) {
      // ── Specific fruit model not uploaded → fall back to fruits.pt ──────
      final fruitsEndpoint = _buildFruitsEndpoint(endpoint);
      if (fruitsEndpoint != endpoint) {
        return _callApi(fruitsEndpoint, bytes, filename, mime, timeout: timeout);
      }
      _showModelNotTrained();
      throw Exception('Model not active for ${_detector?.slug ?? "fruit"}');
    }
    throw Exception('API ${streamed.statusCode}: $bodyStr');
  }

  /// Replaces the per-fruit slug in the endpoint with 'fruits' for fallback.
  /// e.g. .../apple/image → .../fruits/image
  ///      .../apple/video → .../fruits/video
  String _buildFruitsEndpoint(String endpoint) {
    if (endpoint.contains('/fruits/')) return endpoint; // already generic
    final base = AppEnv.scannerApiBase;
    if (endpoint.contains('/image')) return '$base/fruits/image';
    if (endpoint.contains('/video')) return '$base/fruits/video';
    return '$base/fruits/image';
  }

  // ── Extract count – handles new API format: {counts:{...}, total:N}
  //    and legacy formats
  // ── Parse count from /both/video JSON response ───────────────
  // /both/video returns: { "fruit": {...}, "grape": {...}, "total_count": N }
  // or { "counts": {"grape_cluster": 5}, "total": 5 }
  int _extractCountFromBothResponse(Map<String, dynamic> j) {
    // top-level total
    for (final key in ['total_count', 'total', 'count']) {
      final v = j[key];
      if (v is int) return v;
      if (v is num) return v.toInt();
    }
    // grape sub-object: j["grape"]["total"] or j["grape"]["count"]
    final grape = j['grape'];
    if (grape is Map) {
      for (final key in ['total', 'count', 'total_count', 'cluster_count']) {
        final v = grape[key];
        if (v is int) return v;
        if (v is num) return v.toInt();
      }
      // sum detections list
      final dets = grape['detections'] ?? grape['boxes'] ?? grape['results'];
      if (dets is List) return dets.length;
    }
    // fruit sub-object
    final fruit = j['fruit'] ?? j['fruits'];
    if (fruit is Map) {
      for (final key in ['total', 'count', 'total_count', 'fruit_count']) {
        final v = fruit[key];
        if (v is int) return v;
        if (v is num) return v.toInt();
      }
      final dets = fruit['detections'] ?? fruit['boxes'] ?? fruit['results'];
      if (dets is List) return dets.length;
    }
    // counts map — sum all values
    final counts = j['counts'];
    if (counts is Map && counts.isNotEmpty) {
      int sum = 0;
      for (final v in counts.values) {
        if (v is int) {
          sum += v;
        } else if (v is num) sum += v.toInt();
      }
      if (sum > 0) return sum;
    }
    // length of top-level detections list
    final dets = j['detections'] ?? j['boxes'] ?? j['results'] ?? j['predictions'];
    if (dets is List) return dets.length;
    return 0;
  }

  Map<String, int> _extractCountsFromBothResponse(Map<String, dynamic> j) {
    final result = <String, int>{};
    // Try counts map
    final counts = j['counts'];
    if (counts is Map) {
      counts.forEach((k, v) {
        if (v is int) {
          result[k.toString()] = v;
        } else if (v is num) result[k.toString()] = v.toInt();
      });
      if (result.isNotEmpty) return result;
    }
    // Try grape sub-object
    final grape = j['grape'];
    if (grape is Map) {
      final v = grape['total'] ?? grape['count'];
      if (v is num) result['Grape Clusters'] = v.toInt();
    }
    final fruit = j['fruit'] ?? j['fruits'];
    if (fruit is Map) {
      final v = fruit['total'] ?? fruit['count'];
      if (v is num) result['Fruits'] = v.toInt();
    }
    return result;
  }

  int _extractCount(Map<String, dynamic> r) {
    int? asCount(dynamic value) {
      if (value is int) return value;
      if (value is num) return value.toInt();
      if (value is String) return int.tryParse(value.trim());
      return null;
    }

    // New API format: { "counts": {"Pomegranate": 2}, "total": 2 }
    for (final key in const [
      'total', 'count', 'cluster_count', 'total_count', 'total_clusters',
      'num_clusters', 'grape_count', 'max_count', 'detected_count',
      'num_detections', 'n',
    ]) {
      final value = asCount(r[key]);
      if (value != null && value > 0) return value;
    }

    // counts map — sum all values
    final counts = r['counts'];
    if (counts is Map && counts.isNotEmpty) {
      int sum = 0;
      for (final v in counts.values) {
        sum += asCount(v) ?? 0;
      }
      if (sum > 0) return sum;
    }

    // Class specific payloads appear in some Cloudflare/API deployments.
    for (final key in const ['grape', 'grapes', 'fruit', 'fruits']) {
      final nested = r[key];
      if (nested is Map) {
        final count = _extractCount(Map<String, dynamic>.from(nested));
        if (count > 0) return count;
      }
    }
    // Fall back to length of detections list
    final dets = r['detections'] ?? r['boxes'] ?? r['results'] ?? r['predictions'];
    if (dets is List) return dets.length;
    return 0;
  }

  // ── Extract per-class counts map from API response ────────────
  Map<String, int> _extractCounts(Map<String, dynamic> r) {
    final counts = r['counts'];
    if (counts is Map) {
      final result = <String, int>{};
      counts.forEach((k, v) {
        if (v is int) {
          result[k.toString()] = v;
        } else if (v is num) result[k.toString()] = v.toInt();
      });
      return result;
    }
    return {};
  }

  // ── Parse bboxes – supports {x1,y1,x2,y2}, {bbox:[x,y,w,h]},
  //    {xmin,ymin,xmax,ymax}, {x,y,width,height} formats ─────────
  List<_Detect> _parseDets(Map<String, dynamic> result) {
    final raw = result['detections'] ?? result['boxes']
             ?? result['results']   ?? result['predictions'] ?? [];
    if (raw is! List || raw.isEmpty) return [];

    return raw.map<_Detect?>((d) {
      try {
        final m = d as Map;
        double x, y, w, h;

        if (m.containsKey('x1') && m.containsKey('x2')) {
          // {x1, y1, x2, y2}
          x = (m['x1'] as num).toDouble();
          y = (m['y1'] as num).toDouble();
          w = (m['x2'] as num).toDouble() - x;
          h = (m['y2'] as num).toDouble() - y;
        } else if (m.containsKey('xmin') && m.containsKey('xmax')) {
          // {xmin, ymin, xmax, ymax}
          x = (m['xmin'] as num).toDouble();
          y = (m['ymin'] as num).toDouble();
          w = (m['xmax'] as num).toDouble() - x;
          h = (m['ymax'] as num).toDouble() - y;
        } else if (m.containsKey('bbox')) {
          // {bbox: [x, y, w, h]}
          final bbox = m['bbox'] as List;
          x = (bbox[0] as num).toDouble();
          y = (bbox[1] as num).toDouble();
          w = (bbox[2] as num).toDouble();
          h = (bbox[3] as num).toDouble();
        } else if (m.containsKey('box')) {
          // {box: [x1, y1, x2, y2]}
          final box = m['box'] as List;
          x = (box[0] as num).toDouble();
          y = (box[1] as num).toDouble();
          w = (box[2] as num).toDouble() - x;
          h = (box[3] as num).toDouble() - y;
        } else if (m.containsKey('x') && m.containsKey('width')) {
          // {x, y, width, height}
          x = (m['x'] as num).toDouble();
          y = (m['y'] as num).toDouble();
          w = (m['width'] as num).toDouble();
          h = (m['height'] as num).toDouble();
        } else {
          return null;
        }

        final conf = (m['confidence'] ?? m['score'] ?? m['conf'] ?? 1.0 as num).toDouble();
        return _Detect(x: x, y: y, w: w, h: h, conf: conf);
      } catch (_) {
        return null;
      }
    }).whereType<_Detect>().toList();
  }

  // ── Camera ────────────────────────────────────────────────────
  bool _streamActive = false; // tracks whether stream is running

  Future<void> _startCamera() async {
    if (_guardUnsupported()) return;
    setState(() { _mode = _GrapeMode.camera; _count = 0; _dets = []; _annotatedImage = null; _annotatedVideoFrames = []; _annotatingVideoFrames = false; });
    try {
      final cams = await availableCameras();
      if (cams.isEmpty) { _showErr('No camera available'); return; }
      _camCtrl = CameraController(
        cams.first,
        ResolutionPreset.medium,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.yuv420, // YUV works on all Android (incl. Xiaomi)
      );
      await _camCtrl!.initialize();
      if (!mounted) { _camCtrl?.dispose(); _camCtrl = null; return; }
      _streamActive   = true;
      setState(() => _camReady = true);
      _camCtrl!.startImageStream(_onCameraFrame);
    } catch (e) {
      _showErr('Camera error: $e');
      if (mounted) setState(() => _mode = _GrapeMode.idle);
    }
  }

  Future<void> _stopCamera() async {
    _streamActive = false;
    try {
      if (_camCtrl != null && _camCtrl!.value.isStreamingImages) {
        await _camCtrl!.stopImageStream();
      }
    } catch (_) {}
    try { _camCtrl?.dispose(); } catch (_) {}
    _camCtrl = null;
    if (mounted) setState(() { _camReady = false; });
  }

  // Called for every YUV frame — throttled to 1 API call per 2.5 s.
  // Fruit is already known from the selection page, so every frame just
  // goes straight to that fruit's counter — no auto-detect step needed.
  Future<void> _onCameraFrame(CameraImage frame) async {
    if (_detecting || !mounted || !_streamActive) return;
    final nowMs = DateTime.now().millisecondsSinceEpoch;
    if (nowMs - _lastSentMs < 2500) return;
    _lastSentMs = nowMs;
    _detecting  = true;
    try {
      // Package raw YUV data into plain lists (isolate-safe, no platform objects)
      final yBytes  = Uint8List.fromList(frame.planes[0].bytes);
      final uBytes  = Uint8List.fromList(frame.planes[1].bytes);
      final vBytes  = Uint8List.fromList(frame.planes[2].bytes);

      final params = _YuvParams(
        yBytes:       yBytes,
        uBytes:       uBytes,
        vBytes:       vBytes,
        width:        frame.width,
        height:       frame.height,
        yRowStride:   frame.planes[0].bytesPerRow,
        uvRowStride:  frame.planes[1].bytesPerRow,
        uvPixStride:  frame.planes[1].bytesPerPixel ?? 2,
      );

      // Run heavy YUV→RGBA conversion (isolate on native, direct on web)
      final rgba = kIsWeb
          ? _yuvToRgbaIsolate(params)
          : await compute(_yuvToRgbaIsolate, params);
      if (rgba == null || !mounted || !_streamActive) return;

      // Encode RGBA→PNG on UI thread (fast, hardware-accelerated)
      final png = await _rgbaToPng(rgba, frame.width, frame.height);
      if (png == null || !mounted || !_streamActive) return;

      final result = await _callApi(
        _frameEndpoint, png, 'frame.png', 'image/png',
        timeout: const Duration(seconds: 30),
      );
      if (mounted && _streamActive && result != null) {
        final annotated = _decodeAnnotated(result);
        final src = _extractSrcSize(result,
            fallbackW: frame.width.toDouble(),
            fallbackH: frame.height.toDouble());
        setState(() {
          _count          = _extractCount(result);
          _counts         = _extractCounts(result);
          _dets           = _parseDets(result);
          _annotatedImage = annotated;
          _detSrcW        = src.width;
          _detSrcH        = src.height;
        });
      }
    } catch (_) {
      // per-frame errors are silent
    } finally {
      _detecting = false;
    }
  }

  // ── Encode RGBA buffer → PNG (UI thread, uses Flutter GPU codec) ──
  Future<Uint8List?> _rgbaToPng(Uint8List rgba, int w, int h) async {
    try {
      final completer = Completer<Uint8List?>();
      ui.decodeImageFromPixels(rgba, w, h, ui.PixelFormat.rgba8888, (img) async {
        final bd = await img.toByteData(format: ui.ImageByteFormat.png);
        completer.complete(bd?.buffer.asUint8List());
      });
      return await completer.future;
    } catch (_) {
      return null;
    }
  }

  // ── Pick image → /detect/image ────────────────────────────────
  Future<void> _pickImage() async {
    if (_guardUnsupported()) return;
    final picker = ImagePicker();
    final file   = await picker.pickImage(source: ImageSource.gallery, imageQuality: 90);
    if (file == null) return;

    setState(() { _mode = _GrapeMode.processing; _count = 0; _dets = []; _annotatedImage = null; _annotatedVideoFrames = []; _annotatingVideoFrames = false; });
    try {
      final bytes = await file.readAsBytes();
      final ext   = file.name.split('.').last.toLowerCase();
      final mime  = ext == 'png' ? 'image/png' : 'image/jpeg';

      // Fruit is already chosen on the selection page — go straight to
      // its dedicated counter, no identification step needed. Yield
      // analysis (if ticked) runs as a separate fire-and-forget call so
      // it never blocks or slows down the count.
      if (_yieldAnalysisEnabled) _runGeminiYieldAnalysisFromImageBytes(bytes, mime);

      final result = await _callApi(
        _imageEndpoint, bytes, file.name, mime,
        timeout: const Duration(seconds: 120),
      );

      if (!mounted) return;
      if (result != null) {
        final annotated = _decodeAnnotated(result);
        final src = _extractSrcSize(result);
        setState(() {
          _count          = _extractCount(result);
          _counts         = _extractCounts(result);
          _dets           = _parseDets(result);
          _annotatedImage = annotated;
          _detSrcW        = src.width;
          _detSrcH        = src.height;
          _mode           = _GrapeMode.idle;
        });
        _showSnack('Found $_count ${_unitWord(_count)}');
      }
    } catch (e) {
      final emsg = e.toString().contains('TimeoutException')
          ? 'Server warming up. Please try again in a moment.'
          : ApiService.friendlyError(e);
      if (mounted) { _showErr(emsg); setState(() => _mode = _GrapeMode.idle); }
    }
  }

  // ── Pick video from gallery → web: upload directly / mobile: save locally ─
  // ── VIDEO FLOW: Step 1 → extract first frame → Gemini selects model
  //               Step 2 → send full video to HF with selected model  ────────
  Uint8List? _videoFirstFrame;  // first frame bytes (JPEG) for Gemini
  String?    _videoBytes_ext;   // 'mp4' | 'avi' etc
  Uint8List? _videoBytesCache;  // full video bytes for HF upload

  Future<void> _pickVideo() async {
    if (_guardUnsupported()) return;
    final picker = ImagePicker();
    final file = await picker.pickVideo(source: ImageSource.gallery);
    if (file == null) return;

    setState(() => _mode = _GrapeMode.processing);
    _showSnack('Reading video...');

    try {
      final bytes = await file.readAsBytes();
      final ext = file.name.split('.').last.toLowerCase();
      _videoBytesCache = bytes;
      _videoBytes_ext  = ext;

      // Fruit is already chosen on the selection page — send the video
      // straight to that fruit's dedicated counter, no identification step.
      // Yield analysis (if ticked) runs fire-and-forget on the first frame.
      if (_yieldAnalysisEnabled) _maybeRunVideoYieldAnalysis(file.path);
      await _uploadVideoBytes(bytes, 'video.$ext', ext, videoPath: file.path);
    } catch (e) {
      if (mounted) { _showErr('Video error: $e'); setState(() => _mode = _GrapeMode.idle); }
    }
  }


  // ── Upload video bytes: count + annotated MP4 in parallel ────────
  // ── Real API response shape, confirmed against the live Swagger docs ──
  // Every endpoint (dedicated AND merged /fruits/*) returns ONE JSON body
  // for BOTH /image and /video calls:
  //   {"fruit": "...", "counts": {"Pomegranate": 20}, "total": 20,
  //    "annotated_image_base64": "<jpeg bytes, base64>"}
  // This was NOT what the old code assumed — it fired two separate
  // requests (one parsed as JSON, one treated as a raw MP4 stream) to the
  // same endpoint, which both wasted a duplicate upload AND meant the
  // "annotated video" was never real video bytes; the API only ever
  // returns a single annotated image, even for /video calls.
  Future<_FruitCountResult?> _fetchFruitCountResult(
      String endpoint, Uint8List bytes, String filename, MediaType mimeType) async {
    for (int attempt = 1; attempt <= 3; attempt++) {
      try {
        final r = http.MultipartRequest('POST', _countUri(endpoint))
          ..headers.addAll(_ngrokHeader)
          ..files.add(http.MultipartFile.fromBytes(
              'file', bytes, filename: filename, contentType: mimeType));
        final s = await r.send().timeout(const Duration(seconds: 300));
        final body = await s.stream.bytesToString();
        if (s.statusCode == 200) {
          final j = jsonDecode(body) as Map<String, dynamic>;
          final rawCounts = (j['counts'] as Map?) ?? {};
          final counts = <String, int>{
            for (final e in rawCounts.entries)
              e.key.toString(): (e.value as num).toInt(),
          };
          final total = (j['total'] as num?)?.toInt() ??
              counts.values.fold<int>(0, (a, b) => a + b);
          Uint8List? img;
          final b64 = j['annotated_image_base64']?.toString();
          if (b64 != null && b64.isNotEmpty) {
            try { img = base64Decode(b64); } catch (_) {}
          }
          return _FruitCountResult(
              fruit: j['fruit']?.toString() ?? '', counts: counts,
              total: total, annotatedImageBytes: img);
        }
        if (_isModelNotActive(s.statusCode, body) && attempt < 3) {
          _showSnack(attempt == 1
              ? 'Server is waking up — this can take up to a minute on the first request...'
              : 'Still waking up — trying once more...');
          await Future.delayed(Duration(seconds: attempt == 1 ? 20 : 25));
          continue;
        }
        _showSnack('Analysis failed. Please try again.');
        return null;
      } catch (e) {
        debugPrint('[fruit count] request threw: $e');
        if (attempt == 3) {
          _showSnack('Analysis failed — check your connection and try again.');
          return null;
        }
      }
    }
    return null;
  }

  Future<void> _uploadVideoBytes(Uint8List bytes, String filename, String ext, {String? videoPath}) async {
    final mimeType = MediaType('video', ext == 'mp4' ? 'mp4' : 'octet-stream');
    setState(() => _mode = _GrapeMode.processing);
    _showSnack('Processing video — counting + annotating...');

    final result = await _fetchFruitCountResult(_countVideoEndpoint, bytes, filename, mimeType);
    if (!mounted) return;
    if (result == null) {
      setState(() => _mode = _GrapeMode.idle);
      return;
    }
    setState(() {
      _counts = result.counts;
      _count = result.total;
      _annotatedImage = result.annotatedImageBytes;
      _annotatedVideoFrames = [];
      // .idle is where the actual results dashboard lives (_idleBody shows
      // the YIELD OVERVIEW card + annotated image once these are set) —
      // .video/_videoBody was for the old (never-really-working) MP4
      // playback assumption and is unreachable from here now.
      _mode = _GrapeMode.idle;
    });

    // Fire-and-forget — the count result above is already shown; the
    // multi-frame annotated playback populates a little after, so the
    // farmer isn't stuck waiting on ~8 sequential API calls before
    // seeing anything at all.
    if (videoPath != null) _buildAnnotatedFrameSequence(videoPath);
  }

  /// Extracts a handful of evenly-spaced frames from the video and runs
  /// each through the same per-image annotation endpoint used for photo
  /// counting, building an in-app annotated "video" out of real annotated
  /// stills — see the field comment on _annotatedVideoFrames for why this
  /// is the honest alternative to a real annotated MP4 export.
  Future<void> _buildAnnotatedFrameSequence(String videoPath) async {
    const maxFrames = 8;
    if (!mounted) return;
    setState(() {
      _annotatingVideoFrames = true;
      _annotatedFrameProgress = 0;
      _annotatedFrameTarget = 0;
    });

    try {
      // Real duration, not a guess — a short video shouldn't have frames
      // requested past its actual end. Mobile-only: video_thumbnail and
      // file-based VideoPlayerController aren't reliable on Flutter web,
      // and this whole feature only ever gets a real file path on mobile
      // anyway (see the two call sites in _pickVideo/_stopVideoRecord).
      if (kIsWeb) {
        if (mounted) setState(() => _annotatingVideoFrames = false);
        return;
      }
      final probeCtrl = VideoPlayerController.file(File(videoPath));
      await probeCtrl.initialize();
      final durationMs = probeCtrl.value.duration.inMilliseconds;
      await probeCtrl.dispose();
      if (durationMs <= 0) {
        if (mounted) setState(() => _annotatingVideoFrames = false);
        return;
      }

      final frameCount = durationMs < maxFrames * 400 ? (durationMs / 400).ceil().clamp(2, maxFrames) : maxFrames;
      if (mounted) setState(() => _annotatedFrameTarget = frameCount);

      final annotated = <Uint8List>[];
      for (var i = 0; i < frameCount; i++) {
        if (!mounted) return;
        // Evenly spaced across the clip, nudged slightly inward from the
        // very first/last millisecond where a frame grab is more likely
        // to fail on some codecs.
        final t = ((i + 0.5) / frameCount * durationMs).clamp(0, durationMs - 1).toInt();
        Uint8List? frameJpeg;
        try {
          frameJpeg = await video_thumbnail.VideoThumbnail.thumbnailData(
            video: videoPath,
            imageFormat: video_thumbnail.ImageFormat.JPEG,
            timeMs: t,
            quality: 80,
          );
        } catch (_) {}
        if (frameJpeg == null) continue;

        final result = await _fetchFruitCountResult(
            _imageEndpoint, frameJpeg, 'frame_$i.jpg', MediaType('image', 'jpeg'));
        if (result?.annotatedImageBytes != null) {
          annotated.add(result!.annotatedImageBytes!);
        }
        if (mounted) setState(() => _annotatedFrameProgress = i + 1);
      }

      if (!mounted) return;
      setState(() {
        _annotatedVideoFrames = annotated;
        _annotatingVideoFrames = false;
      });
    } catch (e) {
      debugPrint('[annotated video frames] failed: $e');
      if (mounted) setState(() => _annotatingVideoFrames = false);
    }
  }


  void _vidListener() {
    if (_vidCtrl == null) return;
    final playing = _vidCtrl!.value.isPlaying;
    if (playing != _vidPlaying && mounted) setState(() => _vidPlaying = playing);
  }

  // ── Decode annotated image ────────────────────────────────────
  // Handles three shapes:
  //   1. Raw binary bytes stored under 'annotated_image_bytes' (set by _callApi
  //      when the endpoint returns a binary image directly).
  //   2. Base64-encoded string under various legacy keys.
  Uint8List? _decodeAnnotated(Map<String, dynamic> r) {
    // 1. Raw bytes from binary response
    final raw = r['annotated_image_bytes'];
    if (raw is Uint8List && raw.isNotEmpty) return raw;

    // 2. Base64 string (new HF format or legacy)
    for (final key in const [
      'annotated_image_base64',
      'annotated_image', 'annotated_frame', 'best_frame',
      'result_image', 'output_image', 'image',
    ]) {
      final v = r[key];
      if (v is String && v.isNotEmpty) {
        try {
          final b64 = v.contains(',') ? v.split(',').last : v;
          return base64Decode(b64);
        } catch (_) {}
      }
    }
    return null;
  }

  // ── Extract the image dimensions that bbox coords are relative to
  Size _extractSrcSize(Map<String, dynamic> r, {double fallbackW = 640, double fallbackH = 640}) {
    double w = fallbackW, h = fallbackH;
    for (final key in const ['image_width', 'width', 'img_width', 'frame_width', 'input_width']) {
      final v = r[key];
      if (v is num && v > 0) { w = v.toDouble(); break; }
    }
    for (final key in const ['image_height', 'height', 'img_height', 'frame_height', 'input_height']) {
      final v = r[key];
      if (v is num && v > 0) { h = v.toDouble(); break; }
    }
    return Size(w, h);
  }

  void _reset() {
    if (_isRecording) {
      _camCtrl?.stopVideoRecording().catchError((_) {});
      _isRecording = false;
    }
    _stopCamera(); // async, fire-and-forget
    _vidCtrl?.pause();
    _vidCtrl?.dispose();
    _vidCtrl = null;
    setState(() {
      _mode = _GrapeMode.idle;
      _camReady = _vidReady = _vidPlaying = false;
      _savedVideoPath = null;
      _isRecording = false;
      _count = 0; _counts = {}; _dets = []; _annotatedImage = null; _annotatedSize = null;
      _annotatedVideoFrames = []; _annotatingVideoFrames = false;
      _detSrcW = 640; _detSrcH = 640;
    });
  }

  // ── Start recording video to local storage ───────────────────
  Future<void> _startVideoRecord() async {
    // Make sure camera is running before we record
    if (!_camReady || _camCtrl == null) {
      await _startCamera();
      if (!_camReady || _camCtrl == null) return;
    }
    try {
      await _camCtrl!.prepareForVideoRecording();
      await _camCtrl!.startVideoRecording();
      if (!mounted) return;
      setState(() { _isRecording = true; _mode = _GrapeMode.recording; });
    } catch (e) {
      _showErr('Could not start recording: $e');
    }
  }

  // ── Stop recording and save video to local app documents ─────
  Future<void> _stopVideoRecord() async {
    if (!_isRecording || _camCtrl == null) return;
    try {
      final XFile tmpFile = await _camCtrl!.stopVideoRecording();
      _isRecording = false;

      if (kIsWeb) {
        // Web: read bytes from tmp file and upload directly
        final bytes = await File(tmpFile.path).readAsBytes();
        if (!mounted) return;
        setState(() { _camReady = false; });
        await _stopCamera();
        await _uploadVideoBytes(bytes, 'recorded.mp4', 'mp4');
      } else {
        // Mobile: save to permanent path, show Upload button
        final dir = await getApplicationDocumentsDirectory();
        final destDir = Directory('${dir.path}/cropo_videos');
        if (!destDir.existsSync()) destDir.createSync(recursive: true);
        final timestamp = DateTime.now().millisecondsSinceEpoch;
        final destPath = '${destDir.path}/grape_$timestamp.mp4';
        await File(tmpFile.path).copy(destPath);
        if (!mounted) return;
        setState(() {
          _savedVideoPath = destPath;
          _mode = _GrapeMode.idle;
          _camReady = false;
        });
        await _stopCamera();
        _showSnack('Video saved locally ✅ — tap Upload to analyse');
      }
    } catch (e) {
      _isRecording = false;
      if (mounted) setState(() => _mode = _GrapeMode.idle);
      _showErr('Recording failed: $e');
    }
  }

  // ── Upload video: dual parallel requests ─────────────────────
  // 1. /both/video  → JSON counts (fast, reliable)
  // 2. /grape/video → annotated MP4 with bounding boxes (slower)
  // Count shows immediately; annotated video plays when ready.
  Future<void> _uploadSavedVideo() async {
    if (_savedVideoPath == null) return;
    final file = File(_savedVideoPath!);
    if (!file.existsSync()) {
      _showErr('Saved video not found. Please record again.');
      return;
    }
    setState(() { _mode = _GrapeMode.processing; _count = 0; _dets = []; _annotatedImage = null; _annotatedVideoFrames = []; _annotatingVideoFrames = false; });

    final ext      = _savedVideoPath!.split('.').last.toLowerCase();
    final mimeType = MediaType('video', ext == 'mp4' ? 'mp4' : 'octet-stream');
    final videoBytes = await file.readAsBytes();

    if (_yieldAnalysisEnabled) _maybeRunVideoYieldAnalysis(_savedVideoPath!);

    final result = await _fetchFruitCountResult(
        _countVideoEndpoint, videoBytes, 'video.$ext', mimeType);
    if (!mounted) return;
    if (result == null) {
      setState(() => _mode = _GrapeMode.idle);
      return;
    }
    setState(() {
      _counts = result.counts;
      _count = result.total;
      _annotatedImage = result.annotatedImageBytes;
      _annotatedVideoFrames = [];
      // .idle is where the actual results dashboard lives (_idleBody shows
      // the YIELD OVERVIEW card + annotated image once these are set) —
      // .video/_videoBody was for the old (never-really-working) MP4
      // playback assumption and is unreachable from here now.
      _mode = _GrapeMode.idle;
    });
    _buildAnnotatedFrameSequence(_savedVideoPath!);
  }

  void _showErr(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: TX(msg), backgroundColor: Colors.red.shade700,
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      margin: const EdgeInsets.all(16),
    ));
  }

  void _showSnack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(
      content: TX(msg, style: const TextStyle(fontWeight: FontWeight.w700)),
      backgroundColor: const Color(0xFF6B21A8),
      behavior: SnackBarBehavior.floating,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      margin: const EdgeInsets.all(16),
    ));
  }

  // ══════════════════════════════ UI ════════════════════════════
  @override
  Widget build(BuildContext context) {
    if (!_fruitPageConfirmed) return _buildFruitSelectionPage();
    return Scaffold(
      backgroundColor: const Color(0xFFF8F6FC),
      body: SafeArea(child: Column(children: [
        _topBar(),
        _targetToggle(),
        Expanded(child: _body()),
        _countBadge(),
        _bottomBar(),
      ])),
    );
  }

  Widget _topBar() => Padding(
    padding: const EdgeInsets.fromLTRB(12, 14, 16, 0),
    child: Row(children: [
      // Back arrow
      GestureDetector(
        onTap: widget.onClose,
        child: Container(
          width: 40, height: 40,
          margin: const EdgeInsets.only(right: 10),
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: Colors.white,
            border: Border.all(color: Colors.black.withOpacity(0.08), width: 1.5),
            boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.05),
                blurRadius: 6, offset: const Offset(0, 2))],
          ),
          child: const Icon(Icons.arrow_back_ios_new, color: Color(0xFF4B3B63), size: 17),
        ),
      ),
      Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 7),
        decoration: BoxDecoration(
          color: const Color(0xFF9333EA).withOpacity(0.12),
          borderRadius: BorderRadius.circular(24),
          border: Border.all(color: const Color(0xFF9333EA).withOpacity(0.35)),
        ),
        child: const Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.camera_enhance_outlined, color: Color(0xFF7C3AED), size: 15),
          SizedBox(width: 6),
          TX('CROPO CAM',
              style: TextStyle(color: Color(0xFF6B21A8),
                  fontWeight: FontWeight.w900, fontSize: 13, letterSpacing: 1.2)),
        ]),
      ),
      const SizedBox(width: 8),
      if (_mode == _GrapeMode.camera && _camReady)
        AnimatedBuilder(
          animation: _pulseAnim,
          builder: (_, __) => Opacity(
            opacity: _pulseAnim.value,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
              decoration: BoxDecoration(
                color: Colors.red.withOpacity(0.2),
                borderRadius: BorderRadius.circular(16),
                border: Border.all(color: Colors.red.withOpacity(0.5)),
              ),
              child: const Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.fiber_manual_record, color: Colors.red, size: 8),
                SizedBox(width: 5),
                TX('LIVE', style: TextStyle(color: Colors.red,
                    fontWeight: FontWeight.w900, fontSize: 12, letterSpacing: 1)),
              ]),
            ),
          ),
        ),
      const Spacer(),
      if (_mode != _GrapeMode.idle)
        GestureDetector(
          onTap: _reset,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(16),
              border: Border.all(color: Colors.black.withOpacity(0.08)),
            ),
            child: Text(AppStrings.of(context).reset, style: const TextStyle(
                color: Color(0xFF4B3B63), fontWeight: FontWeight.w700, fontSize: 14)),
          ),
        ),
    ]),
  );

  // ── Fruit header chip — tap to go back to the fruit selection page ──
  Widget _targetToggle() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
      child: GestureDetector(
        onTap: () => setState(() => _fruitPageConfirmed = false),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 14),
          decoration: BoxDecoration(
            gradient: const LinearGradient(colors: [Color(0xFF6B21A8), Color(0xFF9333EA)]),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: const Color(0xFF9333EA)),
            boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.05),
                blurRadius: 6, offset: const Offset(0, 2))],
          ),
          child: Row(children: [
            TX(_detector?.emoji ?? '🍎', style: const TextStyle(fontSize: 18)),
            const SizedBox(width: 8),
            Expanded(
              child: TX(
                'Counting: ${_detector?.display ?? 'Fruit'}',
                style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800, fontSize: 14),
              ),
            ),
            const Icon(Icons.swap_horiz_rounded, color: Colors.white70, size: 20),
          ]),
        ),
      ),
    );
  }

  /// Applies the static per-fruit reference figures (see
  /// _fruitReferenceFigures) and resets any results from a previous fruit.
  void _selectFruit(_FruitDetector det) {
    final ref = _fruitReferenceFigures[det.slug];
    setState(() {
      _detector = det;
      _fruitPageConfirmed = true;
      _count = 0;
      _counts = {};
      _dets = [];
      _annotatedImage = null;
      _annotatedVideoFrames = [];
      _annotatingVideoFrames = false;
      _avgFruitWeightG = ref?.avgWeightG;
      _typicalYieldPerPlantKg = ref?.yieldPerPlantKg;
      _typicalPlantsPerAcre = ref?.plantsPerAcre;
      _quality = null;
      _qualityNote = null;
    });
  }

  // ── Optional yield/quality read — ONLY when Yield & Quality Analysis is
  // ticked. Counting stays on api.crop-o.com YOLO; this quality pass hits
  // POST /yield/analyze on the same host (Gemini stays server-side).
  Future<void> _runGeminiYieldAnalysisFromImageBytes(Uint8List bytes, String mime) async {
    if (!_yieldAnalysisEnabled) return;
    final det = _detector;
    if (det == null) return;
    try {
      final lang = IndianLanguages.normalize(appLocale.value.languageCode);
      final parsed = await CropOAiBackendService.analyzeYield(
        bytes: bytes,
        mime: mime,
        fruit: det.display,
        language: lang,
      );
      if (!mounted || parsed == null) return;
      setState(() {
        _avgFruitWeightG =
            (parsed['avgFruitWeightGrams'] as num?)?.toDouble() ?? _avgFruitWeightG;
        _typicalYieldPerPlantKg =
            (parsed['typicalYieldPerPlantKg'] as num?)?.toDouble() ??
                _typicalYieldPerPlantKg;
        _typicalPlantsPerAcre =
            (parsed['typicalPlantsPerAcre'] as num?)?.toDouble() ??
                _typicalPlantsPerAcre;
        _quality = parsed['quality']?.toString() ?? _quality;
        _qualityNote = parsed['qualityNote']?.toString() ?? _qualityNote;
      });
    } catch (e) {
      debugPrint('[yield analyze] exception: $e');
    }
  }

  /// Same analysis, but for a video — extracts the first frame locally
  /// and reuses the image path above. Only called when the checkbox is
  /// ticked; fire-and-forget so it never blocks the count upload.
  Future<void> _maybeRunVideoYieldAnalysis(String videoPath) async {
    if (!_yieldAnalysisEnabled) return;
    try {
      final frame = await video_thumbnail.VideoThumbnail.thumbnailData(
        video: videoPath,
        imageFormat: video_thumbnail.ImageFormat.JPEG,
        timeMs: 0,
        quality: 85,
      );
      if (frame == null) return;
      await _runGeminiYieldAnalysisFromImageBytes(frame, 'image/jpeg');
    } catch (e) {
      debugPrint('[Gemini yield analysis/video] exception: $e');
    }
  }

  // ── First page of CROPO CAM — always fruit selection, no auto-detect ──
  Widget _buildFruitSelectionPage() {
    final suggested = _detector;
    return Scaffold(
      backgroundColor: const Color(0xFFF8F6FC),
      body: SafeArea(
        child: Column(children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 14, 16, 0),
            child: Row(children: [
              GestureDetector(
                onTap: widget.onClose,
                child: Container(
                  width: 40, height: 40,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.white,
                    border: Border.all(color: Colors.black.withOpacity(0.08), width: 1.5),
                    boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.05),
                        blurRadius: 6, offset: const Offset(0, 2))],
                  ),
                  child: const Icon(Icons.arrow_back_ios_new, color: Color(0xFF4B3B63), size: 17),
                ),
              ),
              const SizedBox(width: 10),
              const TX('CROPO CAM', style: TextStyle(
                  color: Color(0xFF6B21A8), fontWeight: FontWeight.w900, fontSize: 15, letterSpacing: 1)),
            ]),
          ),
          const SizedBox(height: 6),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 20),
            child: TX('Select a fruit to count',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: Color(0xFF2D1B45))),
          ),
          const Padding(
            padding: EdgeInsets.fromLTRB(20, 4, 20, 0),
            child: TX('Each fruit uses its own trained counter — no internet-based image AI needed.',
                style: TextStyle(fontSize: 12.5, color: Color(0xFF6B21A8))),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
            child: GestureDetector(
              onTap: () => setState(() => _yieldAnalysisEnabled = !_yieldAnalysisEnabled),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                      color: _yieldAnalysisEnabled
                          ? const Color(0xFF9333EA)
                          : Colors.black.withOpacity(0.08),
                      width: _yieldAnalysisEnabled ? 1.5 : 1),
                ),
                child: Row(children: [
                  Icon(
                    _yieldAnalysisEnabled ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                    color: _yieldAnalysisEnabled ? const Color(0xFF9333EA) : Colors.grey.shade400,
                    size: 22,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      const TX('Yield & Quality Analysis',
                          style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: Color(0xFF2D1B45))),
                      TX(
                        _yieldAnalysisEnabled
                            ? 'On — also reads ripeness/quality via CropO backend'
                            : 'Off — just the count, no quality/yield AI pass',
                        style: TextStyle(fontSize: 11.5, color: Colors.grey.shade600),
                      ),
                    ]),
                  ),
                ]),
              ),
            ),
          ),

          // ── Get Total Yield — a separate feature from the ripeness/
          // quality toggle above. Ticking this shows a plot-area input;
          // that area plus the counted fruit density gets sent to a
          // real backend endpoint (not Gemini) to extrapolate a total
          // yield figure for the whole plot.
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: GestureDetector(
              onTap: () => setState(() => _getTotalYieldEnabled = !_getTotalYieldEnabled),
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                decoration: BoxDecoration(
                  color: Colors.white,
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(
                      color: _getTotalYieldEnabled
                          ? const Color(0xFF9333EA)
                          : Colors.black.withOpacity(0.08),
                      width: _getTotalYieldEnabled ? 1.5 : 1),
                ),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Row(children: [
                    Icon(
                      _getTotalYieldEnabled ? Icons.check_box_rounded : Icons.check_box_outline_blank_rounded,
                      color: _getTotalYieldEnabled ? const Color(0xFF9333EA) : Colors.grey.shade400,
                      size: 22,
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                        const TX('Get Total Yield',
                            style: TextStyle(fontSize: 13.5, fontWeight: FontWeight.w800, color: Color(0xFF2D1B45))),
                        TX(
                          _getTotalYieldEnabled
                              ? 'Enter your plot area to estimate total yield'
                              : 'Off — extrapolate the count to your whole plot',
                          style: TextStyle(fontSize: 11.5, color: Colors.grey.shade600),
                        ),
                      ]),
                    ),
                  ]),
                  if (_getTotalYieldEnabled) ...[
                    const SizedBox(height: 10),
                    TextField(
                      controller: _plotAreaCtrl,
                      keyboardType: const TextInputType.numberWithOptions(decimal: true),
                      decoration: InputDecoration(
                        labelText: 'Plot area (acres)',
                        filled: true, fillColor: Colors.grey.shade50,
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(10), borderSide: BorderSide.none),
                        contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                      ),
                    ),
                  ],
                ]),
              ),
            ),
          ),

          Expanded(
            child: GridView.builder(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
              gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
                crossAxisCount: 3, mainAxisSpacing: 12, crossAxisSpacing: 12, childAspectRatio: 0.92,
              ),
              itemCount: _FruitDetector.all.length,
              itemBuilder: (context, i) {
                final det = _FruitDetector.all[i];
                final isSuggested = suggested?.slug == det.slug;
                return GestureDetector(
                  onTap: () => _selectFruit(det),
                  child: Container(
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(16),
                      border: Border.all(
                          color: isSuggested ? const Color(0xFF9333EA) : Colors.black.withOpacity(0.08),
                          width: isSuggested ? 1.6 : 1),
                      boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04),
                          blurRadius: 6, offset: const Offset(0, 2))],
                    ),
                    child: Column(mainAxisAlignment: MainAxisAlignment.center, children: [
                      TX(det.emoji, style: const TextStyle(fontSize: 30)),
                      const SizedBox(height: 6),
                      TX(det.display, textAlign: TextAlign.center, style: const TextStyle(
                          fontSize: 12.5, fontWeight: FontWeight.w700, color: Color(0xFF4B3B63))),
                      if (isSuggested) ...[
                        const SizedBox(height: 4),
                        Container(
                          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                          decoration: BoxDecoration(
                              color: const Color(0xFF9333EA).withOpacity(0.12),
                              borderRadius: BorderRadius.circular(10)),
                          child: const TX('Your crop', style: TextStyle(
                              fontSize: 9.5, fontWeight: FontWeight.w800, color: Color(0xFF9333EA))),
                        ),
                      ],
                    ]),
                  ),
                );
              },
            ),
          ),
        ]),
      ),
    );
  }

  Widget _body() {
    switch (_mode) {
      case _GrapeMode.camera:     return _cameraBody();
      case _GrapeMode.recording:  return _recordingBody();
      case _GrapeMode.processing: return _processingBody();
      case _GrapeMode.video:      return _videoBody();
      case _GrapeMode.idle:       return _idleBody();
    }
  }

  // ── Recording body: camera preview + pulsing REC indicator ───
  Widget _recordingBody() {
    if (!_camReady || _camCtrl == null) {
      return const Center(child: CircularProgressIndicator(color: Color(0xFF9333EA)));
    }
    return Stack(fit: StackFit.expand, children: [
      CameraPreview(_camCtrl!),
      // REC indicator top-right
      Positioned(top: 16, right: 16,
        child: AnimatedBuilder(
          animation: _pulseAnim,
          builder: (_, __) => Opacity(
            opacity: _pulseAnim.value,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: Colors.red.withOpacity(0.85),
                borderRadius: BorderRadius.circular(12),
              ),
              child: const Row(mainAxisSize: MainAxisSize.min, children: [
                Icon(Icons.fiber_manual_record, color: Colors.white, size: 10),
                SizedBox(width: 5),
                TX('REC', style: TextStyle(color: Colors.white,
                    fontWeight: FontWeight.w900, fontSize: 14, letterSpacing: 1.5)),
              ]),
            ),
          ),
        ),
      ),
      // Tap anywhere to stop
      Positioned(bottom: 24, left: 0, right: 0,
        child: Center(child: GestureDetector(
          onTap: _stopVideoRecord,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 32, vertical: 14),
            decoration: BoxDecoration(
              color: Colors.red,
              borderRadius: BorderRadius.circular(32),
              boxShadow: [BoxShadow(color: Colors.red.withOpacity(0.5),
                  blurRadius: 16, offset: const Offset(0,4))],
            ),
            child: const Row(mainAxisSize: MainAxisSize.min, children: [
              Icon(Icons.stop_rounded, color: Colors.white, size: 22),
              SizedBox(width: 8),
              TX('Stop & Save', style: TextStyle(color: Colors.white,
                  fontWeight: FontWeight.w900, fontSize: 15)),
            ]),
          ),
        )),
      ),
      // Corner markers
      ..._corners(),
    ]);
  }

  Widget _errorBody() => Center(child: Padding(
    padding: const EdgeInsets.all(28),
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      Container(
        width: 72, height: 72,
        decoration: BoxDecoration(shape: BoxShape.circle,
          color: Colors.red.withOpacity(0.15),
          border: Border.all(color: Colors.red.withOpacity(0.5))),
        child: const Icon(Icons.cloud_off, color: Colors.red, size: 34),
      ),
      const SizedBox(height: 20),
      Text(AppStrings.of(context).apiUnreachable, style: const TextStyle(
          color: Color(0xFF1E1230), fontWeight: FontWeight.w900, fontSize: 18)),
      const SizedBox(height: 12),
      Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(color: Colors.red.withOpacity(0.1),
          borderRadius: BorderRadius.circular(16),
          border: Border.all(color: Colors.red.withOpacity(0.3))),
        child: TX(_apiError ?? '', textAlign: TextAlign.center,
            style: const TextStyle(color: Colors.red, fontSize: 14,
                fontWeight: FontWeight.w500, height: 1.4)),
      ),
      const SizedBox(height: 20),
      GestureDetector(
        onTap: _checkApi,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 12),
          decoration: BoxDecoration(color: const Color(0xFF6B21A8),
              borderRadius: BorderRadius.circular(20)),
          child: Text(AppStrings.of(context).retry, style: const TextStyle(
              color: Colors.white, fontWeight: FontWeight.w900)),
        ),
      ),
    ]),
  ));

  Widget _loadingBody() => Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
    AnimatedBuilder(
      animation: _pulseAnim,
      builder: (_, child) => Transform.scale(scale: _pulseAnim.value, child: child),
      child: Container(
        width: 100, height: 100,
        decoration: BoxDecoration(shape: BoxShape.circle,
          color: const Color(0xFF6B21A8).withOpacity(0.2),
          border: Border.all(color: const Color(0xFF9333EA).withOpacity(0.5), width: 2)),
        child: const Icon(Icons.cloud_sync, color: Color(0xFFA855F7), size: 48),
      ),
    ),
    const SizedBox(height: 24),
    const CircularProgressIndicator(color: Color(0xFF9333EA), strokeWidth: 3),
    const SizedBox(height: 16),
    Text(AppStrings.of(context).connectingGrapeApi, style: TextStyle(
        color: Colors.grey.shade700, fontWeight: FontWeight.w700, fontSize: 15)),
    const SizedBox(height: 6),
    TX('Connecting to detector…',
        style: TextStyle(color: Colors.grey.shade400, fontSize: 12, fontWeight: FontWeight.w600)),
  ]));

  /// Returns the emotion GIF path based on field health score stored in
  Widget _idleBody() => SingleChildScrollView(
    padding: const EdgeInsets.all(32),
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      AnimatedBuilder(
        animation: _pulseAnim,
        builder: (_, child) => Transform.scale(scale: _pulseAnim.value, child: child),
        child: Stack(alignment: Alignment.center, children: [
          Container(
            width: 130, height: 130,
            decoration: BoxDecoration(shape: BoxShape.circle,
              gradient: const RadialGradient(colors: [
                Color(0xFFEDE1FA),
                Color(0xFFF7F1FD),
              ]),
              border: Border.all(color: const Color(0xFF9333EA).withOpacity(0.35), width: 2),
              boxShadow: [BoxShadow(
                  color: const Color(0xFF9333EA).withOpacity(0.18),
                  blurRadius: 20, offset: const Offset(0, 8))],
            ),
          ),
          TX(
            _detector?.emoji ?? '🍎',
            style: const TextStyle(fontSize: 52),
          ),
        ]),
      ),
      const SizedBox(height: 28),
      TX(_countTitle,
        style: const TextStyle(color: Color(0xFF1E1230), fontWeight: FontWeight.w900,
            fontSize: 24, letterSpacing: -0.3)),
      const SizedBox(height: 10),
      TX(
        _countSubtitle,
        textAlign: TextAlign.center,
        style: TextStyle(color: Colors.grey.shade600, fontSize: 14,
            fontWeight: FontWeight.w500, height: 1.5),
      ),

      // ── Locally saved video — show path + Upload button ──────
      if (_savedVideoPath != null) ...[
        const SizedBox(height: 20),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.green.withOpacity(0.12),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: Colors.green.withOpacity(0.4)),
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Row(children: [
              Icon(Icons.check_circle_rounded, color: Colors.green, size: 16),
              SizedBox(width: 6),
              TX('Video saved locally', style: TextStyle(
                  color: Colors.green, fontWeight: FontWeight.w800, fontSize: 14)),
            ]),
            const SizedBox(height: 6),
            TX(
              _savedVideoPath!.split('/').last,
              style: TextStyle(color: Colors.grey.shade600, fontSize: 13),
              overflow: TextOverflow.ellipsis,
            ),
          ]),
        ),
        const SizedBox(height: 12),
        GestureDetector(
          onTap: _uploadSavedVideo,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 16),
            decoration: BoxDecoration(
              gradient: const LinearGradient(
                  colors: [Color(0xFF6B21A8), Color(0xFF9333EA)]),
              borderRadius: BorderRadius.circular(20),
              boxShadow: [BoxShadow(
                  color: const Color(0xFF9333EA).withOpacity(0.4),
                  blurRadius: 12, offset: const Offset(0, 4))],
            ),
            child: const Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              Icon(Icons.cloud_upload_rounded, color: Colors.white, size: 20),
              SizedBox(width: 8),
              TX('Upload & Count Clusters',
                  style: TextStyle(color: Colors.white,
                      fontWeight: FontWeight.w900, fontSize: 15)),
            ]),
          ),
        ),
      ],

      // Show last annotated result with count + breakdown
      if (_annotatedImage != null || _count > 0) ...[        const SizedBox(height: 24),
        // Total count badge
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          decoration: BoxDecoration(
            gradient: const LinearGradient(
              colors: [Color(0xFF6B21A8), Color(0xFF9333EA)],
              begin: Alignment.topLeft, end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(20),
            boxShadow: [BoxShadow(color: const Color(0xFF9333EA).withOpacity(0.4),
                blurRadius: 12, offset: const Offset(0, 4))],
          ),
          child: Row(mainAxisSize: MainAxisSize.min, children: [
            const TX('🍎', style: TextStyle(fontSize: 22)),
            const SizedBox(width: 10),
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              TX('$_count', style: const TextStyle(
                  color: Colors.white, fontSize: 28,
                  fontWeight: FontWeight.w900, height: 1)),
              const TX('detected', style: TextStyle(
                  color: Colors.white70, fontSize: 13, fontWeight: FontWeight.w600)),
            ]),
          ]),
        ),
        // Per-class breakdown — donut chart + legend
        if (_counts.isNotEmpty) ...[
          const SizedBox(height: 14),
          _breakdownChart(),
        ],

        // ── Yield Overview dashboard — bar chart + gauge ─────────────
        // Gated behind the Yield & Quality Analysis checkbox from the
        // fruit selection page — unticked, this whole section stays
        // hidden and only the plain count shows. Also only renders when
        // its underlying figure is actually available — an unparseable
        // field area or a Gemini reply that didn't include the yield
        // numbers just hides that bar rather than faking a value.
        if (_yieldAnalysisEnabled && (_avgFruitWeightG != null || _typicalYieldPerAcreKg != null)) ...[
          const SizedBox(height: 16),
          _yieldOverviewChart(),
        ],
        // ── Health — from Gemini looking at the actual photo ──────────
        if (_yieldAnalysisEnabled && _quality != null) ...[
          const SizedBox(height: 14),
          _healthGaugeCard(),
        ],
        // Annotated frame — the /video endpoint itself returns only ONE
        // annotated image (not a playable video), shown honestly as a
        // frame. The multi-frame in-app player below (when available) is
        // the actual "annotated video" experience, built client-side —
        // see _buildAnnotatedFrameSequence for why.
        if (_annotatedImage != null) ...[
          const SizedBox(height: 20),
          TX('ANNOTATED FRAME  ·  scroll to view', style: TextStyle(
              fontSize: 11, fontWeight: FontWeight.w900,
              color: Colors.grey.shade500, letterSpacing: 1.2)),
          const SizedBox(height: 8),
          ClipRRect(
            borderRadius: BorderRadius.circular(20),
            child: Image.memory(_annotatedImage!, fit: BoxFit.contain,
                width: double.infinity),
          ),
        ],
        // ── Annotated "video" — several real annotated frames played
        // back in-app. Not an exportable MP4 (this backend has no video-
        // encoding capability to produce one), but genuinely more than a
        // single static frame — each frame below was independently sent
        // through the same annotation model, not interpolated or faked.
        if (_annotatingVideoFrames) ...[
          const SizedBox(height: 20),
          Container(
            padding: const EdgeInsets.all(16),
            decoration: BoxDecoration(
              color: const Color(0xFF9333EA).withOpacity(0.06),
              borderRadius: BorderRadius.circular(16),
            ),
            child: Row(children: [
              const SizedBox(width: 18, height: 18,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Color(0xFF9333EA))),
              const SizedBox(width: 12),
              Expanded(child: TX(
                  _annotatedFrameTarget > 0
                      ? 'Annotating video frame $_annotatedFrameProgress of $_annotatedFrameTarget…'
                      : 'Preparing annotated video…',
                  style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF6B21A8)))),
            ]),
          ),
        ] else if (_annotatedVideoFrames.length > 1) ...[
          const SizedBox(height: 20),
          TX('ANNOTATED VIDEO  ·  ${_annotatedVideoFrames.length} frames',
              style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900,
                  color: Colors.grey.shade500, letterSpacing: 1.2)),
          const SizedBox(height: 8),
          _AnnotatedFramePlayer(frames: _annotatedVideoFrames),
        ],
      ],
    ]),
  );

  // ── Camera body: live preview + CustomPainter bounding boxes ──
  Widget _cameraBody() {
    if (!_camReady || _camCtrl == null) {
      return const Center(child: CircularProgressIndicator(color: Color(0xFF9333EA)));
    }
    // Camera sensor is landscape on Android; previewSize.width > height.
    // CameraPreview rotates the display to portrait, so we swap dims for the painter.
    final previewSize = _camCtrl!.value.previewSize;
    final double srcW = previewSize != null
        ? (previewSize.width > previewSize.height ? previewSize.height : previewSize.width)
        : _detSrcW;
    final double srcH = previewSize != null
        ? (previewSize.width > previewSize.height ? previewSize.width : previewSize.height)
        : _detSrcH;

    return Stack(fit: StackFit.expand, children: [
      CameraPreview(_camCtrl!),
      // Draw bounding boxes using CustomPainter
      CustomPaint(
        painter: _BoxPainter(
          dets: _dets,
          srcW: _detSrcW > 0 ? _detSrcW : srcW,
          srcH: _detSrcH > 0 ? _detSrcH : srcH,
        ),
      ),
      // Corner markers
      ..._corners(),
      // Spinner while API call in flight
      if (_detecting)
        Positioned(top: 12, right: 12,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(color: Colors.black54,
                borderRadius: BorderRadius.circular(12)),
            child: const Row(mainAxisSize: MainAxisSize.min, children: [
              SizedBox(width: 10, height: 10,
                child: CircularProgressIndicator(
                    color: Color(0xFFA855F7), strokeWidth: 2)),
              SizedBox(width: 6),
              TX('Detecting…', style: TextStyle(color: Colors.white70,
                  fontSize: 12, fontWeight: FontWeight.w700)),
            ]),
          ),
        ),
    ]);
  }

  // ── Video body: player + CustomPainter bounding boxes ─────────
  Widget _videoBody() {
    if (!_vidReady || _vidCtrl == null) {
      return const Center(child: CircularProgressIndicator(color: Color(0xFF9333EA)));
    }
    return Stack(fit: StackFit.expand, children: [
      // Video player — boxes + count banner are baked into the video pixels
      Center(child: AspectRatio(
        aspectRatio: _vidCtrl!.value.aspectRatio,
        child: VideoPlayer(_vidCtrl!),
      )),
      // Play/pause button
      Positioned(bottom: 16, left: 0, right: 0,
        child: Center(child: GestureDetector(
          onTap: () {
            if (_vidCtrl!.value.isPlaying) {
              _vidCtrl!.pause();
            } else {
              _vidCtrl!.play();
            }
          },
          child: Container(
            width: 56, height: 56,
            decoration: BoxDecoration(shape: BoxShape.circle,
              color: Colors.black54,
              border: Border.all(color: Colors.white30, width: 1.5)),
            child: Icon(_vidPlaying ? Icons.pause : Icons.play_arrow,
                color: Colors.white, size: 28),
          ),
        )),
      ),
    ]);
  }

  Widget _processingBody() => Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
    const SizedBox(width: 60, height: 60,
      child: CircularProgressIndicator(color: Color(0xFF9333EA), strokeWidth: 4)),
    const SizedBox(height: 24),
    Text(AppStrings.of(context).sendingToGrapeApi, style: const TextStyle(
        color: Color(0xFF1E1230), fontWeight: FontWeight.w900, fontSize: 16)),
    const SizedBox(height: 8),
    Text(AppStrings.of(context).yoloRunning,
        style: TextStyle(color: Colors.grey.shade600, fontSize: 14)),
    const SizedBox(height: 20),
    AnimatedBuilder(
      animation: _pulseAnim,
      builder: (_, __) => Opacity(
        opacity: _pulseAnim.value,
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
          decoration: BoxDecoration(
            color: const Color(0xFF9333EA).withOpacity(0.1),
            borderRadius: BorderRadius.circular(16),
            border: Border.all(color: const Color(0xFF9333EA).withOpacity(0.3))),
          child: const TX('Analyzing your image…',
              style: TextStyle(color: Color(0xFF7C3AED),
                  fontWeight: FontWeight.w700, fontSize: 13)),
        ),
      ),
    ),
  ]));

  Widget _countBadge() => Container(
    margin: const EdgeInsets.fromLTRB(16, 12, 16, 8),
    padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 16),
    decoration: BoxDecoration(
      gradient: const LinearGradient(
        colors: [Color(0xFF4C1D95), Color(0xFF7C3AED)],
        begin: Alignment.topLeft, end: Alignment.bottomRight),
      borderRadius: BorderRadius.circular(24),
      boxShadow: [BoxShadow(
          color: const Color(0xFF7C3AED).withOpacity(0.4),
          blurRadius: 16, offset: const Offset(0, 6))],
    ),
    child: Row(children: [
      Container(
        width: 52, height: 52,
        decoration: BoxDecoration(shape: BoxShape.circle,
          color: Colors.white.withOpacity(0.15),
          border: Border.all(color: Colors.white30, width: 1.5)),
        child: Center(
          child: TX(_detector?.emoji ?? '🍎', style: const TextStyle(fontSize: 26)),
        ),
      ),
      const SizedBox(width: 16),
      Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        TX(_unitLabelUpper,
            style: const TextStyle(color: Colors.white60, fontSize: 12,
                fontWeight: FontWeight.w900, letterSpacing: 1.5)),
        const SizedBox(height: 2),
        AnimatedBuilder(
          animation: _pulseAnim,
          builder: (_, __) => TX('$_count',
            style: TextStyle(
              color: Colors.white, fontWeight: FontWeight.w900, fontSize: 36,
              shadows: _count > 0
                  ? [Shadow(color: Colors.white.withOpacity(0.3), blurRadius: 8)]
                  : null)),
        ),
      ]),
      const Spacer(),
      if (_mode == _GrapeMode.camera && _camReady)
        Column(crossAxisAlignment: CrossAxisAlignment.end, children: [
          Text(AppStrings.of(context).liveApi, style: const TextStyle(
              color: Colors.white60, fontSize: 12,
              fontWeight: FontWeight.w900, letterSpacing: 1)),
          const SizedBox(height: 4),
          Container(width: 10, height: 10,
              decoration: const BoxDecoration(color: Colors.red, shape: BoxShape.circle)),
        ]),
    ]),
  );

  Widget _bottomBar() => Container(
    padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
    child: Row(children: [
      Expanded(child: GestureDetector(
        onTap: _mode == _GrapeMode.camera
            ? () async { await _stopCamera(); setState(() => _mode = _GrapeMode.idle); }
            : _startCamera,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 18),
          decoration: BoxDecoration(
            gradient: _mode == _GrapeMode.camera
                ? const LinearGradient(colors: [Color(0xFF991B1B), Color(0xFFDC2626)])
                : const LinearGradient(colors: [Color(0xFF4C1D95), Color(0xFF7C3AED)]),
            borderRadius: BorderRadius.circular(20),
            boxShadow: [BoxShadow(
                color: (_mode == _GrapeMode.camera ? Colors.red : const Color(0xFF7C3AED))
                    .withOpacity(0.4),
                blurRadius: 12, offset: const Offset(0, 4))]),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(_mode == _GrapeMode.camera ? Icons.videocam_off : Icons.videocam,
                color: Colors.white, size: 26),
            const SizedBox(height: 4),
            TX(_mode == _GrapeMode.camera ? 'Stop' : 'Live Camera',
                style: const TextStyle(color: Colors.white,
                    fontWeight: FontWeight.w900, fontSize: 14)),
          ]),
        ),
      )),
      const SizedBox(width: 10),
      Expanded(child: GestureDetector(
        onTap: _pickImage,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 18),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.black.withOpacity(0.08), width: 1.5),
            boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04),
                blurRadius: 8, offset: const Offset(0, 3))]),
          child: const Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.image_outlined, color: Color(0xFF6B21A8), size: 26),
            SizedBox(height: 4),
            TX('Pick Image', style: TextStyle(color: Color(0xFF4B3B63),
                fontWeight: FontWeight.w700, fontSize: 14)),
          ]),
        ),
      )),
      const SizedBox(width: 10),
      Expanded(child: GestureDetector(
        onTap: _mode == _GrapeMode.processing ? null : _pickVideo,
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 18),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: Colors.black.withOpacity(0.08), width: 1.5),
            boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04),
                blurRadius: 8, offset: const Offset(0, 3))]),
          child: const Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(Icons.video_file_outlined, color: Color(0xFF6B21A8), size: 26),
            SizedBox(height: 4),
            TX('Pick Video', style: TextStyle(color: Color(0xFF4B3B63),
                fontWeight: FontWeight.w700, fontSize: 14)),
          ]),
        ),
      )),
      const SizedBox(width: 10),
      // Record Video — saves to local storage, then shows Upload button
      Expanded(child: GestureDetector(
        onTap: _mode == _GrapeMode.processing
            ? null
            : (_isRecording ? _stopVideoRecord : _startVideoRecord),
        child: Container(
          padding: const EdgeInsets.symmetric(vertical: 18),
          decoration: BoxDecoration(
            color: _isRecording
                ? Colors.red.withOpacity(0.08)
                : Colors.white,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
              color: _isRecording ? Colors.red.withOpacity(0.5) : Colors.black.withOpacity(0.08),
              width: 1.5,
            ),
            boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04),
                blurRadius: 8, offset: const Offset(0, 3))],
          ),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            Icon(
              _isRecording ? Icons.stop_circle_outlined : Icons.videocam_rounded,
              color: _isRecording ? Colors.red : const Color(0xFF6B21A8),
              size: 26,
            ),
            const SizedBox(height: 4),
            TX(
              _isRecording ? 'Stop Rec' : 'Record',
              style: TextStyle(
                color: _isRecording ? Colors.red : const Color(0xFF4B3B63),
                fontWeight: FontWeight.w700,
                fontSize: 14,
              ),
            ),
          ]),
        ),
      )),
    ]),
  );

  List<Widget> _corners() {
    Widget corner(Alignment a) => Positioned.fill(
      child: Align(alignment: a,
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: SizedBox(width: 36, height: 36,
            child: CustomPaint(painter: _CornerP(
              color: const Color(0xFFA855F7),
              flipX: a == Alignment.topRight || a == Alignment.bottomRight,
              flipY: a == Alignment.bottomLeft || a == Alignment.bottomRight,
            )),
          ),
        ),
      ),
    );
    return [
      corner(Alignment.topLeft),
      corner(Alignment.topRight),
      corner(Alignment.bottomLeft),
      corner(Alignment.bottomRight),
    ];
  }
}

// ── Bounding box painter ──────────────────────────────────────────
// Scales detection coords from (srcW × srcH) to the actual canvas size.
class _BoxPainter extends CustomPainter {
  final List<_Detect> dets;
  final double srcW, srcH;
  _BoxPainter({required this.dets, required this.srcW, required this.srcH});

  @override
  void paint(Canvas canvas, Size size) {
    if (dets.isEmpty || srcW <= 0 || srcH <= 0) return;

    final scaleX = size.width  / srcW;
    final scaleY = size.height / srcH;

    final fillPaint = Paint()
      ..color = const Color(0xFFA855F7).withOpacity(0.18)
      ..style = PaintingStyle.fill;
    final borderPaint = Paint()
      ..color = const Color(0xFFA855F7)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.5;
    final labelBg = Paint()
      ..color = const Color(0xFF6B21A8)
      ..style = PaintingStyle.fill;

    for (final d in dets) {
      final rect = Rect.fromLTWH(
        d.x * scaleX, d.y * scaleY,
        d.w * scaleX, d.h * scaleY,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(4)),
        fillPaint,
      );
      canvas.drawRRect(
        RRect.fromRectAndRadius(rect, const Radius.circular(4)),
        borderPaint,
      );

      // Confidence label
      final label = '${(d.conf * 100).round()}%';
      final tp = TextPainter(
        text: TextSpan(
          text: label,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 13,
            fontWeight: FontWeight.w900,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout();

      const pad = 4.0;
      final labelTop = (rect.top - 20).clamp(0.0, size.height - 20);
      final labelRect = Rect.fromLTWH(
        rect.left, labelTop, tp.width + pad * 2, 18);
      canvas.drawRRect(
        RRect.fromRectAndRadius(labelRect, const Radius.circular(4)),
        labelBg,
      );
      tp.paint(canvas, Offset(rect.left + pad, labelTop + 3));
    }
  }

  @override
  bool shouldRepaint(_BoxPainter old) =>
      old.dets != dets || old.srcW != srcW || old.srcH != srcH;
}

// ── Corner painter ────────────────────────────────────────────────
class _CornerP extends CustomPainter {
  final Color color;
  final bool flipX, flipY;
  _CornerP({required this.color, required this.flipX, required this.flipY});

  @override
  void paint(Canvas canvas, Size s) {
    final p = Paint()
      ..color = color ..strokeWidth = 3
      ..style = PaintingStyle.stroke ..strokeCap = StrokeCap.round;
    final x  = flipX ? s.width  : 0.0;
    final y  = flipY ? s.height : 0.0;
    final dx = flipX ? -s.width * 0.6 : s.width * 0.6;
    final dy = flipY ? -s.height * 0.6 : s.height * 0.6;
    canvas.drawLine(Offset(x, y), Offset(x + dx, y), p);
    canvas.drawLine(Offset(x, y), Offset(x, y + dy), p);
  }

  @override
  bool shouldRepaint(_CornerP o) => false;
}

// ── Detection data class ──────────────────────────────────────────
class _Detect {
  final double x, y, w, h, conf;
  const _Detect({required this.x, required this.y,
      required this.w, required this.h, required this.conf});
}

// ═══════════════════════════════════════════════════════════════════
// TOP-LEVEL ISOLATE HELPERS  (must be top-level for compute())
// ═══════════════════════════════════════════════════════════════════

/// Data passed into the background isolate — all plain Dart types.
class _YuvParams {
  final Uint8List yBytes, uBytes, vBytes;
  final int width, height, yRowStride, uvRowStride, uvPixStride;
  const _YuvParams({
    required this.yBytes, required this.uBytes, required this.vBytes,
    required this.width,  required this.height,
    required this.yRowStride, required this.uvRowStride, required this.uvPixStride,
  });
}

/// Runs in a separate isolate — YUV420 → RGBA using integer arithmetic only.
/// No floating-point per pixel = minimal GC pressure, no dropped frames.
Uint8List? _yuvToRgbaIsolate(_YuvParams p) {
  try {
    final int w = p.width;
    final int h = p.height;
    final rgba = Uint8List(w * h * 4);
    int idx = 0;
    for (int row = 0; row < h; row++) {
      for (int col = 0; col < w; col++) {
        final int yIdx  = row * p.yRowStride + col;
        final int uvIdx = (row >> 1) * p.uvRowStride + (col >> 1) * p.uvPixStride;
        final int Y  = p.yBytes[yIdx];
        final int Cb = p.uBytes[uvIdx] - 128;
        final int Cr = p.vBytes[uvIdx] - 128;
        // BT.601 integer approximation (scaled ×1024)
        rgba[idx++] = (Y + ((1402 * Cr) >> 10)).clamp(0, 255);
        rgba[idx++] = (Y - ((344 * Cb + 714 * Cr) >> 10)).clamp(0, 255);
        rgba[idx++] = (Y + ((1772 * Cb) >> 10)).clamp(0, 255);
        rgba[idx++] = 255;
      }
    }
    return rgba;
  } catch (_) {
    return null;
  }
}


// ─── Address line widget: reverse-geocodes on first build, caches result ─────
class _PlotAddressLine extends StatefulWidget {
  final double lat, lng;
  final String? storedLocation;
  const _PlotAddressLine({required this.lat, required this.lng, this.storedLocation});
  @override
  State<_PlotAddressLine> createState() => _PlotAddressLineState();
}

class _PlotAddressLineState extends State<_PlotAddressLine> {
  String? _address;
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    if (widget.storedLocation != null && widget.storedLocation!.isNotEmpty) {
      _address = widget.storedLocation;
      _loading = false;
    } else {
      _load();
    }
  }

  Future<void> _load() async {
    final addr = await _reverseGeocode(widget.lat, widget.lng);
    if (mounted) setState(() { _address = addr; _loading = false; });
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) {
      return const Padding(
        padding: EdgeInsets.only(top: 4),
        child: Row(children: [
          Icon(Icons.location_on_rounded, size: 10, color: AppColors.primary),
          SizedBox(width: 3),
          SizedBox(width: 8, height: 8, child: CircularProgressIndicator(strokeWidth: 1.5, color: AppColors.primary)),
        ]),
      );
    }
    final label = (_address != null && _address!.isNotEmpty)
        ? _address!
        : '${widget.lat.toStringAsFixed(4)}, ${widget.lng.toStringAsFixed(4)}';
    return Padding(
      padding: const EdgeInsets.only(top: 4),
      child: Row(children: [
        const Icon(Icons.location_on_rounded, size: 10, color: AppColors.primary),
        const SizedBox(width: 3),
        Expanded(
          child: TX(
            label,
            style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w600, color: AppColors.primary, letterSpacing: 0.2),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ),
      ]),
    );
  }
}
