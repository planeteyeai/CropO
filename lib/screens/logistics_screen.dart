import 'package:flutter/material.dart';
import '../services/api_service.dart';
import '../services/analytics_service.dart';

import '../widgets/tx.dart';
// ═══════════════════════════════════════════════════════════════════════════
//  LOGISTICS SCREEN  —  Register / Login / Profile
//  Endpoints: /api/transport/
// ═══════════════════════════════════════════════════════════════════════════

enum LogisticsView { register, login, profile, dashboard }

class LogisticsScreen extends StatefulWidget {
  final VoidCallback onBack;
  final LogisticsView startView;
  const LogisticsScreen({super.key, required this.onBack,
      this.startView = LogisticsView.register});
  @override
  State<LogisticsScreen> createState() => _LogisticsScreenState();
}

class _LogisticsScreenState extends State<LogisticsScreen> {
  late LogisticsView _view;
  Map<String,dynamic> _profile = {};

  @override
  void initState() { 
    super.initState(); 
    // Track logistics screen view
    AnalyticsService.logScreenView(screenName: 'logistics');
    AnalyticsService.logFeatureOpen(featureName: 'logistics');
    
    _view = widget.startView; 
  }

  @override
  Widget build(BuildContext context) => switch (_view) {
    LogisticsView.register => _RegisterView(
        onBack: widget.onBack,
        onSuccess: (p) => setState(() { _profile = p; _view = LogisticsView.profile; }),
        onGoLogin: () => setState(() => _view = LogisticsView.login)),
    LogisticsView.login    => _LoginView(
        onBack: widget.onBack,
        onSuccess: (p) => setState(() { _profile = p; _view = LogisticsView.profile; }),
        onGoRegister: () => setState(() => _view = LogisticsView.register)),
    LogisticsView.profile  => _ProfileView(
        profile: _profile,
        onLogout: () async {
          await TransportService.logout();
          setState(() { _profile = {}; _view = LogisticsView.login; });
        }),
    LogisticsView.dashboard => _ProfileView(
        profile: _profile,
        onLogout: () async {
          await TransportService.logout();
          setState(() { _profile = {}; _view = LogisticsView.login; });
        }),
  };
}

const _kBlue = Color(0xFF0277BD);
const _kBlueDark = Color(0xFF01579B);
const _kBlueBg   = Color(0xFFE1F5FE);

// ── Registration ──────────────────────────────────────────────────────────
class _RegisterView extends StatefulWidget {
  final VoidCallback onBack, onGoLogin;
  final ValueChanged<Map<String,dynamic>> onSuccess;
  const _RegisterView({required this.onBack, required this.onSuccess, required this.onGoLogin});
  @override
  State<_RegisterView> createState() => _RegisterViewState();
}

class _RegisterViewState extends State<_RegisterView> {
  final _formKey    = GlobalKey<FormState>();
  final _userCtrl   = TextEditingController();
  final _passCtrl   = TextEditingController();
  final _nameCtrl   = TextEditingController();
  final _locCtrl    = TextEditingController();
  final _phoneCtrl  = TextEditingController();
  final _emailCtrl  = TextEditingController();
  final _licCtrl    = TextEditingController();
  final _vehNumCtrl = TextEditingController();
  String _vehicleCategory = 'truck';
  bool _loading = false, _obscure = true;
  String? _error;

  static const _categories = [
    ('truck',     '🚚', 'Truck'),
    ('mini_truck','🛻', 'Mini Truck'),
    ('van',       '🚐', 'Van'),
    ('tractor',   '🚜', 'Tractor'),
    ('tempo',     '🚛', 'Tempo'),
    ('other',     '🚗', 'Other'),
  ];

