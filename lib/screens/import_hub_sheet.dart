import 'dart:io';
import 'dart:typed_data';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:intl/intl.dart';
import 'package:provider/provider.dart';
import '../models/academic_models.dart';
import '../services/ai/schedule_agent_service.dart';
import '../services/app_state.dart';
import '../services/importers/aufe_portal_service.dart';
import '../services/importers/ics_csv_service.dart';
import '../services/importers/import_models.dart';

void openImportHubSheet(BuildContext context) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => const ImportHubSheet(),
  );
}

// MARK: - 多渠道导课中心（安财教务直连 + .ics/CSV 文件导入 + AI 文本导课 + 可视化预览校对页）
class ImportHubSheet extends StatefulWidget {
  const ImportHubSheet({super.key});

  @override
  State<ImportHubSheet> createState() => _ImportHubSheetState();
}

class _ImportHubSheetState extends State<ImportHubSheet> {
  int _channel = 0; // 0 = 安财教务直连, 1 = .ics/CSV 文件, 2 = AI 文本导课

  final _uidCtrl = TextEditingController(text: AufePortalService.instance.savedStudentId);
  final _pwdCtrl = TextEditingController(text: AufePortalService.instance.savedPassword);
  final _captchaCtrl = TextEditingController();
  final _aiTextCtrl = TextEditingController();

  bool _rememberAufe = true;
  bool _syncExams = true;
  bool _autoProfile = true;
  Uint8List? _captchaBytes;
  List<AufeTermOption> _terms = [];
  AufeTermOption? _selectedTerm;
  bool _loading = false;
  String? _statusMsg;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();

