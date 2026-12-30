import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:path_provider/path_provider.dart';

import 'core/detector.dart';
import 'core/network.dart';
import 'core/store.dart';
import 'screens/alerts.dart';
import 'screens/live.dart';
import 'screens/rules.dart';
import 'theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]);
  final store = Store(await getApplicationDocumentsDirectory())..load();
  runApp(CamMindApp(store: store, detector: PhoneDetector()));
}

/// Hands the store and the detector to every screen.
class Services extends InheritedNotifier<Store> {
  const Services({super.key, required Store store, required this.detector, required this.network, required super.child})
    : super(notifier: store);
  final Detector detector;
  final Network network;

  static Store store(BuildContext c) => c.dependOnInheritedWidgetOfExactType<Services>()!.notifier!;
  static Network networkOf(BuildContext c) => c.getInheritedWidgetOfExactType<Services>()!.network;
  static Detector detectorOf(BuildContext c) => c.getInheritedWidgetOfExactType<Services>()!.detector;
}

class CamMindApp extends StatelessWidget {
  const CamMindApp({
    super.key,
    required this.store,
    required this.detector,
    this.network,
    this.mode = ThemeMode.system,
  });
  final Network? network;
  final Store store;
  final Detector detector;
  final ThemeMode mode;

  @override
  Widget build(BuildContext context) => Services(
    store: store,
    detector: detector,
    network: network ?? LocalNetwork(),
    child: MaterialApp(
      title: 'CamMind',
      debugShowCheckedModeBanner: false,
      theme: themeFor(Brightness.light),
      darkTheme: themeFor(Brightness.dark),
      themeMode: mode,
      home: const Home(),
    ),
  );
}

class Home extends StatefulWidget {
  const Home({super.key});
  @override
  State<Home> createState() => _HomeState();
}

class _HomeState extends State<Home> {
  int _tab = 0;

  @override
  Widget build(BuildContext context) {
    final store = Services.store(context);
    return Scaffold(
      body: SafeArea(
        bottom: false,
        child: IndexedStack(index: _tab, children: const [LiveScreen(), RulesScreen(), AlertsScreen()]),
      ),
      bottomNavigationBar: NavigationBar(
        selectedIndex: _tab,
        onDestinationSelected: (i) {
          setState(() => _tab = i);
          if (i == 2) store.markRead();
        },
        destinations: [
          const NavigationDestination(
            icon: Icon(Icons.videocam_outlined),
            selectedIcon: Icon(Icons.videocam),
            label: 'Live',
          ),
          const NavigationDestination(icon: Icon(Icons.rule), label: 'Rules'),
          NavigationDestination(
            icon: Badge(
              isLabelVisible: store.unread > 0,
              label: Text('${store.unread}'),
              child: const Icon(Icons.notifications_none),
            ),
            selectedIcon: const Icon(Icons.notifications),
            label: 'Alerts',
          ),
        ],
      ),
    );
  }
}

/// Page title used by the three tabs.
class PageHead extends StatelessWidget {
  const PageHead(this.title, this.line, {super.key, this.action});
  final String title, line;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Padding(
      padding: const EdgeInsets.fromLTRB(20, 20, 12, 16),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(title, style: text.headlineMedium),
                const SizedBox(height: 4),
                Text(line, style: text.bodySmall),
              ],
            ),
          ),
          ?action,
        ],
      ),
    );
  }
}
