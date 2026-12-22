import Foundation
import Compression

enum RosterImportError: LocalizedError {
    case unsupportedXLS
    case badEncoding
    case badXLSX(String)
    case noData

    var errorDescription: String? {
        switch self {
        case .unsupportedXLS:
            return "暂不支持旧版 .xls 文件，请在 Excel 中另存为 .xlsx 或 CSV 后再导入"
        case .badEncoding:
            return "无法识别文件编码，请使用 UTF-8 编码的 CSV"
        case .badXLSX(let reason):
            return reason
        case .noData:
            return "Excel 文件中没有可读取的学生数据"
        }
    }
}

enum LocalRoster {
    static func parse(filename: String, data: Data) throws -> [(studentNo: String, name: String)] {
        let lower = filename.lowercased()
        let rows: [[String]]
        if lower.hasSuffix(".xlsx") || data.starts(with: [0x50, 0x4B, 0x03, 0x04]) {
            rows = try parseXLSX(data)
        } else if lower.hasSuffix(".xls") {
            throw RosterImportError.unsupportedXLS
        } else {
            rows = try parseCSV(data)
        }
        return extractStudents(rows)
    }

    // MARK: - CSV

    private static func parseCSV(_ data: Data) throws -> [[String]] {
        guard let text = decodeText(data) else { throw RosterImportError.badEncoding }
        var rows: [[String]] = []
        var row: [String] = []
        var cell = ""
        var inQuotes = false
        let chars = Array(text)
        var i = 0
        while i < chars.count {
            let ch = chars[i]
            if inQuotes {
                if ch == "\"" {
                    if i + 1 < chars.count && chars[i + 1] == "\"" {
                        cell.append("\"")
                        i += 1
                    } else {
                        inQuotes = false
                    }
                } else {
                    cell.append(ch)
                }
            } else if ch == "\"" {
                inQuotes = true
            } else if ch == "," {
                row.append(cell)
                cell = ""
            } else if ch == "\r" || ch == "\n" {
                if ch == "\r" && i + 1 < chars.count && chars[i + 1] == "\n" { i += 1 }
                row.append(cell)
                rows.append(row)
                row = []
                cell = ""
            } else {
                cell.append(ch)
            }
            i += 1
        }
        if !cell.isEmpty || !row.isEmpty {
            row.append(cell)
            rows.append(row)
        }
        return rows.map { $0.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) } }
    }

    private static func decodeText(_ data: Data) -> String? {
        if let s = String(data: data, encoding: .utf8) { return s }
        if let s = String(data: data, encoding: .utf16) { return s }
        let gbEncoding = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        if let s = String(data: data, encoding: String.Encoding(rawValue: gbEncoding)) { return s }
        return nil
    }

    // MARK: - XLSX

    private struct ZipEntry {
        let name: String
        let method: UInt16
        let compressedSize: Int
        let uncompressedSize: Int
        let localHeaderOffset: Int
    }

    private static func readU16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        guard offset + 1 < bytes.count else { return 0 }
        return UInt16(bytes[offset]) | (UInt16(bytes[offset + 1]) << 8)
    }

    private static func readU32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        guard offset + 3 < bytes.count else { return 0 }
        return UInt32(bytes[offset])
            | (UInt32(bytes[offset + 1]) << 8)
            | (UInt32(bytes[offset + 2]) << 16)
            | (UInt32(bytes[offset + 3]) << 24)
    }

    private static func zipEntries(_ data: Data) -> [String: ZipEntry] {
        let bytes = [UInt8](data)
        guard bytes.count > 22 else { return [:] }
        var eocd = -1
        let lowerBound = max(0, bytes.count - 22 - 65535)
        var i = bytes.count - 22
        while i >= lowerBound {
            if bytes[i] == 0x50 && bytes[i + 1] == 0x4B && bytes[i + 2] == 0x05 && bytes[i + 3] == 0x06 {
                eocd = i
                break
            }
            i -= 1
        }
        guard eocd >= 0 else { return [:] }
        let total = Int(readU16(bytes, eocd + 10))
        let cdOffset = Int(readU32(bytes, eocd + 16))
        var entries: [String: ZipEntry] = [:]
        var p = cdOffset
        for _ in 0..<total {
            guard p + 46 <= bytes.count, readU32(bytes, p) == 0x0201_4B50 else { break }
            let method = readU16(bytes, p + 10)
            let compSize = Int(readU32(bytes, p + 20))
            let uncompSize = Int(readU32(bytes, p + 24))
            let nameLen = Int(readU16(bytes, p + 28))
            let extraLen = Int(readU16(bytes, p + 30))
            let commentLen = Int(readU16(bytes, p + 32))
            let localOff = Int(readU32(bytes, p + 42))
            guard p + 46 + nameLen <= bytes.count else { break }
            let name = String(bytes: bytes[(p + 46)..<(p + 46 + nameLen)], encoding: .utf8) ?? ""
            entries[name] = ZipEntry(
                name: name,
                method: method,
                compressedSize: compSize,
                uncompressedSize: uncompSize,
                localHeaderOffset: localOff
            )
            p += 46 + nameLen + extraLen + commentLen
        }
        return entries
    }

    private static func inflateRaw(_ data: Data, expectedSize: Int) -> Data? {
        guard expectedSize > 0 else { return Data() }
        var out = Data(count: expectedSize)
        let written = out.withUnsafeMutableBytes { dst -> Int in
            data.withUnsafeBytes { src -> Int in
                guard let dstPtr = dst.bindMemory(to: UInt8.self).baseAddress,
                      let srcPtr = src.bindMemory(to: UInt8.self).baseAddress else { return 0 }
                return compression_decode_buffer(
                    dstPtr, expectedSize, srcPtr, data.count, nil, COMPRESSION_ZLIB
                )
            }
        }
        if written > 0 { return out.prefix(written) }
        return nil
    }

    private static func zipData(_ data: Data, _ entry: ZipEntry) -> Data? {
        let bytes = [UInt8](data)
        let off = entry.localHeaderOffset
        guard off + 30 <= bytes.count, readU32(bytes, off) == 0x0403_4B50 else { return nil }
        let nameLen = Int(readU16(bytes, off + 26))
        let extraLen = Int(readU16(bytes, off + 28))
        let start = off + 30 + nameLen + extraLen
        let end = start + entry.compressedSize
        guard end <= bytes.count else { return nil }
        let raw = Data(bytes[start..<end])
        if entry.method == 0 { return raw }
        if entry.method == 8 {
            if let inflated = inflateRaw(raw, expectedSize: entry.uncompressedSize) {
                return inflated
            }
            if raw.count > 2 {
                return inflateRaw(raw.dropFirst(2), expectedSize: entry.uncompressedSize)
            }
        }
        return nil
    }

    private final class XMLNode {
        let name: String
        var attrs: [String: String]
        var children: [XMLNode] = []
        var text: String = ""

        init(name: String, attrs: [String: String]) {
            self.name = name
            self.attrs = attrs
        }

        func descendants(_ name: String) -> [XMLNode] {
            var out: [XMLNode] = []
            if self.name == name { out.append(self) }
            for child in children {
                out.append(contentsOf: child.descendants(name))
            }
            return out
        }

        func attr(_ key: String) -> String? {
            if let v = attrs[key] { return v }
            if let match = attrs.first(where: { $0.key.hasSuffix(":\(key)") }) { return match.value }
            return nil
        }
    }

    private final class TreeParser: NSObject, XMLParserDelegate {
        var root: XMLNode?
        private var stack: [XMLNode] = []

        private func localName(_ raw: String) -> String {
            if let idx = raw.lastIndex(of: ":") {
                return String(raw[raw.index(after: idx)...])
            }
            return raw
        }

        func parser(
            _ parser: XMLParser,
            didStartElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?,
            attributes attributeDict: [String: String] = [:]
        ) {
            let node = XMLNode(name: localName(elementName), attrs: attributeDict)
            if let parent = stack.last {
                parent.children.append(node)
            } else if root == nil {
                root = node
            }
            stack.append(node)
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            stack.last?.text += string
        }

        func parser(
            _ parser: XMLParser,
            didEndElement elementName: String,
            namespaceURI: String?,
            qualifiedName qName: String?
        ) {
            if !stack.isEmpty { stack.removeLast() }
        }
    }

    private static func parseXML(_ data: Data) -> XMLNode? {
        let parser = XMLParser(data: data)
        let delegate = TreeParser()
        parser.delegate = delegate
        parser.parse()
        return delegate.root
    }

    private static func colIndex(_ ref: String) -> Int {
        var idx = 0
        var seen = false
        for ch in ref.uppercased() {
            guard let ascii = ch.asciiValue, ascii >= 65, ascii <= 90 else { break }
            seen = true
            idx = idx * 26 + Int(ascii - 64)
        }
        return seen ? idx - 1 : 0
    }

    private static func cellText(_ cell: XMLNode, shared: [String]) -> String {
        let type = cell.attr("t") ?? ""
        if type == "inlineStr" {
            return cell.descendants("t").map { $0.text }.joined()
        }
        let v = cell.descendants("v").first?.text ?? ""
        if type == "s" {
            guard let idx = Int(v), idx >= 0, idx < shared.count else { return "" }
            return shared[idx]
        }
        if type == "b" { return v == "1" ? "TRUE" : "FALSE" }
        if v.hasSuffix(".0") { return String(v.dropLast(2)) }
        return v
    }

    private static func parseXLSX(_ content: Data) throws -> [[String]] {
        let entries = zipEntries(content)
        guard !entries.isEmpty else {
            throw RosterImportError.badXLSX("无法读取 Excel 文件，请确认文件为 .xlsx 格式且未损坏")
        }
        var shared: [String] = []
        if let entry = entries["xl/sharedStrings.xml"], let data = zipData(content, entry), let root = parseXML(data) {
            for si in root.descendants("si") {
                shared.append(si.descendants("t").map { $0.text }.joined())
            }
        }
        var sheetPaths: [String] = []
        if let wbEntry = entries["xl/workbook.xml"],
           let relEntry = entries["xl/_rels/workbook.xml.rels"],
           let wbData = zipData(content, wbEntry),
           let relData = zipData(content, relEntry),
           let wbRoot = parseXML(wbData),
           let relRoot = parseXML(relData) {
            var relMap: [String: String] = [:]
            for rel in relRoot.descendants("Relationship") {
                if let id = rel.attr("Id"), let target = rel.attr("Target") {
                    relMap[id] = target
                }
            }
            for sheet in wbRoot.descendants("sheet") {
                guard let rid = sheet.attr("id"), var target = relMap[rid] else { continue }
                while target.hasPrefix("/") { target.removeFirst() }
                if !target.hasPrefix("xl/") { target = "xl/" + target }
                if entries[target] != nil { sheetPaths.append(target) }
            }
        }
        if sheetPaths.isEmpty {
            sheetPaths = entries.keys.filter { $0.hasPrefix("xl/worksheets/") && $0.hasSuffix(".xml") }.sorted()
        }
        for path in sheetPaths {
            guard let entry = entries[path], let data = zipData(content, entry), let root = parseXML(data) else { continue }
            guard let sheetData = root.descendants("sheetData").first else { continue }
            var rows: [[String]] = []
            for row in sheetData.children where row.name == "row" {
                var cells: [String] = []
                for cell in row.children where cell.name == "c" {
                    let idx = colIndex(cell.attr("r") ?? "")
                    let text = cellText(cell, shared: shared).trimmingCharacters(in: .whitespacesAndNewlines)
                    while cells.count <= idx { cells.append("") }
                    cells[idx] = text
                }
                if cells.contains(where: { !$0.isEmpty }) {
                    rows.append(cells)
                }
            }
            if !rows.isEmpty { return rows }
        }
        throw RosterImportError.noData
    }

    // MARK: - Student extraction (mirrors server logic)

    private static let headerWords: Set<String> = ["姓名", "名字", "学号", "序号", "学生", "性别", "班级"]
    private static let titleWords = ["花名册", "名单", "名册", "学生信息", "人数", "统计表"]
    private static let nameRegex = try! NSRegularExpression(pattern: "^[\\u4e00-\\u9fff·•]{2,12}$")
    private static let asciiIdRegex = try! NSRegularExpression(pattern: "^[A-Za-z0-9-]+$")
    private static let cjkRegex = try! NSRegularExpression(pattern: "[\\u4e00-\\u9fff]")

    private static func matches(_ regex: NSRegularExpression, _ text: String) -> Bool {
        let range = NSRange(text.startIndex..<text.endIndex, in: text)
        return regex.firstMatch(in: text, range: range) != nil
    }

    private static func looksLikeName(_ text: String) -> Bool {
        matches(nameRegex, text)
    }

    private static func extractStudents(_ rows: [[String]]) -> [(studentNo: String, name: String)] {
        var parsed: [(studentNo: String, name: String)] = []
        for raw in rows {
            let cells = raw.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            let nonEmpty = cells.filter { !$0.isEmpty }
            if nonEmpty.isEmpty { continue }
            if nonEmpty.contains(where: { headerWords.contains($0) }) { continue }
            let firstLower = nonEmpty[0].lowercased()
            if ["student_no", "studentno", "no", "name", "id"].contains(firstLower) { continue }
            let joined = nonEmpty.joined()
            if joined.contains("学号") && joined.contains("姓名") { continue }
            if nonEmpty.count == 1 {
                let only = nonEmpty[0]
                if titleWords.contains(where: { only.contains($0) }) { continue }
                if looksLikeName(only) || !matches(cjkRegex, only) || only.count <= 4 {
                    parsed.append(("", only))
                }
                continue
            }
            if matches(asciiIdRegex, nonEmpty[0]) && looksLikeName(nonEmpty[1]) {
                parsed.append((nonEmpty[0], nonEmpty[1]))
                continue
            }
            let names = nonEmpty.filter { looksLikeName($0) }
            if !names.isEmpty {
                for name in names { parsed.append(("", name)) }
                continue
            }
            if nonEmpty.count >= 2 {
                parsed.append((nonEmpty[0], nonEmpty[1]))
            }
        }
        return parsed
    }
}
