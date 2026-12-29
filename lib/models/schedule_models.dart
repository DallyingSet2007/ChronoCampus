import 'package:uuid/uuid.dart';
import 'academic_models.dart';

const _uuid = Uuid();

// MARK: - 普通日程模型
enum EventRepeatRule {
  none('none', '不重复'),
  daily('daily', '每天'),
  weekly('weekly', '每周'),
  monthly('monthly', '每月');

  final String key;
  final String displayName;
  const EventRepeatRule(this.key, this.displayName);

  static EventRepeatRule fromKey(String? k) =>
      EventRepeatRule.values.firstWhere((e) => e.key == k, orElse: () => EventRepeatRule.none);
}

class CalendarEvent {
  String id;
  String title;
  DateTime startTime;
  DateTime endTime;
  bool isAllDay;
  String location;
  String notes;
  EventRepeatRule repeatRule;
  int? reminderMinutesBefore;
  String colorHex;

  CalendarEvent({
    String? id,
    required this.title,
    required this.startTime,
    required DateTime endTime,
    this.isAllDay = false,
    this.location = '',
    this.notes = '',
    this.repeatRule = EventRepeatRule.none,
    this.reminderMinutesBefore = 15,
    this.colorHex = '#5C9EAD',
  })  : id = id ?? _uuid.v4(),
        endTime = endTime.isBefore(startTime) ? startTime : endTime;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'startTime': startTime.toIso8601String(),
        'endTime': endTime.toIso8601String(),
        'isAllDay': isAllDay,
        'location': location,
        'notes': notes,
        'repeatRule': repeatRule.key,
        'reminderMinutesBefore': reminderMinutesBefore,
        'colorHex': colorHex,
      };

  factory CalendarEvent.fromJson(Map<String, dynamic> json) {
    final st = DateTime.tryParse((json['startTime'] as String?) ?? '') ?? DateTime.now();
    final et = DateTime.tryParse((json['endTime'] as String?) ?? '') ?? st.add(const Duration(hours: 1));
    return CalendarEvent(
      id: json['id'] as String?,
      title: (json['title'] as String?) ?? '',
      startTime: st,
      endTime: et,
      isAllDay: (json['isAllDay'] as bool?) ?? false,
      location: (json['location'] as String?) ?? '',
      notes: (json['notes'] as String?) ?? '',
      repeatRule: EventRepeatRule.fromKey(json['repeatRule'] as String?),
      reminderMinutesBefore: (json['reminderMinutesBefore'] as num?)?.toInt(),
      colorHex: (json['colorHex'] as String?) ?? '#5C9EAD',
    );
  }
}

// MARK: - 待办事项 / DDL 模型（支持通知拆解多步骤父子任务 & 学习通作业绑定）
enum TaskPriority {
  high('high', '紧急重要', 3),
  medium('medium', '普通', 2),
  low('low', '低优', 1);

  final String key;
  final String displayName;
  final int sortWeight;
  const TaskPriority(this.key, this.displayName, this.sortWeight);

  static TaskPriority fromKey(String? k) =>
      TaskPriority.values.firstWhere((e) => e.key == k, orElse: () => TaskPriority.medium);
}

class TodoSubStep {
  String id;
  String title;
  bool isCompleted;

  TodoSubStep({
    String? id,
    required this.title,
    this.isCompleted = false,
  }) : id = id ?? _uuid.v4();

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'isCompleted': isCompleted,
      };

  factory TodoSubStep.fromJson(Map<String, dynamic> json) => TodoSubStep(
        id: json['id'] as String?,
        title: (json['title'] as String?) ?? '',
        isCompleted: (json['isCompleted'] as bool?) ?? false,
      );
}

class TodoTask {
  String id;
  String title;
  String details;
  DateTime? dueDate;
  bool isCompleted;
  DateTime? completedAt;
  TaskPriority priority;
  List<TodoSubStep> subSteps;
  String? sourceNoticeSummary;
  List<int> reminderOffsetsMinutes;
  String? linkedCourseId;
  DateTime createdAt;

