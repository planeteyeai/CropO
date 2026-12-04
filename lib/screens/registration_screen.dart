import 'package:flutter/material.dart';
import '../constants/app_strings.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import '../constants/app_constants.dart';
import '../constants/crop_data.dart';
import '../constants/registration_strings.dart';
import '../main.dart' show appLocale, saveLocale;
import '../services/admin_boundary_api.dart';
import '../services/api_service.dart';
import '../widgets/common_widgets.dart';
import '../widgets/cropo_registering_overlay.dart';
import '../widgets/photo_picker_field.dart';
import 'map_plot_screen.dart';
import 'face_auth_screen.dart';
import 'add_plot_screen.dart' show CropSpacingSection;
import '../utils/mixpanel_events.dart';
import '../services/mixpanel_service.dart';

import '../widgets/tx.dart';
class RegistrationScreen extends StatefulWidget {
  final void Function(Map<String, dynamic>?) onComplete;
  final VoidCallback onBack;
  const RegistrationScreen({super.key, required this.onComplete, required this.onBack});

  @override
  State<RegistrationScreen> createState() => _RegistrationScreenState();
}

class _RegistrationScreenState extends State<RegistrationScreen> {
  final _key = GlobalKey<FormState>();
  bool _showMap = false, _loading = false;
  String? _error;
  /// Registration-form language (en/hi/mr/kn/ta/te/or). Also syncs appLocale
  /// so the rest of the app continues in the same language after signup.
  late String _regLang;

  final _first = TextEditingController();
  final _last = TextEditingController();
  final _user = TextEditingController();
  final _email = TextEditingController();
  final _pass = TextEditingController();
  final _phone = TextEditingController();
  final _village = TextEditingController();
  final _taluka = TextEditingController();
  final _district = TextEditingController();
  final _state = TextEditingController();
  final _passConfirm = TextEditingController();

  // Optional photo — uploads immediately on pick (see PhotoPickerField);
  // s3Key is the documented `profile_picture` field.
  PickedPhoto _profilePhoto = const PickedPhoto();

  String _cropType = '', _cropVariety = '', _irrigation = irrigationTypes[0];
  DateTime _plantDate = DateTime.now();
  String _soilType = 'Clay Loam';
  // Crop spacing — same as Add Plot; 0 = use crop default on the map animation.
  double _rowSpacingM = 0.0;
  double _plantSpacingM = 0.0;
  static const Map<String, Map<String, int>> _soilPresets = {
    'Clay':       {'sand': 23, 'silt': 31, 'clay': 46},
    'Sandy Loam': {'sand': 47, 'silt': 22, 'clay': 31},
    'Clay Loam':  {'sand': 29, 'silt': 34, 'clay': 37},
    'Loam':       {'sand': 51, 'silt': 29, 'clay': 20},
  };

  // Cascading Maharashtra admin location (exact API name strings).
  static const String _defaultState = 'Maharashtra';
  List<String> _districtOptions = const [];
  List<String> _subdistrictOptions = const [];
  List<String> _villageOptions = const [];
  String? _selectedDistrict;
  String? _selectedSubdistrict;
  String? _selectedVillage;
  bool _loadingDistricts = false;
  bool _loadingSubdistricts = false;
  bool _loadingVillages = false;
  String? _locationLoadError;

  // Face enroll state — shown after registration succeeds
  final bool _showFaceEnroll  = false;
  Map<String, dynamic>? _pendingCompleteData; // held until face step done/skipped

  RegistrationStrings get _s => RegistrationStrings.of(_regLang);

  @override
  void initState() {
    super.initState();
    final code = appLocale.value.languageCode;
    _regLang = RegistrationStrings.supported.containsKey(code) ? code : 'en';
    _state.text = _defaultState;
    _loadDistricts();
  }

  Future<void> _loadDistricts() async {
    setState(() {
      _loadingDistricts = true;
      _locationLoadError = null;
    });
    try {
      final list = await AdminBoundaryApi.fetchDistricts();
      if (!mounted) return;
      setState(() {
        _districtOptions = list;
        _loadingDistricts = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingDistricts = false;
        _locationLoadError = 'Could not load districts. Check your connection.';
      });
    }
  }

