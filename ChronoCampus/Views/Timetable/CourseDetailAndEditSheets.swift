import SwiftUI
import SwiftData

// MARK: - 叠课选择查看弹窗
struct StackedCoursesSheet: View {
    let group: WeekGridSlotGroup
    let currentWeek: Int
    let onSelectCourse: (Course) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section("第 \(currentWeek) 周 · \(CourseMeeting.weekdayName(group.weekday)) 第 \(group.startPeriod)-\(group.endPeriod) 节（共 \(group.allStacked.count) 门叠课）") {
                    ForEach(group.allStacked) { inst in
                        Button {
                            onSelectCourse(inst.course)
                        } label: {
                            HStack {
                                Circle()
                                    .fill(Color(hex: inst.course.colorHex))
                                    .frame(width: 10, height: 10)
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack {
                                        Text(inst.course.name)
                                            .font(.headline)
                                        Text(inst.isActiveInWeek ? "本周上课" : "非本周")
                                            .font(.caption2.bold())
                                            .padding(.horizontal, 6)
                                            .padding(.vertical, 2)
                                            .background(inst.isActiveInWeek ? Color.green.opacity(0.18) : Color.secondary.opacity(0.15), in: Capsule())
                                            .foregroundStyle(inst.isActiveInWeek ? .green : .secondary)
                                    }
                                    Text("\(inst.location) · \(inst.meeting?.weeksSummary ?? "")")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }
                        }
                        .tint(.primary)
                    }
                }
            }
            .navigationTitle("叠课查看")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("关闭") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium])
    }
}

