import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import '../../models/academic_models.dart';
import '../crypto_vault.dart';
import 'import_models.dart';

// MARK: - 安徽财经大学（AUFE）教务直连服务 (纯 Dart 跨平台实现)
// 协议与加密实现参考开源项目 Sibuxiangx/LoveACE (Apache License 2.0)

class AufeTermOption {
  final String termCode;
  final String termName;
  final bool isCurrent;
  final String? startDateText;
  final int totalWeeks;

  const AufeTermOption({
    required this.termCode,
    required this.termName,
    required this.isCurrent,
    this.startDateText,
    this.totalWeeks = 18,
  });
}

sealed class AufeLoginOutcome {}

class AufeLoginSuccess extends AufeLoginOutcome {
  final List<AufeTermOption> terms;
  AufeLoginSuccess(this.terms);
}

class AufeLoginCaptchaRequired extends AufeLoginOutcome {
  final Uint8List imageBytes;
  final String message;
  AufeLoginCaptchaRequired(this.imageBytes, this.message);
}

class AufeLoginPasswordChangeRequired extends AufeLoginOutcome {
  final String guidance;
  AufeLoginPasswordChangeRequired(this.guidance);
}

class AufeLoginFailed extends AufeLoginOutcome {
  final String message;
  AufeLoginFailed(this.message);
}

/// 内存级跨子域 Cookie 管理器（兼容 Android / iOS / HarmonyOS）
class SimpleCookieJar {
  final Map<String, String> _cookies = {};

  void setCookie(String name, String value) {
    _cookies[name] = value;
  }

  void absorbFromResponse(HttpClientResponse response) {
    for (final c in response.cookies) {
      _cookies[c.name] = c.value;
    }
    final rawSet = response.headers[HttpHeaders.setCookieHeader] ?? [];
    for (final line in rawSet) {
      final firstPair = line.split(';').first;
      final eq = firstPair.indexOf('=');
      if (eq > 0) {
        final k = firstPair.substring(0, eq).trim();
        final v = firstPair.substring(eq + 1).trim();
        if (k.isNotEmpty) _cookies[k] = v;
      }
    }
  }

  String get cookieHeader =>
      _cookies.entries.map((e) => '${e.key}=${e.value}').join('; ');

  Map<String, String> toMap() => Map<String, String>.from(_cookies);

  void loadFromMap(Map<String, String> map) {
    _cookies
      ..clear()
      ..addAll(map);
  }

  void clear() => _cookies.clear();
  bool get isEmpty => _cookies.isEmpty;
}

class _EcAuthContext {
  final String twfId;
  final String csrfCode;
  final String rsaKey;
  final String rsaExp;
  _EcAuthContext(this.twfId, this.csrfCode, this.rsaKey, this.rsaExp);
}

class AufePortalService {
  static final AufePortalService instance = AufePortalService._();
  AufePortalService._();

  static const _vpnBase = 'https://vpn2.aufe.edu.cn';
  static const _uaapLoginUrl =
      'http://uaap-aufe-edu-cn.vpn2.aufe.edu.cn:8118/cas/login?service=http%3A%2F%2Fjwcxk2.aufe.edu.cn%2Fj_spring_cas_security_check';
  static const _jwcBase = 'http://jwcxk2-aufe-edu-cn.vpn2.aufe.edu.cn:8118';
  static const _ua =
      'Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1';

  final SimpleCookieJar _jar = SimpleCookieJar();
  _EcAuthContext? _pendingAuth;
  String? _pendingStudentId;
  DateTime? _pendingAt;
  bool _isAuthenticated = false;

  // 登录失败冷却保护
  final Map<String, int> _failures = {};
  final Map<String, DateTime> _cooldownUntil = {};

  static const _builtinSemesters = <String, ({String name, String start, int weeks})>{
    '2025-2026-2': (name: '2025-2026学年第二学期', start: '2026-03-02', weeks: 18),
    '2026-2027-1': (name: '2026-2027学年第一学期', start: '2026-08-31', weeks: 18),
    '2026-2027-2': (name: '2026-2027学年第二学期', start: '2027-03-01', weeks: 18),
  };

