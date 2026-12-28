import Foundation
import CommonCrypto
import SwiftData

// MARK: - 超星学习通（Xuexitong）作业截止时间只读同步服务
// 接口协议与防风控策略参考开源项目 DanMo661/xuexitong-cli (MIT License)
// 安全边界承诺：
// 1. 严格 Opt-In：未经用户阅读风险提示并主动开启前，绝不触网；支持随时一键拒绝/停用并彻底擦除凭据与 Cookie。
// 2. 纯只读拉取：仅读取课程列表、作业标题、提交状态与“截止时间”，绝不包含任何刷课、自动答题、签到等高危违规写操作。
// 3. 防封号风控熔断：复用持久化 Cookie 免重复登录、仅按需手动触发（无后台定时轮询）、默认仅扫本学期活跃课程、拟人随机间隔、遇 403/429/验证码立即熔断停机绝不盲目重试。

public struct ChaoxingCourseItem: Identifiable, Codable, Hashable, Sendable {
    public var id: String { "\(courseId)_\(clazzId)" }
    public let name: String
    public let teacher: String
    public let courseId: String
    public let clazzId: String
    public let cpi: String
    public var isSelected: Bool

    public init(name: String, teacher: String, courseId: String, clazzId: String, cpi: String, isSelected: Bool = true) {
        self.name = name
        self.teacher = teacher
        self.courseId = courseId
        self.clazzId = clazzId
        self.cpi = cpi
        self.isSelected = isSelected
    }
}

public struct ChaoxingHomeworkDraft: Identifiable, Codable, Equatable, Sendable {
    public var id: String { uniqueWorkKey }
    public let uniqueWorkKey: String
    public let courseName: String
    public let title: String
    public let statusText: String
    public let isPending: Bool
    public var deadlineDate: Date?
    public var rawDeadlineText: String?
    public var isSelected: Bool

    public init(
        uniqueWorkKey: String,
        courseName: String,
        title: String,
        statusText: String,
        isPending: Bool,
        deadlineDate: Date?,
        rawDeadlineText: String?,
        isSelected: Bool = true
    ) {
        self.uniqueWorkKey = uniqueWorkKey
        self.courseName = courseName
        self.title = title
        self.statusText = statusText
        self.isPending = isPending
        self.deadlineDate = deadlineDate
        self.rawDeadlineText = rawDeadlineText
        self.isSelected = isSelected
    }
}

public enum ChaoxingSyncError: Error, LocalizedError {
    case featureDisabledByUser
    case cooldownActive(remainingSeconds: Int)
    case missingCredentials
    case loginFailed(String)
    case antiSpiderCircuitBreak(String)
    case parseFailed(String)

    public var errorDescription: String? {
        switch self {
        case .featureDisabledByUser:
            return "你当前已关闭学习通同步功能，未发送任何网络请求。"
        case .cooldownActive(let sec):
            return "为保护你的学习通账号免受高频请求风控，请等待 \(sec) 秒后再手动同步。"
        case .missingCredentials:
            return "请先输入学习通绑定手机号与密码。"
        case .loginFailed(let msg):
            return "学习通登录未通过：\(msg)"
        case .antiSpiderCircuitBreak(let reason):
            return "⚠️ 已触发账号安全保护熔断：\(reason)。为避免账号异常，本次扫描已立即停止且不会自动重试，请稍后再试或在官方学习通 App 正常浏览后恢复。"
        case .parseFailed(let msg):
            return "解析学习通页面失败：\(msg)"
        }
    }
}

// MARK: - 学习通凭据与持久化 Cookie 保险箱（支持一键彻底销毁）
public enum ChaoxingCredentialVault {
    private static let phoneKey = "cc.chaoxing.phone"
    private static let cookiesKey = "cc.chaoxing.cookies.v1"
    private static let keychainSlot = UUID(uuidString: "C4A02026-0000-4000-8000-00000000XXT1")!

    public static var savedPhone: String {
        get { UserDefaults.standard.string(forKey: phoneKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: phoneKey) }
    }

    public static func saveCredentials(phone: String, password: String) {
        savedPhone = phone
        KeychainHelper.saveAPIKey(password, for: keychainSlot)
    }

    public static func loadPassword() -> String {
        KeychainHelper.readAPIKey(for: keychainSlot) ?? ""
    }

    public struct PersistedCookie: Codable {
        let name: String
        let value: String
        let domain: String
        let path: String
        let isSecure: Bool
    }

