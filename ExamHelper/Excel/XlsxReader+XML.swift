import Foundation

/// sharedStrings.xml 解析
final class SharedStringsParser: NSObject, XMLParserDelegate {
    var strings: [String] = []
    private var current: String? = nil
    private var inT = false

    static func parse(_ data: Data) throws -> [String] {
        let parser = XMLParser(data: data)
        let delegate = SharedStringsParser()
        parser.delegate = delegate
        parser.parse()
        return delegate.strings
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        if elementName == "si" {
            current = ""
        } else if elementName == "t" && current != nil {
            inT = true
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inT { current?.append(string) }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        if elementName == "t" {
            inT = false
        } else if elementName == "si" {
            if let c = current { strings.append(c) }
            current = nil
        }
    }
}

/// worksheet xml 解析
final class SheetParser: NSObject, XMLParserDelegate {
    var cells: [String: String] = [:]
    var maxRow = 0
    var maxCol = 0

    private var shared: [String] = []
    private var row = -1
    private var col = -1
    private var cellType = ""
    private var value = ""
    private var inValue = false
    private var inInline = false

    static func parse(_ data: Data, shared: [String]) throws -> SheetParser {
        let parser = XMLParser(data: data)
        let delegate = SheetParser()
        delegate.shared = shared
        parser.delegate = delegate
        if !parser.parse() {
            throw parser.parserError ?? NSError(domain: "SheetParser", code: 1,
                userInfo: [NSLocalizedDescriptionKey: "工作表解析失败"])
        }
        return delegate
    }

    func parser(_ parser: XMLParser, didStartElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?,
                attributes attributeDict: [String: String] = [:]) {
        switch elementName {
        case "row":
            if let r = attributeDict["r"], let n = Int(r) {
                row = n - 1
            } else {
                row += 1
            }
            col = -1
        case "c":
            let ref = attributeDict["r"] ?? ""
            cellType = attributeDict["t"] ?? ""
            value = ""
            if !ref.isEmpty {
                col = XlsxReader.colFromRef(ref)
            } else {
                col += 1
            }
            inInline = (cellType == "inlineStr")
        case "v":
            inValue = true
        case "is":
            inInline = true
        case "t":
            if inInline { inValue = true }
        default:
            break
        }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) {
        if inValue { value += string }
    }

    func parser(_ parser: XMLParser, didEndElement elementName: String,
                namespaceURI: String?, qualifiedName qName: String?) {
        if elementName == "v" || elementName == "t" {
            inValue = false
        } else if elementName == "is" {
            inInline = false
        } else if elementName == "c" {
            if row >= 0 && col >= 0 {
                var v = value
                if cellType == "s" {
                    if let idx = Int(v.trimmingCharacters(in: .whitespacesAndNewlines)),
                       idx >= 0 && idx < shared.count {
                        v = shared[idx]
                    }
                }
                if !v.isEmpty {
                    cells["\(row)_\(col)"] = v
                    if row > maxRow { maxRow = row }
                    if col > maxCol { maxCol = col }
                }
            }
            value = ""
        }
    }
}