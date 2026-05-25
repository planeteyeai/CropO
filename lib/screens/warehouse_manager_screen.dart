import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;
import '../config/app_env.dart';
import '../constants/app_constants.dart';
import '../services/api_service.dart';

enum WMView { roleChoice, register, login, dashboard }

class WarehouseManagerScreen extends StatefulWidget {
  final VoidCallback onBack;
  final WMView startView;
  const WarehouseManagerScreen({super.key, required this.onBack,
      this.startView = WMView.roleChoice});
  @override
  State<WarehouseManagerScreen> createState() => _WarehouseManagerScreenState();
}

class _WarehouseManagerScreenState extends State<WarehouseManagerScreen> {
  late WMView _view;
  Map<String,dynamic>? _profile;

  @override
  void initState() {
    super.initState();
    _view = widget.startView;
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
        onLogout: () { WarehouseManagerService.logout();
            setState(() { _profile = null; _view = WMView.roleChoice; }); }),
  };
}

// ── Role choice ───────────────────────────────────────────────────────────
class _RoleChoiceView extends StatelessWidget {
  final VoidCallback onRegister, onLogin, onBack;
  const _RoleChoiceView({required this.onRegister, required this.onLogin, required this.onBack});

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFFF3F0FF),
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
            gradient: const LinearGradient(colors: [Color(0xFF6A1B9A), Color(0xFF9C27B0)]),
            borderRadius: BorderRadius.circular(28),
            boxShadow: [BoxShadow(color: const Color(0xFF9C27B0).withOpacity(0.3),
                blurRadius: 20, offset: const Offset(0,8))]),
          child: const Icon(Icons.warehouse_rounded, size: 54, color: Colors.white)),
        const SizedBox(height: 24),
        const Text('Warehouse Manager', style: TextStyle(
            fontSize: 26, fontWeight: FontWeight.w900, color: Color(0xFF1A1A2E))),
        const SizedBox(height: 8),
        const Text('Store and manage crops from nearby farmers.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: Color(0xFF7E8A9A), height: 1.5)),
        const Spacer(),
        SizedBox(width: double.infinity,
          child: ElevatedButton(onPressed: onRegister,
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF7B1FA2),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 18),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
            child: const Text('Register Warehouse',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)))),
        const SizedBox(height: 12),
        SizedBox(width: double.infinity,
          child: OutlinedButton(onPressed: onLogin,
            style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFF7B1FA2),
                side: const BorderSide(color: Color(0xFF7B1FA2), width: 2),
                padding: const EdgeInsets.symmetric(vertical: 18),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
            child: const Text('Login to Dashboard',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)))),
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
  final _certCtrl  = TextEditingController();
  String _storageType = 'normal';
  bool _loading = false, _obscure = true;
  String? _error;

  @override
  void dispose() {
    for (final c in [_userCtrl,_nameCtrl,_capCtrl,_locCtrl,_phoneCtrl,
                     _emailCtrl,_passCtrl,_licCtrl,_certCtrl]) c.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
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
        certificationDetails: _certCtrl.text.trim(),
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
      setState(() { _loading = false;
        _error = e.toString().replaceAll(RegExp(r'^[A-Za-z]+Exception:\s*'), ''); });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFFF3F0FF),
    appBar: AppBar(backgroundColor: const Color(0xFF7B1FA2), foregroundColor: Colors.white,
        title: const Text('Register Warehouse', style: TextStyle(fontWeight: FontWeight.w800)),
        leading: IconButton(icon: const Icon(Icons.arrow_back_rounded), onPressed: widget.onBack),
        elevation: 0),
    body: Form(key: _formKey,
      child: ListView(padding: const EdgeInsets.all(20), children: [
        _sec('🔐 Account Credentials'),
        _f(_userCtrl, 'Username *', Icons.account_circle_rounded,
            hint: 'e.g. pune_warehouse_01',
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
            keyboard: TextInputType.number, hint: 'e.g. 500.00'),
        _sec('📋 Storage Type'),
        _storagePicker(),
        _sec('📍 Location'),
        _PlacesLocationField(controller: _locCtrl, accentColor: const Color(0xFF7B1FA2)),
        _sec('📞 Contact'),
        _f(_phoneCtrl, 'Phone Number *', Icons.phone_rounded,
            keyboard: TextInputType.phone,
            validator: (v) => (v?.length ?? 0) < 10 ? 'Invalid phone' : null),
        _f(_emailCtrl, 'Email Address', Icons.email_rounded,
            keyboard: TextInputType.emailAddress),
        _sec('📄 License & Certification'),
        _f(_licCtrl, 'License / Registration Number *', Icons.badge_rounded,
            validator: (v) => v!.isEmpty ? 'Required' : null),
        _f(_certCtrl, 'Certification Details', Icons.verified_rounded, maxLines: 3),
        if (_error != null) ...[
          const SizedBox(height: 12),
          Container(padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: Colors.red.shade50,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.red.shade200)),
            child: Text(_error!, style: TextStyle(color: Colors.red.shade700))),
        ],
        const SizedBox(height: 24),
        SizedBox(width: double.infinity,
          child: ElevatedButton(
            onPressed: _loading ? null : _submit,
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF7B1FA2),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 18),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
            child: _loading
                ? const CircularProgressIndicator(color: Colors.white, strokeWidth: 2)
                : const Text('Register Warehouse',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)))),
        const SizedBox(height: 40),
      ])),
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
                  ? const Color(0xFF7B1FA2).withOpacity(0.12) : Colors.white,
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                  color: _storageType == rec.$1
                      ? const Color(0xFF7B1FA2) : Colors.grey.shade200, width: 2)),
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              Text(rec.$3, style: const TextStyle(fontSize: 28)),
              const SizedBox(height: 6),
              Text(rec.$2, style: TextStyle(fontSize: 12, fontWeight: FontWeight.w700,
                  color: _storageType == rec.$1
                      ? const Color(0xFF7B1FA2) : Colors.grey.shade600)),
            ])))),
    ]),
  );

  Widget _sec(String t) => Padding(padding: const EdgeInsets.symmetric(vertical: 12),
    child: Text(t, style: const TextStyle(fontSize: 14,
        fontWeight: FontWeight.w900, color: Color(0xFF4A148C))));

  Widget _f(TextEditingController ctrl, String label, IconData icon,
      {TextInputType? keyboard, bool obscure = false, Widget? suffix,
        String? Function(String?)? validator, int maxLines = 1, String? hint}) =>
    Padding(padding: const EdgeInsets.only(bottom: 12),
      child: TextFormField(controller: ctrl, keyboardType: keyboard,
        obscureText: obscure, maxLines: maxLines, validator: validator,
        decoration: InputDecoration(labelText: label, hintText: hint,
          prefixIcon: Icon(icon, size: 18, color: const Color(0xFF7B1FA2)),
          suffixIcon: suffix, filled: true, fillColor: Colors.white,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: Colors.grey.shade200)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: Colors.grey.shade200)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: Color(0xFF7B1FA2), width: 2)),
          labelStyle: const TextStyle(fontSize: 13),
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14))));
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
        _error = e.toString().replaceAll(RegExp(r'^[A-Za-z]+Exception:\s*'), ''); });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFFF3F0FF),
    appBar: AppBar(backgroundColor: const Color(0xFF7B1FA2), foregroundColor: Colors.white,
        title: const Text('Warehouse Login', style: TextStyle(fontWeight: FontWeight.w800)),
        leading: IconButton(icon: const Icon(Icons.arrow_back_rounded), onPressed: widget.onBack),
        elevation: 0),
    body: Padding(padding: const EdgeInsets.all(24), child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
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
          Text(_error!, style: TextStyle(color: Colors.red.shade600, fontSize: 13)),
        ],
        const SizedBox(height: 24),
        SizedBox(width: double.infinity,
          child: ElevatedButton(
            onPressed: _loading ? null : _login,
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF7B1FA2),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 18),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
            child: _loading
                ? const CircularProgressIndicator(color: Colors.white, strokeWidth: 2)
                : const Text('Login', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)))),
      ])),
  );

  InputDecoration _deco(String l, IconData i, {Widget? suffix}) => InputDecoration(
    labelText: l, prefixIcon: Icon(i, size: 18, color: const Color(0xFF7B1FA2)),
    suffixIcon: suffix, filled: true, fillColor: Colors.white,
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: Colors.grey.shade200)),
    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFF7B1FA2), width: 2)));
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
  List<Map<String,dynamic>> _farmers = [];
  bool _loading = true;
  String _search = '';
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() { _loading = true; _error = null; });
    try {
      final base = AppEnv.apiBaseUrl;
      final r = await http.get(
        Uri.parse('$base/api/farmers/all-farmer/'),
        headers: {'Accept': 'application/json'},
      ).timeout(const Duration(seconds: 20));

      if (r.statusCode != 200) throw Exception('HTTP ${r.statusCode}');

      final j = jsonDecode(r.body);
      List<Map<String,dynamic>> list = [];

      if (j is List) {
        list = j.map((e) => Map<String,dynamic>.from(e as Map)).toList();
      } else if (j is Map<String,dynamic>) {
        for (final k in ['farmers','results','data','farmer_list']) {
          if (j[k] is List) {
            list = (j[k] as List).map((e) => Map<String,dynamic>.from(e as Map)).toList();
            break;
          }
        }
      }

      if (mounted) setState(() { _farmers = list; _loading = false; });
    } catch (e) {
      if (mounted) setState(() {
        _error = e.toString().replaceAll(RegExp(r'^[A-Za-z]+Exception:\s*'), '');
        _loading = false;
      });
    }
  }

  List<Map<String,dynamic>> get _filtered {
    if (_search.isEmpty) return _farmers;
    final q = _search.toLowerCase();
    return _farmers.where((f) {
      final name  = '${f["full_name"] ?? ""} ${f["first_name"] ?? ""} ${f["last_name"] ?? ""}'.toLowerCase();
      final loc   = '${f["village"] ?? ""} ${f["taluka"] ?? ""} ${f["district"] ?? ""}'.toLowerCase();
      final crops = (f['crops'] as List?)
          ?.map((c) => (c['crop_type_name'] ?? '').toString()).join(' ').toLowerCase() ?? '';
      return name.contains(q) || loc.contains(q) || crops.contains(q);
    }).toList();
  }

  @override
  Widget build(BuildContext context) {
    final filtered = _filtered;
    return Scaffold(
      backgroundColor: const Color(0xFFF6F4F0),
      body: Column(children: [
        // Header
        Container(
          padding: const EdgeInsets.fromLTRB(16, 52, 16, 16),
          decoration: const BoxDecoration(
            gradient: LinearGradient(
                colors: [Color(0xFF1B5E20), Color(0xFF2E7D32)],
                begin: Alignment.topLeft, end: Alignment.bottomRight)),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Row(children: [
              Container(width: 40, height: 40,
                decoration: BoxDecoration(shape: BoxShape.circle,
                    color: const Color(0xFF388E3C),
                    border: Border.all(color: Colors.white30, width: 2)),
                child: const Center(child: Text('🏭', style: TextStyle(fontSize: 20)))),
              const SizedBox(width: 12),
              Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                const Text('Farmer Directory', style: TextStyle(
                    fontSize: 17, fontWeight: FontWeight.w800, color: Colors.white)),
                Text(widget.profile['warehouse_name']?.toString() ?? 'Warehouse Manager',
                    style: const TextStyle(fontSize: 11, color: Colors.white70)),
              ])),
              GestureDetector(onTap: _load,
                child: Container(padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(color: Colors.white.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(10)),
                  child: _loading
                      ? const SizedBox(width: 18, height: 18,
                          child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.refresh_rounded, color: Colors.white, size: 18))),
              const SizedBox(width: 8),
              GestureDetector(onTap: widget.onLogout,
                child: Container(padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(color: Colors.white.withOpacity(0.12),
                      borderRadius: BorderRadius.circular(10)),
                  child: const Icon(Icons.logout_rounded, color: Colors.white, size: 18))),
            ]),
            const SizedBox(height: 12),
            Container(height: 40,
              decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.15),
                  borderRadius: BorderRadius.circular(20)),
              child: TextField(
                onChanged: (v) => setState(() => _search = v),
                style: const TextStyle(color: Colors.white, fontSize: 13),
                decoration: const InputDecoration(
                    hintText: 'Search farmers…',
                    hintStyle: TextStyle(color: Colors.white54, fontSize: 13),
                    prefixIcon: Icon(Icons.search_rounded, color: Colors.white54, size: 18),
                    border: InputBorder.none,
                    contentPadding: EdgeInsets.symmetric(vertical: 10)))),
          ])),
        // Count bar
        Container(color: Colors.white,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
          child: Row(children: [
            const Icon(Icons.people_rounded, size: 16, color: Color(0xFF2E7D32)),
            const SizedBox(width: 6),
            Text('${filtered.length} farmer${filtered.length == 1 ? "" : "s"}',
                style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700,
                    color: Color(0xFF2E7D32))),
          ])),
        // List
        Expanded(child: _loading
          ? const Center(child: CircularProgressIndicator(color: Color(0xFF2E7D32)))
          : _error != null
            ? _errorState()
            : filtered.isEmpty
              ? _emptyState()
              : RefreshIndicator(
                  onRefresh: _load,
                  color: const Color(0xFF2E7D32),
                  child: ListView.separated(
                    padding: const EdgeInsets.all(14),
                    itemCount: filtered.length,
                    separatorBuilder: (_, __) => const SizedBox(height: 10),
                    itemBuilder: (_, i) => _farmerCard(filtered[i])))),
      ]));
  }

  Widget _farmerCard(Map<String,dynamic> f) {
    final firstName  = f['first_name']?.toString() ?? '';
    final lastName   = f['last_name']?.toString() ?? '';
    final fullName   = f['full_name']?.toString() ?? '$firstName $lastName'.trim();
    final name       = fullName.isNotEmpty ? fullName : f['username']?.toString() ?? 'Unknown';
    final village    = f['village']?.toString() ?? '';
    final taluka     = f['taluka']?.toString() ?? '';
    final district   = f['district']?.toString() ?? '';
    final state      = f['state']?.toString() ?? '';
    final phone      = f['phone_number']?.toString();
    final plotCount  = f['plot_count'] ?? (f['plots'] as List?)?.length ?? 0;
    final cropsList  = f['crops'] as List? ?? [];
    final location   = [village, taluka, district, state]
        .where((s) => s.isNotEmpty).join(', ');

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(16),
        boxShadow: [BoxShadow(
            color: Colors.black.withOpacity(0.05), blurRadius: 8,
            offset: const Offset(0, 2))]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        // Name + location row
        Row(children: [
          CircleAvatar(radius: 22,
            backgroundColor: const Color(0xFF2E7D32).withOpacity(0.12),
            child: Text(name.isNotEmpty ? name[0].toUpperCase() : 'F',
                style: const TextStyle(fontWeight: FontWeight.w800,
                    fontSize: 18, color: Color(0xFF2E7D32)))),
          const SizedBox(width: 12),
          Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Text(name, style: const TextStyle(fontSize: 15,
                fontWeight: FontWeight.w800, color: Color(0xFF1A1A2E))),
            if (location.isNotEmpty)
              Text(location, style: const TextStyle(
                  fontSize: 11, color: Colors.black45)),
          ])),
          Container(padding: const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
            decoration: BoxDecoration(
                color: const Color(0xFF2E7D32).withOpacity(0.10),
                borderRadius: BorderRadius.circular(8)),
            child: Text('$plotCount plot${plotCount == 1 ? "" : "s"}',
                style: const TextStyle(fontSize: 10,
                    fontWeight: FontWeight.w800, color: Color(0xFF2E7D32)))),
        ]),

        // Crops
        if (cropsList.isNotEmpty) ...[
          const SizedBox(height: 12),
          const Divider(height: 1, color: Color(0xFFF0F0F0)),
          const SizedBox(height: 10),
          ...cropsList.map((c) => _cropRow(c as Map<String,dynamic>)),
        ],

        // Phone
        if (phone != null) ...[
          const SizedBox(height: 10),
          Container(width: double.infinity,
            padding: const EdgeInsets.symmetric(vertical: 9),
            decoration: BoxDecoration(
                color: const Color(0xFF2E7D32).withOpacity(0.08),
                borderRadius: BorderRadius.circular(10)),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              const Icon(Icons.phone_rounded, size: 14,
                  color: Color(0xFF2E7D32)),
              const SizedBox(width: 5),
              Text(phone, style: const TextStyle(fontSize: 12,
                  fontWeight: FontWeight.w700, color: Color(0xFF2E7D32))),
            ])),
        ],
      ]));
  }

  Widget _cropRow(Map<String,dynamic> c) {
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
          color: const Color(0xFFF1F8E9),
          borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Text('🌾', style: TextStyle(fontSize: 16)),
          const SizedBox(width: 8),
          Expanded(child: Text(cropName, style: const TextStyle(
              fontSize: 13, fontWeight: FontWeight.w800,
              color: Color(0xFF1B5E20)))),
          if (variety.isNotEmpty)
            Container(padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(color: Colors.green.shade100,
                  borderRadius: BorderRadius.circular(6)),
              child: Text(variety, style: const TextStyle(fontSize: 10,
                  fontWeight: FontWeight.w700, color: Color(0xFF2E7D32)))),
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
        border: Border.all(color: Colors.green.shade200)),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      Text(emoji, style: const TextStyle(fontSize: 11)),
      const SizedBox(width: 4),
      Text(text, style: const TextStyle(fontSize: 10,
          fontWeight: FontWeight.w700, color: Color(0xFF2E7D32))),
    ]));

  Widget _errorState() => Center(child: Padding(
    padding: const EdgeInsets.all(32),
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      const Text('⚠️', style: TextStyle(fontSize: 48)),
      const SizedBox(height: 12),
      const Text('Could not load farmers', style: TextStyle(
          fontSize: 16, fontWeight: FontWeight.w700)),
      const SizedBox(height: 6),
      Text(_error ?? '', textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 12, color: Colors.black45)),
      const SizedBox(height: 16),
      ElevatedButton.icon(onPressed: _load,
          icon: const Icon(Icons.refresh_rounded, size: 16),
          label: const Text('Retry'),
          style: ElevatedButton.styleFrom(
              backgroundColor: const Color(0xFF2E7D32),
              foregroundColor: Colors.white)),
    ])));

  Widget _emptyState() => Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
    const Text('🧑‍🌾', style: TextStyle(fontSize: 52)),
    const SizedBox(height: 12),
    const Text('No farmers found', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: Colors.black54)),
    const SizedBox(height: 6),
    const Text('Pull down to refresh', style: TextStyle(fontSize: 12, color: Colors.black38)),
  ]));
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
          labelText: 'Warehouse Address / City *',
          hintText: 'e.g. MIDC, Pune, Maharashtra',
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
          labelStyle: const TextStyle(fontSize: 13),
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
                title: Text(main.toString(),
                    style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700)),
                subtitle: sub.toString().isNotEmpty
                    ? Text(sub.toString(),
                        style: const TextStyle(fontSize: 11, color: Color(0xFF78909C))) : null,
                onTap: () {
                  widget.controller.text = p['description']?.toString() ?? main.toString();
                  setState(() => _sugg = []);
                  _focus.unfocus();
                });
            })),
      const SizedBox(height: 8),
    ]);
}