  // MARK: - 凭据保险箱存取
  String get savedStudentId => SecretVault.instance.readSecret('aufe_uid') ?? '';
  String get savedPassword => SecretVault.instance.readSecret('aufe_pwd') ?? '';

  Future<void> saveCredentials(String uid, String pwd) async {
    await SecretVault.instance.writeSecret('aufe_uid', uid);
    await SecretVault.instance.writeSecret('aufe_pwd', pwd);
  }

  Future<void> clearCredentials() async {
    await SecretVault.instance.deleteSecret('aufe_uid');
    await SecretVault.instance.deleteSecret('aufe_pwd');
  }

  // MARK: - 登录 WebVPN + UAAP 统一认证
  Future<AufeLoginOutcome> login({
    required String studentId,
    required String password,
    String? captchaCode,
  }) async {
    final uid = studentId.trim();
    if (uid.isEmpty || password.isEmpty) {
      return AufeLoginFailed('请输入学号与统一身份认证密码');
    }

    final cd = _cooldownUntil[uid];
    if (cd != null && DateTime.now().isBefore(cd)) {
      final rem = cd.difference(DateTime.now()).inSeconds + 1;
      return AufeLoginFailed('登录失败保护冷却中，请等待 $rem 秒后再试');
    }

    try {
      String ecBody;
      _EcAuthContext activeAuth;

      if (captchaCode != null &&
          captchaCode.trim().isNotEmpty &&
          _pendingAuth != null &&
          _pendingStudentId == uid &&
          _pendingAt != null &&
          DateTime.now().difference(_pendingAt!).inSeconds <= 180) {
        activeAuth = _pendingAuth!;
        _pendingAuth = null;
        ecBody = await _submitEcCredentials(uid, password, activeAuth, captchaCode.trim());
      } else {
        _jar.clear();
        _isAuthenticated = false;
        final (auth, needCaptcha) = await _fetchEcAuthContext();
        activeAuth = auth;
        if (needCaptcha) {
          final img = await _downloadCaptcha(auth.twfId);
          _pendingAuth = auth;
          _pendingStudentId = uid;
          _pendingAt = DateTime.now();
          return AufeLoginCaptchaRequired(img, '学校网关要求输入图形验证码');
        }
        ecBody = await _submitEcCredentials(uid, password, auth, null);
      }

      if (!ecBody.contains('<Result>1</Result>')) {
        final isCaptcha = ecBody.contains('20023') ||
            ecBody.contains('CAPTCHA required') ||
            ecBody.contains('characters are incorrect');
        final maybeAttacked = ecBody.contains('20041') || ecBody.contains('maybe attacked');
        if (isCaptcha || maybeAttacked) {
          if (captchaCode != null && isCaptcha) _recordFailure(uid);
          final (freshAuth, _) = await _fetchEcAuthContext();
          final img = await _downloadCaptcha(freshAuth.twfId);
          _pendingAuth = freshAuth;
          _pendingStudentId = uid;
          _pendingAt = DateTime.now();
          return AufeLoginCaptchaRequired(
            img,
            captchaCode != null ? '验证码错误，已刷新，请重新输入' : '学校网关要求输入图形验证码',
          );
        }
        if (ecBody.contains('Invalid username or password!') || ecBody.contains('20004')) {
          _recordFailure(uid);
          return AufeLoginFailed('学号或密码错误（WebVPN 认证未通过）');
        }
        return AufeLoginFailed('校园网关认证未通过，请稍后重试');
      }

      _jar.setCookie('TWFID', activeAuth.twfId);

      // Step 2: UAAP CAS 登录
      final casRes = await _rawRequest('GET', _uaapLoginUrl, followRedirects: true);
      final casHtml = casRes.bodyText;
      final lt = _firstMatch(r'name="lt"\s+value="([^"]+)"', casHtml);
      final execution = _firstMatch(r'name="execution"\s+value="([^"]+)"', casHtml);
      if (lt == null || execution == null) {
        return AufeLoginFailed('未能解析统一身份认证 CAS 页面参数');
      }

      final encPwd = CampusCrypto.des3EcbEncryptBase64(plaintext: password, keyStr: lt);
      final actionPath = _firstMatch(r'''<form\b[^>]*\baction=["']([^"']+)["']''', casHtml);
      final postUrl = actionPath != null
          ? Uri.parse(casRes.finalUrl).resolve(actionPath).toString()
          : casRes.finalUrl;

      final loginRes = await _rawRequest(
        'POST',
        postUrl,
        formFields: {
          'username': uid,
          'password': encPwd,
          'lt': lt,
          'execution': execution,
          '_eventId': 'submit',
          'submit': 'LOGIN',
        },
        followRedirects: false,
      );

      final loc = loginRes.locationHeader ?? '';
      if (loc.contains('/mng/acp/completeInfo/password')) {
        return AufeLoginPasswordChangeRequired(
          '学校统一身份认证要求修改初始/弱密码：请先用浏览器登录安财门户完成改密，再用新密码导入。',
        );
      }
      if (loginRes.bodyText.contains('用户名或密码错误') ||
          loginRes.bodyText.contains('Invalid username or password') ||
          loginRes.bodyText.contains('errorMsg')) {
        _recordFailure(uid);
        return AufeLoginFailed('学号或统一身份认证密码错误');
      }

      if (loc.contains('ticket=')) {
        final proxied = _proxiedJwcUrl(loc);
        if (proxied != null && await _followJwcRedirects(proxied)) {
          _failures.remove(uid);
          _cooldownUntil.remove(uid);
          _isAuthenticated = true;
          final terms = await _fetchAvailableTerms();
          return AufeLoginSuccess(terms);
        }
      }
      return AufeLoginFailed('教务系统票据校验未通过（HTTP ${loginRes.statusCode}）');
    } catch (e) {
      return AufeLoginFailed('网络请求异常：$e');
    }
  }

