import 'dart:ui';
import '../utils/mixpanel_events.dart';
import 'package:flutter/material.dart';
import '../services/api_service.dart';
import 'warehouse_manager_screen.dart';
import 'wholesaler_screen.dart';
import 'logistics_screen.dart';
import 'forgot_password_screen.dart';
import '../utils/mixpanel_events.dart';

import '../widgets/tx.dart';
import '../widgets/asko_logo.dart';
// ═══════════════════════════════════════════════════════════════════════════
//  OnboardingScreen — 4-role animated login/register
// ═══════════════════════════════════════════════════════════════════════════

enum _Role { none, farmer, warehouse, wholesaler, logistics }

class OnboardingScreen extends StatefulWidget {
  final void Function(String action) onAction;
  final void Function(Map<String, dynamic> loginData)? onLoginSuccess;
  final VoidCallback? onFaceLogin;

  const OnboardingScreen({
    super.key,
    required this.onAction,
    this.onLoginSuccess,
    this.onFaceLogin,
  });

  @override
  State<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends State<OnboardingScreen>
    with TickerProviderStateMixin {

  _Role _selected = _Role.none;

  final ValueNotifier<bool> _isTypingNotifier = ValueNotifier(false);

  // Panel slide animation
  late AnimationController _panelCtrl;
  late Animation<Offset>   _panelSlide;
  late AnimationController _bgCtrl;
  late Animation<double>   _bgFade;

  @override
  void initState() {
    super.initState();
    MixpanelEvents.trackScreenViewed(screenName: 'Onboarding');
    _panelCtrl = AnimationController(vsync: this,
        duration: const Duration(milliseconds: 420));
    _panelSlide = Tween<Offset>(begin: const Offset(0, 1), end: Offset.zero)
        .animate(CurvedAnimation(parent: _panelCtrl, curve: Curves.easeOutCubic));
    _bgCtrl = AnimationController(vsync: this,
        duration: const Duration(milliseconds: 500));
    _bgFade = CurvedAnimation(parent: _bgCtrl, curve: Curves.easeInOut);
  }

  @override
  void dispose() {
    _panelCtrl.dispose();
    _bgCtrl.dispose();
    _isTypingNotifier.dispose();
    super.dispose();
  }

  void _selectRole(_Role role) {
    // Only Farmer login is live. Warehouse / Wholesaler / Logistics show
    // an under-maintenance sheet until those modules launch.
    if (role == _Role.warehouse ||
        role == _Role.wholesaler ||
        role == _Role.logistics) {
      _showUnderMaintenance(role);
      return;
    }

    if (_selected == role) {
      // Deselect
      _panelCtrl.reverse();
      _bgCtrl.reverse();
      setState(() => _selected = _Role.none);
    } else {
      final wasNone = _selected == _Role.none;
      setState(() => _selected = role);
      if (wasNone) {
        _bgCtrl.forward();
        _panelCtrl.forward();
      } else {
        _bgCtrl.forward(from: 0.5);
      }
    }
  }

  void _showUnderMaintenance(_Role role) {
    final label = switch (role) {
      _Role.warehouse => 'Warehouse',
      _Role.wholesaler => 'Wholesaler',
      _Role.logistics => 'Transport',
      _Role.farmer || _Role.none => 'This module',
    };
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (ctx) => _UnderMaintenanceSheet(roleLabel: label),
    );
  }

  String get _gifAsset {
    switch (_selected) {
      // farmer WebP is ~44% smaller; warehouse/wholesaler/logistics stay GIF
      // (palette clips that grow when re-encoded as WebP).
      case _Role.farmer:    return 'assets/animations/farmer.webp';
      case _Role.warehouse: return 'assets/animations/warehouse.gif';
      case _Role.wholesaler:return 'assets/animations/wholesaler.gif';
      case _Role.logistics: return 'assets/animations/logistics.gif';
      default:              return '';
    }
  }

  Color get _roleColor {
    switch (_selected) {
      case _Role.farmer:    return const Color(0xFF2E7D32);
      case _Role.warehouse: return const Color(0xFF7B1FA2);
      case _Role.wholesaler:return const Color(0xFFE65100);
      case _Role.logistics: return const Color(0xFF0277BD);
      default:              return const Color(0xFF2E7D32);
    }
  }