    return DraggableScrollableSheet(
      initialChildSize: 0.88,
      maxChildSize: 0.95,
      expand: false,
      builder: (_, scrollCtrl) => Scaffold(
        appBar: AppBar(
          title: const Text('导入课程表'),
          leading: IconButton(
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.pop(context),
          ),
        ),
        body: ListView(
          controller: scrollCtrl,
          padding: const EdgeInsets.all(16),
          children: [
            SegmentedButton<int>(
              segments: const [
                ButtonSegment(value: 0, label: Text('安财教务直连')),
                ButtonSegment(value: 1, label: Text('.ics / CSV')),
                ButtonSegment(value: 2, label: Text('AI 文本')),
              ],
              selected: {_channel},
              onSelectionChanged: (s) => setState(() => _channel = s.first),
            ),
            const SizedBox(height: 16),
            if (_channel == 0) _buildAufeDirectTab(context),
            if (_channel == 1) _buildFileImportTab(context, state),
            if (_channel == 2) _buildAiTextTab(context, state),
          ],
        ),
      ),
    );
  }

  Widget _buildAufeDirectTab(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Card(
          child: const ListTile(
            leading: Icon(Icons.school_rounded, size: 32),
            title: Text('安徽财经大学教务直连',
                style: TextStyle(fontWeight: FontWeight.bold)),
            subtitle: Text(
                '内置 WebVPN + UAAP 统一身份认证加密通道，校内校外均可一键拉取课表、考场座位号与专业年级'),
          ),
        ),
        const SizedBox(height: 12),
        TextField(
          controller: _uidCtrl,
          decoration: const InputDecoration(
            labelText: '学号',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 10),
        TextField(
          controller: _pwdCtrl,
          obscureText: true,
          decoration: const InputDecoration(
            labelText: '统一身份认证密码',
            border: OutlineInputBorder(),
          ),
        ),
        if (_captchaBytes != null) ...[
          const SizedBox(height: 10),
          Row(
            children: [
              Expanded(
                child: TextField(
                  controller: _captchaCtrl,
                  decoration: const InputDecoration(
                    labelText: '输入右侧验证码',
                    border: OutlineInputBorder(),
                  ),
                ),
              ),
              const SizedBox(width: 10),
              GestureDetector(
                onTap: _refreshCaptcha,
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(8),
                  child: Image.memory(
                    _captchaBytes!,
                    width: 100,
                    height: 40,
                    fit: BoxFit.contain,
                  ),
                ),
              ),
            ],
          ),
        ],
        SwitchListTile(
          contentPadding: EdgeInsets.zero,
          title: const Text('在本机加密保存学号密码'),
          value: _rememberAufe,
          onChanged: (v) => setState(() => _rememberAufe = v),
        ),
        if (_statusMsg != null)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Text(_statusMsg!, style: const TextStyle(color: Colors.deepOrange, fontSize: 12.5)),
          ),
        SizedBox(
          width: double.infinity,
          child: FilledButton.tonal(
            onPressed: _loading ? null : _performAufeLogin,
            child: Text(_loading && _terms.isEmpty
                ? '正在连接安财网关…'
                : (_terms.isEmpty ? '登录教务并获取学期列表' : '重新登录刷新会话')),
          ),
        ),
        if (_terms.isNotEmpty) ...[
          const Divider(height: 26),
          DropdownButtonFormField<AufeTermOption>(
            value: _selectedTerm,
            decoration: const InputDecoration(
              labelText: '选择要导入的学期',
              border: OutlineInputBorder(),
            ),
            items: _terms
                .map((t) => DropdownMenuItem(
                      value: t,
                      child: Text(t.isCurrent ? '${t.termName}（当前）' : t.termName),
                    ))
                .toList(),
            onChanged: (v) => setState(() => _selectedTerm = v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('同时同步教务考试安排与考场座位号'),
            value: _syncExams,
            onChanged: (v) => setState(() => _syncExams = v),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('自动将专业与年级填入“我的校园画像”'),
            value: _autoProfile,
            onChanged: (v) => setState(() => _autoProfile = v),
          ),
          SizedBox(
            width: double.infinity,
            child: FilledButton.icon(
              onPressed: (_loading || _selectedTerm == null)
                  ? null
                  : () => _fetchAufeSchedule(context),
              icon: const Icon(Icons.visibility_outlined),
              label: Text(_loading ? '正在拉取课表与考场…' : '拉取课表并进入预览校对'),
            ),
          ),
        ],
      ],
    );
  }

  Widget _buildFileImportTab(BuildContext context, AppState state) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Card(
          child: Padding(
            padding: EdgeInsets.all(14),
            child: Text(
              '支持标准 .ics 日历文件，以及 WakeUp 课程表 / 通用 CSV 表格（表头含：课程名称,星期,开始节数,结束节数,老师,地点,周数），自动识别 UTF-8 与 GBK 编码。',
              style: TextStyle(fontSize: 13),
            ),
          ),
        ),
        const SizedBox(height: 16),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: () async {
              final res = await FilePicker.platform.pickFiles(
                type: FileType.custom,
                allowedExtensions: ['ics', 'csv', 'tsv', 'txt'],
                withData: true,
              );
              if (res == null || res.files.isEmpty) return;
              final pf = res.files.first;
              final bytes = pf.bytes ?? await File(pf.path!).readAsBytes();
              try {
                final payload = pf.name.toLowerCase().endsWith('.ics')
                    ? IcsAndCsvService.parseIcsBytes(
                        bytes,
                        slots: state.currentSemester?.periodSlots,
                      )
                    : IcsAndCsvService.parseCsvBytes(bytes, fileName: pf.name);
                if (context.mounted) _openPreview(context, payload);
              } catch (e) {
                if (context.mounted) {
                  ScaffoldMessenger.of(context)
                      .showSnackBar(SnackBar(content: Text('解析失败：$e')));
                }
              }
            },
            icon: const Icon(Icons.folder_open),
            label: const Text('选择 .ics 或 .csv 课表文件'),
          ),
        ),
      ],
    );
  }

  Widget _buildAiTextTab(BuildContext context, AppState state) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        TextField(
          controller: _aiTextCtrl,
          maxLines: 7,
          decoration: const InputDecoration(
            hintText: '粘贴从教务网页、通知或表格复制出来的任意乱序课表文字，调用你配置的国产大模型自动提取排课……',
            border: OutlineInputBorder(),
          ),
        ),
        const SizedBox(height: 8),
        Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            TextButton.icon(
              onPressed: () async {
                final data = await Clipboard.getData(Clipboard.kTextPlain);
                if (data?.text != null) {
                  setState(() => _aiTextCtrl.text = data!.text!);
                }
              },
              icon: const Icon(Icons.paste, size: 16),
              label: const Text('粘贴剪贴板'),
            ),
            Text(
              '模型：${state.activeProvider?.name ?? "未配置"}',
              style: const TextStyle(fontSize: 12, color: Colors.grey),
            ),
          ],
        ),
        const SizedBox(height: 10),
        SizedBox(
          width: double.infinity,
          child: FilledButton.icon(
            onPressed: _loading
                ? null
                : () async {
                    final provider = state.activeProvider;
                    if (provider == null) return;
                    final key = state.readProviderApiKey(provider.id);
                    setState(() => _loading = true);
                    try {
                      final payload = await ScheduleAgentService.parseScheduleTextViaAi(
                        rawText: _aiTextCtrl.text,
                        provider: provider,
                        apiKey: key,
                      );
                      if (context.mounted) _openPreview(context, payload);
                    } catch (e) {
                      if (context.mounted) {
                        ScaffoldMessenger.of(context)
                            .showSnackBar(SnackBar(content: Text('$e')));
                      }
                    } finally {
                      if (mounted) setState(() => _loading = false);
                    }
                  },
            icon: const Icon(Icons.auto_awesome),
            label: Text(_loading ? 'AI 正在识别课表…' : 'AI 提取并进入预览校对'),
          ),
        ),
      ],
    );
  }

  Future<void> _performAufeLogin() async {
    setState(() {
      _loading = true;
      _statusMsg = null;
    });
    final outcome = await AufePortalService.instance.login(
      studentId: _uidCtrl.text,
      password: _pwdCtrl.text,
      captchaCode: _captchaBytes != null ? _captchaCtrl.text : null,
    );

    if (!mounted) return;
    setState(() {
      _loading = false;
      if (outcome is AufeLoginSuccess) {
        _captchaBytes = null;
        _captchaCtrl.clear();
        _terms = outcome.terms;
        _selectedTerm = _terms.where((t) => t.isCurrent).firstOrNull ?? _terms.firstOrNull;
        _statusMsg = '登录成功！已获取 ${_terms.length} 个学期。';
        if (_rememberAufe) {
          AufePortalService.instance.saveCredentials(_uidCtrl.text.trim(), _pwdCtrl.text);
        } else {
          AufePortalService.instance.clearCredentials();
        }
      } else if (outcome is AufeLoginCaptchaRequired) {
        _captchaBytes = outcome.imageBytes;
        _captchaCtrl.clear();
        _statusMsg = outcome.message;
      } else if (outcome is AufeLoginPasswordChangeRequired) {
        _statusMsg = outcome.guidance;
      } else if (outcome is AufeLoginFailed) {
        _statusMsg = outcome.message;
      }
    });
  }

  Future<void> _refreshCaptcha() async {
    final outcome = await AufePortalService.instance.refreshCaptcha(_uidCtrl.text);
    if (mounted && outcome is AufeLoginCaptchaRequired) {
      setState(() {
        _captchaBytes = outcome.imageBytes;
        _statusMsg = outcome.message;
      });
    }
  }

  Future<void> _fetchAufeSchedule(BuildContext context) async {
    if (_selectedTerm == null) return;
    setState(() => _loading = true);
    try {
      final payload = await AufePortalService.instance.fetchSchedulePayload(
        term: _selectedTerm!,
        includeExams: _syncExams,
      );
      if (context.mounted) _openPreview(context, payload);
    } catch (e) {
      if (mounted) setState(() => _statusMsg = '$e');
    } finally {
      if (mounted) setState(() => _loading = false);
    }
  }

  void _openPreview(BuildContext context, ImportedSchedulePayload payload) {
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      useSafeArea: true,
      builder: (_) => ImportPreviewSheet(
        payload: payload,
        defaultSyncExams: _syncExams,
        defaultApplyProfile: _autoProfile,
        onDone: () => Navigator.pop(context),
      ),
    );
  }
}