  Future<AufeLoginOutcome> refreshCaptcha(String studentId) async {
    try {
      _jar.clear();
      final (auth, _) = await _fetchEcAuthContext();
      final img = await _downloadCaptcha(auth.twfId);
      _pendingAuth = auth;
      _pendingStudentId = studentId.trim();
      _pendingAt = DateTime.now();
      return AufeLoginCaptchaRequired(img, '验证码已刷新');
    } catch (e) {
      return AufeLoginFailed('刷新验证码失败：$e');
    }
  }

  // MARK: - 拉取个人课表 + 考试安排（含考场座位号）+ 专业年级画像
  Future<ImportedSchedulePayload> fetchSchedulePayload({
    required AufeTermOption term,
    bool includeExams = true,
  }) async {
    if (!_isAuthenticated) {
      throw Exception('教务会话未登录或已过期，请先登录');
    }

    final indexUrl = '$_jwcBase/student/courseSelect/calendarSemesterCurriculum/index';
    final indexRes = await _rawRequest('GET', indexUrl, followRedirects: true);
    final dynPath = _firstMatch(
      r'/student/courseSelect/thisSemesterCurriculum/([A-Za-z0-9]+)/ajaxStudentSchedule',
      indexRes.bodyText,
    );
    if (dynPath == null) {
      throw Exception('未能提取教务动态路径，请重新登录后再试');
    }

    final scheduleUrl =
        '$_jwcBase/student/courseSelect/thisSemesterCurriculum/$dynPath/ajaxStudentSchedule/past/callback';
    final schedRes = await _rawRequest(
      'POST',
      scheduleUrl,
      formFields: {'planCode': term.termCode},
      headers: {
        'Referer': indexUrl,
        'X-Requested-With': 'XMLHttpRequest',
        'Accept': 'application/json, text/javascript, */*; q=0.01',
      },
      followRedirects: true,
    );

    final jsonMap = jsonDecode(schedRes.bodyText) as Map<String, dynamic>;
    final errMsg = (jsonMap['errorMessage'] as String?) ?? '';
    if (errMsg.isNotEmpty) {
      throw Exception('教务系统返回：$errMsg');
    }

    final drafts = <ImportedCourseDraft>[];
    final dateList = (jsonMap['dateList'] as List?) ?? [];
    for (final dInfo in dateList) {
      final courseList = ((dInfo as Map)['selectCourseList'] as List?) ?? [];
      for (final cItem in courseList) {
        final cObj = Map<String, dynamic>.from(cItem as Map);
        final rawCourseName = ((cObj['courseName'] as String?) ?? '').trim();
        final credit = (cObj['unit'] as num?)?.toDouble() ?? 2.0;
        final teacher = ((cObj['attendClassTeacher'] as String?) ?? '')
            .replaceAll('*', '')
            .trim();
        final remark = [
          cObj['coursePropertiesName']?.toString() ?? '',
          cObj['examTypeName']?.toString() ?? '',
        ].where((s) => s.trim().isNotEmpty).join(' · ');

        final tpList = (cObj['timeAndPlaceList'] as List?) ?? [];
        for (final tpRaw in tpList) {
          final tp = Map<String, dynamic>.from(tpRaw as Map);
          final bitmap = (tp['classWeek'] as String?) ?? '';
          final weekday = (tp['classDay'] as num?)?.toInt() ?? 1;
          final startSession = (tp['classSessions'] as num?)?.toInt() ?? 1;
          final duration = ((tp['continuingSession'] as num?)?.toInt() ?? 2).clamp(1, 12);
          final endSession = startSession + duration - 1;

          final building = ((tp['teachingBuildingName'] as String?) ?? '').trim();
          final room = ((tp['classroomName'] as String?) ?? '').trim();
          final campus = ((tp['campusName'] as String?) ?? '').trim();
          final loc = '$building$room'.isEmpty ? campus : '$building$room';

          final weeks = _parseWeekBitmap(bitmap, term.totalWeeks);
          final fallbackName = ((tp['coureName'] as String?) ?? '').trim();
          final finalName = rawCourseName.isEmpty ? fallbackName : rawCourseName;
          if (finalName.isEmpty) continue;

          drafts.add(ImportedCourseDraft(
            courseName: finalName,
            teacher: teacher,
            location: loc,
            weekday: weekday,
            startPeriod: startSession,
            endPeriod: endSession,
            weeks: weeks,
            credit: credit,
            remark: remark,
          ));
        }
      }
    }

    final exams = includeExams ? await _fetchExamsBestEffort(term.termCode) : <ImportedExamDraft>[];
    final (major, grade) = await _fetchTrainingPlanBestEffort();

    DateTime? startMonday;
    if (term.startDateText != null) {
      startMonday = DateTime.tryParse(term.startDateText!);
    }

    return ImportedSchedulePayload(
      sourceName: '安徽财经大学教务系统直连',
      semesterCode: term.termCode,
      semesterName: term.termName,
      firstWeekMonday: startMonday,
      totalWeeks: term.totalWeeks,
      recommendedSlots: PeriodSlot.aufeOfficialSlots(),
      courses: drafts,
      exams: exams,
      detectedUniversity: '安徽财经大学',
      detectedMajor: major,
      detectedGrade: grade,
    );
  }

