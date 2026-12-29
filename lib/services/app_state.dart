import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import '../models/academic_models.dart';
import '../models/schedule_models.dart';
import '../models/ai_and_settings_models.dart';
import 'crypto_vault.dart';
import 'notification_service.dart';

enum BackupRestoreMode { merge, overwrite }

class PendingNoticeSubmission {
  final String titleHint;
  final String extractedText;
  final String? attachmentName;
  PendingNoticeSubmission({
    required this.titleHint,
    required this.extractedText,
    this.attachmentName,
  });
}

// MARK: - 全局响应式业务与本地持久化状态中心（支持热重载改色、自动防丢快照、三端统一状态）
class AppState extends ChangeNotifier {
  bool isLoaded = false;
  int currentTabIndex = 0; // 0=今日, 1=课表/日历, 2=待办/考试, 3=AI助手, 4=设置

  List<Semester> semesters = [];
  List<CalendarEvent> events = [];
  List<TodoTask> tasks = [];
  List<ExamCountdown> exams = [];
  List<ChatSession> chatSessions = [];

  List<LLMProviderConfig> providers = [];
  String? activeProviderId;

  CampusProfile campusProfile = CampusProfile();
  AppearanceSettings appearance = AppearanceSettings();
  NotificationPreferences notifications = NotificationPreferences();
  ChaoxingPreferences chaoxing = ChaoxingPreferences();

  PendingNoticeSubmission? pendingNotice;

  late Directory _docsDir;
  Timer? _saveDebounce;

  Semester? get currentSemester {
    if (semesters.isEmpty) return null;
    for (final s in semesters) {
      if (s.isCurrent) return s;
    }
    return semesters.first;
  }

  LLMProviderConfig? get activeProvider {
    if (providers.isEmpty) return null;
    for (final p in providers) {
      if (p.id == activeProviderId) return p;
    }
    return providers.first;
  }

  File? get wallpaperFile {
    final name = appearance.wallpaperFilename;
    if (name == null || name.isEmpty || !isLoaded) return null;
    final f = File('${_docsDir.path}/Wallpapers/$name');
    return f.existsSync() ? f : null;
  }

  Directory get backupsDirectory {
    final dir = Directory('${_docsDir.path}/Backups');
    if (!dir.existsSync()) dir.createSync(recursive: true);
    return dir;
  }

  Future<void> init() async {
    await SecretVault.instance.init();
    _docsDir = await getApplicationDocumentsDirectory();
    await _docsDir.create(recursive: true);

    final dbFile = File('${_docsDir.path}/chrono_campus_db.json');
    if (await dbFile.exists()) {
      try {
        final raw = await dbFile.readAsString();
        final map = jsonDecode(raw) as Map<String, dynamic>;
        _hydrateFromJson(map, merge: false);
      } catch (_) {}
    }

    if (semesters.isEmpty) {
      semesters.add(Semester(
        name: '2026-2027学年第一学期',
        firstWeekMonday: DateTime(2026, 8, 31),
        totalWeeks: 18,
        isCurrent: true,
        periodSlots: PeriodSlot.aufeOfficialSlots(),
      ));
    }

    if (providers.isEmpty) {
      providers = [
        LLMProviderConfig(vendor: DomesticVendorPreset.deepseek),
        LLMProviderConfig(vendor: DomesticVendorPreset.zhipu),
        LLMProviderConfig(vendor: DomesticVendorPreset.qwen),
        LLMProviderConfig(vendor: DomesticVendorPreset.doubao),
        LLMProviderConfig(vendor: DomesticVendorPreset.kimi),
        LLMProviderConfig(vendor: DomesticVendorPreset.siliconflow),
        LLMProviderConfig(vendor: DomesticVendorPreset.hunyuan),
      ];
      activeProviderId = providers.first.id;
    }

    isLoaded = true;
    notifyListeners();
    unawaited(_refreshNotifications());
  }

  void switchTab(int index) {
    currentTabIndex = index;
    notifyListeners();
  }

  void submitNoticeForDecoding(PendingNoticeSubmission req) {
    pendingNotice = req;
    currentTabIndex = 3; // 跳转到 AI 助手页流式展示解读结果
    notifyListeners();
  }

  PendingNoticeSubmission? consumePendingNotice() {
    final p = pendingNotice;
    pendingNotice = null;
    return p;
  }