// MARK: - 可视化预览校对与入库策略页
class ImportPreviewSheet extends StatefulWidget {
  final ImportedSchedulePayload payload;
  final bool defaultSyncExams;
  final bool defaultApplyProfile;
  final VoidCallback onDone;

  const ImportPreviewSheet({
    super.key,
    required this.payload,
    required this.defaultSyncExams,
    required this.defaultApplyProfile,
    required this.onDone,
  });

  @override
  State<ImportPreviewSheet> createState() => _ImportPreviewSheetState();
}

class _ImportPreviewSheetState extends State<ImportPreviewSheet> {
  ScheduleImportCommitMode _mode = ScheduleImportCommitMode.overwriteCurrent;
  late TextEditingController _semNameCtrl;
  late DateTime _firstMonday;
  late int _totalWeeks;
  late bool _importExams;
  late bool _applyProfile;

  @override
  void initState() {
    super.initState();
    final state = context.read<AppState>();
    _semNameCtrl = TextEditingController(
      text: widget.payload.semesterName ?? state.currentSemester?.name ?? '2026-2027学年第一学期',
    );
    _firstMonday = widget.payload.firstWeekMonday ??
        state.currentSemester?.firstWeekMonday ??
        mondayOfWeek(DateTime.now());
    _totalWeeks = widget.payload.totalWeeks ?? state.currentSemester?.totalWeeks ?? 18;
    _importExams = widget.defaultSyncExams && widget.payload.exams.isNotEmpty;
    _applyProfile = widget.defaultApplyProfile;
  }

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();
    final df = DateFormat('yyyy-MM-dd');

