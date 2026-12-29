import 'dart:io';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';
import 'package:intl/intl.dart';
import 'package:timezone/data/latest_all.dart' as tzdata;
import 'package:timezone/timezone.dart' as tz;
import '../models/academic_models.dart';
import '../models/schedule_models.dart';
import '../models/ai_and_settings_models.dart';
import 'schedule_engine.dart';

// MARK: - 跨平台智能本地通知管理器（Android / iOS 原生支持，鸿蒙或桌面端优雅降级不报错）
class NotificationService {
  static final NotificationService instance = NotificationService._();
  NotificationService._();

  final FlutterLocalNotificationsPlugin _plugin = FlutterLocalNotificationsPlugin();
  bool _initialized = false;

  Future<void> init() async {
    if (_initialized) return;
    if (!(Platform.isAndroid || Platform.isIOS)) return;

    try {
      tzdata.initializeTimeZones();
      tz.setLocalLocation(tz.getLocation('Asia/Shanghai'));

      const androidInit = AndroidInitializationSettings('@mipmap/ic_launcher');
      const iosInit = DarwinInitializationSettings(
        requestAlertPermission: true,
        requestBadgePermission: true,
        requestSoundPermission: true,
      );
      await _plugin.initialize(
        const InitializationSettings(android: androidInit, iOS: iosInit),
      );
      if (Platform.isAndroid) {
        final androidImpl = _plugin
            .resolvePlatformSpecificImplementation<AndroidFlutterLocalNotificationsPlugin>();
        await androidImpl?.requestNotificationsPermission();
      }
      _initialized = true;
    } catch (_) {
      _initialized = false;
    }
  }

  Future<void> refreshUpcomingNotifications({
    required Semester? semester,
    required List<CalendarEvent> events,
    required List<TodoTask> tasks,
    required List<ExamCountdown> exams,
    required NotificationPreferences prefs,
  }) async {
    if (!(Platform.isAndroid || Platform.isIOS)) return;
    await init();
    if (!_initialized) return;

    try {
      await _plugin.cancelAll();
      final now = DateTime.now();
      int notifId = 100;
      const maxBudget = 58;
      final hm = DateFormat('HH:mm');

      const details = NotificationDetails(
        android: AndroidNotificationDetails(
          'chrono_campus_schedule',
          '课表与DDL提醒',
          channelDescription: '上课前教室提醒、待办倒计时与每晚早八晚报',
          importance: Importance.high,
          priority: Priority.high,
        ),
        iOS: DarwinNotificationDetails(),
      );

      // 1. 未来 5 天的上课前提醒 + 每晚次日早八/课程预告晚报
      for (int offset = 0; offset < 5 && notifId - 100 < maxBudget; offset++) {
        final targetDay = startOfDay(now).add(Duration(days: offset));
        final res = ScheduleEngine.resolveCoursesOnDate(date: targetDay, semester: semester);

        if (prefs.enableCourseReminder && res.dayOverride?.kind != DayOverrideKind.holiday) {
          for (final inst in res.instances) {
            if (notifId - 100 >= maxBudget) break;
            final fireAt =
                inst.startTime.subtract(Duration(minutes: prefs.courseMinutesBefore));
            if (!fireAt.isAfter(now)) continue;

            final loc = inst.location.isEmpty ? '未填教室' : inst.location;
            await _scheduleOne(
              id: notifId++,
              title: '即将上课：${inst.course.name}',
              body: '📍 $loc · 第${inst.startPeriod}-${inst.endPeriod}节（${prefs.courseMinutesBefore}分钟后开始）',
              fireAt: fireAt,
              details: details,
            );
          }
        }

        if (prefs.enableEveningBrief && notifId - 100 < maxBudget) {
          final briefAt = DateTime(
            targetDay.year,
            targetDay.month,
            targetDay.day,
            prefs.eveningBriefHour,
            prefs.eveningBriefMinute,
          );
          if (briefAt.isAfter(now)) {
            final nextDay = targetDay.add(const Duration(days: 1));
            final sum = ScheduleEngine.summarizeDay(
              date: nextDay,
              semester: semester,
              allEvents: events,
              allTasks: tasks,
              allExams: exams,
            );
            final dueCount = sum.dueTasks.where((t) => !t.isCompleted).length;
            String title;
            String body;
            if (sum.isHolidayPaused) {
              title = '🌙 明日课程晚报：放假停课';
              body = '明天已标记为放假停课，好好休息！明日截止待办 $dueCount 项。';
            } else if (sum.courses.isNotEmpty) {
              final first = sum.courses.first;
              final early8 = first.startPeriod == 1;
              title = early8
                  ? '⏰ 明日有早八！共 ${sum.courses.length} 节课'
                  : '🌙 明日课程预告：共 ${sum.courses.length} 节课';
              final loc = first.location.isEmpty ? '' : ' @ ${first.location}';
              body =
                  '首节 ${hm.format(first.startTime)} ${first.course.name}$loc；另有日程 ${sum.events.length} 项、明日截止待办 $dueCount 项。';
            } else {
              title = '🌙 明日无课预告';
              body = '明天没有排课！共有日程 ${sum.events.length} 项，明日截止待办 $dueCount 项。';
            }
            await _scheduleOne(
              id: notifId++,
              title: title,
              body: body,
              fireAt: briefAt,
              details: details,
            );
          }
        }
      }

      // 2. 待办 DDL 多节点倒计时提醒
      if (prefs.enableDdlReminder) {
        for (final task in tasks) {
          if (task.isCompleted || task.dueDate == null || notifId - 100 >= maxBudget) continue;
          for (final offsetMin in task.reminderOffsetsMinutes) {
            if (notifId - 100 >= maxBudget) break;
            final fireAt = task.dueDate!.subtract(Duration(minutes: offsetMin));
            if (!fireAt.isAfter(now)) continue;

            final desc = offsetMin >= 1440
                ? '${offsetMin ~/ 1440}天后'
                : (offsetMin >= 60 ? '${offsetMin ~/ 60}小时后' : '$offsetMin分钟后');
            await _scheduleOne(
              id: notifId++,
              title: '📌 DDL 倒计时（$desc截止）',
              body: task.title,
              fireAt: fireAt,
              details: details,
            );
          }
        }
      }
    } catch (_) {}
  }

  Future<void> _scheduleOne({
    required int id,
    required String title,
    required String body,
    required DateTime fireAt,
    required NotificationDetails details,
  }) async {
    final tzDate = tz.TZDateTime.from(fireAt, tz.local);
    await _plugin.zonedSchedule(
      id,
      title,
      body,
      tzDate,
      details,
      androidScheduleMode: AndroidScheduleMode.inexactAllowWhileIdle,
      uiLocalNotificationDateInterpretation:
          UILocalNotificationDateInterpretation.absoluteTime,
    );
  }
}
