import 'package:flutter/material.dart';
import '../utils/mixpanel_events.dart';
import '../services/api_service.dart';
import '../services/crop_journey_service.dart';

import '../widgets/tx.dart';

// ═══════════════════════════════════════════════════════════════════════════
//  WHOLESALER  —  Register / Login / Dashboard
//  Endpoints: /api/farmers/wholesaler/
// ═══════════════════════════════════════════════════════════════════════════
enum WSView { roleChoice, register, login, dashboard }

class WholesalerScreen extends StatefulWidget {
  final VoidCallback onBack;
  final WSView startView;
  const WholesalerScreen(
      {super.key, required this.onBack, this.startView = WSView.roleChoice});
  @override
  State<WholesalerScreen> createState() => _WholesalerScreenState();
}

class _WholesalerScreenState extends State<WholesalerScreen> {
  late WSView _view;
  Map<String, dynamic>? _profile;

  @override
  void initState() {
    super.initState();
    // Track screen view
    MixpanelEvents.trackScreenViewed(screenName: 'Wholesaler');
    
    _view = widget.startView;
  }

  @override
  Widget build(BuildContext context) => switch (_view) {
        WSView.roleChoice => _WSRoleChoice(
            onRegister: () => setState(() => _view = WSView.register),
            onLogin: () => setState(() => _view = WSView.login),
            onBack: widget.onBack),
        WSView.register => _WSRegisterView(
            onBack: () => setState(() => _view = WSView.roleChoice),
            onSuccess: (p) => setState(() {
                  _profile = p;
                  _view = WSView.dashboard;
                })),
        WSView.login => _WSLoginView(
            onBack: () => setState(() => _view = WSView.roleChoice),
            onSuccess: (p) => setState(() {
                  _profile = p;
                  _view = WSView.dashboard;
                })),
        WSView.dashboard => _WSDashboard(
            profile: _profile ?? {},
            onLogout: () {
              WholesalerService.logout();
              setState(() {
                _profile = null;
                _view = WSView.roleChoice;
              });
            }),
      };
}

// ── Role choice ───────────────────────────────────────────────────────────
class _WSRoleChoice extends StatelessWidget {
  final VoidCallback onRegister, onLogin, onBack;
  const _WSRoleChoice(
      {required this.onRegister, required this.onLogin, required this.onBack});

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: const Color(0xFFFFF3E0),
        body: SafeArea(
            child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(children: [
            Align(
                alignment: Alignment.centerLeft,
                child: GestureDetector(
                    onTap: onBack,
                    child: Container(
                        padding: const EdgeInsets.all(8),
                        decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: Colors.white,
                            boxShadow: [
                              BoxShadow(
                                  color: Colors.black.withOpacity(0.08),
                                  blurRadius: 8)
                            ]),
                        child:
                            const Icon(Icons.arrow_back_rounded, size: 20)))),
            const Spacer(),
            Container(
                padding: const EdgeInsets.all(24),
                decoration: BoxDecoration(
                    gradient: const LinearGradient(
                        colors: [Color(0xFFE65100), Color(0xFFFF8F00)]),
                    borderRadius: BorderRadius.circular(28),
                    boxShadow: [
                      BoxShadow(
                          color: const Color(0xFFE65100).withOpacity(0.3),
                          blurRadius: 20,
                          offset: const Offset(0, 8))
                    ]),
                child: const Icon(Icons.shopping_cart_rounded,
                    size: 54, color: Colors.white)),
            const SizedBox(height: 24),
            const TX('Wholesaler',
                style: TextStyle(
                    fontSize: 26,
                    fontWeight: FontWeight.w900,
                    color: Color(0xFF1A1A2E))),
            const SizedBox(height: 8),
            const TX(
                'Buy crops directly from farmers.\nSee harvest schedules, prices & available stock.',
                textAlign: TextAlign.center,
                style: TextStyle(
                    fontSize: 14, color: Color(0xFF7E8A9A), height: 1.5)),
            const Spacer(),
            SizedBox(
                width: double.infinity,
                child: ElevatedButton(
                    onPressed: onRegister,
                    style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFFE65100),
                        foregroundColor: Colors.white,
                        padding: const EdgeInsets.symmetric(vertical: 18),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16)),
                        elevation: 4),
                    child: const TX('Register as Wholesaler',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w800)))),
            const SizedBox(height: 12),
            SizedBox(
                width: double.infinity,
                child: OutlinedButton(
                    onPressed: onLogin,
                    style: OutlinedButton.styleFrom(
                        foregroundColor: const Color(0xFFE65100),
                        side: const BorderSide(
                            color: Color(0xFFE65100), width: 2),
                        padding: const EdgeInsets.symmetric(vertical: 18),
                        shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16))),
                    child: const TX('Login to Marketplace',
                        style: TextStyle(
                            fontSize: 16, fontWeight: FontWeight.w800)))),
            const SizedBox(height: 24),
          ]),
        )),
      );
}

// ── Registration ──────────────────────────────────────────────────────────
class _WSRegisterView extends StatefulWidget {
  final VoidCallback onBack;
  final ValueChanged<Map<String, dynamic>> onSuccess;
  const _WSRegisterView({required this.onBack, required this.onSuccess});
  @override
  State<_WSRegisterView> createState() => _WSRegisterViewState();
}

class _WSRegisterViewState extends State<_WSRegisterView> {
  final _formKey = GlobalKey<FormState>();
  final _userCtrl = TextEditingController();
  final _nameCtrl = TextEditingController();
  final _bizCtrl = TextEditingController();
  final _phoneCtrl = TextEditingController();
  final _emailCtrl = TextEditingController();
  final _passCtrl = TextEditingController();
  final _cityCtrl = TextEditingController();
  final _licCtrl = TextEditingController();
  final _gstCtrl = TextEditingController();

  bool _loading = false, _obscure = true, _cropsLoading = true;
  String? _error;
  String? _cropTypesError;

  // Crop types loaded from /api/farmers/crop-types/
  List<Map<String, dynamic>> _cropTypes = []; // [{id, name}, ...]
  final Set<int> _selectedIds = {}; // selected crop type ids

  @override
  void initState() {
    super.initState();
    // Track screen view
    MixpanelEvents.trackScreenViewed(screenName: 'Wholesaler');
    
    _loadCropTypes();
  }

  Future<void> _loadCropTypes() async {
    try {
      final types = await WholesalerService.getCropTypes();
      if (mounted)
        setState(() {
          _cropTypes = types;
          _cropsLoading = false;
          _cropTypesError = types.isEmpty ? 'No crop types are configured on the server yet.' : null;
        });
    } catch (e) {
      if (mounted) setState(() {
        _cropTypesError = ApiService.friendlyError(e);
        _cropsLoading = false;
      });
    }
  }

  @override
  void dispose() {
    for (final c in [
      _userCtrl,
      _nameCtrl,
      _bizCtrl,
      _phoneCtrl,
      _emailCtrl,
      _passCtrl,
      _cityCtrl,
      _licCtrl,
      _gstCtrl
    ]) {
      c.dispose();
    }
    super.dispose();
  }