  Future<void> _onDistrictChanged(String? value) async {
    final d = value?.trim();
    setState(() {
      _selectedDistrict = (d == null || d.isEmpty) ? null : d;
      _selectedSubdistrict = null;
      _selectedVillage = null;
      _subdistrictOptions = const [];
      _villageOptions = const [];
      _district.text = _selectedDistrict ?? '';
      _taluka.clear();
      _village.clear();
      _locationLoadError = null;
    });
    if (_selectedDistrict == null) return;

    setState(() => _loadingSubdistricts = true);
    try {
      final list = await AdminBoundaryApi.fetchSubdistricts(_selectedDistrict!);
      if (!mounted) return;
      setState(() {
        _subdistrictOptions = list;
        _loadingSubdistricts = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingSubdistricts = false;
        _locationLoadError = 'Could not load subdistricts.';
      });
    }
  }

  Future<void> _onSubdistrictChanged(String? value) async {
    final s = value?.trim();
    setState(() {
      _selectedSubdistrict = (s == null || s.isEmpty) ? null : s;
      _selectedVillage = null;
      _villageOptions = const [];
      _taluka.text = _selectedSubdistrict ?? '';
      _village.clear();
      _locationLoadError = null;
    });
    if (_selectedSubdistrict == null) return;

    setState(() => _loadingVillages = true);
    try {
      final list = await AdminBoundaryApi.fetchVillages(_selectedSubdistrict!);
      if (!mounted) return;
      setState(() {
        _villageOptions = list;
        _loadingVillages = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _loadingVillages = false;
        _locationLoadError = 'Could not load villages.';
      });
    }
  }

  void _onVillageChanged(String? value) {
    final v = value?.trim();
    setState(() {
      _selectedVillage = (v == null || v.isEmpty) ? null : v;
      _village.text = _selectedVillage ?? '';
    });
  }

