import Foundation
import Combine
import SQLite3

/// 删除自定义类型的结果（区分「还有证件」与真失败，
/// 对应 Flutter deleteCustomType 抛 StateError 与正常删除两路）。
enum DeleteCustomTypeResult {
    case deleted
    case hasDocuments
    case failed
}

/// SQLite 数据层，与 Flutter 版 sqflite v7 schema 逐字一致，
/// 保证备份 zip 与 Flutter 版互通。
/// 约定：所有方法在主线程调用，内部简单串行，不做额外同步。
final class Store: ObservableObject {
    static let shared = Store()

    /// 全部证件（含隐藏/已删除），UI 自行过滤。
    @Published var documents: [DocumentRecord] = []
    @Published var members: [Member] = []
    @Published var types: [DocType] = []
    @Published var photos: [DocPhoto] = []
    /// 数据库打开/校验失败时的报错文案。非 nil 表示库不可用，
    /// UI 必须把错误显示出来，不能把空数组当成空库呈现。
    @Published var databaseError: String? = nil

    private var db: OpaquePointer? = nil
    /// 备份导入替换文件期间挂起：ensureOpen 不自动重开，
    /// 避免主线程在替换中途把半成品库打开。
    private var databaseSuspended = false

    // MARK: - 路径

    var documentsDir: URL {
        let fm = FileManager.default
        if let url = fm.urls(for: .documentDirectory, in: .userDomainMask).first {
            return url
        }
        return URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
    }

    var dbURL: URL {
        return documentsDir.appendingPathComponent("id_wallet.db")
    }

    var photosDir: URL {
        return documentsDir.appendingPathComponent("photos", isDirectory: true)
    }

    var pdfsDir: URL {
        return documentsDir.appendingPathComponent("source_pdfs", isDirectory: true)
    }

    func photoURL(_ basename: String) -> URL {
        let name = (basename as NSString).lastPathComponent
        return photosDir.appendingPathComponent(name)
    }

    func pdfURL(_ basename: String) -> URL {
        let name = (basename as NSString).lastPathComponent
        return pdfsDir.appendingPathComponent(name)
    }

    // MARK: - 生命周期

    init() {
        ensureDirectories()
        openDatabase()
        migrateAndSeed()
        reload()
    }

    deinit {
        closeDB()
    }

    func closeDB() {
        if let handle = db {
            sqlite3_close(handle)
            db = nil
        }
    }

    /// 重新打开数据库（导入替换 DB 文件后调用）：迁移 + 刷新（不种成员）。
    func reopen() {
        ensureDirectories()
        if db == nil {
            openDatabase()
        }
        migrateAndSeed()
        reload()
    }

    private func ensureDirectories() {
        let fm = FileManager.default
        try? fm.createDirectory(at: documentsDir, withIntermediateDirectories: true, attributes: nil)
        // 照片/原 PDF 目录：文件保护 completeUntilFirstUserAuthentication
        // （设备重启后首次解锁前不可读，之后可用，与系统默认等级一致但
        // 显式钉死），并排除 iCloud/电脑备份——证件数据只存本机，
        // 不随系统备份上云。目录上设置后，新建文件继承保护等级，
        // 目录内容整体排除备份。
        for dir in [photosDir, pdfsDir] {
            try? fm.createDirectory(at: dir, withIntermediateDirectories: true,
                                    attributes: [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication])
            Store.applyFileProtection(to: dir)
        }
        // 数据库文件本身（含边车文件）同样保护 + 排除备份。
        for suffix in ["", "-wal", "-shm", "-journal"] {
            let url = URL(fileURLWithPath: dbURL.path + suffix)
            if fm.fileExists(atPath: url.path) {
                Store.applyFileProtection(to: url)
            }
        }
    }

