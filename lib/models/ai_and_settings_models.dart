import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import 'academic_models.dart';

const _uuid = Uuid();

// MARK: - 7 大主流国产大模型厂商预设 + 自定义接口
enum DomesticVendorPreset {
  deepseek(
    'deepseek',
    'DeepSeek（深度求索）',
    'https://api.deepseek.com/v1',
    'deepseek-chat',
    ['deepseek-chat', 'deepseek-reasoner'],
    'deepseek-chat 响应快；deepseek-reasoner 原生支持深度思考（思维链折叠展示）。',
  ),
  qwen(
    'qwen',
    '阿里云百炼（通义千问）',
    'https://dashscope.aliyuncs.com/compatible-mode/v1',
    'qwen-plus',
    ['qwen-plus', 'qwen-max', 'qwen-turbo', 'qwq-32b'],
    '请填入阿里云百炼平台 API Key，兼容模式地址已自动配置。',
  ),
  doubao(
    'doubao',
    '火山引擎方舟（豆包）',
    'https://ark.cn-beijing.volces.com/api/v3',
    'doubao-1-5-pro-32k-250115',
    ['doubao-1-5-pro-32k-250115', 'doubao-1-5-thinking-pro-250415'],
    '支持直接填模型名，或填写火山方舟控制台创建的推理接入点 ID（如 ep-2026xxxx）。',
  ),
  zhipu(
    'zhipu',
    '智谱开放平台（GLM）',
    'https://open.bigmodel.cn/api/paas/v4',
    'glm-4-flash',
    ['glm-4-flash', 'glm-4-plus', 'glm-4-air', 'glm-z1-flash'],
    'glm-4-flash 与 glm-z1-flash 为智谱官方免费模型，非常适合日常排程与读学校通知！',
  ),
  kimi(
    'kimi',
    '月之暗面（Kimi）',
    'https://api.moonshot.cn/v1',
    'moonshot-v1-32k',
    ['kimi-k2-0711-preview', 'moonshot-v1-32k', 'moonshot-v1-128k'],
    '长文本能力极强，非常适合一次性解析上万字的学校评优红头文件或超长 Excel 大表。',
  ),
  siliconflow(
    'siliconflow',
    '硅基流动（SiliconFlow）',
    'https://api.siliconflow.cn/v1',
    'Qwen/Qwen2.5-72B-Instruct',
    [
      'Qwen/Qwen2.5-72B-Instruct',
      'deepseek-ai/DeepSeek-V3',
      'deepseek-ai/DeepSeek-R1',
      'Qwen/Qwen2.5-7B-Instruct',
    ],
    '聚合通义、DeepSeek 等多款模型（含免费小模型），可点击“一键拉取模型列表”快速选择。',
  ),
  hunyuan(
    'hunyuan',
    '腾讯混元（Hunyuan）',
    'https://api.hunyuan.cloud.tencent.com/v1',
    'hunyuan-turbo',
    ['hunyuan-turbo', 'hunyuan-standard', 'hunyuan-pro'],
    '请使用腾讯云混元 OpenAI 兼容接口密钥。',
  ),
  custom(
    'custom',
    '自定义兼容接口',
    'https://api.example.com/v1',
    '',
    [],
    '支持任何兼容 /chat/completions 的国内聚合平台或校园网自建 Ollama / vLLM。',
  );

  final String key;
  final String displayName;
  final String defaultBaseUrl;
  final String defaultModelId;
  final List<String> recommendedModels;
  final String tip;

  const DomesticVendorPreset(
    this.key,
    this.displayName,
    this.defaultBaseUrl,
    this.defaultModelId,
    this.recommendedModels,
    this.tip,
  );

  static DomesticVendorPreset fromKey(String? k) =>
      DomesticVendorPreset.values.firstWhere(
        (e) => e.key == k,
        orElse: () => DomesticVendorPreset.deepseek,
      );
}

class LLMProviderConfig {
  String id;
  String name;
  DomesticVendorPreset vendor;
  String baseUrl;
  String modelId;
  double temperature;
  String customSystemPrompt;

