import 'package:uuid/uuid.dart';
import '../../models/academic_models.dart';
import '../../models/schedule_models.dart';
import '../app_state.dart';

const _uuid = Uuid();

enum ScheduleImportCommitMode {
  overwriteCurrent('覆盖当前学期课表'),
  mergeCurrent('合并到当前学期（自动去重）'),
  createNewSemester('新建独立学期并设为当前');

  final String displayName;
  const ScheduleImportCommitMode(this.displayName);
}

class ImportedCourseDraft {
  String id;
  String courseName;
  String teacher;
  String location;
  int weekday;
  int startPeriod;
  int endPeriod;
  List<int> weeks;
  double credit;
  String remark;
  bool isSelected;

  ImportedCourseDraft({
    String? id,
    required this.courseName,
    this.teacher = '',
    this.location = '',
    required int weekday,
    required int startPeriod,
    required int endPeriod,
    required List<int> weeks,
    this.credit = 2.0,
    this.remark = '',
    this.isSelected = true,
  })  : id = id ?? _uuid.v4(),
        weekday = weekday.clamp(1, 7),
        startPeriod = startPeriod < 1 ? 1 : startPeriod,
        endPeriod = endPeriod < startPeriod ? startPeriod : endPeriod,
        weeks = (weeks.toSet().toList()..sort());
}

class ImportedExamDraft {
  String id;
  String courseName;
  String examDateText;
  String examTimeText;
  String location;
  String seatNumber;
  String examType;
  String note;
  bool isSelected;

  ImportedExamDraft({
    String? id,
    required this.courseName,
    required this.examDateText,
    this.examTimeText = '',
    this.location = '',
    this.seatNumber = '',
    this.examType = '校统考',
    this.note = '',
    this.isSelected = true,
  }) : id = id ?? _uuid.v4();
}

class ImportedSchedulePayload {
  String sourceName;
  String? semesterCode;
  String? semesterName;
  DateTime? firstWeekMonday;
  int? totalWeeks;
  List<PeriodSlot>? recommendedSlots;
  List<ImportedCourseDraft> courses;
  List<ImportedExamDraft> exams;
  String? detectedUniversity;
  String? detectedMajor;
  String? detectedGrade;

  ImportedSchedulePayload({
    required this.sourceName,
    this.semesterCode,
    this.semesterName,
    this.firstWeekMonday,
    this.totalWeeks,
    this.recommendedSlots,
    List<ImportedCourseDraft>? courses,
    List<ImportedExamDraft>? exams,
    this.detectedUniversity,
    this.detectedMajor,
    this.detectedGrade,
  })  : courses = courses ?? [],
        exams = exams ?? [];
}

