import 'dart:async';
import 'dart:convert';
import 'dart:developer' as dev;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import '../constants/app_strings.dart';
import 'package:http/http.dart' as http;
import '../config/app_env.dart';
import '../services/api_service.dart';
import '../services/crop_journey_service.dart';
import '../services/diary_service.dart';
import '../utils/vehicle_helpers.dart';
import '../utils/mixpanel_events.dart';
import '../widgets/photo_picker_field.dart';
import '../widgets/crop_batch_dropdown.dart';
import 'chat_thread_screen.dart';
import 'manage_warehouse_screen.dart';
import '../services/chat_service.dart';

import '../widgets/tx.dart';
import '../utils/mixpanel_events.dart';
enum WMView { roleChoice, register, login, dashboard }

class WarehouseManagerScreen extends StatefulWidget {
  final VoidCallback onBack;
  final WMView startView;
  final Map<String,dynamic>? profile; // pre-supplied when launched after login sheet
  const WarehouseManagerScreen({super.key, required this.onBack,
      this.startView = WMView.roleChoice, this.profile});
  @override
  State<WarehouseManagerScreen> createState() => _WarehouseManagerScreenState();
}

class _WarehouseManagerScreenState extends State<WarehouseManagerScreen> {
  late WMView _view;
  Map<String,dynamic>? _profile;

  @override
  void initState() {
    super.initState();
    MixpanelEvents.trackScreenViewed(screenName: 'Warehouse Manager');
    _view    = widget.startView;
    _profile = widget.profile; // pre-set profile from bottom-sheet login
    MixpanelEvents.trackScreenViewed(screenName: 'Warehouse Manager');
  }

  @override
  Widget build(BuildContext context) => switch (_view) {
    WMView.roleChoice => _RoleChoiceView(
        onRegister: () => setState(() => _view = WMView.register),
        onLogin:    () => setState(() => _view = WMView.login),
        onBack:     widget.onBack),
    WMView.register   => _WMRegisterView(
        onBack: () => setState(() => _view = WMView.roleChoice),
        onSuccess: (p) => setState(() { _profile = p; _view = WMView.dashboard; })),
    WMView.login      => _WMLoginView(
        onBack: () => setState(() => _view = WMView.roleChoice),
        onSuccess: (p) => setState(() { _profile = p; _view = WMView.dashboard; })),
    WMView.dashboard  => _WMDashboard(
        profile: _profile ?? {},
        onLogout: () async { await WarehouseManagerService.logout();
            setState(() { _profile = null; _view = WMView.roleChoice; }); }),
  };
}

// ── Role choice ───────────────────────────────────────────────────────────
class _RoleChoiceView extends StatelessWidget {
  final VoidCallback onRegister, onLogin, onBack;
  const _RoleChoiceView({required this.onRegister, required this.onLogin, required this.onBack});

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFFFFF0F3),
    body: SafeArea(child: Padding(
      padding: const EdgeInsets.all(24),
      child: Column(children: [
        Align(alignment: Alignment.centerLeft,
          child: GestureDetector(onTap: onBack,
            child: Container(padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(shape: BoxShape.circle, color: Colors.white,
                  boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.08), blurRadius: 8)]),
              child: const Icon(Icons.arrow_back_rounded, size: 20)))),
        const Spacer(),
        Container(padding: const EdgeInsets.all(24),
          decoration: BoxDecoration(
            gradient: const LinearGradient(colors: [Color(0xFFE31C5F), Color(0xFFFF385C)]),
            borderRadius: BorderRadius.circular(28),
            boxShadow: [BoxShadow(color: const Color(0xFFFF385C).withOpacity(0.3),
                blurRadius: 20, offset: const Offset(0,8))]),
          child: const Icon(Icons.warehouse_rounded, size: 54, color: Colors.white)),
        const SizedBox(height: 24),
        Text(AppStrings.of(context).warehouseManager, style: const TextStyle(
            fontSize: 26, fontWeight: FontWeight.w900, color: Color(0xFF1A1A2E))),
        const SizedBox(height: 8),
        Text(AppStrings.of(context).storeManageCrops,
            textAlign: TextAlign.center,
            style: const TextStyle(fontSize: 14, color: Color(0xFF7E8A9A), height: 1.5)),
        const Spacer(),
        SizedBox(width: double.infinity,
          child: ElevatedButton(onPressed: onRegister,
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFFF385C),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 18),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
            child: Text(AppStrings.of(context).registerWarehouse,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)))),
        const SizedBox(height: 12),
        SizedBox(width: double.infinity,
          child: OutlinedButton(onPressed: onLogin,
            style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFFFF385C),
                side: const BorderSide(color: Color(0xFFFF385C), width: 2),
                padding: const EdgeInsets.symmetric(vertical: 18),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
            child: Text(AppStrings.of(context).loginToDashboard,
                style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)))),
        const SizedBox(height: 24),
      ]),
    )),
  );
}

// ── Registration ──────────────────────────────────────────────────────────
class _WMRegisterView extends StatefulWidget {
  final VoidCallback onBack;
  final ValueChanged<Map<String,dynamic>> onSuccess;
  const _WMRegisterView({required this.onBack, required this.onSuccess});
  @override
  State<_WMRegisterView> createState() => _WMRegisterViewState();
}

class _WMRegisterViewState extends State<_WMRegisterView> {
  final _formKey   = GlobalKey<FormState>();
  final _userCtrl  = TextEditingController();
  final _nameCtrl  = TextEditingController();
  final _capCtrl   = TextEditingController();
  final _locCtrl   = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passCtrl  = TextEditingController();
  final _licCtrl   = TextEditingController();
  final _gstCtrl   = TextEditingController();
  String _storageType = 'normal';
  bool _loading = false, _obscure = true;
  String? _error;

  // ── License/Certification document upload ──
  String?  _docFileName;       // local picked file name (for display)
  String?  _docS3Key;          // s3_key returned by /upload/ (sent on register)
  bool     _uploading = false;
  String?  _uploadError;

  // ── Cover photo + profile photo — TODO(backend): once the real photo
  // upload endpoint/field names are provided, pass these through in
  // _register() below the same way _docS3Key is passed today.
  PickedPhoto _coverPhoto = const PickedPhoto();
  PickedPhoto _profilePhoto = const PickedPhoto();

  @override
  void dispose() {
    for (final c in [_userCtrl,_nameCtrl,_capCtrl,_locCtrl,_phoneCtrl,
                     _emailCtrl,_passCtrl,_licCtrl,_gstCtrl]) {
      c.dispose();
    }
    super.dispose();
  }

  // ── Pick + upload a PDF/JPG document to /api/farmers/upload/ ──
  Future<void> _pickAndUploadDoc() async {
    try {
      final result = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf', 'jpg', 'jpeg', 'png'],
        withData: true, // ensures bytes are available on all platforms
      );
      if (result == null || result.files.isEmpty) return;
      final picked = result.files.first;
      final bytes = picked.bytes;
      if (bytes == null) {
        setState(() => _uploadError = 'Could not read the selected file.');
        return;
      }
      final name = picked.name;
      final ext = (picked.extension ?? '').toLowerCase();
      final contentType = ext == 'pdf'
          ? 'application/pdf'
          : (ext == 'png' ? 'image/png' : 'image/jpeg');

      setState(() { _uploading = true; _uploadError = null; _docFileName = name; });
      final res = await WarehouseManagerService.uploadDocument(
        bytes: bytes, fileName: name, contentType: contentType);
      final ok = res['success'] as bool? ?? false;
      if (!mounted) return;
      if (ok && res['s3_key'] is String) {
        setState(() { _docS3Key = res['s3_key'] as String; _uploading = false; });
      } else {
        setState(() {
          _uploading = false;
          _uploadError = res['message']?.toString() ?? 'Upload failed';
          _docFileName = null;
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _uploading = false;
        _uploadError = ApiService.friendlyError(e);
        _docFileName = null;
      });
    }
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;

    // Ask whether the warehouse also has vehicles.
    final hasVehicles = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18)),
        title: const TX('Transport / Vehicles',
            style: TextStyle(fontWeight: FontWeight.w800)),
        content: const TX(
            'Do you also have vehicles for transport?\n\n'
            'Choose "Yes" to add vehicle details, or "No" to register the '
            'warehouse only.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const TX('No, warehouse only',
                style: TextStyle(color: Color(0xFFFF385C),
                    fontWeight: FontWeight.w700)),
          ),
          ElevatedButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
                backgroundColor: const Color(0xFFFF385C),
                foregroundColor: Colors.white),
            child: const TX('Yes, add vehicles'),
          ),
        ],
      ),
    );
    if (hasVehicles == null) return; // dismissed

    List<Map<String,String>> vehicles = const [];
    if (hasVehicles == true) {
      final entered = await showModalBottomSheet<List<Map<String,String>>>(
        context: context,
        isScrollControlled: true,
        backgroundColor: Colors.transparent,
        builder: (_) => const _VehicleEntrySheet(),
      );
      // If the user backed out of the vehicle sheet, abort registration.
      if (entered == null) return;
      vehicles = entered;
    }

    await _register(vehicles);
  }

  Future<void> _register(List<Map<String,String>> vehicles) async {
    setState(() { _loading = true; _error = null; });
    try {
      final res = await WarehouseManagerService.register(
        username: _userCtrl.text.trim(),
        warehouseName: _nameCtrl.text.trim(),
        phone: _phoneCtrl.text.trim(),
        email: _emailCtrl.text.trim(),
        password: _passCtrl.text,
        location: _locCtrl.text.trim(),
        storageType: _storageType,
        licenseNumber: _licCtrl.text.trim(),
        gstNumber: _gstCtrl.text.trim(),
        licenseDocumentKey: _docS3Key ?? '',
        warehouseProfilePicture: _profilePhoto.s3Key ?? '',
        warehousePicture: _coverPhoto.s3Key ?? '',
        vehicles: vehicles,
        capacityTons: double.tryParse(_capCtrl.text) ?? 0,
      );
      if (!mounted) return;
      final ok = res['success'] as bool? ?? false;
      if (!ok) {
        final msg = res['message'];
        setState(() { _loading = false;
          _error = msg is Map ? msg.values.join(', ') : msg?.toString() ?? 'Registration failed'; });
      } else {
        setState(() => _loading = false);
        widget.onSuccess(res['data'] as Map<String,dynamic>? ?? res);
      }
    } catch (e) {
      if (!mounted) return;
      setState(() { _loading = false;
        _error = ApiService.friendlyError(e); });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFFFFF0F3),
    appBar: AppBar(backgroundColor: const Color(0xFFFF385C), foregroundColor: Colors.white,
        title: Text(AppStrings.of(context).registerWarehouse, style: const TextStyle(fontWeight: FontWeight.w800)),
        leading: IconButton(icon: const Icon(Icons.arrow_back_rounded), onPressed: widget.onBack),
        elevation: 0),
    body: Center(child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 680),
      child: Form(key: _formKey,
      child: ListView(padding: const EdgeInsets.all(20), children: [
        _sec('🔐 Account Credentials'),
        _f(_userCtrl, 'Username *', Icons.account_circle_rounded,
            hint: tr('e.g. pune_warehouse_01'),
            validator: (v) => v!.isEmpty ? 'Required' : null),
        _f(_passCtrl, 'Password *', Icons.lock_rounded,
            obscure: _obscure,
            suffix: IconButton(
                icon: Icon(_obscure ? Icons.visibility_off : Icons.visibility,
                    size: 18, color: Colors.grey),
                onPressed: () => setState(() => _obscure = !_obscure)),
            validator: (v) => (v?.length ?? 0) < 6 ? 'Min 6 characters' : null),
        _sec('🏭 Warehouse Details'),
        _f(_nameCtrl, 'Warehouse Name *', Icons.warehouse_rounded,
            validator: (v) => v!.isEmpty ? 'Required' : null),
        _f(_capCtrl, 'Capacity (tons)', Icons.scale_rounded,
            keyboard: TextInputType.number, hint: tr('e.g. 500.00')),
        _sec('📷 Photos'),
        Row(children: [
          Expanded(flex: 3, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Padding(padding: EdgeInsets.only(bottom: 6),
                child: TX('Cover photo', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.grey))),
            PhotoPickerField(
              value: _coverPhoto,
              onChanged: (p) => setState(() => _coverPhoto = p),
              purpose: 'warehouse_cover',
              height: 120,
              placeholderIcon: Icons.warehouse_rounded,
              placeholderLabel: 'Add cover photo',
            ),
          ])),
          const SizedBox(width: 14),
          Expanded(flex: 2, child: Column(crossAxisAlignment: CrossAxisAlignment.center, children: [
            const Padding(padding: EdgeInsets.only(bottom: 6),
                child: TX('Your photo', style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700, color: Colors.grey))),
            PhotoPickerField(
              value: _profilePhoto,
              onChanged: (p) => setState(() => _profilePhoto = p),
              purpose: 'warehouse_profile',
              shape: PhotoFieldShape.circle,
              width: 90, height: 90,
              placeholderIcon: Icons.person_rounded,
              placeholderLabel: '',
            ),
          ])),
        ]),
        _sec('📋 Storage Type'),
        _storagePicker(),
        _sec('📍 Location'),
        _PlacesLocationField(controller: _locCtrl, accentColor: const Color(0xFFFF385C)),
        _sec('📞 Contact'),
        _f(_phoneCtrl, 'Phone Number *', Icons.phone_rounded,
            keyboard: TextInputType.phone,
            validator: (v) => (v?.length ?? 0) < 10 ? 'Invalid phone' : null),
        _f(_emailCtrl, 'Email Address', Icons.email_rounded,
            keyboard: TextInputType.emailAddress),
        _sec('📄 License & Certification'),
        _f(_licCtrl, 'License / Registration Number *', Icons.badge_rounded,
            validator: (v) => v!.isEmpty ? 'Required' : null),
        _f(_gstCtrl, 'GST Number', Icons.receipt_long_rounded,
            hint: tr('e.g. 27AAAAA0000A1Z5')),
        _uploadField(),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Container(padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: Colors.red.shade50,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.red.shade200)),
            child: TX(_error!, style: TextStyle(color: Colors.red.shade700))),
        ],
        const SizedBox(height: 24),
        SizedBox(width: double.infinity,
          child: ElevatedButton(
            onPressed: _loading ? null : _submit,
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFFF385C),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 18),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
            child: _loading
                ? const CircularProgressIndicator(color: Colors.white, strokeWidth: 2)
                : Text(AppStrings.of(context).registerWarehouse,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)))),
        const SizedBox(height: 40),
      ])))),
  );

  Widget _storagePicker() => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: Row(children: [
      for (final rec in [('normal','Normal Storage','📦'),('cold','Cold Storage','❄️')])
        Expanded(child: GestureDetector(
          onTap: () => setState(() => _storageType = rec.$1),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 200),
            margin: EdgeInsets.only(right: rec.$1 == 'normal' ? 8 : 0),
            padding: const EdgeInsets.symmetric(vertical: 16, horizontal: 10),
            decoration: BoxDecoration(
              color: _storageType == rec.$1
                  ? const Color(0xFFFF385C).withOpacity(0.12) : Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                  color: _storageType == rec.$1
                      ? const Color(0xFFFF385C) : Colors.grey.shade200, width: 2)),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TX(rec.$3, style: const TextStyle(fontSize: 28)),
              const SizedBox(height: 6),
              TX(rec.$2, style: TextStyle(fontSize: 14, fontWeight: FontWeight.w700,
                  color: _storageType == rec.$1
                      ? const Color(0xFFFF385C) : Colors.grey.shade600)),
            ])))),
    ]),
  );

  // ── Upload License / Certification document ──
  Widget _uploadField() {
    final hasDoc = _docS3Key != null;
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        InkWell(
          onTap: _uploading ? null : _pickAndUploadDoc,
          borderRadius: BorderRadius.circular(12),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 16),
            decoration: BoxDecoration(
              color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                  color: hasDoc
                      ? const Color(0xFFFF385C)
                      : Colors.grey.shade300,
                  width: hasDoc ? 1.6 : 1),
            ),
            child: Row(children: [
              Icon(
                _uploading
                    ? Icons.hourglass_top_rounded
                    : hasDoc
                        ? Icons.check_circle_rounded
                        : Icons.upload_file_rounded,
                size: 20,
                color: const Color(0xFFFF385C)),
              const SizedBox(width: 12),
              Expanded(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start, children: [
                TX(
                  hasDoc
                      ? 'Document uploaded'
                      : _uploading
                          ? 'Uploading…'
                          : 'Upload License / Certification',
                  style: const TextStyle(fontSize: 15,
                      fontWeight: FontWeight.w700, color: Color(0xFFC81E4A))),
                const SizedBox(height: 2),
                TX(
                  _docFileName ?? 'PDF or image (JPG / PNG)',
                  maxLines: 1, overflow: TextOverflow.ellipsis,
                  style: TextStyle(fontSize: 14, color: Colors.grey.shade600)),
              ])),
              if (_uploading)
                const SizedBox(width: 18, height: 18,
                    child: CircularProgressIndicator(
                        strokeWidth: 2, color: Color(0xFFFF385C)))
              else if (hasDoc)
                TextButton(
                  onPressed: _pickAndUploadDoc,
                  child: const TX('Change',
                      style: TextStyle(color: Color(0xFFFF385C),
                          fontWeight: FontWeight.w700, fontSize: 14)))
              else
                const Icon(Icons.chevron_right_rounded, color: Colors.grey),
            ]),
          ),
        ),
        if (_uploadError != null) ...[
          const SizedBox(height: 6),
          TX(_uploadError!,
              style: TextStyle(color: Colors.red.shade700, fontSize: 14)),
        ],
      ]),
    );
  }

  Widget _sec(String t) => Padding(padding: const EdgeInsets.symmetric(vertical: 12),
    child: TX(t, style: const TextStyle(fontSize: 15,
        fontWeight: FontWeight.w900, color: Color(0xFFC81E4A))));

  Widget _f(TextEditingController ctrl, String label, IconData icon,
      {TextInputType? keyboard, bool obscure = false, Widget? suffix,
        String? Function(String?)? validator, int maxLines = 1, String? hint}) =>
    Padding(padding: const EdgeInsets.only(bottom: 12),
      child: TextFormField(controller: ctrl, keyboardType: keyboard,
        obscureText: obscure, maxLines: maxLines, validator: validator,
        decoration: InputDecoration(labelText: label, hintText: hint,
          prefixIcon: Icon(icon, size: 18, color: const Color(0xFFFF385C)),
          suffixIcon: suffix, filled: true, fillColor: Colors.white,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: Colors.grey.shade200)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: Colors.grey.shade200)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: Color(0xFFFF385C), width: 2)),
          labelStyle: const TextStyle(fontSize: 14),
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14))));
}

// ── Vehicle entry bottom sheet ──────────────────────────────────────────────
// Collects one or more vehicles (number + category) and returns them as
// List<Map<String,String>> matching the register payload's "vehicles" field.
class _VehicleRow {
  final TextEditingController numberCtrl = TextEditingController();
  String category = 'truck';
  // TODO(backend): wire these through _done() -> vehicles map once the real
  // photo upload endpoint/field names are provided, the same way
  // vehicle_number/vehicle_category are passed today.
  PickedPhoto vehiclePhoto = const PickedPhoto();
  PickedPhoto driverPhoto = const PickedPhoto();
  void dispose() => numberCtrl.dispose();
}

class _VehicleEntrySheet extends StatefulWidget {
  const _VehicleEntrySheet();
  @override
  State<_VehicleEntrySheet> createState() => _VehicleEntrySheetState();
}

class _VehicleEntrySheetState extends State<_VehicleEntrySheet> {
  static const _accent = Color(0xFFFF385C);
  static const _categories = <(String, String)>[
    ('truck', 'Truck'),
    ('tempo', 'Tempo'),
    ('pickup', 'Pickup'),
    ('tractor_trailer', 'Tractor Trailer'),
  ];

  final List<_VehicleRow> _rows = [_VehicleRow()];
  String? _error;

  @override
  void dispose() {
    for (final r in _rows) {
      r.dispose();
    }
    super.dispose();
  }

  void _addRow() => setState(() => _rows.add(_VehicleRow()));

  void _removeRow(int i) => setState(() {
    _rows[i].dispose();
    _rows.removeAt(i);
    if (_rows.isEmpty) _rows.add(_VehicleRow());
  });

  void _done() {
    final vehicles = <Map<String,String>>[];
    for (final r in _rows) {
      final num = r.numberCtrl.text.trim();
      if (num.isEmpty) {
        setState(() => _error = 'Please enter every vehicle number, or remove empty rows.');
        return;
      }
      vehicles.add({
        'vehicle_number': num,
        'vehicle_category': r.category,
        if (r.vehiclePhoto.s3Key != null && r.vehiclePhoto.s3Key!.isNotEmpty)
          'vehicle_picture': r.vehiclePhoto.s3Key!,
        if (r.driverPhoto.s3Key != null && r.driverPhoto.s3Key!.isNotEmpty)
          'vehicle_profile_picture': r.driverPhoto.s3Key!,
      });
    }
    Navigator.pop(context, vehicles);
  }