  Future<void> _submit() async {
    if (!_formKey.currentState!.validate()) return;
    if (_selectedIds.isEmpty) {
      setState(() => _error = 'Select at least one crop of interest');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await WholesalerService.register(
        username: _userCtrl.text.trim(),
        fullName: _nameCtrl.text.trim(),
        businessName: _bizCtrl.text.trim(),
        phone: _phoneCtrl.text.trim(),
        email: _emailCtrl.text.trim(),
        password: _passCtrl.text,
        city: _cityCtrl.text.trim(),
        licenseNumber: _licCtrl.text.trim(),
        cropInterestIds: _selectedIds.toList(),
        gstNumber: _gstCtrl.text.trim(),
      );
      if (!mounted) return;
      final ok = res['success'] as bool? ?? false;
      if (!ok) {
        final msg = res['message'];
        setState(() {
          _loading = false;
          _error = msg is Map
              ? msg.values.join(', ')
              : msg?.toString() ?? 'Registration failed';
        });
      } else {
        setState(() => _loading = false);
        widget.onSuccess(res['data'] as Map<String, dynamic>? ?? res);
      }
    } catch (e) {
      setState(() {
        _loading = false;
        _error = ApiService.friendlyError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: const Color(0xFFFFF3E0),
        appBar: AppBar(
            backgroundColor: const Color(0xFFE65100),
            foregroundColor: Colors.white,
            title: const TX('Register as Wholesaler',
                style: TextStyle(fontWeight: FontWeight.w800)),
            leading: IconButton(
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: widget.onBack),
            elevation: 0),
        body: Center(
            child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 640),
                child: Form(
                    key: _formKey,
                    child:
                        ListView(padding: const EdgeInsets.all(20), children: [
                      _sec('🔐 Account Credentials'),
                      _f(_userCtrl, 'Username *', Icons.account_circle_rounded,
                          hint: tr('e.g. trader_asha or use email'),
                          validator: (v) => v!.isEmpty ? 'Required' : null),
                      _f(_passCtrl, 'Password *', Icons.lock_rounded,
                          obscure: _obscure,
                          suffix: IconButton(
                              icon: Icon(
                                  _obscure
                                      ? Icons.visibility_off
                                      : Icons.visibility,
                                  size: 18,
                                  color: Colors.grey),
                              onPressed: () =>
                                  setState(() => _obscure = !_obscure)),
                          validator: (v) =>
                              (v?.length ?? 0) < 6 ? 'Min 6 characters' : null),
                      _sec('👤 Personal & Business'),
                      _f(_nameCtrl, 'Full Name *', Icons.person_rounded,
                          validator: (v) => v!.isEmpty ? 'Required' : null),
                      _f(_bizCtrl, 'Business / Company Name *',
                          Icons.business_rounded,
                          validator: (v) => v!.isEmpty ? 'Required' : null),
                      _sec('📍 Location & Contact'),
                      _f(_cityCtrl, 'City / District *',
                          Icons.location_city_rounded,
                          validator: (v) => v!.isEmpty ? 'Required' : null),
                      _f(_phoneCtrl, 'Phone Number *', Icons.phone_rounded,
                          keyboard: TextInputType.phone,
                          validator: (v) =>
                              (v?.length ?? 0) < 10 ? 'Invalid phone' : null),
                      _f(_emailCtrl, 'Email Address', Icons.email_rounded,
                          keyboard: TextInputType.emailAddress),
                      _sec('📄 Business Registration'),
                      _f(_licCtrl, 'License / Registration Number *',
                          Icons.badge_rounded,
                          validator: (v) => v!.isEmpty ? 'Required' : null),
                      _f(_gstCtrl, 'GST Number (optional)',
                          Icons.receipt_long_rounded),
                      _sec('🌾 Crops of Interest'),
                      const TX('Select the crops you want to buy from farmers:',
                          style: TextStyle(
                              fontSize: 14, color: Color(0xFF78909C))),
                      const SizedBox(height: 10),
                      if (_cropsLoading)
                        const Center(
                            child: Padding(
                                padding: EdgeInsets.all(16),
                                child: CircularProgressIndicator(
                                    color: Color(0xFFE65100))))
                      else if (_cropTypes.isEmpty)
                        Container(
                          padding: const EdgeInsets.all(12),
                          decoration: BoxDecoration(
                            color: Colors.red.shade50,
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(color: Colors.red.shade200),
                          ),
                          child: Row(children: [
                            Expanded(child: TX(
                              _cropTypesError ?? 'Could not load crop types.',
                              style: TextStyle(fontSize: 13, color: Colors.red.shade700),
                            )),
                            TextButton(
                              onPressed: _cropsLoading ? null : () {
                                setState(() {
                                  _cropsLoading = true;
                                  _cropTypesError = null;
                                });
                                _loadCropTypes();
                              },
                              child: const TX('Retry'),
                            ),
                          ]),
                        )
                      else ...[
                        DropdownButtonFormField<int>(
                          value: null,
                          isExpanded: true,
                          decoration: InputDecoration(
                            labelText: 'Add a crop of interest',
                            prefixIcon: const Icon(Icons.eco_outlined,
                                color: Color(0xFFE65100)),
                            filled: true,
                            fillColor: Colors.white,
                            border: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(12)),
                          ),
                          hint: const TX('Choose crop'),
                          items: _cropTypes.map((crop) {
                            final id = crop['id'] as int;
                            return DropdownMenuItem<int>(
                              value: id,
                              child: Text(crop['name'].toString()),
                            );
                          }).toList(),
                          onChanged: (id) {
                            if (id != null) setState(() => _selectedIds.add(id));
                          },
                        ),
                        if (_selectedIds.isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Wrap(spacing: 8, runSpacing: 4,
                            children: _cropTypes.where((crop) =>
                                _selectedIds.contains(crop['id'])).map((crop) =>
                              InputChip(
                                label: Text(crop['name'].toString()),
                                selected: true,
                                selectedColor: const Color(0xFFFFE0B2),
                                onDeleted: () => setState(() =>
                                    _selectedIds.remove(crop['id'])),
                              ),
                            ).toList(),
                          ),
                        ],
                      ],
                      if (_error != null) ...[
                        const SizedBox(height: 16),
                        Container(
                            padding: const EdgeInsets.all(14),
                            decoration: BoxDecoration(
                                color: Colors.red.shade50,
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(color: Colors.red.shade200)),
                            child: TX(_error!,
                                style: TextStyle(color: Colors.red.shade700))),
                      ],
                      const SizedBox(height: 28),
                      SizedBox(
                          width: double.infinity,
                          child: ElevatedButton(
                              onPressed: _loading ? null : _submit,
                              style: ElevatedButton.styleFrom(
                                  backgroundColor: const Color(0xFFE65100),
                                  foregroundColor: Colors.white,
                                  padding:
                                      const EdgeInsets.symmetric(vertical: 18),
                                  shape: RoundedRectangleBorder(
                                      borderRadius: BorderRadius.circular(16))),
                              child: _loading
                                  ? const CircularProgressIndicator(
                                      color: Colors.white, strokeWidth: 2)
                                  : const TX('Register',
                                      style: TextStyle(
                                          fontSize: 16,
                                          fontWeight: FontWeight.w800)))),
                      const SizedBox(height: 40),
                    ])))),
      );

