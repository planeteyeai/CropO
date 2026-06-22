import 'dart:convert';
import 'package:flutter/material.dart';
import '../constants/app_strings.dart';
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
        SizedBox(height: 24),
        Text(AppStrings.of(context).warehouseManager, style: TextStyle(
            fontSize: 26, fontWeight: FontWeight.w900, color: Color(0xFF1A1A2E))),
        SizedBox(height: 8),
        Text(AppStrings.of(context).storeManageCrops,
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 13, color: Color(0xFF7E8A9A), height: 1.5)),
        const Spacer(),
        SizedBox(width: double.infinity,
          child: ElevatedButton(onPressed: onRegister,
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF7B1FA2),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 18),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
            child: Text(AppStrings.of(context).registerWarehouse,
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)))),
        SizedBox(height: 12),
        SizedBox(width: double.infinity,
          child: OutlinedButton(onPressed: onLogin,
            style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFF7B1FA2),
                side: const BorderSide(color: Color(0xFF7B1FA2), width: 2),
                padding: const EdgeInsets.symmetric(vertical: 18),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
            child: Text(AppStrings.of(context).loginToDashboard,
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
        _error = ApiService.friendlyError(e); });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFFF3F0FF),
    appBar: AppBar(backgroundColor: const Color(0xFF7B1FA2), foregroundColor: Colors.white,
        title: Text(AppStrings.of(context).registerWarehouse, style: TextStyle(fontWeight: FontWeight.w800)),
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
        SizedBox(height: 24),
        SizedBox(width: double.infinity,
          child: ElevatedButton(
            onPressed: _loading ? null : _submit,
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF7B1FA2),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 18),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
            child: _loading
                ? const CircularProgressIndicator(color: Colors.white, strokeWidth: 2)
                : Text(AppStrings.of(context).registerWarehouse,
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
        _error = ApiService.friendlyError(e); });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFFF3F0FF),
    appBar: AppBar(backgroundColor: const Color(0xFF7B1FA2), foregroundColor: Colors.white,
        title: Text(AppStrings.of(context).warehouseLogin, style: TextStyle(fontWeight: FontWeight.w800)),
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
          SizedBox(height: 12),
          Text(_error!, style: TextStyle(color: Colors.red.shade600, fontSize: 13)),
        ],
        SizedBox(height: 24),
        SizedBox(width: double.infinity,
          child: ElevatedButton(
            onPressed: _loading ? null : _login,
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFF7B1FA2),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 18),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
            child: _loading
                ? const CircularProgressIndicator(color: Colors.white, strokeWidth: 2)
                : Text(AppStrings.of(context).loginBtn, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)))),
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
  static const _purple      = Color(0xFF7B1FA2);
  static const _purpleDark  = Color(0xFF6A1B9A);
  static const _purpleLight = Color(0xFF9C27B0);
  static const _purpleTint  = Color(0xFFF9F6FF);

  List<Map<String,dynamic>> _farmers = [];
  bool _loading = true;
  String _search = '';
  String? _error;
  int _tabIndex = 0;
  final _rackStatusKey = GlobalKey<_WMRackStatusPanelState>();

  @override
  void initState() {
    super.initState();
    _load();
  }

  void _selectTab(int index) {
    setState(() => _tabIndex = index);
    if (index == 2) _rackStatusKey.currentState?.load();
  }

  void _onRacksCreated() => _rackStatusKey.currentState?.load();

  Widget _tabButton(int index, String label) {
    final active = _tabIndex == index;
    return Expanded(
      child: Material(
        color: Colors.transparent,
        child: InkWell(
          onTap: () => _selectTab(index),
          borderRadius: BorderRadius.circular(10),
          child: Container(
            padding: const EdgeInsets.symmetric(vertical: 10),
            decoration: BoxDecoration(
              border: Border(
                bottom: BorderSide(
                  color: active ? Colors.white : Colors.transparent,
                  width: 3,
                ),
              ),
            ),
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w800,
                color: active ? Colors.white : Colors.white60,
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
        _error = ApiService.friendlyError(e);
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
      backgroundColor: const Color(0xFFF3F0FF),
      appBar: AppBar(
        toolbarHeight: 0,
        elevation: 0,
        backgroundColor: _purpleDark,
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(136),
          child: Container(
            decoration: const BoxDecoration(
              gradient: LinearGradient(
                  colors: [_purpleDark, _purpleLight],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight),
            ),
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Column(children: [
              Row(children: [
                Container(
                  width: 40,
                  height: 40,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: _purple,
                    border: Border.all(color: Colors.white30, width: 2),
                  ),
                  child: Center(
                      child: Text('🏭', style: TextStyle(fontSize: 20))),
                ),
                SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(AppStrings.of(context).farmerDirectory,
                          style: TextStyle(
                              fontSize: 17,
                              fontWeight: FontWeight.w800,
                              color: Colors.white)),
                      Text(
                        widget.profile['warehouse_name']?.toString() ??
                            'Warehouse Manager',
                        style: const TextStyle(
                            fontSize: 11, color: Colors.white70),
                      ),
                    ],
                  ),
                ),
                IconButton(
                  onPressed: _loading ? null : _load,
                  icon: _loading
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                              strokeWidth: 2, color: Colors.white))
                      : const Icon(Icons.refresh_rounded,
                          color: Colors.white, size: 20),
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.white.withOpacity(0.12),
                    minimumSize: const Size(40, 40),
                  ),
                ),
                const SizedBox(width: 4),
                IconButton(
                  onPressed: widget.onLogout,
                  icon: const Icon(Icons.logout_rounded,
                      color: Colors.white, size: 20),
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.white.withOpacity(0.12),
                    minimumSize: const Size(40, 40),
                  ),
                ),
              ]),
              const SizedBox(height: 8),
              Row(children: [
                _tabButton(0, 'Farmers'),
                const SizedBox(width: 12),
                _tabButton(1, 'Add Racks'),
                const SizedBox(width: 12),
                _tabButton(2, 'Status'),
              ]),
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
                  style: const TextStyle(fontSize: 13),
                  decoration: InputDecoration(
                      hintText: 'Search farmers…',
                      hintStyle: TextStyle(color: Colors.grey.shade400, fontSize: 13),
                      prefixIcon: Icon(Icons.search_rounded,
                          color: Colors.grey.shade400, size: 18),
                      border: InputBorder.none,
                      contentPadding: const EdgeInsets.symmetric(vertical: 10)))),
              Container(color: Colors.white,
                padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                child: Row(children: [
                  const Icon(Icons.people_rounded, size: 16, color: _purple),
                  const SizedBox(width: 6),
                  Text('${filtered.length} farmer${filtered.length == 1 ? "" : "s"}',
                      style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700,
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
            _WMRackStatusPanel(key: _rackStatusKey),
          ],
        ),
    );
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
            backgroundColor: _purple.withOpacity(0.12),
            child: Text(name.isNotEmpty ? name[0].toUpperCase() : 'F',
                style: const TextStyle(fontWeight: FontWeight.w800,
                    fontSize: 18, color: _purple))),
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
                color: _purple.withOpacity(0.10),
                borderRadius: BorderRadius.circular(8)),
            child: Text('$plotCount plot${plotCount == 1 ? "" : "s"}',
                style: const TextStyle(fontSize: 10,
                    fontWeight: FontWeight.w800, color: _purple))),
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
                color: _purple.withOpacity(0.08),
                borderRadius: BorderRadius.circular(10)),
            child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [
              const Icon(Icons.phone_rounded, size: 14,
                  color: _purple),
              const SizedBox(width: 5),
              Text(phone, style: const TextStyle(fontSize: 12,
                  fontWeight: FontWeight.w700, color: _purple)),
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
          color: _purpleTint,
          borderRadius: BorderRadius.circular(12)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const Text('🌾', style: TextStyle(fontSize: 16)),
          const SizedBox(width: 8),
          Expanded(child: Text(cropName, style: const TextStyle(
              fontSize: 13, fontWeight: FontWeight.w800,
              color: _purpleDark))),
          if (variety.isNotEmpty)
            Container(padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(color: _purple.withOpacity(0.12),
                  borderRadius: BorderRadius.circular(6)),
              child: Text(variety, style: const TextStyle(fontSize: 10,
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
      Text(emoji, style: const TextStyle(fontSize: 11)),
      SizedBox(width: 4),
      Text(text, style: const TextStyle(fontSize: 10,
          fontWeight: FontWeight.w700, color: _purple)),
    ]));

  Widget _errorState() => Center(child: Padding(
    padding: const EdgeInsets.all(32),
    child: Column(mainAxisSize: MainAxisSize.min, children: [
      const Text('⚠️', style: TextStyle(fontSize: 48)),
      SizedBox(height: 12),
      Text(AppStrings.of(context).couldNotLoadFarmers, style: TextStyle(
          fontSize: 16, fontWeight: FontWeight.w700)),
      SizedBox(height: 6),
      Text(_error ?? '', textAlign: TextAlign.center,
          style: const TextStyle(fontSize: 12, color: Colors.black45)),
      SizedBox(height: 16),
      ElevatedButton.icon(onPressed: _load,
          icon: const Icon(Icons.refresh_rounded, size: 16),
          label: Text(AppStrings.of(context).retry),
          style: ElevatedButton.styleFrom(
              backgroundColor: _purple,
              foregroundColor: Colors.white)),
    ])));

  Widget _emptyState() => Center(child: Column(mainAxisSize: MainAxisSize.min, children: [
    const Text('🧑‍🌾', style: TextStyle(fontSize: 52)),
    SizedBox(height: 12),
    Text(AppStrings.of(context).noFarmersFound, style: TextStyle(fontSize: 16, fontWeight: FontWeight.w700, color: Colors.black54)),
    SizedBox(height: 6),
    Text(AppStrings.of(context).pullToRefresh, style: TextStyle(fontSize: 12, color: Colors.black38)),
  ]));
}

