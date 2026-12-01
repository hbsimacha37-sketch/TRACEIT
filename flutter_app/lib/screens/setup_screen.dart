import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:uuid/uuid.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import '../services/api.dart';
import '../services/storage.dart';
import '../theme.dart';
import 'home_screen.dart';

class SetupScreen extends StatefulWidget {
  const SetupScreen({super.key});
  @override
  State<SetupScreen> createState() => _SetupScreenState();
}

class _SetupScreenState extends State<SetupScreen> {
  final _phone   = TextEditingController();
  final _name    = TextEditingController();
  final _pin     = TextEditingController();
  final _pin2    = TextEditingController();
  final _trusted = TextEditingController();
  bool _busy = false;
  String? _error;

  Future<void> _register() async {
    final phone = _phone.text.trim();
    final pin   = _pin.text.trim();

    if (phone.isEmpty) { _err('Enter your phone number'); return; }
    if (pin.length < 4) { _err('PIN must be at least 4 digits'); return; }
    if (pin != _pin2.text.trim()) { _err('PINs do not match'); return; }

    final trusted = _trusted.text
        .split(RegExp(r'[,\n]'))
        .map((s) => s.trim())
        .where((s) => s.isNotEmpty)
        .toList();

    setState(() { _busy = true; _error = null; });

    try {
      final info = await DeviceInfoPlugin().androidInfo;
      String uid = await Storage.getUid() ?? '';
      if (uid.isEmpty) {
        uid = const Uuid().v4();
        await Storage.saveUid(uid);
      }

      final deviceName = _name.text.trim().isEmpty
          ? '${info.manufacturer} ${info.model}'
          : _name.text.trim();

      // Read SIM ICCID for change detection (optional — never blocks registration)
      String? simIccid;
      try {
        final simInfo = await const MethodChannel('traceit/admin')
            .invokeMethod<Map>('getSimInfo')
            .timeout(const Duration(seconds: 5));
        simIccid = simInfo?['iccid'] as String?;
        if (simIccid != null && simIccid.isNotEmpty) {
          await Storage.saveRegisteredIccid(simIccid);
        }
      } catch (_) {
        // SIM info unavailable — registration continues without it
      }

      // Check Device Admin status to report to server
      bool? adminActive;
      try {
        adminActive = await const MethodChannel('traceit/admin')
            .invokeMethod<bool>('isAdmin')
            .timeout(const Duration(seconds: 5));
      } catch (_) {
        adminActive = false;
      }

      final r = await Api.register(
        phone:    phone,
        uid:      uid,
        name:     deviceName,
        pin:      pin,
        trusted:  trusted,
        simIccid: simIccid,
        adminActive: adminActive,
      );

      if (r['ok'] == true) {
        await Storage.savePhone(phone);
        await Storage.saveTrusted(trusted);
        await Storage.setRegistered(true);
        // Also save device_name for HomeScreen display
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('device_name', deviceName);
        // Kick the already-running background service to ping immediately
        FlutterBackgroundService().invoke('stopService');
        await Future.delayed(const Duration(milliseconds: 500));
        final svc = FlutterBackgroundService();
        await svc.startService();
        if (!mounted) return;
        Navigator.pushReplacement(
          context,
          MaterialPageRoute(builder: (_) => const HomeScreen()),
        );
        // Request Device Admin activation after navigation completes so the
        // system dialog appears on a fully-settled activity (avoids auto-dismiss
        // on Android 12+ when the dialog is launched mid-route-transition).
        await Future.delayed(const Duration(milliseconds: 300));
        try {
          await const MethodChannel('traceit/admin').invokeMethod('requestAdmin');
        } catch (_) {}
      } else {
        _err(r['error'] ?? 'Registration failed');
      }
    } catch (e) {
      _err(e.toString());
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  void _err(String msg) => setState(() => _error = msg);

  @override
  void dispose() {
    _phone.dispose();
    _name.dispose();
    _pin.dispose();
    _pin2.dispose();
    _trusted.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF5F7FB),
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Card(
              shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(20)),
              elevation: 8,
              child: Padding(
                padding: const EdgeInsets.all(28),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    const Icon(Icons.location_on, size: 48, color: kBlue),
                    const SizedBox(height: 8),
                    const Text('TRACE IT',
                        style: TextStyle(
                            fontSize: 24,
                            fontWeight: FontWeight.w900,
                            color: kBlue,
                            letterSpacing: 1.5)),
                    const Text('Setup this device for tracking',
                        style: TextStyle(color: Colors.grey, fontSize: 13)),
                    const SizedBox(height: 24),

                    if (_error != null) ...[
                      Container(
                        width: double.infinity,
                        padding: const EdgeInsets.all(12),
                        decoration: BoxDecoration(
                          color: const Color(0xFFFFE6E6),
                          borderRadius: BorderRadius.circular(10),
                        ),
                        child: Text(_error!,
                            style: const TextStyle(
                                color: Color(0xFFCC0000), fontSize: 13)),
                      ),
                      const SizedBox(height: 16),
                    ],

                    _field(_phone, 'Phone Number', '+260971234567',
                        keyboardType: TextInputType.phone),
                    const SizedBox(height: 14),
                    _field(_name, 'Device Name (optional)', 'e.g. Samsung A12'),
                    const SizedBox(height: 14),
                    _field(_pin, 'TRACE PIN', 'Min 4 digits',
                        obscure: true,
                        keyboardType: TextInputType.number),
                    const SizedBox(height: 14),
                    _field(_pin2, 'Confirm TRACE PIN', 'Repeat PIN',
                        obscure: true,
                        keyboardType: TextInputType.number),
                    const SizedBox(height: 14),
                    TextFormField(
                      controller: _trusted,
                      maxLines: 3,
                      decoration: InputDecoration(
                        labelText: 'Trusted Numbers (optional)',
                        hintText: '+260977111111\n+260966222222',
                        helperText: 'One per line or comma-separated',
                        border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(12)),
                        focusedBorder: OutlineInputBorder(
                          borderRadius: BorderRadius.circular(12),
                          borderSide:
                              const BorderSide(color: kBlue, width: 2),
                        ),
                      ),
                    ),
                    const SizedBox(height: 28),

                    SizedBox(
                      width: double.infinity,
                      height: 52,
                      child: ElevatedButton(
                        onPressed: _busy ? null : _register,
                        child: _busy
                            ? const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                    strokeWidth: 2.5,
                                    color: Colors.white))
                            : const Text('REGISTER DEVICE',
                                style: TextStyle(
                                    fontWeight: FontWeight.w800,
                                    fontSize: 15)),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _field(
    TextEditingController ctrl,
    String label,
    String hint, {
    bool obscure = false,
    TextInputType? keyboardType,
  }) {
    return TextField(
      controller: ctrl,
      obscureText: obscure,
      keyboardType: keyboardType,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        border:
            OutlineInputBorder(borderRadius: BorderRadius.circular(12)),
        focusedBorder: OutlineInputBorder(
          borderRadius: BorderRadius.circular(12),
          borderSide: const BorderSide(color: kBlue, width: 2),
        ),
      ),
    );
  }
}
