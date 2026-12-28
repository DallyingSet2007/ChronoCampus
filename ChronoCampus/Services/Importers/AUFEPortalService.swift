import Foundation
import Security
import CommonCrypto

// MARK: - 安徽财经大学（AUFE）教务直连服务
// 协议与加密实现参考开源项目 Sibuxiangx/LoveACE (Apache License 2.0)
// 支持校外免校园网直连（自动完成 Sangfor EasyConnect WebVPN + UAAP CAS 统一认证 + 教务课表/考试/培养方案拉取）

public struct AUFETermOption: Identifiable, Hashable, Codable, Sendable {
    public var id: String { termCode }
    public let termCode: String
    public let termName: String
    public let isCurrent: Bool
    public let startDateText: String?
    public let totalWeeks: Int

    public init(termCode: String, termName: String, isCurrent: Bool, startDateText: String? = nil, totalWeeks: Int = 18) {
        self.termCode = termCode
        self.termName = termName
        self.isCurrent = isCurrent
        self.startDateText = startDateText
        self.totalWeeks = totalWeeks
    }
}

public enum AUFELoginOutcome: Sendable {
    case authenticated(terms: [AUFETermOption])
    case captchaRequired(imageData: Data, message: String)
    case passwordChangeRequired(guidance: String)
    case cooldownActive(remainingSeconds: Int)
    case failed(message: String)
}

// MARK: - 登录失败冷却阶梯保护（防触发学校网关锁定账号）
public enum AUFELoginThrottle {
    private static let failuresPrefix = "cc.aufe.throttle.failures."
    private static let cooldownPrefix = "cc.aufe.throttle.until."

    public static func cooldownSeconds(afterFailures failures: Int) -> Int {
        switch failures {
        case ..<2: return 0
        case 2: return 30
        case 3: return 120
        default: return 600
        }
    }

    public static func recordFailure(for userId: String, now: Date = Date()) -> Date? {
        let defaults = UserDefaults.standard
        let failures = defaults.integer(forKey: failuresPrefix + userId) + 1
        let until = now.addingTimeInterval(TimeInterval(cooldownSeconds(afterFailures: failures)))
        defaults.set(failures, forKey: failuresPrefix + userId)
        defaults.set(until.timeIntervalSince1970, forKey: cooldownPrefix + userId)
        return until > now ? until : nil
    }

    public static func activeCooldown(for userId: String, now: Date = Date()) -> Date? {
        let until = UserDefaults.standard.double(forKey: cooldownPrefix + userId)
        return until > now.timeIntervalSince1970 ? Date(timeIntervalSince1970: until) : nil
    }

    public static func reset(for userId: String) {
        UserDefaults.standard.removeObject(forKey: failuresPrefix + userId)
        UserDefaults.standard.removeObject(forKey: cooldownPrefix + userId)
    }

    public static func remainingSeconds(until: Date, now: Date = Date()) -> Int {
        max(0, Int(ceil(until.timeIntervalSince(now))))
    }
}

// MARK: - 学号与教务密码 Keychain 存储
public enum AUFECredentialKeychain {
    private static let accountIdKey = "cc.aufe.savedStudentId"
    private static let fixedUUID = UUID(uuidString: "A0FE2026-0000-4000-8000-00000000A0FE")!

    public static var savedStudentId: String {
        get { UserDefaults.standard.string(forKey: accountIdKey) ?? "" }
        set { UserDefaults.standard.set(newValue, forKey: accountIdKey) }
    }

    public static func save(studentId: String, password: String) {
        savedStudentId = studentId
        KeychainHelper.saveAPIKey(password, for: fixedUUID)
    }

    public static func loadPassword() -> String {
        KeychainHelper.readAPIKey(for: fixedUUID) ?? ""
    }

    public static func clear() {
        UserDefaults.standard.removeObject(forKey: accountIdKey)
        KeychainHelper.deleteAPIKey(for: fixedUUID)
    }
}

// MARK: - 官方校历远程同步与内置兜底
public enum AUFESemesterCalendarFeed {
    public struct CalendarMeta: Codable, Sendable {
        public let code: String
        public let name: String
        public let start_date: String
        public let weeks: Int
    }

    private struct ManifestV2: Decodable {
        let schema_version: Int
        let semester: Section?
        struct Section: Decodable {
            let semesters: [CalendarMeta]
        }
    }

    private struct LegacyManifest: Decodable {
        let semesters: [CalendarMeta]
    }

    public static let builtinSemesters: [CalendarMeta] = [
        CalendarMeta(code: "2025-2026-2", name: "2025-2026学年第二学期", start_date: "2026-03-02", weeks: 18),
        CalendarMeta(code: "2026-2027-1", name: "2026-2027学年第一学期", start_date: "2026-08-31", weeks: 18),
        CalendarMeta(code: "2026-2027-2", name: "2026-2027学年第二学期", start_date: "2027-03-01", weeks: 18)
    ]