// ── Add warehouse racks (POST /warehouse/racks/) ─────────────────────────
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
  static const _purple = Color(0xFF7B1FA2);

  final List<_RackEntry> _entries = [_RackEntry()];
  bool _submitting = false;
  String? _error;
  String? _success;

  @override
  void dispose() {
    for (final e in _entries) e.dispose();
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
        for (final e in _entries) e.dispose();
        _entries
          ..clear()
          ..add(_RackEntry());
      });
      widget.onRacksCreated?.call();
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
            gradient: const LinearGradient(
                colors: [Color(0xFF6A1B9A), Color(0xFF9C27B0)],
                begin: Alignment.topLeft, end: Alignment.bottomRight),
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(children: [
            Container(
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                  color: Colors.white.withOpacity(0.2), shape: BoxShape.circle),
              child: const Icon(Icons.shelves, color: Colors.white, size: 22)),
            SizedBox(width: 12),
            Expanded(child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(AppStrings.of(context).warehouseRacks,
                    style: TextStyle(
                        fontSize: 16, fontWeight: FontWeight.w800, color: Colors.white)),
                Text(widget.profile['warehouse_name']?.toString() ?? 'Add storage racks',
                    style: const TextStyle(fontSize: 11, color: Colors.white70)),
              ],
            )),
          ]),
        ),
        SizedBox(height: 20),
        Text(AppStrings.of(context).addRacks,
            style: TextStyle(fontSize: 13, color: Color(0xFF7E8A9A), height: 1.4)),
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
            child: Text(_error!,
                style: TextStyle(color: Colors.red.shade700, fontSize: 13)),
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
            child: Text(_success!,
                style: TextStyle(color: Colors.green.shade800, fontSize: 13)),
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
                : Text(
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
        border: Border.all(color: const Color(0xFFE8E0F0)),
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
            child: Center(child: Text('${index + 1}',
                style: const TextStyle(
                    fontSize: 12, fontWeight: FontWeight.w800, color: _purple))),
          ),
          const SizedBox(width: 8),
          Text('Rack ${index + 1}',
              style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800, color: _purple)),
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
          decoration: _rackDeco('Rack Code', Icons.qr_code_rounded, hint: 'e.g. R-101'),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: entry.capacityCtrl,
          keyboardType: const TextInputType.numberWithOptions(decimal: true),
          decoration: _rackDeco('Capacity (tons)', Icons.scale_rounded, hint: 'e.g. 12.50'),
        ),
      ]),
    );
  }

  InputDecoration _rackDeco(String label, IconData icon, {String? hint}) => InputDecoration(
    labelText: label,
    hintText: hint,
    prefixIcon: Icon(icon, size: 18, color: _purple),
    filled: true,
    fillColor: const Color(0xFFF9F6FF),
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
    enabledBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: Colors.grey.shade200)),
    focusedBorder: OutlineInputBorder(
        borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _purple, width: 2)),
    labelStyle: const TextStyle(fontSize: 13),
    contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
  );
}