  @override
  Widget build(BuildContext context) {
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFFFFF0F3),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24)),
      ),
      padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + bottomInset),
      child: SafeArea(
        top: false,
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Center(child: Container(
            margin: const EdgeInsets.only(bottom: 14),
            width: 40, height: 4,
            decoration: BoxDecoration(
              color: Colors.grey.shade400,
              borderRadius: BorderRadius.circular(2)))),
          Row(children: [
            const Icon(Icons.local_shipping_rounded, color: _accent),
            const SizedBox(width: 8),
            const Expanded(child: TX('Vehicle Details',
                style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900,
                    color: Color(0xFFC81E4A)))),
            IconButton(
              icon: const Icon(Icons.close_rounded),
              onPressed: () => Navigator.pop(context)),
          ]),
          const SizedBox(height: 4),
          Flexible(child: ListView.builder(
            shrinkWrap: true,
            itemCount: _rows.length,
            itemBuilder: (_, i) => _vehicleCard(i),
          )),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerLeft,
            child: TextButton.icon(
              onPressed: _addRow,
              icon: const Icon(Icons.add_circle_outline_rounded, color: _accent),
              label: const TX('Add another vehicle',
                  style: TextStyle(color: _accent, fontWeight: FontWeight.w700)),
            ),
          ),
          if (_error != null) ...[
            Align(alignment: Alignment.centerLeft,
              child: TX(_error!,
                  style: TextStyle(color: Colors.red.shade700, fontSize: 14))),
            const SizedBox(height: 8),
          ],
          SizedBox(width: double.infinity,
            child: ElevatedButton(
              onPressed: _done,
              style: ElevatedButton.styleFrom(
                  backgroundColor: _accent, foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(14))),
              child: const TX('Save vehicles & register',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)))),
        ]),
      ),
    );
  }

  Widget _vehicleCard(int i) {
    final row = _rows[i];
    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: Colors.grey.shade200),
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Text('${tr('Vehicle ')}${i + 1}',
              style: const TextStyle(fontWeight: FontWeight.w800,
                  color: Color(0xFFC81E4A))),
          const Spacer(),
          if (_rows.length > 1)
            InkWell(
              onTap: () => _removeRow(i),
              child: Icon(Icons.delete_outline_rounded,
                  size: 20, color: Colors.red.shade400)),
        ]),
        const SizedBox(height: 10),
        TextField(
          controller: row.numberCtrl,
          textCapitalization: TextCapitalization.characters,
          decoration: InputDecoration(
            labelText: tr('Vehicle Number *'),
            hintText: tr('e.g. MH-12-AA-1111'),
            prefixIcon: const Icon(Icons.confirmation_number_rounded,
                size: 18, color: _accent),
            filled: true, fillColor: const Color(0xFFFFF5F7),
            border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: Colors.grey.shade200)),
            enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: Colors.grey.shade200)),
            focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: _accent, width: 2)),
            labelStyle: const TextStyle(fontSize: 14),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          ),
        ),
        const SizedBox(height: 10),
        DropdownButtonFormField<String>(
          value: row.category,
          isExpanded: true,
          decoration: InputDecoration(
            labelText: tr('Vehicle Category'),
            prefixIcon: const Icon(Icons.category_rounded,
                size: 18, color: _accent),
            filled: true, fillColor: const Color(0xFFFFF5F7),
            border: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: Colors.grey.shade200)),
            enabledBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: BorderSide(color: Colors.grey.shade200)),
            focusedBorder: OutlineInputBorder(
                borderRadius: BorderRadius.circular(12),
                borderSide: const BorderSide(color: _accent, width: 2)),
            labelStyle: const TextStyle(fontSize: 14),
            contentPadding:
                const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          ),
          items: _categories
              .map((c) => DropdownMenuItem(value: c.$1, child: TX(c.$2)))
              .toList(),
          onChanged: (v) => setState(() => row.category = v ?? 'truck'),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(flex: 3, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Padding(padding: EdgeInsets.only(bottom: 6),
                child: TX('Vehicle photo', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.grey))),
            PhotoPickerField(
              value: row.vehiclePhoto,
              onChanged: (p) => setState(() => row.vehiclePhoto = p),
              purpose: 'vehicle_photo',
              height: 90,
              placeholderIcon: Icons.local_shipping_rounded,
              placeholderLabel: 'Add photo',
            ),
          ])),
          const SizedBox(width: 12),
          Expanded(flex: 2, child: Column(crossAxisAlignment: CrossAxisAlignment.center, children: [
            const Padding(padding: EdgeInsets.only(bottom: 6),
                child: TX('Driver photo', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.grey))),
            PhotoPickerField(
              value: row.driverPhoto,
              onChanged: (p) => setState(() => row.driverPhoto = p),
              purpose: 'driver_photo',
              shape: PhotoFieldShape.circle,
              width: 70, height: 70,
              placeholderIcon: Icons.person_rounded,
              placeholderLabel: '',
            ),
          ])),
        ]),
      ]),
    );
  }
}

// ── Login ─────────────────────────────────────────────────────────────────
class _WMLoginView extends StatefulWidget {
  final VoidCallback onBack;
  final ValueChanged<Map<String,dynamic>> onSuccess;
  const _WMLoginView({required this.onBack, required this.onSuccess});
  @override
  State<_WMLoginView> createState() => _WMLoginViewState();
}

class _WMLoginViewState extends State<_WMLoginView> {
  final _phoneCtrl = TextEditingController();
  final _passCtrl  = TextEditingController();
  bool _loading = false, _obscure = true;
  String? _error;

  Future<void> _login() async {
    if (_phoneCtrl.text.isEmpty || _passCtrl.text.isEmpty) {
      setState(() => _error = 'Enter phone number and password'); return;
    }
    setState(() { _loading = true; _error = null; });
    try {
      final res = await WarehouseManagerService.login(
          phoneNumber: _phoneCtrl.text.trim(), password: _passCtrl.text);
      if (!mounted) return;
      final ok = res['success'] as bool? ?? false;
      if (!ok) {
        setState(() { _loading = false;
          _error = res['message']?.toString() ?? 'Login failed'; });
      } else {
        setState(() => _loading = false);
        widget.onSuccess(res['data'] as Map<String,dynamic>? ?? res);
      }
    } catch (e) {
      setState(() { _loading = false;
        _error = ApiService.friendlyError(e); });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFFFFF0F3),
    appBar: AppBar(backgroundColor: const Color(0xFFFF385C), foregroundColor: Colors.white,
        title: Text(AppStrings.of(context).warehouseLogin, style: const TextStyle(fontWeight: FontWeight.w800)),
        leading: IconButton(icon: const Icon(Icons.arrow_back_rounded), onPressed: widget.onBack),
        elevation: 0),
    body: ListView(padding: const EdgeInsets.all(24), children: [
        const SizedBox(height: 20),
        TextField(controller: _phoneCtrl, keyboardType: TextInputType.phone,
            decoration: _deco('Phone Number', Icons.phone_rounded)),
        const SizedBox(height: 14),
        TextField(controller: _passCtrl, obscureText: _obscure,
            decoration: _deco('Password', Icons.lock_rounded,
                suffix: IconButton(
                    icon: Icon(_obscure ? Icons.visibility_off : Icons.visibility,
                        size: 18, color: Colors.grey),
                    onPressed: () => setState(() => _obscure = !_obscure)))),
        if (_error != null) ...[
          const SizedBox(height: 12),
          TX(_error!, style: TextStyle(color: Colors.red.shade600, fontSize: 14)),
        ],
        const SizedBox(height: 24),
        SizedBox(width: double.infinity,
          child: ElevatedButton(
            onPressed: _loading ? null : _login,
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFFF385C),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 18),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
            child: _loading
                ? const CircularProgressIndicator(color: Colors.white, strokeWidth: 2)
                : Text(AppStrings.of(context).loginBtn, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)))),
      ]),
  );

  InputDecoration _deco(String l, IconData i, {Widget? suffix}) => InputDecoration(
    labelText: l, prefixIcon: Icon(i, size: 18, color: const Color(0xFFFF385C)),
    suffixIcon: suffix, filled: true, fillColor: Colors.white,
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: Colors.grey.shade200)),
    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFFF385C), width: 2)));
}

// ═══════════════════════════════════════════════════════════════════════════
//  WAREHOUSE DASHBOARD — Farmer list from GET /api/farmers/summary/
// ═══════════════════════════════════════════════════════════════════════════
class _WMDashboard extends StatefulWidget {
  final Map<String,dynamic> profile;
  final VoidCallback onLogout;
  const _WMDashboard({required this.profile, required this.onLogout});
  @override
  State<_WMDashboard> createState() => _WMDashboardState();
}

class _WMDashboardState extends State<_WMDashboard> {
  static const _purple      = Color(0xFFFF385C);
  static const _purpleDark  = Color(0xFFE31C5F);
  static const _purpleLight = Color(0xFFFF385C);
  static const _purpleTint  = Color(0xFFFFF5F7);

  List<Map<String,dynamic>> _farmers = [];
  bool _loading = true;
  String _search = '';
  String? _error;
  int _tabIndex = 0;
  final _allBookingsKey = GlobalKey<_WMAllBookingsPanelState>();

  // ── Pending vehicle booking badge ──────────────────────────────────
  int _pendingBookingCount = 0;
  Timer? _notifPollTimer;

  // ── Transport (own vehicles) — tab shown only if vehicles were registered ──
  bool _hasTransport = false;
  List<Map<String,dynamic>> _vehicles = [];
  String? _transportWarehouseName;
  Map<String,dynamic> _transportInfo = {};

  @override
  void initState() {
    super.initState();
    _load();
    _loadTransport();
    _loadPendingBookings();
    // Keeps the bell badge live while this screen stays open — otherwise a
    // new request/quote/cancellation would only show up on next re-entry.
    _notifPollTimer = Timer.periodic(const Duration(seconds: 45), (_) => _loadPendingBookings());
  }

  @override
  void dispose() {
    _notifPollTimer?.cancel();
    super.dispose();
  }

  /// Bell badge count — real unread notifications from the backend feed
  /// (covers both rack/warehouse AND vehicle bookings: requests, quotes,
  /// accept/reject/cancel — not just a manual "pending vehicle" count,
  /// which was silently ignoring every warehouse-side event).
  ///
  /// Unread count is driven by a LOCAL "last seen" timestamp rather than
  /// the backend's own is_read flag — that flag's reliability can't be
  /// verified from here, and depending on it meant the badge could get
  /// stuck showing a stale count. The local timestamp is fully within our
  /// control, so the badge always clears correctly when the bell is tapped.
  static const _kWmNotifLastSeenAt = 'wm_notif_last_seen_at_v1';

  Future<DateTime?> _wmLastSeenAt() async {
    final prefs = await SharedPreferences.getInstance();
    final raw = prefs.getString(_kWmNotifLastSeenAt);
    return raw == null ? null : DateTime.tryParse(raw);
  }

  Future<void> _loadPendingBookings() async {
    try {
      final notifs = await WarehouseManagerService.getNotifications();
      final lastSeen = await _wmLastSeenAt();
      int unread;
      if (lastSeen == null) {
        // Never opened the bell before in this app — fall back to the
        // backend's is_read flag for this first check only.
        unread = notifs.where((n) => n['is_read'] != true).length;
      } else {
        unread = notifs.where((n) {
          final createdAt = DateTime.tryParse(n['created_at']?.toString() ?? '');
          return createdAt != null && createdAt.isAfter(lastSeen);
        }).length;
      }
      if (mounted) setState(() => _pendingBookingCount = unread);
    } catch (_) {
      // Silent — bell badge stays at 0 if fetch fails
    }
  }