  TodoTask({
    String? id,
    required this.title,
    this.details = '',
    this.dueDate,
    this.isCompleted = false,
    this.completedAt,
    this.priority = TaskPriority.medium,
    List<TodoSubStep>? subSteps,
    this.sourceNoticeSummary,
    List<int>? reminderOffsetsMinutes,
    this.linkedCourseId,
    DateTime? createdAt,
  })  : id = id ?? _uuid.v4(),
        subSteps = subSteps ?? [],
        reminderOffsetsMinutes = reminderOffsetsMinutes ?? [1440, 120],
        createdAt = createdAt ?? DateTime.now();

  int get completedStepCount => subSteps.where((s) => s.isCompleted).length;

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'details': details,
        'dueDate': dueDate?.toIso8601String(),
        'isCompleted': isCompleted,
        'completedAt': completedAt?.toIso8601String(),
        'priority': priority.key,
        'subSteps': subSteps.map((e) => e.toJson()).toList(),
        'sourceNoticeSummary': sourceNoticeSummary,
        'reminderOffsetsMinutes': reminderOffsetsMinutes,
        'linkedCourseId': linkedCourseId,
        'createdAt': createdAt.toIso8601String(),
      };

  factory TodoTask.fromJson(Map<String, dynamic> json) => TodoTask(
        id: json['id'] as String?,
        title: (json['title'] as String?) ?? '',
        details: (json['details'] as String?) ?? '',
        dueDate: json['dueDate'] != null ? DateTime.tryParse(json['dueDate'] as String) : null,
        isCompleted: (json['isCompleted'] as bool?) ?? false,
        completedAt: json['completedAt'] != null ? DateTime.tryParse(json['completedAt'] as String) : null,
        priority: TaskPriority.fromKey(json['priority'] as String?),
        subSteps: ((json['subSteps'] as List?) ?? [])
            .map((e) => TodoSubStep.fromJson(Map<String, dynamic>.from(e as Map)))
            .toList(),
        sourceNoticeSummary: json['sourceNoticeSummary'] as String?,
        reminderOffsetsMinutes: ((json['reminderOffsetsMinutes'] as List?) ?? [1440, 120])
            .map((e) => (e as num).toInt())
            .toList(),
        linkedCourseId: json['linkedCourseId'] as String?,
        createdAt: DateTime.tryParse((json['createdAt'] as String?) ?? '') ?? DateTime.now(),
      );
}

// MARK: - 考试安排与倒数日模型
class ExamCountdown {
  String id;
  String title;
  DateTime examDate;
  DateTime? endTime;
  String location;
  String seatNumber;
  String notes;
  bool isPinned;
  String colorHex;
  String? linkedCourseId;

  ExamCountdown({
    String? id,
    required this.title,
    required this.examDate,
    this.endTime,
    this.location = '',
    this.seatNumber = '',
    this.notes = '',
    this.isPinned = true,
    this.colorHex = '#C87D74',
    this.linkedCourseId,
  }) : id = id ?? _uuid.v4();

  int daysRemaining([DateTime? reference]) {
    final ref = startOfDay(reference ?? DateTime.now());
    final target = startOfDay(examDate);
    return target.difference(ref).inDays;
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'examDate': examDate.toIso8601String(),
        'endTime': endTime?.toIso8601String(),
        'location': location,
        'seatNumber': seatNumber,
        'notes': notes,
        'isPinned': isPinned,
        'colorHex': colorHex,
        'linkedCourseId': linkedCourseId,
      };

  factory ExamCountdown.fromJson(Map<String, dynamic> json) => ExamCountdown(
        id: json['id'] as String?,
        title: (json['title'] as String?) ?? '',
        examDate: DateTime.tryParse((json['examDate'] as String?) ?? '') ?? DateTime.now(),
        endTime: json['endTime'] != null ? DateTime.tryParse(json['endTime'] as String) : null,
        location: (json['location'] as String?) ?? '',
        seatNumber: (json['seatNumber'] as String?) ?? '',
        notes: (json['notes'] as String?) ?? '',
        isPinned: (json['isPinned'] as bool?) ?? true,
        colorHex: (json['colorHex'] as String?) ?? '#C87D74',
        linkedCourseId: json['linkedCourseId'] as String?,
      );
}