  @override
  void dispose() {
    for (final c in [_userCtrl,_passCtrl,_nameCtrl,_locCtrl,_phoneCtrl,
                     _emailCtrl,_licCtrl,_vehNumCtrl]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    setState(() { _loading = true; _error = null; });
    try {
      final res = await TransportService.register(
        username:        _userCtrl.text.trim(),
        password:        _passCtrl.text,
        name:            _nameCtrl.text.trim(),
        location:        _locCtrl.text.trim(),
        phone:           _phoneCtrl.text.trim(),
        email:           _emailCtrl.text.trim(),
        licenseNumber:   _licCtrl.text.trim(),
        vehicleNumber:   _vehNumCtrl.text.trim().toUpperCase(),
        vehicleCategory: _vehicleCategory,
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
    backgroundColor: _kBlueBg,
    appBar: AppBar(backgroundColor: _kBlueDark, foregroundColor: Colors.white,
        title: const TX('Register as Logistics', style: TextStyle(fontWeight: FontWeight.w800)),
        leading: IconButton(icon: const Icon(Icons.arrow_back_rounded), onPressed: widget.onBack),
        elevation: 0),
    body: Form(key: _formKey,
      child: ListView(padding: const EdgeInsets.all(20), children: [

        _sec('🔐 Account'),
        _f(_userCtrl, 'Username *', Icons.account_circle_rounded,
            hint: tr('e.g. driver01'),
            validator: (v) => v!.isEmpty ? 'Required' : null),
        _f(_passCtrl, 'Password *', Icons.lock_rounded,
            obscure: _obscure,
            suffix: IconButton(
                icon: Icon(_obscure ? Icons.visibility_off : Icons.visibility,
                    size: 18, color: Colors.grey),
                onPressed: () => setState(() => _obscure = !_obscure)),
            validator: (v) => (v?.length ?? 0) < 6 ? 'Min 6 characters' : null),

        _sec('🚛 Transport Details'),
        _f(_nameCtrl, 'Transport Name / Company *', Icons.business_rounded,
            hint: tr('e.g. Ramesh Transport'),
            validator: (v) => v!.isEmpty ? 'Required' : null),
        _f(_locCtrl, 'Location *', Icons.location_on_rounded,
            hint: tr('e.g. Pune, Maharashtra'),
            validator: (v) => v!.isEmpty ? 'Required' : null),

        _sec('🚗 Vehicle Info'),
        _f(_vehNumCtrl, 'Vehicle Number *', Icons.numbers_rounded,
            hint: tr('e.g. MH12AB1234'),
            validator: (v) => v!.isEmpty ? 'Required' : null),
        _f(_licCtrl, 'Driving License Number *', Icons.badge_rounded,
            hint: tr('e.g. DL-1234567890'),
            validator: (v) => v!.isEmpty ? 'Required' : null),

        // Vehicle category picker
        _sec('🚚 Vehicle Category'),
        Padding(padding: const EdgeInsets.only(bottom: 16),
          child: Wrap(spacing: 8, runSpacing: 8,
            children: _categories.map((rec) {
              final sel = _vehicleCategory == rec.$1;
              return GestureDetector(
                onTap: () => setState(() => _vehicleCategory = rec.$1),
                child: AnimatedContainer(
                  duration: const Duration(milliseconds: 180),
                  padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                  decoration: BoxDecoration(
                    color: sel ? _kBlue : Colors.white,
                    borderRadius: BorderRadius.circular(12),
                    border: Border.all(
                        color: sel ? _kBlue : Colors.grey.shade300, width: 1.5)),
                  child: Row(mainAxisSize: MainAxisSize.min, children: [
                    TX(rec.$2, style: const TextStyle(fontSize: 16)),
                    const SizedBox(width: 6),
                    TX(rec.$3, style: TextStyle(fontSize: 14,
                        fontWeight: FontWeight.w700,
                        color: sel ? Colors.white : Colors.black87)),
                  ])));
            }).toList())),

        _sec('📞 Contact'),
        _f(_phoneCtrl, 'Phone Number *', Icons.phone_rounded,
            keyboard: TextInputType.phone,
            validator: (v) => (v?.length ?? 0) < 10 ? 'Invalid phone' : null),
        _f(_emailCtrl, 'Email Address', Icons.email_rounded,
            keyboard: TextInputType.emailAddress),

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
            style: ElevatedButton.styleFrom(backgroundColor: _kBlue,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 18),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
            child: _loading
                ? const CircularProgressIndicator(color: Colors.white, strokeWidth: 2)
                : const TX('Register', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)))),
        const SizedBox(height: 16),
        Center(child: GestureDetector(
          onTap: widget.onGoLogin,
          child: Text.rich(TextSpan(children: [
            TextSpan(text: tr('Already registered? '), style: TextStyle(color: Colors.black45)),
            TextSpan(text: tr('Login'), style: TextStyle(color: _kBlue, fontWeight: FontWeight.w800)),
          ])))),
        const SizedBox(height: 40),
      ])),
  );