// MARK: - 课程聚合详情页（关联作业 DDL + 关联考试 + 单次临时调课/停课）
struct CourseDetailSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @Bindable var course: Course
    let currentWeek: Int

    @State private var showEditCourse = false
    @State private var showAddLinkedTask = false
    @State private var showAddLinkedExam = false
    @State private var meetingForOverride: CourseMeeting?

    var body: some View {
        NavigationStack {
            List {
                Section("课程基本信息") {
                    LabeledContent("课程名称", value: course.name)
                    if !course.teacher.isEmpty {
                        LabeledContent("任课教师", value: course.teacher)
                    }
                    LabeledContent("学分", value: String(format: "%.1f", course.credit))
                    if !course.notes.isEmpty {
                        LabeledContent("备注", value: course.notes)
                    }
                }

                Section("排课时段（点击可对第 \(currentWeek) 周做单次临时调课/停课）") {
                    ForEach(course.meetings) { m in
                        VStack(alignment: .leading, spacing: 6) {
                            HStack {
                                Text("\(CourseMeeting.weekdayName(m.weekday)) 第 \(m.startPeriod)-\(m.endPeriod) 节")
                                    .font(.subheadline.bold())
                                Spacer()
                                Button("本周调课/停课") {
                                    meetingForOverride = m
                                }
                                .font(.caption.weight(.semibold))
                                .buttonStyle(.bordered)
                                .controlSize(.small)
                            }
                            Text("📍 \(m.location.isEmpty ? "未填教室" : m.location) · \(m.weeksSummary)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                if !course.overrides.isEmpty {
                    Section("已生效的单次调课 / 停课记录") {
                        ForEach(course.overrides) { ov in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("原第 \(ov.originalWeek) 周 · \(ov.kind.displayName)")
                                        .font(.subheadline.weight(.medium))
                                    if ov.kind == .rescheduled {
                                        let loc = ov.newLocation ?? "原教室"
                                        Text("新节次：第\(ov.newStartPeriod ?? 1)-\(ov.newEndPeriod ?? 2)节 @ \(loc)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Button("撤销", role: .destructive) {
                                    modelContext.delete(ov)
                                    try? modelContext.save()
                                }
                                .font(.caption)
                            }
                        }
                    }
                }

                Section {
                    if course.tasks.isEmpty {
                        Text("暂无关联到本课程的作业或 DDL")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(course.tasks) { task in
                            HStack {
                                Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(task.isCompleted ? .green : .orange)
                                    .onTapGesture {
                                        task.isCompleted.toggle()
                                        try? modelContext.save()
                                    }
                                Text(task.title)
                                    .strikethrough(task.isCompleted)
                            }
                        }
                    }
                    Button {
                        showAddLinkedTask = true
                    } label: {
                        Label("为本课程记一项作业 / DDL", systemImage: "plus.circle")
                    }
                } header: {
                    Text("关联作业与待办 (\(course.tasks.count))")
                }

                Section {
                    if course.exams.isEmpty {
                        Text("暂无本课程考试安排")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    } else {
                        ForEach(course.exams) { ex in
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(ex.title)（剩 \(ex.daysRemaining()) 天）")
                                    .font(.subheadline.bold())
                                Text("📍 \(ex.location) \(ex.seatNumber.isEmpty ? "" : "· 座位 \(ex.seatNumber)")")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    Button {
                        showAddLinkedExam = true
                    } label: {
                        Label("添加本课程考试安排", systemImage: "plus.circle")
                    }
                } header: {
                    Text("关联考试倒计时 (\(course.exams.count))")
                }

                Section {
                    Button("删除整门课程", role: .destructive) {
                        modelContext.delete(course)
                        try? modelContext.save()
                        dismiss()
                    }
                }
            }
            .navigationTitle(course.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("编辑课程") { showEditCourse = true }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
            .sheet(isPresented: $showEditCourse) {
                AddEditCourseSheet(existingCourse: course, semester: course.semester)
            }
            .sheet(isPresented: $showAddLinkedTask) {
                AddEditTodoSheet(existingTask: nil, preselectedCourse: course)
            }
            .sheet(isPresented: $showAddLinkedExam) {
                AddEditExamSheet(existingExam: nil, preselectedCourse: course)
            }
            .sheet(item: $meetingForOverride) { meeting in
                SingleCourseOverrideSheet(course: course, meeting: meeting, targetWeek: currentWeek)
            }
        }
    }
}

// MARK: - 单次临时调课 / 停课表单
struct SingleCourseOverrideSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let course: Course
    let meeting: CourseMeeting
    @State var targetWeek: Int
    @State private var kind: CourseOverrideKind = .rescheduled
    @State private var newDate: Date = Date()
    @State private var newStartPeriod: Int = 1
    @State private var newEndPeriod: Int = 2
    @State private var newLocation: String = ""
    @State private var reason: String = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("原排课信息") {
                    Text("\(course.name) · 第 \(targetWeek) 周 \(CourseMeeting.weekdayName(meeting.weekday)) 第 \(meeting.startPeriod)-\(meeting.endPeriod) 节")
                        .font(.subheadline)
                    Stepper("生效周次：第 \(targetWeek) 周", value: $targetWeek, in: 1...25)
                }

                Section("单次变更方式（不影响其他周）") {
                    Picker("变更类型", selection: $kind) {
                        ForEach(CourseOverrideKind.allCases, id: \.rawValue) { k in
                            Text(k.displayName).tag(k)
                        }
                    }
                    .pickerStyle(.segmented)

                    if kind == .rescheduled {
                        DatePicker("调至日期", selection: $newDate, displayedComponents: .date)
                        Stepper("起始节次：第 \(newStartPeriod) 节", value: $newStartPeriod, in: 1...12)
                        Stepper("结束节次：第 \(max(newStartPeriod, newEndPeriod)) 节", value: $newEndPeriod, in: newStartPeriod...12)
                        TextField("新教室（留空则沿用原教室）", text: $newLocation)
                    }

                    TextField("备注原因（如：老师出差调课）", text: $reason)
                }
            }
            .navigationTitle("单次临时调课")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                newStartPeriod = meeting.startPeriod
                newEndPeriod = meeting.endPeriod
                newLocation = meeting.location
                if let sem = course.semester {
                    let dates = ScheduleEngine.datesForWeek(targetWeek, in: sem)
                    if meeting.weekday - 1 < dates.count {
                        newDate = dates[meeting.weekday - 1]
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        // 先清理同周同节已有记录
                        for old in course.overrides where old.meetingID == meeting.id && old.originalWeek == targetWeek {
                            modelContext.delete(old)
                        }
                        let ov = CourseOverride(
                            meetingID: meeting.id,
                            originalWeek: targetWeek,
                            kind: kind,
                            newDate: kind == .rescheduled ? newDate : nil,
                            newStartPeriod: kind == .rescheduled ? newStartPeriod : nil,
                            newEndPeriod: kind == .rescheduled ? max(newStartPeriod, newEndPeriod) : nil,
                            newLocation: kind == .rescheduled ? newLocation : nil,
                            reason: reason,
                            course: course
                        )
                        modelContext.insert(ov)
                        try? modelContext.save()
                        dismiss()
                    }
                }
            }
        }
    }
}