  // MARK: - 内部请求与解析
  Future<(_EcAuthContext, bool)> _fetchEcAuthContext() async {
    final res = await _rawRequest('GET', '$_vpnBase/por/login_auth.csp?apiversion=1');
    final body = res.bodyText;
    final twf = _firstMatch(r'<TwfID>(.+?)</TwfID>', body);
    final rsaKey = _firstMatch(r'<RSA_ENCRYPT_KEY>(.+?)</RSA_ENCRYPT_KEY>', body);
    final rsaExp = _firstMatch(r'<RSA_ENCRYPT_EXP>(.+?)</RSA_ENCRYPT_EXP>', body);
    final csrf = _firstMatch(r'<CSRF_RAND_CODE>(.+?)</CSRF_RAND_CODE>', body);
    if (twf == null || rsaKey == null || rsaExp == null || csrf == null) {
      throw Exception('未获取到安财校园网关加密参数');
    }
    return (_EcAuthContext(twf, csrf, rsaKey, rsaExp), body.contains('<RndImg>1</RndImg>'));
  }

  Future<Uint8List> _downloadCaptcha(String twfId) async {
    final res = await _rawRequest(
      'GET',
      '$_vpnBase/por/rand_code.csp',
      headers: {'Cookie': 'TWFID=$twfId'},
    );
    if (res.bodyBytes.isEmpty) throw Exception('验证码图片为空');
    return res.bodyBytes;
  }