  Widget _sec(String t) => Padding(padding: const EdgeInsets.symmetric(vertical: 12),
    child: TX(t, style: const TextStyle(fontSize: 15,
        fontWeight: FontWeight.w900, color: _kBlueDark)));

  Widget _f(TextEditingController ctrl, String label, IconData icon,
      {TextInputType? keyboard, bool obscure = false, Widget? suffix,
        String? Function(String?)? validator, String? hint}) =>
    Padding(padding: const EdgeInsets.only(bottom: 12),
      child: TextFormField(controller: ctrl, keyboardType: keyboard,
        obscureText: obscure, validator: validator,
        decoration: InputDecoration(labelText: label, hintText: hint,
          prefixIcon: Icon(icon, size: 18, color: _kBlue),
          suffixIcon: suffix, filled: true, fillColor: Colors.white,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: Colors.grey.shade200)),
          enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: Colors.grey.shade200)),
          focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
              borderSide: const BorderSide(color: _kBlue, width: 2)),
          labelStyle: const TextStyle(fontSize: 14),
          contentPadding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14))));
}

// ── Login ─────────────────────────────────────────────────────────────────
class _LoginView extends StatefulWidget {
  final VoidCallback onBack, onGoRegister;
  final ValueChanged<Map<String,dynamic>> onSuccess;
  const _LoginView({required this.onBack, required this.onSuccess, required this.onGoRegister});
  @override
  State<_LoginView> createState() => _LoginViewState();
}

class _LoginViewState extends State<_LoginView> {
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
      final res = await TransportService.login(
          credential: _userCtrl.text.trim(), password: _passCtrl.text);
      if (!mounted) return;
      final ok = res['success'] as bool? ?? false;
      if (!ok) {
        setState(() { _loading = false;
          _error = res['message']?.toString() ?? 'Login failed'; });
      } else {
        setState(() => _loading = false);
        // Fetch profile after login
        try {
          final profile = await TransportService.getProfile();
          widget.onSuccess(profile);
        } catch (_) {
          widget.onSuccess(res['data'] as Map<String,dynamic>? ?? res);
        }
      }
    } catch (e) {
      setState(() { _loading = false;
        _error = ApiService.friendlyError(e); });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    backgroundColor: _kBlueBg,
    appBar: AppBar(backgroundColor: _kBlueDark, foregroundColor: Colors.white,
        title: const TX('Logistics Login', style: TextStyle(fontWeight: FontWeight.w800)),
        leading: IconButton(icon: const Icon(Icons.arrow_back_rounded), onPressed: widget.onBack),
        elevation: 0),
    body: Padding(padding: const EdgeInsets.all(24), child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 32),
        Center(child: Container(padding: const EdgeInsets.all(20),
          decoration: BoxDecoration(color: _kBlue.withOpacity(0.12),
              shape: BoxShape.circle),
          child: const TX('🚛', style: TextStyle(fontSize: 48)))),
        const SizedBox(height: 24),
        const Center(child: TX('Welcome Back', style: TextStyle(
            fontSize: 22, fontWeight: FontWeight.w900, color: _kBlueDark))),
        const SizedBox(height: 4),
        const Center(child: TX('Login to your transport account',
            style: TextStyle(fontSize: 14, color: Colors.black45))),
        const SizedBox(height: 32),
        TextField(controller: _userCtrl,
            keyboardType: TextInputType.text,
            decoration: _deco('Username or Phone Number', Icons.account_circle_rounded)),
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
            style: ElevatedButton.styleFrom(backgroundColor: _kBlue,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 18),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16))),
            child: _loading
                ? const CircularProgressIndicator(color: Colors.white, strokeWidth: 2)
                : const TX('Login', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w800)))),
        const SizedBox(height: 16),
        Center(child: GestureDetector(
          onTap: widget.onGoRegister,
          child: Text.rich(TextSpan(children: [
            TextSpan(text: tr("Don't have an account? "), style: TextStyle(color: Colors.black45)),
            TextSpan(text: tr('Register'), style: TextStyle(color: _kBlue, fontWeight: FontWeight.w800)),
          ])))),
      ])),
  );

  InputDecoration _deco(String l, IconData i, {Widget? suffix}) => InputDecoration(
    labelText: l, prefixIcon: Icon(i, size: 18, color: _kBlue),
    suffixIcon: suffix, filled: true, fillColor: Colors.white,
    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
        borderSide: BorderSide(color: Colors.grey.shade200)),
    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
        borderSide: const BorderSide(color: _kBlue, width: 2)));
}