  /// Called when the bell is tapped. Immediately and reliably zeroes the
  /// badge (local timestamp write, no network round-trip needed), and
  /// best-effort informs the backend too in case anything else depends
  /// on its is_read flag.
  Future<void> _markPendingNotificationsRead() async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_kWmNotifLastSeenAt, DateTime.now().toIso8601String());

    try {
      final notifs = await WarehouseManagerService.getNotifications();
      for (final n in notifs.where((n) => n['is_read'] != true)) {
        final rawId = n['id'];
        final id = rawId is int ? rawId : int.tryParse(rawId?.toString() ?? '');
        if (id == null) continue;
        if (n['_source'] == 'rack') {
          WarehouseManagerService.markRackNotificationRead(id); // best-effort
        } else {
          WarehouseManagerService.markVehicleNotificationRead(id); // best-effort
        }
      }
    } catch (_) {}
  }

  Future<void> _loadTransport() async {
    try {
      final data = await WarehouseManagerService.getTransportInfo();
      final has = data['has_transport_information'] == true;
      final info = data['transport_info'];
      final rawVehicles = (info is Map) ? info['vehicles'] : null;
      final vehicles = (rawVehicles is List)
          ? rawVehicles.map((e) => Map<String,dynamic>.from(e as Map)).toList()
          : <Map<String,dynamic>>[];
      if (mounted) {
        setState(() {
        _hasTransport = has && vehicles.isNotEmpty;
        _vehicles = vehicles;
        _transportInfo = (info is Map)
            ? Map<String,dynamic>.from(info) : <String,dynamic>{};
        _transportWarehouseName =
            (info is Map) ? info['name']?.toString() : null;
      });
      }
    } catch (_) {
      // If transport-info fails, simply don't show the tab.
      if (mounted) setState(() => _hasTransport = false);
    }
  }

  /// Tab labels in display order. Transport is inserted only when available.
  List<String> get _tabs => [
    'Farmers',
    'Racks',
    if (_hasTransport) 'Transport',
    'Bookings',
    'Manage Warehouse',
  ];

  /// Index of the Bookings tab (varies with optional Transport tab).
  int get _bookingsIndex => _hasTransport ? 3 : 2;

  void _selectTab(int index) {
    setState(() => _tabIndex = index);
    if (index == _bookingsIndex) _allBookingsKey.currentState?.load();
  }

  void _onRacksCreated() {}

  Widget _tabButton(int index, String label) {
    final active = _tabIndex == index;
    return SizedBox(
      width: 126,
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => _selectTab(index),
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 10, horizontal: 5),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: active ? _purple : Colors.transparent,
                  width: 3,
                ),
              ),
            ),
            child: TX(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
                fontWeight: FontWeight.w800,
                color: active ? _purple : Colors.black45,
              ),
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      // 1) GET /api/farmers/warehouse/farmers/ — farmers who have booked
      //    this warehouse (the backend builds it from rack + vehicle
      //    bookings). A failure here is a real failure and is shown as
      //    itself.
      final booked = await WarehouseManagerService.getWarehouseFarmers();

      // 2) GET /api/farmers/all-farmer/ — the general farmer directory, now
      //    called WITH the warehouse token (it used to be called with no
      //    Authorization header at all, so it could only ever answer 401,
      //    and that 401 was then reported instead of the real error). It
      //    never throws: if the server doesn't allow a warehouse login to
      //    read it, this is empty and the booking-based list is used as is.
      final directory = await WarehouseManagerService.getFarmerDirectory();

      int? idOf(Map<String, dynamic> f) {
        final v = f['id'] ?? f['farmer_id'];
        return v is int ? v : int.tryParse(v?.toString() ?? '');
      }

      // Farmers with bookings first (newest activity first, as the server
      // sorts them), enriched with directory details (crops, village,
      // phone) when available; then everyone else from the directory.
      final merged = <Map<String, dynamic>>[];
      final seen = <int>{};
      final dirById = <int, Map<String, dynamic>>{
        for (final d in directory)
          if (idOf(d) != null) idOf(d)!: d,
      };
      for (final b in booked) {
        final m = <String, dynamic>{...b};
        final id = idOf(b);
        if (id != null) {
          m['id'] = id;
          seen.add(id);
          dirById[id]?.forEach((k, v) => m.putIfAbsent(k, () => v));
        }
        merged.add(m);
      }
      for (final d in directory) {
        final id = idOf(d);
        if (id == null || !seen.contains(id)) merged.add(<String, dynamic>{...d});
      }

      if (mounted) setState(() { _farmers = merged; _loading = false; });
      dev.log('👨‍🌾 Farmers tab loaded: ${booked.length} with bookings, '
          '${directory.length} in directory → ${merged.length} shown');
    } catch (e) {
      if (mounted) {
        setState(() {
        _error = ApiService.friendlyError(e); _loading = false; });
      }
    }
  }

  String _farmerFilter = 'all'; // 'all' | 'pending'

  List<Map<String,dynamic>> get _filtered {
    Iterable<Map<String,dynamic>> list = _farmers;
    if (_farmerFilter == 'pending') {
      list = list.where((f) => f['last_booking_status']?.toString() == 'pending');
    }
    if (_search.isNotEmpty) {
      final q = _search.toLowerCase();
      list = list.where((f) {
        final name  = '${f["full_name"] ?? ""} ${f["first_name"] ?? ""} ${f["last_name"] ?? ""} ${f["farmer_name"] ?? ""}'.toLowerCase();
        final loc   = '${f["village"] ?? ""} ${f["taluka"] ?? ""} ${f["district"] ?? ""}'.toLowerCase();
        final crops = (f['crops'] as List?)
            ?.map((c) => (c['crop_type_name'] ?? '').toString()).join(' ').toLowerCase() ?? '';
        return name.contains(q) || loc.contains(q) || crops.contains(q);
      });
    }
    return list.toList();
  }

  int get _pendingFarmerCount =>
      _farmers.where((f) => f['last_booking_status']?.toString() == 'pending').length;

  @override
  Widget build(BuildContext context) {
    final filtered = _filtered;
    return Scaffold(
      backgroundColor: const Color(0xFFF7F7F8),
      appBar: AppBar(
        toolbarHeight: 0,
        elevation: 0,
        backgroundColor: Colors.white,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(136),
          child: Container(
            decoration: const BoxDecoration(
              color: Colors.white,
              border: Border(bottom: BorderSide(color: Color(0xFFF0F0F0))),
            ),
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
            child: Column(children: [
              Row(children: [
                GestureDetector(
                  onTap: () => showModalBottomSheet(
                    context: context,
                    isScrollControlled: true,
                    backgroundColor: Colors.transparent,
                    builder: (_) => _WMEditProfileSheet(profile: widget.profile),
                  ),
                  child: Stack(clipBehavior: Clip.none, children: [
                    Container(
                      width: 42,
                      height: 42,
                      decoration: BoxDecoration(
                        color: _purple.withOpacity(0.10),
                        borderRadius: BorderRadius.circular(13),
                      ),
                      child: const Center(
                          child: TX('🏭', style: TextStyle(fontSize: 20))),
                    ),
                    Positioned(
                      right: -3, bottom: -3,
                      child: Container(
                        width: 17, height: 17,
                        decoration: BoxDecoration(color: _purple, shape: BoxShape.circle,
                            border: Border.all(color: Colors.white, width: 1.5)),
                        child: const Icon(Icons.edit_rounded, size: 9, color: Colors.white),
                      ),
                    ),
                  ]),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      TX(widget.profile['warehouse_name']?.toString() ?? 'Warehouse Portal',
                          style: const TextStyle(
                              fontSize: 16,
                              fontWeight: FontWeight.w900,
                              color: Color(0xFF1A1A2E)),
                          overflow: TextOverflow.ellipsis),
                      TX(
                        widget.profile['location']?.toString() ?? 'Warehouse Manager',
                        style: const TextStyle(fontSize: 12.5, color: Colors.black45),
                        overflow: TextOverflow.ellipsis,
                      ),
                    ],
                  ),
                ),
                if (MediaQuery.sizeOf(context).width >= 560) Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(color: _purple, borderRadius: BorderRadius.circular(20)),
                  child: const TX('WAREHOUSE', style: TextStyle(
                      fontSize: 10, fontWeight: FontWeight.w900, color: Colors.white, letterSpacing: 0.4)),
                ),
                const SizedBox(width: 8),
                IconButton(
                  onPressed: _loading ? null : _load,
                  icon: _loading
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: _purple))
                      : const Icon(Icons.refresh_rounded,
                          color: _purple, size: 19),
                  style: IconButton.styleFrom(
                    backgroundColor: const Color(0xFFFFF0F3),
                    minimumSize: const Size(36, 36),
                  ),
                ),
                const SizedBox(width: 4),
                // ── Bell icon — shows unread notification count (rack + vehicle) ──
                Stack(clipBehavior: Clip.none, children: [
                  IconButton(
                    onPressed: () async {
                      await _markPendingNotificationsRead();
                      if (mounted) setState(() => _pendingBookingCount = 0);
                      await showModalBottomSheet(
                        context: context,
                        isScrollControlled: true,
                        backgroundColor: Colors.transparent,
                        builder: (_) => const _VehicleBookingsSheet());
                      // Refresh badge after sheet closes — picks up any
                      // notification that arrived while it was open.
                      _loadPendingBookings();
                    },
                    icon: const Icon(Icons.notifications_rounded,
                        color: _purple, size: 20),
                    style: IconButton.styleFrom(
                      backgroundColor: const Color(0xFFFFF0F3),
                      minimumSize: const Size(36, 36),
                    ),
                  ),
                  if (_pendingBookingCount > 0)
                    Positioned(
                      right: 2, top: 2,
                      child: Container(
                        width: 16, height: 16,
                        decoration: const BoxDecoration(
                          color: Color(0xFFE53935), shape: BoxShape.circle),
                        child: Center(child: TX(
                          _pendingBookingCount > 9 ? '9+' : '$_pendingBookingCount',
                          style: const TextStyle(fontSize: 10,
                              fontWeight: FontWeight.w900, color: Colors.white))),
                      ),
                    ),
                ]),
                const SizedBox(width: 4),
                IconButton(
                  onPressed: widget.onLogout,
                  icon: const Icon(Icons.logout_rounded,
                      color: _purple, size: 19),
                  style: IconButton.styleFrom(
                    backgroundColor: const Color(0xFFFFF0F3),
                    minimumSize: const Size(36, 36),
                  ),
                ),
              ]),
              const SizedBox(height: 10),
              SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(children: [
                  for (int i = 0; i < _tabs.length; i++) ...[
                    if (i > 0) const SizedBox(width: 8),
                    _tabButton(i, _tabs[i]),
                  ],
                ]),
              ),
              const SizedBox(height: 4),
            ]),
          ),
        ),
      ),
      body: IndexedStack(
          index: _tabIndex,
          children: [
            Column(children: [
              Container(height: 40, margin: const EdgeInsets.fromLTRB(16, 10, 16, 0),
                decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(20),
                    boxShadow: [BoxShadow(
                        color: Colors.black.withOpacity(0.06), blurRadius: 8)]),
                child: TextField(
                  onChanged: (v) => setState(() => _search = v),
                  style: const TextStyle(fontSize: 14),
                  decoration: InputDecoration(
                      hintText: tr('Search farmers…'),
                      hintStyle: TextStyle(color: Colors.grey.shade400, fontSize: 14),
                      prefixIcon: Icon(Icons.search_rounded,
                          color: Colors.grey.shade400, size: 18),
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(vertical: 10)))),
              Container(
                color: Colors.white,
                padding: const EdgeInsets.fromLTRB(16, 10, 16, 4),
                child: Row(children: [
                  _farmerFilterChip('all', 'All Farmers (${_farmers.length})'),
                  const SizedBox(width: 8),
                  if (_pendingFarmerCount > 0)
                    _farmerFilterChip('pending', 'Pending ($_pendingFarmerCount)'),
                ]),
              ),
              Container(color: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Row(children: [
                  const Icon(Icons.people_rounded, size: 16, color: _purple),
                  const SizedBox(width: 6),
                  Text('${filtered.length}${tr(' farmer')}${filtered.length == 1 ? "" : "s"}',
                      style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700,
                          color: _purple)),
                ])),
              Expanded(child: _loading
                ? const Center(child: CircularProgressIndicator(color: _purple))
                : _error != null
                  ? _errorState()
                  : filtered.isEmpty
                    ? _emptyState()
                    : RefreshIndicator(
                        onRefresh: _load,
                        color: _purple,
                        child: ListView.separated(
                          padding: const EdgeInsets.all(14),
                          itemCount: filtered.length,
                          separatorBuilder: (_, __) => const SizedBox(height: 10),
                          itemBuilder: (_, i) => _farmerCard(filtered[i])))),
            ]),
            _WMRacksPanel(
              profile: widget.profile,
              onRacksCreated: _onRacksCreated,
            ),
            if (_hasTransport)
              _WMTransportPanel(
                warehouseName: _transportWarehouseName ??
                    widget.profile['warehouse_name']?.toString(),
                transportInfo: _transportInfo,
                vehicles: _vehicles,
                onUpdated: _loadTransport,
              ),
            _WMAllBookingsPanel(key: _allBookingsKey),
            const ManageWarehouseScreen(),
          ],
        ),
    );
  }

  Widget _farmerFilterChip(String value, String label) {
    final active = _farmerFilter == value;
    return GestureDetector(
      onTap: () => setState(() => _farmerFilter = value),
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
        decoration: BoxDecoration(
          color: active ? const Color(0xFF1E293B) : Colors.white,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: active ? const Color(0xFF1E293B) : const Color(0xFFE5E7EB)),
        ),
        child: Row(mainAxisSize: MainAxisSize.min, children: [
          Icon(value == 'all' ? Icons.tune_rounded : Icons.hourglass_top_rounded,
              size: 14, color: active ? Colors.white : Colors.black54),
          const SizedBox(width: 6),
          TX(label, style: TextStyle(fontSize: 12.5, fontWeight: FontWeight.w800,
              color: active ? Colors.white : Colors.black87)),
        ]),
      ),
    );
  }

  Widget _farmerCard(Map<String,dynamic> f) {
    // Support both old (/all-farmer/) and new (/warehouse/farmers/) response shapes
    final firstName  = f['first_name']?.toString() ?? '';
    final lastName   = f['last_name']?.toString() ?? '';
    final fullName   = f['full_name']?.toString()
        ?? f['farmer_name']?.toString()
        ?? '$firstName $lastName'.trim();
    final name       = fullName.isNotEmpty ? fullName : f['username']?.toString() ?? 'Unknown';
    final village    = f['village']?.toString() ?? '';
    final taluka     = f['taluka']?.toString() ?? '';
    final district   = f['district']?.toString() ?? '';
    final state      = f['state']?.toString() ?? '';
    final phone      = f['phone_number']?.toString();
    final totalBookings = f['total_bookings'];
    final plotCount  = totalBookings ?? f['plot_count'] ?? (f['plots'] as List?)?.length ?? 0;
    final badgeLabel = totalBookings != null
        ? '$totalBookings booking${totalBookings == 1 ? "" : "s"}'
        : '$plotCount plot${plotCount == 1 ? "" : "s"}';
    final lastStatus = f['last_booking_status']?.toString();
    // /warehouse/farmers/ returns the id as `farmer_id`; the general farmer
    // directory returns `id`. Reading only `id` hid the Send Invite button
    // for every farmer on the booking-based list.
    final rawFarmerId = f['id'] ?? f['farmer_id'];
    final farmerId = rawFarmerId is int ? rawFarmerId : int.tryParse(rawFarmerId?.toString() ?? '');
    final profilePhotoUrl = f['profile_picture_url']?.toString();
    final rawCrops   = (f['crops'] as List? ?? []).map((c) => Map<String,dynamic>.from(c as Map)).toList();
    final location   = [village, taluka, district, state]
        .where((s) => s.isNotEmpty).join(', ');

    // Group identical crop entries (same crop+variety+irrigation+dates) so a
    // farmer with several plots planted the same way shows one row with a
    // count, instead of the same details repeated once per plot.
    final grouped = <String, List<Map<String,dynamic>>>{};
    for (final c in rawCrops) {
      final key = [
        c['crop_type_name'], c['crop_variety_name'],
        c['irrigation_type_name'], c['plantation_date'], c['harvest_date'],
      ].join('|');
      grouped.putIfAbsent(key, () => []).add(c);
    }
    final uniqueCropNames = rawCrops
        .map((c) => c['crop_type_name']?.toString() ?? '')
        .where((s) => s.isNotEmpty)
        .toSet()
        .toList();

    return Container(
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(20),
        boxShadow: [BoxShadow(
            color: Colors.black.withOpacity(0.05), blurRadius: 10,
            offset: const Offset(0, 3))]),
      clipBehavior: Clip.antiAlias,
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // Photo header — real farmer profile photo (profile_picture_url,
        // confirmed by the Farmer Profile Photo API spec), falling back to
        // a neutral placeholder (not a fabricated stock photo) when a
        // farmer hasn't set one. No rating or "verified" badge — neither
        // is backed by real data.
        SizedBox(
          height: 190,
          child: Stack(fit: StackFit.expand, children: [
            PhotoDisplay(url: profilePhotoUrl, height: 190, placeholderIcon: Icons.person_rounded),
            Container(
              decoration: BoxDecoration(gradient: LinearGradient(
                begin: Alignment.topCenter, end: Alignment.bottomCenter,
                colors: [Colors.transparent, Colors.black.withOpacity(0.75)],
              )),
            ),
            Positioned(bottom: 12, left: 16, right: 16, child: Column(
              crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(crossAxisAlignment: CrossAxisAlignment.end, children: [
                  Expanded(child: TX(name, maxLines: 1, overflow: TextOverflow.ellipsis,
                      style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: Colors.white))),
                  TX(badgeLabel, style: const TextStyle(color: Colors.white70, fontSize: 12)),
                ]),
                if (location.isNotEmpty) ...[
                  const SizedBox(height: 2),
                  Row(children: [
                    const Icon(Icons.location_on_rounded, size: 13, color: _purple),
                    const SizedBox(width: 4),
                    Expanded(child: TX(location, maxLines: 1, overflow: TextOverflow.ellipsis,
                        style: const TextStyle(color: Colors.white70, fontSize: 12))),
                  ]),
                ],
              ],
            )),
          ]),
        ),
        Padding(
          padding: const EdgeInsets.all(14),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            // Last booking status — real data (from /warehouse/farmers/), honestly labeled
            if (lastStatus != null) ...[
              Container(
                width: double.infinity,
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                    color: lastStatus == 'accepted' ? Colors.green.withOpacity(0.08) :
                           lastStatus == 'pending' ? Colors.orange.withOpacity(0.08) :
                           Colors.grey.withOpacity(0.08),
                    borderRadius: BorderRadius.circular(10)),
                child: Row(children: [
                  Icon(lastStatus == 'accepted' ? Icons.check_circle_rounded :
                       lastStatus == 'pending' ? Icons.hourglass_top_rounded : Icons.info_rounded,
                      size: 14, color: lastStatus == 'accepted' ? Colors.green :
                          lastStatus == 'pending' ? Colors.orange : Colors.grey),
                  const SizedBox(width: 6),
                  Text('${tr('LATEST BOOKING: ')}${lastStatus.toUpperCase()}',
                      style: TextStyle(fontSize: 11.5, fontWeight: FontWeight.w800,
                          color: lastStatus == 'accepted' ? Colors.green :
                              lastStatus == 'pending' ? Colors.orange : Colors.grey)),
                ]),
              ),
              const SizedBox(height: 12),
            ],
            // Crop name chips — deduplicated, one per distinct crop
            if (uniqueCropNames.isNotEmpty) ...[
              const TX('CROPS HARVESTED', style: TextStyle(fontSize: 10,
                  fontWeight: FontWeight.w800, color: Colors.grey, letterSpacing: 0.6)),
              const SizedBox(height: 6),
              Wrap(spacing: 6, runSpacing: 6, children: [
                for (final cropName in uniqueCropNames)
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(
                        color: const Color(0xFFE8F5E9), borderRadius: BorderRadius.circular(20)),
                    child: TX('🌾 $cropName',
                        style: const TextStyle(fontSize: 11.5, fontWeight: FontWeight.w700, color: Color(0xFF2E7D32))),
                  ),
              ]),
              const SizedBox(height: 12),
              const Divider(height: 1, color: Color(0xFFF0F0F0)),
              const SizedBox(height: 10),
              for (final entry in grouped.values)
                _cropRow(entry.first, plotCountForThisCrop: entry.length),
              const SizedBox(height: 4),
            ],
            Row(children: [
              if (farmerId != null)
                Expanded(child: OutlinedButton.icon(
                  onPressed: () => showModalBottomSheet(
                    context: context, isScrollControlled: true,
                    backgroundColor: Colors.transparent,
                    builder: (_) => _SendInviteSheet(farmerId: farmerId, farmerName: name),
                  ),
                  style: OutlinedButton.styleFrom(
                      foregroundColor: _purple,
                      side: BorderSide(color: _purple.withOpacity(0.4)),
                      padding: const EdgeInsets.symmetric(vertical: 12),
                      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                  icon: const Icon(Icons.mail_outline_rounded, size: 16),
                  label: const TX('Send Invite', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
                )),
              if (farmerId != null) const SizedBox(width: 8),
              // View in Bookings — a real, working action. There's no backend
              // flow for a warehouse to proactively send a quotation to a
              // farmer who hasn't requested anything, so instead of a dead
              // "Send Quotation" button, this jumps to the real Bookings tab
              // where any of this farmer's actual pending requests can be quoted.
              Expanded(child: ElevatedButton.icon(
                onPressed: () => _selectTab(_bookingsIndex),
                style: ElevatedButton.styleFrom(
                    backgroundColor: _purple, foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 12),
                    elevation: 0,
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                icon: const Icon(Icons.send_rounded, size: 16),
                label: const TX('View in Bookings', style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12)),
              )),
            ]),
          ]),
        ),
      ]),
    );
  }

  Widget _cropRow(Map<String,dynamic> c, {int plotCountForThisCrop = 1}) {
    final cropName    = c['crop_type_name']?.toString()    ?? '--';
    final variety     = c['crop_variety_name']?.toString() ?? '';
    final planted     = c['plantation_date']?.toString()   ?? '';
    final harvested   = c['harvest_date']?.toString();
    final qtyTons     = c['quantity_tons']?.toString()     ?? '';
    final pricePerKg  = c['price_per_kg']?.toString()      ?? '';
    final irrigation  = c['irrigation_type_name']?.toString() ?? '';

    return Container(
      margin: const EdgeInsets.only(bottom: 8),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
          color: _purpleTint,
          borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const TX('🌾', style: TextStyle(fontSize: 16)),
          const SizedBox(width: 8),
          Expanded(child: TX(cropName, style: const TextStyle(
              fontSize: 14, fontWeight: FontWeight.w800,
              color: _purpleDark))),
          if (plotCountForThisCrop > 1) ...[
            Container(padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(color: _purpleDark.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(6)),
              child: Text('× $plotCountForThisCrop${tr(' plots')}', style: const TextStyle(fontSize: 11.5,
                  fontWeight: FontWeight.w800, color: _purpleDark))),
            const SizedBox(width: 6),
          ],
          if (variety.isNotEmpty)
            Container(padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(color: _purple.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(6)),
              child: TX(variety, style: const TextStyle(fontSize: 12,
                  fontWeight: FontWeight.w700, color: _purple))),
        ]),
        const SizedBox(height: 8),
        Wrap(spacing: 10, runSpacing: 6, children: [
          if (qtyTons.isNotEmpty)   _infoChip('⚖️', '$qtyTons tons'),
          if (pricePerKg.isNotEmpty)_infoChip('💰', '₹$pricePerKg/kg'),
          if (irrigation.isNotEmpty)_infoChip('💧', irrigation),
          if (planted.isNotEmpty)
            _infoChip('🌱', 'Planted: ${planted.length > 10 ? planted.substring(0,10) : planted}'),
          if (harvested != null && harvested.isNotEmpty)
            _infoChip('🌾', 'Harvest: ${harvested.length > 10 ? harvested.substring(0,10) : harvested}'),
        ]),
      ]));
  }

  Widget _infoChip(String emoji, String text) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
    decoration: BoxDecoration(color: Colors.white,
        borderRadius: BorderRadius.circular(8),
        border: Border.all(color: _purple.withOpacity(0.25))),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      TX(emoji, style: const TextStyle(fontSize: 13)),
      const SizedBox(width: 4),
      TX(text, style: const TextStyle(fontSize: 12,
          fontWeight: FontWeight.w700, color: _purple)),
    ]));

  Widget _errorState() => Center(child: Padding(
    padding: const EdgeInsets.all(32),
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      const TX('⚠️', style: TextStyle(fontSize: 48)),
      const SizedBox(height: 12),
      Text(AppStrings.of(context).couldNotLoadFarmers, style: const TextStyle(
          fontSize: 16, fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      TX(_error ?? '', textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 14, color: Colors.black45)),
      const SizedBox(height: 16),
      ElevatedButton.icon(onPressed: _load,
          icon: const Icon(Icons.refresh_rounded, size: 16),
          label: Text(AppStrings.of(context).retry),
          style: ElevatedButton.styleFrom(
              backgroundColor: _purple,
              foregroundColor: Colors.white)),
    ])));

  Widget _emptyState() => Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
    const TX('🧑‍🌾', style: TextStyle(fontSize: 52)),
    const SizedBox(height: 12),
    Text(AppStrings.of(context).noFarmersFound, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: Colors.black54)),
    const SizedBox(height: 6),
    Text(AppStrings.of(context).pullToRefresh, style: const TextStyle(fontSize: 14, color: Colors.black38)),
    const SizedBox(height: 10),
    Padding(padding: const EdgeInsets.symmetric(horizontal: 32),
      child: Text(tr('Farmers appear here once they send you a rack or vehicle request.'),
        textAlign: TextAlign.center,
        style: const TextStyle(fontSize: 13, color: Colors.black38))),
  ]));
}

// ── Add warehouse racks (POST /warehouse/racks/) ─────────────────────────
// ═══════════════════════════════════════════════════════════════════════
// EDIT PROFILE — lets a warehouse manager update their cover/profile
// photo after registration, via PATCH /api/farmers/warehouse/license-view/.
// Other profile fields (name, location, license, GST) are shown read-only
// for context — only the photo fields are confirmed supported by this
// endpoint per the API spec, so that's all this actually saves.
// ═══════════════════════════════════════════════════════════════════════
// ═══════════════════════════════════════════════════════════════════════
//  SEND INVITE — warehouse invites a specific farmer to a specific rack.
//  Racks are fetched fresh (not fabricated) via the same endpoint the
//  Racks tab itself uses, so only real, currently-listed racks show up.
// ═══════════════════════════════════════════════════════════════════════
class _SendInviteSheet extends StatefulWidget {
  final int farmerId;
  final String farmerName;
  const _SendInviteSheet({required this.farmerId, required this.farmerName});
  @override
  State<_SendInviteSheet> createState() => _SendInviteSheetState();
}

class _SendInviteSheetState extends State<_SendInviteSheet> {
  static const _accent = Color(0xFFFF385C);
  final _msgCtrl = TextEditingController(text: tr('We have space for your crop.'));
  List<Map<String,dynamic>> _racks = [];
  int? _selectedRackId;
  bool _loadingRacks = true;
  bool _sending = false;
  String? _error;
  String? _success;

  bool _checkingExisting = true;
  Map<String,dynamic>? _existingPendingInvite; // non-null blocks sending entirely

  @override
  void initState() {
    super.initState();
    _loadRacks();
    _checkExistingInvite();
  }

  // A warehouse can't send a second invite to the same farmer while an
  // earlier one is still awaiting their response — checked against the
  // warehouse's own real sent-invitations list, not assumed.
  Future<void> _checkExistingInvite() async {
    try {
      final pending = await WarehouseManagerService.getSentInvitations(status: 'pending');
      if (!mounted) return;
      final match = pending.where((inv) {
        final fid = inv['farmer_id'] as int? ?? int.tryParse(inv['farmer_id']?.toString() ?? '');
        return fid == widget.farmerId;
      }).toList();
      setState(() {
        _existingPendingInvite = match.isNotEmpty ? match.first : null;
        _checkingExisting = false;
      });
    } catch (_) {
      // If the check itself fails, don't block sending on an unknown —
      // just proceed as if there's no existing invite, same as any other
      // best-effort check elsewhere in this app.
      if (mounted) setState(() => _checkingExisting = false);
    }
  }

  Future<void> _loadRacks() async {
    setState(() { _loadingRacks = true; _error = null; });
    try {
      final racks = await WarehouseManagerService.getRacks();
      if (!mounted) return;
      setState(() {
        _racks = racks;
        _selectedRackId = racks.isNotEmpty ? (racks.first['id'] as int? ?? int.tryParse(racks.first['id']?.toString() ?? '')) : null;
        _loadingRacks = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() { _loadingRacks = false; _error = 'Couldn\'t load your racks — try again.'; });
    }
  }

  Future<void> _send() async {
    if (_existingPendingInvite != null) return; // guarded in the UI too, but belt-and-suspenders
    if (_selectedRackId == null) {
      setState(() => _error = 'Pick a rack to invite this farmer to.');
      return;
    }
    setState(() { _sending = true; _error = null; _success = null; });
    try {
      final res = await WarehouseManagerService.sendInvitation(
        farmerId: widget.farmerId,
        rackId: _selectedRackId!,
        message: _msgCtrl.text.trim().isEmpty ? 'We have space for your crop.' : _msgCtrl.text.trim(),
      );
      final ok = res['success'] as bool? ?? false;
      if (!mounted) return;
      if (ok) {
        setState(() { _sending = false; _success = res['message']?.toString() ?? 'Invitation sent.'; });
      } else {
        setState(() { _sending = false; _error = res['message']?.toString() ?? 'Couldn\'t send the invite — try again.'; });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() { _sending = false; _error = 'Couldn\'t reach the server — try again.'; });
    }
  }

  @override
  void dispose() {
    _msgCtrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.85),
      decoration: const BoxDecoration(
          color: Color(0xFFF7F7F8),
          borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 16, 20, MediaQuery.of(context).viewInsets.bottom + 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Center(child: Container(width: 40, height: 4,
              decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(4)))),
          const SizedBox(height: 16),
          const TX('Send Invite', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: Color(0xFF1A1A2E))),
          const SizedBox(height: 4),
          Text('${tr('to ')}${widget.farmerName}', style: const TextStyle(fontSize: 13, color: Colors.black45)),
          const SizedBox(height: 20),

          if (_checkingExisting)
            const Center(child: Padding(padding: EdgeInsets.all(20),
                child: CircularProgressIndicator(strokeWidth: 2)))
          else if (_existingPendingInvite != null)
            Container(
              padding: const EdgeInsets.all(16),
              decoration: BoxDecoration(
                color: Colors.orange.withOpacity(0.08),
                borderRadius: BorderRadius.circular(14),
                border: Border.all(color: Colors.orange.withOpacity(0.3)),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Icon(Icons.hourglass_top_rounded, size: 18, color: Colors.orange.shade700),
                  const SizedBox(width: 8),
                  const Expanded(child: TX('Already invited — waiting for their response',
                      style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: Color(0xFF1A1A2E)))),
                ]),
                const SizedBox(height: 8),
                Text(
                  tr('You invited ${widget.farmerName} to Rack ${_existingPendingInvite!['rack_code'] ?? ''}. '
                  'You can send another invite once they accept or decline this one.'),
                  style: const TextStyle(fontSize: 13, color: Colors.black54),
                ),
              ]),
            )
          else ...[

          const TX('RACK', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800,
              color: Colors.grey, letterSpacing: 0.8)),
          const SizedBox(height: 8),
          if (_loadingRacks)
            const Center(child: Padding(padding: EdgeInsets.all(12),
                child: CircularProgressIndicator(strokeWidth: 2)))
          else if (_racks.isEmpty)
            const TX('No racks listed yet — add one in the Racks tab first.',
                style: TextStyle(fontSize: 13, color: Colors.black45))
          else
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: const Color(0xFFE5E7EB))),
              child: DropdownButtonHideUnderline(child: DropdownButton<int>(
                value: _selectedRackId,
                isExpanded: true,
                items: _racks.map((r) {
                  final id = r['id'] as int? ?? int.tryParse(r['id']?.toString() ?? '') ?? 0;
                  final code = r['rack_code']?.toString() ?? r['code']?.toString() ?? 'Rack';
                  final cap = r['capacity']?.toString() ?? r['capacity_tons']?.toString();
                  return DropdownMenuItem(value: id,
                      child: Text('${tr('Rack ')}$code${cap != null ? " · $cap tons" : ""}'));
                }).toList(),
                onChanged: (v) => setState(() => _selectedRackId = v),
              )),
            ),
          const SizedBox(height: 16),

          const TX('MESSAGE', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800,
              color: Colors.grey, letterSpacing: 0.8)),
          const SizedBox(height: 8),
          TextField(
            controller: _msgCtrl,
            maxLines: 3,
            decoration: InputDecoration(
              filled: true, fillColor: Colors.white,
              contentPadding: const EdgeInsets.all(12),
              border: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
                  borderSide: const BorderSide(color: Color(0xFFE5E7EB))),
            ),
          ),

          const SizedBox(height: 20),
          if (_error != null)
            Padding(padding: const EdgeInsets.only(bottom: 12),
                child: TX(_error!, style: const TextStyle(color: Colors.red, fontSize: 13))),
          if (_success != null)
            Padding(padding: const EdgeInsets.only(bottom: 12),
                child: TX(_success!, style: const TextStyle(color: Colors.green, fontSize: 13, fontWeight: FontWeight.w700))),
          SizedBox(width: double.infinity, child: ElevatedButton(
            onPressed: (_sending || _racks.isEmpty) ? null : _send,
            style: ElevatedButton.styleFrom(
                backgroundColor: _accent, foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
            child: _sending
                ? const SizedBox(width: 20, height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white))
                : const TX('Send Invite', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          )),
          ], // end of else-branch (no existing pending invite) form fields
        ]),
      ),
    );
  }
}

