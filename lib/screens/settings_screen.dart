import 'dart:convert';
import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:intl/intl.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';
import 'package:share_plus/share_plus.dart';
import '../models/academic_models.dart';
import '../models/ai_and_settings_models.dart';
import '../services/ai/domestic_llm_client.dart';
import '../services/app_state.dart';
import '../services/importers/ics_csv_service.dart';
import 'chaoxing_sync_sheet.dart';
import 'import_hub_sheet.dart';

// MARK: - 板块五：手机端「设置、实时调色、国产模型 API、校园画像与防丢备份」中心
class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final sem = state.currentSemester;

    return Scaffold(
      appBar: AppBar(
        title: const Text('设置', style: TextStyle(fontWeight: FontWeight.bold)),
      ),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(14, 6, 14, 40),
        children: [
          _sectionTitle('AI 大模型与校园画像'),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.memory_rounded),
                  title: const Text('国产大模型 API 配置'),
                  subtitle: Text(
                    '当前：${state.activeProvider?.name ?? "未配置"} (${state.activeProvider?.modelId ?? ""})',
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const LlmProvidersPage()),
                  ),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.badge_outlined),
                  title: const Text('我的校园身份画像'),
                  subtitle: Text(
                    state.campusProfile.isConfigured
                        ? state.campusProfile.promptDescription
                        : '填写学院专业年级，读全校通知和大表格时自动精准过滤',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const CampusProfilePage()),
                  ),
                ),
              ],
            ),
          ),
          _sectionTitle('学期、导课与学习通可选同步'),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.school_outlined),
                  title: const Text('打开导课中心（安财教务直连 / .ics / CSV / AI）'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => openImportHubSheet(context),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.sync_rounded),
                  title: const Text('超星学习通作业截止同步（可选）'),
                  subtitle: Text(
                    state.chaoxing.isEnabled
                        ? '已开启只读同步（随时可停用并擦除）'
                        : (state.chaoxing.hasExplicitlyDeclined
                            ? '已拒绝并隐藏待办页入口'
                            : '默认彻底关闭 · 零网络请求'),
                  ),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => openChaoxingSyncSheet(context),
                ),
                const Divider(height: 1),
                ListTile(
                  leading: const Icon(Icons.access_time_rounded),
                  title: const Text('学期切换与每节课上下课时间'),
                  subtitle: Text(sem?.name ?? '默认学期'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const SemesterPeriodsPage()),
                  ),
                ),
              ],
            ),
          ),
          _sectionTitle('界面配色、壁纸毛玻璃与显示偏好'),
          Card(
            child: Column(
              children: [
                ListTile(
                  leading: const Icon(Icons.palette_outlined),
                  title: const Text('全局主题色、莫兰迪色盘与课表壁纸毛玻璃'),
                  trailing: const Icon(Icons.chevron_right),
                  onTap: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => const AppearancePage()),
                  ),
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('周课表显示周六、周日'),
                  value: state.appearance.showWeekend,
                  onChanged: (v) {
                    state.appearance.showWeekend = v;
                    state.commitChanges(refreshNotifications: false);
                  },
                ),
                const Divider(height: 1),
                ListTile(
                  title: const Text('非本周课程展示方式'),
                  trailing: DropdownButton<NonCurrentWeekMode>(
                    value: state.appearance.nonCurrentWeekMode,
                    underline: const SizedBox.shrink(),
                    items: NonCurrentWeekMode.values
                        .map((m) => DropdownMenuItem(value: m, child: Text(m.displayName)))
                        .toList(),
                    onChanged: (v) {
                      if (v != null) {
                        state.appearance.nonCurrentWeekMode = v;
                        state.commitChanges(refreshNotifications: false);
                      }
                    },
                  ),
                ),
              ],
            ),
          ),
          _sectionTitle('智能本地通知提醒'),
          Card(
            child: Column(
              children: [
                SwitchListTile(
                  title: Text('上课前 ${state.notifications.courseMinutesBefore} 分钟提醒教室'),
                  value: state.notifications.enableCourseReminder,
                  onChanged: (v) {
                    state.notifications.enableCourseReminder = v;
                    state.commitChanges();
                  },
                ),
                if (state.notifications.enableCourseReminder)
                  Slider(
                    value: state.notifications.courseMinutesBefore.toDouble(),
                    min: 5,
                    max: 45,
                    divisions: 8,
                    label: '提前 ${state.notifications.courseMinutesBefore} 分钟',
                    onChanged: (v) {
                      state.notifications.courseMinutesBefore = v.round();
                      state.commitChanges();
                    },
                  ),
                const Divider(height: 1),
                SwitchListTile(
                  title: const Text('待办 DDL 倒计时提醒（前24h + 前2h）'),
                  value: state.notifications.enableDdlReminder,
                  onChanged: (v) {
                    state.notifications.enableDdlReminder = v;
                    state.commitChanges();
                  },
                ),
                const Divider(height: 1),
                SwitchListTile(
                  title: Text(
                    '每晚 ${state.notifications.eveningBriefHour.toString().padLeft(2, "0")}:${state.notifications.eveningBriefMinute.toString().padLeft(2, "0")} 推送明日早八晚报',
                  ),
                  value: state.notifications.enableEveningBrief,
                  onChanged: (v) {
                    state.notifications.enableEveningBrief = v;
                    state.commitChanges();
                  },
                ),
              ],
            ),
          ),
          _sectionTitle('防过期自动快照与跨端数据迁移'),
          Card(
            child: ListTile(
              leading: const Icon(Icons.backup_outlined),
              title: const Text('自动快照、JSON 全量备份恢复与 .ics 导出'),
              subtitle: const Text('支持 Android / iOS / 鸿蒙之间一键导出 JSON 互通课表与待办'),
              trailing: const Icon(Icons.chevron_right),
              onTap: () => Navigator.push(
                context,
                MaterialPageRoute(builder: (_) => const BackupRestorePage()),
              ),
            ),
          ),
          const SizedBox(height: 16),
          const Center(
            child: Text(
              '知时课表 ChronoCampus v1.0.0 (Flutter Mobile)\n'
              '致谢：Sibuxiangx/LoveACE (Apache-2.0) · DanMo661/xuexitong-cli (MIT)',
              textAlign: TextAlign.center,
              style: TextStyle(fontSize: 11.5, color: Colors.grey),
            ),
          ),
        ],
      ),
    );
  }

  Widget _sectionTitle(String t) => Padding(
        padding: const EdgeInsets.fromLTRB(4, 14, 4, 6),
        child: Text(
          t,
          style: const TextStyle(fontSize: 13, fontWeight: FontWeight.bold, color: Colors.grey),
        ),
      );
}

