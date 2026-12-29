import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:archive/archive.dart';
import 'package:syncfusion_flutter_pdf/pdf.dart';
import 'package:xml/xml.dart';
import 'importers/ics_csv_service.dart';

// MARK: - 100% 纯 Dart 跨平台离线办公文档提取器（同时支持 Android / iOS / HarmonyOS）
// 支持提取 .pdf / .docx / .xlsx / .doc / .xls / .csv / .txt 中的公文段落与全校多工作表 Excel 表格
class ExtractedOfficeDocument {
  final String fileName;
  final String typeDescription;
  final String extractedText;

  ExtractedOfficeDocument({
    required this.fileName,
    required this.typeDescription,
    required this.extractedText,
  });

  int get characterCount => extractedText.length;
}

class LocalDocumentExtractor {
  static Future<ExtractedOfficeDocument> extractFromFile(File file) async {
    final bytes = await file.readAsBytes();
    final name = file.uri.pathSegments.isNotEmpty
        ? file.uri.pathSegments.last
        : file.path.split(Platform.pathSeparator).last;
    return extractFromBytes(bytes: bytes, fileName: name);
  }

  static ExtractedOfficeDocument extractFromBytes({
    required Uint8List bytes,
    required String fileName,
  }) {
    final ext = fileName.contains('.') ? fileName.split('.').last.toLowerCase() : '';
    String text = '';
    String label = '办公文档';

    switch (ext) {
      case 'pdf':
        label = 'PDF 公文';
        text = _extractPdf(bytes);
        break;
      case 'docx':
        label = 'Word 文档 (.docx)';
        text = _extractDocx(bytes);
        break;
      case 'xlsx':
        label = 'Excel 表格 (.xlsx)';
        text = _extractXlsx(bytes);
        break;
      case 'doc':
      case 'xls':
        label = ext == 'xls' ? '旧版 Excel (.xls)' : '旧版 Word (.doc)';
        text = _extractLegacyBinaryOfficeText(bytes);
        break;
      case 'csv':
      case 'tsv':
      case 'txt':
      case 'md':
        label = '${ext.toUpperCase()} 文本';
        text = IcsAndCsvService.decodeChineseBytes(bytes);
        break;
      default:
        text = IcsAndCsvService.decodeChineseBytes(bytes);
    }

    final normalized = text.replaceAll('\r\n', '\n').trim();
    if (normalized.isEmpty) {
      throw Exception('未能从《$fileName》提取出可读文字（若是纯扫描图片 PDF，建议复制通知文本粘贴使用）');
    }

    return ExtractedOfficeDocument(
      fileName: fileName,
      typeDescription: label,
      extractedText: normalized,
    );
  }

  // MARK: - 1. 纯 Dart PDF 提取 (syncfusion_flutter_pdf)
  static String _extractPdf(Uint8List bytes) {
    final document = PdfDocument(inputBytes: bytes);
    try {
      final extractor = PdfTextExtractor(document);
      final pages = <String>[];
      for (int i = 0; i < document.pages.count; i++) {
        final pageText =
            extractor.extractText(startPageIndex: i, endPageIndex: i).trim();
        if (pageText.isNotEmpty) {
          pages.add('【第 ${i + 1} 页】\n$pageText');
        }
      }
      return pages.join('\n\n');
    } finally {
      document.dispose();
    }
  }

  // MARK: - 2. 纯 Dart .docx OOXML 提取（完整保留段落与内嵌表格）
  static String _extractDocx(Uint8List bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);
    final docEntry = archive.findFile('word/document.xml');
    if (docEntry == null) {
      throw Exception('未在 .docx 中找到 word/document.xml');
    }
    final xmlStr = utf8.decode(docEntry.content as List<int>, allowMalformed: true);
    final doc = XmlDocument.parse(xmlStr);
    final body = doc.findAllElements('w:body').firstOrNull;
    if (body == null) return doc.innerText;