class _WMEditProfileSheet extends StatefulWidget {
  final Map<String,dynamic> profile;
  const _WMEditProfileSheet({required this.profile});
  @override
  State<_WMEditProfileSheet> createState() => _WMEditProfileSheetState();
}

class _WMEditProfileSheetState extends State<_WMEditProfileSheet> {
  static const _accent = Color(0xFFFF385C);

  late PickedPhoto _coverPhoto;
  late PickedPhoto _profilePhoto;
  bool _saving = false;
  String? _error;
  String? _success;

  @override
  void initState() {
    super.initState();
    // Pre-fill with whatever photo URLs are already known for this
    // warehouse (if the login/register response included them) so the
    // current photo shows immediately, without needing a fresh fetch.
    _coverPhoto = PickedPhoto(
        url: widget.profile['warehouse_picture_url']?.toString());
    _profilePhoto = PickedPhoto(
        url: widget.profile['warehouse_profile_picture_url']?.toString());
  }

  Future<void> _save() async {
    // Nothing picked at all for either photo.
    if (!_coverPhoto.hasImage && !_profilePhoto.hasImage) {
      setState(() => _error = 'Pick a new photo to update first.');
      return;
    }
    // Something's still mid-upload — wait rather than save an incomplete state.
    if (_coverPhoto.uploading || _profilePhoto.uploading) {
      setState(() => _error = 'Still uploading — wait a moment and try again.');
      return;
    }
    // A photo was picked but its upload actually failed (this is the
    // "picked, previewed locally, but never reached S3" case — the photo
    // shows here because it's a local preview, not because it saved).
    if ((_coverPhoto.hasImage && !_coverPhoto.isUploaded) ||
        (_profilePhoto.hasImage && !_profilePhoto.isUploaded)) {
      final reasons = <String>[];
      if (_coverPhoto.hasImage && !_coverPhoto.isUploaded) {
        reasons.add('Cover photo: ${_coverPhoto.error ?? "upload failed"}');
      }
      if (_profilePhoto.hasImage && !_profilePhoto.isUploaded) {
        reasons.add('Profile photo: ${_profilePhoto.error ?? "upload failed"}');
      }
      setState(() => _error = '${reasons.join('. ')}. Tap the photo to retry before saving.');
      return;
    }
    if (!_coverPhoto.isUploaded && !_profilePhoto.isUploaded) {
      setState(() => _error = 'Pick a new photo to update first.');
      return;
    }
    setState(() { _saving = true; _error = null; _success = null; });
    try {
      final res = await WarehouseManagerService.updateWarehousePhotos(
        warehouseProfilePicture: _profilePhoto.s3Key,
        warehousePicture: _coverPhoto.s3Key,
      );
      final ok = res['success'] as bool? ?? false;
      if (!mounted) return;
      if (ok) {
        setState(() { _saving = false; _success = 'Profile photos updated.'; });
      } else {
        setState(() {
          _saving = false;
          _error = res['message']?.toString() ?? 'Couldn\'t save changes — try again.';
        });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() { _saving = false; _error = 'Couldn\'t reach the server — try again.'; });
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.profile['warehouse_name']?.toString() ?? 'Warehouse';
    final location = widget.profile['location']?.toString() ?? '';
    final license = widget.profile['license_number']?.toString() ?? '';
    final gst = widget.profile['gst_number']?.toString() ?? '';
    final phone = widget.profile['phone']?.toString() ?? '';
    final email = widget.profile['email']?.toString() ?? '';

    return Container(
      constraints: BoxConstraints(maxHeight: MediaQuery.of(context).size.height * 0.9),
      decoration: const BoxDecoration(
          color: Color(0xFFF7F7F8),
          borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(20, 16, 20, MediaQuery.of(context).viewInsets.bottom + 20),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Center(child: Container(width: 40, height: 4,
              decoration: BoxDecoration(color: Colors.grey.shade300, borderRadius: BorderRadius.circular(4)))),
          const SizedBox(height: 16),
          const TX('Edit Profile', style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900, color: Color(0xFF1A1A2E))),
          const SizedBox(height: 4),
          TX(name, style: const TextStyle(fontSize: 13, color: Colors.black45)),
          const SizedBox(height: 20),

          const TX('COVER PHOTO', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800,
              color: Colors.grey, letterSpacing: 0.8)),
          const SizedBox(height: 8),
          PhotoPickerField(
            value: _coverPhoto,
            onChanged: (p) => setState(() { _coverPhoto = p; _success = null; }),
            purpose: 'warehouse_cover',
            width: double.infinity, height: 140,
            placeholderIcon: Icons.warehouse_rounded,
            placeholderLabel: 'Add cover photo',
          ),
          const SizedBox(height: 20),

          const TX('PROFILE PHOTO', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800,
              color: Colors.grey, letterSpacing: 0.8)),
          const SizedBox(height: 8),
          PhotoPickerField(
            value: _profilePhoto,
            onChanged: (p) => setState(() { _profilePhoto = p; _success = null; }),
            purpose: 'warehouse_profile',
            shape: PhotoFieldShape.circle,
            width: 90, height: 90,
            placeholderIcon: Icons.person_rounded,
            placeholderLabel: '',
          ),

          const SizedBox(height: 24),
          const Divider(height: 1, color: Color(0xFFF0F0F0)),
          const SizedBox(height: 16),
          const TX('WAREHOUSE DETAILS', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w800,
              color: Colors.grey, letterSpacing: 0.8)),
          const SizedBox(height: 10),
          _readOnlyRow(Icons.warehouse_rounded, 'Name', name),
          if (location.isNotEmpty) _readOnlyRow(Icons.location_on_rounded, 'Location', location),
          if (license.isNotEmpty) _readOnlyRow(Icons.badge_rounded, 'License No.', license),
          if (gst.isNotEmpty) _readOnlyRow(Icons.receipt_long_rounded, 'GST No.', gst),
          if (phone.isNotEmpty) _readOnlyRow(Icons.phone_rounded, 'Phone', phone),
          if (email.isNotEmpty) _readOnlyRow(Icons.email_rounded, 'Email', email),
          const Padding(
            padding: EdgeInsets.only(top: 4),
            child: TX('Other details can\'t be edited from here yet.',
                style: TextStyle(fontSize: 11.5, color: Colors.black38, fontStyle: FontStyle.italic)),
          ),

          const SizedBox(height: 20),
          if (_error != null)
            Padding(padding: const EdgeInsets.only(bottom: 12),
                child: TX(_error!, style: const TextStyle(color: Colors.red, fontSize: 13))),
          if (_success != null)
            Padding(padding: const EdgeInsets.only(bottom: 12),
                child: TX(_success!, style: const TextStyle(color: Colors.green, fontSize: 13, fontWeight: FontWeight.w700))),
          SizedBox(width: double.infinity, child: ElevatedButton(
            onPressed: _saving ? null : _save,
            style: ElevatedButton.styleFrom(
                backgroundColor: _accent, foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
            child: _saving
                ? const SizedBox(width: 20, height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2.2, color: Colors.white))
                : const TX('Save Changes', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
          )),
        ]),
      ),
    );
  }

  Widget _readOnlyRow(IconData icon, String label, String value) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: Row(children: [
      Icon(icon, size: 15, color: Colors.black38),
      const SizedBox(width: 8),
      Text('$label${tr(': tr(')}', style: const TextStyle(fontSize: 13, color: Colors.black45)),
      Expanded(child: TX(value, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: Color(0xFF1A1A2E)),
          overflow: TextOverflow.ellipsis)),
    ]),
  );
}

class _RackEntry {
  final TextEditingController rackCodeCtrl = TextEditingController();
  final TextEditingController capacityCtrl = TextEditingController();

  void dispose() {
    rackCodeCtrl.dispose();
    capacityCtrl.dispose();
  }
}

class _WMRacksPanel extends StatefulWidget {
  final Map<String, dynamic> profile;
  final VoidCallback? onRacksCreated;
  const _WMRacksPanel({required this.profile, this.onRacksCreated});

  @override
  State<_WMRacksPanel> createState() => _WMRacksPanelState();
}

class _WMRacksPanelState extends State<_WMRacksPanel> {
  static const _purple = Color(0xFFFF385C);
  static const _green  = Color(0xFF2E7D32);

  final GlobalKey _addFormKey = GlobalKey();
  void _scrollToAddForm() {
    final ctx = _addFormKey.currentContext;
    if (ctx != null) {
      Scrollable.ensureVisible(ctx, duration: const Duration(milliseconds: 400), curve: Curves.easeInOut);
    }
  }

  final List<_RackEntry> _entries = [_RackEntry()];
  bool _submitting = false;
  String? _error;
  String? _success;

  // Existing racks — status + any in-flight quotation for each
  List<Map<String,dynamic>> _racks = [];
  bool _racksLoading = true;
  String? _racksError;

  // Accepted bookings — cross-referenced against racks to flag ones whose
  // booking period has ended, so the manager gets prompted to update
  // availability instead of it silently staying "booked" forever.
  List<Map<String,dynamic>> _acceptedBookings = [];
  final Set<int> _updatingAvailability = {};

  @override
  void initState() {
    super.initState();
    _loadRacks();
    _loadAcceptedBookings();
  }

  Future<void> _loadAcceptedBookings() async {
    try {
      final all = await WarehouseManagerService.getAllBookings();
      if (mounted) {
        setState(() => _acceptedBookings =
          all.where((b) => b[')status'] == 'accepted' && b['type'] != 'vehicle').toList());
      }
    } catch (_) {}
  }

  /// The accepted booking (if any) whose end_date applies to this rack —
  /// most recent one, if there happen to be several historically.
  Map<String,dynamic>? _latestBookingForRack(Map<String,dynamic> rack) {
    final code = rack['rack_code']?.toString();
    final id   = rack['id'];
    final matches = _acceptedBookings.where((b) =>
        (code != null && b['rack_code']?.toString() == code) ||
        (id != null && b['rack']?.toString() == id.toString())).toList();
    if (matches.isEmpty) return null;
    matches.sort((a, b) => (b['end_date']?.toString() ?? '').compareTo(a['end_date']?.toString() ?? ''));
    return matches.first;
  }

  bool _bookingEnded(Map<String,dynamic>? booking) {
    final endStr = booking?['end_date']?.toString();
    if (endStr == null || endStr.isEmpty) return false;
    final end = DateTime.tryParse(endStr);
    if (end == null) return false;
    return DateTime.now().isAfter(end.add(const Duration(days: 1)));
  }

  Future<void> _updateRackAvailability(Map<String,dynamic> rack, String status) async {
    final id = rack['id'] is num ? (rack['id'] as num).toInt() : int.tryParse(rack['id']?.toString() ?? '');
    if (id == null) return;
    setState(() => _updatingAvailability.add(id));
    try {
      await WarehouseManagerService.updateRack(rackId: id, status: status);
      DiaryService.log(
        category: DiaryCategory.plot,
        title: status == 'empty' ? 'Rack marked available' : 'Rack marked occupied',
        detail: 'Rack ${rack['rack_code'] ?? id}',
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: TX(status == 'empty' ? 'Rack marked as available.' : 'Rack marked as occupied.'),
          backgroundColor: _green, behavior: SnackBarBehavior.floating));
      }
      _loadRacks();
      _loadAcceptedBookings();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: TX(ApiService.friendlyError(e)), backgroundColor: Colors.red));
      }
    } finally {
      if (mounted) setState(() => _updatingAvailability.remove(id));
    }
  }

  Future<void> _loadRacks() async {
    if (mounted) setState(() { _racksLoading = true; _racksError = null; });
    try {
      final list = await WarehouseManagerService.getRacks();
      if (mounted) setState(() { _racks = list; _racksLoading = false; });
    } catch (e) {
      if (mounted) {
        setState(() {
        _racksError = ApiService.friendlyError(e); _racksLoading = false; });
      }
    }
  }

  @override
  void dispose() {
    for (final e in _entries) {
      e.dispose();
    }
    super.dispose();
  }

  void _addEntry() => setState(() => _entries.add(_RackEntry()));

  void _removeEntry(int index) {
    if (_entries.length <= 1) return;
    setState(() {
      _entries[index].dispose();
      _entries.removeAt(index);
    });
  }

  Future<void> _submit() async {
    setState(() { _error = null; _success = null; });

    for (var i = 0; i < _entries.length; i++) {
      final code = _entries[i].rackCodeCtrl.text.trim();
      final cap = _entries[i].capacityCtrl.text.trim();
      if (code.isEmpty || cap.isEmpty) {
        setState(() => _error = 'Rack ${i + 1}: enter rack code and capacity (tons)');
        return;
      }
      if (double.tryParse(cap) == null) {
        setState(() => _error = 'Rack ${i + 1}: capacity must be a number (e.g. 12.50)');
        return;
      }
    }

    setState(() => _submitting = true);
    var created = 0;
    try {
      for (final e in _entries) {
        final res = await WarehouseManagerService.createRack(
          rackCode: e.rackCodeCtrl.text.trim(),
          capacityTons: double.parse(e.capacityCtrl.text.trim()).toStringAsFixed(2),
        );
        final ok = res['success'] as bool? ?? false;
        if (!ok) {
          throw Exception(res['message']?.toString() ?? 'Failed to create rack');
        }
        created++;
      }
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _success = '$created rack${created == 1 ? '' : 's'} created successfully.';
        for (final e in _entries) {
          e.dispose();
        }
        _entries
          ..clear()
          ..add(_RackEntry());
      });
      widget.onRacksCreated?.call();
      _loadRacks();
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _submitting = false;
        _error = created > 0
            ? '$created rack(s) saved. ${ApiService.friendlyError(e)}'
            : ApiService.friendlyError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(20),
      children: [
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 10, offset: const Offset(0, 3))],
          ),
          child: Row(children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                  color: _purple.withOpacity(0.10), borderRadius: BorderRadius.circular(14)),
              child: const Icon(Icons.shelves, color: _purple, size: 22)),
            const SizedBox(width: 12),
            Expanded(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(AppStrings.of(context).warehouseRacks,
                    style: const TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w900, color: Color(0xFF1A1A2E))),
                Text('${_racks.length}${tr(' active storage rack listing')}${_racks.length == 1 ? "" : "s"}',
                    style: const TextStyle(fontSize: 12.5, color: Colors.black45)),
              ],
            )),
            const SizedBox(width: 8),
            ElevatedButton.icon(
              onPressed: _scrollToAddForm,
              style: ElevatedButton.styleFrom(
                  backgroundColor: _purple, foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
              icon: const Icon(Icons.add_rounded, size: 16),
              label: const TX('Create', style: TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
            ),
          ]),
        ),
        const SizedBox(height: 20),

        // ── Your Racks — existing racks with live status ──────────────
        Row(children: [
          Text('${tr('LISTED RACKS (')}${_racks.length})', style: const TextStyle(
              fontSize: 13, fontWeight: FontWeight.w900, color: Color(0xFF7E8A9A),
              letterSpacing: 1.0)),
          const Spacer(),
          GestureDetector(
            onTap: _loadRacks,
            child: const Icon(Icons.refresh_rounded, size: 18, color: _purple)),
        ]),
        const SizedBox(height: 10),
        if (_racksLoading)
          const Center(child: Padding(
            padding: EdgeInsets.all(16),
            child: CircularProgressIndicator(strokeWidth: 2, color: _purple)))
        else if (_racksError != null)
          Container(padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: Colors.red.shade50,
                borderRadius: BorderRadius.circular(10)),
            child: TX(_racksError!, style: TextStyle(color: Colors.red.shade700, fontSize: 14)))
        else if (_racks.isEmpty)
          Container(padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: Colors.grey.shade100,
                borderRadius: BorderRadius.circular(12)),
            child: const TX('No racks yet — add your first one below.',
                style: TextStyle(fontSize: 14, color: Colors.black45)))
        else
          Wrap(spacing: 12, runSpacing: 12, children: _racks.map((r) {
            final code     = r['rack_code']?.toString() ?? '--';
            final capacity = r['capacity_tons']?.toString() ?? '--';
            final status   = r['status']?.toString().toLowerCase() ?? 'empty';
            final rackId   = r['id'] is num ? (r['id'] as num).toInt() : int.tryParse(r['id']?.toString() ?? '');
            final updating = rackId != null && _updatingAvailability.contains(rackId);
            final booking  = _latestBookingForRack(r);
            final bookingEnded = status == 'filled' && _bookingEnded(booking);
            final label = status == 'filled'   ? 'BOOKED'
                : status == 'reserved' ? 'QUOTATION IN PROGRESS'
                : 'AVAILABLE';
            final color = status == 'filled'   ? _purple
                : status == 'reserved' ? const Color(0xFFFF8F00)
                : _green;
            final cardWidth = _racks.length <= 1
                ? MediaQuery.of(context).size.width - 40
                : (MediaQuery.of(context).size.width - 40 - 12) / 2;
            return SizedBox(width: cardWidth, child: Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(16),
                border: Border.all(
                    color: bookingEnded ? Colors.orange.shade300 : Colors.grey.shade200,
                    width: bookingEnded ? 1.4 : 1),
              ),
              child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                Row(children: [
                  Container(width: 36, height: 36,
                    decoration: BoxDecoration(color: color.withOpacity(0.10),
                        borderRadius: BorderRadius.circular(9)),
                    child: Icon(Icons.inventory_2_rounded, color: color, size: 18)),
                  const SizedBox(width: 10),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Text('${tr('Rack ')}$code', style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800),
                        maxLines: 1, overflow: TextOverflow.ellipsis),
                    Text('$capacity${tr(' tons')}', style: const TextStyle(fontSize: 13, color: Colors.black45)),
                  ])),
                  const SizedBox(width: 6),
                  // Manual availability control — always available, not
                  // just when a booking has ended.
                  updating
                      ? const SizedBox(width: 16, height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : PopupMenuButton<String>(
                          padding: EdgeInsets.zero,
                          icon: const Icon(Icons.more_vert_rounded, size: 18, color: Colors.black45),
                          onSelected: (v) => _updateRackAvailability(r, v),
                          itemBuilder: (_) => [
                            const PopupMenuItem(value: 'empty', child: TX('Mark Available')),
                            const PopupMenuItem(value: 'filled', child: TX('Mark Occupied')),
                          ],
                        ),
                ]),
                const SizedBox(height: 8),
                // Status chip on its own row — keeps the name/capacity
                // column above from ever being squeezed by a long status
                // label ("QUOTATION IN PROGRESS" is the longest case).
                Align(alignment: Alignment.centerLeft, child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
                  decoration: BoxDecoration(color: color.withOpacity(0.10),
                      borderRadius: BorderRadius.circular(7),
                      border: Border.all(color: color.withOpacity(0.3))),
                  child: TX(label, style: TextStyle(fontSize: 11,
                      fontWeight: FontWeight.w900, color: color)),
                )),
                if (bookingEnded) ...[
                  const SizedBox(height: 8),
                  Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(color: Colors.orange.shade50,
                        borderRadius: BorderRadius.circular(10)),
                    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                      Row(children: [
                        Icon(Icons.notifications_active_rounded, size: 14, color: Colors.orange.shade700),
                        const SizedBox(width: 6),
                        Expanded(child: Text(
                            '${tr('Booking ended ')}${booking?['end_date'] ?? ''}${tr(' — is this rack free now?')}',
                            style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700,
                                color: Colors.orange.shade800))),
                      ]),
                      const SizedBox(height: 8),
                      Row(children: [
                        Expanded(child: OutlinedButton(
                          onPressed: updating ? null : () => _updateRackAvailability(r, 'filled'),
                          style: OutlinedButton.styleFrom(
                              foregroundColor: Colors.orange.shade800,
                              side: BorderSide(color: Colors.orange.shade300),
                              padding: const EdgeInsets.symmetric(vertical: 8)),
                          child: const TX('Still occupied', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800)))),
                        const SizedBox(width: 8),
                        Expanded(child: ElevatedButton(
                          onPressed: updating ? null : () => _updateRackAvailability(r, 'empty'),
                          style: ElevatedButton.styleFrom(
                              backgroundColor: _green, foregroundColor: Colors.white,
                              padding: const EdgeInsets.symmetric(vertical: 8)),
                          child: const TX('Now available', style: TextStyle(fontSize: 14, fontWeight: FontWeight.w800)))),
                      ]),
                    ]),
                  ),
                ],
              ]),
            ));
          }).toList()),

        const SizedBox(height: 22),
        const Divider(),
        const SizedBox(height: 8),
        Text(AppStrings.of(context).addRacks,
            key: _addFormKey,
            style: const TextStyle(fontSize: 14, color: Color(0xFF7E8A9A), height: 1.4)),
        const SizedBox(height: 16),
        ...List.generate(_entries.length, (i) => _rackRow(i)),
        const SizedBox(height: 8),
        Align(
          alignment: Alignment.centerRight,
          child: GestureDetector(
            onTap: _addEntry,
            child: Container(
              width: 44,
              height: 44,
              decoration: const BoxDecoration(
                color: _purple,
                shape: BoxShape.circle,
                boxShadow: [
                  BoxShadow(
                      color: Color(0x407B1FA2), blurRadius: 8, offset: Offset(0, 3)),
                ],
              ),
              child: const Icon(Icons.add, color: Colors.white, size: 28),
            ),
          ),
        ),
        if (_error != null) ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
                color: Colors.red.shade50,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.red.shade200)),
            child: TX(_error!,
                style: TextStyle(color: Colors.red.shade700, fontSize: 14)),
          ),
        ],
        if (_success != null) ...[
          const SizedBox(height: 16),
          Container(
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(
                color: Colors.green.shade50,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.green.shade200)),
            child: TX(_success!,
                style: TextStyle(color: Colors.green.shade800, fontSize: 14)),
          ),
        ],
        const SizedBox(height: 24),
        SizedBox(
          width: double.infinity,
          child: ElevatedButton(
            onPressed: _submitting ? null : _submit,
            style: ElevatedButton.styleFrom(
              backgroundColor: _purple,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 18),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            ),
            child: _submitting
                ? const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(color: Colors.white, strokeWidth: 2))
                : TX(
                    _entries.length == 1 ? 'Create Rack' : 'Create ${_entries.length} Racks',
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800),
                  ),
          ),
        ),
        const SizedBox(height: 40),
      ],
    );
  }

  Widget _rackRow(int index) {
    final entry = _entries[index];
    return Container(
      margin: const EdgeInsets.only(bottom: 14),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFF5E0E5)),
        boxShadow: [
          BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 6, offset: const Offset(0, 2)),
        ],
      ),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Container(
            width: 26,
            height: 26,
            decoration: BoxDecoration(
                color: _purple.withOpacity(0.12), shape: BoxShape.circle),
            child: Center(child: TX('${index + 1}',
                style: const TextStyle(
                    fontSize: 14, fontWeight: FontWeight.w800, color: _purple))),
          ),
          const SizedBox(width: 8),
          Text('${tr('Rack ')}${index + 1}',
              style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800, color: _purple)),
          const Spacer(),
          if (_entries.length > 1)
            IconButton(
              visualDensity: VisualDensity.compact,
              padding: EdgeInsets.zero,
              constraints: const BoxConstraints(minWidth: 32, minHeight: 32),
              icon: Icon(Icons.close_rounded, size: 18, color: Colors.grey.shade500),
              onPressed: () => _removeEntry(index),
            ),
        ]),
        const SizedBox(height: 12),
        TextField(
          controller: entry.rackCodeCtrl,
          decoration: _rackDeco('Rack Code', Icons.qr_code_rounded, hint: tr('e.g. R-101')),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: entry.capacityCtrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: _rackDeco('Capacity (tons)', Icons.scale_rounded, hint: tr('e.g. 12.50')),
        ),
      ]),
    );
  }

  InputDecoration _rackDeco(String label, IconData icon, {String? hint}) => InputDecoration(
    labelText: label,
    hintText: hint,
    prefixIcon: Icon(icon, size: 18, color: _purple),
    filled: true,
    fillColor: const Color(0xFFFFF5F7),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
    enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: Colors.grey.shade200)),
    focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _purple, width: 2)),
    labelStyle: const TextStyle(fontSize: 14),
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
  );
}