    public static func saveCookies(_ cookies: [HTTPCookie]) {
        let items = cookies.map {
            PersistedCookie(name: $0.name, value: $0.value, domain: $0.domain, path: $0.path, isSecure: $0.isSecure)
        }
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: cookiesKey)
        }
    }

    public static func restoreCookies(into storage: HTTPCookieStorage) {
        guard let data = UserDefaults.standard.data(forKey: cookiesKey),
              let items = try? JSONDecoder().decode([PersistedCookie].self, from: data) else { return }
        for item in items {
            var props: [HTTPCookiePropertyKey: Any] = [
                .name: item.name,
                .value: item.value,
                .domain: item.domain,
                .path: item.path,
                .expires: Date().addingTimeInterval(86400 * 14)
            ]
            if item.isSecure { props[.secure] = "TRUE" }
            if let cookie = HTTPCookie(properties: props) {
                storage.setCookie(cookie)
            }
        }
    }

    /// 用户选择拒绝或停用功能时，彻底抹除手机号、Keychain 密码与全部会话 Cookie
    public static func purgeAllData() {
        UserDefaults.standard.removeObject(forKey: phoneKey)
        UserDefaults.standard.removeObject(forKey: cookiesKey)
        KeychainHelper.deleteAPIKey(for: keychainSlot)
    }
}