  LLMProviderConfig({
    String? id,
    String? name,
    this.vendor = DomesticVendorPreset.deepseek,
    String? baseUrl,
    String? modelId,
    this.temperature = 0.3,
    this.customSystemPrompt = '',
  })  : id = id ?? _uuid.v4(),
        name = name ?? vendor.displayName,
        baseUrl = baseUrl ?? vendor.defaultBaseUrl,
        modelId = modelId ?? vendor.defaultModelId;

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'vendor': vendor.key,
        'baseUrl': baseUrl,
        'modelId': modelId,
        'temperature': temperature,
        'customSystemPrompt': customSystemPrompt,
      };

  factory LLMProviderConfig.fromJson(Map<String, dynamic> json) {
    final vendor = DomesticVendorPreset.fromKey(json['vendor'] as String?);
    return LLMProviderConfig(
      id: json['id'] as String?,
      name: json['name'] as String?,
      vendor: vendor,
      baseUrl: json['baseUrl'] as String?,
      modelId: json['modelId'] as String?,
      temperature: (json['temperature'] as num?)?.toDouble() ?? 0.3,
      customSystemPrompt: (json['customSystemPrompt'] as String?) ?? '',
    );
  }
}

// MARK: - AI 聊天气泡内的日程操作预览确认卡片模型
enum ScheduleActionKind {
  addEvent('add_event', '新增日程', false),
  updateEvent('update_event', '修改日程', false),
  deleteEvent('delete_event', '删除日程', true),
  addTodo('add_todo', '新增待办', false),
  completeTodo('complete_todo', '完成待办', false),
  deleteTodo('delete_todo', '删除待办', true),
  addExam('add_exam', '新增考试/倒数日', false),
  courseOverride('course_override', '单次调课/停课', false);

  final String key;
  final String badge;
  final bool isDestructive;
  const ScheduleActionKind(this.key, this.badge, this.isDestructive);

  static ScheduleActionKind? tryFromKey(String? k) {
    for (final v in ScheduleActionKind.values) {
      if (v.key == k) return v;
    }
    return null;
  }
}

class ScheduleActionProposal {
  String id;
  ScheduleActionKind kind;
  String title;
  String? startDateIso;
  String? endDateIso;
  bool? isAllDay;
  String? location;
  String? notes;
  String? priority;
  List<String> subSteps;
  String? courseName;
  String? targetId;
  int? overrideWeek;
  int? originalWeekday;
  int? originalStartPeriod;
  bool? isCancelledCourse;
  int? newStartPeriod;
  int? newEndPeriod;
  bool isSelected;
  bool isApplied;

  ScheduleActionProposal({
    String? id,
    required this.kind,
    required this.title,
    this.startDateIso,
    this.endDateIso,
    this.isAllDay,
    this.location,
    this.notes,
    this.priority,
    List<String>? subSteps,
    this.courseName,
    this.targetId,
    this.overrideWeek,
    this.originalWeekday,
    this.originalStartPeriod,
    this.isCancelledCourse,
    this.newStartPeriod,
    this.newEndPeriod,
    this.isSelected = true,
    this.isApplied = false,
  })  : id = id ?? _uuid.v4(),
        subSteps = subSteps ?? [];

  Map<String, dynamic> toJson() => {
        'id': id,
        'kind': kind.key,
        'title': title,
        'startDateISO': startDateIso,
        'endDateISO': endDateIso,
        'isAllDay': isAllDay,
        'location': location,
        'notes': notes,
        'priority': priority,
        'subSteps': subSteps,
        'courseName': courseName,
        'targetId': targetId,
        'overrideWeek': overrideWeek,
        'originalWeekday': originalWeekday,
        'originalStartPeriod': originalStartPeriod,
        'isCancelledCourse': isCancelledCourse,
        'newStartPeriod': newStartPeriod,
        'newEndPeriod': newEndPeriod,
        'isSelected': isSelected,
        'isApplied': isApplied,
      };

  factory ScheduleActionProposal.fromJson(Map<String, dynamic> json) =>
      ScheduleActionProposal(
        id: json['id'] as String?,
        kind: ScheduleActionKind.tryFromKey(json['kind'] as String?) ?? ScheduleActionKind.addTodo,
        title: (json['title'] as String?) ?? '',
        startDateIso: json['startDateISO'] as String?,
        endDateIso: json['endDateISO'] as String?,
        isAllDay: json['isAllDay'] as bool?,
        location: json['location'] as String?,
        notes: json['notes'] as String?,
        priority: json['priority'] as String?,
        subSteps: ((json['subSteps'] as List?) ?? []).map((e) => e.toString()).toList(),
        courseName: json['courseName'] as String?,
        targetId: json['targetId'] as String?,
        overrideWeek: (json['overrideWeek'] as num?)?.toInt(),
        originalWeekday: (json['originalWeekday'] as num?)?.toInt(),
        originalStartPeriod: (json['originalStartPeriod'] as num?)?.toInt(),
        isCancelledCourse: json['isCancelledCourse'] as bool?,
        newStartPeriod: (json['newStartPeriod'] as num?)?.toInt(),
        newEndPeriod: (json['newEndPeriod'] as num?)?.toInt(),
        isSelected: (json['isSelected'] as bool?) ?? true,
        isApplied: (json['isApplied'] as bool?) ?? false,
      );
}

