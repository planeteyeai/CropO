import 'package:flutter/material.dart';
import '../utils/mixpanel_events.dart';
import '../services/api_service.dart';
import '../utils/mixpanel_events.dart';

enum _FpStep { request, verify, reset }

/// Forgot Password — 3-step OTP flow matching the backend spec exactly:
/// request code (email OR phone) -> verify 6-digit code -> set new password.
/// The backend always emails the code, even when the farmer enters their
/// phone number (phone is only used to look the account up) — the UI
/// says this explicitly so nobody sits waiting for an SMS that isn't coming.
class ForgotPasswordScreen extends StatefulWidget {
  const ForgotPasswordScreen({super.key});

  @override
  State<ForgotPasswordScreen> createState() => _ForgotPasswordScreenState();
}

class _ForgotPasswordScreenState extends State<ForgotPasswordScreen> {
  _FpStep _step = _FpStep.request;
  final _identifierCtrl = TextEditingController();
  final _otpCtrl = TextEditingController();
  final _newPassCtrl = TextEditingController();
  final _confirmPassCtrl = TextEditingController();
  bool _loading = false;
  String? _error;
  bool _obscureNew = true;
  bool _obscureConfirm = true;

  // Per spec: contains '@' -> email lookup; otherwise -> phone identifier.
  bool get _isEmail => _identifierCtrl.text.trim().contains('@');

  @override
  void initState() {
    super.initState();
    MixpanelEvents.trackScreenViewed(screenName: 'Forgot Password');
  }

  @override
  void dispose() {
    _identifierCtrl.dispose();
    _otpCtrl.dispose();
    _newPassCtrl.dispose();
    _confirmPassCtrl.dispose();
    super.dispose();
  }

  String _cleanError(Object e) {
    final s = e.toString();
    return s.startsWith('Exception: ') ? s.substring(11) : s;
  }

  Future<void> _requestOtp() async {
    final value = _identifierCtrl.text.trim();
    if (value.isEmpty) {
      setState(() => _error = 'Enter your registered email or phone number.');
      return;
    }
    setState(() { _loading = true; _error = null; });
    try {
      _isEmail
          ? await ApiService.forgotPasswordOtp(email: value)
          : await ApiService.forgotPasswordOtp(identifier: value);
      if (!mounted) return;
      setState(() { _loading = false; _step = _FpStep.verify; });
    } catch (e) {
      if (!mounted) return;
      setState(() { _loading = false; _error = _cleanError(e); });
    }
  }

  Future<void> _verifyOtp() async {
    final otp = _otpCtrl.text.trim();
    if (otp.length != 6) {
      setState(() => _error = 'Enter the 6-digit code from your email.');
      return;
    }
    setState(() { _loading = true; _error = null; });
    try {
      final value = _identifierCtrl.text.trim();
      _isEmail
          ? await ApiService.verifyPasswordOtp(email: value, otp: otp)
          : await ApiService.verifyPasswordOtp(identifier: value, otp: otp);
      if (!mounted) return;
      setState(() { _loading = false; _step = _FpStep.reset; });
    } catch (e) {
      if (!mounted) return;
      setState(() { _loading = false; _error = _cleanError(e); });
    }
  }

  Future<void> _resetPassword() async {
    final newPass = _newPassCtrl.text;
    final confirm = _confirmPassCtrl.text;
    if (newPass.length < 8) {
      setState(() => _error = 'Password must be at least 8 characters.');
      return;
    }
    if (newPass != confirm) {
      setState(() => _error = 'Passwords do not match.');
      return;
    }
    setState(() { _loading = true; _error = null; });
    try {
      final value = _identifierCtrl.text.trim();
      if (_isEmail) {
        await ApiService.resetPasswordOtp(email: value, newPassword: newPass);
      } else {
        await ApiService.resetPasswordOtp(identifier: value, newPassword: newPass);
      }
      if (!mounted) return;
      Navigator.of(context).pop(true); // true = success, login screen can show a confirmation
    } catch (e) {
      if (!mounted) return;
      setState(() { _loading = false; _error = _cleanError(e); });
    }
  }

  String get _stepTitle {
    switch (_step) {
      case _FpStep.request: return 'Reset your password';
      case _FpStep.verify:  return 'Enter verification code';
      case _FpStep.reset:   return 'Set a new password';
    }
  }