  Future<String> _submitEcCredentials(
    String uid,
    String pwd,
    _EcAuthContext auth,
    String? captchaCode,
  ) async {
    final enc = CampusCrypto.rsaEncryptPkcs1Hex(
      plaintext: '${pwd}_${auth.csrfCode}',
      modulusHex: auth.rsaKey,
      exponentDecStr: auth.rsaExp,
    );
    final res = await _rawRequest(
      'POST',
      '$_vpnBase/por/login_psw.csp?anti_replay=1&encrypt=1&type=cs',
      formFields: {
        'svpn_rand_code': captchaCode ?? '',
        'mitm': '',
        'svpn_req_randcode': auth.csrfCode,
        'svpn_name': uid,
        'svpn_password': enc,
      },
      headers: {'Cookie': 'TWFID=${auth.twfId}'},
    );
    return res.bodyText;
  }

  Future<bool> _followJwcRedirects(String startUrl) async {
    var current = startUrl;
    for (int i = 0; i < 8; i++) {
      final res = await _rawRequest('GET', current, followRedirects: false);
      if (res.statusCode >= 301 && res.statusCode <= 308 && res.locationHeader != null) {
        final resolved = Uri.parse(current).resolve(res.locationHeader!).toString();
        current = _proxiedJwcUrl(resolved) ?? resolved;
      } else {
        return res.statusCode == 200 && res.bodyBytes.isNotEmpty;
      }
    }
    return false;
  }

  Future<List<AufeTermOption>> _fetchAvailableTerms() async {
    final calMeta = await _fetchRemoteSemesterMeta();
    final res = await _rawRequest(
      'GET',
      '$_jwcBase/student/courseSelect/calendarSemesterCurriculum/index',
    );
    final html = res.bodyText;
    final options = <AufeTermOption>[];

    final selectMatch = RegExp(
      r'''<select[^>]*id=["']planCode["'][^>]*>([\s\S]*?)</select>''',
      caseSensitive: false,
    ).firstMatch(html);

    if (selectMatch != null) {
      final block = selectMatch.group(1)!;
      final optReg = RegExp(
        r'''(<option[^>]*value=["']([^"']+)["'][^>]*>)([\s\S]*?)</option>''',
        caseSensitive: false,
      );
      for (final m in optReg.allMatches(block)) {
        final openTag = m.group(1)!;
        final code = m.group(2)!.trim();
        if (code.isEmpty) continue;
        final rawText = _stripHtml(m.group(3)!).trim();
        final isSel = openTag.toLowerCase().contains('selected') || rawText.contains('当前');
        final meta = calMeta[code];
        final pretty = meta?.name ??
            rawText.replaceAll('秋', '第一学期').replaceAll('春', '第二学期');
        options.add(AufeTermOption(
          termCode: code,
          termName: pretty,
          isCurrent: isSel,
          startDateText: meta?.start,
          totalWeeks: meta?.weeks ?? 18,
        ));
      }
    }

    if (options.isEmpty) {
      int i = 0;
      for (final entry in _builtinSemesters.entries.toList().reversed) {
        options.add(AufeTermOption(
          termCode: entry.key,
          termName: entry.value.name,
          isCurrent: i++ == 0,
          startDateText: entry.value.start,
          totalWeeks: entry.value.weeks,
        ));
      }
    }
    return options;
  }

