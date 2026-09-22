import 'package:flutter/material.dart';
import '../constants/app_constants.dart';
import '../services/api_service.dart';
import '../services/analytics_service.dart';

import '../widgets/tx.dart';
// ═══════════════════════════════════════════════════════════════════════════
//  WHOLESALER  —  Register / Login / Dashboard
//  Endpoints: /api/farmers/wholesaler/
// ═══════════════════════════════════════════════════════════════════════════
enum WSView { roleChoice, register, login, dashboard }

class WholesalerScreen extends StatefulWidget {
  final VoidCallback onBack;
  final WSView startView;
  const WholesalerScreen({super.key, required this.onBack,
      this.startView = WSView.roleChoice});
  @override
  State<WholesalerScreen> createState() => _WholesalerScreenState();
}

class _WholesalerScreenState extends State<WholesalerScreen> {
  late WSView _view;
  Map<String,dynamic>? _profile;

  @override
  void initState() {
    super.initState();
    AnalyticsService.logScreenView(screenName: 'wholesaler');
    _view = widget.startView;
  }

  @override
  Widget build(BuildContext context) => switch (_view) {
    WSView.roleChoice => _WSRoleChoice(
        onRegister: () => setState(() => _view = WSView.register),
        onLogin:    () => setState(() => _view = WSView.login),
        onBack:     widget.onBack),
    WSView.register   => _WSRegisterView(
        onBack: () => setState(() => _view = WSView.roleChoice),
        onSuccess: (p) => setState(() { _profile = p; _view = WSView.dashboard; })),
    WSView.login      => _WSLoginView(
        onBack: () => setState(() => _view = WSView.roleChoice),
        onSuccess: (p) => setState(() { _profile = p; _view = WSView.dashboard; })),
    WSView.dashboard  => _WSDashboard(
        profile: _profile ?? {},
        onLogout: () { WholesalerService.logout();
            setState(() { _profile = null; _view = WSView.roleChoice; }); }),
  };
}

// ── Role choice ───────────────────────────────────────────────────────────
class _WSRoleChoice extends StatelessWidget {
  final VoidCallback onRegister, onLogin, onBack;
  const _WSRoleChoice({required this.onRegister, required this.onLogin, required this.onBack});

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: const Color(0xFFFFF3E0),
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
            gradient: const LinearGradient(colors: [Color(0xFFE65100), Color(0xFFFF8F00)]),
            borderRadius: BorderRadius.circular(28),
            boxShadow: [BoxShadow(color: const Color(0xFFE65100).withOpacity(0.3),
                blurRadius: 20, offset: const Offset(0,8))]),
          child: const Icon(Icons.shopping_cart_rounded, size: 54, color: Colors.white)),
        const SizedBox(height: 24),
        const TX('Wholesaler', style: TextStyle(
            fontSize: 26, fontWeight: FontWeight.w900, color: Color(0xFF1A1A2E))),
        const SizedBox(height: 8),
        const TX('Buy crops directly from farmers.\nSee harvest schedules, prices & available stock.',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 14, color: Color(0xFF7E8A9A), height: 1.5)),
        const Spacer(),
        SizedBox(width: double.infinity,
          child: ElevatedButton(onPressed: onRegister,
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE65100),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 18),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                elevation: 4),
            child: const TX('Register as Wholesaler',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)))),
        const SizedBox(height: 12),
        SizedBox(width: double.infinity,
          child: OutlinedButton(onPressed: onLogin,
            style: OutlinedButton.styleFrom(foregroundColor: const Color(0xFFE65100),
                side: const BorderSide(color: Color(0xFFE65100), width: 2),
                padding: const EdgeInsets.symmetric(vertical: 18),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
            child: const TX('Login to Marketplace',
                style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)))),
        const SizedBox(height: 24),
      ]),
    )),
  );
}

// ── Registration ──────────────────────────────────────────────────────────
class _WSRegisterView extends StatefulWidget {
  final VoidCallback onBack;
  final ValueChanged<Map<String,dynamic>> onSuccess;
  const _WSRegisterView({required this.onBack, required this.onSuccess});
  @override
  State<_WSRegisterView> createState() => _WSRegisterViewState();
}

class _WSRegisterViewState extends State<_WSRegisterView> {
  final _formKey   = GlobalKey<FormState>();
  final _userCtrl  = TextEditingController();
  final _nameCtrl  = TextEditingController();
  final _bizCtrl   = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passCtrl  = TextEditingController();
  final _cityCtrl  = TextEditingController();
  final _licCtrl   = TextEditingController();
  final _gstCtrl   = TextEditingController();

