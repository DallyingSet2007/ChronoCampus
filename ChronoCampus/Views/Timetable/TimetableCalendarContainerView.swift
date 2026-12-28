import SwiftUI
import SwiftData
import UIKit

// MARK: - 板块二：「课表 / 日历」三视图切换容器（节次网格周课表 / 融合时间轴 / 月视图）
public enum CalendarDisplayMode: String, CaseIterable, Identifiable {
    case weekGrid = "weekGrid"
    case timeline = "timeline"
    case month = "month"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .weekGrid: return "课表网格"
        case .timeline: return "时间轴"
        case .month: return "月历"
        }
    }
}

struct TimetableCalendarContainerView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppSettingsStore.self) private var settings
    @Environment(AppUICoordinator.self) private var coordinator

    @Query private var semesters: [Semester]
    @Query(sort: \CalendarEvent.startTime) private var allEvents: [CalendarEvent]
    @Query private var allTasks: [TodoTask]
    @Query private var allExams: [ExamCountdown]

    @State private var displayMode: CalendarDisplayMode = .weekGrid
    @State private var displayedWeek: Int = 1
    @State private var selectedDate: Date = Date()
    @State private var hasInitializedWeek = false

    @State private var showAddCourse = false
    @State private var showAddEvent = false
    @State private var showHolidayOverrideSheet = false
    @State private var selectedCourseDetail: Course?
    @State private var stackedGroupSelection: WeekGridSlotGroup?
    @State private var editingEvent: CalendarEvent?

    private var currentSemester: Semester? {
        semesters.first(where: \.isCurrent) ?? semesters.first
    }

    private var naturalCurrentWeek: Int {
        guard let sem = currentSemester else { return 1 }
        return min(max(ScheduleEngine.academicWeek(for: Date(), in: sem), 1), sem.totalWeeks)
    }

    var body: some View {
        VStack(spacing: 0) {
            modeAndWeekHeader

            Divider()

            Group {
                switch displayMode {
                case .weekGrid:
                    weekGridSection
                case .timeline:
                    mergedTimelineSection
                case .month:
                    monthCalendarSection
                }
            }
        }
        .navigationTitle(currentSemester?.name ?? "课表与日历")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button {
                    coordinator.openImportHub()
                } label: {
                    Image(systemName: "square.and.arrow.down")
                }

                Button {
                    coordinator.toggleAICompanion()
                } label: {
                    Image(systemName: "sparkles")
                }

                Menu {
                    Button {
                        showAddCourse = true
                    } label: {
                        Label("手动添加课程", systemImage: "book.fill")
                    }
                    Button {
                        showAddEvent = true
                    } label: {
                        Label("新建普通日程", systemImage: "calendar.badge.plus")
                    }
                    Button {
                        showHolidayOverrideSheet = true
                    } label: {
                        Label("节假日放假 / 整日调休补课", systemImage: "arrow.triangle.swap")
                    }
                    Divider()
                    Button {
                        coordinator.openImportHub()
                    } label: {
                        Label("安财教务 / 文件 / AI 导课", systemImage: "graduationcap.fill")
                    }
                } label: {
                    Image(systemName: "plus.circle.fill")
                }
            }
        }
        .onAppear {
            if !hasInitializedWeek {
                displayedWeek = naturalCurrentWeek
                hasInitializedWeek = true
            }
        }
        .sheet(isPresented: $showAddCourse) {
            AddEditCourseSheet(existingCourse: nil, semester: currentSemester)
        }
        .sheet(isPresented: $showAddEvent) {
            AddEditEventSheet(existingEvent: nil, defaultDate: selectedDate)
        }
        .sheet(item: $editingEvent) { ev in
            AddEditEventSheet(existingEvent: ev)
        }
        .sheet(isPresented: $showHolidayOverrideSheet) {
            if let sem = currentSemester {
                HolidayMakeupOverrideSheet(semester: sem, initialDate: selectedDate)
            }
        }
        .sheet(item: $selectedCourseDetail) { course in
            CourseDetailSheet(course: course, currentWeek: displayedWeek)
        }
        .sheet(item: $stackedGroupSelection) { group in
            StackedCoursesSheet(group: group, currentWeek: displayedWeek) { pickedCourse in
                stackedGroupSelection = nil
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                    selectedCourseDetail = pickedCourse
                }
            }
        }
    }

    // MARK: - 顶部视图模式与周次切换栏
    private var modeAndWeekHeader: some View {
        VStack(spacing: 10) {
            Picker("展示模式", selection: $displayMode) {
                ForEach(CalendarDisplayMode.allCases) { m in
                    Text(m.title).tag(m)
                }
            }
            .pickerStyle(.segmented)

            if displayMode == .weekGrid, let sem = currentSemester {
                HStack {
                    Button {
                        if displayedWeek > 1 { displayedWeek -= 1 }
                    } label: {
                        Image(systemName: "chevron.left.circle.fill")
                            .font(.title3)
                    }
                    .disabled(displayedWeek <= 1)

                    Spacer()

                    Menu {
                        ForEach(1...sem.totalWeeks, id: \.self) { w in
                            Button {
                                displayedWeek = w
                            } label: {
                                Text(w == naturalCurrentWeek ? "第 \(w) 周（本周）" : "第 \(w) 周")
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text("第 \(displayedWeek) 周")
                                .font(.headline)
                            if displayedWeek == naturalCurrentWeek {
                                Text("本周")
                                    .font(.caption2.bold())
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.15), in: Capsule())
                            }
                            Image(systemName: "chevron.down")
                                .font(.caption)
                        }
                    }

                    if displayedWeek != naturalCurrentWeek {
                        Button("回本周") {
                            withAnimation { displayedWeek = naturalCurrentWeek }
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        .controlSize(.mini)
                    }

                    Spacer()

                    Button {
                        if displayedWeek < sem.totalWeeks { displayedWeek += 1 }
                    } label: {
                        Image(systemName: "chevron.right.circle.fill")
                            .font(.title3)
                    }
                    .disabled(displayedWeek >= sem.totalWeeks)
                }
            }
        }
        .padding(.horizontal)
        .padding(.vertical, 10)
        .background(.bar)
    }

    // MARK: - 1. 节次网格周课表（支持自定义壁纸毛玻璃、叠课角标、非本周虚化、调休角标）
    @ViewBuilder
    private var weekGridSection: some View {
        if let sem = currentSemester {
            let showWeekend = settings.appearance.showWeekend
            let colCount = showWeekend ? 7 : 5
            let weekDates = Array(ScheduleEngine.datesForWeek(displayedWeek, in: sem).prefix(colCount))
            let slots = sem.periodSlots
            let groups = ScheduleEngine.buildWeekGridGroups(
                week: displayedWeek,
                in: sem,
                nonCurrentMode: settings.appearance.nonCurrentWeekMode,
                showWeekend: showWeekend
            )
            let rowHeight: CGFloat = 62
            let leftAxisWidth: CGFloat = 46

            ZStack {
                // 可选自定义壁纸背景 + 毛玻璃模糊
                if let wpURL = settings.wallpaperFileURL,
                   let uiImage = UIImage(contentsOfFile: wpURL.path) {
                    GeometryReader { geo in
                        Image(uiImage: uiImage)
                            .resizable()
                            .scaledToFill()
                            .frame(width: geo.size.width, height: geo.size.height)
                            .clipped()
                            .blur(radius: settings.appearance.wallpaperBlur)
                            .overlay(Color(uiColor: .systemBackground).opacity(0.28))
                    }
                } else {
                    Color(uiColor: .systemGroupedBackground)
                }

                GeometryReader { geo in
                    let dayWidth = max(44, (geo.size.width - leftAxisWidth) / CGFloat(colCount))

                    VStack(spacing: 0) {
                        // 星期与日期表头（含放假“休”/调休“补”角标与当天普通日程小圆点）
                        HStack(spacing: 0) {
                            Text("\(Calendar.mondayFirst.component(.month, from: weekDates.first ?? Date()))月")
                                .font(.caption.bold())
                                .foregroundStyle(.secondary)
                                .frame(width: leftAxisWidth, height: 46)

                            ForEach(Array(weekDates.enumerated()), id: \.offset) { idx, date in
                                let isToday = Calendar.mondayFirst.isDateInToday(date)
                                let dayOv = sem.dayOverrides.first { Calendar.mondayFirst.isDate($0.targetDate, inSameDayAs: date) }
                                let hasEvents = !ScheduleEngine.eventsOccurring(on: date, from: allEvents).isEmpty

                                VStack(spacing: 2) {
                                    HStack(spacing: 2) {
                                        Text(CourseMeeting.weekdayName(idx + 1).replacingOccurrences(of: "周", with: ""))
                                            .font(.caption.bold())
                                        if let dayOv {
                                            Text(dayOv.kind == .holiday ? "休" : "补")
                                                .font(.system(size: 9, weight: .bold))
                                                .foregroundStyle(.white)
                                                .padding(.horizontal, 3)
                                                .background(dayOv.kind == .holiday ? Color.green : Color.orange, in: RoundedRectangle(cornerRadius: 3))
                                        }
                                    }
                                    HStack(spacing: 3) {
                                        Text("\(Calendar.mondayFirst.component(.day, from: date))")
                                            .font(.caption2)
                                        if hasEvents {
                                            Circle()
                                                .fill(Color.accentColor)
                                                .frame(width: 4, height: 4)
                                        }
                                    }
                                }
                                .frame(width: dayWidth, height: 46)
                                .background(
                                    isToday ? Color.accentColor.opacity(0.16) : Color.clear,
                                    in: RoundedRectangle(cornerRadius: 8)
                                )
                                .onTapGesture {
                                    selectedDate = date
                                    displayMode = .timeline
                                }
                            }
                        }
                        .background(.ultraThinMaterial)

                        // 节次纵轴与课程网格区
                        ScrollView(.vertical, showsIndicators: false) {
                            ZStack(alignment: .topLeading) {
                                // 背景水平参考线与左侧节次时间轴
                                VStack(spacing: 0) {
                                    ForEach(slots) { slot in
                                        HStack(spacing: 0) {
                                            VStack(spacing: 1) {
                                                Text("\(slot.number)")
                                                    .font(.caption.bold())
                                                Text(slot.startTimeText)
                                                    .font(.system(size: 9).monospacedDigit())
                                                    .foregroundStyle(.secondary)
                                                Text(slot.endTimeText)
                                                    .font(.system(size: 9).monospacedDigit())
                                                    .foregroundStyle(.tertiary)
                                            }
                                            .frame(width: leftAxisWidth, height: rowHeight)
                                            .background(.ultraThinMaterial.opacity(0.6))

                                            Rectangle()
                                                .fill(Color.primary.opacity(0.05))
                                                .frame(height: 0.5)
                                                .frame(maxHeight: .infinity, alignment: .bottom)
                                        }
                                        .frame(height: rowHeight)
                                    }
                                }

                                // 课程色块卡片层
                                ForEach(groups) { group in
                                    let inst = group.primary
                                    let span = max(1, group.endPeriod - group.startPeriod + 1)
                                    let xOffset = leftAxisWidth + CGFloat(group.weekday - 1) * dayWidth + 2
                                    let yOffset = CGFloat(group.startPeriod - 1) * rowHeight + 2
                                    let cardW = max(36, dayWidth - 4)
                                    let cardH = max(44, CGFloat(span) * rowHeight - 4)
                                    let baseColor = Color(hex: inst.course.colorHex)

                                    Button {
                                        if group.hasStackedCourses {
                                            stackedGroupSelection = group
                                        } else {
                                            selectedCourseDetail = inst.course
                                        }
                                    } label: {
                                        VStack(alignment: .leading, spacing: 3) {
                                            if let badge = inst.badgeText {
                                                Text(badge)
                                                    .font(.system(size: 9, weight: .bold))
                                                    .padding(.horizontal, 4)
                                                    .padding(.vertical, 1)
                                                    .background(.white.opacity(0.25), in: Capsule())
                                            }
                                            Text(inst.course.name)
                                                .font(.system(size: 11, weight: .bold))
                                                .lineLimit(span >= 2 ? 3 : 2)
                                                .multilineTextAlignment(.leading)

                                            if !inst.location.isEmpty {
                                                Text("@\(inst.location)")
                                                    .font(.system(size: 10, weight: .medium))
                                                    .opacity(0.92)
                                                    .lineLimit(2)
                                                    .multilineTextAlignment(.leading)
                                            }

                                            Spacer(minLength: 0)

                                            if group.hasStackedCourses {
                                                Text("叠课 \(group.allStacked.count)")
                                                    .font(.system(size: 9, weight: .bold))
                                                    .padding(.horizontal, 4)
                                                    .padding(.vertical, 1)
                                                    .background(.black.opacity(0.25), in: Capsule())
                                            }
                                        }
                                        .foregroundStyle(inst.isActiveInWeek ? .white : .secondary)
                                        .padding(5)
                                        .frame(width: cardW, height: cardH, alignment: .topLeading)
                                        .background(
                                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                .fill(
                                                    inst.isActiveInWeek
                                                    ? baseColor.opacity(settings.appearance.cardOpacity)
                                                    : Color(uiColor: .tertiarySystemFill).opacity(0.75)
                                                )
                                        )
                                        .overlay(
                                            RoundedRectangle(cornerRadius: 9, style: .continuous)
                                                .strokeBorder(
                                                    inst.isActiveInWeek ? .white.opacity(0.2) : Color.secondary.opacity(0.3),
                                                    style: StrokeStyle(lineWidth: 1, dash: inst.isActiveInWeek ? [] : [3, 2])
                                                )
                                        )
                                    }
                                    .buttonStyle(.plain)
                                    .offset(x: xOffset, y: yOffset)
                                }
                            }
                            .frame(height: CGFloat(slots.count) * rowHeight + 24)
                        }
                    }
                }
            }
        } else {
            ContentUnavailableView("尚未创建学期", systemImage: "calendar.badge.exclamationmark")
        }
    }

    // MARK: - 2. 融合时间轴视图（按小时把课程、普通日程、到期 DDL 与空闲段完整呈现）
    private var mergedTimelineSection: some View {
        let cal = Calendar.mondayFirst
        let weekStart = cal.mondayOfWeek(for: selectedDate)
        let weekDays = (0..<7).compactMap { cal.date(byAdding: .day, value: $0, to: weekStart) }
        let summary = ScheduleEngine.summarizeDay(
            date: selectedDate,
            semester: currentSemester,
            allEvents: allEvents,
            allTasks: allTasks,
            allExams: allExams
        )
        let freeSlots = ScheduleEngine.findFreeTimeSlots(on: selectedDate, semester: currentSemester, allEvents: allEvents)
        let hm = DateFormatter()
        hm.dateFormat = "HH:mm"

        return VStack(spacing: 0) {
            // 顶部 7 日横条选择
            HStack(spacing: 6) {
                Button {
                    selectedDate = cal.date(byAdding: .day, value: -7, to: selectedDate) ?? selectedDate
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.caption.bold())
                }

                ForEach(Array(weekDays.enumerated()), id: \.offset) { idx, d in
                    let isSelected = cal.isDate(d, inSameDayAs: selectedDate)
                    let isToday = cal.isDateInToday(d)
                    Button {
                        selectedDate = d
                    } label: {
                        VStack(spacing: 4) {
                            Text(CourseMeeting.weekdayName(idx + 1).replacingOccurrences(of: "周", with: ""))
                                .font(.caption2)
                            Text("\(cal.component(.day, from: d))")
                                .font(.subheadline.bold())
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                        .background(
                            isSelected ? Color.accentColor : (isToday ? Color.accentColor.opacity(0.14) : Color.clear),
                            in: RoundedRectangle(cornerRadius: 10)
                        )
                        .foregroundStyle(isSelected ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }

                Button {
                    selectedDate = cal.date(byAdding: .day, value: 7, to: selectedDate) ?? selectedDate
                } label: {
                    Image(systemName: "chevron.right")
                        .font(.caption.bold())
                }
            }
            .padding(.horizontal)
            .padding(.vertical, 8)
            .background(Color(uiColor: .secondarySystemGroupedBackground))

            List {
                if let ov = summary.dayOverride {
                    Section {
                        Label(
                            ov.kind == .holiday ? "当日放假停课：\(ov.title)" : "当日整日调休补课：\(ov.title)",
                            systemImage: ov.kind == .holiday ? "sun.max.fill" : "arrow.triangle.swap"
                        )
                        .foregroundStyle(ov.kind == .holiday ? .green : .orange)
                    }
                }

                Section("课程与普通日程时间轴") {
                    if summary.courses.isEmpty && summary.events.isEmpty {
                        Text("当日暂无排课与日程")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(summary.courses) { c in
                        Button {
                            selectedCourseDetail = c.course
                        } label: {
                            HStack {
                                Text("\(hm.string(from: c.startTime))-\(hm.string(from: c.endTime))")
                                    .font(.caption.monospacedDigit())
                                    .frame(width: 84, alignment: .leading)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("【课】\(c.course.name)")
                                        .font(.subheadline.bold())
                                    Text("第\(c.startPeriod)-\(c.endPeriod)节 · \(c.location)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                        .tint(.primary)
                    }

                    ForEach(summary.events) { ev in
                        Button {
                            editingEvent = ev
                        } label: {
                            HStack {
                                Text(ev.isAllDay ? "全天" : "\(hm.string(from: ev.startTime))-\(hm.string(from: ev.endTime))")
                                    .font(.caption.monospacedDigit())
                                    .frame(width: 84, alignment: .leading)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(ev.title)
                                        .font(.subheadline.weight(.medium))
                                    if !ev.location.isEmpty {
                                        Text("📍 \(ev.location)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                            }
                        }
                        .tint(.primary)
                        .swipeActions {
                            Button("删除", role: .destructive) {
                                modelContext.delete(ev)
                                try? modelContext.save()
                            }
                        }
                    }
                }

                if !summary.dueTasks.isEmpty || !summary.exams.isEmpty {
                    Section("当日考试与截止 DDL") {
                        ForEach(summary.exams) { ex in
                            Label("【考试】\(ex.title) · \(ex.location) \(ex.seatNumber)", systemImage: "pencil.and.list.clipboard")
                                .foregroundStyle(.red)
                        }
                        ForEach(summary.dueTasks) { t in
                            Label("【DDL】\(t.title)", systemImage: t.isCompleted ? "checkmark.circle.fill" : "exclamationmark.circle")
                        }
                    }
                }

                Section("可用空闲时间块（>= 30 分钟）") {
                    ForEach(Array(freeSlots.enumerated()), id: \.offset) { _, slot in
                        HStack {
                            Image(systemName: "sparkles")
                                .foregroundStyle(.teal)
                            Text("\(hm.string(from: slot.start)) - \(hm.string(from: slot.end))")
                                .font(.subheadline.monospacedDigit())
                            Spacer()
                            let mins = Int(slot.end.timeIntervalSince(slot.start) / 60)
                            Text("空闲 \(mins / 60)h \(mins % 60)m")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    // MARK: - 3. 月视图（周一为首列，圆点标注课程/日程/考试/调休）
    private var monthCalendarSection: some View {
        let cal = Calendar.mondayFirst
        let comps = cal.dateComponents([.year, .month], from: selectedDate)
        let firstOfMonth = cal.date(from: comps) ?? selectedDate
        let daysInMonth = cal.range(of: .day, in: .month, for: firstOfMonth)?.count ?? 30
        let leadingBlanks = cal.isoWeekday(for: firstOfMonth) - 1
        let summary = ScheduleEngine.summarizeDay(
            date: selectedDate,
            semester: currentSemester,
            allEvents: allEvents,
            allTasks: allTasks,
            allExams: allExams
        )

        return VStack(spacing: 0) {
            HStack {
                Button {
                    selectedDate = cal.date(byAdding: .month, value: -1, to: selectedDate) ?? selectedDate
                } label: { Image(systemName: "chevron.left") }
                Spacer()
                Text("\(comps.year ?? 2026)年 \(comps.month ?? 1)月")
                    .font(.headline)
                Spacer()
                Button {
                    selectedDate = cal.date(byAdding: .month, value: 1, to: selectedDate) ?? selectedDate
                } label: { Image(systemName: "chevron.right") }
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 10)

            let columns = Array(repeating: GridItem(.flexible(), spacing: 4), count: 7)
            LazyVGrid(columns: columns, spacing: 8) {
                ForEach(["一", "二", "三", "四", "五", "六", "日"], id: \.self) { w in
                    Text(w)
                        .font(.caption.bold())
                        .foregroundStyle(.secondary)
                }

                ForEach(0..<leadingBlanks, id: \.self) { _ in
                    Color.clear.frame(height: 44)
                }

                ForEach(1...daysInMonth, id: \.self) { day in
                    let cellDate = cal.date(byAdding: .day, value: day - 1, to: firstOfMonth) ?? firstOfMonth
                    let isSelected = cal.isDate(cellDate, inSameDayAs: selectedDate)
                    let isToday = cal.isDateInToday(cellDate)
                    let daySum = ScheduleEngine.summarizeDay(
                        date: cellDate,
                        semester: currentSemester,
                        allEvents: allEvents,
                        allTasks: allTasks,
                        allExams: allExams
                    )

                    Button {
                        selectedDate = cellDate
                    } label: {
                        VStack(spacing: 3) {
                            Text("\(day)")
                                .font(.subheadline.weight(isToday || isSelected ? .bold : .regular))
                            HStack(spacing: 2) {
                                if !daySum.courses.isEmpty {
                                    Circle().fill(Color.blue).frame(width: 4, height: 4)
                                }
                                if !daySum.events.isEmpty {
                                    Circle().fill(Color.teal).frame(width: 4, height: 4)
                                }
                                if !daySum.dueTasks.isEmpty || !daySum.exams.isEmpty {
                                    Circle().fill(Color.red).frame(width: 4, height: 4)
                                }
                            }
                            .frame(height: 5)
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(
                            isSelected ? Color.accentColor : (isToday ? Color.accentColor.opacity(0.15) : Color.clear),
                            in: RoundedRectangle(cornerRadius: 10)
                        )
                        .foregroundStyle(isSelected ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal)

            Divider().padding(.top, 8)

            List {
                Section("选中日期安排（共 \(summary.courses.count) 节课 · \(summary.events.count) 项日程）") {
                    if summary.courses.isEmpty && summary.events.isEmpty && summary.dueTasks.isEmpty && summary.exams.isEmpty {
                        Text("当天暂无课程、日程或截止事项")
                            .foregroundStyle(.secondary)
                    }
                    ForEach(summary.courses) { c in
                        Text("📘 第\(c.startPeriod)-\(c.endPeriod)节 \(c.course.name) \(c.location.isEmpty ? "" : "@\(c.location)")")
                            .font(.subheadline)
                    }
                    ForEach(summary.events) { ev in
                        Text("🗓 \(ev.title) \(ev.location.isEmpty ? "" : "@\(ev.location)")")
                            .font(.subheadline)
                    }
                    ForEach(summary.exams) { ex in
                        Text("🎯 【考试】\(ex.title) \(ex.location) \(ex.seatNumber)")
                            .font(.subheadline)
                            .foregroundStyle(.red)
                    }
                    ForEach(summary.dueTasks) { t in
                        Text("📌 【DDL】\(t.title)")
                            .font(.subheadline)
                    }
                }
            }
        }
    }
}
