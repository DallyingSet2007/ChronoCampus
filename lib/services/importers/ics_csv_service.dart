import 'dart:convert';
import 'dart:typed_data';
import 'package:fast_gbk/fast_gbk.dart';
import 'package:intl/intl.dart';
import '../../models/academic_models.dart';
import '../../models/schedule_models.dart';
import '../schedule_engine.dart';
import 'import_models.dart';

// MARK: - 标准 .ics 日历导入导出 & WakeUp / 标准 CSV 课表解析（支持 UTF-8 与 GBK 中文编码自动识别）
class IcsAndCsvService {
  static String decodeChineseBytes(Uint8List bytes) {
    try {
      return utf8.decode(bytes);
    } catch (_) {
      return gbk.decode(bytes, allowMalformed: true);
    }
  }

  // MARK: - CSV 课表导入
  static ImportedSchedulePayload parseCsvBytes(Uint8List bytes, {String fileName = 'CSV导课'}) {
    final text = decodeChineseBytes(bytes);
    final lines = text
        .replaceAll('\r\n', '\n')
        .replaceAll('\r', '\n')
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();

    if (lines.length < 2) {
      throw Exception('CSV 文件内容为空或缺少课程数据行');
    }

    final sep = lines.first.contains('\t') ? '\t' : ',';
    final headers = _splitCsvRow(lines.first, sep).map((h) => h.toLowerCase()).toList();

    int findCol(List<String> keys, int fallback) {
      for (int i = 0; i < headers.length; i++) {
        if (keys.any((k) => headers[i].contains(k))) return i;
      }
      return fallback;
    }

    final nameIdx = findCol(['课程', '课名', '科目', 'name', 'course'], 0);
    final dayIdx = findCol(['星期', '周几', 'day', 'weekday'], 1);
    final startIdx = findCol(['开始节', '起始节', 'start'], 2);
    final endIdx = findCol(['结束节', '终止节', 'end'], 3);
    final teacherIdx = findCol(['老师', '教师', 'teacher'], 4);
    final locIdx = findCol(['地点', '教室', 'location', 'room'], 5);
    final weekIdx = findCol(['周数', '周次', 'week'], 6);

    final drafts = <ImportedCourseDraft>[];
    for (final line in lines.skip(1)) {
      final cols = _splitCsvRow(line, sep);
      String cell(int idx) =>
          (idx >= 0 && idx < cols.length) ? cols[idx].replaceAll('"', '').trim() : '';

      final cname = cell(nameIdx);
      if (cname.isEmpty) continue;
      final wd = _parseWeekday(cell(dayIdx));
      final sp = int.tryParse(cell(startIdx).replaceAll(RegExp(r'\D'), '')) ?? 1;
      final ep = int.tryParse(cell(endIdx).replaceAll(RegExp(r'\D'), '')) ?? (sp + 1);
      final weeks = parseWeekExpression(cell(weekIdx));

      drafts.add(ImportedCourseDraft(
        courseName: cname,
        teacher: cell(teacherIdx),
        location: cell(locIdx),
        weekday: wd,
        startPeriod: sp,
        endPeriod: ep < sp ? sp : ep,
        weeks: weeks.isEmpty ? List.generate(18, (i) => i + 1) : weeks,
      ));
    }

    if (drafts.isEmpty) {
      throw Exception('未从 CSV 中识别出有效课程行');
    }
    return ImportedSchedulePayload(sourceName: fileName, courses: drafts);
  }

