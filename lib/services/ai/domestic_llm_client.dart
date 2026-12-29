import 'dart:async';
import 'dart:convert';
import 'dart:io';
import '../../models/ai_and_settings_models.dart';

class LlmChatTurn {
  final String role;
  final String content;
  const LlmChatTurn({required this.role, required this.content});

  Map<String, String> toJson() => {'role': role, 'content': content};
}

class LlmStreamChunk {
  final String contentDelta;
  final String reasoningDelta;
  const LlmStreamChunk({this.contentDelta = '', this.reasoningDelta = ''});
}

class StreamCancelToken {
  bool isCancelled = false;
  HttpClient? _client;

  void attach(HttpClient client) => _client = client;

  void cancel() {
    isCancelled = true;
    _client?.close(force: true);
  }
}

// MARK: - 国产大模型 SSE 流式客户端（兼容 7 大国产厂商 + 自定义接口 + 深度思考折叠解析）
class DomesticLlmClient {
  static final DomesticLlmClient instance = DomesticLlmClient._();
  DomesticLlmClient._();

  static String resolveChatCompletionsUrl(String rawBaseUrl) {
    var s = rawBaseUrl.trim();
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    if (s.endsWith('/chat/completions')) return s;
    final uri = Uri.tryParse(s);
    if (uri != null && (uri.path.isEmpty || uri.path == '/')) {
      return '$s/v1/chat/completions';
    }
    return '$s/chat/completions';
  }

  static String resolveModelsUrl(String rawBaseUrl) {
    var s = rawBaseUrl.trim();
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    if (s.endsWith('/chat/completions')) {
      s = s.substring(0, s.length - '/chat/completions'.length);
    }
    if (s.endsWith('/models')) return s;
    final uri = Uri.tryParse(s);
    if (uri != null && (uri.path.isEmpty || uri.path == '/')) {
      return '$s/v1/models';
    }
    return '$s/models';
  }

