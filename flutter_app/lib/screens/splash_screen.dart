import 'package:flutter/material.dart';
import '../services/storage.dart';
import '../theme.dart';
import 'home_screen.dart';
import 'setup_screen.dart';

class SplashScreen extends StatefulWidget {
  const SplashScreen({super.key});
  @override
  State<SplashScreen> createState() => _SplashScreenState();
}

class _SplashScreenState extends State<SplashScreen> {
  @override
  void initState() {
    super.initState();
    _route();
  }

  Future<void> _route() async {
    await Future.delayed(const Duration(seconds: 2));
    final registered = await Storage.isRegistered();
    if (!mounted) return;
    Navigator.pushReplacement(
      context,
      MaterialPageRoute(
        builder: (_) => registered ? const HomeScreen() : const SetupScreen(),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: Center(
        child: Column(
          mainAxisAlignment: MainAxisAlignment.center,
          children: [
            const Icon(Icons.location_on, size: 90, color: kBlue),
            const SizedBox(height: 12),
            RichText(
              text: const TextSpan(
                style: TextStyle(
                  fontSize: 28,
                  fontWeight: FontWeight.w800,
                  color: kBlack,
                ),
                children: [
                  TextSpan(text: 'TRACE '),
                  TextSpan(text: 'IT', style: TextStyle(color: kBlue)),
                ],
              ),
            ),
            const SizedBox(height: 8),
            const Text(
              'Track. Lock. Recover.',
              style: TextStyle(color: Colors.grey, letterSpacing: 1),
            ),
            const SizedBox(height: 40),
            const CircularProgressIndicator(
              strokeWidth: 2,
              color: kBlue,
            ),
          ],
        ),
      ),
    );
  }
}
