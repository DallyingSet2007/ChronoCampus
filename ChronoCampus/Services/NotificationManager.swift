import Foundation
import UserNotifications

// MARK: - 智能本地通知管理器（完全兼容免费 Apple ID 自签，无需远程推送 Entitlement）
public final class NotificationManager {
    public static let shared = NotificationManager()
    private init() {}

    public func requestPermissionIfNeeded() async -> Bool {
        let center = UNUserNotificationCenter.current()
        let settings = await center.notificationSettings()
        switch settings.authorizationStatus {
        case .authorized, .provisional, .ephemeral:
            return true
        case .notDetermined:
            return (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
        default:
            return false
        }
    }

    /// 刷新未来 7 天内的课程提醒、普通日程提醒、DDL 多节点倒计时与每晚次日早八摘要（不超过 iOS 本地通知 64 条上限）
    public func refreshUpcomingNotifications(
        semester: Semester?,
        events: [CalendarEvent],
        tasks: [TodoTask],
        exams: [ExamCountdown],
        preferences: NotificationPreferences
    ) async {
        let center = UNUserNotificationCenter.current()
        center.removeAllPendingNotificationRequests()

        guard await requestPermissionIfNeeded() else { return }

        let now = Date()
        let calendar = Calendar.mondayFirst
        var scheduledCount = 0
        let maxBudget = 60

        // 1. 未来 5 天内的上课前提醒与每晚次日课程预告
        for dayOffset in 0..<5 {
            guard scheduledCount < maxBudget,
                  let targetDay = calendar.date(byAdding: .day, value: dayOffset, to: calendar.startOfDay(for: now)) else {
                break
            }

            let (courses, dayOverride) = ScheduleEngine.resolveCourses(
                on: targetDay,
                in: semester,
                includeNonCurrentWeek: false,
                calendar: calendar
            )

            // 上课前 N 分钟提醒
            if preferences.enableCourseReminder && dayOverride?.kind != .holiday {
                for instance in courses where !instance.isCancelled {
                    guard scheduledCount < maxBudget else { break }
                    let fireDate = instance.startTime.addingTimeInterval(TimeInterval(-preferences.courseMinutesBefore * 60))
                    guard fireDate > now else { continue }

                    let locText = instance.location.isEmpty ? "未填教室" : instance.location
                    let content = UNMutableNotificationContent()
                    content.title = "即将上课：\(instance.course.name)"
                    content.body = "📍 \(locText) · 第\(instance.startPeriod)-\(instance.endPeriod)节（\(preferences.courseMinutesBefore)分钟后开始）"
                    content.sound = .default

                    let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
                    let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                    let req = UNNotificationRequest(identifier: "cc.course.\(instance.id)", content: content, trigger: trigger)
                    try? await center.add(req)
                    scheduledCount += 1
                }
            }

            // 每晚预告“次日课程与早八提醒”
            if preferences.enableEveningBrief,
               let nextDay = calendar.date(byAdding: .day, value: 1, to: targetDay),
               let briefTime = calendar.date(
                   bySettingHour: preferences.eveningBriefHour,
                   minute: preferences.eveningBriefMinute,
                   second: 0,
                   of: targetDay
               ),
               briefTime > now,
               scheduledCount < maxBudget {
                let summary = ScheduleEngine.summarizeDay(
                    date: nextDay,
                    semester: semester,
                    allEvents: events,
                    allTasks: tasks,
                    allExams: exams,
                    calendar: calendar
                )
                let content = UNMutableNotificationContent()
                if summary.isHolidayPaused {
                    content.title = "🌙 明日课程晚报：放假停课"
                    content.body = "明天已标记为放假停课，好好休息！待办截止 \(summary.dueTasks.filter { !$0.isCompleted }.count) 项。"
                } else if let firstCourse = summary.courses.first {
                    let formatter = DateFormatter()
                    formatter.dateFormat = "HH:mm"
                    let firstTimeStr = formatter.string(from: firstCourse.startTime)
                    let hasEarlyEight = firstCourse.startPeriod == 1
                    content.title = hasEarlyEight ? "⏰ 明日有早八！共 \(summary.courses.count) 节课" : "🌙 明日课程预告：共 \(summary.courses.count) 节课"
                    let loc = firstCourse.location.isEmpty ? "" : " @ \(firstCourse.location)"
                    content.body = "首节 \(firstTimeStr) \(firstCourse.course.name)\(loc)；另有日程 \(summary.events.count) 项、明日截止待办 \(summary.dueTasks.filter { !$0.isCompleted }.count) 项。"
                } else {
                    content.title = "🌙 明日无课预告"
                    content.body = "明天没有排课！共有普通日程 \(summary.events.count) 项，明日截止待办 \(summary.dueTasks.filter { !$0.isCompleted }.count) 项。"
                }
                content.sound = .default

                let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: briefTime)
                let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                let req = UNNotificationRequest(identifier: "cc.brief.\(dayOffset)", content: content, trigger: trigger)
                try? await center.add(req)
                scheduledCount += 1
            }
        }

        // 2. DDL 多节点倒计时提醒
        if preferences.enableDDLReminder {
            for task in tasks where !task.isCompleted {
                guard let dueDate = task.dueDate, scheduledCount < maxBudget else { continue }
                for offsetMin in task.reminderOffsetsMinutes {
                    guard scheduledCount < maxBudget else { break }
                    let fireDate = dueDate.addingTimeInterval(TimeInterval(-offsetMin * 60))
                    guard fireDate > now else { continue }

                    let content = UNMutableNotificationContent()
                    let timeDesc = offsetMin >= 1440 ? "\(offsetMin / 1440)天后" : (offsetMin >= 60 ? "\(offsetMin / 60)小时后" : "\(offsetMin)分钟后")
                    content.title = "📌 DDL 倒计时（\(timeDesc)截止）"
                    let stepInfo = task.subSteps.isEmpty ? "" : "（已完成 \(task.completedStepCount)/\(task.subSteps.count) 步）"
                    content.body = "\(task.title)\(stepInfo)"
                    content.sound = .default

                    let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
                    let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                    let req = UNNotificationRequest(identifier: "cc.ddl.\(task.id).\(offsetMin)", content: content, trigger: trigger)
                    try? await center.add(req)
                    scheduledCount += 1
                }
            }
        }

        // 3. 普通日程提前提醒
        for event in events {
            guard scheduledCount < maxBudget,
                  let mins = event.reminderMinutesBefore else { continue }
            let fireDate = event.startTime.addingTimeInterval(TimeInterval(-mins * 60))
            guard fireDate > now else { continue }

            let content = UNMutableNotificationContent()
            content.title = "🗓 日程提醒：\(event.title)"
            content.body = event.location.isEmpty ? "\(mins) 分钟后开始" : "📍 \(event.location) · \(mins) 分钟后开始"
            content.sound = .default

            let comps = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: fireDate)
            let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
            let req = UNNotificationRequest(identifier: "cc.event.\(event.id)", content: content, trigger: trigger)
            try? await center.add(req)
            scheduledCount += 1
        }
    }
}
