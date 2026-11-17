import 'package:flutter/material.dart';
import '../utils/mixpanel_events.dart';
import 'package:url_launcher/url_launcher.dart';
import '../services/api_service.dart';
import 'shipment_event_sheets.dart';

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
  void initState() { super.initState();
    // Track screen view
    MixpanelEvents.trackScreenViewed(screenName: 'Logistics');
     _view = widget.startView; }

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
  final _vehNameCtrl = TextEditingController();
  final _capacityCtrl = TextEditingController();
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
                     _emailCtrl,_licCtrl,_vehNumCtrl,_vehNameCtrl,_capacityCtrl]) {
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
        vehicleName:     _vehNameCtrl.text.trim(),
        capacity:        num.tryParse(_capacityCtrl.text.trim()),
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
    body: Center(child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 640),
      child: Form(key: _formKey,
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
        _f(_vehNameCtrl, 'Vehicle Model / Name', Icons.local_shipping_rounded,
            hint: tr('e.g. Tata Ace'),),
        _f(_capacityCtrl, 'Load Capacity (kg) *', Icons.scale_rounded,
            keyboard: const TextInputType.numberWithOptions(decimal: true),
            hint: tr('e.g. 1500'),
            validator: (v) {
              final capacity = num.tryParse((v ?? '').trim());
              return capacity == null || capacity <= 0 ? 'Enter capacity above zero' : null;
            }),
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
            TextSpan(text: tr('Already registered? '), style: const TextStyle(color: Colors.black45)),
            TextSpan(text: tr('Login'), style: const TextStyle(color: _kBlue, fontWeight: FontWeight.w800)),
          ])))),
        const SizedBox(height: 40),
      ])))),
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
    body: ListView(padding: const EdgeInsets.all(24), children: [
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
            TextSpan(text: tr("Don't have an account? "), style: const TextStyle(color: Colors.black45)),
            TextSpan(text: tr('Register'), style: const TextStyle(color: _kBlue, fontWeight: FontWeight.w800)),
          ])))),
      ]),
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
  bool _savingProfile = false;
  bool _savingAvailability = false;
  bool _availabilityActive = false;
  bool _jobsLoading = true;
  Map<String,dynamic> _profile = {};
  List<Map<String, dynamic>> _jobs = [];
  String? _jobsError;

  @override
  void initState() {
    super.initState();
    // Track screen view
    MixpanelEvents.trackScreenViewed(screenName: 'Logistics');
    
    _profile = widget.profile;
    _availabilityActive = _readAvailability(_profile);
    _fetchProfile();
    _loadJobs();
  }

  bool _readAvailability(Map<String, dynamic> profile) {
    final vehicles = profile['vehicles'];
    final vehicle = vehicles is List && vehicles.isNotEmpty && vehicles.first is Map
        ? Map<String, dynamic>.from(vehicles.first as Map)
        : <String, dynamic>{};
    final availability = profile['availability'] ?? vehicle['availability'];
    final status = (profile['availability_status'] ??
            vehicle['availability_status'] ??
            (availability is Map ? availability['status'] : null) ??
            vehicle['status'] ?? '')
        .toString().toLowerCase();
    return status == 'active' || status == 'available' ||
        profile['is_available'] == true || vehicle['is_available'] == true;
  }

  Future<void> _fetchProfile() async {
    try {
      final p = await TransportService.getProfile();
      if (mounted) setState(() {
        _profile = p;
        _availabilityActive = _readAvailability(p);
      });
    } catch (_) {}
  }

  Future<void> _loadJobs() async {
    if (TransportService.token?.isNotEmpty != true) {
      if (mounted) setState(() {
        _jobsLoading = false;
        _jobsError = 'Sign in to sync assigned transport jobs.';
      });
      return;
    }
    if (mounted) setState(() { _jobsLoading = true; _jobsError = null; });
    try {
      final jobs = await TransportService.getMyJobs();
      if (mounted) setState(() { _jobs = jobs; _jobsLoading = false; });
    } catch (e) {
      if (mounted) setState(() {
        _jobsError = ApiService.friendlyError(e);
        _jobsLoading = false;
      });
    }
  }

  Future<void> _editProfile() async {
    final name = TextEditingController(
        text: (_profile['name'] ?? _profile['full_name'] ?? _profile['owner_name'] ?? '').toString());
    final location = TextEditingController(
        text: (_profile['location'] ?? _profile['address'] ?? '').toString());
    final phone = TextEditingController(
        text: (_profile['phone_number'] ?? _profile['phone'] ?? _profile['mobile'] ?? '').toString());
    final email = TextEditingController(text: (_profile['email'] ?? '').toString());
    final license = TextEditingController(
        text: (_profile['license_number'] ?? _profile['license'] ?? '').toString());
    final vehicleNumber = TextEditingController(
        text: (_profile['vehicle_number'] ?? _profile['vehicle_no'] ?? '').toString());
    final vehicleName = TextEditingController(
        text: (_profile['vehicle_name'] ?? '').toString());
    final capacity = TextEditingController(
        text: (_profile['capacity'] ?? '').toString());
    String category = _profile['vehicle_category']?.toString() ?? 'truck';

    final values = await showDialog<Map<String, dynamic>>(
      context: context,
      builder: (dialogContext) => StatefulBuilder(
        builder: (context, setDialogState) => AlertDialog(
          title: const Text('Edit transport profile'),
          content: SingleChildScrollView(
            child: Column(mainAxisSize: MainAxisSize.min, children: [
              TextField(controller: name, decoration: const InputDecoration(labelText: 'Name')),
              TextField(controller: location, decoration: const InputDecoration(labelText: 'Location')),
              TextField(controller: phone, keyboardType: TextInputType.phone,
                  decoration: const InputDecoration(labelText: 'Phone')),
              TextField(controller: email, keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(labelText: 'Email')),
              TextField(controller: license, decoration: const InputDecoration(labelText: 'License number')),
              TextField(controller: vehicleNumber,
                  decoration: const InputDecoration(labelText: 'Vehicle number')),
              TextField(controller: vehicleName,
                  decoration: const InputDecoration(labelText: 'Vehicle name (optional)')),
              TextField(controller: capacity, keyboardType: TextInputType.number,
                  decoration: const InputDecoration(labelText: 'Capacity (optional)')),
              DropdownButtonFormField<String>(
                value: category,
                decoration: const InputDecoration(labelText: 'Vehicle category'),
                items: const [
                  DropdownMenuItem(value: 'truck', child: Text('Truck')),
                  DropdownMenuItem(value: 'mini_truck', child: Text('Mini truck')),
                  DropdownMenuItem(value: 'van', child: Text('Van')),
                  DropdownMenuItem(value: 'tractor', child: Text('Tractor')),
                  DropdownMenuItem(value: 'tempo', child: Text('Tempo')),
                  DropdownMenuItem(value: 'other', child: Text('Other')),
                ],
                onChanged: (value) {
                  if (value != null) setDialogState(() => category = value);
                },
              ),
            ]),
          ),
          actions: [
            TextButton(onPressed: () => Navigator.pop(dialogContext), child: const Text('Cancel')),
            ElevatedButton(
              onPressed: () => Navigator.pop(dialogContext, {
                'name': name.text.trim(),
                'location': location.text.trim(),
                'phone_number': phone.text.trim(),
                'email': email.text.trim(),
                'license_number': license.text.trim(),
                'vehicle_number': vehicleNumber.text.trim().toUpperCase(),
                'vehicle_category': category,
                if (vehicleName.text.trim().isNotEmpty)
                  'vehicle_name': vehicleName.text.trim(),
                if (capacity.text.trim().isNotEmpty)
                  'capacity': num.tryParse(capacity.text.trim()) ?? capacity.text.trim(),
              }),
              child: const Text('Save'),
            ),
          ],
        ),
      ),
    );
    for (final controller in [name, location, phone, email, license, vehicleNumber, vehicleName, capacity]) {
      controller.dispose();
    }
    if (values == null || !mounted) return;

    setState(() => _savingProfile = true);
    try {
      final updated = await TransportService.updateProfile(values);
      if (!mounted) return;
      setState(() => _profile = {..._profile, ...updated, ...values});
      ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Transport profile updated.')));
      await _fetchProfile();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(ApiService.friendlyError(e))));
      }
    } finally {
      if (mounted) setState(() => _savingProfile = false);
    }
  }

  void _openTransportJobs() {
    Navigator.of(context).push(MaterialPageRoute(
        builder: (_) => const _TransportJobsScreen())).then((_) => _loadJobs());
  }

  Future<void> _setDriverAvailability() async {
    final activate = !_availabilityActive;
    final now = DateTime.now();
    var date = DateTime(now.year, now.month, now.day);
    var from = const TimeOfDay(hour: 8, minute: 0);
    var to = const TimeOfDay(hour: 18, minute: 0);
    if (activate) {
      final pickedDate = await showDatePicker(
        context: context,
        initialDate: date,
        firstDate: DateTime(now.year, now.month, now.day),
        lastDate: DateTime(now.year + 1, now.month, now.day),
      );
      if (pickedDate == null || !mounted) return;
      date = pickedDate;
      final pickedFrom = await showTimePicker(context: context, initialTime: from);
      if (pickedFrom == null || !mounted) return;
      from = pickedFrom;
      final pickedTo = await showTimePicker(context: context, initialTime: to);
      if (pickedTo == null || !mounted) return;
      to = pickedTo;
    }

    String formatTime(TimeOfDay time) =>
        '${time.hour.toString().padLeft(2, '0')}:${time.minute.toString().padLeft(2, '0')}:00';
    final dateValue = '${date.year}-${date.month.toString().padLeft(2, '0')}-${date.day.toString().padLeft(2, '0')}';
    final vehicleNumber = (_profile['vehicle_number'] ?? _profile['vehicle_no'] ?? '')
        .toString().trim();
    if (vehicleNumber.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('Add a vehicle number to your profile first.')));
      return;
    }
    setState(() => _savingAvailability = true);
    try {
      final response = await TransportService.setDriverVehicleAvailability(
        status: activate ? 'active' : 'inactive',
        availableDate: dateValue,
        availableFrom: activate ? formatTime(from) : '00:00:00',
        availableTo: activate ? formatTime(to) : '23:59:00',
        vehicleNumber: vehicleNumber,
      );
      if (!mounted) return;
      setState(() {
        _availabilityActive = activate;
        if (response['data'] is Map) {
          _profile = {..._profile, 'availability': response['data']};
        }
      });
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(
        content: Text(activate
            ? 'Vehicle published for farmer bookings.'
            : 'Vehicle removed from farmer availability.'),
      ));
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(ApiService.friendlyError(e))));
      }
    } finally {
      if (mounted) setState(() => _savingAvailability = false);
    }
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
    final signedIn = TransportService.token?.isNotEmpty == true;
    final name    = (_profile['name'] ?? _profile['full_name'] ?? _profile['owner_name'])?.toString() ?? 'Transport Partner';
    final loc     = (_profile['location'] ?? _profile['address'])?.toString() ?? '--';
    final phone   = (_profile['phone_number'] ?? _profile['phone'] ?? _profile['mobile'])?.toString() ?? '--';
    final license = (_profile['license_number'] ?? _profile['license'])?.toString() ?? '--';
    final vehNum  = (_profile['vehicle_number'] ?? _profile['vehicle_no'])?.toString() ?? '--';
    final vehCat  = _profile['vehicle_category']?.toString() ?? '--';

    return Scaffold(
      backgroundColor: const Color(0xFFF4F7FB),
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
                        Text('${_availabilityActive ? tr('Available — ') : tr('Unavailable — ')}$vehCat', style: const TextStyle(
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
            if (!signedIn) _sessionNotice(),
            Row(children: [
              Expanded(child: _metricCard('Assigned jobs', _jobs.length.toString(),
                  Icons.assignment_outlined, const Color(0xFF1565C0))),
              const SizedBox(width: 8),
              Expanded(child: _metricCard('In transit', _jobs.where((job) {
                final status = '${job['current_journey_status'] ?? job['status'] ?? ''}'.toLowerCase();
                return status.contains('transit') || status.contains('picked');
              }).length.toString(), Icons.local_shipping_outlined, const Color(0xFF00897B))),
              const SizedBox(width: 8),
              Expanded(child: _metricCard('Availability', _availabilityActive ? 'Live' : 'Off',
                  Icons.radar_rounded, _availabilityActive ? const Color(0xFF2E7D32) : Colors.grey)),
            ]),
            const SizedBox(height: 16),
            _availabilityCard(signedIn),
            const SizedBox(height: 18),
            Row(children: [
              Expanded(child: _sectionLabel('SUPPLY CHAIN WORK QUEUE')),
              TextButton(onPressed: _openTransportJobs, child: const Text('All jobs')),
            ]),
            _jobsPreview(signedIn),
            const SizedBox(height: 18),
            _infoCard('Vehicle Information', [
              _row(Icons.local_shipping_rounded, 'Vehicle No.', vehNum),
              _row(Icons.category_rounded,       'Category',    vehCat.toUpperCase()),
              if (_profile['vehicle_name'] != null)
                _row(Icons.directions_car_rounded, 'Vehicle name', _profile['vehicle_name'].toString()),
              if (_profile['capacity'] != null)
                _row(Icons.scale_rounded, 'Capacity', _profile['capacity'].toString()),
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
            _workflowCard(),
            const SizedBox(height: 14),
            // Quick actions
            _sectionLabel('⚡ Quick Actions'),
            const SizedBox(height: 10),
            GridView.count(crossAxisCount: 2, shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              crossAxisSpacing: 10, mainAxisSpacing: 10, childAspectRatio: 2.4,
              children: [
                _actionBtn(_savingProfile ? 'Saving profile...' : 'Update Profile', Icons.edit_rounded),
                _actionBtn(_savingAvailability
                    ? 'Updating availability...'
                    : _availabilityActive ? 'Set unavailable' : 'Publish vehicle',
                    Icons.event_available_rounded),
                _actionBtn('Bookings / Jobs', Icons.assignment_rounded),
              ]),
            const SizedBox(height: 30),
          ]),
        )),
      ]),
    );
  }

  Widget _sessionNotice() => Container(
    margin: const EdgeInsets.only(bottom: 14),
    padding: const EdgeInsets.all(14),
    decoration: BoxDecoration(color: const Color(0xFFFFF3E0),
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: const Color(0xFFFFCC80))),
    child: Row(children: [
      const Icon(Icons.lock_outline_rounded, color: Color(0xFFEF6C00)),
      const SizedBox(width: 10),
      const Expanded(child: Text('Transport session is not authenticated. Sign in again to sync jobs or publish this vehicle.')),
      TextButton(onPressed: widget.onLogout, child: const Text('Sign in')),
    ]),
  );

  Widget _metricCard(String title, String value, IconData icon, Color color) => Container(
    padding: const EdgeInsets.all(12),
    decoration: BoxDecoration(color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: const Color(0xFFE7ECF2))),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      Icon(icon, color: color, size: 19),
      const SizedBox(height: 9),
      Text(value, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w900)),
      const SizedBox(height: 2),
      Text(title, maxLines: 1, overflow: TextOverflow.ellipsis,
          style: const TextStyle(fontSize: 11, color: Colors.black54)),
    ]),
  );

  Widget _availabilityCard(bool signedIn) {
    final raw = _profile['availability'];
    final availability = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    final date = availability['available_date'] ?? _profile['available_date'];
    final from = availability['available_from'] ?? _profile['available_from'];
    final to = availability['available_to'] ?? _profile['available_to'];
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(color: Colors.white,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(color: const Color(0xFFE7ECF2))),
      child: Row(children: [
        Container(width: 42, height: 42,
          decoration: BoxDecoration(
            color: (_availabilityActive ? Colors.green : Colors.grey).withOpacity(.12),
            borderRadius: BorderRadius.circular(12)),
          child: Icon(Icons.event_available_outlined,
              color: _availabilityActive ? Colors.green : Colors.grey)),
        const SizedBox(width: 12),
        Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(_availabilityActive ? 'Visible to farmer bookings' : 'Not listed for bookings',
              style: const TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 3),
          Text(date != null ? '$date · ${from ?? '--'}–${to ?? '--'}' :
              'Set a date and service hours to publish your vehicle.',
              style: const TextStyle(fontSize: 12, color: Colors.black54)),
        ])),
        if (signedIn) IconButton(
          tooltip: 'Set availability',
          onPressed: _savingAvailability ? null : _setDriverAvailability,
          icon: const Icon(Icons.edit_calendar_outlined, color: _kBlue)),
      ]),
    );
  }

  Widget _jobsPreview(bool signedIn) {
    if (!signedIn) return const _EmptyQueue(
        message: 'Sign in to load assigned farm and warehouse trips.');
    if (_jobsLoading) return const Padding(padding: EdgeInsets.all(20),
        child: Center(child: CircularProgressIndicator()));
    if (_jobsError != null) return _EmptyQueue(message: _jobsError!,
        action: TextButton(onPressed: _loadJobs, child: const Text('Retry')));
    if (_jobs.isEmpty) return const _EmptyQueue(message:
        'No accepted transport bookings. Assigned jobs appear here with batch and contact details.');
    return Column(children: _jobs.take(2).map((job) {
      final ids = job['batch_ids'];
      final batch = job['batch_id'] ??
          (ids is List && ids.isNotEmpty ? ids.first : 'Batch pending');
      final booking = job['booking_id'] ?? job['id'] ?? '--';
      final status = '${job['current_journey_status'] ?? job['status'] ?? 'assigned'}'
          .replaceAll('_', ' ');
      final pickup = job['pickup_location'] ?? job['pickup_address'] ?? 'Pickup pending';
      final destination = job['destination_location'] ?? job['delivery_address'] ??
          job['destination'] ?? 'Destination pending';
      return Card(
        margin: const EdgeInsets.only(bottom: 9), color: Colors.white,
        child: ListTile(
          leading: const CircleAvatar(backgroundColor: Color(0xFFE3F2FD),
              child: Icon(Icons.local_shipping_outlined, color: _kBlue)),
          title: Text('Booking $booking · $batch', maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(fontWeight: FontWeight.w800)),
          subtitle: Text('$status\n$pickup → $destination', maxLines: 2,
              overflow: TextOverflow.ellipsis),
          isThreeLine: true,
          trailing: const Icon(Icons.chevron_right_rounded),
          onTap: _openTransportJobs,
        ),
      );
    }).toList());
  }

  Widget _workflowCard() => Container(
    padding: const EdgeInsets.all(16),
    decoration: BoxDecoration(color: Colors.white,
      borderRadius: BorderRadius.circular(16),
      border: Border.all(color: const Color(0xFFE7ECF2))),
    child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Text('Farm → warehouse → buyer', style: TextStyle(fontWeight: FontWeight.w900)),
      const SizedBox(height: 12),
      _workflowStep('1', 'Accept assigned booking', 'Check the batch ID, pickup, destination and contact details.'),
      _workflowStep('2', 'Record farm pickup', 'Confirm the crop is loaded; this updates the batch journey.'),
      _workflowStep('3', 'Warehouse handoff', 'Warehouse confirms arrival and inspects quality.'),
      _workflowStep('4', 'Onward buyer delivery', 'Record onward pickup only for an assigned buyer leg.'),
    ]),
  );

  Widget _workflowStep(String number, String title, String hint) => Padding(
    padding: const EdgeInsets.only(bottom: 11),
    child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
      CircleAvatar(radius: 13, backgroundColor: const Color(0xFFE3F2FD),
        child: Text(number, style: const TextStyle(color: _kBlue,
            fontSize: 12, fontWeight: FontWeight.w800))),
      const SizedBox(width: 10),
      Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
        Text(title, style: const TextStyle(fontSize: 13, fontWeight: FontWeight.w800)),
        Text(hint, style: const TextStyle(fontSize: 12, color: Colors.black54)),
      ])),
    ]),
  );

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
    onTap: _savingProfile || _savingAvailability ? null : () {
      if (label == 'Update Profile') {
        _editProfile();
      } else if (label == 'Bookings / Jobs') {
        _openTransportJobs();
      } else if (label == 'Publish vehicle' || label == 'Set unavailable') {
        _setDriverAvailability();
      }
    },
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

