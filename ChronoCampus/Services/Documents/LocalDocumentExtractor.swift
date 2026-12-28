import Foundation
import PDFKit
import Compression
import WebKit

// MARK: - 离线办公文档文本与表格提取引擎（零第三方 C 库依赖）
// 专门服务于“一键读懂垃圾话通知”：离线提取 .pdf / .docx / .xlsx / .doc / .xls / .csv / .txt 中的公文段落与全校大表格
public enum LocalDocumentExtractor {

    public struct ExtractedDocument: Sendable {
        public let fileName: String
        public let fileTypeDescription: String
        public let extractedText: String
        public let characterCount: Int
    }

    public static func extract(from fileURL: URL) async throws -> ExtractedDocument {
        let shouldStopAccessing = fileURL.startAccessingSecurityScopedResource()
        defer {
            if shouldStopAccessing {
                fileURL.stopAccessingSecurityScopedResource()
            }
        }

        let ext = fileURL.pathExtension.lowercased()
        let fileName = fileURL.lastPathComponent

        // 将文件拷贝至临时目录，确保离线读取与 WebKit 沙盒预览稳定
        let tempDir = FileManager.default.temporaryDirectory.appendingPathComponent("cc_doc_\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: tempDir) }

        let localCopy = tempDir.appendingPathComponent(fileName)
        try FileManager.default.copyItem(at: fileURL, to: localCopy)
        let data = try Data(contentsOf: localCopy)

        let rawContent: String
        let typeLabel: String

        switch ext {
        case "pdf":
            typeLabel = "PDF 公文"
            rawContent = try extractPDF(url: localCopy)

        case "docx":
            typeLabel = "Word 文档 (.docx)"
            if let xmlText = try? extractDOCXViaOOXML(data: data), !xmlText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                rawContent = xmlText
            } else {
                rawContent = try await extractViaQuickLookWebView(fileURL: localCopy, readDir: tempDir)
            }

        case "xlsx":
            typeLabel = "Excel 表格 (.xlsx)"
            if let sheetText = try? extractXLSXViaOOXML(data: data), !sheetText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                rawContent = sheetText
            } else {
                rawContent = try await extractViaQuickLookWebView(fileURL: localCopy, readDir: tempDir)
            }

        case "doc", "xls", "rtf":
            typeLabel = ext == "xls" ? "Excel 表格 (.xls)" : "Word 文档 (.\(ext))"
            rawContent = try await extractViaQuickLookWebView(fileURL: localCopy, readDir: tempDir)

        case "csv", "tsv", "txt", "md":
            typeLabel = ext.uppercased() + " 文本"
            guard let txt = ICSAndCSVImportAdapter.decodeChineseText(data) else {
                throw NSError(domain: "DocExtractor", code: 10, userInfo: [NSLocalizedDescriptionKey: "无法识别该文本文件的字符编码"])
            }
            rawContent = txt

        default:
            typeLabel = "办公文档"
            if let txt = ICSAndCSVImportAdapter.decodeChineseText(data), !txt.contains("\0") {
                rawContent = txt
            } else {
                rawContent = try await extractViaQuickLookWebView(fileURL: localCopy, readDir: tempDir)
            }
        }

        let normalized = rawContent
            .replacingOccurrences(of: "\r\n", with: "\n")
            .trimmingCharacters(in: .whitespacesAndNewlines)

        guard !normalized.isEmpty else {
            throw NSError(
                domain: "DocExtractor",
                code: 20,
                userInfo: [NSLocalizedDescriptionKey: "未能从《\(fileName)》提取出有效文字（若为纯图片扫描件 PDF，建议直接复制文字使用）"]
            )
        }