  String get _roleTitle {
    switch (_selected) {
      case _Role.farmer:    return 'Farmer Login';
      case _Role.warehouse: return 'Warehouse Manager';
      case _Role.wholesaler:return 'Wholesaler';
      case _Role.logistics: return 'Logistics Partner';
      default:              return '';
    }
  }

  String get _roleSubtitle {
    switch (_selected) {
      case _Role.farmer:    return 'CropO-powered precision farming';
      case _Role.warehouse: return 'Manage your storage facilities';
      case _Role.wholesaler:return 'Buy crops from farmers directly';
      case _Role.logistics: return 'Track & manage deliveries';
      default:              return '';
    }
  }

  @override
  Widget build(BuildContext context) {
    final size = MediaQuery.of(context).size;
    return Scaffold(
      backgroundColor: Colors.black,
      body: Stack(children: [
        // ── Hero GIF (same as commit 25bde14) ─────────────────────────
        Positioned.fill(
          child: Image.asset('assets/images/CropO GIF.webp',
              fit: BoxFit.cover)),

        // ── Role GIF overlay (fades in on role tap) ────────────────────
        if (_selected != _Role.none && _gifAsset.isNotEmpty)
          Positioned.fill(
            child: FadeTransition(
              opacity: _bgFade,
              child: Image.asset(_gifAsset, fit: BoxFit.cover,
                  key: ValueKey(_gifAsset),
                  cacheWidth: 720),
            )),

        // ── Dark gradient overlay ─────────────────────────────────────
        Positioned.fill(
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withOpacity(0.45),
                  Colors.black.withOpacity(0.30),
                  Colors.black.withOpacity(0.70),
                  Colors.black.withOpacity(0.92),
                ],
                stops: const [0.0, 0.3, 0.65, 1.0],
              ))),
        ),