// MARK: - 子页 1：国产大模型 API 管理与编辑
class LlmProvidersPage extends StatelessWidget {
  const LlmProvidersPage({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();

    return Scaffold(
      appBar: AppBar(title: const Text('国产大模型 API')),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          const Text('已配置的模型渠道（点击设为当前默认模型）',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
          const SizedBox(height: 8),
          ...state.providers.map((p) {
            final active = state.activeProvider?.id == p.id;
            final hasKey = state.hasProviderApiKey(p.id);
            return Card(
              child: ListTile(
                leading: Icon(
                  active ? Icons.radio_button_checked : Icons.radio_button_unchecked,
                  color: active ? Theme.of(context).colorScheme.primary : null,
                ),
                title: Text(p.name, style: const TextStyle(fontWeight: FontWeight.bold)),
                subtitle: Text('${hasKey ? "✓ 已填Key" : "⚠️ 未填Key"} · ${p.modelId}'),
                onTap: () {
                  state.activeProviderId = p.id;
                  state.commitChanges(refreshNotifications: false);
                },
                trailing: OutlinedButton(
                  onPressed: () => Navigator.push(
                    context,
                    MaterialPageRoute(builder: (_) => EditProviderPage(config: p)),
                  ),
                  child: const Text('配置'),
                ),
              ),
            );
          }),
          const SizedBox(height: 16),
          const Text('新增国产平台预设',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 13)),
          const SizedBox(height: 6),
          ...DomesticVendorPreset.values.map((v) => ListTile(
                title: Text(v.displayName),
                trailing: const Icon(Icons.add_circle_outline),
                onTap: () => Navigator.push(
                  context,
                  MaterialPageRoute(
                    builder: (_) => EditProviderPage(config: LLMProviderConfig(vendor: v)),
                  ),
                ),
              )),
        ],
      ),
    );
  }
}

