import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:local_auth/local_auth.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Optional PIN (+ fingerprint / Face ID) lock. Only a salted hash of the PIN
/// is stored on the phone.
class LockService {
  LockService._();
  static final LockService I = LockService._();

  Future<bool> get enabled async =>
      (await SharedPreferences.getInstance()).getString('pin_hash') != null;

  String _hash(String pin, String salt) =>
      sha256.convert(utf8.encode('$salt:$pin')).toString();

  Future<void> setPin(String pin) async {
    final sp = await SharedPreferences.getInstance();
    final salt = DateTime.now().microsecondsSinceEpoch.toString();
    await sp.setString('pin_salt', salt);
    await sp.setString('pin_hash', _hash(pin, salt));
  }

  Future<bool> verify(String pin) async {
    final sp = await SharedPreferences.getInstance();
    final salt = sp.getString('pin_salt') ?? '';
    return sp.getString('pin_hash') == _hash(pin, salt);
  }

  Future<void> clear() async {
    final sp = await SharedPreferences.getInstance();
    await sp.remove('pin_hash');
    await sp.remove('pin_salt');
    await sp.remove('bio');
  }

  Future<bool> get bioEnabled async =>
      (await SharedPreferences.getInstance()).getBool('bio') ?? false;

  Future<void> setBio(bool v) async =>
      (await SharedPreferences.getInstance()).setBool('bio', v);

  Future<bool> bioAvailable() async {
    try {
      return await LocalAuthentication().isDeviceSupported();
    } catch (_) {
      return false;
    }
  }

  Future<bool> biometric() async {
    try {
      final a = LocalAuthentication();
      if (!await a.isDeviceSupported()) return false;
      return await a.authenticate(localizedReason: 'Unlock Rent Tracker');
    } catch (_) {
      return false;
    }
  }
}

class LockScreen extends StatefulWidget {
  final VoidCallback onUnlock;
  const LockScreen({super.key, required this.onUnlock});
  @override
  State<LockScreen> createState() => _LockScreenState();
}

class _LockScreenState extends State<LockScreen> {
  final _c = TextEditingController();
  String? _err;
  bool _bio = false;

  @override
  void initState() {
    super.initState();
    _init();
  }

  Future<void> _init() async {
    _bio = await LockService.I.bioEnabled;
    if (mounted) setState(() {});
    if (_bio) _tryBio();
  }

  Future<void> _tryBio() async {
    if (await LockService.I.biometric()) widget.onUnlock();
  }

  Future<void> _check() async {
    if (await LockService.I.verify(_c.text)) {
      widget.onUnlock();
    } else {
      setState(() => _err = 'Wrong PIN');
      _c.clear();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
        body: SafeArea(
          child: Center(
            child: Padding(
              padding: const EdgeInsets.all(32),
              child: Column(mainAxisSize: MainAxisSize.min, children: [
                const Icon(Icons.lock, size: 64),
                const SizedBox(height: 16),
                const Text('Enter your PIN', style: TextStyle(fontSize: 22)),
                const SizedBox(height: 16),
                TextField(
                  controller: _c,
                  obscureText: true,
                  autofocus: true,
                  keyboardType: TextInputType.number,
                  textAlign: TextAlign.center,
                  style: const TextStyle(fontSize: 28, letterSpacing: 8),
                  decoration: InputDecoration(errorText: _err),
                  onSubmitted: (_) => _check(),
                ),
                const SizedBox(height: 16),
                FilledButton(onPressed: _check, child: const Text('Unlock')),
                if (_bio)
                  TextButton.icon(
                      onPressed: _tryBio,
                      icon: const Icon(Icons.fingerprint),
                      label: const Text('Use fingerprint / Face ID')),
              ]),
            ),
          ),
        ),
      );
}