    /// 给文件/目录钉文件保护等级并排除 iCloud 备份。
    /// 照片、原 PDF、数据库、安全备份 zip 落盘后都应调用。
    static func applyFileProtection(to url: URL) {
        try? FileManager.default.setAttributes(
            [.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
            ofItemAtPath: url.path)
        var mutableURL = url
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? mutableURL.setResourceValues(values)
    }

    /// 备份导入替换文件前挂起数据库（关库且禁止 ensureOpen 自动重开）。
    func suspendDatabase() {
        databaseSuspended = true
        closeDB()
    }

    /// 备份导入结束（成功或失败恢复后）解除挂起并重开数据库。
    func resumeDatabase() {
        databaseSuspended = false
        reopen()
    }

    private func openDatabase() {
        var handle: OpaquePointer? = nil
        let rc = sqlite3_open(dbURL.path, &handle)
        guard rc == SQLITE_OK, let opened = handle else {
            var detail = "sqlite 错误码 \(rc)"
            if let h = handle {
                if let msg = sqlite3_errmsg(h) {
                    detail = String(cString: msg)
                }
                sqlite3_close(h)
            }
            db = nil
            databaseError = "数据库打开失败：\(detail)。证件数据未被删除，请重启应用重试；仍失败请用备份导入恢复。"
            return
        }
        // sqlite3_open 是惰性的：文件损坏时打开也返回 OK，
        // 必须真查一次 sqlite_master 才能发现坏库，
        // 否则后续查询全失败、界面呈现成空库。
        var stmt: OpaquePointer? = nil
        let prepareRc = sqlite3_prepare_v2(
            opened, "SELECT COUNT(*) FROM sqlite_master", -1, &stmt, nil)
        var stepRc: Int32 = SQLITE_OK
        if prepareRc == SQLITE_OK, let prepared = stmt {
            stepRc = sqlite3_step(prepared)
            sqlite3_finalize(prepared)
        } else if let prepared = stmt {
            sqlite3_finalize(prepared)
        }
        guard prepareRc == SQLITE_OK, stepRc == SQLITE_ROW || stepRc == SQLITE_DONE else {
            var detail = "sqlite 错误码 \(prepareRc != SQLITE_OK ? prepareRc : stepRc)"
            if let msg = sqlite3_errmsg(opened) {
                detail = String(cString: msg)
            }
            sqlite3_close(opened)
            db = nil
            databaseError = "数据库打开失败（文件可能已损坏）：\(detail)。证件数据未被删除，请用备份导入恢复。"
            return
        }
        db = opened
        databaseError = nil
        // 新建的库文件落盘后补保护等级 + 排除备份。
        Store.applyFileProtection(to: dbURL)
    }

    private func ensureOpen() {
        if db == nil && !databaseSuspended {
            ensureDirectories()
            openDatabase()
            migrateAndSeed()
        }
    }

    // MARK: - Schema / 迁移（§5.1 DDL 逐字一致，§5.2 v2–v7 迁移）

    private func migrateAndSeed() {
        guard db != nil else { return }

        // v7 全量建表（已存在的表不重建，旧库靠下面的补列迁移）。
        exec("""
        CREATE TABLE IF NOT EXISTS document_types (
          id TEXT PRIMARY KEY,
          name TEXT NOT NULL,
          icon TEXT NOT NULL,
          is_builtin INTEGER NOT NULL DEFAULT 0,
          sort_order INTEGER NOT NULL DEFAULT 0
        )
        """)
        exec("""
        CREATE TABLE IF NOT EXISTS documents (
          id TEXT PRIMARY KEY,
          type_id TEXT NOT NULL,
          label TEXT NOT NULL,
          number TEXT NOT NULL DEFAULT '',
          issue_date INTEGER,
          expiry_date INTEGER,
          notes TEXT NOT NULL DEFAULT '',
          fields_json TEXT NOT NULL DEFAULT '{}',
          ocr_text TEXT,
          created_at INTEGER NOT NULL,
          updated_at INTEGER NOT NULL,
          sort_order INTEGER NOT NULL DEFAULT 0,
          member_id TEXT,
          hidden INTEGER NOT NULL DEFAULT 0,
          deleted_at INTEGER,
          source_pdf_path TEXT,
          FOREIGN KEY (type_id) REFERENCES document_types (id)
        )
        """)
        exec("""
        CREATE TABLE IF NOT EXISTS members (
          id TEXT PRIMARY KEY,
          name TEXT NOT NULL,
          is_primary INTEGER NOT NULL DEFAULT 0,
          created_at INTEGER NOT NULL
        )
        """)
        exec("""
        CREATE TABLE IF NOT EXISTS photos (
          id TEXT PRIMARY KEY,
          document_id TEXT NOT NULL,
          path TEXT NOT NULL,
          label TEXT NOT NULL DEFAULT '',
          created_at INTEGER NOT NULL,
          FOREIGN KEY (document_id) REFERENCES documents (id) ON DELETE CASCADE
        )
        """)

        // 旧库补列：查 PRAGMA table_info，缺哪列补哪列（v2–v7）。
        let columns = tableColumns("documents")
        var sortOrderJustAdded = false
        if !columns.contains("fields_json") {
            exec("ALTER TABLE documents ADD COLUMN fields_json TEXT NOT NULL DEFAULT '{}'")
        }
        if !columns.contains("ocr_text") {
            exec("ALTER TABLE documents ADD COLUMN ocr_text TEXT")
        }
        if !columns.contains("sort_order") {
            exec("ALTER TABLE documents ADD COLUMN sort_order INTEGER NOT NULL DEFAULT 0")
            sortOrderJustAdded = true
        }
        var memberIdJustAdded = false
        if !columns.contains("member_id") {
            exec("ALTER TABLE documents ADD COLUMN member_id TEXT")
            memberIdJustAdded = true
        }
        if !columns.contains("hidden") {
            exec("ALTER TABLE documents ADD COLUMN hidden INTEGER NOT NULL DEFAULT 0")
        }
        if !columns.contains("deleted_at") {
            exec("ALTER TABLE documents ADD COLUMN deleted_at INTEGER")
        }
        if !columns.contains("source_pdf_path") {
            exec("ALTER TABLE documents ADD COLUMN source_pdf_path TEXT")
        }

        // v3：sort_order 刚补上时按 updated_at DESC 回填 1..n。
        if sortOrderJustAdded {
            var ids: [String] = []
            query("SELECT id FROM documents ORDER BY updated_at DESC") { stmt in
                if let id = columnText(stmt, 0) {
                    ids.append(id)
                }
            }
            var order = 1
            for id in ids {
                run("UPDATE documents SET sort_order = ? WHERE id = ?") { stmt in
                    bindInt(stmt, 1, Int64(order))
                    bindText(stmt, 2, id)
                }
                order += 1
            }
        }

        exec("CREATE INDEX IF NOT EXISTS idx_documents_type ON documents (type_id)")
        exec("CREATE INDEX IF NOT EXISTS idx_documents_member ON documents (member_id)")
        exec("CREATE INDEX IF NOT EXISTS idx_documents_expiry ON documents (expiry_date)")
        exec("CREATE INDEX IF NOT EXISTS idx_documents_deleted ON documents (deleted_at)")
        exec("CREATE INDEX IF NOT EXISTS idx_photos_document ON photos (document_id)")

        // 种子：内置类型 insert or ignore（v5 补保险类型也由此覆盖）。
        for t in Schemas.builtinTypes {
            run("INSERT OR IGNORE INTO document_types (id, name, icon, is_builtin, sort_order) VALUES (?, ?, ?, ?, ?)") { stmt in
                bindText(stmt, 1, t.id)
                bindText(stmt, 2, t.name)
                bindText(stmt, 3, t.icon)
                bindInt(stmt, 4, t.isBuiltin ? 1 : 0)
                bindInt(stmt, 5, Int64(t.sortOrder))
            }
        }

        // 成员种子时机（Flutter 口径）：不在启动/迁移时无条件建。
        // 仅 v4 迁移（member_id 列刚补上）且已有证件时，建种子主成员
        // member_primary/我 并把老证件归到它名下；无证件不建。
        // 全新安装、删除全部数据后成员保持为空（成员页空状态可达），
        // 直到进编辑/新建证件时 ensurePrimaryMember 懒建主成员「我」。
        if memberIdJustAdded {
            var documentCount: Int64 = 0
            query("SELECT COUNT(*) FROM documents") { stmt in
                documentCount = sqlite3_column_int64(stmt, 0)
            }
            if documentCount > 0 {
                run("INSERT OR IGNORE INTO members (id, name, is_primary, created_at) VALUES (?, ?, 1, ?)") { stmt in
                    bindText(stmt, 1, Member.seedPrimaryId)
                    bindText(stmt, 2, Member.seedPrimaryName)
                    bindInt(stmt, 3, Store.millis(Date()))
                }
                run("UPDATE documents SET member_id = ? WHERE member_id IS NULL") { stmt in
                    bindText(stmt, 1, Member.seedPrimaryId)
                }
            }
        }

        exec("PRAGMA user_version = 7")
    }

    private func tableColumns(_ table: String) -> Set<String> {
        var result = Set<String>()
        query("PRAGMA table_info(\(table))") { stmt in
            if let name = columnText(stmt, 1) {
                result.insert(name)
            }
        }
        return result
    }

    // MARK: - 读取

    func reload() {
        guard db != nil else { return }

        var newTypes: [DocType] = []
        query("SELECT id, name, icon, is_builtin, sort_order FROM document_types ORDER BY sort_order ASC") { stmt in
            guard let id = columnText(stmt, 0) else { return }
            newTypes.append(DocType(
                id: id,
                name: columnText(stmt, 1) ?? "",
                icon: columnText(stmt, 2) ?? "custom",
                isBuiltin: sqlite3_column_int64(stmt, 3) != 0,
                sortOrder: Int(sqlite3_column_int64(stmt, 4))
            ))
        }
        types = newTypes

        var newMembers: [Member] = []
        query("SELECT id, name, is_primary, created_at FROM members ORDER BY is_primary DESC, created_at ASC") { stmt in
            guard let id = columnText(stmt, 0) else { return }
            newMembers.append(Member(
                id: id,
                name: columnText(stmt, 1) ?? "",
                isPrimary: sqlite3_column_int64(stmt, 2) != 0,
                createdAt: Store.date(fromMillis: sqlite3_column_int64(stmt, 3))
            ))
        }
        members = newMembers

        var newDocuments: [DocumentRecord] = []
        let docSQL = """
        SELECT id, type_id, label, number, issue_date, expiry_date, notes,
               fields_json, ocr_text, created_at, updated_at, sort_order,
               member_id, hidden, deleted_at, source_pdf_path
        FROM documents ORDER BY sort_order ASC, updated_at DESC
        """
        query(docSQL) { stmt in
            guard let id = columnText(stmt, 0) else { return }
            let decoded = Store.decodeFieldsJSON(columnText(stmt, 7) ?? "{}")
            newDocuments.append(DocumentRecord(
                id: id,
                typeId: columnText(stmt, 1) ?? "",
                label: columnText(stmt, 2) ?? "",
                number: columnText(stmt, 3) ?? "",
                issueDate: columnDate(stmt, 4),
                expiryDate: columnDate(stmt, 5),
                notes: columnText(stmt, 6) ?? "",
                fields: decoded.fields,
                fieldConfidence: decoded.confidence,
                ocrText: columnText(stmt, 8),
                createdAt: Store.date(fromMillis: sqlite3_column_int64(stmt, 9)),
                updatedAt: Store.date(fromMillis: sqlite3_column_int64(stmt, 10)),
                sortOrder: Int(sqlite3_column_int64(stmt, 11)),
                memberId: columnText(stmt, 12),
                hidden: sqlite3_column_int64(stmt, 13) != 0,
                deletedAt: columnDate(stmt, 14),
                sourcePdfPath: columnText(stmt, 15)
            ))
        }
        documents = newDocuments

        var newPhotos: [DocPhoto] = []
        query("SELECT id, document_id, path, label, created_at FROM photos ORDER BY created_at ASC") { stmt in
            guard let id = columnText(stmt, 0) else { return }
            let rawPath = columnText(stmt, 2) ?? ""
            newPhotos.append(DocPhoto(
                id: id,
                documentId: columnText(stmt, 1) ?? "",
                path: (rawPath as NSString).lastPathComponent,
                label: columnText(stmt, 3) ?? "",
                createdAt: Store.date(fromMillis: sqlite3_column_int64(stmt, 4))
            ))
        }
        photos = newPhotos
    }

    func photos(for docId: String) -> [DocPhoto] {
        return photos.filter { $0.documentId == docId }
    }

    func primaryMember() -> Member? {
        for m in members {
            if m.isPrimary {
                return m
            }
        }
        return members.first
    }

    func member(id: String?) -> Member? {
        guard let memberId = id else { return nil }
        for m in members {
            if m.id == memberId {
                return m
            }
        }
        return nil
    }

    // MARK: - 证件写入

    /// insert or replace 整行；updatedAt 由调用方决定，这里不改。
    func save(_ doc: DocumentRecord) {
        ensureOpen()
        let sql = """
        INSERT OR REPLACE INTO documents
        (id, type_id, label, number, issue_date, expiry_date, notes,
         fields_json, ocr_text, created_at, updated_at, sort_order,
         member_id, hidden, deleted_at, source_pdf_path)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
        """
        run(sql) { stmt in
            bindText(stmt, 1, doc.id)
            bindText(stmt, 2, doc.typeId)
            bindText(stmt, 3, doc.label)
            bindText(stmt, 4, doc.number)
            bindDate(stmt, 5, doc.issueDate)
            bindDate(stmt, 6, doc.expiryDate)
            bindText(stmt, 7, doc.notes)
            bindText(stmt, 8, Store.encodeFieldsJSON(fields: doc.fields,
                                                     confidence: doc.fieldConfidence))
            bindTextOrNull(stmt, 9, doc.ocrText)
            bindInt(stmt, 10, Store.millis(doc.createdAt))
            bindInt(stmt, 11, Store.millis(doc.updatedAt))
            bindInt(stmt, 12, Int64(doc.sortOrder))
            bindTextOrNull(stmt, 13, doc.memberId)
            bindInt(stmt, 14, doc.hidden ? 1 : 0)
            bindDate(stmt, 15, doc.deletedAt)
            bindTextOrNull(stmt, 16, doc.sourcePdfPath)
        }
        if let pdf = doc.sourcePdfPath, !pdf.isEmpty {
            let url = pdfURL(pdf)
            if FileManager.default.fileExists(atPath: url.path) {
                Store.applyFileProtection(to: url)
            }
        }
        reload()
    }

    func softDelete(id: String) {
        ensureOpen()
        run("UPDATE documents SET deleted_at = ? WHERE id = ?") { stmt in
            bindInt(stmt, 1, Store.millis(Date()))
            bindText(stmt, 2, id)
        }
        reload()
    }

    /// 恢复：清 deleted_at 且取消隐藏（恢复即回首页）。
    func restore(id: String) {
        ensureOpen()
        run("UPDATE documents SET deleted_at = NULL, hidden = 0 WHERE id = ?") { stmt in
            bindText(stmt, 1, id)
        }
        reload()
    }

    /// 彻底删除：删照片行 + 证件行 + 照片文件 + 原 PDF 文件。不可恢复。
    func purge(id: String) {
        ensureOpen()
        var photoPaths: [String] = []
        query("SELECT path FROM photos WHERE document_id = ?", bind: { stmt in
            self.bindText(stmt, 1, id)
        }) { stmt in
            if let path = columnText(stmt, 0) {
                photoPaths.append(path)
            }
        }
        var pdfPath: String? = nil
        query("SELECT source_pdf_path FROM documents WHERE id = ?", bind: { stmt in
            self.bindText(stmt, 1, id)
        }) { stmt in
            pdfPath = columnText(stmt, 0)
        }

        exec("BEGIN IMMEDIATE TRANSACTION")
        run("DELETE FROM photos WHERE document_id = ?") { stmt in
            bindText(stmt, 1, id)
        }
        run("DELETE FROM documents WHERE id = ?") { stmt in
            bindText(stmt, 1, id)
        }
        exec("COMMIT")

        let fm = FileManager.default
        for path in photoPaths {
            try? fm.removeItem(at: photoURL(path))
        }
        if let pdf = pdfPath, !pdf.isEmpty {
            try? fm.removeItem(at: pdfURL(pdf))
        }
        reload()
    }

    func setHidden(id: String, hidden: Bool) {
        ensureOpen()
        run("UPDATE documents SET hidden = ? WHERE id = ?") { stmt in
            bindInt(stmt, 1, hidden ? 1 : 0)
            bindText(stmt, 2, id)
        }
        reload()
    }

    /// 拖动重排：依次写 sort_order 1..n。
    func reorder(ids: [String]) {
        ensureOpen()
        exec("BEGIN IMMEDIATE TRANSACTION")
        var order = 1
        for id in ids {
            let current = order
            run("UPDATE documents SET sort_order = ? WHERE id = ?") { stmt in
                bindInt(stmt, 1, Int64(current))
                bindText(stmt, 2, id)
            }
            order += 1
        }
        exec("COMMIT")
        reload()
    }

    /// 新证件排序号：全表（含隐藏/已删除）MAX(sort_order)+1。
    func nextSortOrder() -> Int {
        ensureOpen()
        var maxOrder: Int64 = 0
        query("SELECT COALESCE(MAX(sort_order), 0) FROM documents") { stmt in
            maxOrder = sqlite3_column_int64(stmt, 0)
        }
        return Int(maxOrder) + 1
    }

    /// 清理超过 30 天的最近删除（deleted_at < now-30天，时间戳口径）。
    @discardableResult
    func purgeExpiredTrash() -> Int {
        ensureOpen()
        let cutoff = Store.millis(Date()) - Int64(DocumentRecord.trashRetentionDays) * 24 * 3600 * 1000
        var ids: [String] = []
        query("SELECT id FROM documents WHERE deleted_at IS NOT NULL AND deleted_at < ?",
              bind: { stmt in self.bindInt(stmt, 1, cutoff) }) { stmt in
            if let id = columnText(stmt, 0) {
                ids.append(id)
            }
        }
        for id in ids {
            purge(id: id)
        }
        return ids.count
    }

    // MARK: - 成员 / 类型

    /// 无成员时懒建主成员「我」（进编辑/新建证件时触发，
    /// Flutter ensurePrimaryMember 口径：新 id 为小写 UUID，
    /// 不是迁移种子 id）；已有成员直接返回主成员。
    @discardableResult
    func ensurePrimaryMember() -> Member {
        ensureOpen()
        reload()
        if let primary = primaryMember() {
            return primary
        }
        return addMember(name: Member.seedPrimaryName)
    }

    func addMember(name: String) -> Member {
        ensureOpen()
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        // 是否首位成员以库内计数为准，不依赖可能过期的内存数组。
        var memberCount: Int64 = 0
        query("SELECT COUNT(*) FROM members") { stmt in
            memberCount = sqlite3_column_int64(stmt, 0)
        }
        let member = Member(id: UUID().uuidString.lowercased(),
                            name: trimmed,
                            isPrimary: memberCount == 0,
                            createdAt: Date())
        run("INSERT INTO members (id, name, is_primary, created_at) VALUES (?, ?, ?, ?)") { stmt in
            bindText(stmt, 1, member.id)
            bindText(stmt, 2, member.name)
            bindInt(stmt, 3, member.isPrimary ? 1 : 0)
            bindInt(stmt, 4, Store.millis(member.createdAt))
        }
        reload()
        return member
    }

    func addCustomType(name: String) -> DocType {
        ensureOpen()
        reload()
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        var maxOrder: Int? = nil
        for t in types {
            if let current = maxOrder {
                if t.sortOrder > current {
                    maxOrder = t.sortOrder
                }
            } else {
                maxOrder = t.sortOrder
            }
        }
        let base = maxOrder ?? Schemas.builtinTypes.count
        let type = DocType(id: UUID().uuidString.lowercased(),
                           name: trimmed,
                           icon: "custom",
                           isBuiltin: false,
                           sortOrder: base + 1)
        run("INSERT INTO document_types (id, name, icon, is_builtin, sort_order) VALUES (?, ?, ?, 0, ?)") { stmt in
            bindText(stmt, 1, type.id)
            bindText(stmt, 2, type.name)
            bindText(stmt, 3, type.icon)
            bindInt(stmt, 4, Int64(type.sortOrder))
        }
        reload()
        return type
    }

    /// 重命名自定义类型（Flutter renameCustomType/updateType 口径）：
    /// 名字先 trim，空名不写；仅自定义类型可改（is_builtin = 0 守卫，
    /// 内置类型即使误传 id 也不会被改名）。返回是否真改到一行。
    @discardableResult
    func renameCustomType(id: String, name: String) -> Bool {
        ensureOpen()
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        let changes = run(
            "UPDATE document_types SET name = ? WHERE id = ? AND is_builtin = 0"
        ) { stmt in
            bindText(stmt, 1, trimmed)
            bindText(stmt, 2, id)
        }
        reload()
        return changes > 0
    }

    /// 该类型下证件张数（含已隐藏/最近删除，Flutter
    /// countDocumentsOfType 口径：全表按 type_id 计数）。
    func countDocumentsOfType(_ typeId: String) -> Int {
        ensureOpen()
        var count: Int64 = 0
        query("SELECT COUNT(*) FROM documents WHERE type_id = ?",
              bind: { stmt in self.bindText(stmt, 1, typeId) }) { stmt in
            count = sqlite3_column_int64(stmt, 0)
        }
        return Int(count)
    }

    /// 删除自定义类型（Flutter deleteCustomType 口径）：类型下还有
    /// 证件（含已隐藏/最近删除）时拒绝删除；仅自定义类型可删。
    @discardableResult
    func deleteCustomType(id: String) -> DeleteCustomTypeResult {
        ensureOpen()
        guard countDocumentsOfType(id) == 0 else { return .hasDocuments }
        let changes = run(
            "DELETE FROM document_types WHERE id = ? AND is_builtin = 0"
        ) { stmt in
            bindText(stmt, 1, id)
        }
        reload()
        return changes > 0 ? .deleted : .failed
    }

    // MARK: - 清空全部数据

    /// 删除全部数据（Flutter DocumentRepository.deleteAllData +
    /// DatabaseService.deleteAll 口径）：同一事务清照片行、证件、
    /// 成员、自定义类型（内置类型保留），随后删全部照片文件与
    /// 原 PDF 文件。清后不重种成员——成员为空、仅剩内置类型，
    /// 与 Flutter 清后状态一致；启动/重开也不自动建回，
    /// 只有进编辑/新建证件时 ensurePrimaryMember 才懒建「我」。
    /// 应用锁（PIN/面容 ID 开关）不在库内，不受影响。
    /// 返回事务是否成功；失败时回滚且不删文件。
    @discardableResult
    func deleteAllData() -> Bool {
        ensureOpen()
        guard exec("BEGIN IMMEDIATE TRANSACTION") else { return false }
        let statements = [
            "DELETE FROM photos",
            "DELETE FROM documents",
            "DELETE FROM members",
            "DELETE FROM document_types WHERE is_builtin = 0",
        ]
        for sql in statements {
            if !exec(sql) {
                exec("ROLLBACK")
                reload()
                return false
            }
        }
        guard exec("COMMIT") else {
            exec("ROLLBACK")
            reload()
            return false
        }
        let fm = FileManager.default
        for dir in [photosDir, pdfsDir] {
            if let items = try? fm.contentsOfDirectory(
                at: dir, includingPropertiesForKeys: nil) {
                for item in items {
                    try? fm.removeItem(at: item)
                }
            }
        }
        reload()
        return true
    }

    // MARK: - 照片

    /// 照片入库。文件不存在或为空（savePhotoImage 写盘失败时
    /// 它仍返回文件名）则不写记录，避免产生指向缺失文件的坏记录；
    /// 调用方界面按 store.photos 刷新，自然不会出现这张。
    func addPhoto(_ p: DocPhoto) {
        ensureOpen()
        let fileURL = photoURL(p.path)
        let attrs = try? FileManager.default.attributesOfItem(atPath: fileURL.path)
        let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
        guard size > 0 else { return }
        Store.applyFileProtection(to: fileURL)
        run("INSERT OR REPLACE INTO photos (id, document_id, path, label, created_at) VALUES (?, ?, ?, ?, ?)") { stmt in
            bindText(stmt, 1, p.id.lowercased())
            bindText(stmt, 2, p.documentId)
            bindText(stmt, 3, (p.path as NSString).lastPathComponent)
            bindText(stmt, 4, p.label)
            bindInt(stmt, 5, Store.millis(p.createdAt))
        }
        reload()
    }

    /// 删照片行 + 文件。
    func removePhoto(id: String) {
        ensureOpen()
        var path: String? = nil
        query("SELECT path FROM photos WHERE id = ?", bind: { stmt in
            self.bindText(stmt, 1, id)
        }) { stmt in
            path = columnText(stmt, 0)
        }
        run("DELETE FROM photos WHERE id = ?") { stmt in
            bindText(stmt, 1, id)
        }
        if let p = path, !p.isEmpty {
            try? FileManager.default.removeItem(at: photoURL(p))
        }
        reload()
    }

    func updatePhotoLabel(id: String, label: String) {
        ensureOpen()
        run("UPDATE photos SET label = ? WHERE id = ?") { stmt in
            bindText(stmt, 1, label)
            bindText(stmt, 2, id)
        }
        reload()
    }

    // MARK: - fields_json 编解码（{key:{value,confidence}}，容错旧格式）

    static func encodeFieldsJSON(fields: [String: String],
                                 confidence: [String: Double]) -> String {
        var obj: [String: [String: Any]] = [:]
        for (key, value) in fields {
            let conf = confidence[key] ?? 1.0
            obj[key] = ["value": value, "confidence": conf]
        }
        if let data = try? JSONSerialization.data(withJSONObject: obj, options: []),
           let text = String(data: data, encoding: .utf8) {
            return text
        }
        return "{}"
    }

    static func decodeFieldsJSON(_ text: String)
        -> (fields: [String: String], confidence: [String: Double]) {
        var fields: [String: String] = [:]
        var confidence: [String: Double] = [:]
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            return (fields, confidence)
        }
        guard let data = trimmed.data(using: .utf8),
              let parsed = try? JSONSerialization.jsonObject(with: data, options: []),
              let dict = parsed as? [String: Any] else {
            return (fields, confidence)
        }
        for (key, raw) in dict {
            if let entry = raw as? [String: Any] {
                if let value = entry["value"] as? String {
                    fields[key] = value
                } else if let value = entry["value"] as? NSNumber {
                    fields[key] = value.stringValue
                }
                if let conf = entry["confidence"] as? NSNumber {
                    confidence[key] = conf.doubleValue
                } else {
                    confidence[key] = 1.0
                }
            } else if let value = raw as? String {
                // 旧格式：值直接是字符串。
                fields[key] = value
                confidence[key] = 1.0
            } else if let value = raw as? NSNumber {
                fields[key] = value.stringValue
                confidence[key] = 1.0
            }
        }
        return (fields, confidence)
    }