  bool _loading = false, _obscure = true, _cropsLoading = true;
  String? _error;

  // Crop types loaded from /api/farmers/crop-types/
  List<Map<String,dynamic>> _cropTypes = [];   // [{id, name}, ...]
  final Set<int> _selectedIds = {};            // selected crop type ids

  @override
  void initState() {
    super.initState();
    _loadCropTypes();
  }

  Future<void> _loadCropTypes() async {
    try {
      final types = await WholesalerService.getCropTypes();
      if (mounted) setState(() { _cropTypes = types; _cropsLoading = false; });
    } catch (_) {
      if (mounted) setState(() => _cropsLoading = false);
    }
  }

  @override
  void dispose() {
    for (final c in [_userCtrl,_nameCtrl,_bizCtrl,_phoneCtrl,_emailCtrl,
                     _passCtrl,_cityCtrl,_licCtrl,_gstCtrl]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedIds.isEmpty) {
      setState(() => _error = 'Select at least one crop of interest'); return;
    }
    setState(() { _loading = true; _error = null; });
    try {
      final res = await WholesalerService.register(
        username:       _userCtrl.text.trim(),
        fullName:       _nameCtrl.text.trim(),
        businessName:   _bizCtrl.text.trim(),
        phone:          _phoneCtrl.text.trim(),
        email:          _emailCtrl.text.trim(),
        password:       _passCtrl.text,
        city:           _cityCtrl.text.trim(),
        licenseNumber:  _licCtrl.text.trim(),
        cropInterestIds: _selectedIds.toList(),
        gstNumber:      _gstCtrl.text.trim(),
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
    backgroundColor: const Color(0xFFFFF3E0),
    appBar: AppBar(backgroundColor: const Color(0xFFE65100), foregroundColor: Colors.white,
        title: const TX('Register as Wholesaler',
            style: TextStyle(fontWeight: FontWeight.w800)),
        leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded), onPressed: widget.onBack),
        elevation: 0),
    body: Form(key: _formKey,
      child: ListView(padding: const EdgeInsets.all(20), children: [

        _sec('🔐 Account Credentials'),
        _f(_userCtrl, 'Username *', Icons.account_circle_rounded,
            hint: tr('e.g. trader_asha or use email'),
            validator: (v) => v!.isEmpty ? 'Required' : null),
        _f(_passCtrl, 'Password *', Icons.lock_rounded,
            obscure: _obscure,
            suffix: IconButton(
                icon: Icon(_obscure ? Icons.visibility_off : Icons.visibility,
                    size: 18, color: Colors.grey),
                onPressed: () => setState(() => _obscure = !_obscure)),
            validator: (v) => (v?.length ?? 0) < 6 ? 'Min 6 characters' : null),

        _sec('👤 Personal & Business'),
        _f(_nameCtrl, 'Full Name *', Icons.person_rounded,
            validator: (v) => v!.isEmpty ? 'Required' : null),
        _f(_bizCtrl,  'Business / Company Name *', Icons.business_rounded,
            validator: (v) => v!.isEmpty ? 'Required' : null),

        _sec('📍 Location & Contact'),
        _f(_cityCtrl,  'City / District *', Icons.location_city_rounded,
            validator: (v) => v!.isEmpty ? 'Required' : null),
        _f(_phoneCtrl, 'Phone Number *', Icons.phone_rounded,
            keyboard: TextInputType.phone,
            validator: (v) => (v?.length ?? 0) < 10 ? 'Invalid phone' : null),
        _f(_emailCtrl, 'Email Address', Icons.email_rounded,
            keyboard: TextInputType.emailAddress),

        _sec('📄 Business Registration'),
        _f(_licCtrl, 'License / Registration Number *', Icons.badge_rounded,
            validator: (v) => v!.isEmpty ? 'Required' : null),
        _f(_gstCtrl, 'GST Number (optional)', Icons.receipt_long_rounded),

        _sec('🌾 Crops of Interest'),
        const TX('Select the crops you want to buy from farmers:',
            style: TextStyle(fontSize: 14, color: Color(0xFF78909C))),
        const SizedBox(height: 10),
        if (_cropsLoading)
          const Center(child: Padding(padding: EdgeInsets.all(16),
              child: CircularProgressIndicator(color: Color(0xFFE65100))))
        else if (_cropTypes.isEmpty)
          const TX('Could not load crop types. Check connection.',
              style: TextStyle(fontSize: 14, color: Colors.red))
        else
          Wrap(spacing: 8, runSpacing: 8, children: _cropTypes.map((ct) {
            final id   = ct['id'] as int? ?? 0;
            final name = ct['name']?.toString() ?? '';
            final sel  = _selectedIds.contains(id);
            return GestureDetector(
              onTap: () => setState(() =>
                  sel ? _selectedIds.remove(id) : _selectedIds.add(id)),
              child: AnimatedContainer(
                duration: const Duration(milliseconds: 180),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(
                  color: sel ? const Color(0xFFE65100) : Colors.white,
                  borderRadius: BorderRadius.circular(20),
                  border: Border.all(
                      color: sel ? const Color(0xFFE65100) : Colors.grey.shade300,
                      width: 1.5)),
                child: TX(name, style: TextStyle(
                    fontSize: 14, fontWeight: FontWeight.w700,
                    color: sel ? Colors.white : const Color(0xFF4A5568)))));
          }).toList()),

        if (_error != null) ...[
          const SizedBox(height: 16),
          Container(padding: const EdgeInsets.all(14),
            decoration: BoxDecoration(color: Colors.red.shade50,
                borderRadius: BorderRadius.circular(12),
                border: Border.all(color: Colors.red.shade200)),
            child: TX(_error!, style: TextStyle(color: Colors.red.shade700))),
        ],
        const SizedBox(height: 28),
        SizedBox(width: double.infinity,
          child: ElevatedButton(
            onPressed: _loading ? null : _submit,
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE65100),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 18),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
            child: _loading
                ? const CircularProgressIndicator(color: Colors.white, strokeWidth: 2)
                : const TX('Register', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)))),
        const SizedBox(height: 40),
      ])),
  );

  Widget _sec(String t) => Padding(padding: const EdgeInsets.symmetric(vertical: 12),
    child: TX(t, style: const TextStyle(fontSize: 15,
        fontWeight: FontWeight.w900, color: Color(0xFFBF360C))));

  Widget _f(TextEditingController ctrl, String label, IconData icon,
      {TextInputType? keyboard, bool obscure = false, Widget? suffix,
        String? Function(String?)? validator, String? hint}) =>
    Padding(padding: const EdgeInsets.only(bottom: 12),
      child: TextFormField(controller: ctrl, keyboardType: keyboard,
        obscureText: obscure, validator: validator,
        decoration: InputDecoration(labelText: label, hintText: hint,
          prefixIcon: Icon(icon, size: 18, color: const Color(0xFFE65100)),
          suffixIcon: suffix, filled: true, fillColor: Colors.white,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: Colors.grey.shade200)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: Colors.grey.shade200)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: Color(0xFFE65100), width: 2)),
          labelStyle: const TextStyle(fontSize: 14),
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14))));
}

