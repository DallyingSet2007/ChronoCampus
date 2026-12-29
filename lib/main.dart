import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_localizations/flutter_localizations.dart';
import 'package:provider/provider.dart';
import 'models/academic_models.dart';
import 'services/app_state.dart';
import 'screens/today_screen.dart';
import 'screens/timetable_screen.dart';
import 'screens/tasks_exams_screen.dart';
import 'screens/ai_chat_screen.dart';
import 'screens/settings_screen.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  // 专注手机竖屏体验：锁定竖屏方向
  await SystemChrome.setPreferredOrientations([
    DeviceOrientation.portraitUp,
  ]);

  final appState = AppState();
  await appState.init();

  runApp(
    ChangeNotifierProvider<AppState>.value(
      value: appState,
      child: const ChronoCampusMobileApp(),
    ),
  );
}

class ChronoCampusMobileApp extends StatelessWidget {
  const ChronoCampusMobileApp({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final seedColor = colorFromHex(state.appearance.seedAccentHex);

    return MaterialApp(
      title: '知时课表',
      debugShowCheckedModeBanner: false,
      themeMode: state.appearance.flutterThemeMode,
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      supportedLocales: const [
        Locale('zh', 'CN'),
        Locale('en', 'US'),
      ],
      locale: const Locale('zh', 'CN'),
      theme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: seedColor,
          brightness: Brightness.light,
        ),
      ),
      darkTheme: ThemeData(
        useMaterial3: true,
        colorScheme: ColorScheme.fromSeed(
          seedColor: seedColor,
          brightness: Brightness.dark,
        ),
      ),
      home: const MobileRootShell(),
    );
  }
}

class MobileRootShell extends StatelessWidget {
  const MobileRootShell({super.key});

  static const _pages = [
    TodayScreen(),
    TimetableScreen(),
    TasksExamsScreen(),
    AiChatScreen(isDrawerMode: false),
    SettingsScreen(),
  ];

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final idx = state.currentTabIndex;
    final showFloatingAi = idx == 0 || idx == 1 || idx == 2;

    return Scaffold(
      body: IndexedStack(
        index: idx,
        children: _pages,
      ),
      floatingActionButton: showFloatingAi
          ? FloatingActionButton.extended(
              heroTag: 'global_ai_drawer_fab',
              onPressed: () => openAiHalfScreenDrawer(context),
              icon: const Icon(Icons.auto_awesome, size: 18),
              label: const Text('AI 排程'),
            )
          : null,
      bottomNavigationBar: NavigationBar(
        selectedIndex: idx,
        onDestinationSelected: state.switchTab,
        destinations: const [
          NavigationDestination(
            icon: Icon(Icons.wb_sunny_outlined),
            selectedIcon: Icon(Icons.wb_sunny),
            label: '今日',
          ),
          NavigationDestination(
            icon: Icon(Icons.calendar_view_week_outlined),
            selectedIcon: Icon(Icons.calendar_view_week),
            label: '课表',
          ),
          NavigationDestination(
            icon: Icon(Icons.checklist_outlined),
            selectedIcon: Icon(Icons.checklist),
            label: '待办/考试',
          ),
          NavigationDestination(
            icon: Icon(Icons.chat_bubble_outline),
            selectedIcon: Icon(Icons.chat_bubble),
            label: 'AI 助手',
          ),
          NavigationDestination(
            icon: Icon(Icons.settings_outlined),
            selectedIcon: Icon(Icons.settings),
            label: '设置',
          ),
        ],
      ),
    );
  }
}

void openAiHalfScreenDrawer(BuildContext context) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    backgroundColor: Theme.of(context).colorScheme.surface,
    shape: const RoundedRectangleBorder(
      borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
    ),
    builder: (ctx) => DraggableScrollableSheet(
      initialChildSize: 0.68,
      minChildSize: 0.45,
      maxChildSize: 0.95,
      expand: false,
      builder: (_, __) => const ClipRRect(
        borderRadius: BorderRadius.vertical(top: Radius.circular(22)),
        child: AiChatScreen(isDrawerMode: true),
      ),
    ),
  );
}