    // MARK: - 日期毫秒转换

    static func millis(_ date: Date) -> Int64 {
        return Int64((date.timeIntervalSince1970 * 1000.0).rounded())
    }

    static func date(fromMillis ms: Int64) -> Date {
        return Date(timeIntervalSince1970: Double(ms) / 1000.0)
    }

    // MARK: - SQLite C API 封装

    /// SQLITE_TRANSIENT：让 SQLite 拷贝绑定文本。
    private var transientDestructor: sqlite3_destructor_type {
        return unsafeBitCast(-1, to: sqlite3_destructor_type.self)
    }

    @discardableResult
    private func exec(_ sql: String) -> Bool {
        guard let handle = db else { return false }
        var errMsg: UnsafeMutablePointer<CChar>? = nil
        let rc = sqlite3_exec(handle, sql, nil, nil, &errMsg)
        if let msg = errMsg {
            sqlite3_free(msg)
        }
        return rc == SQLITE_OK
    }

    private func prepare(_ sql: String) -> OpaquePointer? {
        guard let handle = db else { return nil }
        var stmt: OpaquePointer? = nil
        let rc = sqlite3_prepare_v2(handle, sql, -1, &stmt, nil)
        if rc != SQLITE_OK {
            if let s = stmt {
                sqlite3_finalize(s)
            }
            return nil
        }
        return stmt
    }