// MARK: - “一键读懂垃圾话通知”白话报告模型
class NoticeDecodeReport {
  String noticeTitle;
  String relevanceLevel;
  String relevanceExplanation;
  List<String> plainSummary;
  List<String> requiredMaterials;
  List<String> pitfallsAndTips;

  NoticeDecodeReport({
    required this.noticeTitle,
    required this.relevanceLevel,
    required this.relevanceExplanation,
    List<String>? plainSummary,
    List<String>? requiredMaterials,
    List<String>? pitfallsAndTips,
  })  : plainSummary = plainSummary ?? [],
        requiredMaterials = requiredMaterials ?? [],
        pitfallsAndTips = pitfallsAndTips ?? [];

  Map<String, dynamic> toJson() => {
        'noticeTitle': noticeTitle,
        'relevanceLevel': relevanceLevel,
        'relevanceExplanation': relevanceExplanation,
        'plainSummary': plainSummary,
        'requiredMaterials': requiredMaterials,
        'pitfallsAndTips': pitfallsAndTips,
      };

  factory NoticeDecodeReport.fromJson(Map<String, dynamic> json) => NoticeDecodeReport(
        noticeTitle: (json['noticeTitle'] as String?) ?? '学校通知解读',
        relevanceLevel: (json['relevanceLevel'] as String?) ?? '需核对条件',
        relevanceExplanation: (json['relevanceExplanation'] as String?) ?? '',
        plainSummary: ((json['plainSummary'] as List?) ?? []).map((e) => e.toString()).toList(),
        requiredMaterials:
            ((json['requiredMaterials'] as List?) ?? []).map((e) => e.toString()).toList(),
        pitfallsAndTips:
            ((json['pitfallsAndTips'] as List?) ?? []).map((e) => e.toString()).toList(),
      );
}

// MARK: - 多会话聊天模型
class ChatMessage {
  String id;
  String role; // 'user' | 'assistant' | 'system'
  String content;
  String reasoningContent;
  String? attachmentName;
  List<ScheduleActionProposal> proposals;
  NoticeDecodeReport? noticeReport;
  DateTime createdAt;

  ChatMessage({
    String? id,
    required this.role,
    required this.content,
    this.reasoningContent = '',
    this.attachmentName,
    List<ScheduleActionProposal>? proposals,
    this.noticeReport,
    DateTime? createdAt,
  })  : id = id ?? _uuid.v4(),
        proposals = proposals ?? [],
        createdAt = createdAt ?? DateTime.now();

  Map<String, dynamic> toJson() => {
        'id': id,
        'role': role,
        'content': content,
        'reasoningContent': reasoningContent,
        'attachmentName': attachmentName,
        'proposals': proposals.map((e) => e.toJson()).toList(),
        'noticeReport': noticeReport?.toJson(),
        'createdAt': createdAt.toIso8601String(),
      };

  factory ChatMessage.fromJson(Map<String, dynamic> json) => ChatMessage(
        id: json['id'] as String?,
        role: (json['role'] as String?) ?? 'user',
        content: (json['content'] as String?) ?? '',
        reasoningContent: (json['reasoningContent'] as String?) ?? '',
        attachmentName: json['attachmentName'] as String?,
        proposals: ((json['proposals'] as List?) ?? [])
            .map((e) => ScheduleActionProposal.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        noticeReport: json['noticeReport'] != null
            ? NoticeDecodeReport.fromJson(Map<String, dynamic>.from(json['noticeReport'] as Map))
            : null,
        createdAt: DateTime.tryParse((json['createdAt'] as String?) ?? '') ?? DateTime.now(),
      );
}

class ChatSession {
  String id;
  String title;
  bool isNoticeSession;
  DateTime createdAt;
  DateTime updatedAt;
  List<ChatMessage> messages;