  Future<Map<String, ({String name, String start, int weeks})>>
      _fetchRemoteSemesterMeta() async {
    final map = Map<String, ({String name, String start, int weeks})>.from(_builtinSemesters);
    const urls = [
      'https://loveace.linota.cn/loveace/manifest_v2.json',
      'https://release.loveace.top/loveace/manifest_v2.json',
    ];
    for (final u in urls) {
      try {
        final client = HttpClient()..connectionTimeout = const Duration(seconds: 5);
        final req = await client.getUrl(Uri.parse(u));
        final resp = await req.close();
        if (resp.statusCode == 200) {
          final body = await resp.transform(utf8.decoder).join();
          final obj = jsonDecode(body) as Map<String, dynamic>;
          final list = ((obj['semester'] as Map?)?['semesters'] as List?) ?? [];
          for (final item in list) {
            if (item is Map) {
              final code = item['code']?.toString() ?? '';
              final name = item['name']?.toString() ?? code;
              final start = item['start_date']?.toString() ?? '';
              final weeks = (item['weeks'] as num?)?.toInt() ?? 18;
              if (code.isNotEmpty && start.isNotEmpty) {
                map[code] = (name: name, start: start, weeks: weeks);
              }
            }
          }
          client.close();
          break;
        }
        client.close();
      } catch (_) {}
    }
    return map;
  }

  Future<List<ImportedExamDraft>> _fetchExamsBestEffort(String termCode) async {
    final out = <ImportedExamDraft>[];
    final now = DateTime.now();
    final startStr =
        '${now.year}-${now.month.toString().padLeft(2, '0')}-${now.day.toString().padLeft(2, '0')}';
    final endStr = termCode.endsWith('1') ? '${now.year + 1}-03-30' : '${now.year}-09-30';

    final seatMap = <String, String>{};
    try {
      final pre =
          await _rawRequest('GET', '$_jwcBase/student/examinationManagement/examPlan/index');
      final boxReg = RegExp(
        r'widget-title[^>]*>([\s\S]*?)</h5>[\s\S]*?widget-main[^>]*>([\s\S]*?)</div>',
        caseSensitive: false,
      );
      for (final m in boxReg.allMatches(pre.bodyText)) {
        final rawTitle = _stripHtml(m.group(1)!).trim();
        final cname = _firstMatch(r'[）)](.+)$', rawTitle)?.trim() ?? rawTitle;
        final mainTxt = _stripHtml(m.group(2)!);
        final seat = _firstMatch(r'座位号[：:]\s*([^\s准]+)', mainTxt);
        if (seat != null && seat.isNotEmpty) {
          seatMap[cname] = seat;
        }
      }
    } catch (_) {}

    try {
      final ts = DateTime.now().millisecondsSinceEpoch;
      final detailRes = await _rawRequest(
        'GET',
        '$_jwcBase/student/examinationManagement/examPlan/detail?start=$startStr&end=$endStr&_=$ts',
        headers: {'X-Requested-With': 'XMLHttpRequest'},
      );
      final arr = jsonDecode(detailRes.bodyText);
      if (arr is List) {
        for (final item in arr) {
          if (item is! Map) continue;
          final title = item['title']?.toString() ?? '';
          final lines =
              title.split('\n').map((s) => s.trim()).where((s) => s.isNotEmpty).toList();
          if (lines.isEmpty) continue;
          final cname = lines.first;
          out.add(ImportedExamDraft(
            courseName: cname,
            examDateText: item['start']?.toString() ?? '',
            examTimeText: lines.length > 1 ? lines[1] : '',
            location: lines.length > 2 ? lines.sublist(2).join(' ') : '',
            seatNumber: seatMap[cname] ?? '',
            examType: '校统考',
          ));
        }
      }
    } catch (_) {}

    return out;
  }

  Future<(String?, String?)> _fetchTrainingPlanBestEffort() async {
    try {
      final res =
          await _rawRequest('GET', '$_jwcBase/main/showPyfaInfo?sf_request_type=ajax');
      final obj = jsonDecode(res.bodyText) as Map<String, dynamic>;
      final planName = ((obj['data'] as List?)?.firstOrNull as List?)?.firstOrNull?.toString();
      if (planName == null) return (null, null);
      final grade = _firstMatch(r'(\d{4})级', planName);
      final major = planName
          .replaceAll(RegExp(r'\d{4}级'), '')
          .replaceAll('本科培养方案', '')
          .replaceAll('培养方案', '')
          .trim();
      return (major.isEmpty ? null : major, grade);
    } catch (_) {
      return (null, null);
    }
  }

