import Foundation

// MARK: - 标准 .ics / CSV / WakeUp 表格课表导入与 .ics 日历导出器
public enum ICSAndCSVImportAdapter {

    // MARK: - CSV / WakeUp 课程表文本导入
    /// 支持 WakeUp 课程表导出 CSV（课程名称,星期,开始节数,结束节数,老师,地点,周数）及通用表头 CSV/TSV
    public static func parseCSVData(_ data: Data, fileName: String = "课表.csv") throws -> ImportedSchedulePayload {
        guard let rawText = decodeChineseText(data) else {
            throw NSError(domain: "CSVImporter", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法识别 CSV 文件文本编码（请使用 UTF-8 或 GB18030 编码）"])
        }
        return try parseCSVText(rawText, sourceName: fileName)
    }

    public static func parseCSVText(_ text: String, sourceName: String = "CSV文件导入") throws -> ImportedSchedulePayload {
        let lines = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
            .split(separator: "\n")
            .map { String($0).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }

        guard lines.count >= 2 else {
            throw NSError(domain: "CSVImporter", code: 2, userInfo: [NSLocalizedDescriptionKey: "CSV 文件内容为空或缺少数据行"])
        }

        let delimiter: Character = lines[0].contains("\t") ? "\t" : ","
        let headers = splitCSVRow(lines[0], delimiter: delimiter).map { $0.lowercased() }

        func colIndex(_ keywords: [String], fallback: Int) -> Int {
            for (idx, h) in headers.enumerated() {
                if keywords.contains(where: { h.contains($0) }) { return idx }
            }
            return fallback
        }

        let nameIdx = colIndex(["课程", "课名", "科目", "name", "course"], fallback: 0)
        let dayIdx = colIndex(["星期", "周几", "day", "weekday"], fallback: 1)
        let startIdx = colIndex(["开始节", "起始节", "start"], fallback: 2)
        let endIdx = colIndex(["结束节", "终止节", "end"], fallback: 3)
        let teacherIdx = colIndex(["老师", "教师", "teacher"], fallback: 4)
        let locIdx = colIndex(["地点", "教室", "location", "room"], fallback: 5)
        let weekIdx = colIndex(["周数", "周次", "week"], fallback: 6)

        var drafts: [ImportedCourseDraft] = []

        for rowStr in lines.dropFirst() {
            let cols = splitCSVRow(rowStr, delimiter: delimiter)
            guard cols.count > max(nameIdx, dayIdx) else { continue }
            let name = safeCol(cols, nameIdx)
            guard !name.isEmpty else { continue }

            let weekday = parseWeekday(safeCol(cols, dayIdx))
            let sp = Int(safeCol(cols, startIdx).filter(\.isNumber)) ?? 1
            let ep = Int(safeCol(cols, endIdx).filter(\.isNumber)) ?? max(1, sp + 1)
            let teacher = safeCol(cols, teacherIdx)
            let location = safeCol(cols, locIdx)
            let weeks = parseWeekExpression(safeCol(cols, weekIdx))

            drafts.append(ImportedCourseDraft(
                courseName: name,
                teacher: teacher,
                location: location,
                weekday: weekday,
                startPeriod: sp,
                endPeriod: max(sp, ep),
                weeks: weeks.isEmpty ? Array(1...18) : weeks
            ))
        }

        guard !drafts.isEmpty else {
            throw NSError(domain: "CSVImporter", code: 3, userInfo: [NSLocalizedDescriptionKey: "未从 CSV 中解析出有效课程行"])
        }

        return ImportedSchedulePayload(sourceName: sourceName, courses: drafts)
    }

    // MARK: - .ics (iCalendar) 课表导入
    public static func parseICSData(_ data: Data, slots: [PeriodSlot] = PeriodSlot.defaultUniversitySlots()) throws -> ImportedSchedulePayload {
        guard let rawText = decodeChineseText(data) else {
            throw NSError(domain: "ICSImporter", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法读取 .ics 文件编码"])
        }
        // 处理 RFC 5545 折行
        let unfolded = rawText
            .replacingOccurrences(of: "\r\n ", with: "")
            .replacingOccurrences(of: "\r\n\t", with: "")
            .replacingOccurrences(of: "\n ", with: "")
            .replacingOccurrences(of: "\r\n", with: "\n")

        let blocks = unfolded.components(separatedBy: "BEGIN:VEVENT").dropFirst()
        guard !blocks.isEmpty else {
            throw NSError(domain: "ICSImporter", code: 2, userInfo: [NSLocalizedDescriptionKey: "未在 .ics 文件中找到 VEVENT 日程块"])
        }

        struct RawICSEvent {
            var summary: String
            var location: String
            var description: String
            var start: Date
            var end: Date
            var repeatCount: Int
            var intervalWeeks: Int
        }

        var rawEvents: [RawICSEvent] = []
        for block in blocks {
            guard let body = block.components(separatedBy: "END:VEVENT").first else { continue }
            var summary = ""
            var location = ""
            var desc = ""
            var dtStart: Date?
            var dtEnd: Date?
            var count = 1
            var interval = 1

            for line in body.split(separator: "\n") {
                let str = String(line)
                guard let colon = str.firstIndex(of: ":") else { continue }
                let keyPart = String(str[..<colon]).uppercased()
                let val = String(str[str.index(after: colon)...]).trimmingCharacters(in: .whitespacesAndNewlines)

                if keyPart.hasPrefix("SUMMARY") {
                    summary = val.replacingOccurrences(of: "\\,", with: ",").replacingOccurrences(of: "\\n", with: " ")
                } else if keyPart.hasPrefix("LOCATION") {
                    location = val.replacingOccurrences(of: "\\,", with: ",")
                } else if keyPart.hasPrefix("DESCRIPTION") {
                    desc = val.replacingOccurrences(of: "\\n", with: "\n")
                } else if keyPart.hasPrefix("DTSTART") {
                    dtStart = parseICSDate(val)
                } else if keyPart.hasPrefix("DTEND") {
                    dtEnd = parseICSDate(val)
                } else if keyPart.hasPrefix("RRULE") {
                    if let cMatch = val.range(of: #"COUNT=(\d+)"#, options: .regularExpression) {
                        count = Int(val[cMatch].replacingOccurrences(of: "COUNT=", with: "")) ?? 1
                    }
                    if let iMatch = val.range(of: #"INTERVAL=(\d+)"#, options: .regularExpression) {
                        interval = Int(val[iMatch].replacingOccurrences(of: "INTERVAL=", with: "")) ?? 1
                    }
                }
            }

            if !summary.isEmpty, let s = dtStart {
                rawEvents.append(RawICSEvent(
                    summary: summary,
                    location: location,
                    description: desc,
                    start: s,
                    end: dtEnd ?? s.addingTimeInterval(5400),
                    repeatCount: max(1, count),
                    intervalWeeks: max(1, interval)
                ))
            }
        }

        guard let earliest = rawEvents.map(\.start).min() else {
            throw NSError(domain: "ICSImporter", code: 3, userInfo: [NSLocalizedDescriptionKey: "未能从 .ics 事件中解析出有效日期"])
        }

        let cal = Calendar.mondayFirst
        let firstMonday = cal.mondayOfWeek(for: earliest)
        var grouped: [String: ImportedCourseDraft] = [:]

        for ev in rawEvents {
            let dayDiff = cal.dateComponents([.day], from: firstMonday, to: cal.startOfDay(for: ev.start)).day ?? 0
            let baseWeek = max(1, (dayDiff / 7) + 1)
            let weekday = cal.isoWeekday(for: ev.start)
            let (sp, ep) = matchNearestPeriods(start: ev.start, end: ev.end, slots: slots, calendar: cal)

            var weeks: [Int] = []
            for idx in 0..<ev.repeatCount {
                weeks.append(baseWeek + idx * ev.intervalWeeks)
            }

            let key = "\(ev.summary)|\(weekday)|\(sp)|\(ep)|\(ev.location)"
            if var exist = grouped[key] {
                exist.weeks = Array(Set(exist.weeks + weeks)).sorted()
                grouped[key] = exist
            } else {
                grouped[key] = ImportedCourseDraft(
                    courseName: ev.summary,
                    teacher: "",
                    location: ev.location,
                    weekday: weekday,
                    startPeriod: sp,
                    endPeriod: ep,
                    weeks: weeks,
                    remark: ev.description
                )
            }
        }

        return ImportedSchedulePayload(
            sourceName: ".ics 日历文件导入",
            firstWeekMonday: firstMonday,
            courses: Array(grouped.values).sorted {
                if $0.weekday != $1.weekday { return $0.weekday < $1.weekday }
                return $0.startPeriod < $1.startPeriod
            }
        )
    }

    // MARK: - 标准 .ics 日历导出（分享给同学或导入其他日历工具）
    public static func exportToICS(
        semester: Semester?,
        events: [CalendarEvent],
        exams: [ExamCountdown]
    ) -> String {
        var lines: [String] = [
            "BEGIN:VCALENDAR",
            "VERSION:2.0",
            "PRODID:-//ChronoCampus//知时课表//CN",
            "CALSCALE:GREGORIAN",
            "METHOD:PUBLISH",
            "X-WR-CALNAME:\(semester?.name ?? "知时课表")",
            "X-WR-TIMEZONE:Asia/Shanghai"
        ]

        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd'T'HHmmss"
        formatter.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let stamp = formatter.string(from: Date())
        let cal = Calendar.mondayFirst

        // 1. 导出当前学期全部有效课程（按周展开，完整体现调休与单次调课！）
        if let semester {
            for week in 1...semester.totalWeeks {
                for dayDate in ScheduleEngine.datesForWeek(week, in: semester, calendar: cal) {
                    let (instances, dayOv) = ScheduleEngine.resolveCourses(
                        on: dayDate,
                        in: semester,
                        includeNonCurrentWeek: false,
                        calendar: cal
                    )
                    guard dayOv?.kind != .holiday else { continue }
                    for item in instances where !item.isCancelled {
                        lines.append("BEGIN:VEVENT")
                        lines.append("UID:course-\(item.id)@chronocampus")
                        lines.append("DTSTAMP:\(stamp)")
                        lines.append("DTSTART;TZID=Asia/Shanghai:\(formatter.string(from: item.startTime))")
                        lines.append("DTEND;TZID=Asia/Shanghai:\(formatter.string(from: item.endTime))")
                        lines.append("SUMMARY:\(escapeICS(item.course.name))")
                        if !item.location.isEmpty {
                            lines.append("LOCATION:\(escapeICS(item.location))")
                        }
                        let desc = ["第\(week)周 第\(item.startPeriod)-\(item.endPeriod)节", item.course.teacher]
                            .filter { !$0.isEmpty }
                            .joined(separator: " · ")
                        lines.append("DESCRIPTION:\(escapeICS(desc))")
                        lines.append("END:VEVENT")
                    }
                }
            }
        }

        // 2. 导出普通日程
        for ev in events {
            lines.append("BEGIN:VEVENT")
            lines.append("UID:event-\(ev.id.uuidString)@chronocampus")
            lines.append("DTSTAMP:\(stamp)")
            lines.append("DTSTART;TZID=Asia/Shanghai:\(formatter.string(from: ev.startTime))")
            lines.append("DTEND;TZID=Asia/Shanghai:\(formatter.string(from: ev.endTime))")
            lines.append("SUMMARY:\(escapeICS(ev.title))")
            if !ev.location.isEmpty { lines.append("LOCATION:\(escapeICS(ev.location))") }
            if !ev.notes.isEmpty { lines.append("DESCRIPTION:\(escapeICS(ev.notes))") }
            lines.append("END:VEVENT")
        }

        // 3. 导出考试安排
        for ex in exams {
            let end = ex.endTime ?? ex.examDate.addingTimeInterval(7200)
            lines.append("BEGIN:VEVENT")
            lines.append("UID:exam-\(ex.id.uuidString)@chronocampus")
            lines.append("DTSTAMP:\(stamp)")
            lines.append("DTSTART;TZID=Asia/Shanghai:\(formatter.string(from: ex.examDate))")
            lines.append("DTEND;TZID=Asia/Shanghai:\(formatter.string(from: end))")
            lines.append("SUMMARY:【考试】\(escapeICS(ex.title))")
            let loc = [ex.location, ex.seatNumber.isEmpty ? "" : "座位\(ex.seatNumber)"].filter { !$0.isEmpty }.joined(separator: " ")
            if !loc.isEmpty { lines.append("LOCATION:\(escapeICS(loc))") }
            lines.append("END:VEVENT")
        }

        lines.append("END:VCALENDAR")
        return lines.joined(separator: "\r\n")
    }

    // MARK: - 文本与字段解析工具

    public static func decodeChineseText(_ data: Data) -> String? {
        if let utf8 = String(data: data, encoding: .utf8) { return utf8 }
        let gb18030 = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        if let gb = String(data: data, encoding: String.Encoding(rawValue: gb18030)) { return gb }
        return String(data: data, encoding: .utf16)
    }

    public static func parseWeekExpression(_ expr: String) -> [Int] {
        let cleaned = expr.replacingOccurrences(of: "第", with: "").replacingOccurrences(of: "周", with: "")
        var weeks: Set<Int> = []
        let segments = cleaned.components(separatedBy: CharacterSet(charactersIn: ",，、;； "))
        for seg in segments where !seg.isEmpty {
            let onlyOdd = seg.contains("单")
            let onlyEven = seg.contains("双")
            let nums = seg
                .replacingOccurrences(of: "单", with: "")
                .replacingOccurrences(of: "双", with: "")
                .split(separator: "-")
                .compactMap { Int($0.filter(\.isNumber)) }
            if nums.count == 2, nums[0] <= nums[1] {
                for w in nums[0]...nums[1] {
                    if onlyOdd && w % 2 == 0 { continue }
                    if onlyEven && w % 2 == 1 { continue }
                    weeks.insert(w)
                }
            } else if let single = nums.first {
                weeks.insert(single)
            }
        }
        return weeks.sorted()
    }

    private static func parseWeekday(_ raw: String) -> Int {
        if let num = Int(raw.trimmingCharacters(in: .whitespaces)), (1...7).contains(num) {
            return num
        }
        let map: [(String, Int)] = [("一", 1), ("二", 2), ("三", 3), ("四", 4), ("五", 5), ("六", 6), ("日", 7), ("天", 7)]
        for (k, v) in map where raw.contains(k) { return v }
        return 1
    }

    private static func splitCSVRow(_ row: String, delimiter: Character) -> [String] {
        var result: [String] = []
        var current = ""
        var inQuotes = false
        for ch in row {
            if ch == "\"" {
                inQuotes.toggle()
            } else if ch == delimiter && !inQuotes {
                result.append(current.trimmingCharacters(in: .whitespaces))
                current = ""
            } else {
                current.append(ch)
            }
        }
        result.append(current.trimmingCharacters(in: .whitespaces))
        return result
    }

    private static func safeCol(_ cols: [String], _ idx: Int) -> String {
        guard idx >= 0 && idx < cols.count else { return "" }
        return cols[idx].trimmingCharacters(in: CharacterSet(charactersIn: "\" "))
    }

    private static func parseICSDate(_ raw: String) -> Date? {
        let clean = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        let formats = ["yyyyMMdd'T'HHmmss'Z'", "yyyyMMdd'T'HHmmss", "yyyyMMdd"]
        for fmt in formats {
            let df = DateFormatter()
            df.dateFormat = fmt
            df.timeZone = clean.hasSuffix("Z") ? TimeZone(secondsFromGMT: 0) : (TimeZone(identifier: "Asia/Shanghai") ?? .current)
            if let d = df.date(from: clean) { return d }
        }
        return nil
    }

    private static func matchNearestPeriods(start: Date, end: Date, slots: [PeriodSlot], calendar: Calendar) -> (Int, Int) {
        let startMins = calendar.component(.hour, from: start) * 60 + calendar.component(.minute, from: start)
        let endMins = calendar.component(.hour, from: end) * 60 + calendar.component(.minute, from: end)

        let nearestStart = slots.min {
            abs(($0.startHour * 60 + $0.startMinute) - startMins) < abs(($1.startHour * 60 + $1.startMinute) - startMins)
        }?.number ?? 1

        let nearestEnd = slots.min {
            abs(($0.endHour * 60 + $0.endMinute) - endMins) < abs(($1.endHour * 60 + $1.endMinute) - endMins)
        }?.number ?? nearestStart

        return (nearestStart, max(nearestStart, nearestEnd))
    }

    private static func escapeICS(_ str: String) -> String {
        str.replacingOccurrences(of: "\\", with: "\\\\")
            .replacingOccurrences(of: ",", with: "\\,")
            .replacingOccurrences(of: ";", with: "\\;")
            .replacingOccurrences(of: "\n", with: "\\n")
    }
}