        return ExtractedDocument(
            fileName: fileName,
            fileTypeDescription: typeLabel,
            extractedText: normalized,
            characterCount: normalized.count
        )
    }

    // MARK: - 1. PDFKit 原生提取
    private static func extractPDF(url: URL) throws -> String {
        guard let pdf = PDFDocument(url: url), pdf.pageCount > 0 else {
            throw NSError(domain: "DocExtractor", code: 1, userInfo: [NSLocalizedDescriptionKey: "无法打开 PDF 文件"])
        }
        var pages: [String] = []
        for idx in 0..<pdf.pageCount {
            if let text = pdf.page(at: idx)?.string?.trimmingCharacters(in: .whitespacesAndNewlines),
               !text.isEmpty {
                pages.append("【第 \(idx + 1) 页】\n\(text)")
            }
        }
        return pages.joined(separator: "\n\n")
    }

    // MARK: - 2. .docx 原生 OOXML 提取（完整保留段落与 Word 内嵌表格行列）
    private static func extractDOCXViaOOXML(data: Data) throws -> String {
        let entries = try MiniZipReader.extractEntries(from: data)
        guard let docXML = entries["word/document.xml"] else {
            throw NSError(domain: "DocExtractor", code: 2, userInfo: [NSLocalizedDescriptionKey: "缺少 word/document.xml"])
        }
        let parser = WordDocumentXMLParser()
        return parser.parse(xmlData: docXML)
    }

    // MARK: - 3. .xlsx 原生 OOXML 提取（全工作表遍历 + 还原空列对齐 Markdown/TSV 表格）
    private static func extractXLSXViaOOXML(data: Data) throws -> String {
        let entries = try MiniZipReader.extractEntries(from: data)

        // 读取共享字符串表
        var sharedStrings: [String] = []
        if let sstData = entries["xl/sharedStrings.xml"] {
            sharedStrings = XLSXSharedStringsXMLParser().parse(xmlData: sstData)
        }

        // 读取工作表名称列表
        var sheetNames: [String] = []
        if let wbData = entries["xl/workbook.xml"] {
            sheetNames = XLSXWorkbookXMLParser().parseSheetNames(xmlData: wbData)
        }

        let sheetKeys = entries.keys
            .filter { $0.hasPrefix("xl/worksheets/sheet") && $0.hasSuffix(".xml") }
            .sorted { a, b in
                let na = Int(a.filter(\.isNumber)) ?? 0
                let nb = Int(b.filter(\.isNumber)) ?? 0
                return na < nb
            }

        var sections: [String] = []
        for (idx, key) in sheetKeys.enumerated() {
            guard let sheetXML = entries[key] else { continue }
            let rows = XLSXSheetXMLParser(sharedStrings: sharedStrings).parseRows(xmlData: sheetXML)
            guard !rows.isEmpty else { continue }
            let title = idx < sheetNames.count ? sheetNames[idx] : "工作表\(idx + 1)"
            let formattedRows = rows.map { row in
                "| " + row.map { $0.replacingOccurrences(of: "\n", with: " ") }.joined(separator: " | ") + " |"
            }.joined(separator: "\n")
            sections.append("### 工作表：\(title)\n\(formattedRows)")
        }

        return sections.joined(separator: "\n\n")
    }

    // MARK: - 4. 老格式 .doc / .xls 的系统 WebKit QuickLook 离线提取
    @MainActor
    private static func extractViaQuickLookWebView(fileURL: URL, readDir: URL) async throws -> String {
        let extractor = OffscreenWebDocumentReader()
        return try await extractor.readText(fileURL: fileURL, allowingReadAccessTo: readDir)
    }
}

