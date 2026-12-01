import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:flutter_background_service/flutter_background_service.dart';

import '../config.dart';
import 'setup_screen.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  String _serverUrl  = '';
  String _phone      = '';
  String _deviceName = '';
  String _deviceUid  = '';
  String _lastPing   = 'Not yet';
  bool   _serviceRunning = false;
  bool   _adminActive = false;

  @override
  void initState() {
    super.initState();
    _load();
    _listenService();
  }

  Future<void> _load() async {
    final prefs = await SharedPreferences.getInstance();
    final serverUrl = await AppConfig.getBaseUrl();
    setState(() {
      _serverUrl  = serverUrl;
      _phone      = prefs.getString('phone')       ?? '';
      _deviceName = prefs.getString('device_name') ?? '';
      _deviceUid  = prefs.getString('device_uid')  ?? '';
      _lastPing   = prefs.getString('last_ping')   ?? 'Not yet';
    });
    final svc = FlutterBackgroundService();
    _serviceRunning = await svc.isRunning();
    try {
      final admin = await const MethodChannel('traceit/admin')
          .invokeMethod<bool>('isAdmin');
      _adminActive = admin == true;
    } catch (_) {
      _adminActive = false;
    }
    setState(() {});
  }

  void _listenService() {
    // Receive ping timestamps broadcast from the background service
    FlutterBackgroundService().on('ping_sent').listen((event) async {
      final prefs = await SharedPreferences.getInstance();
      final ts = prefs.getString('last_ping') ?? 'Not yet';
      if (mounted) setState(() => _lastPing = ts);
    });
  }

  Future<void> _toggleService() async {
    final svc = FlutterBackgroundService();
    if (_serviceRunning) {
      svc.invoke('stopService');
    } else {
      await svc.startService();
    }
    await Future.delayed(const Duration(milliseconds: 500));
    _serviceRunning = await svc.isRunning();
    setState(() {});
  }

  Future<void> _requestAdmin() async {
    try {
      await const MethodChannel('traceit/admin').invokeMethod('requestAdmin');
      await Future.delayed(const Duration(milliseconds: 500));
      await _load();
    } catch (_) {}
  }

  Future<void> _resetDevice() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (_) => AlertDialog(
        title: const Text('Reset Device'),
        content: const Text(
            'This will remove all saved settings and return to setup. Are you sure?'),
        actions: [
          TextButton(onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancel')),
          TextButton(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('Reset', style: TextStyle(color: Colors.red)),
          ),
        ],
      ),
    );

    if (confirm != true) return;

    final prefs = await SharedPreferences.getInstance();
    await prefs.clear();

    FlutterBackgroundService().invoke('stopService');

    if (!mounted) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(builder: (_) => const SetupScreen()),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFFF5F7FB),
      appBar: AppBar(
        backgroundColor: Colors.white,
        elevation: 2,
        title: Row(
          children: [
            const Icon(Icons.location_on, color: Color(0xFF0052FF)),
            const SizedBox(width: 8),
            RichText(
              text: const TextSpan(
                children: [
                  TextSpan(text: 'TRACE ',
                      style: TextStyle(color: Colors.black,
                          fontWeight: FontWeight.w900, fontSize: 18)),
                  TextSpan(text: 'IT',
                      style: TextStyle(color: Color(0xFF0052FF),
                          fontWeight: FontWeight.w900, fontSize: 18)),
                ],
              ),
            ),
          ],
        ),
        actions: [
          IconButton(
            icon: const Icon(Icons.refresh, color: Color(0xFF0052FF)),
            tooltip: 'Refresh status',
            onPressed: _load,
          ),
          IconButton(
            icon: const Icon(Icons.delete_outline, color: Colors.red),
            tooltip: 'Reset device',
            onPressed: _resetDevice,
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: _load,
        child: ListView(
          padding: const EdgeInsets.all(20),
          children: [
            // Status card
            _card(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 12, vertical: 6),
                        decoration: BoxDecoration(
                          color: _serviceRunning
                              ? const Color(0xFFE6F7EC)
                              : const Color(0xFFFFE6E6),
                          borderRadius: BorderRadius.circular(20),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(Icons.circle,
                                size: 10,
                                color: _serviceRunning
                                    ? const Color(0xFF00A344)
                                    : const Color(0xFFFF3B30)),
                            const SizedBox(width: 6),
                            Text(
                              _serviceRunning ? 'Tracking Active' : 'Tracking Stopped',
                              style: TextStyle(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: _serviceRunning
                                    ? const Color(0xFF00A344)
                                    : const Color(0xFFFF3B30),
                              ),
                            ),
                          ],
                        ),
                      ),
                      const Spacer(),
                      Switch(
                        value: _serviceRunning,
                        activeThumbColor: const Color(0xFF0052FF),
                        onChanged: (_) => _toggleService(),
                      ),
                    ],
                  ),
                  const SizedBox(height: 16),
                  _infoRow(Icons.phone, 'Phone', _phone),
                  const SizedBox(height: 10),
                  _infoRow(Icons.phone_android, 'Device', _deviceName),
                  const SizedBox(height: 10),
                  _infoRow(Icons.fingerprint, 'Device UID',
                      _deviceUid.length > 20
                          ? '${_deviceUid.substring(0, 20)}…'
                          : _deviceUid),
                  const SizedBox(height: 10),
                  _infoRow(Icons.dns, 'Server', _serverUrl),
                  const SizedBox(height: 10),
                  _infoRow(Icons.access_time, 'Last Ping', _lastPing),
                  const SizedBox(height: 10),
                  GestureDetector(
                    onTap: _adminActive ? null : _requestAdmin,
                    child: Container(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: _adminActive
                            ? const Color(0xFFE6F7EC)
                            : const Color(0xFFFFF3E0),
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            _adminActive ? Icons.lock : Icons.lock_open,
                            size: 14,
                            color: _adminActive
                                ? const Color(0xFF00A344)
                                : const Color(0xFFFF6B00),
                          ),
                          const SizedBox(width: 6),
                          Text(
                            _adminActive
                                ? '\u{1F512} Admin active'
                                : '\u26A0 Admin inactive — tap to enable',
                            style: TextStyle(
                              fontSize: 12,
                              fontWeight: FontWeight.w700,
                              color: _adminActive
                                  ? const Color(0xFF00A344)
                                  : const Color(0xFFFF6B00),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Info card
            _card(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: const [
                  Text('How it works',
                      style: TextStyle(fontWeight: FontWeight.w800, fontSize: 15)),
                  SizedBox(height: 12),
                  _InfoItem(icon: Icons.location_on,
                      text: 'GPS location is sent to the server every 60 seconds.'),
                  SizedBox(height: 8),
                  _InfoItem(icon: Icons.wifi,
                      text: 'Commands (LOCK, RING, PHOTO, WIPE) are received from the dashboard.'),
                  SizedBox(height: 8),
                  _InfoItem(icon: Icons.battery_charging_full,
                      text: 'Keep the app running in the background for continuous tracking.'),
                  SizedBox(height: 8),
                  _InfoItem(icon: Icons.security,
                      text: 'Your TRACE PIN is required to send any command from the dashboard.'),
                ],
              ),
            ),
            const SizedBox(height: 16),

            // Manual ping button
            SizedBox(
              width: double.infinity,
              height: 52,
              child: ElevatedButton.icon(
                icon: const Icon(Icons.send),
                label: const Text('SEND PING NOW',
                    style: TextStyle(fontWeight: FontWeight.w800)),
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF0052FF),
                  foregroundColor: Colors.white,
                  shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12)),
                ),
                onPressed: () {
                  FlutterBackgroundService().invoke('ping_now');
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(content: Text('Ping triggered ✅')),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _card({required Widget child}) => Card(
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
        elevation: 3,
        child: Padding(padding: const EdgeInsets.all(20), child: child),
      );

  Widget _infoRow(IconData icon, String label, String value) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 18, color: const Color(0xFF0052FF)),
          const SizedBox(width: 10),
          Text('$label: ',
              style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 13)),
          Expanded(
            child: Text(value.isEmpty ? '—' : value,
                style: const TextStyle(fontSize: 13, color: Colors.black87)),
          ),
        ],
      );
}

class _InfoItem extends StatelessWidget {
  final IconData icon;
  final String text;
  const _InfoItem({required this.icon, required this.text});

  @override
  Widget build(BuildContext context) => Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 16, color: const Color(0xFF0052FF)),
          const SizedBox(width: 8),
          Expanded(child: Text(text, style: const TextStyle(fontSize: 13))),
        ],
      );
}