    return DraggableScrollableSheet(
      initialChildSize: 0.9,
      maxChildSize: 0.95,
      expand: false,
      builder: (_, ctrl) => Scaffold(
        appBar: AppBar(
          title: const Text('导课预览与校对'),
          actions: [
            FilledButton(
              onPressed: () {
                widget.payload.semesterName = _semNameCtrl.text.trim();
                widget.payload.firstWeekMonday = _firstMonday;
                widget.payload.totalWeeks = _totalWeeks;
                ScheduleImportCommitter.commit(
                  payload: widget.payload,
                  appState: state,
                  mode: _mode,
                  importExams: _importExams,
                  applyDetectedProfile: _applyProfile,
                );
                Navigator.pop(context);
                widget.onDone();
              },
              child: const Text('确认导入'),
            ),
            const SizedBox(width: 12),
          ],
        ),
        body: ListView(
          controller: ctrl,
          padding: const EdgeInsets.all(16),
          children: [
            DropdownButtonFormField<ScheduleImportCommitMode>(
              value: _mode,
              decoration: const InputDecoration(labelText: '入库方式'),
              items: ScheduleImportCommitMode.values
                  .map((m) => DropdownMenuItem(value: m, child: Text(m.displayName)))
                  .toList(),
              onChanged: (v) =>
                  setState(() => _mode = v ?? ScheduleImportCommitMode.overwriteCurrent),
            ),
            const SizedBox(height: 10),
            TextField(
              controller: _semNameCtrl,
              decoration: const InputDecoration(labelText: '学期名称'),
            ),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('第一周周一日期'),
              trailing: Text(df.format(_firstMonday)),
              onTap: () async {
                final d = await showDatePicker(
                  context: context,
                  initialDate: _firstMonday,
                  firstDate: DateTime(2023),
                  lastDate: DateTime(2032),
                );
                if (d != null) setState(() => _firstMonday = mondayOfWeek(d));
              },
            ),
            if (widget.payload.detectedMajor != null)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(
                  '填入画像：${widget.payload.detectedUniversity ?? ""} · ${widget.payload.detectedGrade ?? ""}级 · ${widget.payload.detectedMajor}',
                  style: const TextStyle(fontSize: 13),
                ),
                value: _applyProfile,
                onChanged: (v) => setState(() => _applyProfile = v),
              ),
            const Divider(),
            Text(
              '识别到的课程时段（已勾选 ${widget.payload.courses.where((c) => c.isSelected).length} / ${widget.payload.courses.length}）',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
            ...widget.payload.courses.map((c) => CheckboxListTile(
                  dense: true,
                  contentPadding: EdgeInsets.zero,
                  value: c.isSelected,
                  title: Text(c.courseName,
                      style: const TextStyle(fontWeight: FontWeight.bold)),
                  subtitle: Text(
                    '${weekdayChinese(c.weekday)} 第${c.startPeriod}-${c.endPeriod}节 · ${c.location} · ${CourseMeeting.formatWeeksSummary(c.weeks)}',
                  ),
                  onChanged: (v) => setState(() => c.isSelected = v ?? false),
                )),
            if (widget.payload.exams.isNotEmpty) ...[
              const Divider(),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text('一并导入教务考试安排与座位号 (${widget.payload.exams.length} 场)'),
                value: _importExams,
                onChanged: (v) => setState(() => _importExams = v),
              ),
              if (_importExams)
                ...widget.payload.exams.map((ex) => ListTile(
                      dense: true,
                      title: Text('${ex.courseName}（${ex.examType}）'),
                      subtitle: Text(
                          '${ex.examDateText} ${ex.examTimeText} · ${ex.location} ${ex.seatNumber.isEmpty ? "" : "座位 ${ex.seatNumber}"}'),
                    )),
            ],
          ],
        ),
      ),
    );
  }
}
