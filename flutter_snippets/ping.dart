import 'dart:convert';
import 'package:http/http.dart' as http;

/// Sends the device's current location and battery level to the server.
/// Call periodically (e.g. every 60 seconds) via a background service.
Future<void> sendPing({
  required String serverUrl,
  required String deviceUid,
  required double latitude,
  required double longitude,
  required double accuracy,
  required int batteryLevel,
}) async {
  final uri = Uri.parse('$serverUrl/api/ping.php');

  final response = await http.post(
    uri,
    headers: {'Content-Type': 'application/json'},
    body: jsonEncode({
      'device_uid': deviceUid,
      'lat':        latitude,
      'lng':        longitude,
      'accuracy':   accuracy,
      'battery':    batteryLevel,
    }),
  );

  final data = jsonDecode(response.body);
  if (data['ok'] != true) {
    print('Ping failed: ${response.body}');
  }
}

// ── Example usage ────────────────────────────────────────────────────────────
// await sendPing(
//   serverUrl:    'http://YOUR_SERVER_IP/traceit',
//   deviceUid:    deviceUid,
//   latitude:     position.latitude,
//   longitude:    position.longitude,
//   accuracy:     position.accuracy,
//   batteryLevel: batteryLevel,
// );