  /// 任何业务数据或外观改动后调用：通知全界面立即刷新，并防抖写入数据库与「文件」App 可见自动快照
  void commitChanges({bool refreshNotifications = true}) {
    notifyListeners();
    _saveDebounce?.cancel();
    _saveDebounce = Timer(const Duration(milliseconds: 450), () async {
      await saveToDiskAndAutoSnapshot();
      if (refreshNotifications) {
        await _refreshNotifications();
      }
    });
  }

  // MARK: - API Key 与厂商配置
  Future<void> upsertProvider(LLMProviderConfig config, {String? apiKey}) async {
    final idx = providers.indexWhere((p) => p.id == config.id);
    if (idx >= 0) {
      providers[idx] = config;
    } else {
      providers.add(config);
    }
    activeProviderId ??= config.id;
    if (apiKey != null) {
      await SecretVault.instance.writeSecret('llm_${config.id}', apiKey);
    }
    commitChanges(refreshNotifications: false);
  }

  Future<void> deleteProvider(String id) async {
    if (providers.length <= 1) return;
    providers.removeWhere((p) => p.id == id);
    await SecretVault.instance.deleteSecret('llm_$id');
    if (activeProviderId == id) {
      activeProviderId = providers.first.id;
    }
    commitChanges(refreshNotifications: false);
  }

  String readProviderApiKey(String providerId) =>
      SecretVault.instance.readSecret('llm_$providerId') ?? '';

  bool hasProviderApiKey(String providerId) =>
      SecretVault.instance.hasSecret('llm_$providerId');

  // MARK: - 壁纸设置
  Future<void> setWallpaperFromFile(File sourceImage) async {
    final wpDir = Directory('${_docsDir.path}/Wallpapers');
    await wpDir.create(recursive: true);
    if (appearance.wallpaperFilename != null) {
      final old = File('${wpDir.path}/${appearance.wallpaperFilename}');
      if (old.existsSync()) await old.delete();
    }
    final ext = sourceImage.path.split('.').last;
    final newName = 'wp_${DateTime.now().millisecondsSinceEpoch}.$ext';
    await sourceImage.copy('${wpDir.path}/$newName');
    appearance.wallpaperFilename = newName;
    commitChanges(refreshNotifications: false);
  }

  Future<void> clearWallpaper() async {
    final f = wallpaperFile;
    if (f != null && f.existsSync()) await f.delete();
    appearance.wallpaperFilename = null;
    commitChanges(refreshNotifications: false);
  }

  // MARK: - 持久化、防 7 天自签过期自动快照与全量备份恢复
  Map<String, dynamic> buildArchiveJson({
    bool includeChatSessions = true,
    bool includePlainApiKeys = false,
  }) {
    final map = <String, dynamic>{
      'schemaVersion': 1,
      'exportedAt': DateTime.now().toIso8601String(),
      'semesters': semesters.map((e) => e.toJson()).toList(),
      'events': events.map((e) => e.toJson()).toList(),
      'tasks': tasks.map((e) => e.toJson()).toList(),
      'exams': exams.map((e) => e.toJson()).toList(),
      'providers': providers.map((p) {
        final j = p.toJson();
        if (includePlainApiKeys) {
          j['apiKey'] = readProviderApiKey(p.id);
        }
        return j;
      }).toList(),
      'activeProviderId': activeProviderId,
      'campusProfile': campusProfile.toJson(),
      'appearance': appearance.toJson(),
      'notifications': notifications.toJson(),
      'chaoxing': chaoxing.toJson(),
    };
    if (includeChatSessions) {
      map['chatSessions'] = chatSessions.map((e) => e.toJson()).toList();
    }
    return map;
  }

  Future<void> saveToDiskAndAutoSnapshot() async {
    if (!isLoaded) return;
    final payload = const JsonEncoder.withIndent('  ').convert(
      buildArchiveJson(includeChatSessions: true, includePlainApiKeys: false),
    );
    final dbFile = File('${_docsDir.path}/chrono_campus_db.json');
    await dbFile.writeAsString(payload, flush: true);

    // 同步写入 Backups/ 目录（iOS 开启 UIFileSharingEnabled 后可在系统「文件」App 直接拷出！）
    final latestSnap = File('${backupsDirectory.path}/ChronoCampus_AutoBackup_Latest.json');
    await latestSnap.writeAsString(payload, flush: true);

    final dayTag = DateFormat('yyyy-MM-dd').format(DateTime.now());
    final dailySnap = File('${backupsDirectory.path}/ChronoCampus_AutoBackup_$dayTag.json');
    await dailySnap.writeAsString(payload, flush: true);

    _pruneOldSnapshots(keepLatest: 7);
  }