// ── Profile / Dashboard ───────────────────────────────────────────────────
class _ProfileView extends StatefulWidget {
  final Map<String,dynamic> profile;
  final Future<void> Function() onLogout;
  const _ProfileView({required this.profile, required this.onLogout});
  @override
  State<_ProfileView> createState() => _ProfileViewState();
}

class _ProfileViewState extends State<_ProfileView> {
  bool _loggingOut = false;
  Map<String,dynamic> _profile = {};

  @override
  void initState() {
    super.initState();
    _profile = widget.profile;
    _fetchProfile();
  }

  Future<void> _fetchProfile() async {
    try {
      final p = await TransportService.getProfile();
      if (mounted) setState(() => _profile = p);
    } catch (_) {}
  }

  String get _categoryEmoji {
    switch (_profile['vehicle_category']?.toString()) {
      case 'truck':      return '🚚';
      case 'mini_truck': return '🛻';
      case 'van':        return '🚐';
      case 'tractor':    return '🚜';
      case 'tempo':      return '🚛';
      default:           return '🚗';
    }
  }

  @override
  Widget build(BuildContext context) {
    final name    = _profile['name']?.toString() ?? 'Transport Partner';
    final loc     = _profile['location']?.toString() ?? '--';
    final phone   = _profile['phone_number']?.toString() ?? '--';
    final license = _profile['license_number']?.toString() ?? '--';
    final vehNum  = _profile['vehicle_number']?.toString() ?? '--';
    final vehCat  = _profile['vehicle_category']?.toString() ?? '--';

    return Scaffold(
      backgroundColor: _kBlueBg,
      body: CustomScrollView(slivers: [
        SliverAppBar(pinned: true, expandedHeight: 200,
          backgroundColor: _kBlueDark, foregroundColor: Colors.white,
          actions: [
            IconButton(icon: _loggingOut
                ? const SizedBox(width: 18, height: 18,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : const Icon(Icons.logout_rounded),
                onPressed: _loggingOut ? null : () async {
                  setState(() => _loggingOut = true);
                  await widget.onLogout();
                }),
          ],
          flexibleSpace: FlexibleSpaceBar(
            background: Container(
              decoration: const BoxDecoration(
                gradient: LinearGradient(
                    colors: [Color(0xFF01579B), Color(0xFF0277BD)],
                    begin: Alignment.topLeft, end: Alignment.bottomRight)),
              child: SafeArea(child: Padding(
                padding: const EdgeInsets.fromLTRB(20, 56, 20, 16),
                child: Row(children: [
                  Container(padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                        color: Colors.white.withOpacity(0.15),
                        borderRadius: BorderRadius.circular(16)),
                    child: TX(_categoryEmoji, style: const TextStyle(fontSize: 32))),
                  const SizedBox(width: 16),
                  Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                    TX(name, style: const TextStyle(fontSize: 18,
                        fontWeight: FontWeight.w900, color: Colors.white)),
                    const SizedBox(height: 4),
                    Row(children: [
                      const Icon(Icons.location_on_rounded, size: 12, color: Colors.white70),
                      const SizedBox(width: 4),
                      Flexible(child: TX(loc, style: const TextStyle(
                          fontSize: 14, color: Colors.white70))),
                    ]),
                    const SizedBox(height: 4),
                    Container(padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 3),
                      decoration: BoxDecoration(color: Colors.white.withOpacity(0.18),
                          borderRadius: BorderRadius.circular(10)),
                      child: Row(mainAxisSize: MainAxisSize.min, children: [
                        const Icon(Icons.circle, size: 7, color: Color(0xFF69F0AE)),
                        const SizedBox(width: 5),
                        Text('${tr('Active — ')}$vehCat', style: const TextStyle(
                            fontSize: 12, color: Colors.white, fontWeight: FontWeight.w700)),
                      ])),
                  ])),
                ]),
              )),
            ),
          ),
        ),
        SliverToBoxAdapter(child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            _infoCard('Vehicle Information', [
              _row(Icons.local_shipping_rounded, 'Vehicle No.', vehNum),
              _row(Icons.category_rounded,       'Category',    vehCat.toUpperCase()),
              _row(Icons.badge_rounded,           'License',     license),
            ]),
            const SizedBox(height: 14),
            _infoCard('Contact Details', [
              _row(Icons.phone_rounded, 'Phone', phone),
              if (_profile['email'] != null)
                _row(Icons.email_rounded, 'Email', _profile['email'].toString()),
              if (_profile['username'] != null)
                _row(Icons.account_circle_rounded, 'Username', _profile['username'].toString()),
            ]),
            const SizedBox(height: 14),
            // Quick actions
            _sectionLabel('⚡ Quick Actions'),
            const SizedBox(height: 10),
            GridView.count(crossAxisCount: 2, shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisSpacing: 10, mainAxisSpacing: 10, childAspectRatio: 2.4,
              children: [
                _actionBtn('Update Profile', Icons.edit_rounded),
                _actionBtn('Track Deliveries', Icons.location_on_rounded),
                _actionBtn('My Routes',    Icons.map_rounded),
                _actionBtn('Earnings',     Icons.currency_rupee_rounded),
              ]),
            const SizedBox(height: 30),
          ]),
        )),
      ]),
    );
  }

  Widget _sectionLabel(String t) => TX(t, style: const TextStyle(
      fontSize: 15, fontWeight: FontWeight.w900, color: _kBlueDark));

  Widget _infoCard(String title, List<Widget> rows) => Container(
    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16),
        boxShadow: [BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 8)]),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 8),
        child: TX(title, style: const TextStyle(
            fontSize: 14, fontWeight: FontWeight.w800, color: _kBlueDark))),
      const Divider(height: 1, indent: 16, endIndent: 16),
      Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
        child: Column(children: rows)),
    ]));

  Widget _row(IconData icon, String label, String value) => Padding(
    padding: const EdgeInsets.symmetric(vertical: 6),
    child: Row(children: [
      Icon(icon, size: 16, color: _kBlue),
      const SizedBox(width: 10),
      TX('$label: ', style: const TextStyle(fontSize: 14, color: Colors.black45,
          fontWeight: FontWeight.w600)),
      Expanded(child: TX(value, style: const TextStyle(fontSize: 14,
          fontWeight: FontWeight.w700, color: Colors.black87),
          overflow: TextOverflow.ellipsis)),
    ]));

  Widget _actionBtn(String label, IconData icon) => GestureDetector(
    onTap: () {},
    child: Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(color: _kBlue.withOpacity(0.08),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(color: _kBlue.withOpacity(0.2))),
      child: Row(mainAxisSize: MainAxisSize.min, children: [
        Icon(icon, color: _kBlue, size: 16),
        const SizedBox(width: 7),
        Flexible(child: TX(label, style: const TextStyle(fontSize: 13,
            fontWeight: FontWeight.w700, color: _kBlue),
            overflow: TextOverflow.ellipsis)),
      ])));
}