        // ── Top section: logo + tagline ───────────────────────────────
        SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 24, 24, 0),
            child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              const Row(children: [
                _CropOLogo(size: 52),
              ]),
              const SizedBox(height: 6),
              // Tagline translates; brand word "Crop" in _CropOLogo stays English.
              TX(
                _selected == _Role.none
                    ? 'Your crops are waiting'
                    : _roleSubtitle,
                style: TextStyle(fontSize: 14,
                    color: Colors.white.withOpacity(0.75),
                    fontWeight: FontWeight.w500)),
            ])),
        ),

        // ── Role cards grid ───────────────────────────────────────────
        Positioned(
          left: 0, right: 0,
          bottom: _selected == _Role.none ? 60 : size.height * 0.44,
          child: Padding(
            padding: const EdgeInsets.symmetric(horizontal: 20),
            child: Column(children: [
              if (_selected == _Role.none)
                Padding(
                  padding: const EdgeInsets.only(bottom: 16),
                  child: TX('Choose your role to get started',
                      textAlign: TextAlign.center,
                      style: TextStyle(fontSize: 15,
                          fontWeight: FontWeight.w700,
                          color: Colors.white.withOpacity(0.9)))),
              Row(children: [
                _roleCard(_Role.farmer,    '🌾', 'Farmer',    const Color(0xFF2E7D32)),
                const SizedBox(width: 12),
                _roleCard(_Role.warehouse, '🏭', 'Warehouse', const Color(0xFF7B1FA2)),
              ]),
              const SizedBox(height: 12),
              Row(children: [
                _roleCard(_Role.wholesaler,'📦', 'Wholesaler',const Color(0xFFE65100)),
                const SizedBox(width: 12),
                _roleCard(_Role.logistics, '🚛', 'Logistics', const Color(0xFF0277BD)),
              ]),
            ])),
        ),

        // ── Login/Register panel (slides up when role selected) ───────
        if (_selected != _Role.none)
          Positioned(
            left: 0, right: 0, bottom: 0,
            child: SlideTransition(
              position: _panelSlide,
              child: _loginPanel(),
            )),
      ]),
    );
  }

  // ── Role card ─────────────────────────────────────────────────────────
  Widget _roleCard(_Role role, String emoji, String label, Color color) {
    final selected = _selected == role;
    return Expanded(
      child: GestureDetector(
        onTap: () => _selectRole(role),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 300),
          curve: Curves.easeOutCubic,
          height: selected ? 90 : 82,
          decoration: BoxDecoration(
            color: selected
                ? color.withOpacity(0.85)
                : Colors.white.withOpacity(0.10),
            borderRadius: BorderRadius.circular(20),
            border: Border.all(
                color: selected ? color : Colors.white.withOpacity(0.25),
                width: selected ? 2.5 : 1.5),
            boxShadow: selected ? [BoxShadow(
                color: color.withOpacity(0.5), blurRadius: 20,
                offset: const Offset(0, 6))] : null,
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(19),
            child: BackdropFilter(
              filter: ImageFilter.blur(sigmaX: 8, sigmaY: 8),
              child: Padding(
                padding: const EdgeInsets.all(14),
                child: Row(children: [
                  TX(emoji, style: TextStyle(fontSize: selected ? 26 : 22)),
                  const SizedBox(width: 10),
                  Expanded(child: TX(label,
                      style: TextStyle(
                          fontSize: 14, fontWeight: FontWeight.w800,
                          color: selected ? Colors.white : Colors.white.withOpacity(0.85)))),
                  if (selected)
                    const Icon(Icons.check_circle_rounded, color: Colors.white, size: 16),
                ]),
              ),
            ),
          ),
        ),
      ),
    );
  }

  // ── Login/Register panel ──────────────────────────────────────────────
  Widget _loginPanel() {
    final color = _roleColor;
    return Container(
      padding: EdgeInsets.fromLTRB(24, 20, 24, MediaQuery.of(context).padding.bottom + 24),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
        boxShadow: [BoxShadow(
            color: Colors.black.withOpacity(0.25), blurRadius: 24, offset: const Offset(0,-4))],
      ),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        // Handle
        Container(width: 40, height: 4,
            decoration: BoxDecoration(color: Colors.grey.shade300,
                borderRadius: BorderRadius.circular(2))),
        const SizedBox(height: 16),
        // Role indicator
        Row(mainAxisAlignment: MainAxisAlignment.center, children: [
          Container(padding: const EdgeInsets.all(8),
            decoration: BoxDecoration(color: color.withOpacity(0.10), shape: BoxShape.circle),
            child: Icon(_roleIcon(_selected), color: color, size: 22)),
          const SizedBox(width: 10),
          Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            TX(_roleTitle, style: TextStyle(
                fontSize: 17, fontWeight: FontWeight.w900, color: color)),
            TX(_roleSubtitle, style: const TextStyle(
                fontSize: 13, color: Colors.black38, fontWeight: FontWeight.w500)),
          ]),
        ]),
        const SizedBox(height: 20),
        const Divider(height: 1),
        const SizedBox(height: 16),

        if (_selected == _Role.farmer) ...[
          // Register
          _panelBtn('Register My Farm', Icons.agriculture_rounded, color, () {
            widget.onAction('register');
          }),
          const SizedBox(height: 10),
          // Phone login only
          _panelBtn('Login with Phone', Icons.phone_rounded, Colors.grey.shade700,
              () => _showPhoneLogin(context), outlined: true),
        ] else if (_selected == _Role.warehouse) ...[
          _panelBtn('Register Warehouse', Icons.warehouse_rounded, color, () {
            _showWarehouseSheet(context, register: true);
          }),
          const SizedBox(height: 10),
          _panelBtn('Login to Dashboard', Icons.login_rounded, color,
              () => _showWarehouseSheet(context, register: false),
              outlined: true),
        ] else if (_selected == _Role.wholesaler) ...[
          _panelBtn('Register as Wholesaler', Icons.shopping_cart_rounded, color, () {
            _showWholesalerSheet(context, register: true);
          }),
          const SizedBox(height: 10),
          _panelBtn('Login to Marketplace', Icons.login_rounded, color,
              () => _showWholesalerSheet(context, register: false),
              outlined: true),
        ] else if (_selected == _Role.logistics) ...[
          _panelBtn('Register as Logistics Partner', Icons.local_shipping_rounded, color, () {
            _showLogisticsSheet(context, register: true);
          }),
          const SizedBox(height: 10),
          _panelBtn('Login to Dashboard', Icons.login_rounded, color,
              () => _showLogisticsSheet(context, register: false),
              outlined: true),
        ],
      ]),
    );
  }

  IconData _roleIcon(_Role r) {
    switch (r) {
      case _Role.farmer:    return Icons.agriculture_rounded;
      case _Role.warehouse: return Icons.warehouse_rounded;
      case _Role.wholesaler:return Icons.shopping_cart_rounded;
      case _Role.logistics: return Icons.local_shipping_rounded;
      default:              return Icons.person_rounded;
    }
  }

  Widget _panelBtn(String label, IconData icon, Color color, VoidCallback? onTap,
      {bool outlined = false, bool disabled = false}) {
    return SizedBox(
      width: double.infinity,
      child: outlined
          ? OutlinedButton.icon(
              onPressed: disabled ? null : onTap,
              icon: Icon(icon, size: 18),
              label: TX(label, style: const TextStyle(fontWeight: FontWeight.w700)),
              style: OutlinedButton.styleFrom(
                foregroundColor: color,
                side: BorderSide(color: color.withOpacity(0.5), width: 1.5),
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
              ))
          : ElevatedButton.icon(
              onPressed: disabled ? null : onTap,
              icon: Icon(icon, size: 18),
              label: TX(label, style: const TextStyle(fontWeight: FontWeight.w800)),
              style: ElevatedButton.styleFrom(
                backgroundColor: color,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14)),
                elevation: 3,
              )),
    );
  }

  // ── Phone login sheet (farmer only) ──────────────────────────────────
  void _showPhoneLogin(BuildContext context) {
    final phoneCtrl = TextEditingController();
    final passCtrl  = TextEditingController();
    bool loading     = false;
    bool obscurePass = true;
    String? error;

    phoneCtrl.addListener(() => _isTypingNotifier.value =
        phoneCtrl.text.isNotEmpty || passCtrl.text.isNotEmpty);
    passCtrl.addListener(()  => _isTypingNotifier.value =
        phoneCtrl.text.isNotEmpty || passCtrl.text.isNotEmpty);

    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => StatefulBuilder(
        builder: (ctx, setSheet) {
          Future<void> doLogin() async {
            final phone = phoneCtrl.text.trim();
            final pass  = passCtrl.text;
            if (phone.isEmpty || pass.isEmpty) {
              setSheet(() => error = 'Please enter phone and password.'); return;
            }
            setSheet(() { loading = true; error = null; });
            try {
              final result = await ApiService.login(
                  phoneNumber: phone, password: pass);
              if (!context.mounted) return;
              Navigator.of(context).pop();
              widget.onLoginSuccess?.call(result);
            } catch (e) {
              setSheet(() { loading = false;
                error = ApiService.friendlyError(e); });
            }
          }

          return Padding(
            padding: EdgeInsets.only(bottom: MediaQuery.of(ctx).viewInsets.bottom),
            child: Container(
              padding: const EdgeInsets.all(24),
              decoration: const BoxDecoration(
                color: Colors.white,
                borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                Container(width: 40, height: 4,
                    decoration: BoxDecoration(color: Colors.grey.shade300,
                        borderRadius: BorderRadius.circular(2))),
                const SizedBox(height: 18),
                const TX('Farmer Login', style: TextStyle(
                    fontSize: 18, fontWeight: FontWeight.w900)),
                const SizedBox(height: 16),
                TextField(controller: phoneCtrl,
                  keyboardType: TextInputType.phone,
                  decoration: InputDecoration(
                    labelText: tr('Phone / Username'),
                    prefixIcon: const Icon(Icons.phone_rounded, size: 18,
                        color: Color(0xFF2E7D32)),
                    filled: true, fillColor: Colors.grey.shade50,
                    border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                    enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
                        borderSide: BorderSide(color: Colors.grey.shade200)),
                    focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
                        borderSide: const BorderSide(color: Color(0xFF2E7D32), width: 2)))),
                const SizedBox(height: 12),
                StatefulBuilder(builder: (_, setSub) =>
                  TextField(controller: passCtrl, obscureText: obscurePass,
                    decoration: InputDecoration(
                      labelText: tr('Password'),
                      prefixIcon: const Icon(Icons.lock_rounded, size: 18,
                          color: Color(0xFF2E7D32)),
                      suffixIcon: IconButton(
                          icon: Icon(obscurePass ? Icons.visibility_off : Icons.visibility,
                              size: 18, color: Colors.grey),
                          onPressed: () => setSub(() => obscurePass = !obscurePass)),
                      filled: true, fillColor: Colors.grey.shade50,
                      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
                          borderSide: BorderSide(color: Colors.grey.shade200)),
                      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
                          borderSide: const BorderSide(color: Color(0xFF2E7D32), width: 2))))),
                Align(
                  alignment: Alignment.centerRight,
                  child: TextButton(
                    onPressed: () async {
                      final result = await Navigator.of(context).push<bool>(
                          MaterialPageRoute(builder: (_) => const ForgotPasswordScreen()));
                      if (result == true && context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
                            content: Text('Password reset — you can log in with your new password now.')));
                      }
                    },
                    child: const TX('Forgot Password?', style: TextStyle(
                        fontSize: 13, color: Color(0xFF2E7D32), fontWeight: FontWeight.w600)),
                  ),
                ),
                if (error != null) ...[
                  const SizedBox(height: 10),
                  TX(error!, style: TextStyle(color: Colors.red.shade600, fontSize: 14)),
                ],
                const SizedBox(height: 16),
                SizedBox(width: double.infinity,
                  child: ElevatedButton(
                    onPressed: loading ? null : doLogin,
                    style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF2E7D32),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 16),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(14))),
                    child: loading
                        ? const SizedBox(width: 20, height: 20,
                            child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                        : const TX('Login', style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w800)))),
              ])));
        })).then((_) => _isTypingNotifier.value = false);
  }

  // ── Warehouse login/register bottom sheet ────────────────────────────────
  void _showWarehouseSheet(BuildContext context, {required bool register}) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _RoleBottomSheet(
        title: register ? 'Register Warehouse' : 'Warehouse Login',
        subtitle: register ? 'Create your warehouse account' : 'Login to your warehouse dashboard',
        accentColor: const Color(0xFF7B1FA2),
        icon: Icons.warehouse_rounded,
        isRegister: register,
        onLogin: (phone, pass) async {
          final res = await WarehouseManagerService.login(
              phoneNumber: phone, password: pass);
          final ok = res['success'] as bool? ?? false;
          if (!ok) throw Exception(res['message']?.toString() ?? 'Login failed');
          if (!context.mounted) return;
          Navigator.of(context).pop();
          Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => WarehouseManagerScreen(
                  startView: WMView.dashboard,
                  profile: res['data'] as Map<String,dynamic>? ?? {},
                  onBack: () => Navigator.of(context).pop())));
        },
        onRegister: () {
          Navigator.of(context).pop();
          Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => WarehouseManagerScreen(
                  startView: WMView.register,
                  onBack: () => Navigator.of(context).pop())));
        },
      ),
    );
  }

  // ── Wholesaler login/register bottom sheet ───────────────────────────────
  void _showWholesalerSheet(BuildContext context, {required bool register}) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _RoleBottomSheet(
        title: register ? 'Register as Wholesaler' : 'Wholesaler Login',
        subtitle: register ? 'Join as a crop marketplace buyer' : 'Login to your marketplace',
        accentColor: const Color(0xFF1565C0),
        icon: Icons.shopping_cart_rounded,
        isRegister: register,
        onLogin: (phone, pass) async {
          final res = await WholesalerService.login(
              username: phone, password: pass);
          if (!context.mounted) return;
          Navigator.of(context).pop();
          Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => WholesalerScreen(
                  startView: WSView.dashboard,
                  onBack: () => Navigator.of(context).pop())));
        },
        onRegister: () {
          Navigator.of(context).pop();
          Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => WholesalerScreen(
                  startView: WSView.register,
                  onBack: () => Navigator.of(context).pop())));
        },
      ),
    );
  }

  // ── Logistics login/register bottom sheet ───────────────────────────────
  void _showLogisticsSheet(BuildContext context, {required bool register}) {
    showModalBottomSheet(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => _RoleBottomSheet(
        title: register ? 'Register as Logistics Partner' : 'Logistics Login',
        subtitle: register ? 'Join as a transport provider' : 'Login to your logistics dashboard',
        accentColor: const Color(0xFF2E7D32),
        icon: Icons.local_shipping_rounded,
        isRegister: register,
        onLogin: (phone, pass) async {
          final res = await TransportService.login(
              credential: phone, password: pass);
          if (!context.mounted) return;
          Navigator.of(context).pop();
          Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => LogisticsScreen(
                  startView: LogisticsView.dashboard,
                  onBack: () => Navigator.of(context).pop())));
        },
        onRegister: () {
          Navigator.of(context).pop();
          Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => LogisticsScreen(
                  startView: LogisticsView.register,
                  onBack: () => Navigator.of(context).pop())));
        },
      ),
    );
  }
}

