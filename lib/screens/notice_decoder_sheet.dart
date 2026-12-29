import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';
import '../services/app_state.dart';
import '../services/document_extractor.dart';

void openNoticeDecoderSheet(BuildContext context) {
  showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    useSafeArea: true,
    builder: (_) => const NoticeDecoderSheet(),
  );
}

// MARK: - 「一键读懂学校“垃圾话”通知」工作台（纯 Dart 离线解析 .pdf / .doc / .docx / .xls / .xlsx + 群文本）
class NoticeDecoderSheet extends StatefulWidget {
  const NoticeDecoderSheet({super.key});

  @override
  State<NoticeDecoderSheet> createState() => _NoticeDecoderSheetState();
}

class _NoticeDecoderSheetState extends State<NoticeDecoderSheet> {
  final _textCtrl = TextEditingController();
  ExtractedOfficeDocument? _doc;
  bool _extracting = false;
  String? _errMsg;

  @override
  Widget build(BuildContext context) {
    final state = context.watch<AppState>();
    final profile = state.campusProfile;

    return DraggableScrollableSheet(
      initialChildSize: 0.86,
      maxChildSize: 0.95,
      expand: false,
      builder: (_, scrollCtrl) => Scaffold(
        appBar: AppBar(
          title: const Text('一键读懂垃圾话通知'),
          leading: IconButton(
            icon: const Icon(Icons.close),
            onPressed: () => Navigator.pop(context),
          ),
        ),
        body: ListView(
          controller: scrollCtrl,
          padding: const EdgeInsets.all(16),
          children: [
            Container(
              padding: const EdgeInsets.all(12),
              decoration: BoxDecoration(
                color: (profile.isEnabled && profile.isConfigured)
                    ? Colors.green.withOpacity(0.12)
                    : Colors.orange.withOpacity(0.13),
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  Icon(
                    Icons.badge_outlined,
                    color: (profile.isEnabled && profile.isConfigured)
                        ? Colors.green
                        : Colors.orange,
                  ),
                  const SizedBox(width: 10),
                  Expanded(
                    child: Text(
                      (profile.isEnabled && profile.isConfigured)
                          ? '已启用校园画像精准过滤：${profile.promptDescription}'
                          : '提示：前往「设置 -> 我的校园身份画像」填写学院年级后，AI 可自动从全校大表格里筛选只属于你的那一行！',
                      style: const TextStyle(fontSize: 12),
                    ),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 16),
            const Text('方式一：选择学校公文或附件 (.pdf / .doc / .docx / .xls / .xlsx)',
                style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            OutlinedButton.icon(
              onPressed: _extracting ? null : _pickOfficeFile,
              icon: const Icon(Icons.upload_file),
              label: Text(_extracting
                  ? '正在本机离线解析文档与表格…'
                  : (_doc == null ? '选择 PDF / Word / Excel 通知文件' : '重新选择文件')),
            ),
            if (_doc != null) ...[
              const SizedBox(height: 8),
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '✅ ${_doc!.fileName}（${_doc!.typeDescription} · 共提取 ${_doc!.characterCount} 字）',
                        style: const TextStyle(
                            fontWeight: FontWeight.bold, fontSize: 13, color: Colors.green),
                      ),
                      const SizedBox(height: 4),
                      Text(
                        _doc!.extractedText.length > 220
                            ? '${_doc!.extractedText.substring(0, 220)}…'
                            : _doc!.extractedText,
                        maxLines: 4,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(fontSize: 11.5, color: Colors.grey),
                      ),
                    ],
                  ),
                ),
              ),
            ],
            const SizedBox(height: 16),
            const Text('方式二：粘贴班级群通知长文字（可与上方附件组合）',
                style: TextStyle(fontWeight: FontWeight.bold)),
            const SizedBox(height: 8),
            TextField(
              controller: _textCtrl,
              maxLines: 6,
              onChanged: (_) => setState(() {}),
              decoration: const InputDecoration(
                hintText: '把 QQ / 微信群里辅导员转发的几千字通知直接粘贴到这里……',
                border: OutlineInputBorder(),
              ),
            ),
            Row(
              children: [
                TextButton.icon(
                  onPressed: () async {
                    final clip = await Clipboard.getData(Clipboard.kTextPlain);
                    if (clip?.text != null) {
                      setState(() => _textCtrl.text = clip!.text!);
                    }
                  },
                  icon: const Icon(Icons.paste, size: 16),
                  label: const Text('一键粘贴剪贴板'),
                ),
                if (_textCtrl.text.isNotEmpty)
                  TextButton(
                    onPressed: () => setState(() => _textCtrl.clear()),
                    child: const Text('清空'),
                  ),
              ],
            ),
            if (_errMsg != null)
              Padding(
                padding: const EdgeInsets.only(bottom: 10),
                child: Text(_errMsg!, style: const TextStyle(color: Colors.red, fontSize: 12)),
              ),
            const SizedBox(height: 10),
            FilledButton.icon(
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 14),
              ),
              onPressed: _combinedText.isEmpty
                  ? null
                  : () {
                      final hint = _doc?.fileName ??
                          (_textCtrl.text.trim().length > 12
                              ? _textCtrl.text.trim().substring(0, 12)
                              : _textCtrl.text.trim());
                      state.submitNoticeForDecoding(
                        PendingNoticeSubmission(
                          titleHint: hint.isEmpty ? '学校通知' : hint,
                          extractedText: _combinedText,
                          attachmentName: _doc?.fileName,
                        ),
                      );
                      Navigator.pop(context);
                    },
              icon: const Icon(Icons.auto_awesome),
              label: const Text('开始白话翻译 + 自动拆解分步骤待办',
                  style: TextStyle(fontWeight: FontWeight.bold)),
            ),
          ],
        ),
      ),
    );
  }

  String get _combinedText {
    final parts = <String>[];
    if (_textCtrl.text.trim().isNotEmpty) parts.add(_textCtrl.text.trim());
    if (_doc != null) parts.add(_doc!.extractedText);
    return parts.join('\n\n');
  }

  Future<void> _pickOfficeFile() async {
    setState(() {
      _extracting = true;
      _errMsg = null;
    });
    try {
      final res = await FilePicker.platform.pickFiles(
        type: FileType.custom,
        allowedExtensions: ['pdf', 'docx', 'doc', 'xlsx', 'xls', 'csv', 'txt'],
        withData: true,
      );
      if (res != null && res.files.isNotEmpty) {
        final pf = res.files.first;
        final bytes = pf.bytes ?? await File(pf.path!).readAsBytes();
        final extracted = LocalDocumentExtractor.extractFromBytes(
          bytes: bytes,
          fileName: pf.name,
        );
        setState(() => _doc = extracted);
      }
    } catch (e) {
      setState(() => _errMsg = '$e');
    } finally {
      if (mounted) setState(() => _extracting = false);
    }
  }
}
