import SwiftUI
import SwiftData

// MARK: - 板块三：「待办与倒数日」视图（支持通知拆解多步骤父子任务 & 考试安排含考场座位号）
struct TasksAndExamsView: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(AppSettingsStore.self) private var settings
    @Environment(AppUICoordinator.self) private var coordinator

    @Query private var semesters: [Semester]
    @Query(sort: \TodoTask.createdAt, order: .reverse) private var allTasks: [TodoTask]
    @Query(sort: \ExamCountdown.examDate) private var allExams: [ExamCountdown]

    @State private var sectionTab: Int = 0 // 0 = 待办与DDL, 1 = 考试与倒数日
    @State private var showCompletedTasks = false
    @State private var filterCourseId: UUID?
    @State private var showAddTodo = false
    @State private var editingTodo: TodoTask?
    @State private var showAddExam = false
    @State private var editingExam: ExamCountdown?
    @State private var showChaoxingSync = false

    private var currentCourses: [Course] {
        (semesters.first(where: \.isCurrent) ?? semesters.first)?.courses ?? []
    }

    private var filteredTasks: [TodoTask] {
        allTasks
            .filter { task in
                if !showCompletedTasks && task.isCompleted { return false }
                if let cid = filterCourseId, task.linkedCourse?.id != cid { return false }
                return true
            }
            .sorted { a, b in
                if a.isCompleted != b.isCompleted { return !a.isCompleted && b.isCompleted }
                if let da = a.dueDate, let db = b.dueDate, da != db { return da < db }
                return a.priority.sortWeight > b.priority.sortWeight
            }
    }

    var body: some View {
        VStack(spacing: 0) {
            Picker("分类", selection: $sectionTab) {
                Text("待办与 DDL (\(allTasks.filter { !$0.isCompleted }.count))").tag(0)
                Text("考试 / 倒数日 (\(allExams.count))").tag(1)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal)
            .padding(.vertical, 10)

            if sectionTab == 0 {
                todoListContent
            } else {
                examListContent
            }
        }
        .navigationTitle("待办与考试")
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if !settings.chaoxing.hasExplicitlyDeclined {
                    Button {
                        showChaoxingSync = true
                    } label: {
                        Image(systemName: "arrow.triangle.2.circlepath.circle")
                    }
                }

                Button {
                    coordinator.openNoticeDecoder()
                } label: {
                    Image(systemName: "doc.text.magnifyingglass")
                }

                Button {
                    if sectionTab == 0 {
                        showAddTodo = true
                    } else {
                        showAddExam = true
                    }
                } label: {
                    Image(systemName: "plus.circle.fill")
                }
            }
        }
        .sheet(isPresented: $showAddTodo) {
            AddEditTodoSheet(existingTask: nil)
        }
        .sheet(item: $editingTodo) { t in
            AddEditTodoSheet(existingTask: t)
        }
        .sheet(isPresented: $showAddExam) {
            AddEditExamSheet(existingExam: nil)
        }
        .sheet(item: $editingExam) { ex in
            AddEditExamSheet(existingExam: ex)
        }
        .sheet(isPresented: $showChaoxingSync) {
            ChaoxingHomeworkSyncSheet()
        }
    }

    // MARK: - 多步骤父子任务列表
    private var todoListContent: some View {
        List {
            Section {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        FilterChip(title: "全部事项", isSelected: filterCourseId == nil) {
                            filterCourseId = nil
                        }
                        ForEach(currentCourses) { c in
                            FilterChip(title: c.name, isSelected: filterCourseId == c.id) {
                                filterCourseId = (filterCourseId == c.id) ? nil : c.id
                            }
                        }
                        Toggle("显示已完成", isOn: $showCompletedTasks)
                            .toggleStyle(.button)
                            .controlSize(.small)

                        if !settings.chaoxing.hasExplicitlyDeclined {
                            Button {
                                showChaoxingSync = true
                            } label: {
                                Label(settings.chaoxing.isEnabled ? "同步学习通DDL" : "学习通DDL(可选)", systemImage: "arrow.down.circle")
                                    .font(.caption.weight(.semibold))
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
            }
            .listRowBackground(Color.clear)
            .listRowInsets(EdgeInsets(top: 4, leading: 16, bottom: 4, trailing: 16))

            if filteredTasks.isEmpty {
                ContentUnavailableView(
                    "暂无待办事项",
                    systemImage: "checklist.checked",
                    description: Text("你可以手动添加作业 DDL，或者点击右上角放大镜「一键读懂学校通知」自动分步骤生成待办")
                )
            } else {
                ForEach(filteredTasks) { task in
                    TodoTaskCardRow(task: task) {
                        editingTodo = task
                    }
                    .swipeActions {
                        Button("删除", role: .destructive) {
                            modelContext.delete(task)
                            try? modelContext.save()
                        }
                        Button("编辑") {
                            editingTodo = task
                        }
                        .tint(.blue)
                    }
                }
            }
        }
    }

    // MARK: - 考试与倒数日列表
    private var examListContent: some View {
        List {
            if allExams.isEmpty {
                ContentUnavailableView(
                    "暂无考试与倒数日",
                    systemImage: "hourglass",
                    description: Text("通过安财教务直连导课时可一键自动同步你的校统考考场与座位号，也可手动添加")
                )
            } else {
                ForEach(allExams) { exam in
                    let days = exam.daysRemaining()
                    Button {
                        editingExam = exam
                    } label: {
                        HStack(spacing: 14) {
                            VStack(spacing: 2) {
                                Text(days < 0 ? "已结束" : (days == 0 ? "今天" : "\(days)"))
                                    .font(days > 0 ? .title2.bold() : .caption.bold())
                                    .foregroundStyle(days < 0 ? .secondary : (days <= 3 ? .red : Color.accentColor))
                                if days > 0 {
                                    Text("天后")
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(width: 56)

                            VStack(alignment: .leading, spacing: 4) {
                                Text(exam.title)
                                    .font(.headline)
                                    .foregroundStyle(.primary)
                                let df = Self.examDateFormatter
                                Text("🕒 \(df.string(from: exam.examDate))")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                if !exam.location.isEmpty || !exam.seatNumber.isEmpty {
                                    Text("📍 \(exam.location) \(exam.seatNumber.isEmpty ? "" : "· 座位号：\(exam.seatNumber)")")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                if !exam.notes.isEmpty {
                                    Text(exam.notes)
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            Spacer()
                        }
                        .padding(.vertical, 4)
                    }
                    .swipeActions {
                        Button("删除", role: .destructive) {
                            modelContext.delete(exam)
                            try? modelContext.save()
                        }
                    }
                }
            }
        }
    }

    private static let examDateFormatter: DateFormatter = {
        let df = DateFormatter()
        df.locale = Locale(identifier: "zh_CN")
        df.dateFormat = "yyyy-MM-dd HH:mm"
        return df
    }()
}

private struct FilterChip: View {
    let title: String
    let isSelected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(isSelected ? Color.accentColor : Color(uiColor: .secondarySystemFill), in: Capsule())
                .foregroundStyle(isSelected ? .white : .primary)
        }
        .buttonStyle(.plain)
    }
}

private struct TodoTaskCardRow: View {
    @Environment(\.modelContext) private var modelContext
    @Bindable var task: TodoTask
    let onEdit: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                Button {
                    withAnimation {
                        task.isCompleted.toggle()
                        task.completedAt = task.isCompleted ? Date() : nil
                        try? modelContext.save()
                    }
                } label: {
                    Image(systemName: task.isCompleted ? "checkmark.circle.fill" : "circle")
                        .font(.title3)
                        .foregroundStyle(task.isCompleted ? .green : (task.priority == .high ? .red : Color.accentColor))
                }
                .buttonStyle(.plain)

                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(task.title)
                            .font(.subheadline.bold())
                            .strikethrough(task.isCompleted)
                        if task.priority == .high {
                            Text("紧急")
                                .font(.caption2.bold())
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Color.red.opacity(0.16), in: Capsule())
                                .foregroundStyle(.red)
                        }
                        if let course = task.linkedCourse {
                            Text(course.name)
                                .font(.caption2)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1)
                                .background(Color(hex: course.colorHex).opacity(0.16), in: Capsule())
                                .foregroundStyle(Color(hex: course.colorHex))
                        }
                    }

                    if let due = task.dueDate {
                        let df: DateFormatter = {
                            let f = DateFormatter()
                            f.dateFormat = "M月d日 HH:mm"
                            return f
                        }()
                        Text("截止：\(df.string(from: due))")
                            .font(.caption)
                            .foregroundStyle((!task.isCompleted && due < Date()) ? .red : .secondary)
                    }

                    if !task.details.isEmpty {
                        Text(task.details)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }

                Spacer()
                Button(action: onEdit) {
                    Image(systemName: "slider.horizontal.3")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }

            // 分步骤子任务交互勾选清单
            if !task.subSteps.isEmpty {
                let steps = task.subSteps
                VStack(alignment: .leading, spacing: 6) {
                    ProgressView(value: Double(task.completedStepCount), total: Double(steps.count))
                        .tint(.accentColor)

                    ForEach(Array(steps.enumerated()), id: \.element.id) { idx, step in
                        Button {
                            var updated = task.subSteps
                            updated[idx].isCompleted.toggle()
                            if updated.allSatisfy(\.isCompleted) {
                                task.isCompleted = true
                                task.completedAt = Date()
                            }
                            task.subSteps = updated
                            try? modelContext.save()
                        } label: {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: step.isCompleted ? "checkmark.square.fill" : "square")
                                    .font(.footnote)
                                    .foregroundStyle(step.isCompleted ? .green : .secondary)
                                Text(step.title)
                                    .font(.caption)
                                    .strikethrough(step.isCompleted)
                                    .foregroundStyle(step.isCompleted ? .secondary : .primary)
                                    .multilineTextAlignment(.leading)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.leading, 30)
                .padding(.top, 2)
            }
        }
        .padding(.vertical, 4)
    }
}