// MARK: - 轻量纯 Swift ZIP 解压器（使用 Apple 原生 Compression 框架 COMPRESSION_ZLIB）
private enum MiniZipReader {
    static func extractEntries(from archive: Data) throws -> [String: Data] {
        let bytes = [UInt8](archive)
        let count = bytes.count
        guard count >= 22 else { return [:] }

        // 从尾部向前搜索 End of Central Directory (0x06054b50)
        var eocdOffset: Int?
        let minSearch = max(0, count - 65557)
        for i in stride(from: count - 22, through: minSearch, by: -1) {
            if bytes[i] == 0x50 && bytes[i + 1] == 0x4B && bytes[i + 2] == 0x05 && bytes[i + 3] == 0x06 {
                eocdOffset = i
                break
            }
        }
        guard let eocd = eocdOffset else { return [:] }

        let totalEntries = Int(readU16(bytes, eocd + 10))
        let cdOffset = Int(readU32(bytes, eocd + 16))
        guard cdOffset < count else { return [:] }

        var result: [String: Data] = [:]
        var cursor = cdOffset

        for _ in 0..<totalEntries {
            guard cursor + 46 <= count,
                  bytes[cursor] == 0x50, bytes[cursor + 1] == 0x4B,
                  bytes[cursor + 2] == 0x01, bytes[cursor + 3] == 0x02 else { break }

            let method = readU16(bytes, cursor + 10)
            let compSize = Int(readU32(bytes, cursor + 20))
            let uncompSize = Int(readU32(bytes, cursor + 24))
            let nameLen = Int(readU16(bytes, cursor + 28))
            let extraLen = Int(readU16(bytes, cursor + 30))
            let commentLen = Int(readU16(bytes, cursor + 32))
            let localHeaderOffset = Int(readU32(bytes, cursor + 42))

            guard cursor + 46 + nameLen <= count else { break }
            let nameData = Data(bytes[(cursor + 46)..<(cursor + 46 + nameLen)])
            let entryName = String(data: nameData, encoding: .utf8) ?? ""

            cursor += 46 + nameLen + extraLen + commentLen

            // 仅解压我们需要的 XML 条目，节省内存
            guard entryName.hasSuffix(".xml"),
                  localHeaderOffset + 30 <= count,
                  bytes[localHeaderOffset] == 0x50, bytes[localHeaderOffset + 1] == 0x4B,
                  bytes[localHeaderOffset + 2] == 0x03, bytes[localHeaderOffset + 3] == 0x04 else {
                continue
            }

            let localNameLen = Int(readU16(bytes, localHeaderOffset + 26))
            let localExtraLen = Int(readU16(bytes, localHeaderOffset + 28))
            let dataStart = localHeaderOffset + 30 + localNameLen + localExtraLen
            guard dataStart + compSize <= count else { continue }

            let payload = Data(bytes[dataStart..<(dataStart + compSize)])
            if method == 0 {
                result[entryName] = payload
            } else if method == 8, uncompSize > 0, uncompSize < 50_000_000 {
                if let inflated = inflateRawDeflate(payload, expectedSize: uncompSize) {
                    result[entryName] = inflated
                }
            }
        }
        return result
    }

    private static func inflateRawDeflate(_ compressed: Data, expectedSize: Int) -> Data? {
        let dstCapacity = max(expectedSize + 1024, 4096)
        var dstBuffer = [UInt8](repeating: 0, count: dstCapacity)
        let decodedBytes = compressed.withUnsafeBytes { srcPtr -> Int in
            guard let base = srcPtr.bindMemory(to: UInt8.self).baseAddress else { return 0 }
            return compression_decode_buffer(
                &dstBuffer,
                dstCapacity,
                base,
                compressed.count,
                nil,
                COMPRESSION_ZLIB
            )
        }
        guard decodedBytes > 0 else { return nil }
        return Data(dstBuffer.prefix(decodedBytes))
    }

    private static func readU16(_ b: [UInt8], _ o: Int) -> UInt16 {
        UInt16(b[o]) | (UInt16(b[o + 1]) << 8)
    }

    private static func readU32(_ b: [UInt8], _ o: Int) -> UInt32 {
        UInt32(b[o]) | (UInt32(b[o + 1]) << 8) | (UInt32(b[o + 2]) << 16) | (UInt32(b[o + 3]) << 24)
    }
}