class _EmptyQueue extends StatelessWidget {
  final String message;
  final Widget? action;
  const _EmptyQueue({required this.message, this.action});

  @override
  Widget build(BuildContext context) => Container(
    width: double.infinity,
    padding: const EdgeInsets.all(18),
    decoration: BoxDecoration(color: Colors.white,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: const Color(0xFFE7ECF2))),
    child: Column(children: [
      const Icon(Icons.route_outlined, size: 30, color: _kBlue),
      const SizedBox(height: 8),
      Text(message, textAlign: TextAlign.center,
          style: const TextStyle(color: Colors.black54)),
      if (action != null) action!,
    ]),
  );
}

class _TransportJobsScreen extends StatefulWidget {
  const _TransportJobsScreen();

  @override
  State<_TransportJobsScreen> createState() => _TransportJobsScreenState();
}

class _TransportJobsScreenState extends State<_TransportJobsScreen> {
  bool _loading = true;
  String? _error;
  List<Map<String, dynamic>> _jobs = [];

  @override
  void initState() {
    super.initState();
    // Track screen view
    MixpanelEvents.trackScreenViewed(screenName: 'Logistics');
    
    _load();
  }

  Future<void> _load() async {
    setState(() {
      _loading = true;
      _error = null;
    });
    try {
      final jobs = await TransportService.getMyJobs();
      if (mounted) setState(() { _jobs = jobs; _loading = false; });
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = ApiService.friendlyError(e);
          _loading = false;
        });
      }
    }
  }

  List<String> _batchIds(Map<String, dynamic> job) {
    final values = <String>[];
    final list = job['batch_ids'];
    if (list is List) {
      values.addAll(list.map((value) => value.toString().trim())
          .where((value) => value.isNotEmpty));
    }
    final direct = job['batch_id']?.toString().trim();
    if (direct != null && direct.isNotEmpty) values.add(direct);
    final batch = job['batch'];
    if (batch is Map) {
      final nested = batch['batch_id']?.toString().trim();
      if (nested != null && nested.isNotEmpty) values.add(nested);
    }
    final cropBatch = job['crop_batch'];
    if (cropBatch is Map) {
      final nested = cropBatch['batch_id']?.toString().trim();
      if (nested != null && nested.isNotEmpty) values.add(nested);
    }
    return values.toSet().toList();
  }

  bool _isOnwardJob(Map<String, dynamic> job) {
    final direction = '${job['journey_direction'] ?? job['direction'] ?? job['leg'] ?? ''}'
        .toLowerCase();
    final status = '${job['current_journey_status'] ?? job['status'] ?? ''}'
        .toLowerCase();
    return direction.contains('buyer') ||
        direction.contains('onward') ||
        status.contains('onward') ||
        status.contains('to_buyer');
  }

  Future<void> _recordJobEvent(Map<String, dynamic> job, String batchId) async {
    if (batchId.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(const SnackBar(
          content: Text('This booking has no batch ID. Ask the warehouse to link the crop batch.')));
      return;
    }
    final recorded = await showPickupSheet(
      context,
      batchId: batchId,
      tokenProvider: () => TransportService.token,
      onward: _isOnwardJob(job),
    );
    if (recorded == true && mounted) await _load();
  }

  Widget _contactRow(String label, dynamic raw, {
    String? flatName,
    String? flatPhone,
  }) {
    final person = raw is Map ? Map<String, dynamic>.from(raw) : <String, dynamic>{};
    final name = (person['name'] ?? person['full_name'] ?? person['farmer_name'] ??
            person['warehouse_name'] ?? person['business_name'] ?? flatName ?? '')
        .toString();
    final phone = (person['phone_number'] ?? person['phone'] ?? person['mobile'] ?? flatPhone ?? '')
        .toString();
    if (name.isEmpty && phone.isEmpty) return const SizedBox.shrink();
    return Row(children: [
      Expanded(child: Text('$label: ${name.isEmpty ? 'Contact' : name}')),
      if (phone.isNotEmpty)
        IconButton(
          tooltip: 'Call $label',
          onPressed: () => launchUrl(Uri.parse('tel:$phone')),
          icon: const Icon(Icons.call_outlined, size: 18),
        ),
    ]);
  }

  Widget _jobCard(Map<String, dynamic> job) {
    final batchIds = _batchIds(job);
    final bookingId = (job['booking_id'] ?? job['id'] ?? '--').toString();
    final status = (job['current_journey_status'] ?? job['status'] ?? 'assigned')
        .toString()
        .replaceAll('_', ' ');
    final onward = _isOnwardJob(job);
    return Card(
      margin: const EdgeInsets.only(bottom: 12),
      child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text('Booking $bookingId', style: const TextStyle(fontWeight: FontWeight.w800)),
          const SizedBox(height: 4),
          Text('Batch${batchIds.length == 1 ? '' : 'es'}: ${batchIds.isEmpty ? 'Not linked' : batchIds.join(', ')}'),
          Text('Status: $status'),
          if (job['vehicle_number'] != null)
            Text('Vehicle: ${job['vehicle_number']}'),
          if (job['quantity'] != null || job['unit'] != null)
            Text('Load: ${job['quantity'] ?? '--'} ${job['unit'] ?? ''}'),
          if (job['pickup_location'] != null || job['pickup_address'] != null)
            Text('Pickup: ${job['pickup_location'] ?? job['pickup_address']}'),
          if (job['destination_location'] != null || job['delivery_address'] != null || job['destination'] != null)
            Text('Destination: ${job['destination_location'] ?? job['delivery_address'] ?? job['destination']}'),
          _contactRow('Farmer', job['farmer'] ?? job['farmer_contact'],
              flatName: job['farmer_name']?.toString(),
              flatPhone: job['farmer_phone']?.toString() ?? job['farmer_phone_number']?.toString()),
          _contactRow('Warehouse', job['warehouse'] ?? job['warehouse_contact'],
              flatName: job['warehouse_name']?.toString(),
              flatPhone: job['warehouse_phone']?.toString() ?? job['warehouse_phone_number']?.toString()),
          if (batchIds.isNotEmpty) ...[
            const SizedBox(height: 8),
            ...batchIds.map((batchId) => Padding(
              padding: const EdgeInsets.only(bottom: 7),
              child: SizedBox(
                width: double.infinity,
                child: ElevatedButton.icon(
                  onPressed: () => _recordJobEvent(job, batchId),
                  icon: Icon(onward ? Icons.route_rounded : Icons.local_shipping_rounded),
                  label: Text('${onward ? 'Record onward pickup' : 'Record pickup'} · $batchId'),
                ),
              ),
            )),
          ],
        ]),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(
          title: const Text('Bookings & Transport Jobs'),
          actions: [IconButton(onPressed: _loading ? null : _load, icon: const Icon(Icons.refresh))],
        ),
        body: _loading
            ? const Center(child: CircularProgressIndicator())
            : _error != null
                ? Center(child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Column(mainAxisSize: MainAxisSize.min, children: [
                      Text(_error!, textAlign: TextAlign.center),
                      const SizedBox(height: 12),
                      ElevatedButton(onPressed: _load, child: const Text('Retry')),
                    ]),
                  ))
                : _jobs.isEmpty
                    ? const Center(child: Text('No transport jobs assigned yet.'))
                    : RefreshIndicator(
                        onRefresh: _load,
                        child: ListView.builder(
                          padding: const EdgeInsets.all(12),
                          itemCount: _jobs.length,
                          itemBuilder: (_, i) => _jobCard(_jobs[i]),
                        ),
                      ),
      );
}
