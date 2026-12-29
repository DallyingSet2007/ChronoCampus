import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../services/app_state.dart';
import '../services/importers/chaoxing_homework_service.dart';

void openChaoxingSyncSheet(BuildContext context) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => const ChaoxingSyncSheet(),
  );
}

// MARK: - 超星学习通作业截止同步弹窗（含显式知情同意 / 一键拒绝隐藏门禁 + 风控保护 + 一键停用擦除）
class ChaoxingSyncSheet extends StatefulWidget {
  const ChaoxingSyncSheet({super.key});

  @override
  State<ChaoxingSyncSheet> createState() => _ChaoxingSyncSheetState();
}

class _ChaoxingSyncSheetState extends State<ChaoxingSyncSheet> {
  final _phoneCtrl =
      TextEditingController(text: ChaoxingHomeworkService.instance.savedPhone);
  final _pwdCtrl =
      TextEditingController(text: ChaoxingHomeworkService.instance.savedPassword);
  bool _remember = true;

  List<ChaoxingCourseItem> _courses = [];
  List<ChaoxingHomeworkDraft> _drafts = [];
  bool _loading = false;
  String _progressMsg = '';
  String? _bannerMsg;
  bool _isError = false;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();

    return DraggableScrollableSheet(
      initialChildSize: 0.88,
      maxChildSize: 0.95,
      minChildSize: 0.55,
      expand: false,
      builder: (_, scrollCtrl) => Scaffold(
        appBar: AppBar(
          title: const Text('学习通作业截止同步'),
          leading: IconButton(
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.pop(context),
          ),
        ),
        body: !state.chaoxing.isEnabled
            ? _buildConsentAndRefusalGate(context, state, scrollCtrl)
            : _buildActiveWorkbench(context, state, scrollCtrl),
      ),
    );
  }

  // MARK: - 第一层：风险告知与用户拒绝权门禁（未点同意前零网络请求）
  Widget _buildConsentAndRefusalGate(
    BuildContext context,
    AppState state,
    ScrollController scrollCtrl,
  ) {
    final cs = Theme.of(context).colorScheme;

    return ListView(
      controller: scrollCtrl,
      padding: const EdgeInsets.all(16),
      children: [
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: Colors.orange.withOpacity(0.13),
            borderRadius: BorderRadius.circular(16),
          ),
          child: const Row(
            children: [
              Icon(Icons.shield_outlined, color: Colors.orange, size: 36),
              SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('可选实验功能 · 账号安全知情确认',
                        style: TextStyle(fontWeight: FontWeight.bold, fontSize: 15)),
                    SizedBox(height: 3),
                    Text(
                      '未获你明确同意前，本应用绝不会向超星学习通发送任何网络请求。',
                      style: TextStyle(fontSize: 12),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        Card(
          color: cs.surfaceContainerLow,
          child: const Padding(
            padding: EdgeInsets.all(16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text('✅ 只读能力与严格边界',
                    style: TextStyle(fontWeight: FontWeight.bold, color: Colors.green)),
                SizedBox(height: 4),
                Text(
                  '• 仅以只读方式读取你的课程名称、未交作业标题、提交状态与“截止时间 (DDL)”。\n'
                  '• 绝不包含刷视频、自动答题、代签到等任何违规修改学习通数据的行为。',
                  style: TextStyle(fontSize: 12.5),
                ),
                Divider(height: 22),
                Text('🛡 内置五重防风控保护',
                    style: TextStyle(fontWeight: FontWeight.bold)),
                SizedBox(height: 4),
                Text(
                  '• 零后台轮询：仅在你手动点击时拉取，内置 90 秒冷却与 6 小时截止时间缓存。\n'
                  '• 最小范围扫描：默认仅勾选与本学期课表匹配的课程，不扫历史旧课。\n'
                  '• 复用 Cookie 免重登，遇 HTTP 403/429 或人机验证提示立即熔断停机绝不自动重试。',
                  style: TextStyle(fontSize: 12.5),
                ),
                Divider(height: 22),
                Text('⚠️ 风险提示与你的拒绝权',
                    style: TextStyle(fontWeight: FontWeight.bold, color: Colors.deepOrange)),
                SizedBox(height: 4),
                Text(
                  '学习通并未开放官方第三方 API，任何第三方网页会话读取均存在触发人机验证或平台风控限制的可能。你拥有完全的拒绝权，拒绝后不会影响本应用任何其他功能。',
                  style: TextStyle(fontSize: 12.5),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(height: 18),
        OutlinedButton.icon(
          style: OutlinedButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 13),
          ),
          onPressed: () async {
            state.chaoxing.isEnabled = false;
            state.chaoxing.hasExplicitlyDeclined = true;
            state.commitChanges(refreshNotifications: false);
            await ChaoxingHomeworkService.instance.disconnectAndPurgeAll();
            if (context.mounted) Navigator.pop(context);
          },
          icon: const Icon(Icons.pan_tool_outlined, size: 18),
          label: const Text('拒绝使用此功能（保持关闭并隐藏快捷入口）'),
        ),
        const SizedBox(height: 10),
        FilledButton.icon(
          style: FilledButton.styleFrom(
            padding: const EdgeInsets.symmetric(vertical: 13),
          ),
          onPressed: () {
            state.chaoxing.isEnabled = true;
            state.chaoxing.hasExplicitlyDeclined = false;
            state.commitChanges(refreshNotifications: false);
          },
          icon: const Icon(Icons.check_circle_outline),
          label: const Text('我已知晓风险，自愿开启只读作业同步'),
        ),
      ],
    );
  }

  // MARK: - 第二层：只读同步工作台
  Widget _buildActiveWorkbench(
    BuildContext context,
    AppState state,
    ScrollController scrollCtrl,
  ) {
    final activeSemCourseNames =
        (state.currentSemester?.courses ?? []).map((c) => c.name).toSet();
    final selectedCourseCount = _courses.where((c) => c.isSelected).length;

    return ListView(
      controller: scrollCtrl,
      padding: const EdgeInsets.all(16),
      children: [
        Card(
          child: ListTile(
            title: const Text('学习通只读同步已启用',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
            subtitle: const Text('随时可停用并彻底抹除本机密码与会话 Cookie',
                style: TextStyle(fontSize: 12)),
            trailing: OutlinedButton(
              style: OutlinedButton.styleFrom(foregroundColor: Colors.red),
              onPressed: () async {
                state.chaoxing.isEnabled = false;
                state.commitChanges(refreshNotifications: false);
                await ChaoxingHomeworkService.instance.disconnectAndPurgeAll();
                setState(() {
                  _courses.clear();
                  _drafts.clear();
                  _phoneCtrl.clear();
                  _pwdCtrl.clear();
                });
              },
              child: const Text('停用并擦除'),
            ),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _phoneCtrl,
          keyboardType: TextInputType.phone,
          decoration: const InputDecoration(
            labelText: '学习通绑定手机号',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _pwdCtrl,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: '学习通密码',
            border: OutlineInputBorder(),
          ),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('加密保存密码与会话 Cookie（免频繁重登）', style: TextStyle(fontSize: 13.5)),
          value: _remember,
          onChanged: (v) => setState(() => _remember = v),
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('默认仅勾选与本学期课表同名的课程（推荐）', style: TextStyle(fontSize: 13.5)),
          value: state.chaoxing.onlyScanCurrentSemesterCourses,
          onChanged: (v) {
            state.chaoxing.onlyScanCurrentSemesterCourses = v;
            state.commitChanges(refreshNotifications: false);
          },
        ),
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('学习通上已交的作业自动在本地打勾完成', style: TextStyle(fontSize: 13.5)),
          value: state.chaoxing.autoCompleteSubmittedTasks,
          onChanged: (v) {
            state.chaoxing.autoCompleteSubmittedTasks = v;
            state.commitChanges(refreshNotifications: false);
          },
        ),
        FilledButton.tonal(
          onPressed: _loading ? null : () => _loginAndFetchCourses(state, activeSemCourseNames),
          child: Text(_courses.isEmpty ? '第一步：登录并读取课程列表' : '刷新课程列表'),
        ),
        if (_bannerMsg != null) ...[
          const SizedBox(height: 10),
          Text(
            _bannerMsg!,
            style: TextStyle(
              fontSize: 12.5,
              color: _isError ? Colors.red : Colors.green.shade700,
            ),
          ),
        ],
        if (_courses.isNotEmpty) ...[
          const Divider(height: 26),
          Text('第二步：确认扫描范围（已选 $selectedCourseCount 门，越少越安全）',
              style: const TextStyle(fontWeight: FontWeight.bold)),
          ..._courses.map((c) => CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: c.isSelected,
                title: Text(c.name),
                subtitle: c.teacher.isEmpty ? null : Text(c.teacher),
                onChanged: (v) => setState(() => c.isSelected = v ?? false),
              )),
          const SizedBox(height: 8),
          FilledButton(
            onPressed: (_loading || selectedCourseCount == 0)
                ? null
                : () => _scanDeadlines(state),
            child: Text(_loading ? _progressMsg : '按需读取这 $selectedCourseCount 门课的未交作业截止时间'),
          ),
        ],
        if (_drafts.isNotEmpty) ...[
          const Divider(height: 26),
          const Text('第三步：核对并同步到本地待办 DDL',
              style: TextStyle(fontWeight: FontWeight.bold)),
          ..._drafts.map((d) => CheckboxListTile(
                dense: true,
                contentPadding: EdgeInsets.zero,
                value: d.isPending ? d.isSelected : true,
                onChanged: d.isPending
                    ? (v) => setState(() => d.isSelected = v ?? false)
                    : null,
                title: Text('【${d.courseName}】${d.title}',
                    style: const TextStyle(fontSize: 13.5, fontWeight: FontWeight.w600)),
                subtitle: Text(
                  '${d.statusText} · ${d.rawDeadlineText != null ? "截止：${d.rawDeadlineText}" : "无截止日期"}',
                  style: TextStyle(
                    fontSize: 12,
                    color: d.isPending ? Colors.deepOrange : Colors.green,
                  ),
                ),
              )),
          const SizedBox(height: 10),
          FilledButton.icon(
            onPressed: () {
              final stats = ChaoxingHomeworkService.commitToAppState(
                drafts: _drafts,
                appState: state,
              );
              ScaffoldMessenger.of(context).showSnackBar(
                SnackBar(
                  content: Text(
                      '同步完成：新增 ${stats.inserted} 项，更新 ${stats.updated} 项，自动勾完已交 ${stats.autoCompleted} 项！'),
                ),
              );
              Navigator.pop(context);
            },
            icon: const Icon(Icons.save_alt),
            label: const Text('确认写入本地待办清单'),
          ),
        ],
      ],
    );
  }

  Future<void> _loginAndFetchCourses(AppState state, Set<String> semNames) async {
    setState(() {
      _loading = true;
      _bannerMsg = null;
    });
    try {
      await ChaoxingHomeworkService.instance.ensureAuthenticated(
        phone: _phoneCtrl.text,
        password: _pwdCtrl.text,
        isFeatureEnabled: state.chaoxing.isEnabled,
      );
      if (_remember) {
        await ChaoxingHomeworkService.instance.saveCredentials(
          _phoneCtrl.text.trim(),
          _pwdCtrl.text,
        );
      }
      final list = await ChaoxingHomeworkService.instance.fetchCourses(
        activeSemesterCourseNames: semNames,
        onlySelectMatched: state.chaoxing.onlyScanCurrentSemesterCourses,
        isFeatureEnabled: state.chaoxing.isEnabled,
      );
      setState(() {
        _courses = list;
        _isError = false;
        _bannerMsg =
            '已读取 ${list.length} 门课程，自动匹配本学期 ${list.where((c) => c.isSelected).length} 门。';
      });
    } catch (e) {
      setState(() {
        _isError = true;
        _bannerMsg = '$e';
      });
    } finally {
      setState(() => _loading = false);
    }
  }

  Future<void> _scanDeadlines(AppState state) async {
    setState(() {
      _loading = true;
      _bannerMsg = null;
      _progressMsg = '准备扫描…';
    });
    try {
      final res = await ChaoxingHomeworkService.instance.scanHomeworkDeadlines(
        courses: _courses,
        isFeatureEnabled: state.chaoxing.isEnabled,
        onProgress: (msg) {
          if (mounted) setState(() => _progressMsg = msg);
        },
      );
      setState(() {
        _drafts = res;
        _isError = false;
        _bannerMsg =
            '扫描完成：共发现 ${res.where((d) => d.isPending).length} 项待交作业！';
      });
    } catch (e) {
      setState(() {
        _isError = true;
        _bannerMsg = '$e';
      });
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }
}
