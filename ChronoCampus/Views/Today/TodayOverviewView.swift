import SwiftUI
import SwiftData

// MARK: - 板块一：「今日总览」视图
struct TodayOverviewView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppSettingsStore.self) private var settings
    @Environment(AppUICoordinator.self) private var coordinator

    @Query private var semesters: [Semester]
    @Query(sort: \CalendarEvent.startTime) private var allEvents: [CalendarEvent]
    @Query(sort: \TodoTask.createdAt, order: .reverse) private var allTasks: [TodoTask]
    @Query(sort: \ExamCountdown.examDate) private var allExams: [ExamCountdown]

    @State private var showAddEvent = false
    @State private var showAddTask = false
    @State private var selectedCourseForDetail: Course?

    private var currentSemester: Semester? {
        semesters.first(where: \.isCurrent) ?? semesters.first
    }

    private var todaySummary: DayScheduleSummary {
        ScheduleEngine.summarizeDay(
            date: Date(),
            semester: currentSemester,
            allEvents: allEvents,
            allTasks: allTasks,
            allExams: allExams
        )
    }

    private var upcomingExams: [ExamCountdown] {
        allExams.filter { $0.isPinned && $0.daysRemaining() >= 0 }
    }

    private var urgentPendingTasks: [TodoTask] {
        allTasks
            .filter { !$0.isCompleted }
            .sorted { a, b in
                switch (a.dueDate, b.dueDate) {
                case let (da?, db?):
                    if da != db { return da < db }
                case (_?, nil):
                    return true
                case (nil, _?):
                    return false
                case (nil, nil):
                    break
                }
                return a.priority.sortWeight > b.priority.sortWeight
            }
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                academicHeaderCard

                noticeDecoderBannerCard

                if !upcomingExams.isEmpty {
                    examCountdownStrip
                }

                todayMergedTimelineSection

                urgentTasksSection
            }
            .padding()
        }
        .background(Color(uiColor: .systemGroupedBackground))
        .navigationTitle("今日总览")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    coordinator.openImportHub()
                } label: {
                    Label("导课", systemImage: "square.and.arrow.down")
                }

                Button {
                    coordinator.toggleAICompanion()
                } label: {
                    Image(systemName: "sparkles")
                }

                Menu {
                    Button {
                        showAddEvent = true
                    } label: {
                        Label("新建普通日程", systemImage: "calendar.badge.plus")
                    }
                    Button {
                        showAddTask = true
                    } label: {
                        Label("新建待办 / DDL", systemImage: "checklist")
                    }
                    Button {
                        coordinator.openNoticeDecoder()
                    } label: {
                        Label("一键读懂垃圾话通知", systemImage: "doc.text.magnifyingglass")
                    }
                } label: {
                    Image(systemName: "plus.circle.fill")
                }
            }
        }
        .sheet(isPresented: $showAddEvent) {
            AddEditEventSheet(existingEvent: nil)
        }
        .sheet(isPresented: $showAddTask) {
            AddEditTodoSheet(existingTask: nil)
        }
        .sheet(item: $selectedCourseForDetail) { course in
            CourseDetailSheet(course: course, currentWeek: todaySummary.academicWeek ?? 1)
        }
    }

    // MARK: - 顶部学期周次概览卡片
    private var academicHeaderCard: some View {
        let now = Date()
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "M月d日 EEEE"

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(df.string(from: now))
                        .font(.title2.bold())
                    if let sem = currentSemester, let week = todaySummary.academicWeek {
                        Text("\(sem.name) · 第 \(week) 周")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    } else {
                        Text("尚未导入课表，点击右上角即可直连教务导入")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let ov = todaySummary.dayOverride {
                    Text(ov.kind == .holiday ? "休 · \(ov.title.isEmpty ? "放假停课" : ov.title)" : "补 · \(ov.title.isEmpty ? "调休上课" : ov.title)")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 10)
                        .padding(.vertical, 5)
                        .background(ov.kind == .holiday ? Color.green.opacity(0.16) : Color.orange.opacity(0.18), in: Capsule())
                        .foregroundStyle(ov.kind == .holiday ? .green : .orange)
                }
            }

            HStack(spacing: 16) {
                statPill(icon: "book.closed.fill", color: .blue, label: "今日课程", value: "\(todaySummary.courses.count) 节")
                statPill(icon: "calendar", color: .teal, label: "今日日程", value: "\(todaySummary.events.count) 项")
                statPill(icon: "flag.fill", color: .orange, label: "待完成 DDL", value: "\(urgentPendingTasks.count) 项")
            }
        }
        .padding(16)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
    }

    private func statPill(icon: String, color: Color, label: String, value: String) -> some View {
        HStack(spacing: 6) {
            Image(systemName: icon)
                .font(.caption)
                .foregroundStyle(color)
            VStack(alignment: .leading, spacing: 1) {
                Text(label)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Text(value)
                    .font(.subheadline.weight(.semibold))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - 「一键读懂垃圾话通知」快捷入口卡片
    private var noticeDecoderBannerCard: some View {
        Button {
            coordinator.openNoticeDecoder()
        } label: {
            HStack(spacing: 14) {
                Image(systemName: "doc.text.magnifyingglass")
                    .font(.title2.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(width: 46, height: 46)
                    .background(
                        LinearGradient(colors: [Color.accentColor, Color.indigo], startPoint: .topLeading, endPoint: .bottomTrailing),
                        in: RoundedRectangle(cornerRadius: 13, style: .continuous)
                    )

                VStack(alignment: .leading, spacing: 3) {
                    Text("一键读懂学校“垃圾话”通知")
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text("支持粘贴群通知或导入 PDF / Word / Excel 表格，结合你的专业年级翻译人话并自动拆解待办步骤")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .multilineTextAlignment(.leading)
                }

                Spacer(minLength: 4)
                Image(systemName: "chevron.right")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(14)
            .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - 考试倒数日横滑条
    private var examCountdownStrip: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("近期考试 / 倒数日", systemImage: "hourglass")
                    .font(.headline)
                Spacer()
                Button("全部") {
                    coordinator.selectedTab = .tasks
                }
                .font(.subheadline)
            }

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(upcomingExams.prefix(8)) { exam in
                        let days = exam.daysRemaining()
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text(exam.title)
                                    .font(.subheadline.bold())
                                    .lineLimit(1)
                                Spacer(minLength: 8)
                                Text(days == 0 ? "就是今天" : "剩 \(days) 天")
                                    .font(.caption.bold())
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(days <= 3 ? Color.red.opacity(0.15) : Color.accentColor.opacity(0.15), in: Capsule())
                                    .foregroundStyle(days <= 3 ? .red : Color.accentColor)
                            }
                            let df = Self.shortDateTimeFormatter
                            Text(df.string(from: exam.examDate))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if !exam.location.isEmpty || !exam.seatNumber.isEmpty {
                                Text("📍 \(exam.location) \(exam.seatNumber.isEmpty ? "" : "· 座位 \(exam.seatNumber)")")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .padding(12)
                        .frame(width: 220, alignment: .leading)
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                }
            }
        }
    }

    // MARK: - 今日课程 + 普通日程融合时间线
    private var todayMergedTimelineSection: some View {
        struct TimelineRow: Identifiable {
            let id: String
            let startTime: Date
            let endTime: Date
            let title: String
            let subtitle: String
            let location: String
            let badge: String
            let colorHex: String
            let isOngoing: Bool
            let course: Course?
        }

        let now = Date()
        var rows: [TimelineRow] = []

        for c in todaySummary.courses {
            let ongoing = now >= c.startTime && now <= c.endTime
            rows.append(TimelineRow(
                id: "c-\(c.id)",
                startTime: c.startTime,
                endTime: c.endTime,
                title: c.course.name,
                subtitle: "第\(c.startPeriod)-\(c.endPeriod)节" + (c.course.teacher.isEmpty ? "" : " · \(c.course.teacher)"),
                location: c.location,
                badge: ongoing ? "正在上课" : (c.badgeText ?? "课程"),
                colorHex: c.course.colorHex,
                isOngoing: ongoing,
                course: c.course
            ))
        }

        for ev in todaySummary.events {
            let ongoing = !ev.isAllDay && now >= ev.startTime && now <= ev.endTime
            rows.append(TimelineRow(
                id: "e-\(ev.id)",
                startTime: ev.startTime,
                endTime: ev.endTime,
                title: ev.title,
                subtitle: ev.isAllDay ? "全天日程" : ev.notes,
                location: ev.location,
                badge: ongoing ? "进行中" : "日程",
                colorHex: ev.colorHex,
                isOngoing: ongoing,
                course: nil
            ))
        }

        rows.sort { $0.startTime < $1.startTime }
        let hm = Self.hmFormatter

        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("今日时间线", systemImage: "clock.fill")
                    .font(.headline)
                Spacer()
                if currentSemester?.courses.isEmpty == true {
                    Button("去导课") {
                        coordinator.openImportHub()
                    }
                    .font(.subheadline)
                }
            }

            if todaySummary.isHolidayPaused {
                ContentUnavailableView(
                    "今日放假停课",
                    systemImage: "sun.haze.fill",
                    description: Text(todaySummary.dayOverride?.title ?? "享受假期时光吧～")
                )
                .frame(maxWidth: .infinity)
                .padding(.vertical, 16)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
            } else if rows.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "cup.and.saucer.fill")
                        .font(.title2)
                        .foregroundStyle(.secondary)
                    Text("今天没有排课与日程安排")
                        .font(.subheadline.weight(.medium))
                    Text("可以让 AI 助手帮你规划复习，或点击右上角 + 添加日程")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 24)
                .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16))
            } else {
                VStack(spacing: 10) {
                    ForEach(rows) { row in
                        Button {
                            if let course = row.course {
                                selectedCourseForDetail = course
                            }
                        } label: {
                            HStack(spacing: 12) {
                                VStack(alignment: .trailing, spacing: 2) {
                                    Text(hm.string(from: row.startTime))
                                        .font(.subheadline.monospacedDigit().bold())
                                    Text(hm.string(from: row.endTime))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                .frame(width: 48)

                                RoundedRectangle(cornerRadius: 3)
                                    .fill(Color(hex: row.colorHex))
                                    .frame(width: 5, height: 44)

                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(row.title)
                                            .font(.subheadline.bold())
                                            .foregroundStyle(.primary)
                                            .lineLimit(1)
                                        Text(row.badge)
                                            .font(.caption2.weight(.semibold))
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(
                                                row.isOngoing ? Color.green.opacity(0.2) : Color(hex: row.colorHex).opacity(0.15),
                                                in: Capsule()
                                            )
                                            .foregroundStyle(row.isOngoing ? .green : Color(hex: row.colorHex))
                                    }
                                    HStack(spacing: 8) {
                                        if !row.location.isEmpty {
                                            Text("📍 \(row.location)")
                                        }
                                        if !row.subtitle.isEmpty {
                                            Text(row.subtitle)
                                        }
                                    }
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                }
                                Spacer()
                            }
                            .padding(12)
                            .background(
                                Color(uiColor: .secondarySystemGroupedBackground),
                                in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .strokeBorder(row.isOngoing ? Color.green.opacity(0.6) : .clear, lineWidth: 1.5)
                            )
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    // MARK: - 近期紧急待办 DDL
    private var urgentTasksSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Label("待办与作业 DDL", systemImage: "checklist")
                    .font(.headline)
                Spacer()
                Button("管理全部") {
                    coordinator.selectedTab = .tasks
                }
                .font(.subheadline)
            }

            if urgentPendingTasks.isEmpty {
                Text("暂无待办任务，收到群通知时试试上方的「一键读懂通知」自动拆解待办吧！")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(14)
                    .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
            } else {
                VStack(spacing: 8) {
                    ForEach(urgentPendingTasks.prefix(5)) { task in
                        HStack(spacing: 12) {
                            Button {
                                withAnimation {
                                    task.isCompleted.toggle()
                                    task.completedAt = task.isCompleted ? Date() : nil
                                    try? modelContext.save()
                                }
                            } label: {
                                Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                                    .font(.title3)
                                    .foregroundStyle(task.priority == .high ? .red : Color.accentColor)
                            }
                            .buttonStyle(.plain)

                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(task.title)
                                        .font(.subheadline.weight(.medium))
                                        .lineLimit(1)
                                    if let course = task.linkedCourse {
                                        Text(course.name)
                                            .font(.caption2)
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 1)
                                            .background(Color(hex: course.colorHex).opacity(0.15), in: Capsule())
                                            .foregroundStyle(Color(hex: course.colorHex))
                                    }
                                }
                                HStack(spacing: 10) {
                                    if let due = task.dueDate {
                                        Text("截止：\(Self.shortDateTimeFormatter.string(from: due))")
                                            .foregroundStyle(due < Date() ? .red : .secondary)
                                    }
                                    if !task.subSteps.isEmpty {
                                        Text("步骤 \(task.completedStepCount)/\(task.subSteps.count)")
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .font(.caption)
                            }
                            Spacer()
                        }
                        .padding(12)
                        .background(Color(uiColor: .secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                    }
                }
            }
        }
    }

    private static let hmFormatter: DateFormatter = {
        let df = DateFormatter()
        df.dateFormat = "HH:mm"
        return df
    }()

    private static let shortDateTimeFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "M月d日 HH:mm"
        return df
    }()
}