// MARK: - 法定节假日放假 / 整日调休补课配置页
struct HolidayMakeupOverrideSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @Bindable var semester: Semester
    @State private var targetDate: Date
    @State private var kind: DayOverrideKind = .holiday
    @State private var title: String = ""
    @State private var sourceWeek: Int = 1
    @State private var sourceWeekday: Int = 2

    init(semester: Semester, initialDate: Date = Date()) {
        self.semester = semester
        _targetDate = State(initialValue: initialDate)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("新增放假或整日调休规则") {
                    DatePicker("目标自然日", selection: $targetDate, displayedComponents: .date)
                    Picker("调休类型", selection: $kind) {
                        ForEach(DayOverrideKind.allCases, id: \.rawValue) { k in
                            Text(k.displayName).tag(k)
                        }
                    }
                    .pickerStyle(.segmented)

                    TextField(kind == .holiday ? "假期名称（如：元旦放假）" : "调休说明（如：补周二课）", text: $title)

                    if kind == .makeup {
                        Stepper("映射第 \(sourceWeek) 周课表", value: $sourceWeek, in: 1...semester.totalWeeks)
                        Picker("按星期几的课表上课", selection: $sourceWeekday) {
                            ForEach(1...7, id: \.self) { wd in
                                Text(CourseMeeting.weekdayName(wd)).tag(wd)
                            }
                        }
                    }

                    Button {
                        let dayStart = Calendar.mondayFirst.startOfDay(for: targetDate)
                        for old in semester.dayOverrides where Calendar.mondayFirst.isDate(old.targetDate, inSameDayAs: dayStart) {
                            modelContext.delete(old)
                        }
                        let ov = DayScheduleOverride(
                            targetDate: dayStart,
                            kind: kind,
                            sourceWeek: kind == .makeup ? sourceWeek : nil,
                            sourceWeekday: kind == .makeup ? sourceWeekday : nil,
                            title: title.isEmpty ? kind.displayName : title,
                            semester: semester
                        )
                        modelContext.insert(ov)
                        try? modelContext.save()
                        title = ""
                    } label: {
                        Label("保存当日调休规则", systemImage: "checkmark.circle.fill")
                    }
                }

                Section("当前学期已配置的放假 / 调休日 (\(semester.dayOverrides.count))") {
                    if semester.dayOverrides.isEmpty {
                        Text("暂无节假日调休记录")
                            .foregroundStyle(.secondary)
                    } else {
                        let df: DateFormatter = {
                            let f = DateFormatter()
                            f.dateFormat = "yyyy-MM-dd"
                            return f
                        }()
                        ForEach(semester.dayOverrides.sorted { $0.targetDate < $1.targetDate }) { item in
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(df.string(from: item.targetDate)) · \(item.title)")
                                        .font(.subheadline.bold())
                                    if item.kind == .makeup, let w = item.sourceWeek, let wd = item.sourceWeekday {
                                        Text("当天按第 \(w) 周\(CourseMeeting.weekdayName(wd))的课表排课")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    } else {
                                        Text("当天所有常规课程暂停")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Spacer()
                                Button("删除", role: .destructive) {
                                    modelContext.delete(item)
                                    try? modelContext.save()
                                }
                                .font(.caption)
                            }
                        }
                    }
                }
            }
            .navigationTitle("节假日与调休管理")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                sourceWeek = max(1, ScheduleEngine.academicWeek(for: targetDate, in: semester))
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }
}

