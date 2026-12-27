import Foundation
import SQLite3

let SQLITE_TRANSIENT = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

/// 本地题库（SQLite，表结构与安卓版一致）
final class QuestionDb {

    static let shared = QuestionDb()

    var db: OpaquePointer?
    let lock = NSRecursiveLock()
    let path: String

    init() {
        let fm = FileManager.default
        let dir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        try? fm.createDirectory(at: dir, withIntermediateDirectories: true)
        path = dir.appendingPathComponent("examhelper.db").path
        if sqlite3_open(path, &db) == SQLITE_OK {
            _ = exec("CREATE TABLE IF NOT EXISTS question (" +
                "_id INTEGER PRIMARY KEY AUTOINCREMENT, " +
                "type INTEGER NOT NULL DEFAULT 1, " +
                "stem TEXT NOT NULL, " +
                "norm TEXT NOT NULL DEFAULT '', " +
                "options TEXT NOT NULL DEFAULT '', " +
                "answer TEXT NOT NULL DEFAULT '', " +
                "analysis TEXT NOT NULL DEFAULT '', " +
                "source TEXT NOT NULL DEFAULT '', " +
                "created_at TEXT NOT NULL DEFAULT '', " +
                "hit_count INTEGER NOT NULL DEFAULT 0)")
            _ = exec("CREATE INDEX IF NOT EXISTS idx_norm ON question(norm)")
        }
    }

    deinit {
        if db != nil { sqlite3_close(db) }
    }

    @discardableResult
    func exec(_ sql: String) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        return sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK
    }

    // MARK: - 基础读取辅助

    func colText(_ stmt: OpaquePointer?, _ idx: Int32) -> String {
        guard let c = sqlite3_column_text(stmt, idx) else { return "" }
        return String(cString: c)
    }

    func bindText(_ stmt: OpaquePointer?, _ idx: Int32, _ s: String) {
        sqlite3_bind_text(stmt, idx, s, -1, SQLITE_TRANSIENT)
    }

    func rowToQuestion(_ stmt: OpaquePointer?) -> Question {
        var q = Question()
        q.id = sqlite3_column_int64(stmt, 0)
        q.type = Int(sqlite3_column_int(stmt, 1))
        q.stem = TextUtil.unifyMultiTypeMark(colText(stmt, 2))
        q.options = QuestionDb.splitOptions(colText(stmt, 3))
        q.answer = colText(stmt, 4)
        q.analysis = colText(stmt, 5)
        q.source = colText(stmt, 6)
        q.createdAt = colText(stmt, 7)
        q.hitCount = Int(sqlite3_column_int(stmt, 8))
        q.normStem = colText(stmt, 9)
        return q
    }

    static func joinOptions(_ opts: [String]) -> String {
        return opts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.joined(separator: "\u{0001}")
    }

    static func splitOptions(_ s: String) -> [String] {
        if s.isEmpty { return [] }
        return s.components(separatedBy: "\u{0001}")
    }

    static func now() -> String {
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd HH:mm"
        f.locale = Locale(identifier: "zh_CN")
        return f.string(from: Date())
    }

    static func dupKey(_ norm: String, _ answer: String) -> String {
        return norm + "\u{0001}" + answer.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
    }

    // MARK: - 查询

    func count() -> Int {
        lock.lock()
        defer { lock.unlock() }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT COUNT(*) FROM question", -1, &stmt, nil) == SQLITE_OK else { return 0 }
        return sqlite3_step(stmt) == SQLITE_ROW ? Int(sqlite3_column_int(stmt, 0)) : 0
    }

    func getById(_ id: Int64) -> Question? {
        lock.lock()
        defer { lock.unlock() }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let sql = "SELECT _id,type,stem,options,answer,analysis,source,created_at,hit_count,norm FROM question WHERE _id=?"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return nil }
        sqlite3_bind_int64(stmt, 1, id)
        if sqlite3_step(stmt) == SQLITE_ROW { return rowToQuestion(stmt) }
        return nil
    }

    func query(type: Int = 0, keyword: String = "", limit: Int = 0) -> [Question] {
        lock.lock()
        defer { lock.unlock() }
        var sql = "SELECT _id,type,stem,options,answer,analysis,source,created_at,hit_count,norm FROM question WHERE 1=1"
        var args: [String] = []
        if type > 0 {
            sql += " AND type=?"
            args.append(String(type))
        }
        if !TextUtil.isBlank(keyword) {
            let kw = keyword.trimmingCharacters(in: .whitespacesAndNewlines)
            sql += " AND (stem LIKE ? OR answer LIKE ? OR analysis LIKE ? OR options LIKE ?)"
            let like = "%\(kw)%"
            args.append(like); args.append(like); args.append(like); args.append(like)
        }
        sql += " ORDER BY _id DESC"
        if limit > 0 { sql += " LIMIT \(limit)" }

        var out: [Question] = []
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return out }
        for (i, a) in args.enumerated() { bindText(stmt, Int32(i + 1), a) }
        while sqlite3_step(stmt) == SQLITE_ROW {
            out.append(rowToQuestion(stmt))
        }
        return out
    }

    /// 取出全部题目（用于本地模糊匹配）
    func all() -> [Question] {
        return query()
    }

    /// 按题型统计：返回 [单选, 多选, 判断]
    func countByType() -> [Int] {
        lock.lock()
        defer { lock.unlock() }
        var out = [0, 0, 0]
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "SELECT type, COUNT(*) FROM question GROUP BY type", -1, &stmt, nil) == SQLITE_OK else { return out }
        while sqlite3_step(stmt) == SQLITE_ROW {
            let t = Int(sqlite3_column_int(stmt, 0))
            let n = Int(sqlite3_column_int(stmt, 1))
            if t == Question.TYPE_SINGLE { out[0] = n }
            else if t == Question.TYPE_MULTI { out[1] = n }
            else if t == Question.TYPE_JUDGE { out[2] = n }
        }
        return out
    }
}