// ── Generic role login bottom sheet ─────────────────────────────────────────
class _RoleBottomSheet extends StatefulWidget {
  final String title, subtitle;
  final Color accentColor;
  final IconData icon;
  final bool isRegister;
  final Future<void> Function(String phone, String pass) onLogin;
  final VoidCallback onRegister;
  const _RoleBottomSheet({
    required this.title, required this.subtitle,
    required this.accentColor, required this.icon,
    required this.isRegister,
    required this.onLogin, required this.onRegister,
  });
  @override State<_RoleBottomSheet> createState() => _RoleBottomSheetState();
}

class _RoleBottomSheetState extends State<_RoleBottomSheet> {
  final _phoneCtrl = TextEditingController();
  final _passCtrl  = TextEditingController();
  bool _loading = false;
  bool _obscure = true;
  String? _error;

  @override void dispose() { _phoneCtrl.dispose(); _passCtrl.dispose(); super.dispose(); }

  Future<void> _submit() async {
    if (widget.isRegister) { widget.onRegister(); return; }
    final phone = _phoneCtrl.text.trim();
    final pass  = _passCtrl.text;
    if (phone.isEmpty || pass.isEmpty) {
      setState(() => _error = 'Please enter phone and password.'); return;
    }
    setState(() { _loading = true; _error = null; });
    try {
      await widget.onLogin(phone, pass);
    } catch (e) {
      if (mounted) {
        setState(() { _loading = false;
        _error = ApiService.friendlyError(e); });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: EdgeInsets.only(bottom: MediaQuery.of(context).viewInsets.bottom),
      child: Container(
        padding: const EdgeInsets.all(24),
        decoration: const BoxDecoration(
          color: Colors.white,
          borderRadius: BorderRadius.vertical(top: Radius.circular(24))),
        child: Column(mainAxisSize: MainAxisSize.min, children: [
          // Handle
          Center(child: Container(width: 40, height: 4,
              decoration: BoxDecoration(color: Colors.grey.shade300,
                  borderRadius: BorderRadius.circular(2)))),
          const SizedBox(height: 18),
          // Icon + title
          Row(children: [
            Container(width: 44, height: 44,
              decoration: BoxDecoration(color: widget.accentColor.withOpacity(0.10),
                  borderRadius: BorderRadius.circular(12)),
              child: Icon(widget.icon, color: widget.accentColor, size: 24)),
            const SizedBox(width: 12),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              TX(widget.title, style: const TextStyle(fontSize: 17,
                  fontWeight: FontWeight.w900, color: Color(0xFF1A1A2E))),
              TX(widget.subtitle, style: const TextStyle(fontSize: 13,
                  color: Colors.black45)),
            ])),
          ]),
          if (!widget.isRegister) ...[
            const SizedBox(height: 20),
            TextField(
              controller: _phoneCtrl,
              keyboardType: TextInputType.phone,
              decoration: InputDecoration(
                labelText: tr('Phone / Username'),
                prefixIcon: Icon(Icons.phone_rounded, size: 18, color: widget.accentColor),
                filled: true, fillColor: Colors.grey.shade50,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: Colors.grey.shade200)),
                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: widget.accentColor, width: 2)))),
            const SizedBox(height: 12),
            TextField(
              controller: _passCtrl,
              obscureText: _obscure,
              decoration: InputDecoration(
                labelText: tr('Password'),
                prefixIcon: Icon(Icons.lock_rounded, size: 18, color: widget.accentColor),
                suffixIcon: IconButton(
                    icon: Icon(_obscure ? Icons.visibility_off : Icons.visibility,
                        size: 18, color: Colors.grey),
                    onPressed: () => setState(() => _obscure = !_obscure)),
                filled: true, fillColor: Colors.grey.shade50,
                border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
                enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: Colors.grey.shade200)),
                focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
                    borderSide: BorderSide(color: widget.accentColor, width: 2)))),
            if (_error != null) ...[
              const SizedBox(height: 10),
              TX(_error!, style: TextStyle(fontSize: 14,
                  color: Colors.red.shade600, fontWeight: FontWeight.w600)),
            ],
          ],
          const SizedBox(height: 20),
          SizedBox(width: double.infinity, child: ElevatedButton(
            onPressed: _loading ? null : _submit,
            style: ElevatedButton.styleFrom(
                backgroundColor: widget.accentColor,
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 15),
                shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14))),
            child: _loading
                ? const SizedBox(width: 20, height: 20,
                    child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                : TX(widget.isRegister ? widget.title : 'Login',
                    style: const TextStyle(fontSize: 15, fontWeight: FontWeight.w800)))),
          const SizedBox(height: 8),
        ]),
      ),
    );
  }
}

