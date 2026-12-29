import 'dart:convert';
import 'dart:io';
import 'dart:math';
import '../../models/academic_models.dart';
import '../../models/schedule_models.dart';
import '../app_state.dart';
import '../crypto_vault.dart';
import 'aufe_portal_service.dart';

// MARK: - 超星学习通（Xuexitong）作业截止时间只读同步服务 (纯 Dart 跨平台实现)
// 接口协议与防风控熔断设计参考开源项目 DanMo661/xuexitong-cli (MIT License)
// 安全承诺：默认彻底关闭(零触网)，拥有完整拒绝权与一键擦除权；纯只读获取未交作业标题与截止时间，绝不含任何刷课/答题行为。

class ChaoxingCourseItem {
  final String name;
  final String teacher;
  final String courseId;
  final String clazzId;
  final String cpi;
  bool isSelected;

  ChaoxingCourseItem({
    required this.name,
    required this.teacher,
    required this.courseId,
    required this.clazzId,
    required this.cpi,
    this.isSelected = true,
  });
}

class ChaoxingHomeworkDraft {
  final String uniqueWorkKey;
  final String courseName;
  final String title;
  final String statusText;
  final bool isPending;
  final DateTime? deadlineDate;
  final String? rawDeadlineText;
  bool isSelected;

  ChaoxingHomeworkDraft({
    required this.uniqueWorkKey,
    required this.courseName,
    required this.title,
    required this.statusText,
    required this.isPending,
    this.deadlineDate,
    this.rawDeadlineText,
    this.isSelected = true,
  });
}

class ChaoxingHomeworkService {
  static final ChaoxingHomeworkService instance = ChaoxingHomeworkService._();
  ChaoxingHomeworkService._();

  static const _loginUrl = 'https://passport2.chaoxing.com/fanyalogin';
  static const _baseUrl = 'https://i.chaoxing.com/base';
  static const _courseListUrl =
      'https://mooc2-ans.chaoxing.com/mooc2-ans/visit/courselistdata';
  static const _stuMiddleUrl = 'https://mooc1.chaoxing.com/visit/stucoursemiddle';
  static const _workListUrl = 'https://mooc1.chaoxing.com/mooc2/work/list';
  static const _browserUa =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/120.0.0.0 Safari/537.36';

  final SimpleCookieJar _jar = SimpleCookieJar();
  String? _cachedBaseHtml;
  DateTime _lastScanAt = DateTime.fromMillisecondsSinceEpoch(0);
  final Map<String, ({DateTime? deadline, String? raw, DateTime checkedAt})>
      _deadlineCache = {};

  String get savedPhone => SecretVault.instance.readSecret('xxt_phone') ?? '';
  String get savedPassword => SecretVault.instance.readSecret('xxt_pwd') ?? '';

  Future<void> saveCredentials(String phone, String password) async {
    await SecretVault.instance.writeSecret('xxt_phone', phone);
    await SecretVault.instance.writeSecret('xxt_pwd', password);
  }

  Future<void> _saveCookiesToVault() async {
    if (_jar.isEmpty) return;
    await SecretVault.instance.writeSecret('xxt_cookies', jsonEncode(_jar.toMap()));
  }

  void _restoreCookiesFromVault() {
    if (!_jar.isEmpty) return;
    final raw = SecretVault.instance.readSecret('xxt_cookies');
    if (raw != null && raw.isNotEmpty) {
      try {
        final map = (jsonDecode(raw) as Map)
            .map((k, v) => MapEntry(k.toString(), v.toString()));
        _jar.loadFromMap(map);
      } catch (_) {}
    }
  }

  /// 用户拒绝或点击“停用并擦除”时：彻底销毁密码、手机号与全部会话 Cookie
  Future<void> disconnectAndPurgeAll() async {
    _jar.clear();
    _cachedBaseHtml = null;
    _deadlineCache.clear();
    await SecretVault.instance.deleteSecret('xxt_phone');
    await SecretVault.instance.deleteSecret('xxt_pwd');
    await SecretVault.instance.deleteSecret('xxt_cookies');
  }