// ── Login ─────────────────────────────────────────────────────────────────
class _WSLoginView extends StatefulWidget {
  final VoidCallback onBack;
  final ValueChanged<Map<String,dynamic>> onSuccess;
  const _WSLoginView({required this.onBack, required this.onSuccess});
  @override
  State<_WSLoginView> createState() => _WSLoginViewState();
}

class _WSLoginViewState extends State<_WSLoginView> {
  final _userCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  bool _loading = false, _obscure = true;
  String? _error;

  Future<void> _login() async {
    if (_userCtrl.text.isEmpty || _passCtrl.text.isEmpty) {
      setState(() => _error = 'Enter username and password'); return;
    }
    setState(() { _loading = true; _error = null; });
    try {
      final res = await WholesalerService.login(
          username: _userCtrl.text.trim(), password: _passCtrl.text);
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
    backgroundColor: const Color(0xFFFFF3E0),
    appBar: AppBar(backgroundColor: const Color(0xFFE65100), foregroundColor: Colors.white,
        title: const TX('Wholesaler Login',
            style: TextStyle(fontWeight: FontWeight.w800)),
        leading: IconButton(
            icon: const Icon(Icons.arrow_back_rounded), onPressed: widget.onBack),
        elevation: 0),
    body: Padding(padding: const EdgeInsets.all(24), child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 20),
        TextField(controller: _userCtrl,
            decoration: _deco('Username', Icons.account_circle_rounded)),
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
            style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE65100),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 18),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
            child: _loading
                ? const CircularProgressIndicator(color: Colors.white, strokeWidth: 2)
                : const TX('Login',
                    style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)))),
      ])),
  );

  InputDecoration _deco(String l, IconData i, {Widget? suffix}) => InputDecoration(
    labelText: l, prefixIcon: Icon(i, size: 18, color: const Color(0xFFE65100)),
    suffixIcon: suffix, filled: true, fillColor: Colors.white,
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: Colors.grey.shade200)),
    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: Color(0xFFE65100), width: 2)));
}

