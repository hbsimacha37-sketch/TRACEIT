import 'package:shared_preferences/shared_preferences.dart';

class Storage {
  static Future<void> saveUid(String uid) async {
    final p = await SharedPreferences.getInstance();
    await p.setString('device_uid', uid);
  }

  static Future<String?> getUid() async {
    final p = await SharedPreferences.getInstance();
    return p.getString('device_uid');
  }

  static Future<void> savePhone(String v) async {
    final p = await SharedPreferences.getInstance();
    await p.setString('phone', v);
  }

  static Future<String?> getPhone() async {
    final p = await SharedPreferences.getInstance();
    return p.getString('phone');
  }

  static Future<void> saveTrusted(List<String> nums) async {
    final p = await SharedPreferences.getInstance();
    await p.setStringList('trusted', nums);
  }

  static Future<List<String>> getTrusted() async {
    final p = await SharedPreferences.getInstance();
    return p.getStringList('trusted') ?? [];
  }

  static Future<void> setRegistered(bool v) async {
    final p = await SharedPreferences.getInstance();
    await p.setBool('registered', v);
  }

  static Future<bool> isRegistered() async {
    final p = await SharedPreferences.getInstance();
    return p.getBool('registered') ?? false;
  }

  static Future<void> saveRegisteredIccid(String iccid) async {
    final p = await SharedPreferences.getInstance();
    await p.setString('registered_iccid', iccid);
  }

  static Future<String?> getRegisteredIccid() async {
    final p = await SharedPreferences.getInstance();
    return p.getString('registered_iccid');
  }
}