  Future<void> ensureAuthenticated({
    required String phone,
    required String password,
    required bool isFeatureEnabled,
  }) async {
    if (!isFeatureEnabled) {
      throw Exception('你已关闭学习通同步功能，未发送任何网络请求。');
    }

    _restoreCookiesFromVault();
    if (!_jar.isEmpty) {
      try {
        final probe = await _safeGet(_baseUrl, checkLoginRedirect: false);
        if (!_isLoginPage(probe, _baseUrl)) {
          _cachedBaseHtml = probe;
          return;
        }
      } catch (_) {}
    }

    final cleanPhone = phone.trim();
    if (cleanPhone.isEmpty || password.isEmpty) {
      throw Exception('请输入学习通绑定手机号与密码');
    }

    final encPhone = CampusCrypto.chaoxingAesEncryptBase64(cleanPhone);
    final encPwd = CampusCrypto.chaoxingAesEncryptBase64(password);

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final req = await client.postUrl(Uri.parse(_loginUrl));
      req.headers.set(HttpHeaders.userAgentHeader, _browserUa);
      req.headers.set(
        HttpHeaders.contentTypeHeader,
        'application/x-www-form-urlencoded; charset=UTF-8',
      );
      final body = {
        'fid': '-1',
        'uname': encPhone,
        'password': encPwd,
        'refer': 'https%3A%2F%2Fi.chaoxing.com',
        't': 'true',
        'forbidotherlogin': '0',
        'validate': '',
        'doubleFactorLogin': '0',
        'independentId': '0',
      }.entries
          .map((e) => '${e.key}=${Uri.encodeQueryComponent(e.value)}')
          .join('&');
      final bytes = utf8.encode(body);
      req.contentLength = bytes.length;
      req.add(bytes);

      final resp = await req.close();
      _jar.absorbFromResponse(resp);
      _checkAntiSpider(resp.statusCode, resp.headers.value(HttpHeaders.locationHeader) ?? '', '');

      final respText = await resp.transform(utf8.decoder).join();
      final jsonMap = jsonDecode(respText) as Map<String, dynamic>;
      if (jsonMap['status'] != true) {
        throw Exception(jsonMap['msg2']?.toString() ?? '账号密码错误或需要在官方学习通验证');
      }
      _cachedBaseHtml = null;
      await _saveCookiesToVault();
    } finally {
      client.close();
    }
  }

  Future<List<ChaoxingCourseItem>> fetchCourses({
    required Set<String> activeSemesterCourseNames,
    required bool onlySelectMatched,
    required bool isFeatureEnabled,
  }) async {
    if (!isFeatureEnabled) throw Exception('学习通同步已关闭');

    final baseHtml = _cachedBaseHtml ?? await _safeGet(_baseUrl);
    _cachedBaseHtml = baseHtml;

    final fid = _firstMatch(r'"fid"\s*:\s*"?(\d+)"?', baseHtml) ??
        _firstMatch(r'''var\s+fid\s*=\s*['"]?(\d+)['"]?''', baseHtml);
    if (fid == null) {
      throw Exception('未能从学习通主页提取学校 fid，会话可能已失效');
    }

    final html = await _safeGet(
      '$_courseListUrl?courseType=1&courseFid=$fid&courseTeacherid=0&courseOrderBy=0',
    );
    final courses = _parseCoursesHtml(html);

    for (final c in courses) {
      if (onlySelectMatched && activeSemesterCourseNames.isNotEmpty) {
        final lower = c.name.toLowerCase();
        c.isSelected = activeSemesterCourseNames.any((semName) {
          final sl = semName.toLowerCase();
          return lower.contains(sl) || sl.contains(lower);
        });
      } else {
        c.isSelected = true;
      }
    }
    return courses;
  }

  Future<List<ChaoxingHomeworkDraft>> scanHomeworkDeadlines({
    required List<ChaoxingCourseItem> courses,
    required bool isFeatureEnabled,
    required void Function(String progress) onProgress,
  }) async {
    if (!isFeatureEnabled) throw Exception('学习通同步已关闭');

    final elapsed = DateTime.now().difference(_lastScanAt).inSeconds;
    if (elapsed < 90) {
      throw Exception('为保护账号免受高频请求风控，请等待 ${90 - elapsed} 秒后再手动同步');
    }
    _lastScanAt = DateTime.now();

    final targets = courses.where((c) => c.isSelected).toList();
    final rng = Random();
    final drafts = <ChaoxingHomeworkDraft>[];
    final now = DateTime.now();

    for (int i = 0; i < targets.length; i++) {
      final c = targets[i];
      onProgress('正在读取 (${i + 1}/${targets.length})：${c.name}…');

      if (i > 0) {
        await Future<void>.delayed(Duration(milliseconds: 450 + rng.nextInt(300)));
      }

      final midHtml = await _safeGet(
        '$_stuMiddleUrl?courseid=${c.courseId}&clazzid=${c.clazzId}&cpi=${c.cpi}&ismooc2=1&v=2',
      );
      final workEnc = _hiddenInput('workEnc', midHtml);
      if (workEnc.isEmpty) continue;
      final openc = _hiddenInput('openc', midHtml);
      final stuEnc = _hiddenInput('enc', midHtml);

      final ts = DateTime.now().millisecondsSinceEpoch;
      final wlHtml = await _safeGet(
        '$_workListUrl?courseId=${c.courseId}&classId=${c.clazzId}&cpi=${c.cpi}&ut=s&openc=$openc&enc=$workEnc&t=$ts&stuenc=$stuEnc&isdisplaytable=2',
      );
      if (wlHtml.contains('没有此页面访问权限')) continue;

      for (final item in _parseWorkListHtml(wlHtml)) {
        final pending = _isPending(item.status);
        final uri = Uri.tryParse(item.detailUrl);
        final workId = uri?.queryParameters['workId'] ??
            uri?.queryParameters['workid'] ??
            item.title;
        final uniqueKey = 'xxt_${c.courseId}_${c.clazzId}_$workId';

        DateTime? resolvedDl;
        String? rawDl;

        // 仅对“未交”作业读取详情截止时间，已交作业绝不多发请求
        if (pending && item.detailUrl.startsWith('https://mooc1.chaoxing.com/')) {
          final cached = _deadlineCache[uniqueKey];
          if (cached != null && now.difference(cached.checkedAt).inHours < 6) {
            resolvedDl = cached.deadline;
            rawDl = cached.raw;
          } else {
            await Future<void>.delayed(Duration(milliseconds: 280 + rng.nextInt(220)));
            try {
              final detailHtml = await _safeGet(item.detailUrl);
              rawDl = _parseDeadlineText(detailHtml);
              if (rawDl != null) {
                resolvedDl = _resolveNearestYear(rawDl, now);
              }
              _deadlineCache[uniqueKey] =
                  (deadline: resolvedDl, raw: rawDl, checkedAt: now);
            } catch (_) {}
          }
        }

        drafts.add(ChaoxingHomeworkDraft(
          uniqueWorkKey: uniqueKey,
          courseName: c.name,
          title: item.title,
          statusText: item.status.isEmpty ? (pending ? '未交' : '已交') : item.status,
          isPending: pending,
          deadlineDate: resolvedDl,
          rawDeadlineText: rawDl,
          isSelected: pending,
        ));
      }
    }

    await _saveCookiesToVault();

    drafts.sort((a, b) {
      if (a.isPending != b.isPending) return a.isPending ? -1 : 1;
      if (a.deadlineDate != null && b.deadlineDate != null) {
        return a.deadlineDate!.compareTo(b.deadlineDate!);
      }
      if (a.deadlineDate != null) return -1;
      if (b.deadlineDate != null) return 1;
      return a.courseName.compareTo(b.courseName);
    });
    return drafts;
  }

  static ({int inserted, int updated, int autoCompleted}) commitToAppState({
    required List<ChaoxingHomeworkDraft> drafts,
    required AppState appState,
  }) {
    final courses = appState.currentSemester?.courses ?? <Course>[];
    int inserted = 0;
    int updated = 0;
    int autoCompleted = 0;

    for (final d in drafts) {
      final marker = '[学习通ID:${d.uniqueWorkKey}]';
      TodoTask? existing;
      for (final t in appState.tasks) {
        if ((t.sourceNoticeSummary?.contains(marker) == true) ||
            t.details.contains(marker)) {
          existing = t;
          break;
        }
      }

      if (!d.isPending) {
        if (appState.chaoxing.autoCompleteSubmittedTasks &&
            existing != null &&
            !existing.isCompleted) {
          existing.isCompleted = true;
          existing.completedAt = DateTime.now();
          autoCompleted++;
        }
        continue;
      }

      if (!d.isSelected) continue;

      Course? matchedCourse;
      for (final c in courses) {
        final cl = c.name.toLowerCase();
        final dl = d.courseName.toLowerCase();
        if (cl == dl || cl.contains(dl) || dl.contains(cl)) {
          matchedCourse = c;
          break;
        }
      }

      if (existing != null) {
        if (d.deadlineDate != null) existing.dueDate = d.deadlineDate;
        existing.linkedCourseId ??= matchedCourse?.id;
        updated++;
      } else {
        final urgent = d.deadlineDate != null &&
            d.deadlineDate!.difference(DateTime.now()).inHours <= 48;
        appState.tasks.add(TodoTask(
          title: '【${d.courseName}】${d.title}',
          details: '学习通状态：${d.statusText}'
              '${d.rawDeadlineText != null ? " · 截止：${d.rawDeadlineText}" : ""}',
          dueDate: d.deadlineDate,
          priority: urgent ? TaskPriority.high : TaskPriority.medium,
          sourceNoticeSummary: '来自超星学习通作业同步 $marker',
          linkedCourseId: matchedCourse?.id,
        ));
        inserted++;
      }
    }

    appState.chaoxing.lastSyncedAt = DateTime.now();
    appState.commitChanges();
    return (inserted: inserted, updated: updated, autoCompleted: autoCompleted);
  }

  // MARK: - 安全请求与反爬熔断
  Future<String> _safeGet(String urlStr, {bool checkLoginRedirect = true}) async {
    var currentUrl = urlStr;
    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      for (int hop = 0; hop < 5; hop++) {
        final uri = Uri.parse(currentUrl);
        final req = await client.getUrl(uri);
        req.followRedirects = false;
        req.headers.set(HttpHeaders.userAgentHeader, _browserUa);
        final ck = _jar.cookieHeader;
        if (ck.isNotEmpty) req.headers.set(HttpHeaders.cookieHeader, ck);

        final resp = await req.close();
        _jar.absorbFromResponse(resp);
        final loc = resp.headers.value(HttpHeaders.locationHeader) ?? '';
        _checkAntiSpider(resp.statusCode, loc, '');

        if (resp.statusCode >= 301 && resp.statusCode <= 308 && loc.isNotEmpty) {
          currentUrl = uri.resolve(loc).toString();
          _checkAntiSpider(200, currentUrl, '');
          continue;
        }

        final html = await resp.transform(utf8.decoder).join();
        _checkAntiSpider(resp.statusCode, currentUrl, html);
        if (checkLoginRedirect && _isLoginPage(html, currentUrl)) {
          throw Exception('学习通会话已失效，请重新点击登录');
        }
        return html;
      }
      throw Exception('跳转次数超出安全上限');
    } finally {
      client.close();
    }
  }

  static void _checkAntiSpider(int statusCode, String urlOrLocation, String html) {
    if (statusCode == 403 || statusCode == 429) {
      throw Exception('⚠️ 已触发账号安全熔断 (HTTP $statusCode)：为保护你的学习通账号，已立即停止请求且不自动重试。');
    }
    final low = urlOrLocation.toLowerCase();
    if (low.contains('antispider') || low.contains('captcha')) {
      throw Exception('⚠️ 检测到学习通人机验证跳转，已立即触发保护熔断并停止扫描。');
    }
    if (html.isNotEmpty) {
      final plain = _stripHtml(html);
      if ((plain.contains('9010') && plain.contains('验证码')) ||
          plain.contains('访问验证') ||
          plain.contains('访问过于频繁')) {
        throw Exception('⚠️ 页面提示访问频繁或需验证，已立即熔断停机保护账号。');
      }
    }
  }

  static bool _isLoginPage(String html, String url) =>
      url.contains('passport2.chaoxing.com/login') ||
      html.contains('passport2.chaoxing.com/login') ||
      html.contains('<title>用户登录</title>');

  static List<ChaoxingCourseItem> _parseCoursesHtml(String html) {
    final out = <ChaoxingCourseItem>[];
    final seen = <String>{};
    final reg = RegExp(r'stucoursemiddle\?courseid=(\d+)&clazzid=(\d+)&cpi=(\d+)');
    for (final m in reg.allMatches(html)) {
      final cid = m.group(1)!;
      final clazz = m.group(2)!;
      final cpi = m.group(3)!;
      final key = '${cid}_${clazz}_$cpi';
      if (!seen.add(key)) continue;

      final end = (m.end + 2500).clamp(0, html.length);
      final seg = html.substring(m.end, end);
      final name = _firstMatch(r'course-name[^>]*title="([^"]+)"', seg) ?? '未命名课程';
      final teacher =
          _firstMatch(r'<p class="line2 color3"[^>]*title="([^"]+)"', seg) ?? '';
      out.add(ChaoxingCourseItem(
        name: _unescapeHtml(name),
        teacher: _unescapeHtml(teacher),
        courseId: cid,
        clazzId: clazz,
        cpi: cpi,
      ));
    }
    return out;
  }

  static List<({String detailUrl, String title, String status})> _parseWorkListHtml(
    String html,
  ) {
    final reg = RegExp(
      r'<li onclick="goTask\(this\);" data="([^"]+)"[\s\S]*?<p class="overHidden2 fl">([^<]+)</p>[\s\S]*?<p class="status fl">([^<]*)</p>',
    );
    final out = <({String detailUrl, String title, String status})>[];
    for (final m in reg.allMatches(html)) {
      var u = Uri.decodeFull(m.group(1)!).replaceAll('&amp;', '&');
      if (u.contains('/work/eval-list')) continue;
      out.add((
        detailUrl: u,
        title: _unescapeHtml(m.group(2)!.trim()),
        status: _unescapeHtml(m.group(3)!.trim()),
      ));
    }
    return out;
  }

  static String? _parseDeadlineText(String html) {
    final plain = _stripHtml(html);
    return _firstMatch(
      r'作答时间[:：]\s*(?:\d{4}-)?\d{1,2}-\d{1,2}\s+\d{1,2}:\d{2}\s*至\s*((?:\d{4}-)?\d{1,2}-\d{1,2}\s+\d{1,2}:\d{2})',
      plain,
    );
  }

  static DateTime? _resolveNearestYear(String text, DateTime ref) {
    final s = text.trim();
    final full = RegExp(r'^(\d{4})-(\d{1,2})-(\d{1,2})\s+(\d{1,2}):(\d{2})$').firstMatch(s);
    if (full != null) {
      return DateTime(
        int.parse(full.group(1)!),
        int.parse(full.group(2)!),
        int.parse(full.group(3)!),
        int.parse(full.group(4)!),
        int.parse(full.group(5)!),
      );
    }
    final short = RegExp(r'^(\d{1,2})-(\d{1,2})\s+(\d{1,2}):(\d{2})$').firstMatch(s);
    if (short != null) {
      final mo = int.parse(short.group(1)!);
      final d = int.parse(short.group(2)!);
      final hh = int.parse(short.group(3)!);
      final mm = int.parse(short.group(4)!);
      DateTime? best;
      for (final y in [ref.year - 1, ref.year, ref.year + 1]) {
        final cand = DateTime(y, mo, d, hh, mm);
        if (cand.month != mo || cand.day != d) continue;
        if (best == null ||
            cand.difference(ref).inDays.abs() < best.difference(ref).inDays.abs()) {
          best = cand;
        }
      }
      return best;
    }
    return null;
  }

  static bool _isPending(String status) {
    const done = ['已完成', '已提交', '待批阅', '已批阅', '已批改'];
    return !done.any((d) => status.contains(d));
  }

  static String _hiddenInput(String id, String html) =>
      _firstMatch('id="$id"[^>]*value="([^"]*)"', html) ??
      _firstMatch('value="([^"]*)"[^>]*id="$id"', html) ??
      '';

  static String? _firstMatch(String pattern, String text) {
    final m = RegExp(pattern).firstMatch(text);
    return m == null ? null : (m.groupCount >= 1 ? m.group(1) : m.group(0));
  }

  static String _stripHtml(String s) => _unescapeHtml(
        s
            .replaceAll(RegExp(r'<script[\s\S]*?</script>|<style[\s\S]*?</style>'), ' ')
            .replaceAll(RegExp(r'<[^>]+>'), ' '),
      ).replaceAll(RegExp(r'\s+'), ' ');

  static String _unescapeHtml(String s) => s
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'");
}