  Future<List<String>> fetchAvailableModels({
    required LLMProviderConfig config,
    required String apiKey,
  }) async {
    final key = apiKey.trim();
    if (key.isEmpty) {
      throw Exception('请先填写「${config.name}」的 API Key');
    }

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 20);
    try {
      final req = await client.getUrl(Uri.parse(resolveModelsUrl(config.baseUrl)));
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
      req.headers.set(HttpHeaders.acceptHeader, 'application/json');
      final resp = await req.close();
      final body = await resp.transform(utf8.decoder).join();

      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        throw Exception('HTTP ${resp.statusCode}：${_extractErrMsg(body)}');
      }
      final obj = jsonDecode(body) as Map<String, dynamic>;
      final list = (obj['data'] as List?) ?? [];
      final ids = list
          .map((e) => (e is Map ? e['id']?.toString() : null) ?? '')
          .where((s) => s.isNotEmpty)
          .toList();
      return ids.isEmpty ? config.vendor.recommendedModels : ids;
    } finally {
      client.close();
    }
  }

  Future<void> streamChat({
    required LLMProviderConfig config,
    required String apiKey,
    required List<LlmChatTurn> messages,
    required void Function(LlmStreamChunk chunk) onChunk,
    StreamCancelToken? cancelToken,
  }) async {
    final key = apiKey.trim();
    if (key.isEmpty) {
      throw Exception('尚未填写「${config.name}」的 API Key，请前往「设置 -> 国产大模型 API」配置。');
    }
    final modelId = config.modelId.trim();
    if (modelId.isEmpty) {
      throw Exception('模型 ID（或火山方舟 ep-xxxx 接入点）不能为空。');
    }

    final lowModel = modelId.toLowerCase();
    final isReasoner = lowModel.contains('reasoner') ||
        lowModel.contains('-r1') ||
        lowModel.contains('qwq') ||
        lowModel.contains('z1') ||
        lowModel.contains('thinking');

    final payload = <String, dynamic>{
      'model': modelId,
      'stream': true,
      'messages': messages.map((m) => m.toJson()).toList(),
      if (!isReasoner) 'temperature': config.temperature,
    };

    final client = HttpClient()..connectionTimeout = const Duration(seconds: 30);
    cancelToken?.attach(client);

    try {
      final req = await client.postUrl(Uri.parse(resolveChatCompletionsUrl(config.baseUrl)));
      req.headers.set(HttpHeaders.authorizationHeader, 'Bearer $key');
      req.headers.set(HttpHeaders.contentTypeHeader, 'application/json; charset=utf-8');
      req.headers.set(HttpHeaders.acceptHeader, 'text/event-stream');
      final bodyBytes = utf8.encode(jsonEncode(payload));
      req.contentLength = bodyBytes.length;
      req.add(bodyBytes);

      final resp = await req.close();
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        final errBody = await resp.transform(utf8.decoder).join();
        throw Exception('模型接口返回 HTTP ${resp.statusCode}：${_extractErrMsg(errBody)}');
      }

      bool insideThinkTag = false;
      final lines = resp.transform(utf8.decoder).transform(const LineSplitter());

      await for (final rawLine in lines) {
        if (cancelToken?.isCancelled == true) break;
        final line = rawLine.trim();
        if (!line.startsWith('data:')) continue;
        final jsonStr = line.substring(5).trim();
        if (jsonStr == '[DONE]') break;

        Map<String, dynamic> obj;
        try {
          obj = jsonDecode(jsonStr) as Map<String, dynamic>;
        } catch (_) {
          continue;
        }
        final choices = obj['choices'] as List?;
        if (choices == null || choices.isEmpty) continue;
        final first = choices.first as Map;
        final delta = (first['delta'] as Map?) ?? (first['message'] as Map?) ?? const {};

        final reasoningPiece = delta['reasoning_content']?.toString() ?? '';
        var contentPiece = delta['content']?.toString() ?? '';

        var emittedReasoning = reasoningPiece;
        var emittedContent = '';

        // 兼容硅基流动 / 自建服务用 <think>...</think> 内嵌输出的思考过程
        if (contentPiece.isNotEmpty) {
          if (contentPiece.contains('<think>')) {
            insideThinkTag = true;
            contentPiece = contentPiece.replaceAll('<think>', '');
          }
          if (insideThinkTag) {
            final closeIdx = contentPiece.indexOf('</think>');
            if (closeIdx >= 0) {
              emittedReasoning += contentPiece.substring(0, closeIdx);
              emittedContent += contentPiece.substring(closeIdx + '</think>'.length);
              insideThinkTag = false;
            } else {
              emittedReasoning += contentPiece;
            }
          } else {
            emittedContent += contentPiece;
          }
        }

        if (emittedContent.isNotEmpty || emittedReasoning.isNotEmpty) {
          onChunk(LlmStreamChunk(
            contentDelta: emittedContent,
            reasoningDelta: emittedReasoning,
          ));
        }
      }
    } finally {
      client.close();
    }
  }

  Future<String> completeOnce({
    required LLMProviderConfig config,
    required String apiKey,
    required List<LlmChatTurn> messages,
  }) async {
    final sb = StringBuffer();
    await streamChat(
      config: config,
      apiKey: apiKey,
      messages: messages,
      onChunk: (c) => sb.write(c.contentDelta),
    );
    return sb.toString();
  }

  static String _extractErrMsg(String raw) {
    try {
      final obj = jsonDecode(raw) as Map<String, dynamic>;
      if (obj['error'] is Map && (obj['error']['message']?.toString() ?? '').isNotEmpty) {
        return obj['error']['message'].toString();
      }
      if ((obj['message']?.toString() ?? '').isNotEmpty) return obj['message'].toString();
      if ((obj['msg']?.toString() ?? '').isNotEmpty) return obj['msg'].toString();
    } catch (_) {}
    final trimmed = raw.trim();
    return trimmed.isEmpty
        ? '请检查 API Key、账户余额与模型名称是否正确'
        : (trimmed.length > 220 ? trimmed.substring(0, 220) : trimmed);
  }
}
