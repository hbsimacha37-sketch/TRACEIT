import 'dart:convert';
import 'package:http/http.dart' as http;

/// Registers this device with the TRACE IT server.
/// Call once on first launch (or when the user sets up the app).
Future<void> registerDevice({
  required String serverUrl,
  required String phone,
  required String deviceUid,
  required String deviceName,
  required String pin,
  List<String> trustedNumbers = const [],
}) async {
  final uri = Uri.parse('$serverUrl/api/register.php');

  final response = await http.post(
    uri,
    headers: {'Content-Type': 'application/json'},
    body: jsonEncode({
      'phone':       phone,
      'device_uid':  deviceUid,
      'device_name': deviceName,
      'pin':         pin,
      'trusted':     trustedNumbers,
    }),
  );

  final data = jsonDecode(response.body);
  if (data['ok'] != true) {
    throw Exception('Registration failed: ${data['error']}');
  }

  print('Device registered — ID: ${data['device_id']}');
}

// ── Example usage ────────────────────────────────────────────────────────────
// await registerDevice(
//   serverUrl:      'http://YOUR_SERVER_IP/traceit',
//   phone:          '+260971234567',
//   deviceUid:      deviceUid,         // unique per install, e.g. from package_info
//   deviceName:     'Samsung A12',
//   pin:            '1234',
//   trustedNumbers: ['+260977111111', '+260966222222'],
// );