  // MARK: - .ics 课表导入
  static ImportedSchedulePayload parseIcsBytes(
    Uint8List bytes, {
    List<PeriodSlot>? slots,
  }) {
    final activeSlots = slots ?? PeriodSlot.aufeOfficialSlots();
    final raw = decodeChineseBytes(bytes)
        .replaceAll('\r\n ', '')
        .replaceAll('\r\n\t', '')
        .replaceAll('\n ', '')
        .replaceAll('\r\n', '\n');

    final blocks = raw.split('BEGIN:VEVENT').skip(1).toList();
    if (blocks.isEmpty) {
      throw Exception('未在 .ics 文件中找到 VEVENT 事件');
    }

    final parsedEvents = <({
      String summary,
      String location,
      String desc,
      DateTime start,
      DateTime end,
      int count,
      int interval,
    })>[];

    for (final block in blocks) {
      final body = block.split('END:VEVENT').first;
      String summary = '';
      String location = '';
      String desc = '';
      DateTime? dtStart;
      DateTime? dtEnd;
      int count = 1;
      int interval = 1;

      for (final line in body.split('\n')) {
        final idx = line.indexOf(':');
        if (idx <= 0) continue;
        final k = line.substring(0, idx).toUpperCase();
        final v = line.substring(idx + 1).trim();

        if (k.startsWith('SUMMARY')) {
          summary = v.replaceAll(r'\,', ',').replaceAll(r'\n', ' ');
        } else if (k.startsWith('LOCATION')) {
          location = v.replaceAll(r'\,', ',');
        } else if (k.startsWith('DESCRIPTION')) {
          desc = v.replaceAll(r'\n', '\n');
        } else if (k.startsWith('DTSTART')) {
          dtStart = _parseIcsDate(v);
        } else if (k.startsWith('DTEND')) {
          dtEnd = _parseIcsDate(v);
        } else if (k.startsWith('RRULE')) {
          final cm = RegExp(r'COUNT=(\d+)').firstMatch(v);
          if (cm != null) count = int.tryParse(cm.group(1)!) ?? 1;
          final im = RegExp(r'INTERVAL=(\d+)').firstMatch(v);
          if (im != null) interval = int.tryParse(im.group(1)!) ?? 1;
        }
      }

      if (summary.isNotEmpty && dtStart != null) {
        parsedEvents.add((
          summary: summary,
          location: location,
          desc: desc,
          start: dtStart,
          end: dtEnd ?? dtStart.add(const Duration(minutes: 90)),
          count: count < 1 ? 1 : count,
          interval: interval < 1 ? 1 : interval,
        ));
      }
    }

    if (parsedEvents.isEmpty) {
      throw Exception('未能从 .ics 中解析出有效课程日期');
    }

    parsedEvents.sort((a, b) => a.start.compareTo(b.start));
    final firstMon = mondayOfWeek(parsedEvents.first.start);
    final grouped = <String, ImportedCourseDraft>{};

    for (final ev in parsedEvents) {
      final baseWeek = (startOfDay(ev.start).difference(firstMon).inDays ~/ 7) + 1;
      final wd = ev.start.weekday;
      final (sp, ep) = _nearestPeriods(ev.start, ev.end, activeSlots);
      final weeks = List.generate(ev.count, (i) => baseWeek + i * ev.interval);
      final key = '${ev.summary}|$wd|$sp|$ep|${ev.location}';

      if (grouped.containsKey(key)) {
        grouped[key]!.weeks = ({...grouped[key]!.weeks, ...weeks}.toList()..sort());
      } else {
        grouped[key] = ImportedCourseDraft(
          courseName: ev.summary,
          location: ev.location,
          weekday: wd,
          startPeriod: sp,
          endPeriod: ep,
          weeks: weeks,
          remark: ev.desc,
        );
      }
    }

    return ImportedSchedulePayload(
      sourceName: '.ics 日历导入',
      firstWeekMonday: firstMon,
      courses: grouped.values.toList(),
    );
  }

  // MARK: - 标准 .ics 日历导出（完整体现调休与单次调课）
  static String exportToIcs({
    required Semester? semester,
    required List<CalendarEvent> events,
    required List<ExamCountdown> exams,
  }) {
    final fmt = DateFormat("yyyyMMdd'T'HHmmss");
    final stamp = fmt.format(DateTime.now());
    final lines = <String>[
      'BEGIN:VCALENDAR',
      'VERSION:2.0',
      'PRODID:-//ChronoCampus//知时课表//CN',
      'CALSCALE:GREGORIAN',
      'METHOD:PUBLISH',
      'X-WR-CALNAME:${semester?.name ?? "知时课表"}',
      'X-WR-TIMEZONE:Asia/Shanghai',
    ];

    if (semester != null) {
      for (int w = 1; w <= semester.totalWeeks; w++) {
        for (final day in ScheduleEngine.datesForWeek(w, semester)) {
          final res = ScheduleEngine.resolveCoursesOnDate(date: day, semester: semester);
          if (res.dayOverride?.kind == DayOverrideKind.holiday) continue;
          for (final c in res.instances) {
            lines.addAll([
              'BEGIN:VEVENT',
              'UID:course-${c.id}@chronocampus',
              'DTSTAMP:$stamp',
              'DTSTART;TZID=Asia/Shanghai:${fmt.format(c.startTime)}',
              'DTEND;TZID=Asia/Shanghai:${fmt.format(c.endTime)}',
              'SUMMARY:${_escIcs(c.course.name)}',
              if (c.location.isNotEmpty) 'LOCATION:${_escIcs(c.location)}',
              'DESCRIPTION:${_escIcs("第$w周 第${c.startPeriod}-${c.endPeriod}节 ${c.course.teacher}")}',
              'END:VEVENT',
            ]);
          }
        }
      }
    }

    for (final ev in events) {
      lines.addAll([
        'BEGIN:VEVENT',
        'UID:event-${ev.id}@chronocampus',
        'DTSTAMP:$stamp',
        'DTSTART;TZID=Asia/Shanghai:${fmt.format(ev.startTime)}',
        'DTEND;TZID=Asia/Shanghai:${fmt.format(ev.endTime)}',
        'SUMMARY:${_escIcs(ev.title)}',
        if (ev.location.isNotEmpty) 'LOCATION:${_escIcs(ev.location)}',
        'END:VEVENT',
      ]);
    }

    for (final ex in exams) {
      final end = ex.endTime ?? ex.examDate.add(const Duration(hours: 2));
      final loc = [ex.location, if (ex.seatNumber.isNotEmpty) '座位${ex.seatNumber}']
          .where((s) => s.isNotEmpty)
          .join(' ');
      lines.addAll([
        'BEGIN:VEVENT',
        'UID:exam-${ex.id}@chronocampus',
        'DTSTAMP:$stamp',
        'DTSTART;TZID=Asia/Shanghai:${fmt.format(ex.examDate)}',
        'DTEND;TZID=Asia/Shanghai:${fmt.format(end)}',
        'SUMMARY:【考试】${_escIcs(ex.title)}',
        if (loc.isNotEmpty) 'LOCATION:${_escIcs(loc)}',
        'END:VEVENT',
      ]);
    }

    lines.add('END:VCALENDAR');
    return lines.join('\r\n');
  }

