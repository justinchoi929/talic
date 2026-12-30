import Foundation
import SQLite3

struct Retention: Equatable {
    static let recentCount = 50
    var count = 1000
    var days = 30
    var bytes = 512 * 1024 * 1024
    var keepRecent = false

    func mayRemoveRecords(comparedTo old: Retention) -> Bool {
        days > 0 && (old.days == 0 || days < old.days || (old.keepRecent && !keepRecent))
    }
}

struct Filter: Equatable {
    var text = ""
    var kind: ClipKind?
    var starred = false
    var isEmpty: Bool { self == Filter() }
}

struct StorageSummary: Equatable {
    let count: Int
    let starred: Int
    let bytes: Int64
}

struct HistoryFailure: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

private let transient = unsafeBitCast(-1, to: sqlite3_destructor_type.self)

private final class Statement {
    enum Value {
        case int(Int64), real(Double), text(String), data(Data?)
    }

    private let db: OpaquePointer
    private let handle: OpaquePointer

    init(_ db: OpaquePointer, _ sql: String, _ values: [Value]) throws {
        self.db = db
        var pointer: OpaquePointer?
        guard sqlite3_prepare_v2(db, sql, -1, &pointer, nil) == SQLITE_OK, let pointer else {
            throw HistoryFailure(message: String(cString: sqlite3_errmsg(db)))
        }
        handle = pointer
        for (offset, value) in values.enumerated() {
            let i = Int32(offset + 1)
            let result: Int32
            switch value {
            case .int(let n): result = sqlite3_bind_int64(pointer, i, n)
            case .real(let n): result = sqlite3_bind_double(pointer, i, n)
            case .text(let s): result = sqlite3_bind_text(pointer, i, s, Int32(s.utf8.count), transient)
            case .data(let bytes):
                if let bytes {
                    result = bytes.withUnsafeBytes {
                        sqlite3_bind_blob(pointer, i, $0.baseAddress, Int32($0.count), transient)
                    }
                } else {
                    result = sqlite3_bind_null(pointer, i)
                }
            }
            guard result == SQLITE_OK else { throw error }
        }
    }

    private var error: HistoryFailure { HistoryFailure(message: String(cString: sqlite3_errmsg(db))) }
    deinit { sqlite3_finalize(handle) }

    func next() throws -> Bool {
        switch sqlite3_step(handle) {
        case SQLITE_ROW: return true
        case SQLITE_DONE: return false
        default: throw error
        }
    }

    func int(_ i: Int32) -> Int64 { sqlite3_column_int64(handle, i) }
    func real(_ i: Int32) -> Double { sqlite3_column_double(handle, i) }
    func text(_ i: Int32) -> String {
        guard let bytes = sqlite3_column_text(handle, i) else { return "" }
        return String(decoding: UnsafeBufferPointer(start: bytes, count: Int(sqlite3_column_bytes(handle, i))), as: UTF8.self)
    }
    func data(_ i: Int32) -> Data? {
        guard let bytes = sqlite3_column_blob(handle, i) else { return nil }
        return Data(bytes: bytes, count: Int(sqlite3_column_bytes(handle, i)))
    }
}

// 只在一个串行队列上访问。列表、检索文本、原始数据和缩略图分开，翻页不会读原图。
final class History {
    private let db: OpaquePointer