  String get _stepSubtitle {
    switch (_step) {
      case _FpStep.request:
        return "Enter your registered email or phone number. We'll email you "
            'a 6-digit code — even if you enter a phone number, the code '
            'still goes to your registered email, not by SMS.';
      case _FpStep.verify:
        return 'Enter the 6-digit code sent to your email. It expires in 5 minutes.';
      case _FpStep.reset:
        return 'Choose a new password for your account.';
    }
  }

  String get _primaryLabel {
    switch (_step) {
      case _FpStep.request: return 'Send Code';
      case _FpStep.verify:  return 'Verify Code';
      case _FpStep.reset:   return 'Reset Password';
    }
  }

  VoidCallback get _primaryAction {
    switch (_step) {
      case _FpStep.request: return _requestOtp;
      case _FpStep.verify:  return _verifyOtp;
      case _FpStep.reset:   return _resetPassword;
    }
  }

  InputDecoration _fieldDecoration(String label, IconData icon, {Widget? suffix}) {
    return InputDecoration(
      labelText: label,
      prefixIcon: Icon(icon, size: 18, color: const Color(0xFF2E7D32)),
      suffixIcon: suffix,
      filled: true, fillColor: Colors.grey.shade50,
      border: OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
      enabledBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
          borderSide: BorderSide(color: Colors.grey.shade200)),
      focusedBorder: OutlineInputBorder(borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: Color(0xFF2E7D32), width: 2)),
    );
  }

  List<Widget> _stepFields() {
    switch (_step) {
      case _FpStep.request:
        return [
          TextField(
            controller: _identifierCtrl,
            keyboardType: TextInputType.emailAddress,
            decoration: _fieldDecoration('Email or Phone Number', Icons.person_rounded),
          ),
        ];
      case _FpStep.verify:
        return [
          TextField(
            controller: _otpCtrl,
            keyboardType: TextInputType.number,
            maxLength: 6,
            decoration: _fieldDecoration('6-digit code', Icons.pin_rounded).copyWith(counterText: ''),
          ),
        ];
      case _FpStep.reset:
        return [
          StatefulBuilder(builder: (_, setSub) => TextField(
            controller: _newPassCtrl,
            obscureText: _obscureNew,
            decoration: _fieldDecoration('New Password', Icons.lock_rounded,
                suffix: IconButton(
                    icon: Icon(_obscureNew ? Icons.visibility_off : Icons.visibility, size: 18, color: Colors.grey),
                    onPressed: () => setSub(() => _obscureNew = !_obscureNew))),
          )),
          const SizedBox(height: 12),
          StatefulBuilder(builder: (_, setSub) => TextField(
            controller: _confirmPassCtrl,
            obscureText: _obscureConfirm,
            decoration: _fieldDecoration('Confirm New Password', Icons.lock_rounded,
                suffix: IconButton(
                    icon: Icon(_obscureConfirm ? Icons.visibility_off : Icons.visibility, size: 18, color: Colors.grey),
                    onPressed: () => setSub(() => _obscureConfirm = !_obscureConfirm))),
          )),
        ];
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: Colors.white,
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 0,
        iconTheme: const IconThemeData(color: Colors.black87),
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.fromLTRB(24, 8, 24, 24),
          child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
            const Icon(Icons.lock_reset_rounded, size: 48, color: Color(0xFF2E7D32)),
            const SizedBox(height: 16),
            Text(_stepTitle, style: const TextStyle(fontSize: 22, fontWeight: FontWeight.w900)),
            const SizedBox(height: 8),
            Text(_stepSubtitle, style: const TextStyle(fontSize: 14, color: Colors.black54, height: 1.4)),
            const SizedBox(height: 24),
            ..._stepFields(),
            if (_error != null) ...[
              const SizedBox(height: 14),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(12),
                decoration: BoxDecoration(color: const Color(0xFFFFEBEE), borderRadius: BorderRadius.circular(10)),
                child: Text(_error!, style: const TextStyle(color: Color(0xFFC62828), fontSize: 13)),
              ),
            ],
            const SizedBox(height: 24),
            SizedBox(width: double.infinity, child: ElevatedButton(
              onPressed: _loading ? null : _primaryAction,
              style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF2E7D32), foregroundColor: Colors.white,
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(14))),
              child: _loading
                  ? const SizedBox(width: 20, height: 20,
                      child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white))
                  : Text(_primaryLabel, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w800)),
            )),
            if (_step == _FpStep.verify) ...[
              const SizedBox(height: 8),
              Center(child: TextButton(
                onPressed: _loading ? null : _requestOtp,
                child: const Text('Resend code', style: TextStyle(color: Color(0xFF2E7D32))),
              )),
            ],
          ]),
        ),
      ),
    );
  }
}