    /// 执行写语句，bind 闭包里绑定参数（下标从 1 起）。
    /// 返回受影响行数（sqlite3_changes），供改名/删类型判定是否真写到。
    @discardableResult
    private func run(_ sql: String, bind: (OpaquePointer) -> Void) -> Int32 {
        guard let handle = db, let stmt = prepare(sql) else { return 0 }
        bind(stmt)
        sqlite3_step(stmt)
        let changes = sqlite3_changes(handle)
        sqlite3_finalize(stmt)
        return changes
    }

    /// 执行查询，逐行回调；bind 可选。
    private func query(_ sql: String,
                       bind: ((OpaquePointer) -> Void)? = nil,
                       row: (OpaquePointer) -> Void) {
        guard let stmt = prepare(sql) else { return }
        if let bindBlock = bind {
            bindBlock(stmt)
        }
        while sqlite3_step(stmt) == SQLITE_ROW {
            row(stmt)
        }
        sqlite3_finalize(stmt)
    }

    private func bindText(_ stmt: OpaquePointer, _ index: Int32, _ value: String) {
        value.withCString { cString in
            sqlite3_bind_text(stmt, index, cString, -1, transientDestructor)
        }
    }

    private func bindTextOrNull(_ stmt: OpaquePointer, _ index: Int32, _ value: String?) {
        if let v = value {
            bindText(stmt, index, v)
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func bindInt(_ stmt: OpaquePointer, _ index: Int32, _ value: Int64) {
        sqlite3_bind_int64(stmt, index, value)
    }

    private func bindDate(_ stmt: OpaquePointer, _ index: Int32, _ value: Date?) {
        if let d = value {
            sqlite3_bind_int64(stmt, index, Store.millis(d))
        } else {
            sqlite3_bind_null(stmt, index)
        }
    }

    private func columnText(_ stmt: OpaquePointer, _ index: Int32) -> String? {
        if sqlite3_column_type(stmt, index) == SQLITE_NULL {
            return nil
        }
        guard let ptr = sqlite3_column_text(stmt, index) else { return nil }
        let length = Int(sqlite3_column_bytes(stmt, index))
        let data = Data(bytes: ptr, count: length)
        return String(data: data, encoding: .utf8)
    }

    private func columnDate(_ stmt: OpaquePointer, _ index: Int32) -> Date? {
        if sqlite3_column_type(stmt, index) == SQLITE_NULL {
            return nil
        }
        return Store.date(fromMillis: sqlite3_column_int64(stmt, index))
    }
}
