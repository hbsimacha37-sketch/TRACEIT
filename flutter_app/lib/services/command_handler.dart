import 'dart:async';

import 'package:audioplayers/audioplayers.dart';
import 'package:flutter_background_service/flutter_background_service.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'api.dart';
import 'storage.dart';

class CommandHandler {
  static Future<void> execute(String cmd, int id, ServiceInstance service) async {
    // The device uid is sent with every ack so the server can verify the
    // command belongs to this device before accepting the ack.
    final uid = await Storage.getUid();
    try {
      switch (cmd) {
        case 'LOCK':
          await _lock(id, service, uid);
          break;
        case 'RING':
          await _ring(id, uid);
          break;
        case 'PHOTO':
          await _photo(id, service, uid);
          break;
        case 'WIPE':
          await _wipe(id, service, uid);
          break;
        default:
          await Api.ack(id: id, ok: false, result: 'unknown cmd: $cmd', deviceUid: uid);
      }
    } catch (e) {
      await Api.ack(id: id, ok: false, result: 'handler error: $e', deviceUid: uid);
    }
  }

  static Future<void> _ring(int id, String? uid) async {
    try {
      final player = AudioPlayer();
      await player.setVolume(1.0);
      await player.setReleaseMode(ReleaseMode.loop);
      final prefs = await SharedPreferences.getInstance();
      final alarmPath = prefs.getString('alarm_path') ?? '';
      // Prefer the device-file copy (reliable from the background isolate);
      // fall back to the bundled asset if the copy has not run yet.
      final Source source = alarmPath.isNotEmpty
          ? DeviceFileSource(alarmPath)
          : AssetSource('mixkit-classic-alarm-995.wav');
      await player.play(source);
      // Auto-stop the looping alarm after 60 seconds.
      Timer(const Duration(seconds: 60), () async {
        try {
          await player.stop();
          await player.dispose();
        } catch (_) {}
      });
      await Api.ack(id: id, ok: true, result: 'ringing', deviceUid: uid);
    } catch (e) {
      await Api.ack(id: id, ok: false, result: 'ring failed: $e', deviceUid: uid);
    }
  }

  static Future<void> _photo(int id, ServiceInstance service, String? uid) async {
    try {
      // Read-only permission check — do NOT request from background isolate.
      // On Android 10+ permission dialogs cannot be shown from a background
      // service. The permission must have been granted during setup (foreground).
      final status = await Permission.camera.status;
      if (!status.isGranted) {
        await Api.ack(id: id, ok: false, result: 'photo failed: camera permission denied', deviceUid: uid);
        return;
      }

      // Liveness probe: verify the main isolate is alive and responding before
      // invoking takePhoto. Uses a unique event pair ('probeLiveness' /
      // 'probeLivenessResult') to avoid collision with the 'getAdminStatus' /
      // 'adminStatusResult' events that _sendLocation may emit concurrently.
      final probeCompleter = Completer<bool>();
      late StreamSubscription probeSub;
      probeSub = service.on('probeLivenessResult').listen((data) {
        probeSub.cancel();
        if (!probeCompleter.isCompleted) probeCompleter.complete(true);
      });
      service.invoke('probeLiveness');
      final mainIsolateAlive = await probeCompleter.future.timeout(
        const Duration(seconds: 3),
        onTimeout: () {
          probeSub.cancel();
          return false;
        },
      );

      if (!mainIsolateAlive) {
        await Api.ack(
          id: id,
          ok: false,
          result: 'photo failed: app must be open in foreground to take photo',
          deviceUid: uid,
        );
        return;
      }

      // Subscribe to the result stream BEFORE invoking takePhoto to avoid a
      // race where the main isolate responds before firstWhere starts listening
      // and the event is dropped, causing the 30-second timeout every time.
      final resultFuture = service
          .on('photoResult')
          .firstWhere((data) => data != null && data['command_id'] == id)
          .timeout(const Duration(seconds: 30));
      service.invoke('takePhoto', {'command_id': id});
      final resultEvent = await resultFuture;
      final b64 = resultEvent?['b64'] as String? ?? '';
      if (b64.isEmpty || b64 == 'error' || b64 == 'permission_denied') {
        await Api.ack(id: id, ok: false, result: 'photo failed: $b64', deviceUid: uid);
        return;
      }
      await Api.ack(
        id: id,
        ok: true,
        result: 'photo captured',
        imageBase64: 'data:image/jpeg;base64,$b64',
        deviceUid: uid,
      );
    } catch (e) {
      await Api.ack(id: id, ok: false, result: 'photo failed: $e', deviceUid: uid);
    }
  }

  static Future<void> _lock(int id, ServiceInstance service, String? uid) async {
    try {
      service.invoke('doLock', {'command_id': id});
      final resultEvent = await service
          .on('lockResult')
          .firstWhere((data) => data != null && data['command_id'] == id)
          .timeout(const Duration(seconds: 15));
      final ok = resultEvent?['ok'] as bool? ?? false;
      if (ok) {
        await Api.ack(id: id, ok: true, result: 'locked', deviceUid: uid);
      } else {
        await Api.ack(id: id, ok: false, result: 'device admin not active — grant admin first', deviceUid: uid);
      }
    } catch (e) {
      await Api.ack(id: id, ok: false, result: 'lock failed: $e', deviceUid: uid);
    }
  }

  static Future<void> _wipe(int id, ServiceInstance service, String? uid) async {
    try {
      service.invoke('doWipe', {'command_id': id});
      final resultEvent = await service
          .on('wipeResult')
          .firstWhere((data) => data != null && data['command_id'] == id)
          .timeout(const Duration(seconds: 15));
      final ok = resultEvent?['ok'] as bool? ?? false;
      if (ok) {
        await Api.ack(id: id, ok: true, result: 'wiped', deviceUid: uid);
      } else {
        await Api.ack(id: id, ok: false, result: 'device admin not active — grant admin first', deviceUid: uid);
      }
    } catch (e) {
      await Api.ack(id: id, ok: false, result: 'wipe failed: $e', deviceUid: uid);
    }
  }
}