// ── Rack status list (GET /api/farmers/warehouse/racks/) ─────────────────
class _WMRackStatusPanel extends StatefulWidget {
  const _WMRackStatusPanel({super.key});

  @override
  State<_WMRackStatusPanel> createState() => _WMRackStatusPanelState();
}

class _WMRackStatusPanelState extends State<_WMRackStatusPanel> {
  static const _purple = Color(0xFF7B1FA2);

  int _segment = 0; // 0 = racks, 1 = bookings
  List<Map<String, dynamic>> _racks = [];
  List<Map<String, dynamic>> _bookings = [];
  bool _loading = true;
  String? _error;
  final Set<int> _decidingIds = {};
  final Set<int> _updatingRackIds = {};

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
            child: Text(
              label,
              textAlign: TextAlign.center,
              style: TextStyle(
                fontSize: 12,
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
        title: Text(isAccept ? 'Accept Booking' : 'Reject Booking'),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              '${booking['farmer_name'] ?? 'Farmer'} · Rack ${booking['rack_code'] ?? ''}',
              style: const TextStyle(
                  fontSize: 13, fontWeight: FontWeight.w700),
            ),
            if (booking['farmer_note']?.toString().isNotEmpty == true) ...[
              SizedBox(height: 8),
              Text('Farmer note: ${booking['farmer_note']}',
                  style: const TextStyle(
                      fontSize: 12, color: Colors.black54)),
            ],
            SizedBox(height: 12),
            TextField(
              controller: noteCtrl,
              maxLines: 2,
              decoration: InputDecoration(
                labelText: 'Your note',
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
            child: Text(isAccept ? 'Accept' : 'Reject'),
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
          content: Text(res['message']?.toString() ??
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
          content: Text(ApiService.friendlyError(e)),
          backgroundColor: Colors.red.shade700,
        ),
      );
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
              Text('Rack $code',
                  style: const TextStyle(
                      fontSize: 13, fontWeight: FontWeight.w700)),
              SizedBox(height: 12),
              Text(AppStrings.of(context).statusLabel,
                  style: TextStyle(
                      fontSize: 12, fontWeight: FontWeight.w700)),
              SizedBox(height: 8),
              Row(children: [
                Expanded(
                  child: ChoiceChip(
                    label: Text(AppStrings.of(context).empty,
                        style: TextStyle(fontWeight: FontWeight.w800)),
                    selected: selectedStatus == 'empty',
                    selectedColor: const Color(0xFFE8F5E9),
                    onSelected: (_) =>
                        setDialog(() => selectedStatus = 'empty'),
                  ),
                ),
                SizedBox(width: 8),
                Expanded(
                  child: ChoiceChip(
                    label: Text(AppStrings.of(context).book,
                        style: TextStyle(fontWeight: FontWeight.w800)),
                    selected: selectedStatus == 'filled',
                    selectedColor: const Color(0xFFFFF3E0),
                    onSelected: (_) =>
                        setDialog(() => selectedStatus = 'filled'),
                  ),
                ),
              ]),
              SizedBox(height: 12),
              TextField(
                controller: notesCtrl,
                maxLines: 2,
                decoration: const InputDecoration(
                  labelText: 'Notes',
                  hintText: 'e.g. Stored wheat',
                  border: OutlineInputBorder(),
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
          content: Text(res['message']?.toString() ??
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
          content: Text(ApiService.friendlyError(e)),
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
                          const Text('⚠️', style: TextStyle(fontSize: 48)),
                          SizedBox(height: 12),
                          Text(_error!,
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                  fontSize: 12, color: Colors.black45)),
                          SizedBox(height: 16),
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
            Text('📦', style: TextStyle(fontSize: 52)),
            SizedBox(height: 12),
            Text(AppStrings.of(context).noRacksYet,
                style: TextStyle(
                    fontSize: 16, fontWeight: FontWeight.w700)),
            SizedBox(height: 6),
            Text('Add racks from the Add Racks tab',
                style: TextStyle(fontSize: 12, color: Colors.black38)),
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
                SizedBox(width: 6),
                Text('${_racks.length} rack${_racks.length == 1 ? '' : 's'}',
                    style: const TextStyle(
                        fontSize: 13,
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
            Text('📋', style: TextStyle(fontSize: 52)),
            SizedBox(height: 12),
            Text(AppStrings.of(context).noBookingRequests,
                style: TextStyle(
                    fontSize: 16, fontWeight: FontWeight.w700)),
            SizedBox(height: 6),
            Text('Farmer requests will appear here',
                style: TextStyle(fontSize: 12, color: Colors.black38)),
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
                  '${_bookings.length} booking${_bookings.length == 1 ? '' : 's'}'
                  '${pending > 0 ? ' · $pending pending' : ''}',
                  style: const TextStyle(
                      fontSize: 13,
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
              child: Text(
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
                  Text(farmer,
                      style: const TextStyle(
                          fontSize: 14,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF1A1A2E))),
                  Text('Rack $rackCode',
                      style: const TextStyle(
                          fontSize: 11, color: Colors.black45)),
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
              child: Text(
                status.toUpperCase(),
                style: TextStyle(
                  fontSize: 9,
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
              Text(phone,
                  style: const TextStyle(
                      fontSize: 12,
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
                color: const Color(0xFFF9F6FF),
                borderRadius: BorderRadius.circular(10),
              ),
              child: Text('"$farmerNote"',
                  style: const TextStyle(
                      fontSize: 11,
                      fontStyle: FontStyle.italic,
                      color: Colors.black54)),
            ),
          ],
          if (ownerNote.isNotEmpty) ...[
            const SizedBox(height: 8),
            Text('Owner: $ownerNote',
                style: TextStyle(
                    fontSize: 11,
                    color: Colors.grey.shade600,
                    fontWeight: FontWeight.w600)),
          ],
          if (isPending) ...[
            SizedBox(height: 12),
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
                      ? SizedBox(
                          width: 16,
                          height: 16,
                          child: CircularProgressIndicator(strokeWidth: 2))
                      : Text(AppStrings.of(context).reject,
                          style: TextStyle(fontWeight: FontWeight.w800)),
                ),
              ),
              SizedBox(width: 10),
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
                      style: TextStyle(fontWeight: FontWeight.w800)),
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
              Text(code,
                  style: const TextStyle(
                      fontSize: 15,
                      fontWeight: FontWeight.w800,
                      color: Color(0xFF1A1A2E))),
              const SizedBox(height: 4),
              Text('$capacity tons',
                  style: const TextStyle(fontSize: 12, color: Colors.black54)),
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
          child: Text(
            _rackStatusLabel(status),
            style: TextStyle(
              fontSize: 10,
              fontWeight: FontWeight.w800,
              color: statusColor,
              letterSpacing: 0.5,
            ),
          ),
        ),
      ]),
      if (notes.isNotEmpty) ...[
        const SizedBox(height: 8),
        Text(notes,
            style: const TextStyle(fontSize: 11, color: Colors.black45)),
      ],
      const SizedBox(height: 6),
      Text('Tap to update status',
          style: TextStyle(fontSize: 10, color: Colors.grey.shade500)),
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