class ScheduleImportCommitter {
  static Semester commit({
    required ImportedSchedulePayload payload,
    required AppState appState,
    required ScheduleImportCommitMode mode,
    required bool importExams,
    required bool applyDetectedProfile,
  }) {
    final palette = appState.appearance.paletteStyle;
    late Semester targetSem;

    if (mode == ScheduleImportCommitMode.createNewSemester || appState.currentSemester == null) {
      for (final s in appState.semesters) {
        s.isCurrent = false;
      }
      targetSem = Semester(
        name: payload.semesterName ?? '新导入学期',
        firstWeekMonday: payload.firstWeekMonday ?? mondayOfWeek(DateTime.now()),
        totalWeeks: payload.totalWeeks ?? 18,
        isCurrent: true,
        periodSlots: payload.recommendedSlots ?? PeriodSlot.aufeOfficialSlots(),
      );
      appState.semesters.add(targetSem);
    } else if (mode == ScheduleImportCommitMode.overwriteCurrent) {
      targetSem = appState.currentSemester!;
      targetSem.courses.clear();
      if (payload.semesterName != null && payload.semesterName!.isNotEmpty) {
        targetSem.name = payload.semesterName!;
      }
      if (payload.firstWeekMonday != null) {
        targetSem.firstWeekMonday = mondayOfWeek(payload.firstWeekMonday!);
      }
      if (payload.totalWeeks != null) {
        targetSem.totalWeeks = payload.totalWeeks!;
      }
      if (payload.recommendedSlots != null && payload.recommendedSlots!.isNotEmpty) {
        targetSem.periodSlots = payload.recommendedSlots!;
      }
    } else {
      targetSem = appState.currentSemester!;
    }

    // 若包含第 11-12 节晚课，自动扩展作息槽
    int maxPeriod = 10;
    for (final d in payload.courses.where((c) => c.isSelected)) {
      if (d.endPeriod > maxPeriod) maxPeriod = d.endPeriod;
    }
    if (maxPeriod > targetSem.periodSlots.length && targetSem.periodSlots.length < 12) {
      targetSem.periodSlots = PeriodSlot.general12Slots();
    }

    final courseMap = <String, Course>{};
    for (final c in targetSem.courses) {
      courseMap['${c.name.trim()}|${c.teacher.trim()}'] = c;
    }

    int colorIdx = courseMap.length;
    for (final draft in payload.courses.where((c) => c.isSelected)) {
      final cleanName = draft.courseName.trim();
      if (cleanName.isEmpty) continue;
      final cleanTeacher = draft.teacher.trim();
      final key = '$cleanName|$cleanTeacher';

      var course = courseMap[key];
      if (course == null) {
        course = Course(
          name: cleanName,
          teacher: cleanTeacher,
          colorHex: palette.colorHexAt(colorIdx++),
          credit: draft.credit,
          notes: draft.remark,
        );
        targetSem.courses.add(course);
        courseMap[key] = course;
      }

      CourseMeeting? sameSlot;
      for (final m in course.meetings) {
        if (m.weekday == draft.weekday &&
            m.startPeriod == draft.startPeriod &&
            m.endPeriod == draft.endPeriod &&
            m.location == draft.location) {
          sameSlot = m;
          break;
        }
      }
      if (sameSlot != null) {
        sameSlot.weeks = ({...sameSlot.weeks, ...draft.weeks}.toList()..sort());
      } else {
        course.meetings.add(CourseMeeting(
          weekday: draft.weekday,
          startPeriod: draft.startPeriod,
          endPeriod: draft.endPeriod,
          location: draft.location,
          weeks: draft.weeks.isEmpty
              ? List.generate(targetSem.totalWeeks, (i) => i + 1)
              : draft.weeks,
        ));
      }
    }

    if (importExams) {
      for (final ex in payload.exams.where((e) => e.isSelected)) {
        final parsed = _parseExamDateTime(ex.examDateText, ex.examTimeText);
        if (parsed == null) continue;
        final dup = appState.exams.any(
          (old) => old.title == ex.courseName && isSameDay(old.examDate, parsed.$1),
        );
        if (dup) continue;

        Course? linked;
        for (final c in targetSem.courses) {
          if (c.name == ex.courseName) {
            linked = c;
            break;
          }
        }
        appState.exams.add(ExamCountdown(
          title: ex.courseName,
          examDate: parsed.$1,
          endTime: parsed.$2,
          location: ex.location,
          seatNumber: ex.seatNumber,
          notes: [ex.examType, ex.note].where((s) => s.isNotEmpty).join(' · '),
          colorHex: linked?.colorHex ?? '#C87D74',
          linkedCourseId: linked?.id,
        ));
      }
    }

    if (applyDetectedProfile) {
      if ((payload.detectedUniversity ?? '').isNotEmpty &&
          appState.campusProfile.university.isEmpty) {
        appState.campusProfile.university = payload.detectedUniversity!;
      }
      if ((payload.detectedMajor ?? '').isNotEmpty && appState.campusProfile.major.isEmpty) {
        appState.campusProfile.major = payload.detectedMajor!;
      }
      if ((payload.detectedGrade ?? '').isNotEmpty && appState.campusProfile.grade.isEmpty) {
        final g = payload.detectedGrade!;
        appState.campusProfile.grade = g.endsWith('级') ? g : '$g级';
      }
    }

    appState.commitChanges();
    return targetSem;
  }

  static (DateTime, DateTime?)? _parseExamDateTime(String dateText, String timeText) {
    final cleanDate = dateText.trim();
    if (cleanDate.length < 10) return null;
    final parts = cleanDate.substring(0, 10).split('-').map(int.tryParse).toList();
    if (parts.length != 3 || parts.any((e) => e == null)) return null;
    final y = parts[0]!;
    final mo = parts[1]!;
    final d = parts[2]!;

    final reg = RegExp(r'(\d{1,2}):(\d{2})\s*[-~～至]\s*(\d{1,2}):(\d{2})');
    final m = reg.firstMatch(timeText);
    if (m != null) {
      final sh = int.parse(m.group(1)!);
      final sm = int.parse(m.group(2)!);
      final eh = int.parse(m.group(3)!);
      final em = int.parse(m.group(4)!);
      return (DateTime(y, mo, d, sh, sm), DateTime(y, mo, d, eh, em));
    }
    return (DateTime(y, mo, d, 9, 0), null);
  }
}
