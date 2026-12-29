import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter_markdown/flutter_markdown.dart';
import 'package:provider/provider.dart';
import '../models/ai_and_settings_models.dart';
import '../services/ai/domestic_llm_client.dart';
import '../services/ai/schedule_agent_service.dart';
import '../services/app_state.dart';
import '../services/document_extractor.dart';
import 'notice_decoder_sheet.dart';

// MARK: - 板块四：手机端「AI 助手」（兼容独立多会话全屏页与半屏上拉抽屉）
class AiChatScreen extends StatefulWidget {
  final bool isDrawerMode;
  const AiChatScreen({super.key, required this.isDrawerMode});

  @override
  State<AiChatScreen> createState() => _AiChatScreenState();
}

class _AiChatScreenState extends State<AiChatScreen> {
  String? _activeSessionId;
  final _inputCtrl = TextEditingController();
  final _scrollCtrl = ScrollController();

  ExtractedOfficeDocument? _attachedDoc;
  bool _isStreaming = false;
  String _streamContent = '';
  String _streamReasoning = '';
  StreamCancelToken? _cancelToken;
  String? _errorText;

  ChatSession _ensureSession(AppState state) {
    if (state.chatSessions.isEmpty) {
      final s = ChatSession(title: '日常排程助手');
      state.chatSessions.add(s);
      _activeSessionId = s.id;
      return s;
    }
    for (final s in state.chatSessions) {
      if (s.id == _activeSessionId) return s;
    }
    _activeSessionId = state.chatSessions.first.id;
    return state.chatSessions.first;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final state = context.read<AppState>();
    if (!widget.isDrawerMode && state.pendingNotice != null) {
      final req = state.consumePendingNotice()!;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _runPendingNoticeDecode(state, req);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final cs = Theme.of(context).colorScheme;
    final session = _ensureSession(state);

    // 实时监听从“一键读懂通知”投递过来的任务
    if (!widget.isDrawerMode && state.pendingNotice != null && !_isStreaming) {
      final req = state.consumePendingNotice()!;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _runPendingNoticeDecode(state, req);
      });
    }