  ChatSession({
    String? id,
    this.title = '新对话',
    this.isNoticeSession = false,
    DateTime? createdAt,
    DateTime? updatedAt,
    List<ChatMessage>? messages,
  })  : id = id ?? _uuid.v4(),
        createdAt = createdAt ?? DateTime.now(),
        updatedAt = updatedAt ?? DateTime.now(),
        messages = messages ?? [];

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'isNoticeSession': isNoticeSession,
        'createdAt': createdAt.toIso8601String(),
        'updatedAt': updatedAt.toIso8601String(),
        'messages': messages.map((e) => e.toJson()).toList(),
      };

  factory ChatSession.fromJson(Map<String, dynamic> json) => ChatSession(
        id: json['id'] as String?,
        title: (json['title'] as String?) ?? '新对话',
        isNoticeSession: (json['isNoticeSession'] as bool?) ?? false,
        createdAt: DateTime.tryParse((json['createdAt'] as String?) ?? '') ?? DateTime.now(),
        updatedAt: DateTime.tryParse((json['updatedAt'] as String?) ?? '') ?? DateTime.now(),
        messages: ((json['messages'] as List?) ?? [])
            .map((e) => ChatMessage.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
      );
}

// MARK: - 校园画像、外观、通知与学习通可选开关配置
class CampusProfile {
  bool isEnabled;
  String university;
  String college;
  String major;
  String grade;
  String className;
  String campus;
  String identityTags;

  CampusProfile({
    this.isEnabled = true,
    this.university = '',
    this.college = '',
    this.major = '',
    this.grade = '',
    this.className = '',
    this.campus = '',
    this.identityTags = '',
  });

  bool get isConfigured => [
        university,
        college,
        major,
        grade,
        className,
        campus,
        identityTags,
      ].any((s) => s.trim().isNotEmpty);

  String get promptDescription {
    final parts = <String>[];
    if (university.trim().isNotEmpty) parts.add('学校：$university');
    if (college.trim().isNotEmpty) parts.add('学院：$college');
    if (major.trim().isNotEmpty) parts.add('专业：$major');
    if (grade.trim().isNotEmpty) parts.add('年级：$grade');
    if (className.trim().isNotEmpty) parts.add('班级：$className');
    if (campus.trim().isNotEmpty) parts.add('校区：$campus');
    if (identityTags.trim().isNotEmpty) parts.add('身份标签：$identityTags');
    return parts.join('；');
  }

  Map<String, dynamic> toJson() => {
        'isEnabled': isEnabled,
        'university': university,
        'college': college,
        'major': major,
        'grade': grade,
        'className': className,
        'campus': campus,
        'identityTags': identityTags,
      };

  factory CampusProfile.fromJson(Map<String, dynamic> json) => CampusProfile(
        isEnabled: (json['isEnabled'] as bool?) ?? true,
        university: (json['university'] as String?) ?? '',
        college: (json['college'] as String?) ?? '',
        major: (json['major'] as String?) ?? '',
        grade: (json['grade'] as String?) ?? '',
        className: (json['className'] as String?) ?? '',
        campus: (json['campus'] as String?) ?? '',
        identityTags: (json['identityTags'] as String?) ?? '',
      );
}

enum NonCurrentWeekMode {
  dimmed('dimmed', '半透明虚化展示'),
  hidden('hidden', '完全隐藏非本周课程');

  final String key;
  final String displayName;
  const NonCurrentWeekMode(this.key, this.displayName);

  static NonCurrentWeekMode fromKey(String? k) =>
      k == 'hidden' ? NonCurrentWeekMode.hidden : NonCurrentWeekMode.dimmed;
}

class AppearanceSettings {
  String themeModeKey; // 'system' | 'light' | 'dark'
  CoursePaletteStyle paletteStyle;
  String seedAccentHex;
  bool showWeekend;
  NonCurrentWeekMode nonCurrentWeekMode;
  String? wallpaperFilename;
  double wallpaperBlur;
  double cardOpacity;

  AppearanceSettings({
    this.themeModeKey = 'system',
    this.paletteStyle = CoursePaletteStyle.morandi,
    this.seedAccentHex = '#476BC8',
    this.showWeekend = true,
    this.nonCurrentWeekMode = NonCurrentWeekMode.dimmed,
    this.wallpaperFilename,
    this.wallpaperBlur = 6.0,
    this.cardOpacity = 0.88,
  });

  ThemeMode get flutterThemeMode {
    switch (themeModeKey) {
      case 'light':
        return ThemeMode.light;
      case 'dark':
        return ThemeMode.dark;
      default:
        return ThemeMode.system;
    }
  }

