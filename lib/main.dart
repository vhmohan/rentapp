import 'package:flutter/material.dart';

import 'db.dart';
import 'lock.dart';
import 'screens/home.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppDb.I.init();
  await AppDb.I.generateRent(); // new month? create its rent rows.
  final locked = await LockService.I.enabled;
  runApp(RentApp(startLocked: locked));
}

class RentApp extends StatefulWidget {
  final bool startLocked;
  const RentApp({super.key, required this.startLocked});
  @override
  State<RentApp> createState() => _RentAppState();
}

class _RentAppState extends State<RentApp> with WidgetsBindingObserver {
  late bool _locked = widget.startLocked;
  DateTime? _pausedAt;
  int _refresh = 0;
  final _navKey = GlobalKey<NavigatorState>();

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) async {
    if (s == AppLifecycleState.paused) {
      _pausedAt = DateTime.now();
    } else if (s == AppLifecycleState.resumed) {
      final away = _pausedAt == null
          ? Duration.zero
          : DateTime.now().difference(_pausedAt!);
      _pausedAt = null;
      // Lock again if the app was in the background for over a minute
      // (a shorter gap covers the camera / gallery / share sheet).
      if (away.inSeconds > 60 && await LockService.I.enabled) {
        // Close any open tenant / ID-photo screens so they are not left visible.
        _navKey.currentState?.popUntil((r) => r.isFirst);
        setState(() => _locked = true);
      }
      await AppDb.I.generateRent();
      if (mounted) setState(() => _refresh++);
    }
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      navigatorKey: _navKey,
      title: 'Rent Tracker',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: _locked
          ? LockScreen(onUnlock: () => setState(() => _locked = false))
          : HomeScreen(key: ValueKey(_refresh)),
    );
  }
}