    init(file: URL?) throws {
        if let file {
            try FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                    withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
        }
        var pointer: OpaquePointer?
        let result = sqlite3_open_v2(file?.path ?? ":memory:", &pointer, SQLITE_OPEN_CREATE | SQLITE_OPEN_READWRITE, nil)
        guard result == SQLITE_OK, let pointer else {
            sqlite3_close(pointer)
            throw HistoryFailure(message: tr("error.historyOpen"))
        }
        db = pointer
        sqlite3_busy_timeout(db, 1500)
        if let file { try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: file.path) }
        try exec("""
        PRAGMA auto_vacuum=INCREMENTAL;
        PRAGMA journal_mode=WAL;
        PRAGMA synchronous=NORMAL;
        PRAGMA foreign_keys=ON;
        PRAGMA secure_delete=ON;
        PRAGMA temp_store=MEMORY;
        PRAGMA journal_size_limit=4194304;
        CREATE TABLE IF NOT EXISTS clips(
          id INTEGER PRIMARY KEY AUTOINCREMENT, digest BLOB UNIQUE NOT NULL, kind INTEGER NOT NULL,
          title TEXT NOT NULL, detail TEXT NOT NULL, format TEXT NOT NULL, source TEXT NOT NULL,
          bundle TEXT NOT NULL, seen REAL NOT NULL, bytes INTEGER NOT NULL, starred INTEGER NOT NULL DEFAULT 0
        );
        CREATE INDEX IF NOT EXISTS recent ON clips(seen DESC, id DESC);
        CREATE INDEX IF NOT EXISTS recent_by_kind ON clips(kind, seen DESC, id DESC);
        CREATE INDEX IF NOT EXISTS saved ON clips(starred, seen DESC, id DESC, bytes);
        CREATE TABLE IF NOT EXISTS contents(
          id INTEGER PRIMARY KEY REFERENCES clips ON DELETE CASCADE, body BLOB NOT NULL, rtf BLOB, html BLOB
        );
        CREATE TABLE IF NOT EXISTS thumbs(
          id INTEGER PRIMARY KEY REFERENCES clips ON DELETE CASCADE, image BLOB NOT NULL
        );
        CREATE TABLE IF NOT EXISTS previews(
          id INTEGER PRIMARY KEY REFERENCES clips ON DELETE CASCADE, image BLOB NOT NULL
        );
        CREATE TABLE IF NOT EXISTS long_search(
          id INTEGER PRIMARY KEY REFERENCES clips ON DELETE CASCADE, bits BLOB NOT NULL, words TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS search(
          id INTEGER PRIMARY KEY REFERENCES clips ON DELETE CASCADE, words TEXT NOT NULL
        );
        CREATE TABLE IF NOT EXISTS search_labels(
          id INTEGER PRIMARY KEY REFERENCES clips ON DELETE CASCADE,
          title TEXT NOT NULL, app TEXT NOT NULL, full TEXT NOT NULL, initials TEXT NOT NULL,
          uses INTEGER NOT NULL DEFAULT 0, positions BLOB
        );
        """)
    }

    deinit { sqlite3_close(db) }

    private func exec(_ sql: String) throws {
        guard sqlite3_exec(db, sql, nil, nil, nil) == SQLITE_OK else {
            throw HistoryFailure(message: String(cString: sqlite3_errmsg(db)))
        }
    }

    private func update(_ sql: String, _ values: [Statement.Value]) throws {
        _ = try Statement(db, sql, values).next()
    }

    private func transaction<T>(_ work: () throws -> T) throws -> T {
        try exec("BEGIN IMMEDIATE")
        do {
            let result = try work()
            try exec("COMMIT")
            return result
        } catch {
            try? exec("ROLLBACK")
            throw error
        }
    }

    @discardableResult
    func save(_ item: PreparedClip, retention: Retention, starred: Bool = false, uses: Int64 = 0) throws -> ClipID {
        try transaction {
            let lookup = try Statement(db, "SELECT id FROM clips WHERE digest=?", [.data(item.fingerprint)])
            let id: ClipID
            if try lookup.next() {
                id = lookup.int(0)
                try update("""
                UPDATE clips SET seen=?,source=?,bundle=?,starred=max(starred,?) WHERE id=?
                """, [.real(item.date.timeIntervalSince1970), .text(item.source.name), .text(item.source.bundle),
                      .int(starred ? 1 : 0), .int(id)])
            } else {
                try update("""
                INSERT INTO clips(digest,kind,title,detail,format,source,bundle,seen,bytes,starred)
                VALUES(?,?,?,?,?,?,?,?,?,?)
                """, [.data(item.fingerprint), .int(Int64(item.kind.rawValue)), .text(item.title),
                      .text(item.detail), .text(item.format), .text(item.source.name), .text(item.source.bundle),
                      .real(item.date.timeIntervalSince1970), .int(Int64(item.size)), .int(starred ? 1 : 0)])
                id = sqlite3_last_insert_rowid(db)
                try update("INSERT INTO contents VALUES(?,?,?,?)",
                           [.int(id), .data(item.data), .data(item.rtf), .data(item.html)])
                if let thumb = item.thumbnail {
                    try update("INSERT INTO thumbs VALUES(?,?)", [.int(id), .data(thumb)])
                }
                if let preview = item.preview {
                    try update("INSERT INTO previews VALUES(?,?)", [.int(id), .data(preview)])
                }
            }
            try index(item.search, id: id, uses: uses)
            try prune(retention)
            return id
        }
    }

    private func index(_ fields: SearchText, id: ClipID, uses: Int64 = 0) throws {
        let quick: String
        if let bits = fields.bits {
            quick = String(fields.words.prefix(1536))
            try update("INSERT OR REPLACE INTO long_search VALUES(?,?,?)",
                       [.int(id), .data(bits), .text(fields.words)])
        } else {
            quick = fields.words
            try update("DELETE FROM long_search WHERE id=?", [.int(id)])
        }
        try update("INSERT OR REPLACE INTO search VALUES(?,?)", [.int(id), .text(quick)])
        // 重复复制只更新索引，不重置已使用的次数。
        try update("""
            INSERT INTO search_labels(id,title,app,full,initials,uses,positions) VALUES(?,?,?,?,?,?,?)
            ON CONFLICT(id) DO UPDATE SET title=excluded.title, app=excluded.app,
              full=excluded.full, initials=excluded.initials, uses=max(uses,excluded.uses), positions=excluded.positions
            """, [.int(id), .text(fields.title), .text(fields.source), .text(fields.full), .text(fields.initials),
                  .int(uses), .data(fields.positions)])
    }

    // 旧版历史分批补索引。只取文本或文件路径，跳过原图和富文本附件。
    func unindexed() throws -> [(Clip, String)] {
        let pending = try Statement(db, """
            SELECT c.id,c.bytes FROM clips c LEFT JOIN search_labels r ON r.id=c.id
            WHERE r.id IS NULL ORDER BY c.seen DESC,c.id DESC LIMIT 24
            """, [])
        var batch: [ClipID] = []
        var bytes = 0
        while try pending.next() {
            batch.append(pending.int(0))
            bytes += Int(pending.int(1))
            if bytes >= 128 * 1024 { break }
        }
        return try rows(batch[...]).values.map { clip in
            if clip.kind == .image { return (clip, clip.format) }
            let query = try Statement(db, "SELECT body FROM contents WHERE id=?", [.int(clip.id)])
            guard try query.next() else { throw HistoryFailure(message: tr("error.historyRead")) }
            let text = query.text(0)
            return (clip, clip.kind == .file ? text.replacingOccurrences(of: "\0", with: "\n") : text)
        }
    }

    func indexExisting(_ batch: [(ClipID, SearchText)]) throws {
        try transaction {
            for (id, fields) in batch {
                // 转写期间可能已删除或重新复制，此时保留新状态。
                let pending = try Statement(db, """
                    SELECT 1 FROM clips c LEFT JOIN search_labels r ON c.id=r.id
                    WHERE c.id=? AND r.id IS NULL
                    """, [.int(id)])
                if try pending.next() { try index(fields, id: id) }
            }
        }
    }

    func recordUse(_ ids: [ClipID]) throws {
        let params = Array(repeating: "?", count: ids.count).joined(separator: ",")
        try update("UPDATE search_labels SET uses=min(uses+1,12) WHERE id IN (\(params))", ids.map { .int($0) })
    }

    func storageSummary() throws -> StorageSummary {
        let query = try Statement(db, "SELECT count(*),coalesce(sum(starred),0),coalesce(sum(bytes),0) FROM clips", [])
        guard try query.next() else { throw HistoryFailure(message: tr("error.storage")) }
        return StorageSummary(count: Int(query.int(0)), starred: Int(query.int(1)), bytes: query.int(2))
    }

    // 设置里的预估和实际清理使用同一个条件。收藏独立保留，不占最近记录的名额。
    private func expiration(_ limits: Retention, now: Date) -> (String, [Statement.Value])? {
        guard limits.days > 0 else { return nil }
        let cutoff = now.timeIntervalSince1970 - Double(limits.days) * 86400
        var predicate = "starred=0 AND seen<?"
        var values: [Statement.Value] = [.real(cutoff)]
        if limits.keepRecent {
            predicate += " AND id NOT IN (SELECT id FROM clips WHERE starred=0 ORDER BY seen DESC,id DESC LIMIT ?)"
            values.append(.int(Int64(Retention.recentCount)))
        }
        return (predicate, values)
    }

    func expiredCount(_ limits: Retention, now: Date = Date()) throws -> Int {
        guard let (predicate, values) = expiration(limits, now: now) else { return 0 }
        let query = try Statement(db, "SELECT count(*) FROM clips WHERE " + predicate, values)
        return try query.next() ? Int(query.int(0)) : 0
    }

    @discardableResult
    func removeExpired(_ limits: Retention, now: Date = Date()) throws -> Int {
        guard let (predicate, values) = expiration(limits, now: now) else { return 0 }
        try update("DELETE FROM clips WHERE " + predicate, values)
        return Int(sqlite3_changes(db))
    }

    func prune(_ limits: Retention, now: Date = Date()) throws {
        try removeExpired(limits, now: now)
        try update("""
            DELETE FROM clips WHERE id IN (SELECT id FROM clips WHERE starred=0
            ORDER BY seen DESC,id DESC LIMIT -1 OFFSET ?)
            """, [.int(Int64(limits.count))])
        let total = try Statement(db, "SELECT coalesce(sum(bytes),0) FROM clips WHERE starred=0", [])
        if try total.next(), total.int(0) > limits.bytes {
            try update("""
            DELETE FROM clips WHERE id IN (SELECT id FROM
              (SELECT id,sum(bytes) OVER (ORDER BY seen DESC,id DESC) AS running FROM clips WHERE starred=0)
              WHERE running>?)
            """, [.int(Int64(limits.bytes))])
        }
    }

    func ids(_ filter: Filter = Filter(), preferredSource: String? = nil) throws -> [ClipID] {
        var clauses: [String] = []
        var bindings: [Statement.Value] = []
        if filter.starred { clauses.append("c.starred=1") }
        if let kind = filter.kind {
            clauses.append("c.kind=?")
            bindings.append(.int(Int64(kind.rawValue)))
        }
        let words = ClipText.terms(filter.text)
        let recent = " ORDER BY c.seen DESC,c.id DESC"
        if words.isEmpty {
            let predicate = clauses.isEmpty ? "" : " WHERE " + clauses.joined(separator: " AND ")
            let query = try Statement(db, "SELECT c.id FROM clips c" + predicate + recent, bindings)
            var ids: [ClipID] = []
            while try query.next() { ids.append(query.int(0)) }
            return ids
        }

        // 先分匹配层级，收藏、来源和使用次数只在同层调整。无须从长文提取标题。
        let tokens = words.indices.map { "?\($0 + 3)" }
        let types = words.map { ClipKind.aliases[$0] }
        let containsAll = zip(tokens, types).map { token, kind in
            let test = "instr(s.words,\(token))>0"
            guard let kind else { return test }
            return "(c.kind=\(kind.rawValue) OR \(test))"
        }.joined(separator: " AND ")
        let fields = tokens.map {
            "(instr(r.title,\($0)) OR instr(r.full,\($0)) OR instr(r.initials,\($0)) OR instr(r.app,\($0)))"
        }.joined(separator: " AND ")
        let score = """
            (CASE
               WHEN r.title=?1 THEN 9
               WHEN r.full=?1 OR r.initials=?1 THEN 8
               WHEN instr(r.title,?1)=1 THEN 7
               WHEN instr(r.title,?1)>0 THEN 6
               WHEN instr(r.full,?1)>0 OR instr(r.initials,?1)>0 THEN 5
               WHEN r.app=?1 THEN 4
               WHEN \(fields) THEN 3
               ELSE 1 END) * 100
            + c.starred * 24 + (c.bundle=?2 AND ?2!='') * 4 + coalesce(r.uses,0)
            """
        clauses.append("(l.id IS NOT NULL OR (\(containsAll)))")
        let sql = """
            SELECT c.id,\(score),CASE WHEN l.id IS NOT NULL AND NOT (\(containsAll)) THEN l.bits END,c.kind
            FROM clips c JOIN search s ON c.id=s.id
            LEFT JOIN search_labels r ON c.id=r.id LEFT JOIN long_search l ON c.id=l.id
            WHERE \(clauses.joined(separator: " AND "))
            """ + recent
        let values: [Statement.Value] = [.text(words.joined(separator: " ")), .text(preferredSource ?? "")]
        let wordValues = words.map { Statement.Value.text($0) }
        let query = try Statement(db, sql, values + wordValues + bindings)
        let probes = LargeTextIndex.requiredBits(words)
        var matches: [(id: ClipID, score: Int64)] = []
        while try query.next() {
            let id = query.int(0)
            if let bits = query.data(2) {
                let kind = ClipKind(rawValue: Int(query.int(3)))
                let terms = types.contains(kind) ? zip(words, types).compactMap { $0.1 == kind ? nil : $0.0 } : words
                let required = terms.count == words.count ? probes : LargeTextIndex.requiredBits(terms)
                guard LargeTextIndex.allows(bits, required: required) else { continue }
                let condition = terms.map { _ in "instr(words,?)>0" }.joined(separator: " AND ")
                let exact = try Statement(db, "SELECT 1 FROM long_search WHERE id=? AND \(condition)",
                                          [.int(id)] + terms.map(Statement.Value.text))
                guard try exact.next() else { continue }
            }
            matches.append((id, query.int(1)))
        }
        // 稳定排序让同分条目保持原来的最近顺序。
        matches.sort { $0.score > $1.score }
        return matches.map(\.id)
    }

    func rows(_ ids: ArraySlice<ClipID>) throws -> [ClipID: Clip] {
        guard !ids.isEmpty else { return [:] }
        let params = Array(repeating: "?", count: ids.count).joined(separator: ",")
        let query = try Statement(db, """
          SELECT c.id,c.kind,c.title,c.detail,c.format,c.source,c.bundle,c.seen,c.bytes,c.starred,r.uses
          FROM clips c LEFT JOIN search_labels r ON c.id=r.id WHERE c.id IN (\(params))
          """, ids.map { .int($0) })
        var result: [ClipID: Clip] = [:]
        while try query.next() {
            let id = query.int(0)
            result[id] = Clip(id: id, kind: ClipKind(rawValue: Int(query.int(1))) ?? .text,
                              title: query.text(2), detail: query.text(3), format: query.text(4),
                              source: Origin(name: query.text(5), bundle: query.text(6)),
                              date: Date(timeIntervalSince1970: query.real(7)),
                              size: Int(query.int(8)), starred: query.int(9) != 0, uses: query.int(10))
        }
        return result
    }

    func body(_ id: ClipID) throws -> ClipBody? {
        let q = try Statement(db, """
          SELECT kind, format, body, rtf, html FROM contents JOIN clips USING(id) WHERE id=?
          """, [.int(id)])
        guard try q.next(), let data = q.data(2), let kind = ClipKind(rawValue: Int(q.int(0))) else { return nil }
        switch kind {
        case .image: return .image(data, type: q.text(1))
        case .file: return .files(String(decoding: data, as: UTF8.self).components(separatedBy: "\0"))
        default: return .text(String(decoding: data, as: UTF8.self), rtf: q.data(3), html: q.data(4))
        }
    }

    // 按点选顺序只读取正文，不加载富文本副本。原记录被清理时整批取消，避免少粘一段。
    func joinedText(_ ids: [ClipID], separator: String) throws -> Data {
        var data = Data()
        for (index, id) in ids.enumerated() {
            let row = try Statement(db, "SELECT kind, body FROM clips JOIN contents USING(id) WHERE id=?", [.int(id)])
            guard try row.next(), ClipKind(rawValue: Int(row.int(0)))?.hasText == true,
                  let text = row.data(1) else { throw HistoryFailure(message: tr("error.missingClip")) }
            if index > 0 { data.append(contentsOf: separator.utf8) }
            guard data.count + text.count <= ClipBody.maxItemBytes else {
                throw HistoryFailure(message: tr("batch.tooLarge"))
            }
            data.append(text)
        }
        return data
    }

    private func phoneticOffset(_ id: ClipID, terms: [String]) throws -> Int? {
        guard let term = terms.first(where: { $0.utf8.allSatisfy { (97...122).contains($0) } }) else { return nil }
        let q = try Statement(db, """
            SELECT r.positions, instr(CAST(l.words AS BLOB),CAST(? AS BLOB))-1
            FROM search_labels r JOIN long_search l USING(id) WHERE r.id=? AND r.positions IS NOT NULL
            """, [.text(term), .int(id)])
        guard try q.next(), let data = q.data(0) else { return nil }
        guard let start = Pinyin.start(for: Int(q.int(1)), in: data),
              (0..<ClipBody.maxTextBytes).contains(start) else { return nil }
        return start
    }

    func previewText(_ id: ClipID, matching query: String) throws -> TextPreview? {
        let q = try Statement(db, "SELECT body FROM contents WHERE id=?", [.int(id)])
        guard try q.next(), let data = q.data(0) else { return nil }
        guard !query.isEmpty, data.count > 8192 else { return TextPreview(data, search: query) }
        // 标题、来源、拼音及开头就能匹配的词无需再查整篇正文。
        let hints = try Statement(db, "SELECT substr(words,1,1536) FROM search WHERE id=?", [.int(id)])
        let lead = try hints.next() ? hints.text(0) : ""
        let remaining = ClipText.terms(query).filter { !lead.contains($0) }
        let offset = try phoneticOffset(id, terms: remaining)
        return TextPreview(data, search: remaining.isEmpty ? query : remaining.joined(separator: " "),
                           firstPageOnly: remaining.isEmpty, start: offset ?? 0)
    }

    func excerpt(_ item: Clip, matching terms: [String]) throws -> SearchExcerpt? {
        let source = ClipText.fold(item.source.displayName)
        let words = terms.filter { !source.contains($0) }
        guard !words.isEmpty else { return nil }
        if let title = SearchExcerpt(Data(item.displayTitle.utf8), matching: words) { return title }
        guard item.kind == .text || item.kind == .code else { return nil }
        // 列表只加载命中附近的片段。长文的拼音命中有定位点，原文可直接按字节找。
        var start = 0
        if item.size > 16384, let term = words.first {
            if let offset = try phoneticOffset(item.id, terms: words) {
                start = offset
            } else {
                let location = try Statement(db, "SELECT instr(body, CAST(? AS BLOB)) FROM contents WHERE id=?",
                                             [.text(term), .int(item.id)])
                if try location.next() { start = max(0, Int(location.int(0)) - 257) }
            }
        }
        let q = try Statement(db, "SELECT substr(body,?,16384) FROM contents WHERE id=?",
                              [.int(Int64(start+1)), .int(item.id)])
        guard try q.next(), let data = q.data(0) else { return nil }
        return SearchExcerpt(data, matching: words)
    }

    func previewImage(_ id: ClipID, original: Bool) throws -> Data? {
        if !original {
            let query = try Statement(db, "SELECT image FROM previews WHERE id=?", [.int(id)])
            if try query.next() { return query.data(0) }
        }
        let query = try Statement(db, "SELECT body FROM contents WHERE id=?", [.int(id)])
        return try query.next() ? query.data(0) : nil
    }

    func thumbnail(_ id: ClipID) throws -> Data? {
        let q = try Statement(db, "SELECT image FROM thumbs WHERE id=?", [.int(id)])
        return try q.next() ? q.data(0) : nil
    }

    func setStarred(_ id: ClipID, _ value: Bool) throws {
        try update("UPDATE clips SET starred=? WHERE id=?", [.int(value ? 1 : 0), .int(id)])
    }

    func delete(_ id: ClipID) throws {
        try update("DELETE FROM clips WHERE id=?", [.int(id)])
    }

    func clear(includingStars: Bool) throws {
        try exec(includingStars ? "DELETE FROM clips" : "DELETE FROM clips WHERE starred=0")
        try exec("PRAGMA incremental_vacuum; PRAGMA wal_checkpoint(TRUNCATE);")
    }
}