  Widget _sec(String t) => Padding(
      padding: const EdgeInsets.symmetric(vertical: 12),
      child: TX(t,
          style: const TextStyle(
              fontSize: 15,
              fontWeight: FontWeight.w900,
              color: Color(0xFFBF360C))));

  Widget _f(TextEditingController ctrl, String label, IconData icon,
          {TextInputType? keyboard,
          bool obscure = false,
          Widget? suffix,
          String? Function(String?)? validator,
          String? hint}) =>
      Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: TextFormField(
              controller: ctrl,
              keyboardType: keyboard,
              obscureText: obscure,
              validator: validator,
              decoration: InputDecoration(
                  labelText: label,
                  hintText: hint,
                  prefixIcon:
                      Icon(icon, size: 18, color: const Color(0xFFE65100)),
                  suffixIcon: suffix,
                  filled: true,
                  fillColor: Colors.white,
                  border: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: Colors.grey.shade200)),
                  enabledBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide: BorderSide(color: Colors.grey.shade200)),
                  focusedBorder: OutlineInputBorder(
                      borderRadius: BorderRadius.circular(12),
                      borderSide:
                          const BorderSide(color: Color(0xFFE65100), width: 2)),
                  labelStyle: const TextStyle(fontSize: 14),
                  contentPadding: const EdgeInsets.symmetric(
                      horizontal: 14, vertical: 14))));
}

// ── Login ─────────────────────────────────────────────────────────────────
class _WSLoginView extends StatefulWidget {
  final VoidCallback onBack;
  final ValueChanged<Map<String, dynamic>> onSuccess;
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
      setState(() => _error = 'Enter username and password');
      return;
    }
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final res = await WholesalerService.login(
          username: _userCtrl.text.trim(), password: _passCtrl.text);
      if (!mounted) return;
      final ok = res['success'] as bool? ?? false;
      if (!ok) {
        setState(() {
          _loading = false;
          _error = res['message']?.toString() ?? 'Login failed';
        });
      } else {
        setState(() => _loading = false);
        widget.onSuccess(res['data'] as Map<String, dynamic>? ?? res);
      }
    } catch (e) {
      setState(() {
        _loading = false;
        _error = ApiService.friendlyError(e);
      });
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        backgroundColor: const Color(0xFFFFF3E0),
        appBar: AppBar(
            backgroundColor: const Color(0xFFE65100),
            foregroundColor: Colors.white,
            title: const TX('Wholesaler Login',
                style: TextStyle(fontWeight: FontWeight.w800)),
            leading: IconButton(
                icon: const Icon(Icons.arrow_back_rounded),
                onPressed: widget.onBack),
            elevation: 0),
        body: ListView(padding: const EdgeInsets.all(24), children: [
          const SizedBox(height: 20),
          TextField(
              controller: _userCtrl,
              decoration: _deco('Username', Icons.account_circle_rounded)),
          const SizedBox(height: 14),
          TextField(
              controller: _passCtrl,
              obscureText: _obscure,
              decoration: _deco('Password', Icons.lock_rounded,
                  suffix: IconButton(
                      icon: Icon(
                          _obscure ? Icons.visibility_off : Icons.visibility,
                          size: 18,
                          color: Colors.grey),
                      onPressed: () => setState(() => _obscure = !_obscure)))),
          if (_error != null) ...[
            const SizedBox(height: 12),
            TX(_error!,
                style: TextStyle(color: Colors.red.shade600, fontSize: 14)),
          ],
          const SizedBox(height: 24),
          SizedBox(
              width: double.infinity,
              child: ElevatedButton(
                  onPressed: _loading ? null : _login,
                  style: ElevatedButton.styleFrom(
                      backgroundColor: const Color(0xFFE65100),
                      foregroundColor: Colors.white,
                      padding: const EdgeInsets.symmetric(vertical: 18),
                      shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(16))),
                  child: _loading
                      ? const CircularProgressIndicator(
                          color: Colors.white, strokeWidth: 2)
                      : const TX('Login',
                          style: TextStyle(
                              fontSize: 16, fontWeight: FontWeight.w800)))),
        ]),
      );

  InputDecoration _deco(String l, IconData i, {Widget? suffix}) =>
      InputDecoration(
          labelText: l,
          prefixIcon: Icon(i, size: 18, color: const Color(0xFFE65100)),
          suffixIcon: suffix,
          filled: true,
          fillColor: Colors.white,
          border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
          enabledBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide: BorderSide(color: Colors.grey.shade200)),
          focusedBorder: OutlineInputBorder(
              borderRadius: BorderRadius.circular(12),
              borderSide:
                  const BorderSide(color: Color(0xFFE65100), width: 2)));
}

// ── Dashboard ─────────────────────────────────────────────────────────────
class _WSDashboard extends StatefulWidget {
  final Map<String, dynamic> profile;
  final VoidCallback onLogout;
  const _WSDashboard({required this.profile, required this.onLogout});
  @override
  State<_WSDashboard> createState() => _WSDashboardState();
}