// ── Transport panel — view + edit own vehicles, set availability, bookings ──
class _WMTransportPanel extends StatefulWidget {
  final String? warehouseName;
  final Map<String,dynamic> transportInfo;
  final List<Map<String,dynamic>> vehicles;
  final VoidCallback onUpdated;
  const _WMTransportPanel({
    required this.warehouseName,
    required this.transportInfo,
    required this.vehicles,
    required this.onUpdated,
  });
  @override
  State<_WMTransportPanel> createState() => _WMTransportPanelState();
}

class _WMTransportPanelState extends State<_WMTransportPanel> {
  static const _purple = Color(0xFFFF385C);

  Future<void> _openEditor() async {
    final updated = await showModalBottomSheet<bool>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _TransportEditSheet(
        info: widget.transportInfo,
        vehicles: widget.vehicles,
        fallbackName: widget.warehouseName,
      ),
    );
    if (updated == true) widget.onUpdated();
  }

  Future<void> _setAvailability(Map<String,dynamic> vehicle) async {
    await showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _VehicleAvailabilitySheet(
        vehicleNumber: vehicle['vehicle_number']?.toString() ?? '',
        category: vehicle['vehicle_category']?.toString() ?? '',
      ),
    );
  }

  void _openBookings() {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => const _VehicleBookingsSheet(),
    );
  }

  @override
  Widget build(BuildContext context) {
    final vehicles = widget.vehicles;
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        // Header card
        Container(
          padding: const EdgeInsets.all(16),
          margin: const EdgeInsets.only(bottom: 14),
          decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(20),
            boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 10, offset: const Offset(0, 3))],
          ),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Container(
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(
                    color: const Color(0xFFFF385C).withOpacity(0.10), borderRadius: BorderRadius.circular(14)),
                child: const Icon(Icons.local_shipping_rounded, color: Color(0xFFFF385C), size: 22)),
              const SizedBox(width: 12),
              Expanded(child: Column(
                crossAxisAlignment: CrossAxisAlignment.start, children: [
                TX(widget.warehouseName ?? 'My Transport',
                    maxLines: 1, overflow: TextOverflow.ellipsis,
                    style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900,
                        color: Color(0xFF1A1A2E))),
                const SizedBox(height: 2),
                Text('${vehicles.length}${tr(' vehicle')}${vehicles.length == 1 ? "" : "s"}${tr(' listed')}',
                    style: const TextStyle(fontSize: 12.5, color: Colors.black45)),
              ])),
              InkWell(
                onTap: _openEditor,
                borderRadius: BorderRadius.circular(10),
                child: Container(
                  padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                  decoration: BoxDecoration(
                    color: const Color(0xFFFF385C),
                    borderRadius: BorderRadius.circular(12)),
                  child: const Row(mainAxisSize: MainAxisSize.min, children: [
                    Icon(Icons.add_rounded, color: Colors.white, size: 15),
                    SizedBox(width: 4),
                    TX('Add', style: TextStyle(color: Colors.white,
                        fontWeight: FontWeight.w800, fontSize: 13)),
                  ])),
              ),
            ]),
            const SizedBox(height: 12),
            SizedBox(width: double.infinity, child: OutlinedButton.icon(
              onPressed: _openBookings,
              style: OutlinedButton.styleFrom(
                foregroundColor: const Color(0xFFFF385C),
                side: const BorderSide(color: Color(0xFFFF385C)),
                padding: const EdgeInsets.symmetric(vertical: 10)),
              icon: const Icon(Icons.event_note_rounded, size: 18),
              label: const TX('View booking requests',
                  style: TextStyle(fontWeight: FontWeight.w700)),
            )),
          ]),
        ),

        if (vehicles.isEmpty)
          Padding(padding: const EdgeInsets.all(24),
            child: Center(child: TX('No vehicles yet — tap Edit to add some.',
                style: TextStyle(color: Colors.grey.shade600,
                    fontWeight: FontWeight.w600))))
        else
          ...vehicles.map((v) {
            final number = v['vehicle_number']?.toString() ?? '—';
            final cat = v['vehicle_category']?.toString() ?? '';
            return Container(
              margin: const EdgeInsets.only(bottom: 10),
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.circular(14),
                boxShadow: [BoxShadow(
                    color: Colors.black.withOpacity(0.05), blurRadius: 8)],
              ),
              child: Column(children: [
                Row(children: [
                  Container(
                    width: 44, height: 44,
                    decoration: BoxDecoration(
                      color: _purple.withOpacity(0.10),
                      borderRadius: BorderRadius.circular(12)),
                    child: Icon(vehicleCategoryIcon(cat), color: _purple, size: 22)),
                  const SizedBox(width: 14),
                  Expanded(child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start, children: [
                    TX(number,
                        style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800,
                            color: Color(0xFF1F2937), letterSpacing: 0.5)),
                    const SizedBox(height: 2),
                    TX(vehicleCategoryLabel(cat),
                        style: TextStyle(fontSize: 14, fontWeight: FontWeight.w600,
                            color: Colors.grey.shade600)),
                  ])),
                ]),
                const SizedBox(height: 10),
                SizedBox(width: double.infinity, child: ElevatedButton.icon(
                  onPressed: () => _setAvailability(v),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _purple.withOpacity(0.10),
                    foregroundColor: _purple, elevation: 0,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10))),
                  icon: const Icon(Icons.event_available_rounded, size: 18),
                  label: const TX('Set availability',
                      style: TextStyle(fontWeight: FontWeight.w700)),
                )),
              ]),
            );
          }),
      ],
    );
  }
}

// ── Edit transport info (PUT /warehouse/transport-info/) ────────────────────
class _TransportEditSheet extends StatefulWidget {
  final Map<String,dynamic> info;
  final List<Map<String,dynamic>> vehicles;
  final String? fallbackName;
  const _TransportEditSheet({
    required this.info, required this.vehicles, this.fallbackName});
  @override
  State<_TransportEditSheet> createState() => _TransportEditSheetState();
}

class _TransportEditSheetState extends State<_TransportEditSheet> {
  static const _accent = Color(0xFFFF385C);
  static const _categories = <(String,String)>[
    ('truck','Truck'), ('tempo','Tempo'), ('pickup','Pickup'),
    ('tractor_trailer','Tractor Trailer'),
  ];

  late final TextEditingController _nameCtrl;
  late final TextEditingController _locCtrl;
  late final TextEditingController _gstCtrl;
  String _licenseDoc = '';
  final List<_VehicleRow> _rows = [];
  bool _saving = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _nameCtrl = TextEditingController(
        text: widget.info['name']?.toString() ?? widget.fallbackName ?? '');
    _locCtrl = TextEditingController(
        text: widget.info['location']?.toString() ?? '');
    _gstCtrl = TextEditingController(
        text: widget.info['gst_number']?.toString() ?? '');
    _licenseDoc = widget.info['license_document']?.toString() ?? '';
    for (final v in widget.vehicles) {
      final row = _VehicleRow();
      row.numberCtrl.text = v['vehicle_number']?.toString() ?? '';
      final cat = (v['vehicle_category']?.toString() ?? 'truck').toLowerCase();
      row.category = _categories.any((c) => c.$1 == cat) ? cat : 'truck';
      _rows.add(row);
    }
    if (_rows.isEmpty) _rows.add(_VehicleRow());
  }

  @override
  void dispose() {
    _nameCtrl.dispose(); _locCtrl.dispose(); _gstCtrl.dispose();
    for (final r in _rows) {
      r.dispose();
    }
    super.dispose();
  }

  Future<void> _save() async {
    final vehicles = <Map<String,String>>[];
    for (final r in _rows) {
      final num = r.numberCtrl.text.trim();
      if (num.isEmpty) continue; // skip empty rows
      vehicles.add({
        'vehicle_number': num,
        'vehicle_category': r.category,
        if (r.vehiclePhoto.s3Key != null && r.vehiclePhoto.s3Key!.isNotEmpty)
          'vehicle_picture': r.vehiclePhoto.s3Key!,
        if (r.driverPhoto.s3Key != null && r.driverPhoto.s3Key!.isNotEmpty)
          'vehicle_profile_picture': r.driverPhoto.s3Key!,
      });
    }
    if (vehicles.isEmpty) {
      setState(() => _error = 'Add at least one vehicle.');
      return;
    }
    setState(() { _saving = true; _error = null; });
    try {
      final res = await WarehouseManagerService.updateTransportInfo(
        name: _nameCtrl.text.trim(),
        location: _locCtrl.text.trim(),
        gstNumber: _gstCtrl.text.trim(),
        licenseDocument: _licenseDoc,
        vehicles: vehicles,
      );
      if (!mounted) return;
      if (res['success'] == true) {
        Navigator.pop(context, true);
      } else {
        setState(() { _saving = false;
          _error = res['message']?.toString() ?? 'Update failed'; });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() { _saving = false; _error = ApiService.friendlyError(e); });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.of(context).viewInsets.bottom;
    return Container(
      decoration: const BoxDecoration(
        color: Color(0xFFFFF0F3),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      padding: EdgeInsets.fromLTRB(20, 12, 20, 20 + bottom),
      child: SafeArea(top: false, child: Column(
        mainAxisSize: MainAxisSize.min, children: [
        Center(child: Container(
          margin: const EdgeInsets.only(bottom: 12),
          width: 40, height: 4,
          decoration: BoxDecoration(color: Colors.grey.shade400,
              borderRadius: BorderRadius.circular(2)))),
        Row(children: [
          const Icon(Icons.edit_road_rounded, color: _accent),
          const SizedBox(width: 8),
          const Expanded(child: TX('Edit Transport Info',
              style: TextStyle(fontSize: 18, fontWeight: FontWeight.w900,
                  color: Color(0xFFC81E4A)))),
          IconButton(icon: const Icon(Icons.close_rounded),
              onPressed: () => Navigator.pop(context)),
        ]),
        Flexible(child: ListView(shrinkWrap: true, children: [
          _tf(_nameCtrl, 'Transport / Company Name', Icons.business_rounded),
          _tf(_locCtrl, 'Location', Icons.location_on_rounded),
          _tf(_gstCtrl, 'GST Number', Icons.receipt_long_rounded),
          const SizedBox(height: 8),
          const Align(alignment: Alignment.centerLeft, child: TX('Vehicles',
              style: TextStyle(fontWeight: FontWeight.w800,
                  color: Color(0xFFC81E4A)))),
          const SizedBox(height: 8),
          for (int i = 0; i < _rows.length; i++) _vehicleRow(i),
          Align(alignment: Alignment.centerLeft, child: TextButton.icon(
            onPressed: () => setState(() => _rows.add(_VehicleRow())),
            icon: const Icon(Icons.add_circle_outline_rounded, color: _accent),
            label: const TX('Add vehicle',
                style: TextStyle(color: _accent, fontWeight: FontWeight.w700)))),
        ])),
        if (_error != null) ...[
          Align(alignment: Alignment.centerLeft, child: TX(_error!,
              style: TextStyle(color: Colors.red.shade700, fontSize: 14))),
          const SizedBox(height: 8),
        ],
        SizedBox(width: double.infinity, child: ElevatedButton(
          onPressed: _saving ? null : _save,
          style: ElevatedButton.styleFrom(
            backgroundColor: _accent, foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(vertical: 16),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14))),
          child: _saving
              ? const SizedBox(width: 20, height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const TX('Save changes',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)))),
      ])),
    );
  }

  Widget _vehicleRow(int i) {
    final row = _rows[i];
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(color: Colors.white,
        borderRadius: BorderRadius.circular(12),
        border: Border.all(color: Colors.grey.shade200)),
      child: Column(children: [
        Row(children: [
          Expanded(child: TextField(
            controller: row.numberCtrl,
            textCapitalization: TextCapitalization.characters,
            decoration: InputDecoration(
              isDense: true, labelText: tr('Vehicle Number'),
              border: const OutlineInputBorder()),
          )),
          if (_rows.length > 1)
            IconButton(
              icon: Icon(Icons.delete_outline_rounded,
                  color: Colors.red.shade400, size: 20),
              onPressed: () => setState(() { _rows[i].dispose(); _rows.removeAt(i); })),
        ]),
        const SizedBox(height: 8),
        DropdownButtonFormField<String>(
          value: row.category, isExpanded: true,
          decoration: InputDecoration(isDense: true,
              labelText: tr('Category'), border: const OutlineInputBorder()),
          items: _categories.map((c) =>
              DropdownMenuItem(value: c.$1, child: TX(c.$2))).toList(),
          onChanged: (v) => setState(() => row.category = v ?? 'truck'),
        ),
        const SizedBox(height: 12),
        Row(children: [
          Expanded(flex: 3, child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Padding(padding: EdgeInsets.only(bottom: 6),
                child: TX('Vehicle photo', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.grey))),
            PhotoPickerField(
              value: row.vehiclePhoto,
              onChanged: (p) => setState(() => row.vehiclePhoto = p),
              purpose: 'vehicle_photo',
              height: 90,
              placeholderIcon: Icons.local_shipping_rounded,
              placeholderLabel: 'Add photo',
            ),
          ])),
          const SizedBox(width: 12),
          Expanded(flex: 2, child: Column(crossAxisAlignment: CrossAxisAlignment.center, children: [
            const Padding(padding: EdgeInsets.only(bottom: 6),
                child: TX('Driver photo', style: TextStyle(fontSize: 11, fontWeight: FontWeight.w700, color: Colors.grey))),
            PhotoPickerField(
              value: row.driverPhoto,
              onChanged: (p) => setState(() => row.driverPhoto = p),
              purpose: 'driver_photo',
              shape: PhotoFieldShape.circle,
              width: 70, height: 70,
              placeholderIcon: Icons.person_rounded,
              placeholderLabel: '',
            ),
          ])),
        ]),
      ]),
    );
  }

  Widget _tf(TextEditingController c, String label, IconData icon) => Padding(
    padding: const EdgeInsets.only(bottom: 10),
    child: TextField(controller: c, decoration: InputDecoration(
      labelText: label,
      prefixIcon: Icon(icon, size: 18, color: _accent),
      filled: true, fillColor: Colors.white,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
    )),
  );
}

// ── Set vehicle availability (POST /vehicle-availability/) ──────────────────
class _VehicleAvailabilitySheet extends StatefulWidget {
  final String vehicleNumber;
  final String category;
  const _VehicleAvailabilitySheet({
    required this.vehicleNumber, required this.category});
  @override
  State<_VehicleAvailabilitySheet> createState() =>
      _VehicleAvailabilitySheetState();
}

class _VehicleAvailabilitySheetState extends State<_VehicleAvailabilitySheet> {
  static const _accent = Color(0xFFFF385C);
  DateTime _date = DateTime.now();
  TimeOfDay _from = const TimeOfDay(hour: 8, minute: 0);
  TimeOfDay _to = const TimeOfDay(hour: 18, minute: 0);
  bool _saving = false;
  String? _error, _success;

  String _d(DateTime d) =>
      '${d.year}-${d.month.toString().padLeft(2,'0')}-${d.day.toString().padLeft(2,'0')}';
  String _t(TimeOfDay t) =>
      '${t.hour.toString().padLeft(2,'0')}:${t.minute.toString().padLeft(2,'0')}:00';

  Future<void> _pickDate() async {
    final picked = await showDatePicker(context: context,
      initialDate: _date,
      firstDate: DateTime.now().subtract(const Duration(days: 1)),
      lastDate: DateTime.now().add(const Duration(days: 365)));
    if (picked != null) setState(() => _date = picked);
  }

  Future<void> _pickTime(bool from) async {
    final picked = await showTimePicker(context: context,
        initialTime: from ? _from : _to);
    if (picked != null) setState(() => from ? _from = picked : _to = picked);
  }

  Future<void> _save() async {
    setState(() { _saving = true; _error = null; _success = null; });
    try {
      final res = await WarehouseManagerService.setVehicleAvailability(
        vehicleNumber: widget.vehicleNumber,
        availableDate: _d(_date),
        availableFrom: _t(_from),
        availableTo: _t(_to),
      );
      if (!mounted) return;
      if (res['success'] == true) {
        // Close sheet and show a SnackBar confirmation
        Navigator.pop(context);
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text('${tr('Availability set for ')}${widget.vehicleNumber}'),
          backgroundColor: const Color(0xFFFF385C),
          behavior: SnackBarBehavior.floating,
        ));
      } else {
        setState(() { _saving = false;
          _error = res['message']?.toString() ?? 'Could not save'; });
      }
    } catch (e) {
      if (!mounted) return;
      setState(() { _saving = false; _error = ApiService.friendlyError(e); });
    }
  }

  @override
  Widget build(BuildContext context) {
    return Container(
      decoration: const BoxDecoration(color: Color(0xFFFFF0F3),
        borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
      padding: const EdgeInsets.fromLTRB(20, 12, 20, 24),
      child: SafeArea(top: false, child: Column(
        mainAxisSize: MainAxisSize.min, children: [
        Center(child: Container(
          margin: const EdgeInsets.only(bottom: 14),
          width: 40, height: 4,
          decoration: BoxDecoration(color: Colors.grey.shade400,
              borderRadius: BorderRadius.circular(2)))),
        Row(children: [
          Icon(vehicleCategoryIcon(widget.category), color: _accent),
          const SizedBox(width: 8),
          Expanded(child: Text('${tr('Availability · ')}${widget.vehicleNumber}',
              style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900,
                  color: Color(0xFFC81E4A)))),
          IconButton(icon: const Icon(Icons.close_rounded),
              onPressed: () => Navigator.pop(context)),
        ]),
        const SizedBox(height: 8),
        _pickerTile(Icons.calendar_today_rounded, 'Date', _d(_date), _pickDate),
        _pickerTile(Icons.schedule_rounded, 'Available from',
            _from.format(context), () => _pickTime(true)),
        _pickerTile(Icons.schedule_outlined, 'Available to',
            _to.format(context), () => _pickTime(false)),
        if (_error != null) ...[
          const SizedBox(height: 8),
          TX(_error!, style: TextStyle(color: Colors.red.shade700, fontSize: 14)),
        ],
        if (_success != null) ...[
          const SizedBox(height: 8),
          TX(_success!, style: TextStyle(color: Colors.green.shade700,
              fontSize: 14, fontWeight: FontWeight.w700)),
        ],
        const SizedBox(height: 16),
        SizedBox(width: double.infinity, child: ElevatedButton(
          onPressed: _saving ? null : _save,
          style: ElevatedButton.styleFrom(backgroundColor: _accent,
            foregroundColor: Colors.white,
            padding: const EdgeInsets.symmetric(vertical: 16),
            shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(14))),
          child: _saving
              ? const SizedBox(width: 20, height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const TX('Save availability',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w800)))),
      ])),
    );
  }

  Widget _pickerTile(IconData icon, String label, String value, VoidCallback onTap) =>
    Padding(padding: const EdgeInsets.only(bottom: 10),
      child: InkWell(onTap: onTap, borderRadius: BorderRadius.circular(12),
        child: Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          decoration: BoxDecoration(color: Colors.white,
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.grey.shade200)),
          child: Row(children: [
            Icon(icon, size: 18, color: _accent),
            const SizedBox(width: 12),
            TX(label, style: const TextStyle(fontWeight: FontWeight.w600,
                color: Color(0xFFC81E4A))),
            const Spacer(),
            TX(value, style: const TextStyle(fontWeight: FontWeight.w800,
                color: Color(0xFF1F2937))),
            const Icon(Icons.chevron_right_rounded, color: Colors.grey),
          ]))));
}