// ── CropO logo — Flutter-drawn, fully transparent background ─────────────
// Matches the original logo: dark-green "Crop" text + circular blue/green "O"
// with a sprouting leaf inside. No image file needed.
class _CropOLogo extends StatelessWidget {
  final double size;
  const _CropOLogo({this.size = 52});

  @override
  Widget build(BuildContext context) {
    final textH = size * 0.65;   // text cap-height
    final circleD = size * 0.72; // diameter of the O circle

    return Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        // Brand word stays English — never run through TX/i18n.
        Text(
          'Crop',
          style: TextStyle(
            fontSize: textH,
            fontWeight: FontWeight.w900,
            color: const Color(0xFF1B5E20),
            letterSpacing: -1.0,
            height: 1.0,
          ),
        ),

        // ── The circular "O" — now the Asko rotating icon ─────────────
        ClipOval(
          child: SizedBox(
            width: circleD,
            height: circleD,
            child: AskoLogo(
              size: circleD,
              fit: BoxFit.cover,
            ),
          ),
        ),
      ],
    );
  }
}

class _OPainter extends CustomPainter {
  const _OPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final cx = size.width / 2;
    final cy = size.height / 2;
    final r  = size.width / 2;

    // ── Outer ring gradient (blue top-right → green bottom-left) ────
    final ringPaint = Paint()
      ..shader = const SweepGradient(
        colors: [
          Color(0xFF0288D1), // blue
          Color(0xFF00BCD4), // cyan
          Color(0xFF4CAF50), // green
          Color(0xFF8BC34A), // lime
          Color(0xFF0288D1), // back to blue
        ],
        stops: [0.0, 0.25, 0.55, 0.80, 1.0],
        startAngle: -1.2,
        endAngle:   4.9,
      ).createShader(Rect.fromCircle(center: Offset(cx, cy), radius: r))
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.28
      ..strokeCap = StrokeCap.round;

