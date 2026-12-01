import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'screens/splash_screen.dart';
import 'services/background_service.dart';
import 'theme.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  await _copyAlarmAsset(); // set 'alarm_path' BEFORE the service starts polling
  await initBackgroundService();
  _registerMainIsolateHandlers();
  runApp(const TraceItApp());
}

/// Bridge between the background isolate and the main isolate.
///
/// The background isolate cannot call MethodChannels registered in
/// MainActivity (they live in a different FlutterEngine). Instead,
/// CommandHandler sends a named event to this isolate, which calls the
/// MethodChannel and sends the result back via another named event.
void _registerMainIsolateHandlers() {
  final service = FlutterBackgroundService();

  service.on('takePhoto').listen((data) async {
    try {
      final result = await const MethodChannel('traceit/admin')
          .invokeMethod<String>('capturePhoto');
      service.invoke('photoResult', {
        'command_id': data?['command_id'],
        'b64': result ?? '',
      });
    } catch (_) {
      service.invoke('photoResult', {
        'command_id': data?['command_id'],
        'b64': 'error',
      });
    }
  });

  service.on('doLock').listen((data) async {
    try {
      final result = await const MethodChannel('traceit/admin')
          .invokeMethod<bool>('lockNow');
      service.invoke('lockResult', {
        'command_id': data?['command_id'],
        'ok': result == true,
      });
    } catch (_) {
      service.invoke('lockResult', {
        'command_id': data?['command_id'],
        'ok': false,
      });
    }
  });

  service.on('doWipe').listen((data) async {
    try {
      final result = await const MethodChannel('traceit/admin')
          .invokeMethod<bool>('wipeData');
      service.invoke('wipeResult', {
        'command_id': data?['command_id'],
        'ok': result == true,
      });
    } catch (_) {
      service.invoke('wipeResult', {
        'command_id': data?['command_id'],
        'ok': false,
      });
    }
  });

  service.on('getAdminStatus').listen((data) async {
    try {
      final result = await const MethodChannel('traceit/admin')
          .invokeMethod<bool>('isAdmin');
      service.invoke('adminStatusResult', {'ok': result == true});
    } catch (_) {
      service.invoke('adminStatusResult', {'ok': false});
    }
  });

  // Dedicated liveness probe used by CommandHandler._photo to verify the main
  // isolate is alive without colliding with 'adminStatusResult' events that
  // _sendLocation may emit at the same time.
  service.on('probeLiveness').listen((_) {
    service.invoke('probeLivenessResult', {});
  });
}

/// Copy the bundled alarm wav into the app documents directory and persist
/// its path under SharedPreferences key 'alarm_path'. Done in the main isolate
/// (where rootBundle is reliable) so the background isolate can play it via
/// DeviceFileSource. Silent on any failure — never blocks or crashes startup;
/// _ring falls back to AssetSource when 'alarm_path' is empty.
Future<void> _copyAlarmAsset() async {
  try {
    final dir = await getApplicationDocumentsDirectory();
    final targetPath = '${dir.path}/alarm.wav';
    final file = File(targetPath);
    if (!file.existsSync()) {
      final data = await rootBundle.load('assets/mixkit-classic-alarm-995.wav');
      await file.writeAsBytes(data.buffer.asUint8List());
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('alarm_path', targetPath);
  } catch (_) {}
}

class TraceItApp extends StatelessWidget {
  const TraceItApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'TRACE IT',
      debugShowCheckedModeBanner: false,
      theme: traceTheme,
      home: const SplashScreen(),
    );
  }
}