  Widget _adminDropdown({
    required String label,
    required String? value,
    required List<String> items,
    required bool loading,
    required bool enabled,
    required ValueChanged<String?> onChanged,
    String? hint,
  }) {
    final validValue = (value != null && items.contains(value)) ? value : null;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          padding: const EdgeInsets.only(left: 8, bottom: 8),
          child: Text(
            label.toUpperCase(),
            style: const TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w900,
              color: AppColors.textLight,
              letterSpacing: 1.5,
            ),
          ),
        ),
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(24),
            border: Border.all(color: AppColors.borderLight, width: 2),
          ),
          child: DropdownButtonHideUnderline(
            child: DropdownButton<String>(
              value: validValue,
              isExpanded: true,
              hint: Text(
                loading
                    ? 'Loading…'
                    : (hint ?? 'Select'),
                style: TextStyle(
                  fontWeight: FontWeight.w600,
                  color: Colors.grey.shade500,
                  fontSize: 14,
                ),
              ),
              icon: loading
                  ? const SizedBox(
                      width: 18,
                      height: 18,
                      child: CircularProgressIndicator(strokeWidth: 2),
                    )
                  : const Icon(Icons.expand_more, color: AppColors.textLight),
              style: const TextStyle(
                fontWeight: FontWeight.w700,
                color: AppColors.textDark,
                fontSize: 15,
              ),
              items: items
                  .map((name) => DropdownMenuItem(
                        value: name,
                        child: Text(name),
                      ))
                  .toList(),
              onChanged: (!enabled || loading) ? null : onChanged,
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _setRegLanguage(String code) async {
    if (!RegistrationStrings.supported.containsKey(code) || code == _regLang) {
      return;
    }
    setState(() => _regLang = code);
    appLocale.value = Locale(code);
    await saveLocale(code);
  }

  @override
  void dispose() {
    for (final c in [_first,_last,_user,_email,_pass,_passConfirm,_phone,_village,_taluka,_district,_state]) {
      c.dispose();
    }
    super.dispose();
  }

  String? req(String? v) => (v == null || v.isEmpty) ? _s.required : null;

  /// spacing_a / spacing_b must be 0–999.99 m with ≤2 decimals (or blank).
  String? _validateSpacingBeforeContinue() {
    bool ok(double m) {
      if (m <= 0) return true; // blank / omit
      if (m > 999.99) return false;
      final rounded = double.parse(m.toStringAsFixed(2));
      return (m - rounded).abs() < 1e-9;
    }
    if (!ok(_rowSpacingM) || !ok(_plantSpacingM)) {
      return 'Spacing A/B must be 0–999.99 m with at most 2 decimals';
    }
    return null;
  }

  Future<void> _onMapDone(List<LatLng> polygon, String? locationLabel) async {
    final spacingErr = _validateSpacingBeforeContinue();
    if (spacingErr != null) {
      setState(() { _loading = false; _error = spacingErr; _showMap = false; });
      return;
    }
    setState(() { _loading = true; _error = null; });
    if (!await ApiService.hasNetwork()) {
      setState(() { _loading = false; _error = 'No internet connection. Please check your network.'; });
      return;
    }
    // Prefer the place resolved from the map (searched or reverse-geocoded);
    // fall back to the village/district the farmer already typed into the
    // registration form, so the plot is still named after a real place
    // either way instead of a generic "Main Plot".
    final formLocation = [_village.text.trim(), _district.text.trim()]
        .where((s) => s.isNotEmpty).join(', ');
    final effectiveLocation = (locationLabel != null && locationLabel.isNotEmpty)
        ? locationLabel : (formLocation.isNotEmpty ? formLocation : null);
    try {
      final dateStr = DateFormat('yyyy-MM-dd').format(_plantDate);

      // ── Step 1: Register farmer ───────────────────────────────────
      final response = await ApiService.registerFarmer(
        firstName: _first.text.trim(), lastName: _last.text.trim(),
        username: _user.text.trim(), email: _email.text.trim(),
        password: _pass.text, phoneNumber: _phone.text.trim(),
        village: _village.text.trim(), taluka: _taluka.text.trim(),
        district: _district.text.trim(), state: _state.text.trim(),
        cropType: _cropType, cropVariety: _cropVariety,
        plantationDate: dateStr, irrigationType: _irrigation,
        soilType: _soilType,
        sandPct: _soilPresets[_soilType]!['sand']!,
        siltPct: _soilPresets[_soilType]!['silt']!,
        clayPct: _soilPresets[_soilType]!['clay']!,
        profilePicture: _profilePhoto.s3Key ?? '',
        language: RegistrationStrings.backendNameForCode(_regLang),
        // crop_details.spacing_a / spacing_b (metres). Omitted when 0 / no crop.
        spacingA: _cropType.trim().isNotEmpty && _rowSpacingM > 0
            ? double.parse(_rowSpacingM.toStringAsFixed(2))
            : null,
        spacingB: _cropType.trim().isNotEmpty && _plantSpacingM > 0
            ? double.parse(_plantSpacingM.toStringAsFixed(2))
            : null,
      );

      // Extract farmer_id from registration response
      final rawId = response['farmer_id'] ??
          response['id'] ??
          response['data']?['farmer_id'] ??
          response['data']?['id'];
      final farmerId = rawId != null
          ? (rawId is int ? rawId : int.tryParse(rawId.toString()))
          : null;

      // ── Step 2: Save the plot via addPlot API ─────────────────────
      String? serverPlotId;
      // FIX 9: Correct area using Shoelace + EPSG:3857 projection
      final areaMetrics = PlotAreaCalculator.calculateFromLatLng(polygon);
      final areaLabel = areaMetrics?.displayLabel ?? '0.00 Ac';
      if (farmerId != null) {
        final avgLat = polygon.map((p) => p.latitude).reduce((a, b) => a + b) / polygon.length;
        final avgLng = polygon.map((p) => p.longitude).reduce((a, b) => a + b) / polygon.length;
        final plotName = effectiveLocation != null
            ? '${_cropType.isNotEmpty ? _cropType : "Main"} — $effectiveLocation'
            : '${_cropType.isNotEmpty ? _cropType : "Main"} Plot';
        final polygonCoords = polygon.map((p) => [p.latitude, p.longitude]).toList();

        try {
          final plotResult = await ApiService.addPlot(
            farmerId: farmerId,
            name: plotName,
            center: [avgLat, avgLng],
            polygon: polygonCoords,
            cropType: _cropType.isNotEmpty ? _cropType : null,
            cropVariety: _cropVariety.isNotEmpty ? _cropVariety : null,
            plantationDate: dateStr,
            irrigationType: _irrigation,
            areaLabel: areaLabel,
            areaM2: areaMetrics?.sqm,
            areaAcres: areaMetrics?.acres,
            areaHectares: areaMetrics?.hectares,
            rowSpacingM: _rowSpacingM > 0 ? _rowSpacingM : null,
            plantSpacingM: _plantSpacingM > 0 ? _plantSpacingM : null,
          );
          serverPlotId = plotResult['id']?.toString();
        } catch (_) {
          serverPlotId = null;
        }
        // Store in ApiService so further calls use it
        await ApiService.saveFarmerId(farmerId);
        await ApiService.saveFarmLocation(
          village: _village.text.trim(),
          district: _district.text.trim(),
          state: _state.text.trim(),
        );
      }

      final completeData = {
        'name': effectiveLocation != null
            ? '${_cropType.isNotEmpty ? _cropType : "Main"} — $effectiveLocation'
            : '${_cropType.isNotEmpty ? _cropType : "Main"} Plot',
        'cropType': _cropType, 'cropVariety': _cropVariety,
        'plantationDate': dateStr, 'irrigationType': _irrigation,
        'polygon': polygon,
        'firstName': _first.text.trim(), 'lastName': _last.text.trim(),
        'farmer_id': farmerId,
        'area': areaLabel,
        'location': effectiveLocation,
        'rowSpacingM': _rowSpacingM,
        'plantSpacingM': _plantSpacingM,
        'plot_id': serverPlotId ??
            response['plot_id']?.toString() ??
            response['field_id']?.toString(),
      };

      // ✅ MIXPANEL: Track user registration
      if (farmerId != null) {
        try {
          await MixpanelEvents.trackUserSignup(
            userId: farmerId.toString(),
            email: _email.text.trim(),
            phoneNumber: _phone.text.trim(),
            farmerType: 'Farmer',
            region: '${_district.text.trim()}, ${_state.text.trim()}',
          );

          await MixpanelService().updateUserProperties({
            'First Name': _first.text.trim(),
            'Last Name': _last.text.trim(),
            'Username': _user.text.trim(),
            'Village': _village.text.trim(),
            'Taluka': _taluka.text.trim(),
            'District': _district.text.trim(),
            'State': _state.text.trim(),
            'Crop Type': _cropType,
            'Crop Variety': _cropVariety,
            'Irrigation Type': _irrigation,
            'Soil Type': _soilType,
            'Has Profile Photo': _profilePhoto.s3Key != null && _profilePhoto.s3Key!.isNotEmpty,
            'Profile Complete': true,
            'Profile Completion %': 100,
          });

          if (serverPlotId != null) {
            final plotNameStr = effectiveLocation != null
                ? '${_cropType.isNotEmpty ? _cropType : "Main"} — $effectiveLocation'
                : '${_cropType.isNotEmpty ? _cropType : "Main"} Plot';

            await MixpanelEvents.trackPlotAddition(
              plotId: serverPlotId,
              plotName: plotNameStr,
              cropType: _cropType.isNotEmpty ? _cropType : 'Not specified',
              areaInHectares: areaMetrics?.hectares ?? 0.0,
              soilType: _soilType,
            );
          }
        } catch (e) {
          // Don't block registration if analytics fails
          debugPrint('Mixpanel tracking error: $e');
        }
      }

      // ── Step 3: Proceed directly to dashboard — skip face enroll at registration
      // User can register face later from Profile Settings.
      setState(() { _loading = false; _showMap = false; });
      widget.onComplete(completeData);
    } catch (e) {
      setState(() { _loading = false; _error = ApiService.friendlyError(e); _showMap = false; });
    }
  }

  Future<void> _pickDate() async {
    final d = await showDatePicker(context: context,
      initialDate: _plantDate, firstDate: DateTime(2020), lastDate: DateTime(2030),
      builder: (ctx, child) => Theme(
        data: Theme.of(ctx).copyWith(colorScheme: const ColorScheme.light(primary: AppColors.primary)),
        child: child!));
    if (d != null) setState(() => _plantDate = d);
  }

  @override
  Widget build(BuildContext context) {
    // ── Face enroll step — shown after successful registration ─────────────
    if (_showFaceEnroll && _pendingCompleteData != null) {
      return Scaffold(
        backgroundColor: const Color(0xFF080F09),
        body: SafeArea(
          child: Column(children: [
            // Header with skip
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 18, 16, 0),
              child: Row(children: [
                Expanded(
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text(AppStrings.of(context).registerYourFace, style: const TextStyle(
                        color: Colors.white, fontSize: 20, fontWeight: FontWeight.w900)),
                    const SizedBox(height: 3),
                    Text(AppStrings.of(context).oneTapLogin,
                        style: const TextStyle(color: Colors.white54, fontSize: 14)),
                  ]),
                ),
                TextButton(
                  onPressed: () {
                    // Skip face enroll → proceed to dashboard
                    widget.onComplete(_pendingCompleteData);
                  },
                  child: Text(AppStrings.of(context).skip,
                      style: const TextStyle(color: Colors.white38, fontSize: 15,
                          fontWeight: FontWeight.w600)),
                ),
              ]),
            ),
            // Optional badge
            const SizedBox(height: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 5),
              decoration: BoxDecoration(
                color: Colors.amber.withOpacity(0.15),
                borderRadius: BorderRadius.circular(20),
                border: Border.all(color: Colors.amber.withOpacity(0.4)),
              ),
              child: Row(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.info_outline, color: Colors.amber, size: 14),
                const SizedBox(width: 6),
                Text(AppStrings.of(context).optionalFaceLater,
                    style: const TextStyle(color: Colors.amber, fontSize: 13,
                        fontWeight: FontWeight.w700)),
              ]),
            ),
            const SizedBox(height: 4),
            // Face enroll screen — uses POST /api/farmers/face/enroll/
            Expanded(
              child: FaceAuthScreen(
                mode: FaceAuthMode.enroll,
                onSuccess: () {
                  // Face enrolled → proceed to dashboard
                  widget.onComplete(_pendingCompleteData);
                },
                onSkip: () {
                  // Skipped → proceed to dashboard
                  widget.onComplete(_pendingCompleteData);
                },
              ),
            ),
          ]),
        ),
      );
    }

    if (_showMap) {
      // The map screen itself has no concept of "submitting" — without
      // this overlay, the farmer draws their plot, taps done, and then
      // sees nothing at all for however long registerFarmer() + addPlot()
      // take (now up to ~105s combined on a slow/cold backend). A long
      // silent wait like that reads as a frozen app even when the request
      // is genuinely still in flight and will succeed.
      return Stack(children: [
        MapPlotScreen(
          title: 'Draw Your First Plot',
          district: _selectedDistrict,
          subdistrict: _selectedSubdistrict,
          village: _selectedVillage,
          onComplete: _loading ? (_, __) {} : _onMapDone,
          onBack: () => setState(() => _showMap = false),
        ),
        if (_loading) const CropORegisteringOverlay(),
      ]);
    }

    final s = _s;
    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(child: Stack(children: [

        Padding(
          padding: const EdgeInsets.fromLTRB(28, 0, 28, 0),
          child: Form(key: _key, child: ListView(children: [
            const SizedBox(height: 72),

            Text(s.registration,
              style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w900, color: AppColors.textDark, letterSpacing: -0.5)),
            const SizedBox(height: 4),
            Text(s.createFarmerAccount,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.textLight, letterSpacing: 2)),
            const SizedBox(height: 28),

            if (_error != null) ...[
              Container(margin: const EdgeInsets.only(bottom: 16), padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: Colors.red.shade50, borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.red.shade200)),
                child: Text(_error!, style: TextStyle(color: Colors.red.shade700, fontSize: 14))),
            ],

            // ─── Photo (optional) ────────────────────────────────────────
            Text(s.profilePhoto, style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900,
                color: AppColors.textLight, letterSpacing: 1.5)),
            const SizedBox(height: 8),
            Row(children: [
              PhotoPickerField(
                value: _profilePhoto,
                onChanged: (p) => setState(() => _profilePhoto = p),
                purpose: 'farmer_profile',
                shape: PhotoFieldShape.circle,
                width: 84, height: 84,
                placeholderIcon: Icons.person_outline_rounded,
                placeholderLabel: s.addPhoto,
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Text(s.profilePhotoHint,
                    style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600, height: 1.35)),
              ),
            ]),
            const SizedBox(height: 28),

            const SectionDivider(),
            const SizedBox(height: 16),

            // ─── Personal Info ─────────────────────────────────────────
            Row(children: [
              Expanded(child: LabeledField(label: s.firstName, controller: _first, validator: req)),
              const SizedBox(width: 14),
              Expanded(child: LabeledField(label: s.lastName, controller: _last, validator: req)),
            ]),
            const SizedBox(height: 20),
            LabeledField(label: s.username, controller: _user, validator: req),
            const SizedBox(height: 20),
            LabeledField(label: s.email, controller: _email,
              keyboardType: TextInputType.emailAddress,
              validator: (v) => v!.isEmpty ? s.required : !v.contains('@') ? s.invalidEmail : null),
            const SizedBox(height: 20),
            LabeledField(label: s.password, controller: _pass, obscure: true,
              validator: (v) => v!.length < 6 ? s.minPassword : null),
            const SizedBox(height: 20),
            LabeledField(label: s.confirmPassword, controller: _passConfirm, obscure: true,
              validator: (v) => v!.isEmpty ? s.confirmPasswordRequired : null),
            const SizedBox(height: 20),
            LabeledField(label: s.phone, controller: _phone,
              hint: s.phoneHint, keyboardType: TextInputType.phone, validator: req),
            const SizedBox(height: 20),

            // ─── Location ────────────────────────────────────────────────
            // Location — cascading District / Subdistrict / Village
            _adminDropdown(
              label: s.district,
              value: _selectedDistrict,
              items: _districtOptions,
              loading: _loadingDistricts,
              enabled: true,
              hint: 'Select district',
              onChanged: _onDistrictChanged,
            ),
            const SizedBox(height: 16),
            _adminDropdown(
              label: s.taluka,
              value: _selectedSubdistrict,
              items: _subdistrictOptions,
              loading: _loadingSubdistricts,
              enabled: _selectedDistrict != null,
              hint: _selectedDistrict == null
                  ? 'Select district first'
                  : 'Select subdistrict',
              onChanged: _onSubdistrictChanged,
            ),
            const SizedBox(height: 16),
            _adminDropdown(
              label: s.village,
              value: _selectedVillage,
              items: _villageOptions,
              loading: _loadingVillages,
              enabled: _selectedSubdistrict != null,
              hint: _selectedSubdistrict == null
                  ? 'Select subdistrict first'
                  : 'Select village',
              onChanged: _onVillageChanged,
            ),
            const SizedBox(height: 16),
            LabeledField(
              label: s.state,
              controller: _state,
              validator: req,
            ),
            if (_locationLoadError != null) ...[
              const SizedBox(height: 8),
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Text(
                  _locationLoadError!,
                  style: const TextStyle(
                    color: Color(0xFFC62828),
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
            const SizedBox(height: 28),

            const SectionDivider(),
            const SizedBox(height: 16),

            // ─── Crop Details ─────────────────────────────────────────────
            Text(s.cropDetails,
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: AppColors.textDark)),
            const SizedBox(height: 4),
            Text(s.primaryFieldInfo,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.textLight, letterSpacing: 2)),
            const SizedBox(height: 20),

            AutocompleteSearchField(
              label: s.cropType, hint: s.cropTypeHint,
              suggestions: commonCrops,
              onSelected: (v) => setState(() { _cropType = v; _cropVariety = ''; }),
              initial: _cropType,
            ),
            const SizedBox(height: 20),

            AutocompleteSearchField(
              label: s.cropVariety, hint: s.cropVarietyHint,
              suggestions: (_cropType.isNotEmpty && commonVarieties.containsKey(_cropType))
                  ? commonVarieties[_cropType]!
                  : commonVarieties.values.expand((v) => v).toSet().toList(),
              onSelected: (v) => setState(() => _cropVariety = v),
              initial: _cropVariety,
            ),
            const SizedBox(height: 20),

            // Plantation Date picker
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(padding: const EdgeInsets.only(left: 8, bottom: 8),
                child: Text(s.plantationDate.toUpperCase(),
                  style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900, color: AppColors.textLight, letterSpacing: 1.5))),
              GestureDetector(
                onTap: _pickDate,
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 24, vertical: 16),
                  decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: AppColors.borderLight, width: 2)),
                  child: Row(children: [
                    const Icon(Icons.calendar_today, size: 18, color: AppColors.textLight),
                    const SizedBox(width: 12),
                    Text(DateFormat('dd-MM-yyyy').format(_plantDate),
                      style: const TextStyle(fontWeight: FontWeight.w700, color: AppColors.textDark)),
                  ])),
              ),
            ]),
            const SizedBox(height: 20),

            IrrigationSelector(options: irrigationTypes, selected: _irrigation,
              onSelect: (v) => setState(() => _irrigation = v)),
            const SizedBox(height: 20),

            // ─── Soil Type ────────────────────────────────────────
            Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Padding(
                padding: const EdgeInsets.only(left: 8, bottom: 8),
                child: Text(s.soilType,
                    style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w900,
                        color: AppColors.textLight, letterSpacing: 1.5)),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(24),
                    border: Border.all(color: AppColors.borderLight, width: 2)),
                child: DropdownButtonHideUnderline(
                  child: DropdownButton<String>(
                    value: _soilType,
                    isExpanded: true,
                    icon: const Icon(Icons.expand_more, color: AppColors.textLight),
                    style: const TextStyle(fontWeight: FontWeight.w700,
                        color: AppColors.textDark, fontSize: 15),
                    items: _soilPresets.keys.map((soil) => DropdownMenuItem(
                      value: soil, child: TX(soil),
                    )).toList(),
                    onChanged: (v) => setState(() => _soilType = v ?? _soilType),
                  ),
                ),
              ),
              const SizedBox(height: 5),
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Builder(builder: (ctx) {
                  final soil = _soilPresets[_soilType]!;
                  return Text(
                      s.sandSiltClay(soil['sand']!, soil['silt']!, soil['clay']!),
                      style: TextStyle(fontSize: 13, color: Colors.grey.shade500,
                          fontWeight: FontWeight.w600));
                }),
              ),
            ]),
            const SizedBox(height: 28),

            // ─── Crop Spacing (row / plant gap) ─────────────────
            CropSpacingSection(
              rowSpacingM: _rowSpacingM,
              plantSpacingM: _plantSpacingM,
              cropType: _cropType,
              onChanged: (row, plant) => setState(() {
                _rowSpacingM = row;
                _plantSpacingM = plant;
              }),
            ),
            const SizedBox(height: 32),

            PrimaryButton(
              label: s.register,
              loading: _loading,
              icon: Icons.arrow_forward,
              onTap: () {
                if (_key.currentState!.validate()) {
                  if (_pass.text != _passConfirm.text) {
                    setState(() => _error = s.passwordsDoNotMatch);
                    return;
                  }
                  if (_selectedDistrict == null ||
                      _selectedSubdistrict == null ||
                      _selectedVillage == null) {
                    setState(() => _error =
                        'Please select district, subdistrict, and village');
                    return;
                  }
                  final spacingErr = _validateSpacingBeforeContinue();
                  if (spacingErr != null) {
                    setState(() => _error = spacingErr);
                    return;
                  }
                  setState(() { _error = null; _showMap = true; });
                }
              },
            ),
            const SizedBox(height: 40),
          ])),
        ),

        // Back button rendered ON TOP of the ListView so it receives taps
        Positioned(top: 8, left: 16, child: BackCircleButton(onTap: widget.onBack)),

        // Language picker — top right
        Positioned(
          top: 8,
          right: 16,
          child: Material(
            color: Colors.white,
            elevation: 1.5,
            borderRadius: BorderRadius.circular(24),
            child: PopupMenuButton<String>(
              tooltip: s.language,
              onSelected: _setRegLanguage,
              offset: const Offset(0, 44),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              itemBuilder: (_) => RegistrationStrings.supported.entries
                  .map((e) => PopupMenuItem<String>(
                        value: e.key,
                        child: Row(children: [
                          SizedBox(
                            width: 22,
                            child: e.key == _regLang
                                ? const Icon(Icons.check, size: 18, color: AppColors.primary)
                                : null,
                          ),
                          const SizedBox(width: 6),
                          Text(e.value,
                              style: TextStyle(
                                fontWeight: e.key == _regLang
                                    ? FontWeight.w800
                                    : FontWeight.w600,
                                color: AppColors.textDark,
                              )),
                        ]),
                      ))
                  .toList(),
              child: Padding(
                padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                child: Row(mainAxisSize: MainAxisSize.min, children: [
                  const Icon(Icons.language, size: 18, color: AppColors.primary),
                  const SizedBox(width: 6),
                  Text(
                    RegistrationStrings.supported[_regLang] ?? 'English',
                    style: const TextStyle(
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                      color: AppColors.textDark,
                    ),
                  ),
                  const SizedBox(width: 2),
                  const Icon(Icons.expand_more, size: 18, color: AppColors.textLight),
                ]),
              ),
            ),
          ),
        ),
      ])),
    );
  }
}