class EditProviderPage extends StatefulWidget {
  final LLMProviderConfig config;
  const EditProviderPage({super.key, required this.config});

  @override
  State<EditProviderPage> createState() => _EditProviderPageState();
}

class _EditProviderPageState extends State<EditProviderPage> {
  late TextEditingController _nameCtrl;
  late TextEditingController _urlCtrl;
  late TextEditingController _modelCtrl;
  late TextEditingController _keyCtrl;
  late TextEditingController _promptCtrl;
  late double _temp;
  List<String> _remoteModels = [];
  bool _testing = false;
  String? _testMsg;

  @override
  void initState() {
    super.initState();
    final state = context.read<AppState>();
    _nameCtrl = TextEditingController(text: widget.config.name);
    _urlCtrl = TextEditingController(text: widget.config.baseUrl);
    _modelCtrl = TextEditingController(text: widget.config.modelId);
    _keyCtrl = TextEditingController(text: state.readProviderApiKey(widget.config.id));
    _promptCtrl = TextEditingController(text: widget.config.customSystemPrompt);
    _temp = widget.config.temperature;
  }

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();

    return Scaffold(
      appBar: AppBar(
        title: Text(widget.config.vendor.displayName),
        actions: [
          if (state.providers.length > 1)
            IconButton(
              icon: const Icon(Icons.delete_outline, color: Colors.red),
              onPressed: () async {
                await state.deleteProvider(widget.config.id);
                if (context.mounted) Navigator.pop(context);
              },
            ),
          TextButton(
            onPressed: () async {
              widget.config.name = _nameCtrl.text.trim();
              widget.config.baseUrl = _urlCtrl.text.trim();
              widget.config.modelId = _modelCtrl.text.trim();
              widget.config.temperature = _temp;
              widget.config.customSystemPrompt = _promptCtrl.text.trim();
              await state.upsertProvider(widget.config, apiKey: _keyCtrl.text);
              state.activeProviderId = widget.config.id;
              state.commitChanges(refreshNotifications: false);
              if (context.mounted) Navigator.pop(context);
            },
            child: const Text('保存启用', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text(widget.config.vendor.tip,
              style: const TextStyle(fontSize: 12, color: Colors.grey)),
          const SizedBox(height: 12),
          TextField(
              controller: _nameCtrl,
              decoration: const InputDecoration(labelText: '配置显示名称')),
          const SizedBox(height: 10),
          TextField(
              controller: _urlCtrl,
              decoration: const InputDecoration(labelText: 'Base URL')),
          const SizedBox(height: 10),
          TextField(
            controller: _keyCtrl,
            obscureText: true,
            decoration: const InputDecoration(
              labelText: 'API Key（本机 AES-256 独立加密存储）',
            ),
          ),
          const SizedBox(height: 10),
          TextField(
            controller: _modelCtrl,
            decoration: const InputDecoration(
              labelText: '模型 ID（或火山方舟 ep-xxxx 接入点）',
            ),
          ),
          if (widget.config.vendor.recommendedModels.isNotEmpty) ...[
            const SizedBox(height: 8),
            Wrap(
              spacing: 6,
              children: widget.config.vendor.recommendedModels
                  .map((m) => ActionChip(
                        label: Text(m, style: const TextStyle(fontSize: 11)),
                        onPressed: () => setState(() => _modelCtrl.text = m),
                      ))
                  .toList(),
            ),
          ],
          const SizedBox(height: 10),
          OutlinedButton.icon(
            onPressed: _testing
                ? null
                : () async {
                    setState(() {
                      _testing = true;
                      _testMsg = null;
                    });
                    try {
                      widget.config.baseUrl = _urlCtrl.text.trim();
                      final list = await DomesticLlmClient.instance.fetchAvailableModels(
                        config: widget.config,
                        apiKey: _keyCtrl.text,
                      );
                      setState(() {
                        _remoteModels = list;
                        _testMsg = '连接成功！共拉取到 ${list.length} 个模型。';
                      });
                    } catch (e) {
                      setState(() => _testMsg = '$e');
                    } finally {
                      setState(() => _testing = false);
                    }
                  },
            icon: const Icon(Icons.refresh),
            label: Text(_testing ? '正在连接接口…' : '一键拉取可用模型列表 / 测试连通性'),
          ),
          if (_testMsg != null)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text(_testMsg!, style: const TextStyle(fontSize: 12)),
            ),
          if (_remoteModels.isNotEmpty) ...[
            const SizedBox(height: 8),
            DropdownButtonFormField<String>(
              value: _remoteModels.contains(_modelCtrl.text)
                  ? _modelCtrl.text
                  : _remoteModels.first,
              decoration: const InputDecoration(labelText: '从远端模型列表中选择'),
              items: _remoteModels
                  .map((m) => DropdownMenuItem(value: m, child: Text(m)))
                  .toList(),
              onChanged: (v) {
                if (v != null) setState(() => _modelCtrl.text = v);
              },
            ),
          ],
          const SizedBox(height: 14),
          Text('采样温度：${_temp.toStringAsFixed(1)}'),
          Slider(
            value: _temp,
            min: 0.0,
            max: 1.2,
            divisions: 12,
            onChanged: (v) => setState(() => _temp = v),
          ),
          TextField(
            controller: _promptCtrl,
            maxLines: 3,
            decoration: const InputDecoration(labelText: '附加个性化 System Prompt（选填）'),
          ),
        ],
      ),
    );
  }
}

