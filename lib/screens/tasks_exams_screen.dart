import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../models/academic_models.dart';
import '../models/schedule_models.dart';
import '../services/app_state.dart';
import 'chaoxing_sync_sheet.dart';
import 'notice_decoder_sheet.dart';
import 'schedule_editors.dart';

// MARK: - 板块三：手机端「待办与考试」页面（多步骤父子任务 & 考试倒数日）
class TasksExamsScreen extends StatefulWidget {
  const TasksExamsScreen({super.key});

  @override
  State<TasksExamsScreen> createState() => _TasksExamsScreenState();
}

class _TasksExamsScreenState extends State<TasksExamsScreen> {
  int _tab = 0; // 0 = 待办与DDL, 1 = 考试与倒数日
  bool _showCompleted = false;
  String? _filterCourseId;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final cs = Theme.of(context).colorScheme;
    final courses = state.currentSemester?.courses ?? <Course>[];
    final pendingCount = state.tasks.where((t) => !t.isCompleted).length;

    return Scaffold(
      appBar: AppBar(
        title: const Text('待办与考试', style: TextStyle(fontWeight: FontWeight.bold)),
        actions: [
          if (!state.chaoxing.hasExplicitlyDeclined)
            IconButton(
              tooltip: '学习通作业截止同步（可选）',
              icon: const Icon(Icons.sync_rounded),
              onPressed: () => openChaoxingSyncSheet(context),
            ),
          IconButton(
            tooltip: '一键读懂通知拆解待办',
            icon: const Icon(Icons.find_in_page_outlined),
            onPressed: () => openNoticeDecoderSheet(context),
          ),
          IconButton(
            tooltip: '新增',
            icon: const Icon(Icons.add_circle_outline),
            onPressed: () => showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              useSafeArea: true,
              builder: (_) => _tab == 0 ? const TodoEditorSheet() : const ExamEditorSheet(),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 10),
            child: SizedBox(
              width: double.infinity,
              child: SegmentedButton<int>(
                segments: [
                  ButtonSegment(value: 0, label: Text('待办 DDL ($pendingCount)')),
                  ButtonSegment(value: 1, label: Text('考试 / 倒数日 (${state.exams.length})')),
                ],
                selected: {_tab},
                onSelectionChanged: (s) => setState(() => _tab = s.first),
              ),
            ),
          ),
          Expanded(
            child: _tab == 0
                ? _buildTodoList(context, state, courses, cs)
                : _buildExamList(context, state, cs),
          ),
        ],
      ),
    );
  }

  Widget _buildTodoList(
    BuildContext context,
    AppState state,
    List<Course> courses,
    ColorScheme cs,
  ) {
    final filtered = state.tasks.where((t) {
      if (!_showCompleted && t.isCompleted) return false;
      if (_filterCourseId != null && t.linkedCourseId != _filterCourseId) return false;
      return true;
    }).toList()
      ..sort((a, b) {
        if (a.isCompleted != b.isCompleted) return a.isCompleted ? 1 : -1;
        if (a.dueDate != null && b.dueDate != null) {
          return a.dueDate!.compareTo(b.dueDate!);
        }
        if (a.dueDate != null) return -1;
        if (b.dueDate != null) return 1;
        return b.priority.sortWeight.compareTo(a.priority.sortWeight);
      });

    final fmt = DateFormat('MM-dd HH:mm');

    return Column(
      children: [
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          padding: const EdgeInsets.symmetric(horizontal: 14),
          child: Row(
            children: [
              ChoiceChip(
                label: const Text('全部'),
                selected: _filterCourseId == null,
                onSelected: (_) => setState(() => _filterCourseId = null),
              ),
              const SizedBox(width: 6),
              ...courses.map((c) => Padding(
                    padding: const EdgeInsets.only(right: 6),
                    child: ChoiceChip(
                      label: Text(c.name),
                      selected: _filterCourseId == c.id,
                      onSelected: (_) => setState(() =>
                          _filterCourseId = _filterCourseId == c.id ? null : c.id),
                    ),
                  )),
              FilterChip(
                label: const Text('显示已完成'),
                selected: _showCompleted,
                onSelected: (v) => setState(() => _showCompleted = v),
              ),
              if (!state.chaoxing.hasExplicitlyDeclined) ...[
                const SizedBox(width: 6),
                ActionChip(
                  avatar: const Icon(Icons.sync, size: 15),
                  label: Text(state.chaoxing.isEnabled ? '同步学习通DDL' : '学习通DDL(可选)'),
                  onPressed: () => openChaoxingSyncSheet(context),
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 8),
        Expanded(
          child: filtered.isEmpty
              ? Center(
                  child: Padding(
                    padding: const EdgeInsets.all(24),
                    child: Text(
                      '暂无待办事项\n可点右上角「+」新建，或用放大镜「一键读懂通知」自动拆解分步骤待办',
                      textAlign: TextAlign.center,
                      style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
                    ),
                  ),
                )
              : ListView.builder(
                  padding: const EdgeInsets.fromLTRB(14, 4, 14, 90),
                  itemCount: filtered.length,
                  itemBuilder: (_, idx) {
                    final task = filtered[idx];
                    Course? linked;
                    for (final c in courses) {
                      if (c.id == task.linkedCourseId) {
                        linked = c;
                        break;
                      }
                    }
                    final overdue = !task.isCompleted &&
                        task.dueDate != null &&
                        task.dueDate!.isBefore(DateTime.now());

                    return Card(
                      margin: const EdgeInsets.only(bottom: 10),
                      color: cs.surfaceContainerLow,
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                GestureDetector(
                                  onTap: () {
                                    task.isCompleted = !task.isCompleted;
                                    task.completedAt =
                                        task.isCompleted ? DateTime.now() : null;
                                    state.commitChanges();
                                  },
                                  child: Padding(
                                    padding: const EdgeInsets.only(top: 2, right: 10),
                                    child: Icon(
                                      task.isCompleted
                                          ? Icons.check_circle
                                          : Icons.radio_button_unchecked,
                                      color: task.isCompleted
                                          ? Colors.green
                                          : (task.priority == TaskPriority.high
                                              ? Colors.red
                                              : cs.primary),
                                    ),
                                  ),
                                ),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Wrap(
                                        spacing: 6,
                                        runSpacing: 4,
                                        crossAxisAlignment: WrapCrossAlignment.center,
                                        children: [
                                          Text(
                                            task.title,
                                            style: TextStyle(
                                              fontWeight: FontWeight.bold,
                                              fontSize: 14.5,
                                              decoration: task.isCompleted
                                                  ? TextDecoration.lineThrough
                                                  : null,
                                            ),
                                          ),
                                          if (task.priority == TaskPriority.high)
                                            Container(
                                              padding: const EdgeInsets.symmetric(
                                                  horizontal: 6, vertical: 1),
                                              decoration: BoxDecoration(
                                                color: Colors.red.withOpacity(0.15),
                                                borderRadius: BorderRadius.circular(8),
                                              ),
                                              child: const Text(
                                                '紧急',
                                                style: TextStyle(
                                                    fontSize: 10,
                                                    color: Colors.red,
                                                    fontWeight: FontWeight.bold),
                                              ),
                                            ),
                                          if (linked != null)
                                            Container(
                                              padding: const EdgeInsets.symmetric(
                                                  horizontal: 6, vertical: 1),
                                              decoration: BoxDecoration(
                                                color: colorFromHex(linked.colorHex)
                                                    .withOpacity(0.16),
                                                borderRadius: BorderRadius.circular(8),
                                              ),
                                              child: Text(
                                                linked.name,
                                                style: TextStyle(
                                                  fontSize: 10,
                                                  color: colorFromHex(linked.colorHex),
                                                  fontWeight: FontWeight.w600,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                      if (task.dueDate != null)
                                        Padding(
                                          padding: const EdgeInsets.only(top: 3),
                                          child: Text(
                                            '截止：${fmt.format(task.dueDate!)}',
                                            style: TextStyle(
                                              fontSize: 12,
                                              color: overdue
                                                  ? Colors.red
                                                  : cs.onSurfaceVariant,
                                            ),
                                          ),
                                        ),
                                      if (task.details.isNotEmpty)
                                        Padding(
                                          padding: const EdgeInsets.only(top: 2),
                                          child: Text(
                                            task.details,
                                            style: TextStyle(
                                                fontSize: 12, color: cs.onSurfaceVariant),
                                          ),
                                        ),
                                    ],
                                  ),
                                ),
                                PopupMenuButton<String>(
                                  onSelected: (v) {
                                    if (v == 'edit') {
                                      showModalBottomSheet(
                                        context: context,
                                        isScrollControlled: true,
                                        useSafeArea: true,
                                        builder: (_) => TodoEditorSheet(existingTask: task),
                                      );
                                    } else if (v == 'del') {
                                      state.tasks.removeWhere((x) => x.id == task.id);
                                      state.commitChanges();
                                    }
                                  },
                                  itemBuilder: (_) => const [
                                    PopupMenuItem(value: 'edit', child: Text('编辑')),
                                    PopupMenuItem(value: 'del', child: Text('删除')),
                                  ],
                                ),
                              ],
                            ),
                            // 分步骤子任务勾选
                            if (task.subSteps.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Padding(
                                padding: const EdgeInsets.only(left: 34),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    ClipRRect(
                                      borderRadius: BorderRadius.circular(4),
                                      child: LinearProgressIndicator(
                                        value: task.completedStepCount / task.subSteps.length,
                                        minHeight: 5,
                                      ),
                                    ),
                                    const SizedBox(height: 6),
                                    ...task.subSteps.map((step) => InkWell(
                                          onTap: () {
                                            step.isCompleted = !step.isCompleted;
                                            if (task.subSteps.every((s) => s.isCompleted)) {
                                              task.isCompleted = true;
                                              task.completedAt = DateTime.now();
                                            }
                                            state.commitChanges();
                                          },
                                          child: Padding(
                                            padding: const EdgeInsets.symmetric(vertical: 3),
                                            child: Row(
                                              children: [
                                                Icon(
                                                  step.isCompleted
                                                      ? Icons.check_box
                                                      : Icons.check_box_outline_blank,
                                                  size: 17,
                                                  color: step.isCompleted
                                                      ? Colors.green
                                                      : cs.onSurfaceVariant,
                                                ),
                                                const SizedBox(width: 6),
                                                Expanded(
                                                  child: Text(
                                                    step.title,
                                                    style: TextStyle(
                                                      fontSize: 12.5,
                                                      decoration: step.isCompleted
                                                          ? TextDecoration.lineThrough
                                                          : null,
                                                    ),
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        )),
                                  ],
                                ),
                              ),
                            ],
                          ],
                        ),
                      ),
                    );
                  },
                ),
        ),
      ],
    );
  }

  Widget _buildExamList(BuildContext context, AppState state, ColorScheme cs) {
    final sorted = [...state.exams]..sort((a, b) => a.examDate.compareTo(b.examDate));
    final fmt = DateFormat('yyyy-MM-dd HH:mm');

    if (sorted.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Text(
            '暂无考试安排与倒数日\n在安财教务直连导课时可一键同步你的考场与座位号',
            textAlign: TextAlign.center,
            style: TextStyle(color: cs.onSurfaceVariant, fontSize: 13),
          ),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.fromLTRB(14, 4, 14, 90),
      itemCount: sorted.length,
      itemBuilder: (_, idx) {
        final ex = sorted[idx];
        final days = ex.daysRemaining();
        return Card(
          margin: const EdgeInsets.only(bottom: 10),
          color: cs.surfaceContainerLow,
          child: ListTile(
            leading: SizedBox(
              width: 52,
              child: Column(
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                  Text(
                    days < 0 ? '已考' : (days == 0 ? '今天' : '$days'),
                    style: TextStyle(
                      fontSize: days > 0 ? 20 : 13,
                      fontWeight: FontWeight.bold,
                      color: days < 0
                          ? Colors.grey
                          : (days <= 3 ? Colors.red : cs.primary),
                    ),
                  ),
                  if (days > 0)
                    const Text('天后', style: TextStyle(fontSize: 10, color: Colors.grey)),
                ],
              ),
            ),
            title: Text(ex.title, style: const TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Text(
              '🕒 ${fmt.format(ex.examDate)}\n'
              '📍 ${ex.location.isEmpty ? "待定" : ex.location}'
              '${ex.seatNumber.isEmpty ? "" : " · 座位 ${ex.seatNumber}"}',
            ),
            isThreeLine: true,
            trailing: IconButton(
              icon: const Icon(Icons.delete_outline, size: 19),
              onPressed: () {
                state.exams.removeWhere((x) => x.id == ex.id);
                state.commitChanges();
              },
            ),
            onTap: () => showModalBottomSheet(
              context: context,
              isScrollControlled: true,
              useSafeArea: true,
              builder: (_) => ExamEditorSheet(existingExam: ex),
            ),
          ),
        );
      },
    );
  }
}