// MARK: - Word / Excel OOXML 解析器
private final class WordDocumentXMLParser: NSObject, XMLParserDelegate {
    private var outputLines: [String] = []
    private var currentParagraph = ""
    private var inTable = false
    private var currentRowCells: [String] = []
    private var currentCellText = ""
    private var inTextNode = false

    func parse(xmlData: Data) -> String {
        let parser = XMLParser(data: xmlData)
        parser.delegate = self
        parser.parse()
        return outputLines.joined(separator: "\n")
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        switch elementName {
        case "w:tbl":
            inTable = true
        case "w:tr":
            currentRowCells = []
        case "w:tc":
            currentCellText = ""
        case "w:p":
            if !inTable { currentParagraph = "" }
        case "w:t":
            inTextNode = true
        case "w:tab":
            if inTable { currentCellText += " " } else { currentParagraph += "\t" }
        case "w:br":
            if inTable { currentCellText += " " } else { currentParagraph += "\n" }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        guard inTextNode else { return }
        if inTable {
            currentCellText += string
        } else {
            currentParagraph += string
        }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        switch elementName {
        case "w:t":
            inTextNode = false
        case "w:p":
            if inTable {
                if !currentCellText.hasSuffix(" ") && !currentCellText.isEmpty {
                    currentCellText += " "
                }
            } else {
                let trimmed = currentParagraph.trimmingCharacters(in: .whitespacesAndNewlines)
                if !trimmed.isEmpty { outputLines.append(trimmed) }
            }
        case "w:tc":
            currentRowCells.append(currentCellText.trimmingCharacters(in: .whitespacesAndNewlines))
        case "w:tr":
            if currentRowCells.contains(where: { !$0.isEmpty }) {
                outputLines.append("| " + currentRowCells.joined(separator: " | ") + " |")
            }
        case "w:tbl":
            inTable = false
        default:
            break
        }
    }
}

private final class XLSXSharedStringsXMLParser: NSObject, XMLParserDelegate {
    private var items: [String] = []
    private var current = ""
    private var inSI = false
    private var inT = false