// MARK: - 子页 2：校园身份画像
class CampusProfilePage extends StatefulWidget {
  const CampusProfilePage({super.key});

  @override
  State<CampusProfilePage> createState() => _CampusProfilePageState();
}

class _CampusProfilePageState extends State<CampusProfilePage> {
  late TextEditingController _uni, _col, _maj, _grd, _cls, _cmp, _tag;
  late bool _enabled;

  @override
  void initState() {
    super.initState();
    final p = context.read<AppState>().campusProfile;
    _enabled = p.isEnabled;
    _uni = TextEditingController(text: p.university);
    _col = TextEditingController(text: p.college);
    _maj = TextEditingController(text: p.major);
    _grd = TextEditingController(text: p.grade);
    _cls = TextEditingController(text: p.className);
    _cmp = TextEditingController(text: p.campus);
    _tag = TextEditingController(text: p.identityTags);
  }

  @override
  Widget build(BuildContext context) {
    final state = context.read<AppState>();

    return Scaffold(
      appBar: AppBar(
        title: const Text('我的校园身份画像'),
        actions: [
          TextButton(
            onPressed: () {
              state.campusProfile
                ..isEnabled = _enabled
                ..university = _uni.text.trim()
                ..college = _col.text.trim()
                ..major = _maj.text.trim()
                ..grade = _grd.text.trim()
                ..className = _cls.text.trim()
                ..campus = _cmp.text.trim()
                ..identityTags = _tag.text.trim();
              state.commitChanges(refreshNotifications: false);
              Navigator.pop(context);
            },
            child: const Text('保存', style: TextStyle(fontWeight: FontWeight.bold)),
          ),
        ],
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('在 AI 对话与“读懂通知”中启用画像过滤'),
            value: _enabled,
            onChanged: (v) => setState(() => _enabled = v),
          ),
          TextField(controller: _uni, decoration: const InputDecoration(labelText: '学校（如：安徽财经大学）')),
          TextField(controller: _col, decoration: const InputDecoration(labelText: '学院（如：金融学院）')),
          TextField(controller: _maj, decoration: const InputDecoration(labelText: '专业（如：金融工程）')),
          TextField(controller: _grd, decoration: const InputDecoration(labelText: '年级（如：2025级）')),
          TextField(controller: _cls, decoration: const InputDecoration(labelText: '班级')),
          TextField(controller: _cmp, decoration: const InputDecoration(labelText: '校区（如：龙湖东校区）')),
          TextField(
            controller: _tag,
            maxLines: 2,
            decoration: const InputDecoration(
                labelText: '个人标签（如：共青团员、班委、住宿生、拟申奖学金）'),
          ),
        ],
      ),
    );
  }
}