// MARK: - 新增 / 编辑课程表单（支持点选离散周次网格）
struct AddEditCourseSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppSettingsStore.self) private var settings
    @Environment(\.dismiss) private var dismiss

    let existingCourse: Course?
    let semester: Semester?

    @State private var name: String = ""
    @State private var teacher: String = ""
    @State private var credit: Double = 2.0
    @State private var colorHex: String = "#5B7DB1"
    @State private var notes: String = ""

    @State private var weekday: Int = 1
    @State private var startPeriod: Int = 1
    @State private var endPeriod: Int = 2
    @State private var location: String = ""
    @State private var selectedWeeks: Set<Int> = Set(1...18)

    var body: some View {
        let totalWeeks = semester?.totalWeeks ?? 18

        NavigationStack {
            Form {
                Section("课程信息") {
                    TextField("课程名称（必填）", text: $name)
                    TextField("任课教师", text: $teacher)
                    TextField("备注", text: $notes)
                    HStack {
                        Text("学分")
                        Spacer()
                        Stepper(String(format: "%.1f", credit), value: $credit, in: 0...15, step: 0.5)
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(settings.appearance.paletteStyle.hexColors, id: \.self) { hex in
                                Circle()
                                    .fill(Color(hex: hex))
                                    .frame(width: 28, height: 28)
                                    .overlay(
                                        Image(systemName: "checkmark")
                                            .font(.caption.bold())
                                            .foregroundStyle(.white)
                                            .opacity(colorHex == hex ? 1 : 0)
                                    )
                                    .onTapGesture { colorHex = hex }
                            }
                        }
                        .padding(.vertical, 4)
                    }
                }

                if existingCourse == nil {
                    Section("排课时段与教室") {
                        Picker("星期", selection: $weekday) {
                            ForEach(1...7, id: \.self) { wd in
                                Text(CourseMeeting.weekdayName(wd)).tag(wd)
                            }
                        }
                        Stepper("起始节次：第 \(startPeriod) 节", value: $startPeriod, in: 1...12)
                        Stepper("结束节次：第 \(max(startPeriod, endPeriod)) 节", value: $endPeriod, in: startPeriod...12)
                        TextField("上课教室（如：博学楼A204）", text: $location)
                    }

                    Section("上课周次（支持单双周与任意离散周点选）") {
                        HStack(spacing: 8) {
                            Button("全周") { selectedWeeks = Set(1...totalWeeks) }
                            Button("单周") { selectedWeeks = Set((1...totalWeeks).filter { $0 % 2 == 1 }) }
                            Button("双周") { selectedWeeks = Set((1...totalWeeks).filter { $0 % 2 == 0 }) }
                            Button("清空") { selectedWeeks.removeAll() }
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)

                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6), spacing: 6) {
                            ForEach(1...totalWeeks, id: \.self) { w in
                                let active = selectedWeeks.contains(w)
                                Button {
                                    if active { selectedWeeks.remove(w) } else { selectedWeeks.insert(w) }
                                } label: {
                                    Text("\(w)")
                                        .font(.caption.bold())
                                        .frame(maxWidth: .infinity)
                                        .padding(.vertical, 7)
                                        .background(active ? Color.accentColor : Color(uiColor: .tertiarySystemFill), in: RoundedRectangle(cornerRadius: 7))
                                        .foregroundStyle(active ? .white : .primary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }
            .navigationTitle(existingCourse == nil ? "添加课程" : "编辑课程")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if let c = existingCourse {
                    name = c.name
                    teacher = c.teacher
                    credit = c.credit
                    colorHex = c.colorHex
                    notes = c.notes
                } else {
                    colorHex = settings.appearance.paletteStyle.colorHex(at: (semester?.courses.count ?? 0))
                    selectedWeeks = Set(1...totalWeeks)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        saveCourse()
                        dismiss()
                    }
                    .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func saveCourse() {
        let cleanName = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if let c = existingCourse {
            c.name = cleanName
            c.teacher = teacher
            c.credit = credit
            c.colorHex = colorHex
            c.notes = notes
        } else {
            let newCourse = Course(
                name: cleanName,
                teacher: teacher,
                colorHex: colorHex,
                credit: credit,
                notes: notes,
                semester: semester
            )
            modelContext.insert(newCourse)
            let meeting = CourseMeeting(
                weekday: weekday,
                startPeriod: startPeriod,
                endPeriod: max(startPeriod, endPeriod),
                location: location,
                weeks: Array(selectedWeeks).sorted(),
                course: newCourse
            )
            modelContext.insert(meeting)
        }
        try? modelContext.save()
    }
}

// MARK: - 新增 / 编辑普通日程表单
struct AddEditEventSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    let existingEvent: CalendarEvent?
    let defaultDate: Date

    @State private var title: String = ""
    @State private var isAllDay: Bool = false
    @State private var startTime: Date = Date()
    @State private var endTime: Date = Date().addingTimeInterval(3600)
    @State private var location: String = ""
    @State private var notes: String = ""
    @State private var repeatRule: EventRepeatRule = .none
    @State private var enableReminder: Bool = true
    @State private var reminderMinutes: Int = 15

    init(existingEvent: CalendarEvent?, defaultDate: Date = Date()) {
        self.existingEvent = existingEvent
        self.defaultDate = defaultDate
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("日程详情") {
                    TextField("日程标题（如：社团例会 / 看牙医）", text: $title)
                    TextField("地点（选填）", text: $location)
                    Toggle("全天事件", isOn: $isAllDay)
                    DatePicker("开始时间", selection: $startTime, displayedComponents: isAllDay ? [.date] : [.date, .hourAndMinute])
                    if !isAllDay {
                        DatePicker("结束时间", selection: $endTime, in: startTime..., displayedComponents: [.date, .hourAndMinute])
                    }
                    Picker("重复规则", selection: $repeatRule) {
                        ForEach(EventRepeatRule.allCases) { r in
                            Text(r.displayName).tag(r)
                        }
                    }
                }

                Section("提醒与备注") {
                    Toggle("开始前通知提醒", isOn: $enableReminder)
                    if enableReminder {
                        Picker("提前时间", selection: $reminderMinutes) {
                            Text("准时").tag(0)
                            Text("提前 10 分钟").tag(10)
                            Text("提前 15 分钟").tag(15)
                            Text("提前 30 分钟").tag(30)
                            Text("提前 1 小时").tag(60)
                        }
                    }
                    TextField("备注说明", text: $notes, axis: .vertical)
                        .lineLimit(3...6)
                }
            }
            .navigationTitle(existingEvent == nil ? "新建日程" : "编辑日程")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if let ev = existingEvent {
                    title = ev.title
                    isAllDay = ev.isAllDay
                    startTime = ev.startTime
                    endTime = ev.endTime
                    location = ev.location
                    notes = ev.notes
                    repeatRule = ev.repeatRule
                    enableReminder = ev.reminderMinutesBefore != nil
                    reminderMinutes = ev.reminderMinutesBefore ?? 15
                } else {
                    startTime = defaultDate
                    endTime = defaultDate.addingTimeInterval(3600)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
                        if let ev = existingEvent {
                            ev.title = clean
                            ev.isAllDay = isAllDay
                            ev.startTime = startTime
                            ev.endTime = max(startTime, endTime)
                            ev.location = location
                            ev.notes = notes
                            ev.repeatRule = repeatRule
                            ev.reminderMinutesBefore = enableReminder ? reminderMinutes : nil
                        } else {
                            let ev = CalendarEvent(
                                title: clean,
                                startTime: startTime,
                                endTime: max(startTime, endTime),
                                isAllDay: isAllDay,
                                location: location,
                                notes: notes,
                                repeatRule: repeatRule,
                                reminderMinutesBefore: enableReminder ? reminderMinutes : nil
                            )
                            modelContext.insert(ev)
                        }
                        try? modelContext.save()
                        dismiss()
                    }
                    .disabled(title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }
}
