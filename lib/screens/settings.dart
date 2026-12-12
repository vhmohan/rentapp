import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'dart:io';
import 'package:share_plus/share_plus.dart';

import '../db.dart';
import '../lock.dart';
import '../util.dart';

class SettingsScreen extends StatefulWidget {
  const SettingsScreen({super.key});
  @override
  State<SettingsScreen> createState() => _SettingsScreenState();
}

class _SettingsScreenState extends State<SettingsScreen> {
  bool _lock = false, _bio = false, _bioAvail = false, _busy = false;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    final l = await LockService.I.enabled;
    final b = await LockService.I.bioEnabled;
    final a = await LockService.I.bioAvailable();
    if (mounted) {
      setState(() {
        _lock = l;
        _bio = b;
        _bioAvail = a;
      });
    }
  }

  Future<void> _setPin() async {
    final v = await askFields(context, _lock ? 'Change PIN' : 'Set a PIN', [
      const Field('pin', 'New PIN (4–6 digits)', required: true, number: true),
    ]);
    if (v == null) return;
    final pin = v['pin']!;
    if (pin.length < 4 || pin.length > 6) {
      if (mounted) toast(context, 'PIN must be 4 to 6 digits.');
      return;
    }
    await LockService.I.setPin(pin);
    _load();
    if (mounted) toast(context, 'PIN saved. Remember it – it cannot be recovered.');
  }

  Future<void> _removePin() async {
    final ok = await confirm(context, 'Turn off app lock?',
        'Anyone who opens your phone will be able to see tenant details and ID photos.',
        yes: 'Turn off');
    if (!ok) return;
    await LockService.I.clear();
    _load();
  }

  Future<void> _backup() async {
    setState(() => _busy = true);
    try {
      final f = await AppDb.I.createBackup();
      await Share.shareXFiles([XFile(f.path)],
          subject: 'Rent Tracker backup',
          text: 'Save this file to Google Drive, iCloud, email or an SD card.');
    } catch (e) {
      if (mounted) toast(context, 'Backup failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _restore() async {
    final ok = await confirm(
        context,
        'Restore from backup?',
        'This REPLACES everything currently in the app (houses, tenants, rent, photos) with the backup file. This cannot be undone.',
        yes: 'Choose file');
    if (!ok) return;
    final r = await FilePicker.platform.pickFiles(type: FileType.any);
    final path = r?.files.single.path;
    if (path == null) return;
    setState(() => _busy = true);
    try {
      await AppDb.I.restoreBackup(File(path));
      if (mounted) {
        toast(context, 'Backup restored.');
        Navigator.of(context).popUntil((r) => r.isFirst);
      }
    } on FormatException catch (e) {
      if (mounted) toast(context, e.message);
    } catch (e) {
      if (mounted) toast(context, 'Restore failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: Stack(children: [
        ListView(children: [
          const Padding(
              padding: EdgeInsets.fromLTRB(16, 16, 16, 4),
              child: Text('App lock',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold))),
          ListTile(
            leading: const Icon(Icons.lock),
            title: Text(_lock ? 'Change PIN' : 'Set a PIN'),
            subtitle: const Text('Protects tenant details and ID photos'),
            onTap: _setPin,
          ),
          if (_lock)
            ListTile(
                leading: const Icon(Icons.lock_open),
                title: const Text('Turn off app lock'),
                onTap: _removePin),
          if (_lock && _bioAvail)
            SwitchListTile(
              secondary: const Icon(Icons.fingerprint),
              title: const Text('Unlock with fingerprint / Face ID'),
              value: _bio,
              onChanged: (v) async {
                if (v && !await LockService.I.biometric()) return;
                await LockService.I.setBio(v);
                _load();
              },
            ),
          const Divider(),
          const Padding(
              padding: EdgeInsets.fromLTRB(16, 8, 16, 4),
              child: Text('Backup',
                  style: TextStyle(fontSize: 18, fontWeight: FontWeight.bold))),
          ListTile(
            leading: const Icon(Icons.backup),
            title: const Text('Save a backup file'),
            subtitle: const Text(
                'One file with all data and photos. Save it to Drive, iCloud, email or an SD card.'),
            onTap: _busy ? null : _backup,
          ),
          ListTile(
            leading: const Icon(Icons.restore),
            title: const Text('Restore from a backup file'),
            subtitle: const Text('Use this on a new phone. Replaces current data.'),
            onTap: _busy ? null : _restore,
          ),
          const Divider(),
          const ListTile(
            leading: Icon(Icons.wifi_off),
            title: Text('Works fully offline'),
            subtitle: Text(
                'Nothing is ever sent over the internet. All data and photos stay on this phone. Make regular backups – if the phone is lost, so is the data.'),
          ),
        ]),
        if (_busy)
          const Positioned.fill(
              child: ColoredBox(
                  color: Colors.black26,
                  child: Center(child: CircularProgressIndicator()))),
      ]),
    );
  }
}