// MARK: - 子页 3：学期与每节课时间设置
class SemesterPeriodsPage extends StatelessWidget {
  const SemesterPeriodsPage({super.key});

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final sem = state.currentSemester;
    final df = DateFormat('yyyy-MM-dd');

    return Scaffold(
      appBar: AppBar(title: const Text('学期与作息时间')),
      body: ListView(
        padding: const EdgeInsets.all(14),
        children: [
          const Text('多学期列表', style: TextStyle(fontWeight: FontWeight.bold)),
          ...state.semesters.map((s) => ListTile(
                leading: Icon(
                    s.isCurrent ? Icons.check_circle : Icons.radio_button_unchecked),
                title: Text(s.name),
                subtitle: Text('共 ${s.courses.length} 门课 · ${s.totalWeeks} 周'),
                onTap: () {
                  for (final x in state.semesters) {
                    x.isCurrent = x.id == s.id;
                  }
                  state.commitChanges();
                },
              )),
          TextButton.icon(
            onPressed: () {
              for (final x in state.semesters) {
                x.isCurrent = false;
              }
              state.semesters.add(Semester(
                name: '新学期 ${state.semesters.length + 1}',
                firstWeekMonday: mondayOfWeek(DateTime.now()),
                isCurrent: true,
              ));
              state.commitChanges();
            },
            icon: const Icon(Icons.add),
            label: const Text('新建空白学期'),
          ),
          if (sem != null) ...[
            const Divider(height: 28),
            ListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('当前学期第 1 周周一日期'),
              trailing: Text(df.format(sem.firstWeekMonday)),
              onTap: () async {
                final d = await showDatePicker(
                  context: context,
                  initialDate: sem.firstWeekMonday,
                  firstDate: DateTime(2023),
                  lastDate: DateTime(2032),
                );
                if (d != null) {
                  sem.firstWeekMonday = mondayOfWeek(d);
                  state.commitChanges();
                }
              },
            ),
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () {
                      sem.periodSlots = PeriodSlot.aufeOfficialSlots();
                      state.commitChanges();
                    },
                    child: const Text('套用安财10节作息', style: TextStyle(fontSize: 12)),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () {
                      sem.periodSlots = PeriodSlot.general12Slots();
                      state.commitChanges();
                    },
                    child: const Text('套用通用12节作息', style: TextStyle(fontSize: 12)),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 12),
            ...sem.periodSlots.map((slot) => ListTile(
                  dense: true,
                  title: Text('第 ${slot.number} 节'),
                  trailing: Text('${slot.startTimeText} - ${slot.endTimeText}'),
                  onTap: () async {
                    final st = await showTimePicker(
                      context: context,
                      initialTime:
                          TimeOfDay(hour: slot.startHour, minute: slot.startMinute),
                    );
                    if (st == null || !context.mounted) return;
                    final et = await showTimePicker(
                      context: context,
                      initialTime: TimeOfDay(hour: slot.endHour, minute: slot.endMinute),
                    );
                    if (et == null) return;
                    slot
                      ..startHour = st.hour
                      ..startMinute = st.minute
                      ..endHour = et.hour
                      ..endMinute = et.minute;
                    state.commitChanges();
                  },
                )),
          ],
        ],
      ),
    );
  }
}

// MARK: - 子页 4：全局主题色、莫兰迪色盘与壁纸毛玻璃实时定制
class AppearancePage extends StatelessWidget {
  const AppearancePage({super.key});

  static const _accentPresets = [
    ('#476BC8', '安财霁蓝'),
    ('#3D8B7A', '松石青绿'),
    ('#7E57C2', '暮光紫鸢'),
    ('#C86D5B', '暖陶橘棕'),
    ('#0284C7', '晴空海蓝'),
    ('#DB2777', '樱桃莓红'),
  ];

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final app = state.appearance;

