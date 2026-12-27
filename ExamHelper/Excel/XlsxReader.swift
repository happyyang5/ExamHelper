import Foundation
import ZIPFoundation

/// 轻量 xlsx 解析器（基于 ZIPFoundation + XMLParser）
final class XlsxReader {
    var cells: [String: String] = [:]
    var maxRow: Int = 0
    var maxCol: Int = 0

    var rowCount: Int { maxRow + 1 }

    func get(_ row: Int, _ col: Int) -> String {
        return cells["\(row)_\(col)"] ?? ""
    }

    func getRow(_ row: Int) -> [String] {
        return (0...maxCol).map { get(row, $0) }
    }

    static func colFromRef(_ ref: String) -> Int {
        var col = 0
        for c in ref {
            guard let a = c.asciiValue else { break }
            if a >= 65 && a <= 90 {
                col = col * 26 + Int(a - 64)
            } else if a >= 97 && a <= 122 {
                col = col * 26 + Int(a - 96)
            } else {
                break
            }
        }
        return col - 1
    }

    static func parse(data: Data) throws -> XlsxReader {
        // 不写系统 tmp：巨魔（platform-application）下 NSTemporaryDirectory 指向的 tmp 无写权限，
        // 统一落到 App 自己的数据目录（巨魔=共享缓存目录 / 普通=Application Support）下的 tmp 子目录
        let scratch = URL(fileURLWithPath: AppPaths.dataDir, isDirectory: true)
            .appendingPathComponent("tmp", isDirectory: true)
        try? FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        let tmp = scratch.appendingPathComponent("eh-\(UUID().uuidString).xlsx")
        try data.write(to: tmp)
        defer { try? FileManager.default.removeItem(at: tmp) }
        let archive = try Archive(url: tmp, accessMode: .read)

        var shared: [String] = []
        if let entry = archive["xl/sharedStrings.xml"] {
            if let d = try extractData(archive, entry) {
                shared = try SharedStringsParser.parse(d)
            }
        }

        var sheetData: Data? = nil
        for entry in archive {
            if entry.path.hasPrefix("xl/worksheets/") && entry.path.hasSuffix(".xml") {
                sheetData = try extractData(archive, entry)
                break
            }
        }
        guard let sheetXml = sheetData else {
            throw NSError(domain: "XlsxReader", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "xlsx 中找不到工作表数据"])
        }

        let reader = XlsxReader()
        let sheet = try SheetParser.parse(sheetXml, shared: shared)
        reader.cells = sheet.cells
        reader.maxRow = sheet.maxRow
        reader.maxCol = sheet.maxCol
        return reader
    }

    private static func extractData(_ archive: Archive, _ entry: Entry) throws -> Data? {
        var out = Data()
        _ = try archive.extract(entry) { chunk in
            out.append(chunk)
        }
        return out
    }
}