    canvas.drawCircle(Offset(cx, cy), r * 0.84, ringPaint);

    // ── Inner white fill ──────────────────────────────────────────────
    final innerPaint = Paint()
      ..color = const Color(0xFFFFFFFF)
      ..style = PaintingStyle.fill;
    canvas.drawCircle(Offset(cx, cy), r * 0.68, innerPaint);

    // ── Stem ─────────────────────────────────────────────────────────
    final stemPaint = Paint()
      ..color = const Color(0xFF4CAF50)
      ..style = PaintingStyle.stroke
      ..strokeWidth = r * 0.12
      ..strokeCap = StrokeCap.round;
    canvas.drawLine(
      Offset(cx, cy + r * 0.38),
      Offset(cx, cy - r * 0.12),
      stemPaint,
    );

    // ── Left leaf ────────────────────────────────────────────────────
    final leafL = Paint()
      ..shader = const LinearGradient(
        colors: [Color(0xFF388E3C), Color(0xFF66BB6A)],
        begin: Alignment.bottomRight,
        end: Alignment.topLeft,
      ).createShader(Rect.fromCircle(center: Offset(cx, cy), radius: r * 0.5));
    final pathL = Path()
      ..moveTo(cx, cy - r * 0.08)
      ..cubicTo(cx - r * 0.38, cy - r * 0.38,
                cx - r * 0.42, cy - r * 0.05,
                cx, cy - r * 0.08);
    canvas.drawPath(pathL, leafL..style = PaintingStyle.fill);