class _WSDashboardState extends State<_WSDashboard>
    with SingleTickerProviderStateMixin {
  late TabController _tabs;
  List<Map<String, dynamic>> _farmers = [];
  List<Map<String, dynamic>> _crops = [];
  List<Map<String, dynamic>> _warehouses = [];
  List<Map<String, dynamic>> _orders = [];
  List<Map<String, dynamic>> _inventory = [];
  Map<String, dynamic> _dashboardData = {};
  bool _dashboardLoading = true;
  final TextEditingController _cropSearch = TextEditingController();
  bool _showWarehouseLots = true;
  bool _loadI = true;
  String? _inventoryError;
  bool _loadF = true, _loadC = true, _loadW = true, _loadO = true;
  String? _warehouseError, _orderError;
  bool _savingReceipt = false;

  @override
  void initState() {
    super.initState();
    // Track screen view
    MixpanelEvents.trackScreenViewed(screenName: 'Wholesaler');
    
    _tabs = TabController(length: 6, vsync: this);
    _fetchFarmers();
    _fetchCrops();
    _fetchWarehouses();
    _fetchOrders();
    _fetchInventory();
    _fetchDashboard();
  }

  @override
  void dispose() {
    _tabs.dispose();
    _cropSearch.dispose();
    super.dispose();
  }

  Future<void> _fetchDashboard() async {
    try {
      final data = await WholesalerService.getDashboard();
      if (mounted) setState(() { _dashboardData = data; _dashboardLoading = false; });
    } catch (_) {
      // Dashboard summary is optional; existing list-based metrics remain the fallback.
      if (mounted) setState(() => _dashboardLoading = false);
    }
  }

  int _dashboardCount(List<String> keys, int fallback) {
    for (final key in keys) {
      final value = _dashboardData[key];
      if (value is num) return value.toInt();
      final parsed = int.tryParse(value?.toString() ?? '');
      if (parsed != null) return parsed;
    }
    return fallback;
  }

  Future<void> _fetchFarmers() async {
    try {
      final f = await WholesalerService.getFarmerListings();
      if (mounted)
        setState(() {
          _farmers = f;
          _loadF = false;
        });
    } catch (_) {
      if (mounted) setState(() => _loadF = false);
    }
  }

  Future<void> _fetchCrops() async {
    try {
      final c = await WholesalerService.getAvailableCrops();
      if (mounted)
        setState(() {
          _crops = c;
          _loadC = false;
        });
    } catch (_) {
      if (mounted) setState(() => _loadC = false);
    }
  }

  Future<void> _fetchWarehouses() async {
    if (mounted) setState(() { _loadW = true; _warehouseError = null; });
    try {
      final rows = await WholesalerService.getWarehouses();
      if (mounted) setState(() { _warehouses = rows; _loadW = false; });
    } catch (e) {
      if (mounted) setState(() { _loadW = false; _warehouseError = ApiService.friendlyError(e); });
    }
  }

  Future<void> _fetchInventory() async {
    if (mounted) setState(() { _loadI = true; _inventoryError = null; });
    try {
      final rows = await WholesalerService.getInventory(crop: _cropSearch.text.trim());
      if (mounted) setState(() { _inventory = rows; _loadI = false; });
    } catch (e) {
      if (mounted) setState(() { _loadI = false; _inventoryError = ApiService.friendlyError(e); });
    }
  }

  Future<void> _fetchOrders() async {
    if (mounted) setState(() { _loadO = true; _orderError = null; });
    try {
      final rows = await WholesalerService.getOrders();
      if (mounted) setState(() { _orders = rows; _loadO = false; });
    } catch (e) {
      if (mounted) setState(() { _loadO = false; _orderError = ApiService.friendlyError(e); });
    }
  }

  Future<void> _recordReceipt() async {
    final batchCtrl = TextEditingController();
    final quantityCtrl = TextEditingController();
    final unitCtrl = TextEditingController(text: 'kg');
    final notesCtrl = TextEditingController();
    String quality = 'good';
    final values = await showDialog<Map<String, String>>(
      context: context,
      builder: (ctx) => StatefulBuilder(
        builder: (ctx, setDialogState) => AlertDialog(
          title: const Text('Record crop receipt'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                TextField(
                  controller: batchCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Batch ID',
                    hintText: 'CROP-8',
                  ),
                ),
                TextField(
                  controller: quantityCtrl,
                  keyboardType:
                      const TextInputType.numberWithOptions(decimal: true),
                  decoration: const InputDecoration(
                    labelText: 'Received quantity',
                  ),
                ),
                TextField(
                  controller: unitCtrl,
                  decoration: const InputDecoration(
                    labelText: 'Unit',
                  ),
                ),
                DropdownButtonFormField<String>(
                  value: quality,
                  decoration:
                      const InputDecoration(labelText: 'Quality assessment'),
                  items: const [
                    DropdownMenuItem(value: 'good', child: Text('Good')),
                    DropdownMenuItem(
                      value: 'acceptable_with_issues',
                      child: Text('Acceptable with issues'),
                    ),
                    DropdownMenuItem(value: 'poor', child: Text('Poor')),
                    DropdownMenuItem(
                        value: 'rejected', child: Text('Rejected')),
                  ],
                  onChanged: (value) =>
                      setDialogState(() => quality = value ?? 'good'),
                ),
                TextField(
                  controller: notesCtrl,
                  maxLines: 3,
                  decoration: const InputDecoration(labelText: 'Notes'),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancel'),
            ),
            ElevatedButton(
              onPressed: () => Navigator.pop(ctx, {
                'batch_id': batchCtrl.text.trim(),
                'quantity': quantityCtrl.text.trim(),
                'unit': unitCtrl.text.trim(),
                'notes': notesCtrl.text.trim(),
                'quality': quality,
              }),
              child: const Text('Submit receipt'),
            ),
          ],
        ),
      ),
    );
    batchCtrl.dispose();
    quantityCtrl.dispose();
    unitCtrl.dispose();
    notesCtrl.dispose();
    if (values == null || !mounted) return;

    final batchId = values['batch_id'] ?? '';
    final quantity = double.tryParse(values['quantity'] ?? '');
    if (batchId.isEmpty || quantity == null || quantity <= 0) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
              'Enter a batch ID and a received quantity greater than zero.'),
        ),
      );
      return;
    }

    setState(() => _savingReceipt = true);
    try {
      await CropJourneyService.recordReceiverReceipt(
        batchId: batchId,
        payload: {
          'received_quantity': quantity,
          'unit': values['unit'],
          'quality_grade': values['quality'],
          'notes': values['notes'],
          'received_at': DateTime.now().toUtc().toIso8601String(),
        },
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Crop receipt recorded.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(ApiService.friendlyError(e))),
        );
      }
    } finally {
      if (mounted) setState(() => _savingReceipt = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final name = widget.profile['business_name']?.toString() ??
        widget.profile['full_name']?.toString() ??
        'My Account';
    return Scaffold(
      backgroundColor: const Color(0xFFFFF3E0),
      body: NestedScrollView(
        headerSliverBuilder: (_, __) => [
          SliverAppBar(
            pinned: true,
            expandedHeight: 200,
            backgroundColor: const Color(0xFFE65100),
            foregroundColor: Colors.white,
            actions: [
              IconButton(
                tooltip: 'Record crop receipt',
                onPressed: _savingReceipt ? null : _recordReceipt,
                icon: _savingReceipt
                    ? const SizedBox(
                        width: 20,
                        height: 20,
                        child: CircularProgressIndicator(
                          strokeWidth: 2,
                          color: Colors.white,
                        ),
                      )
                    : const Icon(Icons.fact_check_outlined),
              ),
              IconButton(
                  icon: const Icon(Icons.logout_rounded),
                  onPressed: widget.onLogout),
            ],
            flexibleSpace: FlexibleSpaceBar(
              background: Container(
                decoration: const BoxDecoration(
                    gradient: LinearGradient(
                        colors: [Color(0xFFBF360C), Color(0xFFFF8F00)],
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight)),
                child: SafeArea(
                    child: Padding(
                  padding: const EdgeInsets.fromLTRB(20, 56, 20, 0),
                  child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(children: [
                          Container(
                              padding: const EdgeInsets.all(10),
                              decoration: BoxDecoration(
                                  color: Colors.white.withOpacity(0.15),
                                  borderRadius: BorderRadius.circular(14)),
                              child: const Icon(Icons.shopping_cart_rounded,
                                  color: Colors.white, size: 28)),
                          const SizedBox(width: 12),
                          Expanded(
                              child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                TX(name,
                                    style: const TextStyle(
                                        fontSize: 18,
                                        fontWeight: FontWeight.w900,
                                        color: Colors.white)),
                                TX(widget.profile['city']?.toString() ?? '',
                                    style: const TextStyle(
                                        fontSize: 14, color: Colors.white70)),
                              ])),
                        ]),
                      ]),
                )),
              ),
            ),
            bottom: TabBar(
                isScrollable: true,
                controller: _tabs,
                indicatorColor: Colors.white,
                indicatorWeight: 3,
                tabs: [
                  Tab(icon: const Icon(Icons.dashboard_rounded, size: 18), text: tr('Dashboard')),
                  Tab(icon: const Icon(Icons.search_rounded, size: 18), text: tr('Marketplace')),
                  Tab(icon: const Icon(Icons.warehouse_rounded, size: 18), text: tr('Warehouses')),
                  Tab(icon: const Icon(Icons.agriculture_rounded, size: 18), text: tr('Farmers')),
                  Tab(icon: const Icon(Icons.inventory_2_rounded, size: 18), text: tr('Crop Summary')),
                  Tab(icon: const Icon(Icons.receipt_long_rounded, size: 18), text: tr('Orders & History')),
                ]),
          ),
        ],
        body: TabBarView(controller: _tabs, children: [
          _dashboardTab(),
          _marketplaceTab(),
          _warehousesTab(),
          _farmersTab(),
          _cropsTab(),
          _ordersTab(),
        ]),
      ),
    );
  }

  Widget _dashboardTab() {
    final active = _orders.where((o) => !{'delivered','completed','cancelled','rejected'}.contains((o['status'] ?? o['order_status'] ?? '').toString().toLowerCase())).length;
    final pending = _orders.where((o) => (o['status'] ?? o['order_status'] ?? 'pending').toString().toLowerCase().contains('pending')).length;
    final paid = _orders.where((o) => (o['payment_status'] ?? '').toString().toLowerCase() == 'paid').length;
    return RefreshIndicator(
      color: const Color(0xFFE65100),
      onRefresh: () async { await Future.wait([_fetchDashboard(), _fetchFarmers(), _fetchCrops(), _fetchWarehouses(), _fetchOrders(), _fetchInventory()]); },
      child: ListView(padding: const EdgeInsets.all(16), children: [
        _dashboardOverview(),
        const SizedBox(height: 12),
        Wrap(spacing: 10, runSpacing: 10, children: [
          _summaryTile('Active orders', '${_dashboardCount(['active_orders','total_active_orders'], active)}', Icons.local_shipping_outlined),
          _summaryTile('Pending', '${_dashboardCount(['pending_orders','total_pending_orders'], pending)}', Icons.pending_actions_outlined),
          _summaryTile('Warehouse lots', '${_dashboardCount(['warehouse_lots','total_inventory_lots','available_lots'], _inventory.length)}', Icons.warehouse_outlined),
          _summaryTile('Paid orders', '${_dashboardCount(['paid_orders','total_paid_orders'], paid)}', Icons.verified_outlined),
        ]),
        const SizedBox(height: 16),
        _sectionHeading('Recent procurement activity', 'Latest orders and their current status'),
        if (_loadO) const Padding(padding: EdgeInsets.all(20), child: Center(child: CircularProgressIndicator()))
        else if (_orders.isEmpty) _empty('No order history yet', '📦', 'Orders will appear here after you place a request.')
        else ..._orders.take(5).map(_orderCard),
        const SizedBox(height: 8),
        _sectionHeading('Payment overview', 'Based only on payment fields returned by the backend'),
        _paymentOverview(),
      ]),
    );
  }

  Widget _summaryTile(String label, String value, IconData icon) => Container(
    width: 155, padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(16)),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(icon, color: const Color(0xFFE65100)), const SizedBox(height: 10),
      Text(value, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900, color: Color(0xFF263238))),
      Text(label, style: const TextStyle(fontSize: 12, color: Color(0xFF78909C))),
    ]),
  );

  Widget _sectionHeading(String title, String subtitle) => Padding(
    padding: const EdgeInsets.only(bottom: 10), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Text(title, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w900, color: Color(0xFF263238))),
      const SizedBox(height: 3), Text(subtitle, style: const TextStyle(fontSize: 12, color: Color(0xFF78909C))),
    ]));

  Widget _paymentOverview() {
    final known = _orders.where((o) => o.containsKey('payment_status') || o.containsKey('paid_amount') || o.containsKey('amount_due')).toList();
    if (known.isEmpty) return Container(padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)), child: const Text('Payment details are not available for this order yet.', style: TextStyle(color: Color(0xFF78909C))));
    final paidAmount = known.fold<double>(0, (sum, o) => sum + (double.tryParse('${o['paid_amount'] ?? 0}') ?? 0));
    final dueAmount = known.fold<double>(0, (sum, o) => sum + (double.tryParse('${o['amount_due'] ?? 0}') ?? 0));
    return Container(padding: const EdgeInsets.all(14), decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)), child: Row(children: [Expanded(child: _info('Paid', '₹${paidAmount.toStringAsFixed(2)}', '✅')), Expanded(child: _info('Due', '₹${dueAmount.toStringAsFixed(2)}', '🧾'))]));
  }

  Widget _marketplaceTab() {
    final query = _cropSearch.text.trim().toLowerCase();
    final farmerRows = _farmers.where((f) {
      if (query.isEmpty) return true;
      final hay = [f['crop_type'], f['crop_name'], f['crop'], f['farmer_name'], f['name'], f['location'], f['village']].map((e) => '$e').join(' ').toLowerCase();
      return hay.contains(query);
    }).toList();
    final lots = _inventory.where((w) {
      if (query.isEmpty) return true;
      final hay = [w['crop_name'], w['crop'], w['warehouse_name'], w['location'], w['quality_grade']].map((e) => '$e').join(' ').toLowerCase();
      return hay.contains(query);
    }).toList();
    return Column(children: [
      Padding(padding: const EdgeInsets.fromLTRB(16, 14, 16, 8), child: TextField(
        controller: _cropSearch, onChanged: (_) => setState(() {}), onSubmitted: (_) => _fetchInventory(),
        decoration: InputDecoration(prefixIcon: const Icon(Icons.search), hintText: 'Search crop, e.g. onion, wheat, tomato', suffixIcon: IconButton(icon: const Icon(Icons.refresh), onPressed: _fetchInventory), filled: true, fillColor: Colors.white, border: OutlineInputBorder(borderRadius: BorderRadius.circular(14), borderSide: BorderSide.none)),
      )),
      Padding(padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4), child: SegmentedButton<bool>(
        segments: const [ButtonSegment(value: false, label: Text('Farmers'), icon: Icon(Icons.agriculture)), ButtonSegment(value: true, label: Text('Warehouses with stock'), icon: Icon(Icons.warehouse))],
        selected: {_showWarehouseLots}, onSelectionChanged: (v) { setState(() => _showWarehouseLots = v.first); if (v.first && _inventory.isEmpty) _fetchInventory(); },
      )),
      Expanded(child: _showWarehouseLots
        ? (_loadI ? const Center(child: CircularProgressIndicator()) : _inventoryError != null && _inventory.isEmpty ? _loadError(_inventoryError!, _fetchInventory) : lots.isEmpty ? _empty('No matching warehouse stock', '🏬', 'Try another crop or refresh inventory. The backend inventory endpoint must return current available lots.') : RefreshIndicator(color: const Color(0xFFE65100), onRefresh: _fetchInventory, child: ListView(padding: const EdgeInsets.all(16), children: lots.map(_inventoryLotCard).toList())))
        : (_loadF ? const Center(child: CircularProgressIndicator()) : farmerRows.isEmpty ? _empty('No matching farmers', '🧑‍🌾', 'Try a different crop name. Crop details may still be updating for some farmers.') : ListView(padding: const EdgeInsets.all(16), children: farmerRows.map(_farmerCard).toList()))),
    ]);
  }

  Widget _inventoryLotCard(Map<String, dynamic> lot) {
    final crop = (lot['crop_name'] ?? lot['crop'] ?? 'Crop').toString();
    final warehouse = (lot['warehouse_name'] ?? (lot['warehouse'] is Map ? lot['warehouse']['name'] : null) ?? 'Warehouse').toString();
    final batch = (lot['batch_id'] ?? lot['batch_code'] ?? '').toString();
    final qty = lot['available_quantity'] ?? lot['available_qty'] ?? lot['quantity_available'] ?? lot['quantity'] ?? '--';
    final unit = lot['unit'] ?? 'kg';
    final price = lot['price_per_unit'] ?? lot['price_per_kg'] ?? lot['price'] ?? lot['offer_price'];
    return Card(color: Colors.white, elevation: 0, margin: const EdgeInsets.only(bottom: 10), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)), child: Padding(padding: const EdgeInsets.all(15), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [const CircleAvatar(backgroundColor: Color(0xFFFFF3E0), child: Icon(Icons.warehouse, color: Color(0xFFE65100))), const SizedBox(width: 10), Expanded(child: Text(crop, style: const TextStyle(fontWeight: FontWeight.w900, fontSize: 16))), Chip(label: Text((lot['quality_grade'] ?? lot['quality'] ?? 'Grade n/a').toString()))]),
      Text(warehouse, style: const TextStyle(fontWeight: FontWeight.w700)),
      const SizedBox(height: 5), Text('Batch: ${batch.isEmpty ? 'Not supplied' : batch}  •  Available: $qty $unit', style: const TextStyle(color: Color(0xFF607D8B))),
      if (price != null) Padding(padding: const EdgeInsets.only(top: 4), child: Text('Price: ₹$price / $unit', style: const TextStyle(color: Color(0xFF607D8B)))),
      const SizedBox(height: 8), Align(alignment: Alignment.centerRight, child: ElevatedButton.icon(onPressed: batch.isEmpty ? null : () => _showOrderDialog(lot), icon: const Icon(Icons.shopping_cart_outlined), label: const Text('Request to buy'), style: ElevatedButton.styleFrom(backgroundColor: const Color(0xFFE65100), foregroundColor: Colors.white))),
    ])));
  }

  Future<void> _showOrderDialog(Map<String, dynamic> lot) async {
    final qtyCtrl = TextEditingController();
    final priceCtrl = TextEditingController(text: '${lot['price_per_unit'] ?? lot['price_per_kg'] ?? lot['price'] ?? ''}');
    final maxQty = double.tryParse('${lot['available_quantity'] ?? lot['available_qty'] ?? lot['quantity_available'] ?? lot['quantity'] ?? ''}');
    final formKey = GlobalKey<FormState>();
    final result = await showDialog<bool>(context: context, builder: (ctx) => AlertDialog(title: Text('Request ${lot['crop_name'] ?? lot['crop'] ?? 'crop'}'), content: Form(key: formKey, child: Column(mainAxisSize: MainAxisSize.min, children: [TextFormField(controller: qtyCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: InputDecoration(labelText: 'Quantity (${lot['unit'] ?? 'kg'})'), validator: (v) { final n = double.tryParse(v ?? ''); if (n == null || n <= 0) return 'Enter a valid quantity'; if (maxQty != null && n > maxQty) return 'Exceeds available quantity'; return null; }), TextFormField(controller: priceCtrl, keyboardType: const TextInputType.numberWithOptions(decimal: true), decoration: const InputDecoration(labelText: 'Offer price per unit'), validator: (v) => (double.tryParse(v ?? '') ?? 0) <= 0 ? 'Enter a valid offer' : null)])), actions: [TextButton(onPressed: () => Navigator.pop(ctx, false), child: const Text('Cancel')), ElevatedButton(onPressed: () { if (formKey.currentState!.validate()) Navigator.pop(ctx, true); }, child: const Text('Submit request'))]));
    if (result == true && mounted) {
      final warehouseRaw = lot['warehouse_id'] ?? (lot['warehouse'] is Map ? lot['warehouse']['id'] : null) ?? lot['warehouse_profile_id'];
      final warehouseId = int.tryParse('$warehouseRaw');
      if (warehouseId == null) { ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('This inventory item is missing a valid warehouse ID.'))); } else {
        try { await WholesalerService.createOrder(warehouseId: warehouseId, batchId: '${lot['batch_id'] ?? lot['batch_code']}', quantity: double.parse(qtyCtrl.text), unit: '${lot['unit'] ?? 'kg'}', offerPrice: double.parse(priceCtrl.text)); await _fetchOrders(); if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Purchase request submitted.'))); }
        catch (e) { if (mounted) ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(ApiService.friendlyError(e)))); }
      }
    }
    qtyCtrl.dispose(); priceCtrl.dispose();
  }

  Widget _warehousesTab() {
    if (_loadW) return const Center(child: CircularProgressIndicator(color: Color(0xFFE65100)));
    if (_warehouseError != null && _warehouses.isEmpty) {
      return _loadError(_warehouseError!, _fetchWarehouses);
    }
    if (_warehouses.isEmpty) {
      return _empty('No warehouses available', '🏬',
          'Warehouses returned by the buyer directory will appear here.');
    }
    return RefreshIndicator(
      color: const Color(0xFFE65100),
      onRefresh: _fetchWarehouses,
      child: ListView(padding: const EdgeInsets.all(16), children: [
        _dashboardOverview(),
        const SizedBox(height: 12),
        ..._warehouses.map(_warehouseCard),
      ]),
    );
  }

  Widget _ordersTab() {
    if (_loadO) return const Center(child: CircularProgressIndicator(color: Color(0xFFE65100)));
    if (_orderError != null && _orders.isEmpty) {
      return _loadError(_orderError!, _fetchOrders);
    }
    if (_orders.isEmpty) {
      return _empty('No procurement orders yet', '📦',
          'Orders and their fulfilment status will appear here.');
    }
    return RefreshIndicator(
      color: const Color(0xFFE65100),
      onRefresh: _fetchOrders,
      child: ListView(padding: const EdgeInsets.all(16), children: [
        _dashboardOverview(),
        const SizedBox(height: 12),
        ..._orders.map(_orderCard),
      ]),
    );
  }

  Widget _dashboardOverview() {
    final activeOrders = _orders.where((o) {
      final status = (o['status'] ?? '').toString().toLowerCase();
      return !{'delivered', 'cancelled', 'rejected', 'complete', 'completed'}.contains(status);
    }).length;
    return Container(
      margin: const EdgeInsets.only(bottom: 4),
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18)),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text('Buyer profile', style: TextStyle(color: Color(0xFFE65100), fontWeight: FontWeight.w800)),
        const SizedBox(height: 10),
        Text('${widget.profile['full_name'] ?? 'Buyer'}  •  ${widget.profile['business_name'] ?? 'Business'}',
            style: const TextStyle(fontWeight: FontWeight.w700, color: Color(0xFF263238))),
        const SizedBox(height: 4),
        Text([
          if ((widget.profile['city'] ?? '').toString().isNotEmpty) widget.profile['city'].toString(),
          if ((widget.profile['phone'] ?? widget.profile['phone_number'] ?? '').toString().isNotEmpty) (widget.profile['phone'] ?? widget.profile['phone_number']).toString(),
          if ((widget.profile['email'] ?? '').toString().isNotEmpty) widget.profile['email'].toString(),
        ].join('  •  '), style: const TextStyle(color: Color(0xFF78909C), fontSize: 12)),
        if ((widget.profile['license_number'] ?? '').toString().isNotEmpty || (widget.profile['gst_number'] ?? '').toString().isNotEmpty) ...[
          const SizedBox(height: 4),
          Text([
            if ((widget.profile['license_number'] ?? '').toString().isNotEmpty) 'License: ${widget.profile['license_number']}',
            if ((widget.profile['gst_number'] ?? '').toString().isNotEmpty) 'GST: ${widget.profile['gst_number']}',
          ].join('  •  '), style: const TextStyle(color: Color(0xFF78909C), fontSize: 12)),
        ],
        if (widget.profile['crop_interests'] is List && (widget.profile['crop_interests'] as List).isNotEmpty) ...[
          const SizedBox(height: 8),
          Wrap(spacing: 6, runSpacing: 4, children: (widget.profile['crop_interests'] as List).map((crop) => Chip(
            label: Text(crop is Map ? (crop['name'] ?? crop['crop_name'] ?? 'Crop').toString() : crop.toString(), style: const TextStyle(fontSize: 11)),
            visualDensity: VisualDensity.compact,
            backgroundColor: const Color(0xFFFFF3E0),
            side: BorderSide.none,
          )).toList()),
        ],
        const SizedBox(height: 14),
        Wrap(spacing: 8, runSpacing: 8, children: [
          _metric('Warehouses', _dashboardCount(['total_warehouses','warehouses_count'], _warehouses.length), Icons.warehouse_rounded),
          _metric('Farmers', _dashboardCount(['total_farmers','farmers_count'], _farmers.length), Icons.agriculture_rounded),
          _metric('Crop listings', _dashboardCount(['total_crops','crop_listings'], _crops.length), Icons.grass_rounded),
          _metric('Active orders', _dashboardCount(['active_orders','total_active_orders'], activeOrders), Icons.local_shipping_rounded),
        ]),
      ]),
    );
  }

  Widget _metric(String label, int value, IconData icon) => Container(
    padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
    decoration: BoxDecoration(color: const Color(0xFFFFF3E0), borderRadius: BorderRadius.circular(12)),
    child: Row(mainAxisSize: MainAxisSize.min, children: [
      Icon(icon, size: 15, color: const Color(0xFFE65100)),
      const SizedBox(width: 5),
      Text('$value $label', style: const TextStyle(fontSize: 12, fontWeight: FontWeight.w700)),
    ]),
  );

  Widget _warehouseCard(Map<String, dynamic> w) {
    final name = (w['name'] ?? w['warehouse_name'] ?? w['business_name'] ?? 'Warehouse').toString();
    final location = (w['location'] ?? w['city'] ?? w['address'] ?? '--').toString();
    final capacity = w['capacity'] ?? w['storage_capacity'] ?? w['available_capacity'];
    final status = (w['status'] ?? (w['is_active'] == true ? 'Active' : '')).toString();
    final crops = w['crops'] ?? w['crop_types'];
    return Container(
      margin: const EdgeInsets.only(bottom: 12), padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(18), boxShadow: [BoxShadow(color: Colors.black.withOpacity(.04), blurRadius: 8)]),
      child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Row(children: [
          const CircleAvatar(backgroundColor: Color(0xFFFFF3E0), child: Icon(Icons.warehouse_rounded, color: Color(0xFFE65100))),
          const SizedBox(width: 12), Expanded(child: Text(name, style: const TextStyle(fontWeight: FontWeight.w800, fontSize: 16))),
          if (status.isNotEmpty) Chip(label: Text(status, style: const TextStyle(fontSize: 11)), visualDensity: VisualDensity.compact),
        ]),
        const SizedBox(height: 8),
        _warehouseDetail(Icons.location_on_outlined, location),
        if (capacity != null) _warehouseDetail(Icons.scale_outlined, 'Capacity: $capacity'),
        if (w['storage_type'] != null || w['facility_type'] != null) _warehouseDetail(Icons.ac_unit, 'Storage: ${w['storage_type'] ?? w['facility_type']}'),
        if (crops is List && crops.isNotEmpty) _warehouseDetail(Icons.grass_outlined, 'Handles: ${crops.map((e) => e is Map ? (e['name'] ?? e['crop_name'] ?? e['crop']).toString() : e.toString()).join(', ')}'),
        if (w['phone'] != null || w['phone_number'] != null || w['owner_phone'] != null) _warehouseDetail(Icons.call_outlined, 'Contact: ${w['phone'] ?? w['phone_number'] ?? w['owner_phone']}'),
      ]),
    );
  }

  Widget _warehouseDetail(IconData icon, String text) => Padding(
    padding: const EdgeInsets.only(top: 6),
    child: Row(children: [Icon(icon, size: 16, color: const Color(0xFF78909C)), const SizedBox(width: 7), Expanded(child: Text(text, style: const TextStyle(color: Color(0xFF607D8B), fontSize: 13))) ]),
  );

  Widget _loadError(String message, Future<void> Function() retry) => Center(
    child: Padding(
      padding: const EdgeInsets.all(28),
      child: Column(mainAxisSize: MainAxisSize.min, children: [
        const Icon(Icons.cloud_off_rounded, size: 42, color: Color(0xFFB0BEC5)),
        const SizedBox(height: 10),
        Text(message, textAlign: TextAlign.center, style: const TextStyle(color: Color(0xFF607D8B))),
        const SizedBox(height: 12),
        OutlinedButton.icon(onPressed: retry, icon: const Icon(Icons.refresh), label: const Text('Retry')),
      ]),
    ),
  );

  Widget _orderCard(Map<String, dynamic> o) {
    final status = (o['status'] ?? o['order_status'] ?? 'Pending').toString();
    final batch = (o['batch_id'] ?? o['batch'] ?? '--').toString();
    final qty = o['quantity'] ?? o['ordered_quantity'] ?? '--';
    final unit = o['unit'] ?? 'kg';
    final crop = o['crop_name'] ?? o['crop'] ?? 'Crop';
    final warehouse = o['warehouse_name'] ?? (o['warehouse'] is Map ? (o['warehouse']['name'] ?? o['warehouse']['warehouse_name']) : null) ?? '--';
    return Card(color: Colors.white, elevation: 0, margin: const EdgeInsets.only(bottom: 10), shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)), child: Padding(padding: const EdgeInsets.all(16), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Row(children: [Expanded(child: Text('$crop • $batch', style: const TextStyle(fontWeight: FontWeight.w800))), Chip(label: Text(status), visualDensity: VisualDensity.compact)]),
      const SizedBox(height: 6),
      Text('Warehouse: $warehouse', style: const TextStyle(color: Color(0xFF607D8B))),
      const SizedBox(height: 4),
      Text('Quantity: $qty $unit   •   Offer: ${o['offer_price'] ?? o['price'] ?? '--'}', style: const TextStyle(color: Color(0xFF607D8B))),
      if (o['payment_status'] != null || o['paid_amount'] != null || o['amount_due'] != null) ...[
        const SizedBox(height: 5),
        Text('Payment: ${o['payment_status'] ?? 'Not specified'}  •  Paid ₹${o['paid_amount'] ?? '--'}  •  Due ₹${o['amount_due'] ?? '--'}', style: const TextStyle(color: Color(0xFF607D8B), fontSize: 12)),
      ],
      if (o['timeline'] is List || o['history'] is List || o['status_history'] is List) ...[
        const SizedBox(height: 8),
        const Text('Order history', style: TextStyle(fontWeight: FontWeight.w800, fontSize: 12)),
        ...((o['timeline'] ?? o['history'] ?? o['status_history']) as List).take(3).map((event) => Padding(padding: const EdgeInsets.only(top: 3), child: Text('• ${(event is Map ? (event['status'] ?? event['event_type'] ?? event['message'] ?? 'Update') : event).toString()}${event is Map && event['created_at'] != null ? ' — ${event['created_at']}' : ''}', style: const TextStyle(color: Color(0xFF78909C), fontSize: 11)))),
      ],
      if (o['expected_delivery'] != null || o['delivery_date'] != null) ...[
        const SizedBox(height: 4), Text('Delivery: ${o['expected_delivery'] ?? o['delivery_date']}', style: const TextStyle(color: Color(0xFF607D8B))),
      ],
    ])));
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
    return ListView.builder(
        padding: const EdgeInsets.all(16),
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
    return ListView.builder(
        padding: const EdgeInsets.all(16),
        itemCount: _crops.length,
        itemBuilder: (_, i) => _cropCard(_crops[i]));
  }

  Widget _farmerCard(Map<String, dynamic> f) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            boxShadow: [
              BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 8)
            ]),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            CircleAvatar(
                radius: 24,
                backgroundColor: const Color(0xFFE65100).withOpacity(0.10),
                child: const TX('🧑‍🌾', style: TextStyle(fontSize: 22))),
            const SizedBox(width: 12),
            Expanded(
                child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                  TX(f['farmer_name']?.toString() ?? '--',
                      style: const TextStyle(
                          fontSize: 15,
                          fontWeight: FontWeight.w800,
                          color: Color(0xFF1A1A2E))),
                  TX(f['location']?.toString() ?? '--',
                      style: const TextStyle(
                          fontSize: 14, color: Color(0xFF78909C))),
                ])),
            if (f['phone'] != null)
              Container(
                  padding: const EdgeInsets.all(8),
                  decoration: BoxDecoration(
                      color: const Color(0xFFE65100).withOpacity(0.10),
                      borderRadius: BorderRadius.circular(10)),
                  child: const Icon(Icons.phone_rounded,
                      color: Color(0xFFE65100), size: 18)),
          ]),
          if ((f['phone'] ?? f['phone_number'] ?? '').toString().isNotEmpty || (f['email'] ?? '').toString().isNotEmpty) ...[
            const SizedBox(height: 6),
            Text([if ((f['phone'] ?? f['phone_number'] ?? '').toString().isNotEmpty) 'Phone: ${f['phone'] ?? f['phone_number']}', if ((f['email'] ?? '').toString().isNotEmpty) 'Email: ${f['email']}'].join('  •  '), style: const TextStyle(fontSize: 12, color: Color(0xFF78909C))),
          ],
          const SizedBox(height: 12),
          const Divider(),
          const SizedBox(height: 8),
          Wrap(spacing: 16, children: [
            _info('Crop', f['crop_type']?.toString() ?? '--', '🌾'),
            _info('Harvest', f['harvest_date']?.toString() ?? '--', '📅'),
            _info('Qty', '${f['quantity'] ?? '--'} kg', '⚖️'),
            _info('Price', '₹${f['price_per_kg'] ?? '--'}/kg', '💰'),
          ]),
        ]),
      );

  Widget _cropCard(Map<String, dynamic> c) => Container(
        margin: const EdgeInsets.only(bottom: 12),
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
            color: Colors.white,
            borderRadius: BorderRadius.circular(18),
            boxShadow: [
              BoxShadow(color: Colors.black.withOpacity(0.05), blurRadius: 8)
            ]),
        child: Row(children: [
          Container(
              padding: const EdgeInsets.all(14),
              decoration: BoxDecoration(
                  color: const Color(0xFFE65100).withOpacity(0.08),
                  borderRadius: BorderRadius.circular(14)),
              child: const TX('🌾', style: TextStyle(fontSize: 28))),
          const SizedBox(width: 14),
          Expanded(
              child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                TX(c['crop_name']?.toString() ?? '--',
                    style: const TextStyle(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: Color(0xFF1A1A2E))),
                const SizedBox(height: 4),
                Text(
                    '${c['total_quantity'] ?? '--'}${tr(' kg  •  ')}${c['number_of_farmers'] ?? '--'}${tr(' farmers')}',
                    style: const TextStyle(
                        fontSize: 13,
                        color: Color(0xFF78909C),
                        fontWeight: FontWeight.w600)),
                const SizedBox(height: 4),
                Text(
                    '${tr('Harvest: ')}${c['harvest_period'] ?? '--'}  •  ₹${c['average_price'] ?? '--'}${tr('/kg')}',
                    style: const TextStyle(
                        fontSize: 13, color: Color(0xFF78909C))),
              ])),
          TextButton.icon(
            onPressed: () {
              _tabs.animateTo(0);
              ScaffoldMessenger.of(context).showSnackBar(
                const SnackBar(content: Text('Choose a warehouse to source this crop.')),
              );
            },
            icon: const Icon(Icons.storefront_outlined, size: 16),
            label: const Text('Source'),
            style: TextButton.styleFrom(foregroundColor: const Color(0xFFE65100)),
          ),
        ]),
      );

  Widget _info(String label, String value, String emoji) =>
      Row(mainAxisSize: MainAxisSize.min, children: [
        TX(emoji, style: const TextStyle(fontSize: 14)),
        const SizedBox(width: 3),
        TX('$label: ',
            style: const TextStyle(fontSize: 13, color: Color(0xFF78909C))),
        TX(value,
            style: const TextStyle(
                fontSize: 13,
                fontWeight: FontWeight.w700,
                color: Color(0xFF1A1A2E))),
      ]);

  Widget _empty(String title, String emoji, String sub) => Center(
      child: Padding(
          padding: const EdgeInsets.all(32),
          child: Column(mainAxisSize: MainAxisSize.min, children: [
            TX(emoji, style: const TextStyle(fontSize: 48)),
            const SizedBox(height: 12),
            TX(title,
                style: const TextStyle(
                    fontSize: 16,
                    fontWeight: FontWeight.w800,
                    color: Color(0xFF1A1A2E))),
            const SizedBox(height: 6),
            TX(sub,
                textAlign: TextAlign.center,
                style: const TextStyle(
                    fontSize: 14, color: Color(0xFF78909C), height: 1.5)),
          ])));
}
