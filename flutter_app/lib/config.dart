import 'package:shared_preferences/shared_preferences.dart';

class AppConfig {
  // Compile-time default — used as the fallback when no override is stored in
  // SharedPreferences. Update this value or write 'base_url' to prefs to
  // change the server without a rebuild.
  static const String _defaultBaseUrl =
      'https://cozily-wired-isolated.ngrok-free.dev/TRACEIT';

  // Keep the constant accessible for display in HomeScreen (shows the
  // currently stored URL, or the default if none is stored).
  static const String baseUrl = _defaultBaseUrl;

  /// Returns the base URL stored in SharedPreferences, or [_defaultBaseUrl]
  /// if none has been saved yet.
  static Future<String> getBaseUrl() async {
    final prefs = await SharedPreferences.getInstance();
    return prefs.getString('base_url') ?? _defaultBaseUrl;
  }

  static const String _apiRegister = '/api/register.php';
  static const String _apiPing     = '/api/ping.php';
  static const String _apiCommand  = '/api/command.php';
  static const String _apiAck      = '/api/ack.php';
  static const String _apiSimAlert = '/api/sim_alert.php';

  static Future<String> get apiRegister async => '${await getBaseUrl()}$_apiRegister';
  static Future<String> get apiPing     async => '${await getBaseUrl()}$_apiPing';
  static Future<String> get apiCommand  async => '${await getBaseUrl()}$_apiCommand';
  static Future<String> get apiAck      async => '${await getBaseUrl()}$_apiAck';
  static Future<String> get apiSimAlert async => '${await getBaseUrl()}$_apiSimAlert';
}