    return Scaffold(
      appBar: AppBar(
        titleSpacing: 12,
        leading: widget.isDrawerMode
            ? IconButton(
                icon: const Icon(Icons.keyboard_arrow_down_rounded),
                onPressed: () => Navigator.pop(context),
              )
            : null,
        title: PopupMenuButton<String>(
          onSelected: (id) {
            state.activeProviderId = id;
            state.commitChanges(refreshNotifications: false);
          },
          itemBuilder: (_) => state.providers
              .map((p) => PopupMenuItem(
                    value: p.id,
                    child: Text(
                      '${p.id == state.activeProvider?.id ? "✓ " : ""}${p.name} (${p.modelId})',
                      style: const TextStyle(fontSize: 13),
                    ),
                  ))
              .toList(),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.memory_rounded, size: 17),
              const SizedBox(width: 5),
              Flexible(
                child: Text(
                  state.activeProvider?.name ?? '选择国产模型',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(fontSize: 14, fontWeight: FontWeight.bold),
                ),
              ),
              const Icon(Icons.arrow_drop_down, size: 18),
            ],
          ),
        ),
        actions: [
          TextButton.icon(
            onPressed: () => openNoticeDecoderSheet(context),
            icon: const Icon(Icons.find_in_page_outlined, size: 16),
            label: const Text('读通知', style: TextStyle(fontSize: 12.5)),
          ),
          IconButton(
            tooltip: '新建对话',
            icon: const Icon(Icons.add_comment_outlined, size: 20),
            onPressed: () {
              final s = ChatSession(title: '新对话');
              state.chatSessions.insert(0, s);
              setState(() => _activeSessionId = s.id);
              state.commitChanges(refreshNotifications: false);
            },
          ),
          IconButton(
            tooltip: '历史会话',
            icon: const Icon(Icons.history_rounded, size: 21),
            onPressed: () => _showHistorySheet(context, state),
          ),
        ],
      ),
      body: Column(
        children: [
          if (_errorText != null)
            Container(
              color: Colors.orange.withOpacity(0.15),
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
              child: Row(
                children: [
                  const Icon(Icons.warning_amber_rounded, color: Colors.orange, size: 18),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(_errorText!, style: const TextStyle(fontSize: 12)),
                  ),
                  TextButton(
                    onPressed: () {
                      if (widget.isDrawerMode) Navigator.pop(context);
                      state.switchTab(4);
                    },
                    child: const Text('去填Key'),
                  ),
                ],
              ),
            ),
          Expanded(
            child: ListView(
              controller: _scrollCtrl,
              padding: const EdgeInsets.all(12),
              children: [
                if (session.messages.isEmpty && !_isStreaming)
                  _buildEmptyGuide(context, state, cs),
                ...session.messages.map((m) => _buildMessageBubble(context, state, m, cs)),
                if (_isStreaming) _buildStreamingBubble(cs),
              ],
            ),
          ),
          const Divider(height: 1),
          _buildComposer(context, state, session, cs),
        ],
      ),
    );
  }

  Widget _buildEmptyGuide(BuildContext context, AppState state, ColorScheme cs) {
    final prompts = [
      '🕒 帮我看看今明两天有哪些整块空闲时间，安排两个 90 分钟复习日程',
      '📌 根据我近期的课程和考试，帮我拆解一份分步骤的备考待办清单',
    ];
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 18, horizontal: 8),
      child: Column(
        children: [
          Icon(Icons.auto_awesome_rounded, size: 38, color: cs.primary),
          const SizedBox(height: 8),
          const Text('校园日程 AI 助手',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
          const SizedBox(height: 4),
          Text(
            '已接入你的实时课表、空闲时间段与校园画像。\n所有增删改操作均先生成“预览确认卡片”，确认后才写入日程库。',
            textAlign: TextAlign.center,
            style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant),
          ),
          const SizedBox(height: 14),
          ActionChip(
            avatar: const Icon(Icons.find_in_page_rounded, size: 16),
            label: const Text('📄 一键读懂学校垃圾话通知 / PDF / Word / Excel'),
            onPressed: () => openNoticeDecoderSheet(context),
          ),
          const SizedBox(height: 8),
          ...prompts.map((p) => Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: InkWell(
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => _sendMessage(state, _ensureSession(state), p),
                  child: Container(
                    width: double.infinity,
                    padding: const EdgeInsets.all(11),
                    decoration: BoxDecoration(
                      color: cs.surfaceContainerLow,
                      borderRadius: BorderRadius.circular(12),
                    ),
                    child: Text(p, style: const TextStyle(fontSize: 12.5)),
                  ),
                ),
              )),
        ],
      ),
    );
  }

  Widget _buildMessageBubble(
    BuildContext context,
    AppState state,
    ChatMessage msg,
    ColorScheme cs,
  ) {
    final isUser = msg.role == 'user';
    return Padding(
      padding: const EdgeInsets.only(bottom: 14),
      child: Column(
        crossAxisAlignment: isUser ? CrossAxisAlignment.end : CrossAxisAlignment.start,
        children: [
          if (msg.attachmentName != null)
            Container(
              margin: const EdgeInsets.only(bottom: 4),
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
              decoration: BoxDecoration(
                color: cs.primary.withOpacity(0.12),
                borderRadius: BorderRadius.circular(12),
              ),
              child: Text('📎 ${msg.attachmentName}', style: const TextStyle(fontSize: 11)),
            ),
          if (!isUser && msg.reasoningContent.isNotEmpty)
            Container(
              margin: const EdgeInsets.only(bottom: 6),
              decoration: BoxDecoration(
                color: cs.surfaceContainerHighest.withOpacity(0.45),
                borderRadius: BorderRadius.circular(12),
              ),
              child: ExpansionTile(
                dense: true,
                tilePadding: const EdgeInsets.symmetric(horizontal: 12),
                title: const Text('🧠 深度思考过程（点击展开）',
                    style: TextStyle(fontSize: 12, fontWeight: FontWeight.w600)),
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(12, 0, 12, 10),
                    child: Text(
                      msg.reasoningContent,
                      style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
                    ),
                  ),
                ],
              ),
            ),
          if (msg.content.isNotEmpty)
            Container(
              constraints: BoxConstraints(
                maxWidth: MediaQuery.of(context).size.width * 0.86,
              ),
              padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 10),
              decoration: BoxDecoration(
                color: isUser ? cs.primary : cs.surfaceContainerLow,
                borderRadius: BorderRadius.circular(16),
              ),
              child: isUser
                  ? Text(msg.content, style: TextStyle(color: cs.onPrimary, fontSize: 14))
                  : MarkdownBody(
                      data: msg.content,
                      selectable: true,
                    ),
            ),
          if (msg.noticeReport != null)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _buildNoticeReportCard(msg.noticeReport!, cs),
            ),
          if (msg.proposals.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: _buildProposalsCard(state, msg, cs),
            ),
        ],
      ),
    );
  }

  Widget _buildStreamingBubble(ColorScheme cs) {
    final cleanPreview =
        ScheduleAgentService.extractStructuredOutput(_streamContent).cleanContent;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (_streamReasoning.isNotEmpty)
          Container(
            margin: const EdgeInsets.only(bottom: 6),
            padding: const EdgeInsets.all(10),
            decoration: BoxDecoration(
              color: cs.surfaceContainerHighest.withOpacity(0.45),
              borderRadius: BorderRadius.circular(12),
            ),
            child: Text(
              '🧠 思考中：$_streamReasoning',
              style: TextStyle(fontSize: 11.5, color: cs.onSurfaceVariant),
            ),
          ),
        Container(
          padding: const EdgeInsets.all(12),
          decoration: BoxDecoration(
            color: cs.surfaceContainerLow,
            borderRadius: BorderRadius.circular(16),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(strokeWidth: 2),
              ),
              const SizedBox(width: 10),
              Flexible(
                child: Text(
                  cleanPreview.isEmpty ? '正在分析与生成日程卡片…' : cleanPreview,
                  style: const TextStyle(fontSize: 13.5),
                ),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildNoticeReportCard(NoticeDecodeReport r, ColorScheme cs) {
    final badgeColor = r.relevanceLevel.contains('无关')
        ? Colors.grey
        : (r.relevanceLevel.contains('核对') ? Colors.orange : Colors.green);

    return Container(
      padding: const EdgeInsets.all(13),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: cs.primary.withOpacity(0.3)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Expanded(
                child: Text('📢 ${r.noticeTitle}',
                    style: const TextStyle(fontWeight: FontWeight.bold, fontSize: 14)),
              ),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                decoration: BoxDecoration(
                  color: badgeColor.withOpacity(0.16),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  r.relevanceLevel,
                  style: TextStyle(
                      fontSize: 11, fontWeight: FontWeight.bold, color: badgeColor),
                ),
              ),
            ],
          ),
          const SizedBox(height: 4),
          Text(r.relevanceExplanation,
              style: TextStyle(fontSize: 12, color: cs.onSurfaceVariant)),
          if (r.plainSummary.isNotEmpty) ...[
            const Divider(height: 16),
            const Text('💡 大白话核心重点',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
            ...r.plainSummary.map((s) => Text('• $s', style: const TextStyle(fontSize: 12.5))),
          ],
          if (r.requiredMaterials.isNotEmpty) ...[
            const Divider(height: 16),
            const Text('📎 需准备材料',
                style: TextStyle(fontWeight: FontWeight.bold, fontSize: 12.5)),
            ...r.requiredMaterials
                .map((s) => Text('• $s', style: const TextStyle(fontSize: 12.5))),
          ],
          if (r.pitfallsAndTips.isNotEmpty) ...[
            const Divider(height: 16),
            const Text('⚠️ 避坑细节',
                style: TextStyle(
                    fontWeight: FontWeight.bold, fontSize: 12.5, color: Colors.deepOrange)),
            ...r.pitfallsAndTips
                .map((s) => Text('• $s', style: const TextStyle(fontSize: 12))),
          ],
        ],
      ),
    );
  }

  Widget _buildProposalsCard(AppState state, ChatMessage msg, ColorScheme cs) {
    final allApplied = msg.proposals.every((p) => p.isApplied);
    final selectedPending =
        msg.proposals.where((p) => !p.isApplied && p.isSelected).toList();

    return Container(
      padding: const EdgeInsets.all(12),
      decoration: BoxDecoration(
        color: cs.surfaceContainerLow,
        borderRadius: BorderRadius.circular(15),
        border: Border.all(color: cs.primary.withOpacity(0.32)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Text('🛡 日程 / 待办变更预览确认',
                  style: TextStyle(
                      fontWeight: FontWeight.bold, fontSize: 12.5, color: cs.primary)),
              Text(
                allApplied ? '全部已写入 ✓' : '待确认 ${selectedPending.length} 项',
                style: TextStyle(
                  fontSize: 11,
                  fontWeight: FontWeight.bold,
                  color: allApplied ? Colors.green : cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          ...msg.proposals.map((p) => Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.all(8),
                decoration: BoxDecoration(
                  color: cs.surface,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: InkWell(
                  onTap: p.isApplied
                      ? null
                      : () {
                          setState(() => p.isSelected = !p.isSelected);
                          state.commitChanges(refreshNotifications: false);
                        },
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Icon(
                        p.isApplied
                            ? Icons.verified_rounded
                            : (p.isSelected
                                ? Icons.check_circle
                                : Icons.radio_button_unchecked),
                        size: 19,
                        color: p.isApplied
                            ? Colors.green
                            : (p.isSelected ? cs.primary : Colors.grey),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text('[${p.kind.badge}] ${p.title}',
                                style: const TextStyle(
                                    fontWeight: FontWeight.bold, fontSize: 12.5)),
                            if (p.startDateIso != null)
                              Text('🕒 ${p.startDateIso}',
                                  style:
                                      TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                            if ((p.location ?? '').isNotEmpty)
                              Text('📍 ${p.location}',
                                  style:
                                      TextStyle(fontSize: 11, color: cs.onSurfaceVariant)),
                            ...p.subSteps.map((st) => Text('  ↳ $st',
                                style:
                                    TextStyle(fontSize: 11, color: cs.onSurfaceVariant))),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              )),
          if (!allApplied)
            SizedBox(
              width: double.infinity,
              child: FilledButton(
                onPressed: selectedPending.isEmpty
                    ? null
                    : () {
                        for (final p in selectedPending) {
                          ScheduleAgentService.applyProposal(p, state);
                          p.isApplied = true;
                        }
                        setState(() {});
                        state.commitChanges();
                      },
                child: Text('确认写入已勾选的 ${selectedPending.length} 项'),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildComposer(
    BuildContext context,
    AppState state,
    ChatSession session,
    ColorScheme cs,
  ) {
    return SafeArea(
      top: false,
      child: Padding(
        padding: EdgeInsets.fromLTRB(
          10,
          6,
          10,
          6 + (widget.isDrawerMode ? MediaQuery.of(context).viewInsets.bottom : 0),
        ),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (_attachedDoc != null)
              Container(
                margin: const EdgeInsets.only(bottom: 6),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: cs.primaryContainer,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  children: [
                    const Icon(Icons.description_outlined, size: 16),
                    const SizedBox(width: 6),
                    Expanded(
                      child: Text(
                        '${_attachedDoc!.fileName} (${_attachedDoc!.characterCount}字)',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 12),
                      ),
                    ),
                    GestureDetector(
                      onTap: () => setState(() => _attachedDoc = null),
                      child: const Icon(Icons.close, size: 16),
                    ),
                  ],
                ),
              ),
            Row(
              children: [
                IconButton(
                  tooltip: '附加 PDF / Word / Excel',
                  icon: const Icon(Icons.attach_file_rounded),
                  onPressed: () async {
                    final res = await FilePicker.platform.pickFiles(
                      type: FileType.custom,
                      allowedExtensions: ['pdf', 'docx', 'doc', 'xlsx', 'xls', 'csv', 'txt'],
                      withData: true,
                    );
                    if (res != null && res.files.isNotEmpty) {
                      final pf = res.files.first;
                      try {
                        final bytes = pf.bytes ?? await File(pf.path!).readAsBytes();
                        setState(() {
                          _attachedDoc = LocalDocumentExtractor.extractFromBytes(
                            bytes: bytes,
                            fileName: pf.name,
                          );
                        });
                      } catch (e) {
                        setState(() => _errorText = '$e');
                      }
                    }
                  },
                ),
                Expanded(
                  child: TextField(
                    controller: _inputCtrl,
                    minLines: 1,
                    maxLines: 4,
                    decoration: InputDecoration(
                      hintText: '聊排程、查空课，或附带文件提问…',
                      isDense: true,
                      filled: true,
                      fillColor: cs.surfaceContainerHighest.withOpacity(0.5),
                      contentPadding:
                          const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(20),
                        borderSide: BorderSide.none,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 6),
                if (_isStreaming)
                  IconButton(
                    icon: const Icon(Icons.stop_circle_rounded, color: Colors.red, size: 30),
                    onPressed: () {
                      _cancelToken?.cancel();
                      setState(() => _isStreaming = false);
                    },
                  )
                else
                  IconButton(
                    icon: Icon(Icons.arrow_circle_up_rounded, color: cs.primary, size: 32),
                    onPressed: () => _sendMessage(state, session, _inputCtrl.text),
                  ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _runPendingNoticeDecode(
    AppState state,
    PendingNoticeSubmission req,
  ) async {
    final session = ChatSession(
      title: '通知解读：${req.titleHint}',
      isNoticeSession: true,
    );
    state.chatSessions.insert(0, session);
    setState(() => _activeSessionId = session.id);

    final previewText = req.attachmentName != null
        ? '请帮我一键读懂附件《${req.attachmentName}》，翻译成白话并自动拆解待办步骤。'
        : '请帮我一键读懂这条通知：\n${req.extractedText.length > 180 ? "${req.extractedText.substring(0, 180)}…" : req.extractedText}';

    session.messages.add(ChatMessage(
      role: 'user',
      content: previewText,
      attachmentName: req.attachmentName,
    ));
    state.commitChanges(refreshNotifications: false);

    final turns = ScheduleAgentService.buildNoticeDecodeTurns(
      rawNoticeText: req.extractedText,
      attachmentName: req.attachmentName,
      profile: state.campusProfile,
      currentSemesterName: state.currentSemester?.name,
    );
    await _streamTurns(state, session, turns);
  }

  Future<void> _sendMessage(
    AppState state,
    ChatSession session,
    String rawText,
  ) async {
    final trimmed = rawText.trim();
    final doc = _attachedDoc;
    if (trimmed.isEmpty && doc == null) return;

    _inputCtrl.clear();
    setState(() {
      _attachedDoc = null;
      _errorText = null;
    });

    final display = trimmed.isEmpty ? '请帮我解读这份文档并整理相关日程或待办' : trimmed;
    session.messages.add(ChatMessage(
      role: 'user',
      content: display,
      attachmentName: doc?.fileName,
    ));
    if (session.messages.length == 1) {
      session.title = display.length > 14 ? display.substring(0, 14) : display;
    }
    session.updatedAt = DateTime.now();
    state.commitChanges(refreshNotifications: false);

    final sysPrompt = ScheduleAgentService.buildSystemPrompt(state);
    final turns = <LlmChatTurn>[LlmChatTurn(role: 'system', content: sysPrompt)];
    final history = session.messages.length > 12
        ? session.messages.sublist(session.messages.length - 12)
        : session.messages;
    for (int i = 0; i < history.length - 1; i++) {
      turns.add(LlmChatTurn(role: history[i].role, content: history[i].content));
    }

    var userPayload = display;
    if (doc != null) {
      final clip = doc.extractedText.length > 24000
          ? doc.extractedText.substring(0, 24000)
          : doc.extractedText;
      userPayload += '\n\n【附加文档《${doc.fileName}》提取内容】\n$clip';
    }
    turns.add(LlmChatTurn(role: 'user', content: userPayload));

    await _streamTurns(state, session, turns);
  }

  Future<void> _streamTurns(
    AppState state,
    ChatSession session,
    List<LlmChatTurn> turns,
  ) async {
    final provider = state.activeProvider;
    if (provider == null) {
      setState(() => _errorText = '请先配置国产大模型 API');
      return;
    }
    final apiKey = state.readProviderApiKey(provider.id);
    final token = StreamCancelToken();

    setState(() {
      _isStreaming = true;
      _streamContent = '';
      _streamReasoning = '';
      _cancelToken = token;
      _errorText = null;
    });

    try {
      await DomesticLlmClient.instance.streamChat(
        config: provider,
        apiKey: apiKey,
        messages: turns,
        cancelToken: token,
        onChunk: (chunk) {
          if (!mounted) return;
          setState(() {
            _streamContent += chunk.contentDelta;
            _streamReasoning += chunk.reasoningDelta;
          });
          if (_scrollCtrl.hasClients) {
            _scrollCtrl.jumpTo(_scrollCtrl.position.maxScrollExtent);
          }
        },
      );

      if (!token.isCancelled && mounted) {
        final parsed = ScheduleAgentService.extractStructuredOutput(_streamContent);
        session.messages.add(ChatMessage(
          role: 'assistant',
          content: parsed.cleanContent.isEmpty
              ? '已为你生成以下日程与待办建议，请勾选确认：'
              : parsed.cleanContent,
          reasoningContent: _streamReasoning.trim(),
          proposals: parsed.proposals,
          noticeReport: parsed.noticeReport,
        ));
        session.updatedAt = DateTime.now();
        state.commitChanges(refreshNotifications: false);
      }
    } catch (e) {
      if (mounted && !token.isCancelled) {
        setState(() => _errorText = '$e');
      }
    } finally {
      if (mounted) {
        setState(() {
          _isStreaming = false;
          _streamContent = '';
          _streamReasoning = '';
        });
      }
    }
  }

  void _showHistorySheet(BuildContext context, AppState state) {
    showModalBottomSheet<void>(
      context: context,
      builder: (ctx) => SafeArea(
        child: ListView(
          shrinkWrap: true,
          children: [
            const Padding(
              padding: EdgeInsets.all(14),
              child: Text('对话历史记录',
                  style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16)),
            ),
            ...state.chatSessions.map((s) => ListTile(
                  leading: Icon(s.isNoticeSession
                      ? Icons.find_in_page_outlined
                      : Icons.chat_bubble_outline),
                  title: Text(s.title),
                  subtitle: Text('${s.messages.length} 条消息'),
                  trailing: state.chatSessions.length > 1
                      ? IconButton(
                          icon: const Icon(Icons.delete_outline, size: 19),
                          onPressed: () {
                            state.chatSessions.removeWhere((x) => x.id == s.id);
                            if (_activeSessionId == s.id) {
                              _activeSessionId = state.chatSessions.first.id;
                            }
                            state.commitChanges(refreshNotifications: false);
                            Navigator.pop(ctx);
                          },
                        )
                      : null,
                  onTap: () {
                    setState(() => _activeSessionId = s.id);
                    Navigator.pop(ctx);
                  },
                )),
          ],
        ),
      ),
    );
  }
}