// MARK: - 超星学习通只读会话客户端
public actor ChaoxingHomeworkClient {
    public static let shared = ChaoxingHomeworkClient()

    private static let loginURL = "https://passport2.chaoxing.com/fanyalogin"
    private static let baseURL = "https://i.chaoxing.com/base"
    private static let courseListURL = "https://mooc2-ans.chaoxing.com/mooc2-ans/visit/courselistdata"
    private static let stuMiddleURL = "https://mooc1.chaoxing.com/visit/stucoursemiddle"
    private static let workListURL = "https://mooc1.chaoxing.com/mooc2/work/list"
    private static let browserUA =
        "Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36"

    /// 两次全量扫描之间至少间隔 90 秒，防止连点刷接口
    private static let minScanIntervalSeconds: TimeInterval = 90
    private var lastScanTime: Date = .distantPast

    private var cookieStorage = HTTPCookieStorage()
    private var session: URLSession!
    private var cachedBaseHTML: String?
    /// 截止时间本地缓存（6 小时有效，避免每次点同步都重复打开同一份作业详情页）
    private var deadlineMemoryCache: [String: (deadline: Date?, raw: String?, checkedAt: Date)] = [:]

    private init() {
        rebuildSession(restoreSavedCookies: true)
    }

    private func rebuildSession(restoreSavedCookies: Bool) {
        let storage = HTTPCookieStorage()
        storage.cookieAcceptPolicy = .always
        if restoreSavedCookies {
            ChaoxingCredentialVault.restoreCookies(into: storage)
        }
        self.cookieStorage = storage

        let cfg = URLSessionConfiguration.ephemeral
        cfg.httpCookieStorage = storage
        cfg.httpCookieAcceptPolicy = .always
        cfg.httpShouldSetCookies = true
        cfg.timeoutIntervalForRequest = 20
        self.session = URLSession(configuration: cfg, delegate: NoAutoAntispiderRedirectDelegate(), delegateQueue: nil)
    }

    public func disconnectAndPurge() {
        ChaoxingCredentialVault.purgeAllData()
        cachedBaseHTML = nil
        deadlineMemoryCache.removeAll()
        rebuildSession(restoreSavedCookies: false)
    }

    // MARK: - 1. 登录与持久化 Cookie 复用（减少重复登录风控）
    public func ensureAuthenticated(phone: String, password: String, isEnabled: Bool) async throws {
        guard isEnabled else { throw ChaoxingSyncError.featureDisabledByUser }

        // 先探测本地持久化 Cookie 是否仍然有效，有效则免登录直接复用！
        if let cookies = cookieStorage.cookies, !cookies.isEmpty {
            if let html = try? await performSafeGET(Self.baseURL, allowLoginRedirectCheck: false),
               !Self.isLoginPage(html: html, url: Self.baseURL) {
                self.cachedBaseHTML = html
                return
            }
        }

        let cleanPhone = phone.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleanPhone.isEmpty, !password.isEmpty else {
            throw ChaoxingSyncError.missingCredentials
        }

        guard let encPhone = Self.aes128CBCEncrypt(cleanPhone),
              let encPwd = Self.aes128CBCEncrypt(password),
              let url = URL(string: Self.loginURL) else {
            throw ChaoxingSyncError.loginFailed("本地加密参数初始化失败")
        }

        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")
        req.setValue("application/x-www-form-urlencoded; charset=UTF-8", forHTTPHeaderField: "Content-Type")

        let fields: [(String, String)] = [
            ("fid", "-1"),
            ("uname", encPhone),
            ("password", encPwd),
            ("refer", "https%3A%2F%2Fi.chaoxing.com"),
            ("t", "true"),
            ("forbidotherlogin", "0"),
            ("validate", ""),
            ("doubleFactorLogin", "0"),
            ("independentId", "0")
        ]
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+")
        let bodyStr = fields.map { k, v in
            "\(k)=\(v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v)"
        }.joined(separator: "&")
        req.httpBody = bodyStr.data(using: .utf8)

        let (data, resp) = try await session.data(for: req)
        if let http = resp as? HTTPURLResponse {
            try Self.checkAntiSpiderStatus(http: http, body: "")
        }

        guard let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            throw ChaoxingSyncError.loginFailed("服务器返回非 JSON 响应")
        }
        let ok = (json["status"] as? Bool) == true
        if !ok {
            let msg = (json["msg2"] as? String) ?? "账号密码错误或需要在官方学习通完成验证"
            throw ChaoxingSyncError.loginFailed(msg)
        }

        self.cachedBaseHTML = nil
        if let cookies = cookieStorage.cookies {
            ChaoxingCredentialVault.saveCookies(cookies)
        }
    }

    // MARK: - 2. 拉取学习通课程列表（自动优先勾选本学期课表中的课程）
    public func fetchEnrolledCourses(
        matchingSemesterCourseNames: Set<String>,
        onlySelectMatched: Bool,
        isEnabled: Bool
    ) async throws -> [ChaoxingCourseItem] {
        guard isEnabled else { throw ChaoxingSyncError.featureDisabledByUser }

        let baseHTML: String
        if let cached = cachedBaseHTML {
            baseHTML = cached
        } else {
            let fetched = try await performSafeGET(Self.baseURL)
            self.cachedBaseHTML = fetched
            baseHTML = fetched
        }

        guard let fid = Self.firstRegexCapture(#""fid"\s*:\s*"?(\d+)"?"#, in: baseHTML)
                ?? Self.firstRegexCapture(#"var\s+fid\s*=\s*['"]?(\d+)['"]?"#, in: baseHTML) else {
            throw ChaoxingSyncError.parseFailed("未能从个人主页解析学校 fid，登录态可能已失效")
        }

        let listURL = "\(Self.courseListURL)?courseType=1&courseFid=\(fid)&courseTeacherid=0&courseOrderBy=0"
        let html = try await performSafeGET(listURL)
        let rawCourses = Self.parseCoursesHTML(html)

        return rawCourses.map { item in
            let shouldSelect: Bool
            if onlySelectMatched && !matchingSemesterCourseNames.isEmpty {
                shouldSelect = matchingSemesterCourseNames.contains { semName in
                    item.name.localizedCaseInsensitiveContains(semName) || semName.localizedCaseInsensitiveContains(item.name)
                }
            } else {
                shouldSelect = true
            }
            var copy = item
            copy.isSelected = shouldSelect
            return copy
        }
    }

    // MARK: - 3. 按用户勾选的课程列表只读扫描作业及截止时间（含拟人延时与风控熔断）
    public func scanHomeworkDeadlines(
        for selectedCourses: [ChaoxingCourseItem],
        isEnabled: Bool,
        onProgress: @escaping @Sendable (String) async -> Void
    ) async throws -> [ChaoxingHomeworkDraft] {
        guard isEnabled else { throw ChaoxingSyncError.featureDisabledByUser }

        let elapsed = Date().timeIntervalSince(lastScanTime)
        if elapsed < Self.minScanIntervalSeconds {
            throw ChaoxingSyncError.cooldownActive(remainingSeconds: Int(ceil(Self.minScanIntervalSeconds - elapsed)))
        }
        lastScanTime = Date()

        let targets = selectedCourses.filter(\.isSelected)
        var allDrafts: [ChaoxingHomeworkDraft] = []
        let now = Date()

        for (idx, course) in targets.enumerated() {
            try Task.checkCancellation()
            await onProgress("正在读取 (\(idx + 1)/\(targets.count))：\(course.name)…")

            // 拟人随机轻微间隔（450ms ~ 750ms），避免并发突刺触发 9010 反爬
            if idx > 0 {
                let jitterMs = UInt64.random(in: 450...750)
                try await Task.sleep(nanoseconds: jitterMs * 1_000_000)
            }

            let middleURL = "\(Self.stuMiddleURL)?courseid=\(course.courseId)&clazzid=\(course.clazzId)&cpi=\(course.cpi)&ismooc2=1&v=2"
            let coursePageHTML = try await performSafeGET(middleURL)

            let workEnc = Self.extractHiddenInput(id: "workEnc", in: coursePageHTML)
            let openc = Self.extractHiddenInput(id: "openc", in: coursePageHTML)
            let stuEnc = Self.extractHiddenInput(id: "enc", in: coursePageHTML)
            // 某些课程未开放作业模块，直接友好跳过
            guard !workEnc.isEmpty else { continue }

            let ts = Int(Date().timeIntervalSince1970 * 1000)
            let wlURL = "\(Self.workListURL)?courseId=\(course.courseId)&classId=\(course.clazzId)&cpi=\(course.cpi)&ut=s&openc=\(openc)&enc=\(workEnc)&t=\(ts)&stuenc=\(stuEnc)&isdisplaytable=2"
            let workListHTML = try await performSafeGET(wlURL)
            if workListHTML.contains("没有此页面访问权限") {
                continue
            }

            let parsedItems = Self.parseWorkListHTML(workListHTML)
            for item in parsedItems {
                let pending = Self.isHomeworkPending(status: item.status)
                let workId = Self.extractQueryParam("workId", from: item.detailURL)
                    ?? Self.extractQueryParam("workid", from: item.detailURL)
                    ?? item.title
                let uniqueKey = "xxt_\(course.courseId)_\(course.clazzId)_\(workId)"

                var resolvedDeadline: Date?
                var rawDeadline: String?

                // 关键减负策略：仅对“未提交/待完成”的作业读取详情页截止时间；已交作业绝不多发请求！
                if pending, !item.detailURL.isEmpty, item.detailURL.hasPrefix("https://mooc1.chaoxing.com/") {
                    if let cached = deadlineMemoryCache[uniqueKey],
                       now.timeIntervalSince(cached.checkedAt) < 6 * 3600 {
                        resolvedDeadline = cached.deadline
                        rawDeadline = cached.raw
                    } else {
                        try await Task.sleep(nanoseconds: UInt64.random(in: 280...480) * 1_000_000)
                        if let detailHTML = try? await performSafeGET(item.detailURL) {
                            let dlStr = Self.parseDeadlineFromDetailHTML(detailHTML)
                            let dlDate = dlStr.flatMap { Self.resolveNearestYearDate($0, reference: now) }
                            rawDeadline = dlStr
                            resolvedDeadline = dlDate
                            deadlineMemoryCache[uniqueKey] = (dlDate, dlStr, now)
                        }
                    }
                }

                allDrafts.append(ChaoxingHomeworkDraft(
                    uniqueWorkKey: uniqueKey,
                    courseName: course.name,
                    title: item.title,
                    statusText: item.status.isEmpty ? (pending ? "未交" : "已交") : item.status,
                    isPending: pending,
                    deadlineDate: resolvedDeadline,
                    rawDeadlineText: rawDeadline,
                    isSelected: pending
                ))
            }
        }

        if let cookies = cookieStorage.cookies {
            ChaoxingCredentialVault.saveCookies(cookies)
        }

        // 排序：未交且有近期截止时间的排最前 -> 未交无截止时间 -> 已交
        return allDrafts.sorted { a, b in
            if a.isPending != b.isPending { return a.isPending && !b.isPending }
            switch (a.deadlineDate, b.deadlineDate) {
            case let (da?, db?): return da < db
            case (_?, nil): return true
            case (nil, _?): return false
            case (nil, nil): return a.courseName < b.courseName
            }
        }
    }

    // MARK: - 4. 将用户确认勾选的学习通作业同步写入 SwiftData TodoTask（支持幂等更新与已交自动销项）
    @MainActor
    public static func commitHomeworkDrafts(
        _ drafts: [ChaoxingHomeworkDraft],
        into context: ModelContext,
        currentSemester: Semester?,
        settings: AppSettingsStore
    ) throws -> (inserted: Int, updated: Int, autoCompleted: Int) {
        let allTasks = (try? context.fetch(FetchDescriptor<TodoTask>())) ?? []
        let courses = currentSemester?.courses ?? []

        var inserted = 0
        var updated = 0
        var autoCompleted = 0

        for draft in drafts {
            let marker = "[学习通ID:\(draft.uniqueWorkKey)]"
            let existing = allTasks.first {
                ($0.sourceNoticeSummary?.contains(marker) == true) || $0.details.contains(marker)
            }

            if !draft.isPending {
                // 若该作业之前已导入本地待办，而现在学习通上已经提交完成，按用户偏好自动勾选完成
                if settings.chaoxing.autoCompleteSubmittedTasks,
                   let existing, !existing.isCompleted {
                    existing.isCompleted = true
                    existing.completedAt = Date()
                    autoCompleted += 1
                }
                continue
            }

            guard draft.isSelected else { continue }

            let matchedCourse = courses.first {
                $0.name == draft.courseName ||
                $0.name.localizedCaseInsensitiveContains(draft.courseName) ||
                draft.courseName.localizedCaseInsensitiveContains($0.name)
            }

            if let existing {
                if let dl = draft.deadlineDate {
                    existing.dueDate = dl
                }
                if existing.linkedCourse == nil {
                    existing.linkedCourse = matchedCourse
                }
                updated += 1
            } else {
                let prio: TaskPriority
                if let dl = draft.deadlineDate, dl.timeIntervalSinceNow <= 48 * 3600 {
                    prio = .high
                } else {
                    prio = .medium
                }
                let task = TodoTask(
                    title: "【\(draft.courseName)】\(draft.title)",
                    details: "学习通状态：\(draft.statusText)" + (draft.rawDeadlineText.map { " · 截止：\($0)" } ?? ""),
                    dueDate: draft.deadlineDate,
                    isCompleted: false,
                    priority: prio,
                    sourceNoticeSummary: "来自超星学习通作业同步 \(marker)",
                    linkedCourse: matchedCourse
                )
                context.insert(task)
                inserted += 1
            }
        }

        settings.chaoxing.lastSyncedAt = Date()
        try context.save()
        BackupSnapshotService.shared.writeAutoSnapshot(context: context, settings: settings)
        return (inserted, updated, autoCompleted)
    }

    // MARK: - 网络与安全熔断底层

    private func performSafeGET(_ urlStr: String, allowLoginRedirectCheck: Bool = true) async throws -> String {
        guard let url = URL(string: urlStr) else {
            throw ChaoxingSyncError.parseFailed("URL 无效")
        }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue(Self.browserUA, forHTTPHeaderField: "User-Agent")

        let (data, resp) = try await session.data(for: req)
        let html = String(data: data, encoding: .utf8) ?? ""
        if let http = resp as? HTTPURLResponse {
            try Self.checkAntiSpiderStatus(http: http, body: html)
            if allowLoginRedirectCheck && Self.isLoginPage(html: html, url: http.url?.absoluteString ?? urlStr) {
                throw ChaoxingSyncError.loginFailed("会话已过期，请重新点击同步登录")
            }
        }
        return html
    }

    private static func checkAntiSpiderStatus(http: HTTPURLResponse, body: String) throws {
        let loc = http.value(forHTTPHeaderField: "Location") ?? ""
        let curURL = http.url?.absoluteString ?? ""
        if http.statusCode == 403 || http.statusCode == 429 {
            throw ChaoxingSyncError.antiSpiderCircuitBreak("HTTP \(http.statusCode) 访问频率受限")
        }
        if loc.localizedCaseInsensitiveContains("antispider")
            || loc.localizedCaseInsensitiveContains("captcha")
            || curURL.localizedCaseInsensitiveContains("antispider") {
            throw ChaoxingSyncError.antiSpiderCircuitBreak("检测到学习通反爬人机验证跳转")
        }
        let plain = stripHTML(body)
        if (plain.contains("9010") && plain.contains("验证码")) || plain.contains("访问验证") || plain.contains("访问过于频繁") {
            throw ChaoxingSyncError.antiSpiderCircuitBreak("页面提示访问过于频繁或要求验证码")
        }
    }

    private static func isLoginPage(html: String, url: String) -> Bool {
        url.contains("passport2.chaoxing.com/login") || html.contains("passport2.chaoxing.com/login") || html.contains("<title>用户登录</title>")
    }

    // MARK: - AES-128-CBC (u2oh6Vu^HWe4_AES) 与 HTML 纯函数解析

    private static func aes128CBCEncrypt(_ plaintext: String) -> String? {
        let keyStr = "u2oh6Vu^HWe4_AES"
        guard let keyData = keyStr.data(using: .utf8),
              let plainData = plaintext.data(using: .utf8) else { return nil }

        let bufSize = plainData.count + kCCBlockSizeAES128
        var buffer = [UInt8](repeating: 0, count: bufSize)
        var numEncrypted: size_t = 0

        let status = keyData.withUnsafeBytes { keyPtr in
            plainData.withUnsafeBytes { dataPtr in
                CCCrypt(
                    CCOperation(kCCEncrypt),
                    CCAlgorithm(kCCAlgorithmAES),
                    CCOptions(kCCOptionPKCS7Padding),
                    keyPtr.baseAddress,
                    kCCKeySizeAES128,
                    keyPtr.baseAddress, // IV 与 Key 相同
                    dataPtr.baseAddress,
                    plainData.count,
                    &buffer,
                    bufSize,
                    &numEncrypted
                )
            }
        }
        guard status == kCCSuccess else { return nil }
        return Data(buffer.prefix(numEncrypted)).base64EncodedString()
    }

    private static func parseCoursesHTML(_ html: String) -> [ChaoxingCourseItem] {
        var list: [ChaoxingCourseItem] = []
        var seen: Set<String> = []
        let pattern = #"stucoursemiddle\?courseid=(\d+)&clazzid=(\d+)&cpi=(\d+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let matches = regex.matches(in: html, range: NSRange(html.startIndex..., in: html))

        for m in matches where m.numberOfRanges >= 4 {
            guard let r1 = Range(m.range(at: 1), in: html),
                  let r2 = Range(m.range(at: 2), in: html),
                  let r3 = Range(m.range(at: 3), in: html),
                  let fullR = Range(m.range(at: 0), in: html) else { continue }
            let cid = String(html[r1])
            let clazz = String(html[r2])
            let cpi = String(html[r3])
            let key = "\(cid)_\(clazz)_\(cpi)"
            guard !seen.contains(key) else { continue }
            seen.insert(key)

            let endBound = html.index(fullR.upperBound, offsetBy: 2500, limitedBy: html.endIndex) ?? html.endIndex
            let seg = String(html[fullR.upperBound..<endBound])

            let rawName = firstRegexCapture(#"course-name[^>]*title="([^"]+)""#, in: seg) ?? "未命名课程"
            let rawTeacher = firstRegexCapture(#"<p class="line2 color3"[^>]*title="([^"]+)""#, in: seg) ?? ""

            list.append(ChaoxingCourseItem(
                name: decodeHTMLEntities(rawName),
                teacher: decodeHTMLEntities(rawTeacher),
                courseId: cid,
                clazzId: clazz,
                cpi: cpi
            ))
        }
        return list
    }

    private static func parseWorkListHTML(_ html: String) -> [(detailURL: String, title: String, status: String)] {
        let pattern = #"<li onclick="goTask\(this\);" data="([^"]+)"[\s\S]*?<p class="overHidden2 fl">([^<]+)</p>[\s\S]*?<p class="status fl">([^<]*)</p>"#
        guard let regex = try? NSRegularExpression(pattern: pattern) else { return [] }
        let matches = regex.matches(in: html, range: NSRange(html.startIndex..., in: html))

        var out: [(String, String, String)] = []
        for m in matches where m.numberOfRanges >= 4 {
            guard let r1 = Range(m.range(at: 1), in: html),
                  let r2 = Range(m.range(at: 2), in: html),
                  let r3 = Range(m.range(at: 3), in: html) else { continue }
            let urlRaw = (String(html[r1]).removingPercentEncoding ?? String(html[r1]))
                .replacingOccurrences(of: "&amp;", with: "&")
            if urlRaw.contains("/work/eval-list") { continue }
            let title = decodeHTMLEntities(String(html[r2]).trimmingCharacters(in: .whitespacesAndNewlines))
            let status = decodeHTMLEntities(String(html[r3]).trimmingCharacters(in: .whitespacesAndNewlines))
            out.append((urlRaw, title, status))
        }
        return out
    }

    private static func parseDeadlineFromDetailHTML(_ html: String) -> String? {
        let plain = stripHTML(html)
        let pattern = #"作答时间[:：]\s*(?:\d{4}-)?\d{1,2}-\d{1,2}\s+\d{1,2}:\d{2}\s*至\s*((?:\d{4}-)?\d{1,2}-\d{1,2}\s+\d{1,2}:\d{2})"#
        return firstRegexCapture(pattern, in: plain)
    }

    /// 兼容带年份 "2026-12-30 23:59" 与无年份跨年 "01-05 23:59"
    private static func resolveNearestYearDate(_ text: String, reference: Date) -> Date? {
        let s = text.trimmingCharacters(in: .whitespacesAndNewlines)
        let cal = Calendar.mondayFirst

        if let groups = firstRegexGroups(#"^(\d{4})-(\d{1,2})-(\d{1,2})\s+(\d{1,2}):(\d{2})$"#, in: s), groups.count == 5,
           let y = Int(groups[0]), let mo = Int(groups[1]), let d = Int(groups[2]),
           let hh = Int(groups[3]), let mm = Int(groups[4]) {
            return cal.date(from: DateComponents(year: y, month: mo, day: d, hour: hh, minute: mm))
        }

        if let groups = firstRegexGroups(#"^(\d{1,2})-(\d{1,2})\s+(\d{1,2}):(\d{2})$"#, in: s), groups.count == 4,
           let mo = Int(groups[0]), let d = Int(groups[1]),
           let hh = Int(groups[2]), let mm = Int(groups[3]) {
            let curYear = cal.component(.year, from: reference)
            let candidates = [curYear - 1, curYear, curYear + 1].compactMap { y in
                cal.date(from: DateComponents(year: y, month: mo, day: d, hour: hh, minute: mm))
            }
            return candidates.min { abs($0.timeIntervalSince(reference)) < abs($1.timeIntervalSince(reference)) }
        }
        return nil
    }

    private static func isHomeworkPending(status: String) -> Bool {
        let doneMarks = ["已完成", "已提交", "待批阅", "已批阅", "已批改"]
        return !doneMarks.contains { status.contains($0) }
    }

    private static func extractHiddenInput(id: String, in html: String) -> String {
        firstRegexCapture(#"id="\#(id)"[^>]*value="([^"]*)""#, in: html)
            ?? firstRegexCapture(#"value="([^"]*)"[^>]*id="\#(id)""#, in: html)
            ?? ""
    }

    private static func extractQueryParam(_ name: String, from urlStr: String) -> String? {
        URLComponents(string: urlStr)?.queryItems?.first(where: { $0.name == name })?.value
    }

    private static func stripHTML(_ s: String) -> String {
        let noScript = s.replacingOccurrences(of: #"<script[\s\S]*?</script>|<style[\s\S]*?</style>"#, with: " ", options: .regularExpression)
        let noTags = noScript.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
        return decodeHTMLEntities(noTags).replacingOccurrences(of: #"\s+"#, with: " ", options: .regularExpression)
    }

    private static func decodeHTMLEntities(_ s: String) -> String {
        s.replacingOccurrences(of: "&nbsp;", with: " ")
            .replacingOccurrences(of: "&amp;", with: "&")
            .replacingOccurrences(of: "&lt;", with: "<")
            .replacingOccurrences(of: "&gt;", with: ">")
            .replacingOccurrences(of: "&quot;", with: "\"")
            .replacingOccurrences(of: "&#39;", with: "'")
    }

    private static func firstRegexCapture(_ pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else { return nil }
        let idx = m.numberOfRanges > 1 ? 1 : 0
        guard let r = Range(m.range(at: idx), in: text) else { return nil }
        return String(text[r])
    }

    private static func firstRegexGroups(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let m = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              m.numberOfRanges > 1 else { return nil }
        var out: [String] = []
        for i in 1..<m.numberOfRanges {
            guard let r = Range(m.range(at: i), in: text) else { return nil }
            out.append(String(text[r]))
        }
        return out
    }
}

/// 拦截重定向到反爬页面的跳转，第一时间在客户端熔断停机，保护账号
private final class NoAutoAntispiderRedirectDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        let target = request.url?.absoluteString ?? ""
        if target.localizedCaseInsensitiveContains("antispider") || target.localizedCaseInsensitiveContains("captcha") {
            completionHandler(nil)
            return
        }
        completionHandler(request)
    }
}