    public static func fetchLatestCalendarMap() async -> [String: CalendarMeta] {
        var map: [String: CalendarMeta] = [:]
        for item in builtinSemesters { map[item.code] = item }

        let urls = [
            "https://loveace.linota.cn/loveace/manifest_v2.json",
            "https://release.loveace.top/loveace/manifest_v2.json",
            "https://loveace-semsync.oss-cn-beijing.aliyuncs.com/loveace/semesters.json"
        ]

        for str in urls {
            guard let url = URL(string: str) else { continue }
            var req = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 6)
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            if let (data, resp) = try? await URLSession.shared.data(for: req),
               let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                if let v2 = try? JSONDecoder().decode(ManifestV2.self, from: data),
                   let list = v2.semester?.semesters, !list.isEmpty {
                    for s in list { map[s.code] = s }
                    return map
                }
                if let legacy = try? JSONDecoder().decode(LegacyManifest.self, from: data),
                   !legacy.semesters.isEmpty {
                    for s in legacy.semesters { map[s.code] = s }
                    return map
                }
            }
        }
        return map
    }
}

// MARK: - 安财教务直连会话 Actor
public actor AUFEPortalSession {
    public static let shared = AUFEPortalSession()

    private static let vpnBaseURL = "https://vpn2.aufe.edu.cn"
    private static let uaapLoginURL =
        "http://uaap-aufe-edu-cn.vpn2.aufe.edu.cn:8118/cas/login?service=http%3A%2F%2Fjwcxk2.aufe.edu.cn%2Fj_spring_cas_security_check"
    private static let jwcBaseURL = "http://jwcxk2-aufe-edu-cn.vpn2.aufe.edu.cn:8118"
    private static let userAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1"

    private struct ECAuthContext {
        let twfId: String
        let csrfCode: String
        let rsaKey: String
        let rsaExp: String
    }

    private struct PendingCaptcha {
        let studentId: String
        let password: String
        let auth: ECAuthContext
        let createdAt: Date
    }

    private var cookieStorage = HTTPCookieStorage()
    private var followSession: URLSession!
    private var noRedirectSession: URLSession!
    private var pendingCaptcha: PendingCaptcha?
    private var isAuthenticated = false

    private init() {
        rebuildSessions()
    }

    private func rebuildSessions() {
        let storage = HTTPCookieStorage()
        storage.cookieAcceptPolicy = .always
        self.cookieStorage = storage

        let cfg1 = URLSessionConfiguration.ephemeral
        cfg1.httpCookieStorage = storage
        cfg1.httpCookieAcceptPolicy = .always
        cfg1.httpShouldSetCookies = true
        cfg1.timeoutIntervalForRequest = 45

        let cfg2 = URLSessionConfiguration.ephemeral
        cfg2.httpCookieStorage = storage
        cfg2.httpCookieAcceptPolicy = .always
        cfg2.httpShouldSetCookies = true
        cfg2.timeoutIntervalForRequest = 45

        self.followSession = URLSession(configuration: cfg1, delegate: RedirectPolicyDelegate(follow: true), delegateQueue: nil)
        self.noRedirectSession = URLSession(configuration: cfg2, delegate: RedirectPolicyDelegate(follow: false), delegateQueue: nil)
        self.isAuthenticated = false
    }

    /// 登录安财 WebVPN + UAAP 教务系统并返回可选学期列表
    public func login(studentId: String, password: String, captchaCode: String? = nil) async -> AUFELoginOutcome {
        let uid = studentId.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !uid.isEmpty, !password.isEmpty else {
            return .failed(message: "请输入学号与统一身份认证密码")
        }

        if let until = AUFELoginThrottle.activeCooldown(for: uid) {
            return .cooldownActive(remainingSeconds: AUFELoginThrottle.remainingSeconds(until: until))
        }

        do {
            // 1. WebVPN EasyConnect 认证
            let ecOutcome: ECSubmitOutcome
            if let code = captchaCode, !code.isEmpty,
               let pending = pendingCaptcha,
               pending.studentId == uid,
               pending.password == password,
               Date().timeIntervalSince(pending.createdAt) <= 180 {
                self.pendingCaptcha = nil
                ecOutcome = try await submitEC(studentId: uid, password: password, auth: pending.auth, captchaCode: code)
            } else {
                rebuildSessions()
                self.pendingCaptcha = nil
                let (auth, requiresCaptcha) = try await fetchECAuthContext()
                if requiresCaptcha {
                    let img = try await downloadCaptchaImage(twfId: auth.twfId)
                    self.pendingCaptcha = PendingCaptcha(studentId: uid, password: password, auth: auth, createdAt: Date())
                    return .captchaRequired(imageData: img, message: "学校网关要求输入图形验证码")
                }
                ecOutcome = try await submitEC(studentId: uid, password: password, auth: auth, captchaCode: nil)
            }

            switch ecOutcome {
            case .success:
                break
            case .captchaRequired:
                let (auth, _) = try await fetchECAuthContext()
                let img = try await downloadCaptchaImage(twfId: auth.twfId)
                self.pendingCaptcha = PendingCaptcha(studentId: uid, password: password, auth: auth, createdAt: Date())
                return .captchaRequired(imageData: img, message: "学校网关要求输入图形验证码")
            case .captchaInvalid:
                _ = AUFELoginThrottle.recordFailure(for: uid)
                let (auth, _) = try await fetchECAuthContext()
                let img = try await downloadCaptchaImage(twfId: auth.twfId)
                self.pendingCaptcha = PendingCaptcha(studentId: uid, password: password, auth: auth, createdAt: Date())
                return .captchaRequired(imageData: img, message: "验证码错误，已为你刷新图片，请重新输入")
            case .invalidCredentials:
                _ = AUFELoginThrottle.recordFailure(for: uid)
                return .failed(message: "学号或密码错误（WebVPN 认证未通过）")
            case .unknown(let detail):
                return .failed(message: "校园网关登录异常：\(detail)")
            }

            // 2. UAAP CAS 统一认证并建立教务处 JWC Session
            let uaapOutcome = try await performUAAPLogin(studentId: uid, password: password)
            switch uaapOutcome {
            case .success:
                AUFELoginThrottle.reset(for: uid)
                self.isAuthenticated = true
                let terms = try await fetchTermsWithCalendarMeta()
                return .authenticated(terms: terms)
            case .passwordChangeRequired:
                return .passwordChangeRequired(
                    guidance: "学校统一身份认证要求修改初始/弱密码：请先用浏览器登录学校门户完成改密，再用新密码导入。"
                )
            case .invalidCredentials:
                _ = AUFELoginThrottle.recordFailure(for: uid)
                return .failed(message: "学号或统一身份认证密码错误")
            case .failed(let msg):
                return .failed(message: msg)
            }
        } catch {
            return .failed(message: "网络请求失败：\(error.localizedDescription)")
        }
    }

    public func refreshCaptcha(studentId: String, password: String) async -> AUFELoginOutcome {
        do {
            rebuildSessions()
            let (auth, _) = try await fetchECAuthContext()
            let img = try await downloadCaptchaImage(twfId: auth.twfId)
            self.pendingCaptcha = PendingCaptcha(studentId: studentId, password: password, auth: auth, createdAt: Date())
            return .captchaRequired(imageData: img, message: "验证码已刷新")
        } catch {
            return .failed(message: "刷新验证码失败：\(error.localizedDescription)")
        }
    }

    /// 拉取指定学期的完整个人课表 + 考试安排（含座位号）+ 培养方案专业年级
    public func fetchSchedulePayload(term: AUFETermOption, includeExams: Bool = true) async throws -> ImportedSchedulePayload {
        guard isAuthenticated else {
            throw NSError(domain: "AUFEPortal", code: 401, userInfo: [NSLocalizedDescriptionKey: "教务会话未登录或已过期，请重新登录"])
        }

        // 1. 提取动态课表路径
        let indexURL = "\(Self.jwcBaseURL)/student/courseSelect/calendarSemesterCurriculum/index"
        let (indexData, _) = try await get(indexURL, session: followSession)
        let indexHTML = String(data: indexData, encoding: .utf8) ?? ""
        guard let dynPath = Self.firstRegexCapture(
            pattern: #"/student/courseSelect/thisSemesterCurriculum/([A-Za-z0-9]+)/ajaxStudentSchedule"#,
            in: indexHTML
        ) else {
            throw NSError(domain: "AUFEPortal", code: 500, userInfo: [NSLocalizedDescriptionKey: "未能从教务页面提取动态路径，请重新登录后再试"])
        }

        // 2. 拉取学生个人课表 JSON
        let scheduleURL = "\(Self.jwcBaseURL)/student/courseSelect/thisSemesterCurriculum/\(dynPath)/ajaxStudentSchedule/past/callback"
        let (schedData, _) = try await postForm(
            scheduleURL,
            fields: ["planCode": term.termCode],
            headers: [
                "Referer": indexURL,
                "X-Requested-With": "XMLHttpRequest",
                "Accept": "application/json, text/javascript, */*; q=0.01"
            ],
            session: followSession
        )

        guard let json = try JSONSerialization.jsonObject(with: schedData) as? [String: Any] else {
            throw NSError(domain: "AUFEPortal", code: 500, userInfo: [NSLocalizedDescriptionKey: "教务课表 JSON 解析失败"])
        }
        if let errMsg = json["errorMessage"] as? String, !errMsg.isEmpty {
            throw NSError(domain: "AUFEPortal", code: 500, userInfo: [NSLocalizedDescriptionKey: "教务系统返回：\(errMsg)"])
        }

        var drafts: [ImportedCourseDraft] = []
        let dateList = json["dateList"] as? [[String: Any]] ?? []
        for dateInfo in dateList {
            let courseList = dateInfo["selectCourseList"] as? [[String: Any]] ?? []
            for cObj in courseList {
                let rawCourseName = (cObj["courseName"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                let unit = Self.doubleVal(cObj["unit"]) ?? 2.0
                let teacher = (cObj["attendClassTeacher"] as? String ?? "")
                    .replacingOccurrences(of: "*", with: "")
                    .trimmingCharacters(in: .whitespacesAndNewlines)
                let props = [cObj["coursePropertiesName"] as? String, cObj["examTypeName"] as? String]
                    .compactMap { $0?.trimmingCharacters(in: .whitespacesAndNewlines) }
                    .filter { !$0.isEmpty }
                    .joined(separator: " · ")

                let timePlaces = cObj["timeAndPlaceList"] as? [[String: Any]] ?? []
                for tp in timePlaces {
                    let classWeekBitmap = tp["classWeek"] as? String ?? ""
                    let weekday = Self.intVal(tp["classDay"]) ?? 1
                    let startSession = Self.intVal(tp["classSessions"]) ?? 1
                    let duration = max(1, Self.intVal(tp["continuingSession"]) ?? 2)
                    let endSession = startSession + duration - 1

                    let building = (tp["teachingBuildingName"] as? String ?? "").trimmingCharacters(in: .whitespaces)
                    let room = (tp["classroomName"] as? String ?? "").trimmingCharacters(in: .whitespaces)
                    let campus = (tp["campusName"] as? String ?? "").trimmingCharacters(in: .whitespaces)
                    let location = [building, room].filter { !$0.isEmpty }.joined(separator: "")
                    let fullLocation = location.isEmpty ? campus : location

                    let weeks = Self.parseWeekBitmap(classWeekBitmap, fallbackTotalWeeks: term.totalWeeks)
                    let subName = (tp["coureName"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    let finalName = rawCourseName.isEmpty ? subName : rawCourseName
                    guard !finalName.isEmpty else { continue }

                    drafts.append(ImportedCourseDraft(
                        courseName: finalName,
                        teacher: teacher,
                        location: fullLocation,
                        weekday: weekday,
                        startPeriod: startSession,
                        endPeriod: endSession,
                        weeks: weeks,
                        credit: unit,
                        remark: props
                    ))
                }
            }
        }

        // 3. 可选拉取考试安排（含座位号）与培养方案（自动识别年级与专业）
        let examDrafts = includeExams ? (await fetchExamsBestEffort(termCode: term.termCode)) : []
        let (major, grade) = await fetchTrainingPlanBestEffort()

        let startMonday: Date? = term.startDateText.flatMap { Self.parseISODate($0) }

        return ImportedSchedulePayload(
            sourceName: "安徽财经大学教务系统直连",
            semesterCode: term.termCode,
            semesterName: term.termName,
            firstWeekMonday: startMonday,
            totalWeeks: term.totalWeeks,
            recommendedSlots: PeriodSlot.aufeOfficialSlots(),
            courses: drafts,
            exams: examDrafts,
            detectedMajor: major,
            detectedGrade: grade,
            detectedUniversity: "安徽财经大学"
        )
    }

    // MARK: - 内部认证与解析细节

    private enum ECSubmitOutcome {
        case success
        case captchaRequired
        case captchaInvalid
        case invalidCredentials
        case unknown(String)
    }

    private enum UAAPOutcome {
        case success
        case passwordChangeRequired
        case invalidCredentials
        case failed(String)
    }

    private func fetchECAuthContext() async throws -> (ECAuthContext, Bool) {
        let (data, _) = try await get("\(Self.vpnBaseURL)/por/login_auth.csp?apiversion=1", session: followSession)
        let body = String(data: data, encoding: .utf8) ?? ""
        guard let twfId = Self.firstRegexCapture(pattern: "(?<=<TwfID>).+?(?=</TwfID>)", in: body),
              let rsaKey = Self.firstRegexCapture(pattern: "(?<=<RSA_ENCRYPT_KEY>).+?(?=</RSA_ENCRYPT_KEY>)", in: body),
              let rsaExp = Self.firstRegexCapture(pattern: "(?<=<RSA_ENCRYPT_EXP>).+?(?=</RSA_ENCRYPT_EXP>)", in: body),
              let csrf = Self.firstRegexCapture(pattern: "(?<=<CSRF_RAND_CODE>).+?(?=</CSRF_RAND_CODE>)", in: body) else {
            throw NSError(domain: "AUFEPortal", code: -1, userInfo: [NSLocalizedDescriptionKey: "未获取到校园网关加密参数"])
        }
        let needCaptcha = body.contains("<RndImg>1</RndImg>")
        return (ECAuthContext(twfId: twfId, csrfCode: csrf, rsaKey: rsaKey, rsaExp: rsaExp), needCaptcha)
    }

    private func downloadCaptchaImage(twfId: String) async throws -> Data {
        let (data, _) = try await get(
            "\(Self.vpnBaseURL)/por/rand_code.csp",
            headers: ["Cookie": "TWFID=\(twfId)"],
            session: followSession
        )
        guard !data.isEmpty else {
            throw NSError(domain: "AUFEPortal", code: -2, userInfo: [NSLocalizedDescriptionKey: "验证码图片为空"])
        }
        return data
    }

    private func submitEC(studentId: String, password: String, auth: ECAuthContext, captchaCode: String?) async throws -> ECSubmitOutcome {
        let encrypted = AUFECrypto.rsaEncrypt(
            plaintext: "\(password)_\(auth.csrfCode)",
            modulusHex: auth.rsaKey,
            exponentStr: auth.rsaExp
        )
        let (data, _) = try await postForm(
            "\(Self.vpnBaseURL)/por/login_psw.csp?anti_replay=1&encrypt=1&type=cs",
            fields: [
                "svpn_rand_code": captchaCode ?? "",
                "mitm": "",
                "svpn_req_randcode": auth.csrfCode,
                "svpn_name": studentId,
                "svpn_password": encrypted
            ],
            headers: ["Cookie": "TWFID=\(auth.twfId)"],
            session: followSession
        )
        let body = String(data: data, encoding: .utf8) ?? ""
        if body.contains("<Result>1</Result>") {
            setCookie(name: "TWFID", value: auth.twfId, domain: ".vpn2.aufe.edu.cn")
            return .success
        }
        let captchaChallenge = body.contains("20023") || body.contains("CAPTCHA required") || body.contains("characters are incorrect")
        let maybeAttacked = body.contains("20041") || body.contains("maybe attacked")
        if captchaChallenge || maybeAttacked {
            return (captchaCode != nil && captchaChallenge) ? .captchaInvalid : .captchaRequired
        }
        if body.contains("Invalid username or password!") || body.contains("20004") {
            return .invalidCredentials
        }
        return .unknown("网关响应 \(body.count) 字节")
    }

    private func performUAAPLogin(studentId: String, password: String) async throws -> UAAPOutcome {
        let (casData, casResp) = try await get(Self.uaapLoginURL, session: followSession)
        let casHTML = String(data: casData, encoding: .utf8) ?? ""
        guard let lt = Self.firstRegexCapture(pattern: #"name="lt"\s+value="([^"]+)""#, in: casHTML),
              let execution = Self.firstRegexCapture(pattern: #"name="execution"\s+value="([^"]+)""#, in: casHTML) else {
            return .failed("未能解析统一身份认证 CAS 页面参数")
        }

        let encryptedPwd = AUFECrypto.des3Encrypt(plaintext: password, key: lt)
        let postURL = Self.extractFormAction(in: casHTML, baseURL: casResp.url) ?? casResp.url?.absoluteString ?? Self.uaapLoginURL

        let (loginData, loginResp) = try await postForm(
            postURL,
            fields: [
                "username": studentId,
                "password": encryptedPwd,
                "lt": lt,
                "execution": execution,
                "_eventId": "submit",
                "submit": "LOGIN"
            ],
            session: noRedirectSession
        )
        let loginBody = String(data: loginData, encoding: .utf8) ?? ""
        let redirectLocation = loginResp.value(forHTTPHeaderField: "Location")
        let checkURL = redirectLocation ?? loginResp.url?.absoluteString ?? ""

        if checkURL.contains("/mng/acp/completeInfo/password") {
            return .passwordChangeRequired
        }
        if loginBody.contains("Invalid username or password")
            || loginBody.contains("用户名或密码错误")
            || loginBody.contains("密码输入错误")
            || loginBody.contains("errorMsg") {
            return .invalidCredentials
        }
        if let redirectLocation,
           redirectLocation.contains("ticket="),
           let proxied = Self.proxiedJwcURL(from: redirectLocation),
           try await followJwcCallback(from: proxied) {
            return .success
        }
        return .failed("教务系统票据校验未通过（HTTP \(loginResp.statusCode)）")
    }

    private func followJwcCallback(from startURL: String) async throws -> Bool {
        var current = startURL
        for _ in 0..<8 {
            let (data, resp) = try await get(current, session: noRedirectSession)
            if (301...308).contains(resp.statusCode),
               let loc = resp.value(forHTTPHeaderField: "Location") {
                let base = resp.url ?? URL(string: current)
                guard let resolved = (base != nil ? URL(string: loc, relativeTo: base)?.absoluteString : URL(string: loc)?.absoluteString) else {
                    return false
                }
                current = Self.proxiedJwcURL(from: resolved) ?? resolved
            } else {
                return resp.statusCode == 200 && !data.isEmpty
            }
        }
        return false
    }

    private func fetchTermsWithCalendarMeta() async throws -> [AUFETermOption] {
        let calMap = await AUFESemesterCalendarFeed.fetchLatestCalendarMap()
        let url = "\(Self.jwcBaseURL)/student/courseSelect/calendarSemesterCurriculum/index"
        let (data, _) = try await get(url, session: followSession)
        let html = String(data: data, encoding: .utf8) ?? ""

        var options: [AUFETermOption] = []
        if let selectBlock = Self.firstRegexCapture(
            pattern: #"<select[^>]*id=["']planCode["'][^>]*>([\s\S]*?)</select>"#,
            in: html
        ) {
            let optPattern = #"(<option[^>]*value=["']([^"']+)["'][^>]*>)([\s\S]*?)</option>"#
            if let regex = try? NSRegularExpression(pattern: optPattern, options: .caseInsensitive) {
                let matches = regex.matches(in: selectBlock, range: NSRange(selectBlock.startIndex..., in: selectBlock))
                for m in matches where m.numberOfRanges >= 4 {
                    guard let tagR = Range(m.range(at: 1), in: selectBlock),
                          let valR = Range(m.range(at: 2), in: selectBlock),
                          let txtR = Range(m.range(at: 3), in: selectBlock) else { continue }
                    let openTag = String(selectBlock[tagR])
                    let code = String(selectBlock[valR]).trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !code.isEmpty else { continue }
                    let rawText = Self.stripHTMLTags(String(selectBlock[txtR]))
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                    let isSelected = openTag.lowercased().contains("selected") || rawText.contains("当前")
                    let meta = calMap[code]
                    let prettyName = meta?.name ?? rawText
                        .replacingOccurrences(of: "秋", with: "第一学期")
                        .replacingOccurrences(of: "春", with: "第二学期")
                    options.append(AUFETermOption(
                        termCode: code,
                        termName: prettyName,
                        isCurrent: isSelected,
                        startDateText: meta?.start_date,
                        totalWeeks: meta?.weeks ?? 18
                    ))
                }
            }
        }

        if options.isEmpty {
            // 若页面未解析出下拉框，回退校历列表
            return AUFESemesterCalendarFeed.builtinSemesters.reversed().enumerated().map { idx, item in
                AUFETermOption(
                    termCode: item.code,
                    termName: item.name,
                    isCurrent: idx == 0,
                    startDateText: item.start_date,
                    totalWeeks: item.weeks
                )
            }
        }

        if !options.contains(where: \.isCurrent), !options.isEmpty {
            let first = options[0]
            options[0] = AUFETermOption(
                termCode: first.termCode,
                termName: first.termName,
                isCurrent: true,
                startDateText: first.startDateText,
                totalWeeks: first.totalWeeks
            )
        }
        return options
    }

    private func fetchExamsBestEffort(termCode: String) async -> [ImportedExamDraft] {
        var results: [ImportedExamDraft] = []
        let now = Date()
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        let startDate = df.string(from: now)
        let year = Calendar.mondayFirst.component(.year, from: now)
        let endDate = termCode.hasSuffix("1") ? "\(year + 1)-03-30" : "\(year)-09-30"

        // 1. 预取考场座位号 HTML
        var seatMap: [String: String] = [:]
        if let (preData, _) = try? await get("\(Self.jwcBaseURL)/student/examinationManagement/examPlan/index", session: followSession),
           let preHTML = String(data: preData, encoding: .utf8) {
            seatMap = Self.parseSeatMapFromHTML(preHTML)
        }

        // 2. 校统考 JSON
        let ts = Int(Date().timeIntervalSince1970 * 1000)
        let detailURL = "\(Self.jwcBaseURL)/student/examinationManagement/examPlan/detail?start=\(startDate)&end=\(endDate)&_=\(ts)"
        if let (examData, _) = try? await get(
            detailURL,
            headers: ["Accept": "application/json, text/javascript, */*; q=0.01", "X-Requested-With": "XMLHttpRequest"],
            session: followSession
        ),
           let arr = (try? JSONSerialization.jsonObject(with: examData)) as? [[String: Any]] {
            for obj in arr {
                guard let title = obj["title"] as? String else { continue }
                let lines = title.split(separator: "\n").map { $0.trimmingCharacters(in: .whitespaces) }
                let courseName = lines.first ?? ""
                guard !courseName.isEmpty else { continue }
                let dateStr = obj["start"] as? String ?? ""
                let timeStr = lines.count > 1 ? lines[1] : ""
                let locStr = lines.count > 2 ? lines.dropFirst(2).joined(separator: " ") : ""
                let seat = seatMap[courseName] ?? ""
                results.append(ImportedExamDraft(
                    courseName: courseName,
                    examDateText: dateStr,
                    examTimeText: timeStr,
                    location: locStr,
                    seatNumber: seat,
                    examType: "校统考"
                ))
            }
        }

        // 3. 其他考试安排 JSON
        let otherURL = "\(Self.jwcBaseURL)/student/examinationManagement/othersExamPlan/queryScores?sf_request_type=ajax"
        if let (otherData, _) = try? await postForm(
            otherURL,
            fields: ["zxjxjhh": termCode, "tab": "0", "pageNum": "1", "pageSize": "30"],
            session: followSession
        ),
           let json = (try? JSONSerialization.jsonObject(with: otherData)) as? [String: Any] {
            let records: [Any] = (json["records"] as? [Any])
                ?? ((json["list"] as? [String: Any])?["records"] as? [Any])
                ?? []
            for rec in records {
                if let obj = rec as? [String: Any] {
                    let cname = Self.strVal(obj["KCM"])
                    let rawDate = Self.strVal(obj["KSRQ"])
                    let rawTime = Self.strVal(obj["KSSJ"])
                    guard !cname.isEmpty, !rawDate.isEmpty else { continue }
                    results.append(ImportedExamDraft(
                        courseName: cname,
                        examDateText: Self.normalizeExamDate(rawDate, termCode: termCode) ?? rawDate,
                        examTimeText: rawTime,
                        location: Self.strVal(obj["KSDD"]),
                        seatNumber: "",
                        examType: "院系/其他考试",
                        note: Self.strVal(obj["BZ"])
                    ))
                } else if let arr = rec as? [Any], arr.count >= 8 {
                    let cname = Self.strVal(arr[2])
                    let rawDate = Self.strVal(arr[4])
                    guard !cname.isEmpty, !rawDate.isEmpty else { continue }
                    results.append(ImportedExamDraft(
                        courseName: cname,
                        examDateText: Self.normalizeExamDate(rawDate, termCode: termCode) ?? rawDate,
                        examTimeText: Self.strVal(arr[5]),
                        location: Self.strVal(arr[6]),
                        seatNumber: "",
                        examType: "院系/其他考试",
                        note: Self.strVal(arr[7])
                    ))
                }
            }
        }
        return results
    }

    private func fetchTrainingPlanBestEffort() async -> (major: String?, grade: String?) {
        let url = "\(Self.jwcBaseURL)/main/showPyfaInfo?sf_request_type=ajax"
        guard let (data, _) = try? await get(url, session: followSession),
              let json = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any],
              let list = json["data"] as? [[Any]],
              let planName = list.first?.first as? String else {
            return (nil, nil)
        }
        let grade = Self.firstRegexCapture(pattern: #"(\d{4})级"#, in: planName)
        let major = planName
            .replacingOccurrences(of: #"\d{4}级"#, with: "", options: .regularExpression)
            .replacingOccurrences(of: "本科培养方案", with: "")
            .replacingOccurrences(of: "培养方案", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return (major.isEmpty ? nil : major, grade)
    }

    // MARK: - 网络底层辅助

    private func get(
        _ urlStr: String,
        headers: [String: String] = [:],
        session: URLSession
    ) async throws -> (Data, HTTPURLResponse) {
        guard let url = URL(string: urlStr) else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.httpMethod = "GET"
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }

    private func postForm(
        _ urlStr: String,
        fields: [String: String],
        headers: [String: String] = [:],
        session: URLSession
    ) async throws -> (Data, HTTPURLResponse) {
        guard let url = URL(string: urlStr) else { throw URLError(.badURL) }
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }

        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+")
        let bodyStr = fields.map { k, v in
            let ek = k.addingPercentEncoding(withAllowedCharacters: allowed) ?? k
            let ev = v.addingPercentEncoding(withAllowedCharacters: allowed) ?? v
            return "\(ek)=\(ev)"
        }.joined(separator: "&")
        req.httpBody = bodyStr.data(using: .utf8)

        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse else { throw URLError(.badServerResponse) }
        return (data, http)
    }

    private func setCookie(name: String, value: String, domain: String) {
        let props: [HTTPCookiePropertyKey: Any] = [
            .name: name,
            .value: value,
            .domain: domain,
            .path: "/",
            .expires: Date.distantFuture
        ]
        if let cookie = HTTPCookie(properties: props) {
            cookieStorage.setCookie(cookie)
        }
    }

    // MARK: - 纯函数工具

    private static func parseWeekBitmap(_ bitmap: String, fallbackTotalWeeks: Int) -> [Int] {
        var weeks: [Int] = []
        for (idx, ch) in bitmap.enumerated() where ch == "1" {
            weeks.append(idx + 1)
        }
        return weeks.isEmpty ? Array(1...max(1, fallbackTotalWeeks)) : weeks
    }

    private static func proxiedJwcURL(from redirectURL: String) -> String? {
        guard var comps = URLComponents(string: redirectURL),
              comps.host?.contains("jwcxk2") == true else { return nil }
        comps.scheme = "http"
        comps.host = "jwcxk2-aufe-edu-cn.vpn2.aufe.edu.cn"
        comps.port = 8118
        return comps.url?.absoluteString
    }

    private static func extractFormAction(in html: String, baseURL: URL?) -> String? {
        guard let action = firstRegexCapture(pattern: #"<form\b[^>]*\baction=["']([^"']+)["']"#, in: html) else {
            return nil
        }
        if let baseURL, let resolved = URL(string: action, relativeTo: baseURL)?.absoluteString {
            return resolved
        }
        return URL(string: action)?.absoluteString
    }

    private static func parseSeatMapFromHTML(_ html: String) -> [String: String] {
        var map: [String: String] = [:]
        let pattern = #"widget-title[^>]*>([\s\S]*?)</h5>[\s\S]*?widget-main[^>]*>([\s\S]*?)</div>"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: .caseInsensitive) else { return map }
        let matches = regex.matches(in: html, range: NSRange(html.startIndex..., in: html))
        for m in matches where m.numberOfRanges >= 3 {
            guard let r1 = Range(m.range(at: 1), in: html),
                  let r2 = Range(m.range(at: 2), in: html) else { continue }
            let rawTitle = stripHTMLTags(String(html[r1])).trimmingCharacters(in: .whitespacesAndNewlines)
            let courseName = firstRegexCapture(pattern: #"[）)](.+)$"#, in: rawTitle)?.trimmingCharacters(in: .whitespaces) ?? rawTitle
            let mainText = stripHTMLTags(String(html[r2])).trimmingCharacters(in: .whitespacesAndNewlines)
            if let seat = firstRegexCapture(pattern: #"座位号[：:]\s*([^\s准]+)"#, in: mainText), !seat.isEmpty {
                map[courseName] = seat
            }
        }
        return map
    }

    private static func normalizeExamDate(_ raw: String, termCode: String) -> String? {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        for (idx, ch) in "０１２３４５６７８９".enumerated() {
            text = text.replacingOccurrences(of: String(ch), with: String(idx))
        }
        if let full = firstRegexGroups(pattern: #"^(\d{4})\D+(\d{1,2})\D+(\d{1,2})"#, in: text), full.count == 3,
           let y = Int(full[0]), let m = Int(full[1]), let d = Int(full[2]) {
            return String(format: "%04d-%02d-%02d", y, m, d)
        }
        if let short = firstRegexGroups(pattern: #"^(\d{1,2})\D+(\d{1,2})"#, in: text), short.count == 2,
           let m = Int(short[0]), let d = Int(short[1]) {
            let years = termCode.split(separator: "-").compactMap { Int($0) }
            if years.count >= 2 {
                let y = m >= 9 ? years[0] : years[1]
                return String(format: "%04d-%02d-%02d", y, m, d)
            }
        }
        return nil
    }

    private static func parseISODate(_ str: String) -> Date? {
        let parts = str.prefix(10).split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return Calendar.mondayFirst.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    private static func stripHTMLTags(_ s: String) -> String {
        s.replacingOccurrences(of: #"<[^>]+>"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: "&nbsp;", with: " ")
    }

    private static func firstRegexCapture(pattern: String, in text: String) -> String? {
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) else {
            return nil
        }
        let groupIdx = match.numberOfRanges > 1 ? 1 : 0
        guard let range = Range(match.range(at: groupIdx), in: text) else { return nil }
        return String(text[range])
    }

    private static func firstRegexGroups(pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              match.numberOfRanges > 1 else { return nil }
        var groups: [String] = []
        for idx in 1..<match.numberOfRanges {
            guard let r = Range(match.range(at: idx), in: text) else { return nil }
            groups.append(String(text[r]))
        }
        return groups
    }

    private static func strVal(_ v: Any?) -> String {
        guard let v, !(v is NSNull) else { return "" }
        let s = String(describing: v)
        return s == "<null>" ? "" : s.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private static func intVal(_ v: Any?) -> Int? {
        if let i = v as? Int { return i }
        if let d = v as? Double { return Int(d) }
        if let s = v as? String { return Int(s) }
        return nil
    }

    private static func doubleVal(_ v: Any?) -> Double? {
        if let d = v as? Double { return d }
        if let i = v as? Int { return Double(i) }
        if let s = v as? String { return Double(s) }
        return nil
    }
}

private final class RedirectPolicyDelegate: NSObject, URLSessionTaskDelegate, Sendable {
    let follow: Bool
    init(follow: Bool) { self.follow = follow }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping (URLRequest?) -> Void
    ) {
        completionHandler(follow ? request : nil)
    }
}

// MARK: - WebVPN RSA 与 UAAP 3DES 原生加密辅助
private enum AUFECrypto {
    static func rsaEncrypt(plaintext: String, modulusHex: String, exponentStr: String) -> String {
        guard let plainData = plaintext.data(using: .utf8),
              let modulusData = hexToData(modulusHex),
              let exponent = UInt32(exponentStr) else { return "" }

        var expBytes = withUnsafeBytes(of: exponent.bigEndian) { Array($0) }
        while expBytes.first == 0 && expBytes.count > 1 { expBytes.removeFirst() }
        let keyData = buildDERPublicKey(modulus: modulusData, exponent: Data(expBytes))

        let attributes: [String: Any] = [
            kSecAttrKeyType as String: kSecAttrKeyTypeRSA,
            kSecAttrKeyClass as String: kSecAttrKeyClassPublic,
            kSecAttrKeySizeInBits as String: modulusData.count * 8
        ]
        var error: Unmanaged<CFError>?
        guard let secKey = SecKeyCreateWithData(keyData as CFData, attributes as CFDictionary, &error),
              let encrypted = SecKeyCreateEncryptedData(secKey, .rsaEncryptionPKCS1, plainData as CFData, &error) else {
            return ""
        }
        return (encrypted as Data).map { String(format: "%02x", $0) }.joined()
    }

    static func des3Encrypt(plaintext: String, key: String) -> String {
        guard let plainData = plaintext.data(using: .utf8) else { return "" }
        var keyBytes = Array(key.utf8)
        if keyBytes.count > 8 { keyBytes = Array(keyBytes.prefix(8)) }
        while keyBytes.count < 8 { keyBytes.append(0) }

        var tripleKey = [UInt8](repeating: 0, count: 24)
        for i in 0..<8 {
            tripleKey[i] = keyBytes[i]
            tripleKey[i + 8] = keyBytes[i]
            tripleKey[i + 16] = keyBytes[i]
        }

        let bufferSize = plainData.count + kCCBlockSize3DES
        var buffer = [UInt8](repeating: 0, count: bufferSize)
        var encryptedCount: size_t = 0

        let status = plainData.withUnsafeBytes { rawBuf in
            CCCrypt(
                CCOperation(kCCEncrypt),
                CCAlgorithm(kCCAlgorithm3DES),
                CCOptions(kCCOptionPKCS7Padding | kCCOptionECBMode),
                tripleKey,
                kCCKeySize3DES,
                nil,
                rawBuf.baseAddress,
                plainData.count,
                &buffer,
                bufferSize,
                &encryptedCount
            )
        }
        guard status == kCCSuccess else { return "" }
        return Data(buffer.prefix(encryptedCount)).base64EncodedString()
    }

    private static func hexToData(_ hex: String) -> Data? {
        var data = Data()
        var idx = hex.startIndex
        while idx < hex.endIndex {
            let next = hex.index(idx, offsetBy: 2, limitedBy: hex.endIndex) ?? hex.endIndex
            guard next != idx, let byte = UInt8(hex[idx..<next], radix: 16) else { return nil }
            data.append(byte)
            idx = next
        }
        return data
    }

    private static func buildDERPublicKey(modulus: Data, exponent: Data) -> Data {
        var modBytes = modulus
        if let first = modBytes.first, first >= 0x80 { modBytes.insert(0x00, at: 0) }
        var expBytes = exponent
        if let first = expBytes.first, first >= 0x80 { expBytes.insert(0x00, at: 0) }

        let seq = derSequence(derInteger(modBytes) + derInteger(expBytes))
        let bitString = Data([0x03]) + derLength(seq.count + 1) + Data([0x00]) + seq
        let oid: [UInt8] = [0x30, 0x0D, 0x06, 0x09, 0x2A, 0x86, 0x48, 0x86, 0xF7, 0x0D, 0x01, 0x01, 0x01, 0x05, 0x00]
        return derSequence(Data(oid) + bitString)
    }

    private static func derInteger(_ data: Data) -> Data { Data([0x02]) + derLength(data.count) + data }
    private static func derSequence(_ data: Data) -> Data { Data([0x30]) + derLength(data.count) + data }
    private static func derLength(_ len: Int) -> Data {
        if len < 0x80 { return Data([UInt8(len)]) }
        if len < 0x100 { return Data([0x81, UInt8(len)]) }
        return Data([0x82, UInt8(len >> 8), UInt8(len & 0xFF)])
    }
}