  static List<int> parseWeekExpression(String expr) {
    final cleaned = expr.replaceAll('第', '').replaceAll('周', '');
    final weeks = <int>{};
    for (final seg in cleaned.split(RegExp(r'[,，、;；\s]+'))) {
      if (seg.isEmpty) continue;
      final odd = seg.contains('单');
      final even = seg.contains('双');
      final nums = seg
          .replaceAll('单', '')
          .replaceAll('双', '')
          .split('-')
          .map((s) => int.tryParse(s.replaceAll(RegExp(r'\D'), '')))
          .whereType<int>()
          .toList();
      if (nums.length == 2 && nums[0] <= nums[1]) {
        for (int w = nums[0]; w <= nums[1]; w++) {
          if (odd && w.isEven) continue;
          if (even && w.isOdd) continue;
          weeks.add(w);
        }
      } else if (nums.isNotEmpty) {
        weeks.add(nums.first);
      }
    }
    return weeks.toList()..sort();
  }

  static int _parseWeekday(String raw) {
    final n = int.tryParse(raw.trim());
    if (n != null && n >= 1 && n <= 7) return n;
    const map = {'一': 1, '二': 2, '三': 3, '四': 4, '五': 5, '六': 6, '日': 7, '天': 7};
    for (final e in map.entries) {
      if (raw.contains(e.key)) return e.value;
    }
    return 1;
  }

  static List<String> _splitCsvRow(String row, String sep) {
    final out = <String>[];
    final sb = StringBuffer();
    bool inQuote = false;
    for (int i = 0; i < row.length; i++) {
      final ch = row[i];
      if (ch == '"') {
        inQuote = !inQuote;
      } else if (ch == sep && !inQuote) {
        out.add(sb.toString());
        sb.clear();
      } else {
        sb.write(ch);
      }
    }
    out.add(sb.toString());
    return out;
  }

  static DateTime? _parseIcsDate(String raw) {
    final s = raw.replaceAll('Z', '').trim();
    if (s.length >= 15 && s[8] == 'T') {
      final y = int.tryParse(s.substring(0, 4));
      final mo = int.tryParse(s.substring(4, 6));
      final d = int.tryParse(s.substring(6, 8));
      final hh = int.tryParse(s.substring(9, 11));
      final mm = int.tryParse(s.substring(11, 13));
      if (y != null && mo != null && d != null && hh != null && mm != null) {
        return DateTime(y, mo, d, hh, mm);
      }
    } else if (s.length >= 8) {
      final y = int.tryParse(s.substring(0, 4));
      final mo = int.tryParse(s.substring(4, 6));
      final d = int.tryParse(s.substring(6, 8));
      if (y != null && mo != null && d != null) return DateTime(y, mo, d, 8, 0);
    }
    return null;
  }

  static (int, int) _nearestPeriods(DateTime start, DateTime end, List<PeriodSlot> slots) {
    final sm = start.hour * 60 + start.minute;
    final em = end.hour * 60 + end.minute;
    PeriodSlot bestStart = slots.first;
    PeriodSlot bestEnd = slots.first;
    for (final s in slots) {
      if (((s.startHour * 60 + s.startMinute) - sm).abs() <
          ((bestStart.startHour * 60 + bestStart.startMinute) - sm).abs()) {
        bestStart = s;
      }
      if (((s.endHour * 60 + s.endMinute) - em).abs() <
          ((bestEnd.endHour * 60 + bestEnd.endMinute) - em).abs()) {
        bestEnd = s;
      }
    }
    return (
      bestStart.number,
      bestEnd.number < bestStart.number ? bestStart.number : bestEnd.number,
    );
  }

  static String _escIcs(String s) => s
      .replaceAll(r'\', r'\\')
      .replaceAll(',', r'\,')
      .replaceAll(';', r'\;')
      .replaceAll('\n', r'\n');
}
