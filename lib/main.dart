import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'app_state.dart';
import 'pages/browser.dart';
import 'pages/downloads.dart';
import 'pages/home.dart';
import 'pages/settings.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await AppState.I.init();
  SystemChrome.setSystemUIOverlayStyle(const SystemUiOverlayStyle(
    statusBarColor: Colors.transparent,
    statusBarIconBrightness: Brightness.light,
    systemNavigationBarColor: KC.panel,
    systemNavigationBarIconBrightness: Brightness.light,
  ));
  runApp(const KhsApp());
}

class KhsApp extends StatelessWidget {
  const KhsApp({super.key});
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'KHSDownloader',
      debugShowCheckedModeBanner: false,
      theme: buildTheme(),
      home: const Shell(),
    );
  }
}

class Shell extends StatefulWidget {
  const Shell({super.key});
  @override
  State<Shell> createState() => _ShellState();
}

class _ShellState extends State<Shell> {
  int _i = 0;
  final _browserKey = GlobalKey<BrowserPageState>();

  void _openBrowser(String? url) {
    setState(() => _i = 1);
    if (url != null && url.trim().isNotEmpty) {
      WidgetsBinding.instance
          .addPostFrameCallback((_) => _browserKey.currentState?.open(url));
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: IndexedStack(index: _i, children: [
          HomePage(
            onOpenDownloads: () => setState(() => _i = 2),
            onOpenBrowser: _openBrowser,
          ),
          BrowserPage(
              key: _browserKey, onOpenDownloads: () => setState(() => _i = 2)),
          const DownloadsPage(),
          const SettingsPage(),
        ]),
      ),
      bottomNavigationBar: ListenableBuilder(
        listenable: AppState.I,
        builder: (context, _) {
          final n = AppState.I.activeTasks.length;
          return NavigationBar(
            selectedIndex: _i,
            onDestinationSelected: (v) => setState(() => _i = v),
            destinations: [
              const NavigationDestination(
                  icon: Icon(Icons.space_dashboard_outlined),
                  selectedIcon: Icon(Icons.space_dashboard_rounded),
                  label: 'Home'),
              const NavigationDestination(
                  icon: Icon(Icons.public_outlined),
                  selectedIcon: Icon(Icons.public_rounded),
                  label: 'Browser'),
              NavigationDestination(
                  icon: Badge(
                      label: Text('$n'),
                      isLabelVisible: n > 0,
                      child: const Icon(Icons.download_outlined)),
                  selectedIcon: Badge(
                      label: Text('$n'),
                      isLabelVisible: n > 0,
                      child: const Icon(Icons.download_rounded)),
                  label: 'Downloads'),
              const NavigationDestination(
                  icon: Icon(Icons.tune_outlined),
                  selectedIcon: Icon(Icons.tune_rounded),
                  label: 'Settings'),
            ],
          );
        },
      ),
    );
  }
}