    return Scaffold(
      appBar: AppBar(title: const Text('外观、配色与壁纸定制')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          const Text('深浅色模式', style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          SegmentedButton<String>(
            segments: const [
              ButtonSegment(value: 'system', label: Text('跟随系统')),
              ButtonSegment(value: 'light', label: Text('浅色')),
              ButtonSegment(value: 'dark', label: Text('深色')),
            ],
            selected: {app.themeModeKey},
            onSelectionChanged: (s) {
              app.themeModeKey = s.first;
              state.commitChanges(refreshNotifications: false);
            },
          ),
          const SizedBox(height: 18),
          const Text('全局主题强调色', style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: _accentPresets.map((item) {
              final sel = app.seedAccentHex.toUpperCase() == item.$1;
              return ChoiceChip(
                avatar: CircleAvatar(backgroundColor: colorFromHex(item.$1), radius: 8),
                label: Text(item.$2),
                selected: sel,
                onSelected: (_) {
                  app.seedAccentHex = item.$1;
                  state.commitChanges(refreshNotifications: false);
                },
              );
            }).toList(),
          ),
          const SizedBox(height: 18),
          const Text('课程卡片色盘', style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          DropdownButtonFormField<CoursePaletteStyle>(
            value: app.paletteStyle,
            items: CoursePaletteStyle.values
                .map((p) => DropdownMenuItem(value: p, child: Text(p.displayName)))
                .toList(),
            onChanged: (v) {
              if (v != null) {
                app.paletteStyle = v;
                state.commitChanges(refreshNotifications: false);
              }
            },
          ),
          const SizedBox(height: 8),
          if ((state.currentSemester?.courses.isNotEmpty ?? false))
            OutlinedButton(
              onPressed: () {
                final courses = state.currentSemester!.courses;
                for (int i = 0; i < courses.length; i++) {
                  courses[i].colorHex = app.paletteStyle.colorHexAt(i);
                }
                state.commitChanges(refreshNotifications: false);
              },
              child: const Text('按当前色盘一键刷新现有课程颜色'),
            ),
          const Divider(height: 28),
          const Text('自定义课表背景壁纸与毛玻璃',
              style: TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 8),
          Row(
            children: [
              Expanded(
                child: FilledButton.tonalIcon(
                  onPressed: () async {
                    final res = await FilePicker.platform.pickFiles(type: FileType.image);
                    if (res != null && res.files.single.path != null) {
                      await state.setWallpaperFromFile(File(res.files.single.path!));
                    }
                  },
                  icon: const Icon(Icons.image_outlined),
                  label: const Text('选择课表背景图'),
                ),
              ),
              if (state.wallpaperFile != null) ...[
                const SizedBox(width: 8),
                TextButton(
                  onPressed: state.clearWallpaper,
                  child: const Text('移除', style: TextStyle(color: Colors.red)),
                ),
              ],
            ],
          ),
          const SizedBox(height: 12),
          Text('背景毛玻璃模糊度：${app.wallpaperBlur.round()}'),
          Slider(
            value: app.wallpaperBlur,
            min: 0,
            max: 20,
            onChanged: (v) {
              app.wallpaperBlur = v;
              state.commitChanges(refreshNotifications: false);
            },
          ),
          Text('课程色块不透明度：${(app.cardOpacity * 100).round()}%'),
          Slider(
            value: app.cardOpacity,
            min: 0.55,
            max: 1.0,
            onChanged: (v) {
              app.cardOpacity = v;
              state.commitChanges(refreshNotifications: false);
            },
          ),
        ],
      ),
    );
  }
}

// MARK: - 子页 5：防丢自动快照、跨端 JSON 备份迁移与 .ics 日历分享
class BackupRestorePage extends StatefulWidget {
  const BackupRestorePage({super.key});

  @override
  State<BackupRestorePage> createState() => _BackupRestorePageState();
}

class _BackupRestorePageState extends State<BackupRestorePage> {
  bool _includeApiKeys = false;
  BackupRestoreMode _restoreMode = BackupRestoreMode.merge;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final snaps = state.listLocalSnapshots();