// ── Vehicle booking requests for this warehouse (GET + PATCH decision) ──────
class _VehicleBookingsSheet extends StatefulWidget {
  const _VehicleBookingsSheet();
  @override
  State<_VehicleBookingsSheet> createState() => _VehicleBookingsSheetState();
}

class _VehicleBookingsSheetState extends State<_VehicleBookingsSheet> {
  static const _accent = Color(0xFFFF385C);
  List<Map<String,dynamic>> _bookings = [];
  bool _loading = true;
  String? _error;
  int? _deciding;

  @override
  void initState() { super.initState(); _load(); }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      // Primary: /received/ → ?role=provider → plain endpoint (all tried inside)
      List<Map<String,dynamic>> list = await WarehouseManagerService.getVehicleBookings();

      // Fallback: if every bookings endpoint returned empty, reconstruct
      // booking cards from "requested" notifications, matching each to a
      // real booking record so the /decision/ PATCH gets the correct id.
      if (list.isEmpty) {
        try {
          final notifs = await WarehouseManagerService.getNotifications();
          final bookingNotifs = notifs
              .where((n) => n['notification_type']?.toString() == 'requested')
              .toList();

          if (bookingNotifs.isNotEmpty) {
            // Fetch raw bookings (plain endpoint, no role filter) to resolve IDs
            final rawBookings = await WarehouseManagerService.getRawVehicleBookings();

            list = bookingNotifs.map((n) {
              final actorId   = n['actor'];
              final actorName = n['actor_name']?.toString() ?? 'Farmer';
              final message   = n['message']?.toString() ?? '';

              // Match by farmer id — first pending booking wins
              for (final rb in rawBookings) {
                final farmerId = rb['farmer'];
                if (farmerId != null &&
                    farmerId.toString() == actorId?.toString() &&
                    (rb['status']?.toString() ?? 'pending') == 'pending') {
                  return Map<String,dynamic>.from(rb); // real record, Accept/Reject work
                }
              }

              // No real booking found — display-only card
              return <String,dynamic>{
                'id': null,
                'farmer_name': actorName,
                'message': message,
                'status': 'pending',
                'created_at': n['created_at'],
                '_from_notification': true,
              };
            }).toList();
          }
        } catch (_) {}
      }

      if (mounted) setState(() { _bookings = list; _loading = false; });
    } catch (e) {
      if (mounted) {
        setState(() {
        _error = ApiService.friendlyError(e); _loading = false; });
      }
    }
  }

  Future<void> _decide(Map<String,dynamic> b, String status) async {
    final id = (b['id'] is num) ? (b['id'] as num).toInt() : null;
    if (id == null) return;
    String note = '';
    if (status == 'accepted') {
      note = 'Approved! The vehicle will arrive on time.';
    }
    setState(() => _deciding = id);
    try {
      await WarehouseManagerService.decideVehicleBooking(
        bookingId: id, status: status, providerNote: note);
      String? assignmentError;
      if (status == 'accepted') {
        final batchId = CropJourneyService.batchId(b);
        if (batchId == null) {
          assignmentError =
              'Booking accepted, but the response did not include a crop batch ID.';
        } else {
          try {
            await CropJourneyService.assignTransport(
              batchId: batchId,
              payload: {'vehicle_booking_id': id},
            );
          } catch (e) {
            assignmentError =
                'Booking accepted, but transport assignment failed: ${ApiService.friendlyError(e)}';
          }
        }
      }
      await _load();
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: Text(assignmentError ??
              '${tr('Booking ')}${status == "accepted" ? "accepted" : "rejected"}'),
          backgroundColor: _accent));
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: TX(ApiService.friendlyError(e)), backgroundColor: Colors.red));
      }
    } finally {
      if (mounted) setState(() => _deciding = null);
    }
  }

  @override
  Widget build(BuildContext context) {
    return DraggableScrollableSheet(
      initialChildSize: 0.7, minChildSize: 0.4, maxChildSize: 0.92,
      builder: (_, scrollCtrl) => Container(
        decoration: const BoxDecoration(color: Color(0xFFFFF0F3),
          borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
        padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        child: Column(children: [
          Center(child: Container(
            margin: const EdgeInsets.only(bottom: 12),
            width: 40, height: 4,
            decoration: BoxDecoration(color: Colors.grey.shade400,
                borderRadius: BorderRadius.circular(2)))),
          Row(children: [
            const Icon(Icons.event_note_rounded, color: _accent),
            const SizedBox(width: 8),
            const Expanded(child: TX('Vehicle Booking Requests',
                style: TextStyle(fontSize: 17, fontWeight: FontWeight.w900,
                    color: Color(0xFFC81E4A)))),
            IconButton(icon: const Icon(Icons.refresh_rounded, color: _accent),
                onPressed: _loading ? null : _load),
          ]),
          const SizedBox(height: 4),
          Expanded(child: _loading
            ? const Center(child: CircularProgressIndicator(color: _accent))
            : _error != null
              ? Center(child: TX(_error!,
                  style: TextStyle(color: Colors.red.shade700)))
              : _bookings.isEmpty
                ? Center(child: TX('No booking requests yet',
                    style: TextStyle(color: Colors.grey.shade600,
                        fontWeight: FontWeight.w600)))
                : ListView.builder(
                    controller: scrollCtrl,
                    padding: const EdgeInsets.only(bottom: 24),
                    itemCount: _bookings.length,
                    itemBuilder: (_, i) => _bookingCard(_bookings[i]))),
        ]),
      ),
    );
  }

  Widget _bookingCard(Map<String,dynamic> b) {
    final status = (b['status'] ?? 'pending').toString();
    final id     = (b['id'] is num) ? (b['id'] as num).toInt() : null;
    final isPending = status == 'pending';
    final busy   = _deciding == id;
    final fromNotif = b['_from_notification'] == true;

    Color statusColor() {
      switch (status) {
        case 'accepted': return Colors.green;
        case 'rejected': return Colors.red;
        default:         return Colors.orange;
      }
    }

    // Notification-only card (vehicle bookings endpoint returned empty)
    if (fromNotif) {
      return Container(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.orange.withOpacity(0.4)),
          boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 8)]),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            const Icon(Icons.local_shipping_rounded, color: Color(0xFFFF385C), size: 20),
            const SizedBox(width: 8),
            const Expanded(child: TX('Booking Request',
                style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15, color: Color(0xFF1F2937)))),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(color: Colors.orange.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(8)),
              child: const TX('PENDING',
                  style: TextStyle(color: Colors.orange, fontWeight: FontWeight.w800, fontSize: 12))),
          ]),
          const SizedBox(height: 8),
          _row(Icons.person_rounded, b['farmer_name']?.toString() ?? 'Farmer'),
          if ((b['message'] ?? '').toString().isNotEmpty)
            _row(Icons.info_outline_rounded, b['message'].toString()),
          const SizedBox(height: 6),
          // id is null — couldn't resolve a booking ID to call /decision/
          // Show a refresh hint rather than a broken Accept button
          Container(
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: Colors.blue.shade50,
              borderRadius: BorderRadius.circular(8)),
            child: Row(children: [
              Icon(Icons.sync_rounded, size: 14, color: Colors.blue.shade700),
              const SizedBox(width: 6),
              const Expanded(child: TX(
                'Booking ID not yet resolved. Tap ↻ to refresh — the Accept/Reject buttons will appear once the booking loads.',
                style: TextStyle(fontSize: 13, color: Colors.blueAccent, height: 1.4))),
            ]),
          ),
        ]),
      );
    }

    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        boxShadow: [BoxShadow(
            color: Colors.black.withOpacity(0.05), blurRadius: 8)]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          Icon(vehicleCategoryIcon(b['vehicle_category']?.toString() ?? ''),
              color: _accent, size: 20),
          const SizedBox(width: 8),
          Expanded(child: TX(b['vehicle_number']?.toString() ?? '—',
              style: const TextStyle(fontWeight: FontWeight.w800,
                  fontSize: 15, color: Color(0xFF1F2937)))),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(color: statusColor().withOpacity(0.12),
                borderRadius: BorderRadius.circular(8)),
            child: TX(status.toUpperCase(),
                style: TextStyle(color: statusColor(),
                    fontWeight: FontWeight.w800, fontSize: 12))),
        ]),
        const SizedBox(height: 8),
        _row(Icons.person_rounded, b['farmer_name']?.toString() ?? 'Farmer'),
        _row(Icons.calendar_today_rounded,
            '${b['booking_date'] ?? ''}  ${b['start_time'] ?? ''} – ${b['end_time'] ?? ''}'),
        if ((b['farmer_note'] ?? '').toString().isNotEmpty)
          _row(Icons.sticky_note_2_outlined, b['farmer_note'].toString()),
        if (isPending) ...[
          const SizedBox(height: 10),
          Row(children: [
            Expanded(child: OutlinedButton(
              onPressed: busy ? null : () => _decide(b, 'rejected'),
              style: OutlinedButton.styleFrom(
                foregroundColor: Colors.red,
                side: const BorderSide(color: Colors.red)),
              child: const TX('Reject', style: TextStyle(fontWeight: FontWeight.w700)))),
            const SizedBox(width: 10),
            Expanded(child: ElevatedButton(
              onPressed: busy ? null : () => _decide(b, 'accepted'),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.green, foregroundColor: Colors.white),
              child: busy
                  ? const SizedBox(width: 16, height: 16,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : const TX('Accept', style: TextStyle(fontWeight: FontWeight.w700)))),
          ]),
        ],
      ]),
    );
  }

  Widget _row(IconData icon, String text) => Padding(
    padding: const EdgeInsets.only(top: 4),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(icon, size: 14, color: Colors.grey.shade500),
      const SizedBox(width: 8),
      Expanded(child: TX(text, style: TextStyle(fontSize: 14,
          color: Colors.grey.shade700))),
    ]));
}

// ── Rack status list (GET /api/farmers/warehouse/racks/) ─────────────────
class _WMRackStatusPanel extends StatefulWidget {
  const _WMRackStatusPanel();

  @override
  State<_WMRackStatusPanel> createState() => _WMRackStatusPanelState();
}

class _WMRackStatusPanelState extends State<_WMRackStatusPanel> {
  static const _purple = Color(0xFFFF385C);

  int _segment = 0; // 0 = racks, 1 = bookings
  List<Map<String, dynamic>> _racks = [];
  List<Map<String, dynamic>> _bookings = [];
  bool _loading = true;
  String? _error;
  final Set<int> _decidingIds = {};
  final Set<int> _updatingRackIds = {};
  final Set<int> _linkingBatchIds = {};

  @override
  void initState() {
    super.initState();
    load();
  }

  Future<void> load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final results = await Future.wait([
        WarehouseManagerService.getRacks(),
        WarehouseManagerService.getBookings(),
      ]);
      if (!mounted) return;
      setState(() {
        _racks = results[0];
        _bookings = results[1];
        _loading = false;
      });
    } catch (e) {
      if (!mounted) return;
      setState(() {
        _error = ApiService.friendlyError(e);
        _loading = false;
      });
    }
  }

  void _selectSegment(int index) => setState(() => _segment = index);

  String _rackStatusLabel(String status) {
    switch (status.toLowerCase()) {
      case 'filled':
        return 'BOOK';
      case 'empty':
        return 'EMPTY';
      default:
        return status.toUpperCase();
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

  Future<void> _decideBooking(Map<String, dynamic> booking, String action) async {
    final bookingId = booking['id'];
    final id = bookingId is int
        ? bookingId
        : int.tryParse(bookingId?.toString() ?? '');
    if (id == null) return;

    final noteCtrl = TextEditingController(
      text: action == 'accept' ? 'Approved' : '',
    );
    final isAccept = action == 'accept';
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: TX(isAccept ? 'Accept Booking' : 'Reject Booking'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${booking['farmer_name'] ?? 'Farmer'}${tr(' · Rack ')}${booking['rack_code'] ?? ''}',
              style: const TextStyle(
                  fontSize: 14, fontWeight: FontWeight.w700),
            ),
            if (booking['farmer_note']?.toString().isNotEmpty == true) ...[
              const SizedBox(height: 8),
              Text('${tr('Farmer note: ')}${booking['farmer_note']}',
                  style: const TextStyle(
                      fontSize: 14, color: Colors.black54)),
            ],
            const SizedBox(height: 12),
            TextField(
              controller: noteCtrl,
              maxLines: 2,
              decoration: InputDecoration(
                labelText: tr('Your note'),
                hintText: isAccept
                    ? 'e.g. Approved'
                    : 'e.g. Space needed for existing lot',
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
            onPressed: () => Navigator.pop(ctx, true),
            style: ElevatedButton.styleFrom(
              backgroundColor: isAccept
                  ? const Color(0xFF2E7D32)
                  : Colors.red.shade700,
              foregroundColor: Colors.white,
            ),
            child: TX(isAccept ? 'Accept' : 'Reject'),
          ),
        ],
      ),
    );
    final ownerNote = noteCtrl.text.trim();
    noteCtrl.dispose();
    if (confirmed != true || !mounted) return;

    setState(() => _decidingIds.add(id));
    try {
      final res = await WarehouseManagerService.bookingDecision(
        bookingId: id,
        action: action,
        ownerNote: ownerNote,
      );
      if (!mounted) return;
      final data = res['data'] as Map<String, dynamic>?;
      setState(() {
        _decidingIds.remove(id);
        final idx = _bookings.indexWhere((b) {
          final bid = b['id'];
          final bi = bid is int ? bid : int.tryParse(bid?.toString() ?? '');
          return bi == id;
        });
        if (idx >= 0 && data != null) {
          _bookings[idx] = {..._bookings[idx], ...data};
        }

      });
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: TX(res['message']?.toString() ??
              'Booking ${isAccept ? 'accepted' : 'rejected'}.'),
          backgroundColor:
              isAccept ? const Color(0xFF2E7D32) : Colors.red.shade700,
        ),
      );
      await load();
    } catch (e) {
      if (!mounted) return;
      setState(() => _decidingIds.remove(id));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: TX(ApiService.friendlyError(e)),
          backgroundColor: Colors.red.shade700,
        ),
      );
    }
  }

  Future<void> _linkBatchToBooking(int bookingId) async {
    String? selectedBatchId;
    final batchId = await showDialog<String>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Link crop batch'),
          content: CropBatchDropdown(
            warehouse: true,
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
        warehouse: true,
      );
      await load();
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

  Future<void> _updateRack(Map<String, dynamic> rack) async {
    final rackIdRaw = rack['id'];
    final id = rackIdRaw is int
        ? rackIdRaw
        : int.tryParse(rackIdRaw?.toString() ?? '');
    if (id == null) return;

    final code = rack['rack_code']?.toString() ?? '--';
    final currentStatus =
        rack['status']?.toString().toLowerCase() ?? 'empty';
    final notesCtrl = TextEditingController(
      text: rack['notes']?.toString() ?? '',
    );
    var selectedStatus = currentStatus == 'filled' ? 'filled' : 'empty';

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialog) => AlertDialog(
          title: Text(AppStrings.of(context).updateRackStatus),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text('${tr('Rack ')}$code',
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w700)),
              const SizedBox(height: 12),
              Text(AppStrings.of(context).statusLabel,
                  style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w700)),
              const SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: ChoiceChip(
                    label: Text(AppStrings.of(context).empty,
                        style: const TextStyle(fontWeight: FontWeight.w800)),
                    selected: selectedStatus == 'empty',
                    selectedColor: const Color(0xFFE8F5E9),
                    onSelected: (_) =>
                        setDialog(() => selectedStatus = 'empty'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: ChoiceChip(
                    label: Text(AppStrings.of(context).book,
                        style: const TextStyle(fontWeight: FontWeight.w800)),
                    selected: selectedStatus == 'filled',
                    selectedColor: const Color(0xFFFFF3E0),
                    onSelected: (_) =>
                        setDialog(() => selectedStatus = 'filled'),
                  ),
                ),
              ]),
              const SizedBox(height: 12),
              TextField(
                controller: notesCtrl,
                maxLines: 2,
                decoration: InputDecoration(
                  labelText: tr('Notes'),
                  hintText: tr('e.g. Stored wheat'),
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
              onPressed: () => Navigator.pop(ctx, true),
              style: ElevatedButton.styleFrom(
                backgroundColor: _purple,
                foregroundColor: Colors.white,
              ),
              child: Text(AppStrings.of(context).update),
            ),
          ],
        ),
      ),
    );
    final notes = notesCtrl.text.trim();
    notesCtrl.dispose();
    if (confirmed != true || !mounted) return;

    setState(() => _updatingRackIds.add(id));
    try {
      final res = await WarehouseManagerService.updateRack(
        rackId: id,
        status: selectedStatus,
        notes: notes,
      );
      if (!mounted) return;
      setState(() => _updatingRackIds.remove(id));
      final data = res['data'] as Map<String, dynamic>?;
      if (data != null) {
        final idx = _racks.indexWhere((r) {
          final rid = r['id'];
          final ri = rid is int ? rid : int.tryParse(rid?.toString() ?? '');
          return ri == id;
        });
        if (idx >= 0) {
          setState(() => _racks[idx] = {..._racks[idx], ...data});
        }
      }
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: TX(res['message']?.toString() ??
              'Rack status updated.'),
          backgroundColor: const Color(0xFF2E7D32),
        ),
      );
      await load();
    } catch (e) {
      if (!mounted) return;
      setState(() => _updatingRackIds.remove(id));
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: TX(ApiService.friendlyError(e)),
          backgroundColor: Colors.red.shade700,
        ),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    return Column(children: [
      Padding(
        padding: const EdgeInsets.fromLTRB(14, 12, 14, 0),
        child: Row(children: [
          _segmentBtn(0, 'Racks'),
          const SizedBox(width: 10),
          _segmentBtn(1, 'Bookings'),
        ]),
      ),
      Expanded(
        child: _loading
            ? const Center(
                child: CircularProgressIndicator(color: _purple))
            : _error != null
                ? Center(
                    child: Padding(
                      padding: const EdgeInsets.all(32),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const TX('⚠️', style: TextStyle(fontSize: 48)),
                          const SizedBox(height: 12),
                          TX(_error!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                  fontSize: 14, color: Colors.black45)),
                          const SizedBox(height: 16),
                          ElevatedButton.icon(
                            onPressed: load,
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
                  )
                : _segment == 0
                    ? _buildRacksList()
                    : _buildBookingsList(),
      ),
    ]);
  }

  Widget _buildRacksList() {
    if (_racks.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const TX('📦', style: TextStyle(fontSize: 52)),
            const SizedBox(height: 12),
            Text(AppStrings.of(context).noRacksYet,
                style: const TextStyle(
                    fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            const TX('Add racks from the Racks tab',
                style: TextStyle(fontSize: 14, color: Colors.black38)),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: load,
      color: _purple,
      child: ListView.separated(
        padding: const EdgeInsets.all(14),
        itemCount: _racks.length + 1,
        separatorBuilder: (_, __) => const SizedBox(height: 10),
        itemBuilder: (_, i) {
          if (i == 0) {
            return Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(children: [
                const Icon(Icons.shelves, size: 16, color: _purple),
                const SizedBox(width: 6),
                Text('${_racks.length}${tr(' rack')}${_racks.length == 1 ? '' : 's'}',
                    style: const TextStyle(
                        fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: _purple)),
              ]),
            );
          }
          return _rackStatusCard(_racks[i - 1]);
        },
      ),
    );
  }

  Widget _buildBookingsList() {
    if (_bookings.isEmpty) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            const TX('📋', style: TextStyle(fontSize: 52)),
            const SizedBox(height: 12),
            Text(AppStrings.of(context).noBookingRequests,
                style: const TextStyle(
                    fontSize: 16, fontWeight: FontWeight.w700)),
            const SizedBox(height: 6),
            const TX('Farmer requests will appear here',
                style: TextStyle(fontSize: 14, color: Colors.black38)),
          ],
        ),
      );
    }
    return RefreshIndicator(
      onRefresh: load,
      color: _purple,
      child: ListView.separated(
        padding: const EdgeInsets.all(14),
        itemCount: _bookings.length + 1,
        separatorBuilder: (_, __) => const SizedBox(height: 10),
        itemBuilder: (_, i) {
          if (i == 0) {
            final pending = _bookings
                .where((b) =>
                    (b['status']?.toString().toLowerCase() ?? '') == 'pending')
                .length;
            return Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Row(children: [
                const Icon(Icons.pending_actions_rounded,
                    size: 16, color: _purple),
                const SizedBox(width: 6),
                Text(
                  tr('${_bookings.length} booking${_bookings.length == 1 ? '' : 's'}'
                  '${pending > 0 ? ' · $pending pending' : ''}'),
                  style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: _purple),
                ),
              ]),
            );
          }
          return _bookingCard(_bookings[i - 1]);
        },
      ),
    );
  }

  Widget _bookingCard(Map<String, dynamic> booking) {
    final farmer = booking['farmer_name']?.toString() ?? 'Farmer';
    final phone = booking['farmer_phone']?.toString();
    final rackCode = booking['rack_code']?.toString() ?? '--';
    final farmerNote = booking['farmer_note']?.toString() ?? '';
    final ownerNote = booking['owner_note']?.toString() ?? '';
    final status = booking['status']?.toString().toLowerCase() ?? 'pending';
    final isPending = status == 'pending';
    final bookingId = booking['id'];
    final id = bookingId is int
        ? bookingId
        : int.tryParse(bookingId?.toString() ?? '');
    final isDeciding = id != null && _decidingIds.contains(id);
    final batchId = CropJourneyService.batchId(booking);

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
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: _purple.withOpacity(0.12)),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(children: [
            CircleAvatar(
              radius: 20,
              backgroundColor: _purple.withOpacity(0.12),
              child: TX(
                farmer.isNotEmpty ? farmer[0].toUpperCase() : 'F',
                style: const TextStyle(
                    fontWeight: FontWeight.w800, color: _purple),
              ),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  TX(farmer,
                      style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF1A1A2E))),
                  Text('${tr('Rack ')}$rackCode',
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
          if (phone != null && phone.isNotEmpty) ...[
            const SizedBox(height: 10),
            Row(children: [
              const Icon(Icons.phone_rounded,
                  size: 14, color: Color(0xFF2E7D32)),
              const SizedBox(width: 6),
              TX(phone,
                  style: const TextStyle(
                      fontSize: 14,
                      fontWeight: FontWeight.w700,
                      color: Color(0xFF2E7D32))),
            ]),
          ],
          if (farmerNote.isNotEmpty) ...[
            const SizedBox(height: 10),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: const Color(0xFFFFF5F7),
                borderRadius: BorderRadius.circular(10),
              ),
              child: TX('"$farmerNote"',
                  style: const TextStyle(
                      fontSize: 13,
                      fontStyle: FontStyle.italic,
                      color: Colors.black54)),
            ),
          ],
          if (ownerNote.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('${tr('Owner: ')}$ownerNote',
                style: TextStyle(
                    fontSize: 13,
                    color: Colors.grey.shade600,
                    fontWeight: FontWeight.w600)),
          ],
          if (batchId == null && id != null) ...[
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
                style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
          ],
          if (isPending) ...[
            const SizedBox(height: 12),
            Row(children: [
              Expanded(
                child: OutlinedButton(
                  onPressed: isDeciding
                      ? null
                      : () => _decideBooking(booking, 'reject'),
                  style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.red.shade700,
                    side: BorderSide(color: Colors.red.shade300),
                  ),
                  child: isDeciding
                      ? const SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : Text(AppStrings.of(context).reject,
                          style: const TextStyle(fontWeight: FontWeight.w800)),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: ElevatedButton(
                  onPressed: isDeciding
                      ? null
                      : () => _decideBooking(booking, 'accept'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: const Color(0xFF2E7D32),
                    foregroundColor: Colors.white,
                  ),
                  child: Text(AppStrings.of(context).accept,
                      style: const TextStyle(fontWeight: FontWeight.w800)),
                ),
              ),
            ]),
          ],
        ],
      ),
    );
  }

  Widget _rackStatusCard(Map<String, dynamic> rack) {
    final code = rack['rack_code']?.toString() ?? '--';
    final capacity = rack['capacity_tons']?.toString() ?? '--';
    final notes = rack['notes']?.toString() ?? '';
    final status = rack['status']?.toString().toLowerCase() ?? 'unknown';
    final isFilled = status == 'filled';
    final rackIdRaw = rack['id'];
    final id = rackIdRaw is int
        ? rackIdRaw
        : int.tryParse(rackIdRaw?.toString() ?? '');
    final isUpdating = id != null && _updatingRackIds.contains(id);
    final statusColor = isFilled
        ? const Color(0xFFE65100)
        : const Color(0xFF2E7D32);
    final statusBg = isFilled
        ? const Color(0xFFFFF3E0)
        : const Color(0xFFE8F5E9);

    return Material(
      color: Colors.transparent,
      child: InkWell(
        onTap: isUpdating ? null : () => _updateRack(rack),
        borderRadius: BorderRadius.circular(16),
        child: Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withOpacity(0.05),
            blurRadius: 8,
            offset: const Offset(0, 2),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
      Row(children: [
        Container(
          width: 44,
          height: 44,
          decoration: BoxDecoration(
            color: _purple.withOpacity(0.1),
            borderRadius: BorderRadius.circular(12),
          ),
          child: const Icon(Icons.inventory_2_rounded, color: _purple, size: 22),
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TX(code,
                  style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF1A1A2E))),
              const SizedBox(height: 4),
              Text('$capacity${tr(' tons')}',
                  style: const TextStyle(fontSize: 14, color: Colors.black54)),
            ],
          ),
        ),
        isUpdating
            ? const SizedBox(
                width: 22,
                height: 22,
                child: CircularProgressIndicator(
                    strokeWidth: 2, color: _purple),
              )
            : Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
          decoration: BoxDecoration(
            color: statusBg,
            borderRadius: BorderRadius.circular(8),
            border: Border.all(color: statusColor.withOpacity(0.3)),
          ),
          child: TX(
            _rackStatusLabel(status),
            style: TextStyle(
              fontSize: 12,
              fontWeight: FontWeight.w800,
              color: statusColor,
              letterSpacing: 0.5,
            ),
          ),
        ),
      ]),
      if (notes.isNotEmpty) ...[
        const SizedBox(height: 8),
        TX(notes,
            style: const TextStyle(fontSize: 13, color: Colors.black45)),
      ],
      const SizedBox(height: 6),
      TX('Tap to update status',
          style: TextStyle(fontSize: 12, color: Colors.grey.shade500)),
        ],
      ),
    ),
      ),
    );
  }
}