  void _recordFailure(String uid) {
    final f = (_failures[uid] ?? 0) + 1;
    _failures[uid] = f;
    final secs = f < 2 ? 0 : (f == 2 ? 30 : (f == 3 ? 120 : 600));
    if (secs > 0) {
      _cooldownUntil[uid] = DateTime.now().add(Duration(seconds: secs));
    }
  }

  Future<
      ({
        int statusCode,
        Uint8List bodyBytes,
        String bodyText,
        String? locationHeader,
        String finalUrl,
      })> _rawRequest(
    String method,
    String urlStr, {
    Map<String, String>? formFields,
    Map<String, String>? headers,
    bool followRedirects = true,
  }) async {
    var currentUrl = urlStr;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 30);

    try {
      for (int hop = 0; hop < 8; hop++) {
        final uri = Uri.parse(currentUrl);
        final req = await client.openUrl(method, uri);
        req.followRedirects = false;
        req.headers.set(HttpHeaders.userAgentHeader, _ua);

        final cookieStr = _jar.cookieHeader;
        if (cookieStr.isNotEmpty) {
          req.headers.set(HttpHeaders.cookieHeader, cookieStr);
        }
        headers?.forEach((k, v) {
          if (k.toLowerCase() == 'cookie') {
            req.headers.set(
              HttpHeaders.cookieHeader,
              cookieStr.isEmpty ? v : '$cookieStr; $v',
            );
          } else {
            req.headers.set(k, v);
          }
        });

        if (method == 'POST' && formFields != null) {
          req.headers.set(
            HttpHeaders.contentTypeHeader,
            'application/x-www-form-urlencoded',
          );
          final encoded = formFields.entries
              .map((e) =>
                  '${Uri.encodeQueryComponent(e.key)}=${Uri.encodeQueryComponent(e.value)}')
              .join('&');
          final bytes = utf8.encode(encoded);
          req.contentLength = bytes.length;
          req.add(bytes);
        }

        final resp = await req.close();
        _jar.absorbFromResponse(resp);
        final chunks = <int>[];
        await for (final chunk in resp) {
          chunks.addAll(chunk);
        }
        final bodyBytes = Uint8List.fromList(chunks);
        final loc = resp.headers.value(HttpHeaders.locationHeader);

        if (followRedirects &&
            resp.statusCode >= 301 &&
            resp.statusCode <= 308 &&
            loc != null) {
          currentUrl = uri.resolve(loc).toString();
          method = 'GET';
          formFields = null;
          continue;
        }

        return (
          statusCode: resp.statusCode,
          bodyBytes: bodyBytes,
          bodyText: utf8.decode(bodyBytes, allowMalformed: true),
          locationHeader: loc,
          finalUrl: currentUrl,
        );
      }
      throw Exception('重定向次数超过上限');
    } finally {
      client.close();
    }
  }

  static List<int> _parseWeekBitmap(String bitmap, int fallbackTotal) {
    final weeks = <int>[];
    for (int i = 0; i < bitmap.length; i++) {
      if (bitmap[i] == '1') weeks.add(i + 1);
    }
    return weeks.isEmpty ? List.generate(fallbackTotal, (i) => i + 1) : weeks;
  }

  static String? _proxiedJwcUrl(String rawUrl) {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null || !uri.host.contains('jwcxk2')) return null;
    return uri
        .replace(scheme: 'http', host: 'jwcxk2-aufe-edu-cn.vpn2.aufe.edu.cn', port: 8118)
        .toString();
  }

  static String? _firstMatch(String pattern, String text) {
    final m = RegExp(pattern, caseSensitive: false).firstMatch(text);
    if (m == null) return null;
    return m.groupCount >= 1 ? m.group(1) : m.group(0);
  }

  static String _stripHtml(String s) =>
      s.replaceAll(RegExp(r'<[^>]+>'), ' ').replaceAll('&nbsp;', ' ');
}