    return Scaffold(
      appBar: AppBar(title: const Text('数据备份、迁移与导出')),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            title: const Text('导出 JSON 备份时附带大模型 API Key'),
            subtitle: const Text('跨手机迁移（如 Android 迁 iPhone）时开启最省事，分享他人请关闭'),
            value: _includeApiKeys,
            onChanged: (v) => setState(() => _includeApiKeys = v),
          ),
          FilledButton.icon(
            onPressed: () async {
              final jsonStr = const JsonEncoder.withIndent('  ').convert(
                state.buildArchiveJson(
                  includeChatSessions: true,
                  includePlainApiKeys: _includeApiKeys,
                ),
              );
              final tmp = await getTemporaryDirectory();
              final f = File('${tmp.path}/ChronoCampus_Backup.json');
              await f.writeAsString(jsonStr, flush: true);
              await Share.shareXFiles([XFile(f.path)], subject: '知时课表全量备份');
            },
            icon: const Icon(Icons.ios_share),
            label: const Text('导出并分享全量 JSON 备份（三端互通）'),
          ),
          const SizedBox(height: 12),
          DropdownButtonFormField<BackupRestoreMode>(
            value: _restoreMode,
            decoration: const InputDecoration(labelText: '导入恢复策略'),
            items: const [
              DropdownMenuItem(value: BackupRestoreMode.merge, child: Text('合并保留现有数据')),
              DropdownMenuItem(
                  value: BackupRestoreMode.overwrite, child: Text('清空并完全覆盖恢复')),
            ],
            onChanged: (v) => setState(() => _restoreMode = v ?? BackupRestoreMode.merge),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: () async {
              final res = await FilePicker.platform.pickFiles(
                type: FileType.custom,
                allowedExtensions: ['json'],
                withData: true,
              );
              if (res == null || res.files.isEmpty) return;
              final pf = res.files.first;
              final raw = pf.bytes != null
                  ? utf8.decode(pf.bytes!)
                  : await File(pf.path!).readAsString();
              await state.restoreFromJsonString(raw, _restoreMode);
              if (context.mounted) {
                ScaffoldMessenger.of(context)
                    .showSnackBar(const SnackBar(content: Text('备份恢复成功！')));
              }
            },
            icon: const Icon(Icons.restore_page_outlined),
            label: const Text('从外部 JSON 备份文件恢复'),
          ),
          const Divider(height: 28),
          FilledButton.tonalIcon(
            onPressed: () async {
              final ics = IcsAndCsvService.exportToIcs(
                semester: state.currentSemester,
                events: state.events,
                exams: state.exams,
              );
              final tmp = await getTemporaryDirectory();
              final f = File('${tmp.path}/ChronoCampus_Schedule.ics');
              await f.writeAsString(ics, flush: true);
              await Share.shareXFiles([XFile(f.path)], subject: '知时课表 .ics 日历');
            },
            icon: const Icon(Icons.calendar_month_outlined),
            label: const Text('导出标准 .ics 日历文件并分享'),
          ),
          const Divider(height: 28),
          Text('本机自动滚动防丢快照 (${snaps.length})',
              style: const TextStyle(fontWeight: FontWeight.bold)),
          const SizedBox(height: 4),
          const Text(
            'iOS 自签用户若遇到 7 天过期无法打开 App，可直接在系统「文件 -> 我的 iPhone -> 知时课表 -> Backups」取出下方文件无损恢复。',
            style: TextStyle(fontSize: 12, color: Colors.grey),
          ),
          ...snaps.map((f) {
            final name = f.path.split(Platform.pathSeparator).last;
            return ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              title: Text(name, style: const TextStyle(fontSize: 12.5)),
              trailing: TextButton(
                onPressed: () async {
                  final raw = await f.readAsString();
                  await state.restoreFromJsonString(raw, _restoreMode);
                  if (context.mounted) {
                    ScaffoldMessenger.of(context)
                        .showSnackBar(SnackBar(content: Text('已从 $name 恢复')));
                  }
                },
                child: const Text('恢复'),
              ),
            );
          }),
        ],
      ),
    );
  }
}