// ── Google Places Autocomplete field ──────────────────────────────────────
class _PlacesLocationField extends StatefulWidget {
  final TextEditingController controller;
  final Color accentColor;
  const _PlacesLocationField({required this.controller,
      this.accentColor = const Color(0xFF2E7D32)});
  @override
  State<_PlacesLocationField> createState() => _PlacesLocationFieldState();
}

class _PlacesLocationFieldState extends State<_PlacesLocationField> {
  final _focus = FocusNode();
  List<Map<String,dynamic>> _sugg = [];
  bool _loading = false;

  @override
  void dispose() { _focus.dispose(); super.dispose(); }

  Future<void> _search(String q) async {
    if (q.length < 3) { setState(() => _sugg = []); return; }
    final key = AppEnv.googlePlacesApiKey;
    if (key.isEmpty) return;
    setState(() => _loading = true);
    try {
      final uri = Uri.https('maps.googleapis.com',
          '/maps/api/place/autocomplete/json', {
        'input': q, 'types': 'establishment|geocode',
        'components': 'country:in', 'key': key,
      });
      final r = await http.get(uri).timeout(const Duration(seconds: 10));
      final j = jsonDecode(r.body) as Map<String,dynamic>;
      final p = (j['predictions'] as List? ?? []).cast<Map<String,dynamic>>();
      if (mounted) setState(() { _sugg = p; _loading = false; });
    } catch (_) {
      if (mounted) setState(() { _sugg = []; _loading = false; });
    }
  }

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      TextFormField(
        controller: widget.controller, focusNode: _focus, onChanged: _search,
        validator: (v) => (v == null || v.isEmpty) ? 'Required' : null,
        decoration: InputDecoration(
          labelText: tr('Warehouse Address / City *'),
          hintText: tr('e.g. MIDC, Pune, Maharashtra'),
          prefixIcon: Icon(Icons.location_on_rounded,
              size: 18, color: widget.accentColor),
          suffixIcon: _loading ? const Padding(padding: EdgeInsets.all(12),
              child: SizedBox(width: 14, height: 14,
                  child: CircularProgressIndicator(strokeWidth: 2))) : null,
          filled: true, fillColor: Colors.white,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: Colors.grey.shade200)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: widget.accentColor, width: 2)),
          labelStyle: const TextStyle(fontSize: 14),
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14))),
      if (_sugg.isNotEmpty)
        Container(margin: const EdgeInsets.only(top: 4),
          decoration: BoxDecoration(color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.10),
                  blurRadius: 8, offset: const Offset(0,3))]),
          child: ListView.separated(
            shrinkWrap: true,
            physics: const NeverScrollableScrollPhysics(),
            itemCount: _sugg.length.clamp(0, 5),
            separatorBuilder: (_, __) => Divider(height: 1, color: Colors.grey.shade100),
            itemBuilder: (_, i) {
              final p = _sugg[i];
              final main = p['structured_formatting']?['main_text'] ?? p['description'] ?? '';
              final sub  = p['structured_formatting']?['secondary_text'] ?? '';
              return ListTile(dense: true,
                leading: Icon(Icons.location_on_rounded, color: widget.accentColor, size: 18),
                title: TX(main.toString(),
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w700)),
                subtitle: sub.toString().isNotEmpty
                    ? TX(sub.toString(),
                        style: const TextStyle(fontSize: 13, color: Color(0xFF78909C))) : null,
                onTap: () {
                  widget.controller.text = p['description']?.toString() ?? main.toString();
                  setState(() => _sugg = []);
                  _focus.unfocus();
                });
            })),
      const SizedBox(height: 8),
    ]);
}

// ═══════════════════════════════════════════════════════════════════════════
//  BOOKINGS PANEL — GET /api/farmers/warehouse/all-bookings/
// ═══════════════════════════════════════════════════════════════════════════
class _WMAllBookingsPanel extends StatefulWidget {
  const _WMAllBookingsPanel({super.key});
  @override State<_WMAllBookingsPanel> createState() => _WMAllBookingsPanelState();
}