  Map<String, dynamic> toJson() => {
        'themeModeKey': themeModeKey,
        'paletteStyle': paletteStyle.key,
        'seedAccentHex': seedAccentHex,
        'showWeekend': showWeekend,
        'nonCurrentWeekMode': nonCurrentWeekMode.key,
        'wallpaperFilename': wallpaperFilename,
        'wallpaperBlur': wallpaperBlur,
        'cardOpacity': cardOpacity,
      };

  factory AppearanceSettings.fromJson(Map<String, dynamic> json) => AppearanceSettings(
        themeModeKey: (json['themeModeKey'] as String?) ?? 'system',
        paletteStyle: CoursePaletteStyle.fromKey(json['paletteStyle'] as String?),
        seedAccentHex: (json['seedAccentHex'] as String?) ?? '#476BC8',
        showWeekend: (json['showWeekend'] as bool?) ?? true,
        nonCurrentWeekMode: NonCurrentWeekMode.fromKey(json['nonCurrentWeekMode'] as String?),
        wallpaperFilename: json['wallpaperFilename'] as String?,
        wallpaperBlur: (json['wallpaperBlur'] as num?)?.toDouble() ?? 6.0,
        cardOpacity: (json['cardOpacity'] as num?)?.toDouble() ?? 0.88,
      );
}

class NotificationPreferences {
  bool enableCourseReminder;
  int courseMinutesBefore;
  bool enableDdlReminder;
  bool enableEveningBrief;
  int eveningBriefHour;
  int eveningBriefMinute;

  NotificationPreferences({
    this.enableCourseReminder = true,
    this.courseMinutesBefore = 15,
    this.enableDdlReminder = true,
    this.enableEveningBrief = true,
    this.eveningBriefHour = 21,
    this.eveningBriefMinute = 30,
  });

  Map<String, dynamic> toJson() => {
        'enableCourseReminder': enableCourseReminder,
        'courseMinutesBefore': courseMinutesBefore,
        'enableDdlReminder': enableDdlReminder,
        'enableEveningBrief': enableEveningBrief,
        'eveningBriefHour': eveningBriefHour,
        'eveningBriefMinute': eveningBriefMinute,
      };

  factory NotificationPreferences.fromJson(Map<String, dynamic> json) =>
      NotificationPreferences(
        enableCourseReminder: (json['enableCourseReminder'] as bool?) ?? true,
        courseMinutesBefore: (json['courseMinutesBefore'] as num?)?.toInt() ?? 15,
        enableDdlReminder: (json['enableDdlReminder'] as bool?) ?? true,
        enableEveningBrief: (json['enableEveningBrief'] as bool?) ?? true,
        eveningBriefHour: (json['eveningBriefHour'] as num?)?.toInt() ?? 21,
        eveningBriefMinute: (json['eveningBriefMinute'] as num?)?.toInt() ?? 30,
      );
}

class ChaoxingPreferences {
  bool isEnabled;
  bool hasExplicitlyDeclined;
  bool onlyScanCurrentSemesterCourses;
  bool autoCompleteSubmittedTasks;
  DateTime? lastSyncedAt;

  ChaoxingPreferences({
    this.isEnabled = false,
    this.hasExplicitlyDeclined = false,
    this.onlyScanCurrentSemesterCourses = true,
    this.autoCompleteSubmittedTasks = true,
    this.lastSyncedAt,
  });

  Map<String, dynamic> toJson() => {
        'isEnabled': isEnabled,
        'hasExplicitlyDeclined': hasExplicitlyDeclined,
        'onlyScanCurrentSemesterCourses': onlyScanCurrentSemesterCourses,
        'autoCompleteSubmittedTasks': autoCompleteSubmittedTasks,
        'lastSyncedAt': lastSyncedAt?.toIso8601String(),
      };

  factory ChaoxingPreferences.fromJson(Map<String, dynamic> json) => ChaoxingPreferences(
        isEnabled: (json['isEnabled'] as bool?) ?? false,
        hasExplicitlyDeclined: (json['hasExplicitlyDeclined'] as bool?) ?? false,
        onlyScanCurrentSemesterCourses:
            (json['onlyScanCurrentSemesterCourses'] as bool?) ?? true,
        autoCompleteSubmittedTasks: (json['autoCompleteSubmittedTasks'] as bool?) ?? true,
        lastSyncedAt: json['lastSyncedAt'] != null
            ? DateTime.tryParse(json['lastSyncedAt'] as String)
            : null,
      );
}
