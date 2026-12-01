import 'dart:convert';
import 'package:http/http.dart' as http;
import '../config.dart';

class Api {
  static Future<Map<String, dynamic>> register({
    required String phone,
    required String uid,
    required String name,
    required String pin,
    required List<String> trusted,
    String? simIccid,
    bool? adminActive,
  }) async {
    try {
      final r = await http.post(
        Uri.parse(await AppConfig.apiRegister),
        headers: {
          'Content-Type': 'application/json',
          'ngrok-skip-browser-warning': 'true',
        },
        body: jsonEncode({
          'phone': phone,
          'device_uid': uid,
          'device_name': name,
          'pin': pin,
          'trusted': trusted,
          if (simIccid != null && simIccid.isNotEmpty) 'sim_iccid': simIccid,
          if (adminActive != null) 'admin_active': adminActive == true ? 1 : 0,
        }),
      ).timeout(const Duration(seconds: 60));
      return _decode(r);
    } catch (e) {
      return {'ok': false, 'error': e.toString()};
    }
  }

  static Future<void> ping({
    required String uid,
    required double lat,
    required double lng,
    required double accuracy,
    required int battery,
    bool? adminActive,
  }) async {
    try {
      await http.post(
        Uri.parse(await AppConfig.apiPing),
        headers: {
          'Content-Type': 'application/json',
          'ngrok-skip-browser-warning': 'true',
        },
        body: jsonEncode({
          'device_uid': uid,
          'lat': lat,
          'lng': lng,
          'accuracy': accuracy,
          'battery': battery,
          if (adminActive != null) 'admin_active': adminActive == true ? 1 : 0,
        }),
      ).timeout(const Duration(seconds: 15));
    } catch (_) {}
  }

  static Future<Map<String, dynamic>> poll(String uid) async {
    try {
      final r = await http.get(
        Uri.parse('${await AppConfig.apiCommand}?device_uid=$uid'),
        headers: {'ngrok-skip-browser-warning': 'true'},
      ).timeout(const Duration(seconds: 15));
      return _decode(r);
    } catch (_) {
      return {'ok': false};
    }
  }

  static Future<void> ack({
    required int id,
    required bool ok,
    String? result,
    String? imageBase64,
    String? deviceUid,
  }) async {
    try {
      final body = <String, dynamic>{
        'command_id': id,
        'ok': ok,
        'result': result ?? 'done',
      };
      if (imageBase64 != null) body['image'] = imageBase64;
      if (deviceUid != null) body['device_uid'] = deviceUid;

      await http.post(
        Uri.parse(await AppConfig.apiAck),
        headers: {
          'Content-Type': 'application/json',
          'ngrok-skip-browser-warning': 'true',
        },
        body: jsonEncode(body),
      ).timeout(const Duration(seconds: 20));
    } catch (_) {}
  }

  static Future<void> reportSimChange({
    required String deviceUid,
    required String newNumber,
    required String iccid,
  }) async {
    try {
      await http.post(
        Uri.parse(await AppConfig.apiSimAlert),
        headers: {
          'Content-Type': 'application/json',
          'ngrok-skip-browser-warning': 'true',
        },
        body: jsonEncode({
          'device_uid': deviceUid,
          'new_number': newNumber,
          'iccid': iccid,
        }),
      ).timeout(const Duration(seconds: 20));
    } catch (_) {}
  }

  // Safe JSON decoder — returns {'ok': false} on HTML/non-JSON responses
  static Map<String, dynamic> _decode(http.Response r) {
    if (r.statusCode >= 400) return {'ok': false, 'error': 'HTTP ${r.statusCode}'};
    try {
      return jsonDecode(r.body) as Map<String, dynamic>;
    } catch (_) {
      return {'ok': false, 'error': 'Invalid server response'};
    }
  }
}