  List<File> listLocalSnapshots() {
    if (!isLoaded) return [];
    final files = backupsDirectory
        .listSync()
        .whereType<File>()
        .where((f) => f.path.toLowerCase().endsWith('.json'))
        .toList();
    files.sort((a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()));
    return files;
  }

  Future<void> restoreFromJsonString(String jsonStr, BackupRestoreMode mode) async {
    final map = jsonDecode(jsonStr) as Map<String, dynamic>;
    _hydrateFromJson(map, merge: mode == BackupRestoreMode.merge);

    // 若备份中显式附带了 apiKey，写入本地加密保险箱
    final rawProviders = (map['providers'] as List?) ?? [];
    for (final item in rawProviders) {
      if (item is Map && item['id'] != null && item['apiKey'] is String) {
        final key = (item['apiKey'] as String).trim();
        if (key.isNotEmpty) {
          await SecretVault.instance.writeSecret('llm_${item['id']}', key);
        }
      }
    }
    commitChanges();
  }

  void _hydrateFromJson(Map<String, dynamic> map, {required bool merge}) {
    final loadedSemesters = ((map['semesters'] as List?) ?? [])
        .map((e) => Semester.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    final loadedEvents = ((map['events'] as List?) ?? [])
        .map((e) => CalendarEvent.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    final loadedTasks = ((map['tasks'] as List?) ?? [])
        .map((e) => TodoTask.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    final loadedExams = ((map['exams'] as List?) ?? [])
        .map((e) => ExamCountdown.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    final loadedChats = ((map['chatSessions'] as List?) ?? [])
        .map((e) => ChatSession.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();
    final loadedProviders = ((map['providers'] as List?) ?? [])
        .map((e) => LLMProviderConfig.fromJson(Map<String, dynamic>.from(e as Map)))
        .toList();

    if (!merge) {
      semesters = loadedSemesters;
      events = loadedEvents;
      tasks = loadedTasks;
      exams = loadedExams;
      if (loadedChats.isNotEmpty) chatSessions = loadedChats;
      if (loadedProviders.isNotEmpty) providers = loadedProviders;
      activeProviderId = (map['activeProviderId'] as String?) ?? providers.firstOrNull?.id;
    } else {
      final existSemIds = semesters.map((s) => s.id).toSet();
      semesters.addAll(loadedSemesters.where((s) => !existSemIds.contains(s.id)));

      final existEvIds = events.map((e) => e.id).toSet();
      events.addAll(loadedEvents.where((e) => !existEvIds.contains(e.id)));

      final existTaskIds = tasks.map((t) => t.id).toSet();
      tasks.addAll(loadedTasks.where((t) => !existTaskIds.contains(t.id)));

      final existExamIds = exams.map((e) => e.id).toSet();
      exams.addAll(loadedExams.where((e) => !existExamIds.contains(e.id)));
    }

    if (map['campusProfile'] is Map) {
      campusProfile =
          CampusProfile.fromJson(Map<String, dynamic>.from(map['campusProfile'] as Map));
    }
    if (map['appearance'] is Map) {
      appearance = AppearanceSettings.fromJson(Map<String, dynamic>.from(map['appearance'] as Map));
    }
    if (map['notifications'] is Map) {
      notifications =
          NotificationPreferences.fromJson(Map<String, dynamic>.from(map['notifications'] as Map));
    }
    if (!merge && map['chaoxing'] is Map) {
      chaoxing = ChaoxingPreferences.fromJson(Map<String, dynamic>.from(map['chaoxing'] as Map));
    }
  }

  void _pruneOldSnapshots({required int keepLatest}) {
    final daily = listLocalSnapshots()
        .where((f) => !f.path.endsWith('ChronoCampus_AutoBackup_Latest.json'))
        .toList();
    if (daily.length <= keepLatest) return;
    for (final old in daily.skip(keepLatest)) {
      try {
        old.deleteSync();
      } catch (_) {}
    }
  }

  Future<void> _refreshNotifications() async {
    await NotificationService.instance.refreshUpcomingNotifications(
      semester: currentSemester,
      events: events,
      tasks: tasks,
      exams: exams,
      prefs: notifications,
    );
  }
}