// MARK: - 新建 / 编辑待办与多步骤子任务弹窗
struct AddEditTodoSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @Query private var semesters: [Semester]

    let existingTask: TodoTask?
    let preselectedCourse: Course?

    @State private var title: String = ""
    @State private var details: String = ""
    @State private var hasDueDate: Bool = true
    @State private var dueDate: Date = Date().addingTimeInterval(86400)
    @State private var priority: TaskPriority = .medium
    @State private var subSteps: [TodoSubStep] = []
    @State private var newStepTitle: String = ""
    @State private var selectedCourseId: UUID?

    init(existingTask: TodoTask?, preselectedCourse: Course? = nil) {
        self.existingTask = existingTask
        self.preselectedCourse = preselectedCourse
    }

    private var availableCourses: [Course] {
        (semesters.first(where: \.isCurrent) ?? semesters.first)?.courses ?? []
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("任务内容") {
                    TextField("待办或作业标题", text: $title)
                    Picker("优先级", selection: $priority) {
                        ForEach(TaskPriority.allCases) { p in
                            Text(p.displayName).tag(p)
                        }
                    }
                    Picker("关联课程（可选）", selection: $selectedCourseId) {
                        Text("不绑定具体课程").tag(UUID?.none)
                        ForEach(availableCourses) { c in
                            Text(c.name).tag(UUID?.some(c.id))
                        }
                    }
                    Toggle("设置截止时间 (DDL)", isOn: $hasDueDate)
                    if hasDueDate {
                        DatePicker("截止时间", selection: $dueDate, displayedComponents: [.date, .hourAndMinute])
                    }
                }

                Section("分步骤执行清单（子任务）") {
                    ForEach($subSteps) { $step in
                        HStack {
                            Image(systemName: step.isCompleted ? "checkmark.square.fill" : "square")
                                .onTapGesture { step.isCompleted.toggle() }
                            TextField("步骤内容", text: $step.title)
                        }
                    }
                    .onDelete { indices in
                        subSteps.remove(atOffsets: indices)
                    }

                    HStack {
                        TextField("添加子步骤（如：打印审批表）", text: $newStepTitle)
                        Button("添加") {
                            let clean = newStepTitle.trimmingCharacters(in: .whitespacesAndNewlines)
                            guard !clean.isEmpty else { return }
                            subSteps.append(TodoSubStep(title: clean))
                            newStepTitle = ""
                        }
                        .disabled(newStepTitle.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    }
                }

                Section("详细备注") {
                    TextField("补充说明或提交邮箱/办公室地点", text: $details, axis: .vertical)
                        .lineLimit(3...6)
                }
            }
            .navigationTitle(existingTask == nil ? "新建待办 / DDL" : "编辑待办")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if let t = existingTask {
                    title = t.title
                    details = t.details
                    hasDueDate = t.dueDate != nil
                    dueDate = t.dueDate ?? Date().addingTimeInterval(86400)
                    priority = t.priority
                    subSteps = t.subSteps
                    selectedCourseId = t.linkedCourse?.id
                } else if let pre = preselectedCourse {
                    selectedCourseId = pre.id
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let linked = availableCourses.first { $0.id == selectedCourseId }
                        if let t = existingTask {
                            t.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
                            t.details = details
                            t.dueDate = hasDueDate ? dueDate : nil
                            t.priority = priority
                            t.subSteps = subSteps
                            t.linkedCourse = linked
                        } else {
                            let t = TodoTask(
                                title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                                details: details,
                                dueDate: hasDueDate ? dueDate : nil,
                                priority: priority,
                                subSteps: subSteps,
                                linkedCourse: linked
                            )
                            modelContext.insert(t)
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

// MARK: - 新建 / 编辑考试与倒数日弹窗
struct AddEditExamSheet: View {
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @Query private var semesters: [Semester]

    let existingExam: ExamCountdown?
    let preselectedCourse: Course?

    @State private var title: String = ""
    @State private var examDate: Date = Date().addingTimeInterval(86400 * 7)
    @State private var location: String = ""
    @State private var seatNumber: String = ""
    @State private var notes: String = ""
    @State private var isPinned: Bool = true
    @State private var selectedCourseId: UUID?

    init(existingExam: ExamCountdown?, preselectedCourse: Course? = nil) {
        self.existingExam = existingExam
        self.preselectedCourse = preselectedCourse
    }

    private var availableCourses: [Course] {
        (semesters.first(where: \.isCurrent) ?? semesters.first)?.courses ?? []
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("考试或重要日期") {
                    TextField("科目或倒数日名称（如：高等数学期末考）", text: $title)
                    Picker("关联课程（可选）", selection: $selectedCourseId) {
                        Text("不绑定课程").tag(UUID?.none)
                        ForEach(availableCourses) { c in
                            Text(c.name).tag(UUID?.some(c.id))
                        }
                    }
                    .onChange(of: selectedCourseId) { _, newId in
                        if title.isEmpty, let c = availableCourses.first(where: { $0.id == newId }) {
                            title = c.name
                        }
                    }
                    DatePicker("考试日期与时间", selection: $examDate, displayedComponents: [.date, .hourAndMinute])
                }

                Section("考场与座位信息") {
                    TextField("考场地点（如：博学楼B301）", text: $location)
                    TextField("座位号（选填，如：28）", text: $seatNumber)
                    Toggle("置顶展示在今日总览倒计时栏", isOn: $isPinned)
                    TextField("备注（如：开卷/需带计算器）", text: $notes)
                }
            }
            .navigationTitle(existingExam == nil ? "添加考试 / 倒数日" : "编辑考试")
            .navigationBarTitleDisplayMode(.inline)
            .onAppear {
                if let ex = existingExam {
                    title = ex.title
                    examDate = ex.examDate
                    location = ex.location
                    seatNumber = ex.seatNumber
                    notes = ex.notes
                    isPinned = ex.isPinned
                    selectedCourseId = ex.linkedCourse?.id
                } else if let pre = preselectedCourse {
                    selectedCourseId = pre.id
                    title = pre.name
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let linked = availableCourses.first { $0.id == selectedCourseId }
                        if let ex = existingExam {
                            ex.title = title.trimmingCharacters(in: .whitespacesAndNewlines)
                            ex.examDate = examDate
                            ex.location = location
                            ex.seatNumber = seatNumber
                            ex.notes = notes
                            ex.isPinned = isPinned
                            ex.linkedCourse = linked
                        } else {
                            let ex = ExamCountdown(
                                title: title.trimmingCharacters(in: .whitespacesAndNewlines),
                                examDate: examDate,
                                location: location,
                                seatNumber: seatNumber,
                                notes: notes,
                                isPinned: isPinned,
                                colorHex: linked?.colorHex ?? "#C87D74",
                                linkedCourse: linked
                            )
                            modelContext.insert(ex)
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