// ── Dashboard ─────────────────────────────────────────────────────────────
class _WSDashboard extends StatefulWidget {
  final Map<String,dynamic> profile;
  final VoidCallback onLogout;
  const _WSDashboard({required this.profile, required this.onLogout});
  @override
  State<_WSDashboard> createState() => _WSDashboardState();
}

class _WSDashboardState extends State<_WSDashboard>
    with SingleTickerProviderStateMixin {
  late TabController _tabs;
  List<Map<String,dynamic>> _farmers = [];
  List<Map<String,dynamic>> _crops   = [];
  bool _loadF = true, _loadC = true;

  @override
  void initState() {
    super.initState();
    _tabs = TabController(length: 2, vsync: this);
    _fetchFarmers();
    _fetchCrops();
  }

  @override
  void dispose() { _tabs.dispose(); super.dispose(); }

  Future<void> _fetchFarmers() async {
    try {
      final f = await WholesalerService.getFarmerListings();
      if (mounted) setState(() { _farmers = f; _loadF = false; });
    } catch (_) { if (mounted) setState(() => _loadF = false); }
  }

  Future<void> _fetchCrops() async {
    try {
      final c = await WholesalerService.getAvailableCrops();
      if (mounted) setState(() { _crops = c; _loadC = false; });
    } catch (_) { if (mounted) setState(() => _loadC = false); }
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.profile['business_name']?.toString()
        ?? widget.profile['full_name']?.toString() ?? 'My Account';
    return Scaffold(
      backgroundColor: const Color(0xFFFFF3E0),
      body: NestedScrollView(
        headerSliverBuilder: (_, __) => [
          SliverAppBar(pinned: true, expandedHeight: 200,
            backgroundColor: const Color(0xFFE65100), foregroundColor: Colors.white,
            actions: [IconButton(icon: const Icon(Icons.logout_rounded),
                onPressed: widget.onLogout)],
            flexibleSpace: FlexibleSpaceBar(
              background: Container(
                decoration: const BoxDecoration(
                  gradient: LinearGradient(colors: [Color(0xFFBF360C), Color(0xFFFF8F00)],
                      begin: Alignment.topLeft, end: Alignment.bottomRight)),
                child: SafeArea(child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 56, 20, 0),
                  child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    Row(children: [
                      Container(padding: const EdgeInsets.all(10),
                        decoration: BoxDecoration(color: Colors.white.withOpacity(0.15),
                            borderRadius: BorderRadius.circular(14)),
                        child: const Icon(Icons.shopping_cart_rounded,
                            color: Colors.white, size: 28)),
                      const SizedBox(width: 12),
                      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                        TX(name, style: const TextStyle(fontSize: 18,
                            fontWeight: FontWeight.w900, color: Colors.white)),
                        TX(widget.profile['city']?.toString() ?? '',
                            style: const TextStyle(fontSize: 14, color: Colors.white70)),
                      ])),
                    ]),
                  ]),
                )),
              ),
            ),
            bottom: TabBar(controller: _tabs,
              indicatorColor: Colors.white, indicatorWeight: 3,
              tabs: [
                Tab(icon: Icon(Icons.agriculture_rounded, size: 18), text: tr('Farmers')),
                Tab(icon: Icon(Icons.inventory_2_rounded, size: 18), text: tr('Available Crops')),
              ]),
          ),
        ],
        body: TabBarView(controller: _tabs, children: [
          _farmersTab(),
          _cropsTab(),
        ]),
      ),
    );
  }

  Widget _farmersTab() {
    if (_loadF) {
      return const Center(
        child: CircularProgressIndicator(color: Color(0xFFE65100)));
    }
    if (_farmers.isEmpty) {
      return _empty('No farmers listed yet', '🧑‍🌾',
        'Farmers harvesting crops matching your interests will appear here.');
    }
    return ListView.builder(padding: const EdgeInsets.all(16),
        itemCount: _farmers.length,
        itemBuilder: (_, i) => _farmerCard(_farmers[i]));
  }

  Widget _cropsTab() {
    if (_loadC) {
      return const Center(
        child: CircularProgressIndicator(color: Color(0xFFE65100)));
    }
    if (_crops.isEmpty) {
      return _empty('No crops available', '🌾',
        'Aggregated crop listings from farmers will appear here.');
    }
    return ListView.builder(padding: const EdgeInsets.all(16),
        itemCount: _crops.length,
        itemBuilder: (_, i) => _cropCard(_crops[i]));
  }

  Widget _farmerCard(Map<String,dynamic> f) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18),
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 8)]),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [
        CircleAvatar(radius: 24, backgroundColor: const Color(0xFFE65100).withOpacity(0.10),
            child: const TX('🧑‍🌾', style: TextStyle(fontSize: 22))),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          TX(f['farmer_name']?.toString() ?? '--', style: const TextStyle(
              fontSize: 15, fontWeight: FontWeight.w800, color: Color(0xFF1A1A2E))),
          TX(f['location']?.toString() ?? '--', style: const TextStyle(
              fontSize: 14, color: Color(0xFF78909C))),
        ])),
        if (f['phone'] != null)
          Container(padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: const Color(0xFFE65100).withOpacity(0.10),
                borderRadius: BorderRadius.circular(10)),
            child: const Icon(Icons.phone_rounded,
                color: Color(0xFFE65100), size: 18)),
      ]),
      const SizedBox(height: 12),
      const Divider(),
      const SizedBox(height: 8),
      Wrap(spacing: 16, children: [
        _info('Crop',    f['crop_type']?.toString() ?? '--',    '🌾'),
        _info('Harvest', f['harvest_date']?.toString() ?? '--', '📅'),
        _info('Qty',     '${f['quantity'] ?? '--'} kg',         '⚖️'),
        _info('Price',   '₹${f['price_per_kg'] ?? '--'}/kg',   '💰'),
      ]),
    ]),
  );

  Widget _cropCard(Map<String,dynamic> c) => Container(
    margin: const EdgeInsets.only(bottom: 12),
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18),
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 8)]),
    child: Row(children: [
      Container(padding: const EdgeInsets.all(14),
        decoration: BoxDecoration(color: const Color(0xFFE65100).withOpacity(0.08),
            borderRadius: BorderRadius.circular(14)),
        child: const TX('🌾', style: TextStyle(fontSize: 28))),
      const SizedBox(width: 14),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        TX(c['crop_name']?.toString() ?? '--', style: const TextStyle(
            fontSize: 15, fontWeight: FontWeight.w800, color: Color(0xFF1A1A2E))),
        const SizedBox(height: 4),
        Text('${c['total_quantity'] ?? '--'}${tr(' kg  •  ')}${c['number_of_farmers'] ?? '--'}${tr(' farmers')}',
            style: const TextStyle(fontSize: 13, color: Color(0xFF78909C),
                fontWeight: FontWeight.w600)),
        const SizedBox(height: 4),
        Text('${tr('Harvest: ')}${c['harvest_period'] ?? '--'}  •  ₹${c['average_price'] ?? '--'}${tr('/kg')}',
            style: const TextStyle(fontSize: 13, color: Color(0xFF78909C))),
      ])),
      Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 6),
        decoration: BoxDecoration(color: const Color(0xFFE65100).withOpacity(0.10),
            borderRadius: BorderRadius.circular(10)),
        child: const TX('Buy', style: TextStyle(fontSize: 13,
            fontWeight: FontWeight.w800, color: Color(0xFFE65100)))),
    ]),
  );

  Widget _info(String label, String value, String emoji) => Row(
    mainAxisSize: MainAxisSize.min, children: [
      TX(emoji, style: const TextStyle(fontSize: 14)),
      const SizedBox(width: 3),
      TX('$label: ', style: const TextStyle(fontSize: 13, color: Color(0xFF78909C))),
      TX(value, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w700,
          color: Color(0xFF1A1A2E))),
    ]);

  Widget _empty(String title, String emoji, String sub) => Center(
    child: Padding(padding: const EdgeInsets.all(32), child: Column(
      mainAxisSize: MainAxisSize.min, children: [
        TX(emoji, style: const TextStyle(fontSize: 48)),
        const SizedBox(height: 12),
        TX(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800,
            color: Color(0xFF1A1A2E))),
        const SizedBox(height: 6),
        TX(sub, textAlign: TextAlign.center, style: const TextStyle(
            fontSize: 14, color: Color(0xFF78909C), height: 1.5)),
      ])));
}