    final lines = <String>[];
    for (final node in body.children.whereType<XmlElement>()) {
      if (node.name.qualified == 'w:p') {
        final pText = node.findAllElements('w:t').map((e) => e.innerText).join().trim();
        if (pText.isNotEmpty) lines.add(pText);
      } else if (node.name.qualified == 'w:tbl') {
        for (final tr in node.findAllElements('w:tr')) {
          final cells = tr.findElements('w:tc').map((tc) {
            return tc
                .findAllElements('w:p')
                .map((p) => p.findAllElements('w:t').map((t) => t.innerText).join())
                .join(' ')
                .replaceAll(RegExp(r'\s+'), ' ')
                .trim();
          }).toList();
          if (cells.any((c) => c.isNotEmpty)) {
            lines.add('| ${cells.join(' | ')} |');
          }
        }
      }
    }
    return lines.join('\n');
  }

  // MARK: - 3. 纯 Dart .xlsx OOXML 提取（遍历全部工作表 + 精确列对齐还原 Markdown 表格）
  static String _extractXlsx(Uint8List bytes) {
    final archive = ZipDecoder().decodeBytes(bytes);

    final sharedStrings = <String>[];
    final sstFile = archive.findFile('xl/sharedStrings.xml');
    if (sstFile != null) {
      final sstDoc = XmlDocument.parse(
        utf8.decode(sstFile.content as List<int>, allowMalformed: true),
      );
      for (final si in sstDoc.findAllElements('si')) {
        sharedStrings.add(si.findAllElements('t').map((t) => t.innerText).join());
      }
    }

    final sheetNames = <String>[];
    final wbFile = archive.findFile('xl/workbook.xml');
    if (wbFile != null) {
      final wbDoc = XmlDocument.parse(
        utf8.decode(wbFile.content as List<int>, allowMalformed: true),
      );
      for (final sh in wbDoc.findAllElements('sheet')) {
        final n = sh.getAttribute('name');
        if (n != null) sheetNames.add(n);
      }
    }

    final sheetFiles = archive.files
        .where((f) =>
            f.isFile &&
            f.name.startsWith('xl/worksheets/sheet') &&
            f.name.endsWith('.xml'))
        .toList()
      ..sort((a, b) {
        final na = int.tryParse(a.name.replaceAll(RegExp(r'\D'), '')) ?? 0;
        final nb = int.tryParse(b.name.replaceAll(RegExp(r'\D'), '')) ?? 0;
        return na.compareTo(nb);
      });

    final sections = <String>[];
    for (int idx = 0; idx < sheetFiles.length; idx++) {
      final sf = sheetFiles[idx];
      final xmlDoc = XmlDocument.parse(
        utf8.decode(sf.content as List<int>, allowMalformed: true),
      );
      final sheetTitle = idx < sheetNames.length ? sheetNames[idx] : '工作表${idx + 1}';
      final mdRows = <String>[];

      for (final rowEl in xmlDoc.findAllElements('row')) {
        final colMap = <int, String>{};
        int maxCol = 0;

        for (final cEl in rowEl.findElements('c')) {
          final ref = cEl.getAttribute('r') ?? 'A1';
          final colIdx = _excelColIndex(ref);
          final cType = cEl.getAttribute('t') ?? '';
          final rawVal = cEl.findElements('v').firstOrNull?.innerText ??
              cEl.findAllElements('t').map((e) => e.innerText).join();

          String resolved = rawVal.trim();
          if (cType == 's') {
            final sIdx = int.tryParse(resolved);
            if (sIdx != null && sIdx >= 0 && sIdx < sharedStrings.length) {
              resolved = sharedStrings[sIdx];
            }
          }
          if (resolved.isNotEmpty) {
            colMap[colIdx] = resolved.replaceAll('\n', ' ').trim();
            if (colIdx > maxCol) maxCol = colIdx;
          }
        }

        if (colMap.isNotEmpty) {
          final cap = maxCol > 35 ? 35 : maxCol;
          final cells = List.generate(cap + 1, (i) => colMap[i] ?? '');
          mdRows.add('| ${cells.join(' | ')} |');
        }
      }

      if (mdRows.isNotEmpty) {
        sections.add('### 工作表：$sheetTitle\n${mdRows.join('\n')}');
      }
    }
    return sections.join('\n\n');
  }

  static int _excelColIndex(String ref) {
    int col = 0;
    for (final code in ref.toUpperCase().codeUnits) {
      if (code >= 65 && code <= 90) {
        col = col * 26 + (code - 64);
      } else {
        break;
      }
    }
    return col > 0 ? col - 1 : 0;
  }

  // MARK: - 4. 老格式 97-2003 二进制 .doc / .xls 的纯 Dart UTF-16LE 中文连续文本流扫描提取
  static String _extractLegacyBinaryOfficeText(Uint8List bytes) {
    // 若实为重命名的 ZIP (.docx/.xlsx) 或纯文本/HTML 伪装成 .xls，优先自动识别
    if (bytes.length > 4 && bytes[0] == 0x50 && bytes[1] == 0x4B) {
      try {
        return _extractXlsx(bytes);
      } catch (_) {
        try {
          return _extractDocx(bytes);
        } catch (_) {}
      }
    }
    final maybeHtml = IcsAndCsvService.decodeChineseBytes(bytes);
    if (maybeHtml.contains('<table') || maybeHtml.contains('<html')) {
      return maybeHtml
          .replaceAll(RegExp(r'<script[\s\S]*?</script>|<style[\s\S]*?</style>'), ' ')
          .replaceAll(RegExp(r'</tr\s*>', caseSensitive: false), '\n')
          .replaceAll(RegExp(r'</td\s*>|</th\s*>', caseSensitive: false), ' | ')
          .replaceAll(RegExp(r'<[^>]+>'), ' ')
          .replaceAll(RegExp(r'[ \t]+'), ' ');
    }

    // OLE2 Compound Binary (.doc / .xls) 内部中文段落与单元格均按 UTF-16LE 存储连续宽字符
    final chunks = <String>[];
    for (final offset in [0, 1]) {
      final buf = StringBuffer();
      for (int i = offset; i + 1 < bytes.length; i += 2) {
        final code = bytes[i] | (bytes[i + 1] << 8);
        final isReadableCjkOrAscii = (code >= 0x4E00 && code <= 0x9FFF) ||
            (code >= 0x3000 && code <= 0x303F) ||
            (code >= 0xFF00 && code <= 0xFFEF) ||
            (code >= 0x20 && code <= 0x7E) ||
            code == 0x0A ||
            code == 0x09;
        if (isReadableCjkOrAscii) {
          buf.writeCharCode(code);
        } else {
          if (buf.length >= 4) {
            final s = buf.toString().trim();
            // 至少含有一个中文字符或连续有效数字日期才保留，剔除二进制噪声
            if (RegExp(r'[\u4e00-\u9fa5]|\d{4}[-/年]\d{1,2}').hasMatch(s)) {
              chunks.add(s);
            }
          }
          buf.clear();
        }
      }
    }
    return chunks.toSet().join('\n');
  }
}
