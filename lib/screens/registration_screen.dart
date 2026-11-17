import 'package:flutter/material.dart';
import '../constants/app_strings.dart';
import 'package:intl/intl.dart';
import 'package:latlong2/latlong.dart';
import '../constants/app_constants.dart';
import '../constants/crop_data.dart';
import '../services/api_service.dart';
import '../widgets/common_widgets.dart';
import '../widgets/cropo_registering_overlay.dart';
import '../widgets/photo_picker_field.dart';
import 'map_plot_screen.dart';
import 'face_auth_screen.dart';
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
  static const Map<String, Map<String, int>> _soilPresets = {
    'Clay':       {'sand': 23, 'silt': 31, 'clay': 46},
    'Sandy Loam': {'sand': 47, 'silt': 22, 'clay': 31},
    'Clay Loam':  {'sand': 29, 'silt': 34, 'clay': 37},
    'Loam':       {'sand': 51, 'silt': 29, 'clay': 20},
  };

  // Face enroll state — shown after registration succeeds
  final bool _showFaceEnroll  = false;
  Map<String, dynamic>? _pendingCompleteData; // held until face step done/skipped

  @override
  void dispose() {
    for (final c in [_first,_last,_user,_email,_pass,_passConfirm,_phone,_village,_taluka,_district,_state]) {
      c.dispose();
    }
    super.dispose();
  }

  String? req(String? v) => (v == null || v.isEmpty) ? 'Required' : null;

  Future<void> _onMapDone(List<LatLng> polygon, String? locationLabel) async {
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

        final plotResult = await ApiService.addPlot(
          farmerId: farmerId,
          name: plotName,
          center: [avgLat, avgLng],
          polygon: polygonCoords,
        );
        serverPlotId = plotResult['id']?.toString();
        // Store in ApiService so further calls use it
        await ApiService.saveFarmerId(farmerId);
        await ApiService.saveFarmLocation(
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
            farmerType: 'Farmer', // You can make this dynamic if you add farmer type field
            region: '${_district.text.trim()}, ${_state.text.trim()}',
          );

          // Also track user properties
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

          // Track the first plot creation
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
          onComplete: _loading ? (_, __) {} : _onMapDone,
          onBack: () => setState(() => _showMap = false),
        ),
        if (_loading) const CropORegisteringOverlay(),
      ]);
    }

    return Scaffold(
      backgroundColor: AppColors.background,
      body: SafeArea(child: Stack(children: [

        Padding(
          padding: const EdgeInsets.fromLTRB(28, 0, 28, 0),
          child: Form(key: _key, child: ListView(children: [
            const SizedBox(height: 72),

            Text(AppStrings.of(context).registration,
              style: const TextStyle(fontSize: 32, fontWeight: FontWeight.w900, color: AppColors.textDark, letterSpacing: -0.5)),
            const SizedBox(height: 4),
            Text(AppStrings.of(context).createFarmerAccount,
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: AppColors.textLight, letterSpacing: 2)),
            const SizedBox(height: 28),

            if (_error != null) ...[
              Container(margin: const EdgeInsets.only(bottom: 16), padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(color: Colors.red.shade50, borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: Colors.red.shade200)),
                child: TX(_error!, style: TextStyle(color: Colors.red.shade700, fontSize: 14))),
            ],

            // ─── Photo (optional) ────────────────────────────────────────
            const TX('PROFILE PHOTO', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900,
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
                placeholderLabel: 'Add',
              ),
              const SizedBox(width: 16),
              Expanded(
                child: TX('A clear photo of your face — shown on your profile and to '
                    'warehouses you book with. Optional, add it later if you skip now.',
                    style: TextStyle(fontSize: 12.5, color: Colors.grey.shade600, height: 1.35)),
              ),
            ]),
            const SizedBox(height: 28),

            const SectionDivider(),
            const SizedBox(height: 16),

            // ─── Personal Info ─────────────────────────────────────────
            Row(children: [
              Expanded(child: LabeledField(label: tr('First Name'), controller: _first, validator: req)),
              const SizedBox(width: 14),
              Expanded(child: LabeledField(label: tr('Last Name'), controller: _last, validator: req)),
            ]),
            const SizedBox(height: 20),
            LabeledField(label: tr('Username'), controller: _user, validator: req),
            const SizedBox(height: 20),
            LabeledField(label: tr('Email Address'), controller: _email,
              keyboardType: TextInputType.emailAddress,
              validator: (v) => v!.isEmpty ? 'Required' : !v.contains('@') ? 'Invalid email' : null),
            const SizedBox(height: 20),
            LabeledField(label: tr('Password'), controller: _pass, obscure: true,
              validator: (v) => v!.length < 6 ? 'Min 6 characters' : null),
            const SizedBox(height: 20),
            LabeledField(label: tr('Confirm Password'), controller: _passConfirm, obscure: true,
              validator: (v) => v!.isEmpty ? 'Please confirm your password' : null),
            const SizedBox(height: 20),
            LabeledField(label: tr('Phone Number'), controller: _phone,
              hint: '+91XXXXXXXXXX', keyboardType: TextInputType.phone, validator: req),
            const SizedBox(height: 20),

            // ─── Location ────────────────────────────────────────────────
            Row(children: [
              Expanded(child: LabeledField(label: tr('Village'), controller: _village, validator: req)),
              const SizedBox(width: 14),
              Expanded(child: LabeledField(label: tr('Taluka'), controller: _taluka, validator: req)),
            ]),
            const SizedBox(height: 20),
            Row(children: [
              Expanded(child: LabeledField(label: tr('District'), controller: _district, validator: req)),
              const SizedBox(width: 14),
              Expanded(child: LabeledField(label: tr('State'), controller: _state, validator: req)),
            ]),
            const SizedBox(height: 28),

            const SectionDivider(),
            const SizedBox(height: 16),

            // ─── Crop Details ─────────────────────────────────────────────
            Text(AppStrings.of(context).cropDetails,
              style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: AppColors.textDark)),
            const SizedBox(height: 4),
            Text(AppStrings.of(context).primaryFieldInfo,
              style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: AppColors.textLight, letterSpacing: 2)),
            const SizedBox(height: 20),

            AutocompleteSearchField(
              label: tr('Crop Type'), hint: tr('Type to search crops...'),
              suggestions: commonCrops,
              onSelected: (v) => setState(() { _cropType = v; _cropVariety = ''; }),
              initial: _cropType,
            ),
            const SizedBox(height: 20),

            AutocompleteSearchField(
              label: tr('Crop Variety'), hint: tr('Type to search variety...'),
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
                child: Text(AppStrings.of(context).plantationDate,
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
                    TX(DateFormat('dd-MM-yyyy').format(_plantDate),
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
              const Padding(
                padding: EdgeInsets.only(left: 8, bottom: 8),
                child: TX('SOIL TYPE',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w900,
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
                  final s = _soilPresets[_soilType]!;
                  return Text('${tr('Sand ')}${s['sand']}${tr('%  ·  Silt ')}${s['silt']}${tr('%  ·  Clay ')}${s['clay']}%',
                      style: TextStyle(fontSize: 13, color: Colors.grey.shade500,
                          fontWeight: FontWeight.w600));
                }),
              ),
            ]),
            const SizedBox(height: 32),

            PrimaryButton(
              label: tr('Register'),
              loading: _loading,
              icon: Icons.arrow_forward,
              onTap: () {
                if (_key.currentState!.validate()) {
                  if (_pass.text != _passConfirm.text) {
                    setState(() => _error = 'Passwords do not match.');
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
      ])),
    );
  }
}