    func parse(xmlData: Data) -> [String] {
        let parser = XMLParser(data: xmlData)
        parser.delegate = self
        parser.parse()
        return items
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        if elementName == "si" {
            inSI = true
            current = ""
        } else if inSI && elementName == "t" {
            inT = true
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inSI && inT { current += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        if elementName == "t" {
            inT = false
        } else if elementName == "si" {
            inSI = false
            items.append(current)
        }
    }
}

private final class XLSXWorkbookXMLParser: NSObject, XMLParserDelegate {
    private var names: [String] = []

    func parseSheetNames(xmlData: Data) -> [String] {
        let parser = XMLParser(data: xmlData)
        parser.delegate = self
        parser.parse()
        return names
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        if elementName == "sheet", let name = attributeDict["name"] {
            names.append(name)
        }
    }
}

private final class XLSXSheetXMLParser: NSObject, XMLParserDelegate {
    private let sharedStrings: [String]
    private var rows: [[String]] = []
    private var currentRow: [Int: String] = [:]
    private var maxColInRow = 0
    private var currentCellCol = 0
    private var currentCellType = ""
    private var currentValue = ""
    private var inValue = false

    init(sharedStrings: [String]) {
        self.sharedStrings = sharedStrings
    }

    func parseRows(xmlData: Data) -> [[String]] {
        let parser = XMLParser(data: xmlData)
        parser.delegate = self
        parser.parse()
        return rows
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String, namespaceURI: String?, qualifiedName qName: String?, attributes attributeDict: [String: String] = [:]) {
        switch elementName {
        case "row":
            currentRow = [:]
            maxColInRow = 0
        case "c":
            let ref = attributeDict["r"] ?? "A1"
            currentCellCol = Self.columnIndex(from: ref)
            currentCellType = attributeDict["t"] ?? ""
            currentValue = ""
        case "v", "t":
            inValue = true
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inValue { currentValue += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String, namespaceURI: String?, qualifiedName qName: String?) {
        switch elementName {
        case "v", "t":
            inValue = false
        case "c":
            let trimmed = currentValue.trimmingCharacters(in: .whitespacesAndNewlines)
            let resolved: String
            if currentCellType == "s", let idx = Int(trimmed), idx >= 0, idx < sharedStrings.count {
                resolved = sharedStrings[idx]
            } else {
                resolved = trimmed
            }
            if !resolved.isEmpty {
                currentRow[currentCellCol] = resolved
                maxColInRow = max(maxColInRow, currentCellCol)
            }
        case "row":
            if !currentRow.isEmpty {
                let cappedMax = min(maxColInRow, 40)
                let arr = (0...cappedMax).map { currentRow[$0] ?? "" }
                if arr.contains(where: { !$0.isEmpty }) {
                    rows.append(arr)
                }
            }
        default:
            break
        }
    }

    private static func columnIndex(from cellRef: String) -> Int {
        var col = 0
        for ch in cellRef.uppercased() {
            guard ch >= "A" && ch <= "Z" else { break }
            col = col * 26 + Int(ch.asciiValue! - Character("A").asciiValue! + 1)
        }
        return max(0, col - 1)
    }
}

// MARK: - 隐藏 WKWebView QuickLook 离线文档提取器（兼容老格式 .doc / .xls）
@MainActor
private final class OffscreenWebDocumentReader: NSObject, WKNavigationDelegate {
    private var webView: WKWebView?
    private var continuation: CheckedContinuation<String, Error>?

    func readText(fileURL: URL, allowingReadAccessTo dir: URL) async throws -> String {
        let config = WKWebViewConfiguration()
        let wv = WKWebView(frame: CGRect(x: 0, y: 0, width: 800, height: 1000), configuration: config)
        wv.navigationDelegate = self
        self.webView = wv

        return try await withCheckedThrowingContinuation { (cont: CheckedContinuation<String, Error>) in
            self.continuation = cont
            wv.loadFileURL(fileURL, allowingReadAccessTo: dir)

            // 超时保护（8 秒）
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(8))
                guard let self, let pending = self.continuation else { return }
                self.continuation = nil
                pending.resume(throwing: NSError(domain: "DocExtractor", code: 408, userInfo: [NSLocalizedDescriptionKey: "解析老格式文档超时，建议另存为 .docx / .xlsx / .pdf 后重试"]))
                self.webView = nil
            }
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        let js = """
        (function() {
            var tables = document.querySelectorAll('table');
            if (tables.length > 0) {
                var out = [];
                tables.forEach(function(tbl, idx) {
                    var rows = tbl.querySelectorAll('tr');
                    rows.forEach(function(tr) {
                        var cells = Array.from(tr.querySelectorAll('th,td')).map(function(c) {
                            return (c.innerText || '').replace(/\\s+/g, ' ').trim();
                        });
                        if (cells.some(function(x){ return x.length > 0; })) {
                            out.push('| ' + cells.join(' | ') + ' |');
                        }
                    });
                });
                var bodyTxt = (document.body && document.body.innerText) ? document.body.innerText : '';
                return out.length > 3 ? (bodyTxt + '\\n\\n' + out.join('\\n')) : bodyTxt;
            }
            return (document.body && document.body.innerText) ? document.body.innerText : '';
        })();
        """
        webView.evaluateJavaScript(js) { [weak self] result, error in
            guard let self, let cont = self.continuation else { return }
            self.continuation = nil
            self.webView = nil
            if let error {
                cont.resume(throwing: error)
            } else {
                cont.resume(returning: (result as? String) ?? "")
            }
        }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        finishWithError(error)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        finishWithError(error)
    }

    private func finishWithError(_ error: Error) {
        guard let cont = continuation else { return }
        continuation = nil
        webView = nil
        cont.resume(throwing: error)
    }
}
