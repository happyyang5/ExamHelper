import Foundation
import SQLite3

extension QuestionDb {

    private func insertLocked(_ q: Question) -> Int64 {
        let stem = TextUtil.unifyMultiTypeMark(q.stem.trimmingCharacters(in: .whitespacesAndNewlines))
        let norm = TextUtil.normalize(stem)
        let optStr = QuestionDb.joinOptions(q.options)
        let answer = q.answer.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        let analysis = q.analysis.trimmingCharacters(in: .whitespacesAndNewlines)
        let source = q.source
        let created = QuestionDb.now()

        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        let sql = "INSERT INTO question (type,stem,norm,options,answer,analysis,source,created_at,hit_count) VALUES (?,?,?,?,?,?,?,?,?)"
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return -1 }
        sqlite3_bind_int(stmt, 1, Int32(q.type))
        bindText(stmt, 2, stem)
        bindText(stmt, 3, norm)
        bindText(stmt, 4, optStr)
        bindText(stmt, 5, answer)
        bindText(stmt, 6, analysis)
        bindText(stmt, 7, source)
        bindText(stmt, 8, created)
        sqlite3_bind_int(stmt, 9, Int32(q.hitCount))
        guard sqlite3_step(stmt) == SQLITE_DONE else { return -1 }
        return sqlite3_last_insert_rowid(db)
    }

    @discardableResult
    func insert(_ q: Question) -> Int64 {
        lock.lock()
        defer { lock.unlock() }
        return insertLocked(q)
    }

    /// 批量导入，自动跳过题库里已存在的题（归一化题干 + 答案）
    func insertAll(_ list: [Question]) -> Int {
        if list.isEmpty { return 0 }
        lock.lock()
        defer { lock.unlock() }
        var exists = Set<String>()
        var stmt: OpaquePointer?
        if sqlite3_prepare_v2(db, "SELECT norm,answer FROM question", -1, &stmt, nil) == SQLITE_OK {
            while sqlite3_step(stmt) == SQLITE_ROW {
                let norm = colText(stmt, 0)
                let ans = colText(stmt, 1)
                exists.insert(QuestionDb.dupKey(norm, ans))
            }
        }
        sqlite3_finalize(stmt)

        _ = sqlite3_exec(db, "BEGIN TRANSACTION", nil, nil, nil)
        var n = 0
        for q in list {
            if TextUtil.isBlank(q.stem) { continue }
            let norm = TextUtil.normalize(TextUtil.unifyMultiTypeMark(q.stem))
            let key = QuestionDb.dupKey(norm, q.answer)
            if exists.contains(key) { continue }
            exists.insert(key)
            if insertLocked(q) > 0 { n += 1 }
        }
        _ = sqlite3_exec(db, "COMMIT", nil, nil, nil)
        return n
    }

    @discardableResult
    func update(_ q: Question) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        let stem = TextUtil.unifyMultiTypeMark(q.stem.trimmingCharacters(in: .whitespacesAndNewlines))
        let norm = TextUtil.normalize(stem)
        let sql = "UPDATE question SET type=?,stem=?,norm=?,options=?,answer=?,analysis=?,source=? WHERE _id=?"
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, sql, -1, &stmt, nil) == SQLITE_OK else { return false }
        sqlite3_bind_int(stmt, 1, Int32(q.type))
        bindText(stmt, 2, stem)
        bindText(stmt, 3, norm)
        bindText(stmt, 4, QuestionDb.joinOptions(q.options))
        bindText(stmt, 5, q.answer.trimmingCharacters(in: .whitespacesAndNewlines).uppercased())
        bindText(stmt, 6, q.analysis.trimmingCharacters(in: .whitespacesAndNewlines))
        bindText(stmt, 7, q.source)
        sqlite3_bind_int64(stmt, 8, q.id)
        return sqlite3_step(stmt) == SQLITE_DONE
    }

    @discardableResult
    func delete(_ id: Int64) -> Bool {
        lock.lock()
        defer { lock.unlock() }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "DELETE FROM question WHERE _id=?", -1, &stmt, nil) == SQLITE_OK else { return false }
        sqlite3_bind_int64(stmt, 1, id)
        return sqlite3_step(stmt) == SQLITE_DONE
    }

    func deleteAll() {
        lock.lock()
        defer { lock.unlock() }
        _ = sqlite3_exec(db, "DELETE FROM question", nil, nil, nil)
    }

    func incHit(_ id: Int64) {
        lock.lock()
        defer { lock.unlock() }
        var stmt: OpaquePointer?
        defer { sqlite3_finalize(stmt) }
        guard sqlite3_prepare_v2(db, "UPDATE question SET hit_count=hit_count+1 WHERE _id=?", -1, &stmt, nil) == SQLITE_OK else { return }
        sqlite3_bind_int64(stmt, 1, id)
        _ = sqlite3_step(stmt)
    }

    /// 导出 CSV 文本（Excel 可打开）
    func exportCSV() -> String {
        let rows = query()
        var lines = ["题干,选项A,选项B,选项C,选项D,选项E,选项F,答案,类型,解析"]
        for q in rows {
            var cols: [String] = [q.stem]
            for i in 0..<6 {
                cols.append(i < q.options.count ? q.options[i] : "")
            }
            cols.append(q.answer)
            cols.append(q.typeName)
            cols.append(q.analysis)
            lines.append(cols.map { csvEscape($0) }.joined(separator: ","))
        }
        return "\u{FEFF}" + lines.joined(separator: "\n")
    }

    private func csvEscape(_ s: String) -> String {
        if s.contains(",") || s.contains("\"") || s.contains("\n") {
            return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return s
    }
}