    // ── Right leaf ───────────────────────────────────────────────────
    final leafR = Paint()
      ..shader = const LinearGradient(
        colors: [Color(0xFF2E7D32), Color(0xFF81C784)],
        begin: Alignment.bottomLeft,
        end: Alignment.topRight,
      ).createShader(Rect.fromCircle(center: Offset(cx, cy), radius: r * 0.5));
    final pathR = Path()
      ..moveTo(cx, cy - r * 0.08)
      ..cubicTo(cx + r * 0.38, cy - r * 0.38,
                cx + r * 0.42, cy - r * 0.05,
                cx, cy - r * 0.08);
    canvas.drawPath(pathR, leafR..style = PaintingStyle.fill);
  }

  @override
  bool shouldRepaint(_OPainter old) => false;
}

/// Shown when Warehouse / Wholesaler / Transport is tapped — farmer-only
/// login is live; these roles stay closed until launch.
class _UnderMaintenanceSheet extends StatelessWidget {
  final String roleLabel;

  const _UnderMaintenanceSheet({required this.roleLabel});

  @override
  Widget build(BuildContext context) {
    final bottom = MediaQuery.paddingOf(context).bottom;
    return Container(
      margin: const EdgeInsets.fromLTRB(12, 0, 12, 12),
      padding: EdgeInsets.fromLTRB(20, 12, 20, 16 + bottom),
      decoration: BoxDecoration(
        color: Colors.white,
        borderRadius: BorderRadius.circular(28),
        boxShadow: const [
          BoxShadow(
            color: Color(0x330277BD),
            blurRadius: 24,
            offset: Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            width: 42,
            height: 4,
            margin: const EdgeInsets.only(bottom: 14),
            decoration: BoxDecoration(
              color: const Color(0xFFB0BEC5),
              borderRadius: BorderRadius.circular(99),
            ),
          ),
          Image.asset(
            'assets/images/under_maintenance.png',
            height: 210,
            fit: BoxFit.contain,
          ),
          const SizedBox(height: 12),
          const TX(
            'Under maintenance',
            style: TextStyle(
              fontSize: 22,
              fontWeight: FontWeight.w900,
              color: Color(0xFF01579B),
            ),
          ),
          const SizedBox(height: 8),
          Text(
            '$roleLabel will start soon.\nWe are polishing this experience — check back shortly.',
            textAlign: TextAlign.center,
            style: const TextStyle(
              fontSize: 14.5,
              height: 1.4,
              fontWeight: FontWeight.w600,
              color: Color(0xFF546E7A),
            ),
          ),
          const SizedBox(height: 18),
          SizedBox(
            width: double.infinity,
            child: FilledButton(
              onPressed: () => Navigator.of(context).pop(),
              style: FilledButton.styleFrom(
                backgroundColor: const Color(0xFF0277BD),
                foregroundColor: Colors.white,
                padding: const EdgeInsets.symmetric(vertical: 14),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                ),
              ),
              child: const TX(
                'Got it',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ),
        ],
      ),
    );
  }
}
