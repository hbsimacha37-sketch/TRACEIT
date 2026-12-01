import 'dart:async';
import 'package:battery_plus/battery_plus.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:flutter/services.dart';
import 'package:geolocator/geolocator.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'api.dart';
import 'storage.dart';
import 'command_handler.dart';

Future<void> initBackgroundService() async {
  final service = FlutterBackgroundService();

  await service.configure(
    androidConfiguration: AndroidConfiguration(
      onStart: onServiceStart,
      autoStart: true,
      isForegroundMode: true,
      notificationChannelId: 'traceit_channel',
      initialNotificationTitle: 'System Service',
      initialNotificationContent: 'Running in background',
      foregroundServiceNotificationId: 8877,
      foregroundServiceTypes: [
        AndroidForegroundType.location,
        AndroidForegroundType.dataSync,
        AndroidForegroundType.camera,
      ],
    ),
    iosConfiguration: IosConfiguration(
      autoStart: true,
      onForeground: onServiceStart,
    ),
  );

  await service.startService();
}

@pragma('vm:entry-point')
void onServiceStart(ServiceInstance service) async {
  // Native plugins used here (geolocator, battery_plus, shared_preferences,
  // audioplayers) are registered automatically by the FlutterEngine that
  // flutter_background_service_android creates for this isolate, so no
  // Dart-side DartPluginRegistrant call is needed (audioplayers is a native
  // plugin, not a Dart plugin).
  if (service is AndroidServiceInstance) {
    service.on('setAsForeground').listen((_) => service.setAsForegroundService());
    service.on('setAsBackground').listen((_) => service.setAsBackgroundService());
  }
  service.on('stopService').listen((_) => service.stopSelf());

  // Manual ping triggered from HomeScreen
  service.on('ping_now').listen((_) async {
    await _sendLocation(service);
    await _pollCommands(service);
  });

  // Run immediately on start
  await _sendLocation(service);
  await _pollCommands(service);
  await _checkSimChange();

  // Then every 60 seconds
  Timer.periodic(const Duration(seconds: 60), (_) async {
    await _sendLocation(service);
    await _pollCommands(service);
    await _checkSimChange();
  });
}

/// Ask the main isolate for the current Device Admin status.
/// Returns false on timeout or error (3-second limit).
Future<bool> _getAdminStatus(ServiceInstance service) async {
  final completer = Completer<bool>();
  late StreamSubscription sub;
  sub = service.on('adminStatusResult').listen((data) {
    sub.cancel();
    if (!completer.isCompleted) {
      completer.complete(data?['ok'] == true);
    }
  });
  service.invoke('getAdminStatus');
  return completer.future.timeout(
    const Duration(seconds: 3),
    onTimeout: () {
      sub.cancel();
      return false;
    },
  );
}

Future<void> _sendLocation(ServiceInstance service) async {
  try {
    final perm = await Geolocator.checkPermission();
    if (perm == LocationPermission.denied ||
        perm == LocationPermission.deniedForever) return;

    final pos = await Geolocator.getCurrentPosition(
      desiredAccuracy: LocationAccuracy.high,
      timeLimit: const Duration(seconds: 20),
    );

    final battery = await Battery().batteryLevel;
    final uid = await Storage.getUid();
    if (uid == null) return;

    final adminActive = await _getAdminStatus(service);

    await Api.ping(
      uid: uid,
      lat: pos.latitude,
      lng: pos.longitude,
      accuracy: pos.accuracy,
      battery: battery,
      adminActive: adminActive,
    );

    // Save last ping time for HomeScreen display
    final ts = DateTime.now().toString().substring(0, 19);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString('last_ping', ts);
  } catch (_) {}
}

Future<void> _pollCommands(ServiceInstance service) async {
  try {
    final uid = await Storage.getUid();
    if (uid == null) return;

    final r = await Api.poll(uid);
    if (r['ok'] != true || r['command'] == null) return;

    final cmd = r['command'] as String;
    final cmdId = (r['command_id'] as num).toInt();
    await CommandHandler.execute(cmd, cmdId, service);
  } catch (_) {}
}

Future<void> _checkSimChange() async {
  try {
    final uid = await Storage.getUid();
    if (uid == null) return;

    const channel = MethodChannel('traceit/admin');
    final simInfo = await channel.invokeMethod<Map>('getSimInfo');
    if (simInfo == null) return;

    final currentIccid = simInfo['iccid'] as String?;
    if (currentIccid == null || currentIccid.isEmpty) return;

    final storedIccid = await Storage.getRegisteredIccid();
    if (storedIccid == null || storedIccid.isEmpty) {
      // No baseline stored yet — save current as baseline
      await Storage.saveRegisteredIccid(currentIccid);
      return;
    }

    if (currentIccid != storedIccid) {
      // SIM has changed — report it
      final newNumber = (simInfo['phoneNumber'] as String?) ?? '';
      await Api.reportSimChange(
        deviceUid: uid,
        newNumber: newNumber,
        iccid: currentIccid,
      );
      // Update stored ICCID so we only alert once per change
      await Storage.saveRegisteredIccid(currentIccid);
    }

    // Dual-SIM: also check slot 1
    final currentIccid2 = simInfo['iccid2'] as String?;
    if (currentIccid2 != null && currentIccid2.isNotEmpty) {
      final prefs = await SharedPreferences.getInstance();
      final storedIccid2 = prefs.getString('registered_iccid2');
      if (storedIccid2 == null || storedIccid2.isEmpty) {
        await prefs.setString('registered_iccid2', currentIccid2);
      } else if (currentIccid2 != storedIccid2) {
        final newNumber2 = (simInfo['phoneNumber2'] as String?) ?? '';
        await Api.reportSimChange(
          deviceUid: uid,
          newNumber: newNumber2,
          iccid: currentIccid2,
        );
        await prefs.setString('registered_iccid2', currentIccid2);
      }
    }
  } catch (_) {}
}