class _WMAllBookingsPanelState extends State<_WMAllBookingsPanel>
    with SingleTickerProviderStateMixin {
  static const _purple = Color(0xFFFF385C);
  static const _green  = Color(0xFF2E7D32);
  late TabController _tabs;
  List<Map<String,dynamic>> _all = [];
  List<Map<String,dynamic>> _invitations = [];
  bool _loading = true;
  bool _loadingInvites = true;
  String? _error;
  final Set<int> _deciding = {};

  // Unread chat badge — booking_id -> unread count, refreshed periodically.
  Map<int,int> _unreadChatByBooking = {};
  Timer? _chatUnreadTimer;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 4, vsync: this);
    _tabs.addListener(() {
      if (!mounted) return;
      setState(() {});
      if (_tabs.index == 3) _loadInvitations();
    });
    load();
    _loadInvitations();
    _loadChatUnread();
    _chatUnreadTimer = Timer.periodic(const Duration(seconds: 30), (_) => _loadChatUnread());
  }
  @override void dispose() { _tabs.dispose(); _chatUnreadTimer?.cancel(); super.dispose(); }

  Future<void> _loadChatUnread() async {
    final unread = await ChatService.getNotifications(
        authHeaders: WarehouseManagerService.authHeaders, pageSize: 100, isRead: false);
    if (!mounted) return;
    final counts = <int,int>{};
    for (final n in unread) {
      counts[n.bookingId] = (counts[n.bookingId] ?? 0) + 1;
    }
    setState(() => _unreadChatByBooking = counts);
  }

  Future<void> _loadInvitations() async {
    if (mounted) setState(() => _loadingInvites = true);
    try {
      final list = await WarehouseManagerService.getSentInvitations();
      if (mounted) setState(() { _invitations = list; _loadingInvites = false; });
    } catch (_) {
      if (mounted) setState(() => _loadingInvites = false);
    }
  }

  Future<void> load() async {
    if (mounted) setState(() { _loading = true; _error = null; });
    try {
      final list = await WarehouseManagerService.getAllBookings();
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
  List<Map<String,dynamic>> get _rejected =>
      _all.where((b) => b['status'] == 'rejected').toList();

  Future<void> _sendQuote(Map<String,dynamic> b,
      {required double originalPrice, double? discountedPrice, String priceNote = ''}) async {
    final id = (b['id'] is num) ? (b['id'] as num).toInt() : null;
    if (id == null) return;
    setState(() => _deciding.add(id));
    try {
      final type = b['type']?.toString() ?? 'rack';
      if (type == 'vehicle') {
        await WarehouseManagerService.sendVehicleQuote(
            bookingId: id, originalPrice: originalPrice,
            discountedPrice: discountedPrice, priceNote: priceNote);
      } else {
        await WarehouseManagerService.sendRackQuote(
            bookingId: id, originalPrice: originalPrice,
            discountedPrice: discountedPrice, priceNote: priceNote);
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
            content: TX('Quotation sent to farmer.'),
            backgroundColor: _green, behavior: SnackBarBehavior.floating));
        DiaryService.log(
          category: DiaryCategory.booking,
          title: 'Sent quotation to farmer',
          detail: '₹${discountedPrice ?? originalPrice} for ${b['rack_code'] ?? b['vehicle_number'] ?? ''}',
        );
        load();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: TX(ApiService.friendlyError(e)),
          backgroundColor: Colors.red));
      }
    } finally {
      if (mounted) setState(() => _deciding.remove(id));
    }
  }

  void _showQuoteSheet(Map<String,dynamic> b) {
    final originalCtrl = TextEditingController();
    final discountCtrl = TextEditingController();
    final noteCtrl = TextEditingController();
    showModalBottomSheet(
      context: context, isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => Padding(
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
                const Icon(Icons.request_quote_rounded, color: _purple),
                const SizedBox(width: 8),
                const Expanded(child: TX('Send Quotation',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900,
                        color: _purple))),
                IconButton(icon: const Icon(Icons.close_rounded),
                    onPressed: () => Navigator.pop(ctx)),
              ]),
              const SizedBox(height: 12),
              const TX('Original price (₹)', style: TextStyle(fontSize: 14,
                  fontWeight: FontWeight.w700, color: Colors.black54)),
              const SizedBox(height: 6),
              TextField(
                controller: originalCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  hintText: tr('e.g. 15750'),
                  isDense: true,
                  prefixText: '₹ ',
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  filled: true, fillColor: const Color(0xFFF5F5F5),
                ),
              ),
              const SizedBox(height: 12),
              const TX('Discounted price (₹) — optional', style: TextStyle(fontSize: 14,
                  fontWeight: FontWeight.w700, color: Colors.black54)),
              const SizedBox(height: 6),
              TextField(
                controller: discountCtrl,
                keyboardType: const TextInputType.numberWithOptions(decimal: true),
                decoration: InputDecoration(
                  hintText: tr('e.g. 14200'),
                  isDense: true,
                  prefixText: '₹ ',
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  filled: true, fillColor: const Color(0xFFF5F5F5),
                ),
              ),
              const SizedBox(height: 12),
              const TX('Note to farmer — optional', style: TextStyle(fontSize: 14,
                  fontWeight: FontWeight.w700, color: Colors.black54)),
              const SizedBox(height: 6),
              TextField(
                controller: noteCtrl,
                maxLines: 2,
                decoration: InputDecoration(
                  hintText: tr('e.g. 10% discount for 14+ day bookings'),
                  isDense: true,
                  contentPadding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
                  border: OutlineInputBorder(borderRadius: BorderRadius.circular(10)),
                  filled: true, fillColor: const Color(0xFFF5F5F5),
                ),
              ),
              const SizedBox(height: 16),
              SizedBox(width: double.infinity, child: ElevatedButton(
                onPressed: () {
                  final original = double.tryParse(originalCtrl.text.trim());
                  if (original == null || original <= 0) {
                    ScaffoldMessenger.of(ctx).showSnackBar(const SnackBar(
                        content: TX('Enter a valid original price.'),
                        backgroundColor: Colors.red));
                    return;
                  }
                  final discounted = double.tryParse(discountCtrl.text.trim());
                  Navigator.pop(ctx);
                  _sendQuote(b, originalPrice: original,
                      discountedPrice: discounted, priceNote: noteCtrl.text.trim());
                },
                style: ElevatedButton.styleFrom(backgroundColor: _purple,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 14),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
                child: const TX('Send Quotation',
                    style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900)))),
            ]),
          ),
        ),
      ),
    );
  }

  Future<void> _decide(Map<String,dynamic> b, String action) async {
    final id = (b['id'] is num) ? (b['id'] as num).toInt() : null;
    if (id == null) return;
    setState(() => _deciding.add(id));
    try {
      final type = b['type']?.toString() ?? 'rack';
      if (type == 'vehicle') {
        // The vehicle-booking decision endpoint expects "accepted"/"rejected"
        // (unlike the rack endpoint's "accept"/"reject" — different API).
        final vehicleStatus = action == 'accept' ? 'accepted' : 'rejected';
        await WarehouseManagerService.decideVehicleBooking(
            bookingId: id,
            status: vehicleStatus,
            providerNote: action == 'accept'
                ? 'Approved! The vehicle will arrive on time.'
                : 'Not available');
        if (action == 'accept') {
          final batchId = CropJourneyService.batchId(b);
          if (batchId == null) {
            throw Exception(
                'Booking accepted, but the response did not include a crop batch ID.');
          }
          try {
            await CropJourneyService.assignTransport(
              batchId: batchId,
              payload: {'vehicle_booking_id': id},
            );
          } catch (e) {
            throw Exception(
                'Booking accepted, but transport assignment failed: ${ApiService.friendlyError(e)}');
          }
        }
      } else {
        await WarehouseManagerService.decideRackBookingEnhanced(
            bookingId: id, action: action);
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
            content: TX(action == 'accept' ? 'Booking accepted!' : 'Booking rejected.'),
            backgroundColor: action == 'accept' ? _green : Colors.red.shade700,
            behavior: SnackBarBehavior.floating));
        DiaryService.log(
          category: DiaryCategory.booking,
          title: action == 'accept' ? 'Booking confirmed' : 'Booking rejected',
          detail: '${b['farmer_name'] ?? 'Farmer'} — ${b['rack_code'] ?? b['vehicle_number'] ?? ''}',
        );
        load();
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(
          content: TX(ApiService.friendlyError(e)),
          backgroundColor: Colors.red));
      }
    } finally {
      if (mounted) setState(() => _deciding.remove(id));
    }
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
      ElevatedButton(onPressed: load,
          style: ElevatedButton.styleFrom(
              backgroundColor: _purple, foregroundColor: Colors.white),
          child: const TX('Retry')),
    ]));
    }

    return Column(children: [
      Container(
        color: Colors.white,
        padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
        child: SingleChildScrollView(scrollDirection: Axis.horizontal, child: Row(children: [
          _bookingTabPill(0, 'PENDING REQUESTS (${_pending.length})', Colors.red.shade400),
          const SizedBox(width: 8),
          _bookingTabPill(1, 'CONFIRMED (${_accepted.length})', _green),
          const SizedBox(width: 8),
          _bookingTabPill(2, 'DECLINED (${_rejected.length})', Colors.grey.shade600),
          const SizedBox(width: 8),
          _bookingTabPill(3, 'SENT INVITES (${_invitations.length})', _purple),
        ])),
      ),
      Expanded(child: TabBarView(controller: _tabs, children: [
        _list(_pending, showActions: true),
        _list(_accepted),
        _list(_rejected),
        _invitationsList(),
      ])),
    ]);
  }

  Widget _invitationsList() {
    if (_loadingInvites) return const Center(child: CircularProgressIndicator(strokeWidth: 2));
    if (_invitations.isEmpty) {
      return Center(child: Padding(padding: const EdgeInsets.all(24),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          Icon(Icons.mail_outline_rounded, color: Colors.grey.shade400, size: 32),
          const SizedBox(height: 8),
          TX('No invitations sent yet', style: TextStyle(color: Colors.grey.shade500, fontSize: 14)),
        ]),
      ));
    }
    return RefreshIndicator(
      onRefresh: _loadInvitations,
      child: ListView.builder(
        padding: const EdgeInsets.all(14),
        itemCount: _invitations.length,
        itemBuilder: (_, i) {
          final inv = _invitations[i];
          final status = inv['status']?.toString() ?? 'pending';
          final statusColor = status == 'accepted' ? _green
              : status == 'declined' ? Colors.grey.shade500 : Colors.orange;
          return Container(
            margin: const EdgeInsets.only(bottom: 12),
            padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16),
                boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 8, offset: const Offset(0, 3))]),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Expanded(child: TX(inv['farmer_name']?.toString() ?? 'Farmer',
                    style: const TextStyle(fontSize: 14, fontWeight: FontWeight.w800))),
                Container(padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 4),
                    decoration: BoxDecoration(color: statusColor.withOpacity(0.12), borderRadius: BorderRadius.circular(20)),
                    child: TX(status.toUpperCase(), style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w800, color: statusColor))),
              ]),
              const SizedBox(height: 4),
              Text('${tr('Rack ')}${inv['rack_code'] ?? ''}', style: const TextStyle(fontSize: 12.5, color: Colors.black54)),
              if ((inv['message']?.toString() ?? '').isNotEmpty)
                Padding(padding: const EdgeInsets.only(top: 6),
                    child: TX(inv['message'].toString(),
                        style: const TextStyle(fontSize: 12.5, fontStyle: FontStyle.italic, color: Colors.black45))),
            ]),
          );
        },
      ),
    );
  }

  Widget _bookingTabPill(int index, String label, Color activeColor) {
    final active = _tabs.index == index;
    return GestureDetector(
      onTap: () => setState(() => _tabs.index = index),
      child: Container(
        padding: const EdgeInsets.symmetric(vertical: 9, horizontal: 14),
        decoration: BoxDecoration(
          color: active ? activeColor : const Color(0xFFFFF0F3),
          borderRadius: BorderRadius.circular(20),
        ),
        child: TX(label, textAlign: TextAlign.center,
            style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900,
                color: active ? Colors.white : Colors.black45)),
      ),
    );
  }

  Widget _list(List<Map<String,dynamic>> items, {bool showActions = false}) {
    if (items.isEmpty) {
      return Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
      const TX('📋', style: TextStyle(fontSize: 36)),
      const SizedBox(height: 8),
      TX(showActions ? 'No pending requests' : 'Nothing here',
          style: const TextStyle(fontSize: 14, color: Colors.black45)),
    ]));
    }
    return RefreshIndicator(onRefresh: load, color: _purple,
      child: ListView.builder(padding: const EdgeInsets.all(14),
        itemCount: items.length,
        itemBuilder: (_, i) => _card(items[i], showActions)));
  }

  Widget _card(Map<String,dynamic> b, bool showActions) {
    final type      = b['type']?.toString() ?? 'rack';
    final isVehicle = type == 'vehicle';
    final id        = (b['id'] is num) ? (b['id'] as num).toInt() : 0;
    final deciding  = _deciding.contains(id);
    final farmer    = b['farmer_name']?.toString() ?? 'Farmer';
    final status    = b['status']?.toString() ?? 'pending';
    final title     = isVehicle
        ? (b['vehicle_number']?.toString() ?? '—')
        : (b['rack_code']?.toString()      ?? '—');
    final note      = b['farmer_note']?.toString() ?? '';
    final cropName  = b['crop_name']?.toString() ?? '';
    final quantityTons = b['quantity_tons'];
    final startDate = b['start_date']?.toString();
    final endDate   = b['end_date']?.toString();
    final durationDays = b['duration_days']; // older bookings without start/end
    final distanceKm   = b['distance_km'];
    final date      = b['booking_date']?.toString() ?? '';
    final from      = b['start_time']?.toString()  ?? '';
    final to        = b['end_time']?.toString()    ?? '';
    final originalPrice   = b['original_price'];
    final discountedPrice = b['discounted_price'];
    final finalPrice      = b['final_price'];
    final statusColor = status == 'accepted' ? _green
        : status == 'rejected'  ? Colors.red.shade700
        : status == 'quoted'    ? _purple
        : status == 'awaiting_confirmation' ? const Color(0xFF1565C0)
        : const Color(0xFFFF8F00);
    final statusLabel = status == 'awaiting_confirmation'
        ? 'CONFIRM BOOKING' : status.toUpperCase().replaceAll('_', ' ');

    return Container(
      margin: const EdgeInsets.only(bottom: 12),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(18),
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 10, offset: const Offset(0, 3))],
      ),
      child: Padding(padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            Container(width: 40, height: 40,
              decoration: BoxDecoration(color: _purple.withOpacity(0.10),
                  borderRadius: BorderRadius.circular(10)),
              child: Icon(isVehicle ? Icons.local_shipping_rounded
                  : Icons.warehouse_rounded, color: _purple, size: 20)),
            const SizedBox(width: 10),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Row(children: [
                Container(padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                  decoration: BoxDecoration(
                    color: (isVehicle ? Colors.blue : _green).withOpacity(0.10),
                    borderRadius: BorderRadius.circular(20)),
                  child: TX(isVehicle ? 'VEHICLE PICKUP' : 'STORAGE RACK',
                      style: TextStyle(fontSize: 10.5, fontWeight: FontWeight.w900,
                          color: isVehicle ? Colors.blue : _green))),
                const SizedBox(width: 6),
                Expanded(child: TX(title, overflow: TextOverflow.ellipsis, style: const TextStyle(
                    fontSize: 15, fontWeight: FontWeight.w900))),
              ]),
              TX(farmer, style: const TextStyle(fontSize: 13, color: Colors.black54)),
            ])),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
              decoration: BoxDecoration(color: statusColor.withOpacity(0.10),
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(color: statusColor.withOpacity(0.3))),
              child: TX(statusLabel,
                  style: TextStyle(fontSize: 11, fontWeight: FontWeight.w900,
                      color: statusColor))),
          ]),
          if (cropName.isNotEmpty || quantityTons != null || startDate != null || durationDays != null || distanceKm != null) ...[
            const SizedBox(height: 6),
            Wrap(spacing: 10, runSpacing: 2, children: [
              if (cropName.isNotEmpty)
                TX('🌾 $cropName', style: const TextStyle(fontSize: 13, color: Colors.black54)),
              if (quantityTons != null)
                Text('$quantityTons${tr(' tons')}', style: const TextStyle(fontSize: 13, color: Colors.black54)),
              if (startDate != null && endDate != null)
                TX('📅 $startDate → $endDate', style: const TextStyle(fontSize: 13, color: Colors.black54))
              else if (durationDays != null)
                Text('$durationDays${tr(' days')}', style: const TextStyle(fontSize: 13, color: Colors.black54)),
              if (distanceKm != null)
                Text('$distanceKm${tr(' km away')}', style: const TextStyle(fontSize: 13, color: Colors.black54)),
            ]),
          ],
          if (date.isNotEmpty || from.isNotEmpty) ...[
            const SizedBox(height: 6),
            TX([if (date.isNotEmpty) date,
                  if (from.isNotEmpty) '$from – $to'].join('  ·  '),
                style: const TextStyle(fontSize: 13, color: Colors.black45)),
          ],
          if (note.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text('${tr('Note: ')}$note',
                style: const TextStyle(fontSize: 13, color: Colors.black45)),
          ],
          if (originalPrice != null) ...[
            const SizedBox(height: 8),
            Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
              decoration: BoxDecoration(color: _purple.withOpacity(0.06),
                  borderRadius: BorderRadius.circular(8)),
              child: Row(children: [
                const Icon(Icons.currency_rupee_rounded, size: 13, color: _purple),
                const SizedBox(width: 6),
                if (discountedPrice != null) ...[
                  TX('₹$originalPrice', style: const TextStyle(fontSize: 13,
                      color: Colors.black38, decoration: TextDecoration.lineThrough)),
                  const SizedBox(width: 6),
                  Text('₹$discountedPrice${tr(' quoted')}', style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w900, color: _purple)),
                ] else
                  Text('₹$originalPrice${tr(' quoted')}', style: const TextStyle(
                      fontSize: 14, fontWeight: FontWeight.w900, color: _purple)),
                if (finalPrice != null && status == 'awaiting_confirmation') ...[
                  const SizedBox(width: 8),
                  Text('${tr('· farmer booked at ₹')}$finalPrice', style: TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w700, color: Colors.blue.shade700)),
                ],
              ])),
          ],
          // Step 2 — send a quote (only while pending, no quote sent yet)
          if (showActions && status == 'pending') ...[
            const SizedBox(height: 12),
            SizedBox(width: double.infinity, child: ElevatedButton.icon(
              onPressed: deciding ? null : () => _showQuoteSheet(b),
              icon: const Icon(Icons.request_quote_rounded, size: 16),
              label: const TX('Send Quotation',
                  style: TextStyle(fontWeight: FontWeight.w900, fontSize: 14)),
              style: ElevatedButton.styleFrom(
                  backgroundColor: _purple, foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 10),
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(10))))),
          ],
          // Waiting on the farmer's response to a quote — nothing to do yet
          if (status == 'quoted') ...[
            const SizedBox(height: 10),
            Container(width: double.infinity, padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(color: _purple.withOpacity(0.06),
                  borderRadius: BorderRadius.circular(10)),
              child: const Row(children: [
                Icon(Icons.hourglass_top_rounded, size: 15, color: _purple),
                SizedBox(width: 8),
                Expanded(child: TX('Waiting for the farmer to respond to your quote.',
                    style: TextStyle(fontSize: 13, fontWeight: FontWeight.w700, color: _purple))),
              ])),
          ],
          // Step 4 — final accept/reject, once the farmer has said "book"
          if (showActions && status == 'awaiting_confirmation') ...[
            const SizedBox(height: 12),
            Row(children: [
              Expanded(child: OutlinedButton(
                onPressed: deciding ? null : () => _decide(b, 'reject'),
                style: OutlinedButton.styleFrom(
                    foregroundColor: Colors.red.shade700,
                    side: BorderSide(color: Colors.red.shade300),
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10))),
                child: const TX('Reject',
                    style: TextStyle(fontWeight: FontWeight.w800, fontSize: 14)))),
              const SizedBox(width: 10),
              Expanded(flex: 2, child: ElevatedButton(
                onPressed: deciding ? null : () => _decide(b, 'accept'),
                style: ElevatedButton.styleFrom(
                    backgroundColor: _green, foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(vertical: 10),
                    shape: RoundedRectangleBorder(
                        borderRadius: BorderRadius.circular(10))),
                child: deciding
                    ? const SizedBox(width: 18, height: 18,
                        child: CircularProgressIndicator(
                            strokeWidth: 2, color: Colors.white))
                    : const TX('Confirm Booking',
                        style: TextStyle(fontWeight: FontWeight.w900, fontSize: 14)))),
            ]),
          ],
          // Chat — only for accepted (CONFIRMED) RACK bookings; chat is
          // scoped to WarehouseRackBooking, vehicle bookings have no room.
          if (status == 'accepted' && !isVehicle) ...[
            const SizedBox(height: 10),
            Stack(clipBehavior: Clip.none, children: [
              SizedBox(width: double.infinity, child: OutlinedButton.icon(
                onPressed: () => _openChat(b),
                icon: const Icon(Icons.chat_bubble_outline_rounded, size: 17),
                label: Text('${tr('Chat with ')}$farmer', overflow: TextOverflow.ellipsis),
                style: OutlinedButton.styleFrom(
                    foregroundColor: _purple,
                    side: const BorderSide(color: _purple),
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

  void _openChat(Map<String,dynamic> b) {
    final id = (b['id'] is num) ? (b['id'] as num).toInt() : null;
    if (id == null) return;
    Navigator.of(context).push(MaterialPageRoute(builder: (_) => ChatThreadScreen(
      bookingId: id,
      myRole: 'warehouse',
      otherPartyLabel: b['farmer_name']?.toString(),
      authHeaders: WarehouseManagerService.authHeaders,
    ))).then((_) => _loadChatUnread());
  }
}

// ═══════════════════════════════════════════════════════════════════════════
//  PRICING PANEL — GET+PUT /api/farmers/warehouse/pricing/
// ═══════════════════════════════════════════════════════════════════════════
class _WMPricingPanel extends StatefulWidget {
  const _WMPricingPanel();
  @override State<_WMPricingPanel> createState() => _WMPricingPanelState();
}

class _WMPricingPanelState extends State<_WMPricingPanel> {
  static const _purple = Color(0xFFFF385C);
  static const _green  = Color(0xFF2E7D32);

  final _baseCtrl  = TextEditingController();
  final _coldCtrl  = TextEditingController();
  final _minCtrl   = TextEditingController();
  final _maxCtrl   = TextEditingController();

  // 4 distance slabs
  final List<List<TextEditingController>> _slabs = List.generate(4,
      (_) => [TextEditingController(), TextEditingController(), TextEditingController()]);

  bool _loading = true;
  bool _saving  = false;
  String? _error;
  String? _success;

  static const _defaultSlabs = [
    ['0', '10', '0'], ['11', '25', '1'], ['26', '50', '2'], ['51', '100', '4'],
  ];

  @override
  void initState() {
    super.initState();
    for (int i = 0; i < 4; i++) {
      _slabs[i][0].text = _defaultSlabs[i][0];
      _slabs[i][1].text = _defaultSlabs[i][1];
      _slabs[i][2].text = _defaultSlabs[i][2];
    }
    _load();
  }

  @override
  void dispose() {
    _baseCtrl.dispose(); _coldCtrl.dispose();
    _minCtrl.dispose();  _maxCtrl.dispose();
    for (final row in _slabs) { for (final c in row) {
      c.dispose();
    } }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final data = await WarehouseManagerService.getPricing();
      _baseCtrl.text = (data['base_rate_per_ton_per_day'] ?? '').toString();
      _coldCtrl.text = (data['cold_premium_per_ton_per_day'] ?? '').toString();
      _minCtrl.text  = (data['min_storage_days'] ?? '').toString();
      _maxCtrl.text  = (data['max_distance_km'] ?? '').toString();
      final slabs = data['distance_slabs'];
      if (slabs is List) {
        for (int i = 0; i < slabs.length && i < 4; i++) {
          final s = slabs[i] as Map;
          _slabs[i][0].text = (s['from_km']   ?? '').toString();
          _slabs[i][1].text = (s['to_km']     ?? '').toString();
          _slabs[i][2].text = (s['surcharge'] ?? '').toString();
        }
      }
      if (mounted) setState(() => _loading = false);
    } catch (_) {
      if (mounted) setState(() => _loading = false);
    }
  }

  Future<void> _save() async {
    setState(() { _saving = true; _error = null; _success = null; });
    try {
      // Checked here (and sent in the exact shapes the backend accepts)
      // because a rejected PUT saves NOTHING — not even the base rate — and
      // a warehouse without saved pricing makes the server refuse every
      // farmer's quotation request that includes a distance.
      final base = double.tryParse(_baseCtrl.text.trim());
      if (base == null || base <= 0) {
        throw ServerMessageException('Enter a base rate greater than 0.');
      }
      final cold = double.tryParse(_coldCtrl.text.trim()) ?? 0;
      final minDays = int.tryParse(_minCtrl.text.trim()) ?? 1;
      final maxKm = int.tryParse(_maxCtrl.text.trim()) ?? 100;

      // Only rows the owner actually filled in. A blank row used to be sent
      // as {0, 0, 0}, which the server rejects as overlapping every real
      // slab that starts at 0.
      final slabs = <Map<String, dynamic>>[];
      for (int i = 0; i < _slabs.length; i++) {
        final f = _slabs[i][0].text.trim();
        final t = _slabs[i][1].text.trim();
        final s = _slabs[i][2].text.trim();
        if (f.isEmpty && t.isEmpty && s.isEmpty) continue;
        // The server stores whole kilometres; "12.5" is rejected outright.
        final from = int.tryParse(f);
        final to = int.tryParse(t);
        final sur = double.tryParse(s.isEmpty ? '0' : s);
        if (from == null || to == null || sur == null || sur < 0) {
          throw ServerMessageException(
              'Slab ${i + 1}: use whole numbers for From/To km and a number for the surcharge.');
        }
        if (to < from) {
          throw ServerMessageException(
              'Slab ${i + 1}: "To km" must be the same as or larger than "From km".');
        }
        slabs.add({
          'from_km': from, 'to_km': to,
          'surcharge': double.parse(sur.toStringAsFixed(2)),
        });
      }
      // No slabs entered at all -> one flat slab over the whole served
      // range, so every distance up to the maximum is priced (an empty
      // list makes the server refuse any request that has a distance).
      if (slabs.isEmpty) {
        slabs.add({'from_km': 0, 'to_km': maxKm, 'surcharge': 0.0});
      }
      slabs.sort((a, b) => (a['from_km'] as int).compareTo(b['from_km'] as int));
      for (int i = 1; i < slabs.length; i++) {
        if ((slabs[i]['from_km'] as int) <= (slabs[i - 1]['to_km'] as int)) {
          throw ServerMessageException(
              'Distance slabs overlap: ${slabs[i - 1]['from_km']}-${slabs[i - 1]['to_km']} km and '
              '${slabs[i]['from_km']}-${slabs[i]['to_km']} km. Each slab must start after the previous one ends.');
        }
      }

      final payload = {
        'base_rate_per_ton_per_day':    double.parse(base.toStringAsFixed(2)),
        'cold_premium_per_ton_per_day': double.parse(cold.toStringAsFixed(2)),
        'min_storage_days':             minDays,
        'max_distance_km':              maxKm,
        'distance_slabs':               slabs,
      };
      await WarehouseManagerService.savePricing(payload);

      // Distances inside the served range that no slab covers get no
      // automatic estimate — say so, rather than letting it surprise the owner.
      String? coverage;
      var covered = 0; // first km not yet covered
      for (final s in slabs) {
        if ((s['from_km'] as int) > covered) { coverage = 'Distances from $covered km up to ${(s['from_km'] as int) - 1} km are not covered by any slab.'; break; }
        if ((s['to_km'] as int) + 1 > covered) covered = (s['to_km'] as int) + 1;
      }
      if (coverage == null && covered <= maxKm) {
        coverage = 'Distances from $covered km up to $maxKm km are not covered by any slab.';
      }
      if (mounted) {
        setState(() {
          _saving = false;
          _success = coverage == null
              ? 'Pricing saved!'
              : 'Pricing saved. Note: $coverage Farmers asking from those distances will still reach you, but without an automatic price estimate.';
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
        _saving = false; _error = ApiService.friendlyError(e); });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_loading) return const Center(child: CircularProgressIndicator(color: _purple));
    return SingleChildScrollView(
      padding: const EdgeInsets.all(16),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Icon(Icons.currency_rupee_rounded, color: _purple, size: 22),
          const SizedBox(width: 8),
          const Expanded(child: TX('Storage Pricing', style: TextStyle(
              fontSize: 16, fontWeight: FontWeight.w900, color: Color(0xFF1A1A2E)))),
          TextButton.icon(onPressed: _load,
              icon: const Icon(Icons.refresh_rounded, size: 16, color: _purple),
              label: const TX('Reload', style: TextStyle(color: _purple))),
        ]),
        const SizedBox(height: 4),
        const TX('Farmers see a price estimate before booking.',
            style: TextStyle(fontSize: 14, color: Colors.black45)),
        const SizedBox(height: 20),
        _label('Base Rate (₹ per ton per day)'),
        _field(_baseCtrl, 'e.g. 5.00', Icons.warehouse_rounded),
        const SizedBox(height: 14),
        _label('Cold Storage Premium (₹ per ton per day)'),
        _field(_coldCtrl, 'e.g. 2.00  (0 if not cold)', Icons.ac_unit_rounded),
        const SizedBox(height: 14),
        _label('Minimum Storage Days'),
        _field(_minCtrl, 'e.g. 3', Icons.calendar_today_rounded,
            type: TextInputType.number),
        const SizedBox(height: 14),
        _label('Maximum Distance Served (km)'),
        _field(_maxCtrl, 'e.g. 75', Icons.social_distance_rounded,
            type: TextInputType.number),
        const SizedBox(height: 20),
        const TX('Distance Surcharges', style: TextStyle(fontSize: 15,
            fontWeight: FontWeight.w900, color: Color(0xFF1A1A2E))),
        const SizedBox(height: 4),
        const TX('Extra ₹ per ton per day by distance.',
            style: TextStyle(fontSize: 13, color: Colors.black45)),
        const SizedBox(height: 10),
        Container(
          decoration: BoxDecoration(color: Colors.white,
              borderRadius: BorderRadius.circular(12),
              boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.04), blurRadius: 6)]),
          child: Column(children: [
            const Padding(padding: EdgeInsets.fromLTRB(14, 10, 14, 6),
              child: Row(children: [
                Expanded(flex: 2, child: TX('From km',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800,
                        color: Colors.black45))),
                Expanded(flex: 2, child: TX('To km',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800,
                        color: Colors.black45))),
                Expanded(flex: 3, child: TX('Surcharge ₹',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w800,
                        color: Colors.black45))),
              ])),
            const Divider(height: 1),
            ...List.generate(4, (i) => Padding(
              padding: const EdgeInsets.fromLTRB(14, 8, 14, 8),
              child: Row(children: [
                Expanded(flex: 2, child: _slabField(_slabs[i][0])),
                const SizedBox(width: 8),
                Expanded(flex: 2, child: _slabField(_slabs[i][1])),
                const SizedBox(width: 8),
                Expanded(flex: 3, child: _slabField(_slabs[i][2], hint: tr('₹/ton/day'))),
              ]))),
          ]),
        ),
        const SizedBox(height: 20),
        if (_error != null)
          Container(margin: const EdgeInsets.only(bottom: 12), padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: Colors.red.shade50,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.red.shade200)),
            child: TX(_error!,
                style: TextStyle(fontSize: 14, color: Colors.red.shade800))),
        if (_success != null)
          Container(margin: const EdgeInsets.only(bottom: 12), padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(color: Colors.green.shade50,
                borderRadius: BorderRadius.circular(10),
                border: Border.all(color: Colors.green.shade200)),
            child: Row(children: [
              Icon(Icons.check_circle_rounded, color: Colors.green.shade700, size: 16),
              const SizedBox(width: 8),
              TX(_success!, style: TextStyle(fontSize: 14,
                  color: Colors.green.shade800, fontWeight: FontWeight.w700)),
            ])),
        SizedBox(width: double.infinity, child: ElevatedButton(
          onPressed: _saving ? null : _save,
          style: ElevatedButton.styleFrom(backgroundColor: _purple,
              foregroundColor: Colors.white,
              padding: const EdgeInsets.symmetric(vertical: 14),
              shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
          child: _saving
              ? const SizedBox(width: 20, height: 20,
                  child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
              : const TX('Save Pricing',
                  style: TextStyle(fontSize: 15, fontWeight: FontWeight.w900)))),
        const SizedBox(height: 24),
      ]),
    );
  }

  Widget _label(String t) => Padding(padding: const EdgeInsets.only(bottom: 6),
      child: TX(t, style: const TextStyle(fontSize: 14,
          fontWeight: FontWeight.w800, color: Color(0xFF1A1A2E))));

  Widget _field(TextEditingController c, String hint, IconData icon,
      {TextInputType type = const TextInputType.numberWithOptions(decimal: true)}) =>
    TextField(controller: c, keyboardType: type,
      decoration: InputDecoration(labelText: hint,
          prefixIcon: Icon(icon, size: 18, color: _purple),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          filled: true, fillColor: Colors.white,
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12)));

  Widget _slabField(TextEditingController c, {String? hint}) =>
    TextField(controller: c,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      style: const TextStyle(fontSize: 14),
      decoration: InputDecoration(hintText: hint ?? '',
          hintStyle: const TextStyle(fontSize: 13),
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(8)),
          filled: true, fillColor: Colors.grey.shade50, isDense: true,
          contentPadding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10)));
}
