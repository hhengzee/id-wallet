import Foundation
import Compression
import SQLite3

/// 备份 manifest（zip 根目录 manifest.json，与 Flutter 版字段一致）。
struct BackupManifest {
    var formatVersion: Int
    var appVersion: String
    var dbVersion: Int
    var exportedAt: String
    var documents: Int
    var photos: Int
    var sourcePdfs: Int

    init(formatVersion: Int = 1, appVersion: String = "", dbVersion: Int = 7,
         exportedAt: String = "", documents: Int = 0, photos: Int = 0,
         sourcePdfs: Int = 0) {
        self.formatVersion = formatVersion
        self.appVersion = appVersion
        self.dbVersion = dbVersion
        self.exportedAt = exportedAt
        self.documents = documents
        self.photos = photos
        self.sourcePdfs = sourcePdfs
    }

    /// counts 嵌套访问兼容（manifest.json 里 counts 是嵌套对象）。
    var counts: BackupManifestCounts {
        return BackupManifestCounts(documents: documents, photos: photos,
                                    sourcePdfs: sourcePdfs)
    }
}

struct BackupManifestCounts {
    var documents: Int
    var photos: Int
    var sourcePdfs: Int
}

enum BackupError: Error, LocalizedError {
    case message(String)

    var errorDescription: String? {
        switch self {
        case .message(let text):
            return text
        }
    }
}

/// 备份导出/导入：zip 包（manifest.json + id_wallet.db + photos/ + source_pdfs/），
/// 与 Flutter 版 backup_service.dart 布局/校验链/错误文案一致。
/// zip 读写自实现：写用 stored（不压缩），读支持 stored 与 deflate，并校验 CRC。
enum BackupService {
    static let backupFormatVersion = 1
    static let currentDbVersion = 7
    static let manifestName = "manifest.json"
    static let databaseName = "id_wallet.db"
    static let photosDirName = "photos"
    static let sourcePdfsDirName = "source_pdfs"

    // MARK: - 校验（只读，不动本机数据）

    static func inspect(url: URL) throws -> BackupManifest {
        let entries = try readEntries(url: url)
        return try manifest(from: entries)
    }

    private static func manifest(from entries: [ZipEntry]) throws -> BackupManifest {
        var manifestEntry: ZipEntry? = nil
        for entry in entries {
            if entry.name == manifestName {
                manifestEntry = entry
                break
            }
        }
        guard let found = manifestEntry else {
            throw BackupError.message("这个文件不是证件夹夹的备份：里面没有备份信息。")
        }
        guard let parsed = try? JSONSerialization.jsonObject(with: found.data, options: []),
              let dict = parsed as? [String: Any] else {
            throw BackupError.message("备份信息读不出来，这个备份文件可能已损坏。")
        }
        let counts = dict["counts"] as? [String: Any] ?? [:]
        let manifest = BackupManifest(
            formatVersion: intValue(dict["format_version"]),
            appVersion: dict["app_version"] as? String ?? "",
            dbVersion: intValue(dict["db_version"]),
            exportedAt: dict["exported_at"] as? String ?? "",
            documents: intValue(counts["documents"]),
            photos: intValue(counts["photos"]),
            sourcePdfs: intValue(counts["source_pdfs"])
        )
        if manifest.formatVersion != backupFormatVersion {
            throw BackupError.message("备份格式版本不受支持：请在旧手机上用最新版证件夹夹重新导出备份。")
        }
        if manifest.dbVersion > currentDbVersion {
            throw BackupError.message("这个备份来自更新版本的证件夹夹，请先把本机应用更新到最新版再导入。")
        }
        return manifest
    }

    private static func intValue(_ raw: Any?) -> Int {
        if let number = raw as? NSNumber {
            return number.intValue
        }
        return 0
    }

    // MARK: - 导出

    /// 导出到临时目录，返回 zip 文件 URL；调用方分享完负责删除。
    static func exportBackup(store: Store, appVersion: String) throws -> URL {
        let fileName = "id-wallet-backup-\(dateStamp(Date(), format: "yyyyMMdd")).zip"
        let destination = FileManager.default.temporaryDirectory
            .appendingPathComponent(fileName)
        do {
            return try exportInternal(store: store, appVersion: appVersion,
                                      destination: destination)
        } catch let error as BackupError {
            try? FileManager.default.removeItem(at: destination)
            throw error
        } catch {
            try? FileManager.default.removeItem(at: destination)
            throw BackupError.message("导出备份失败：\(shortError(error))")
        }
    }

    private static func exportInternal(store: Store, appVersion: String,
                                       destination: URL) throws -> URL {
        store.reload()
        let photoFiles = listTopLevelFiles(store.photosDir)
        let pdfFiles = listTopLevelFiles(store.pdfsDir)

        let manifestDict: [String: Any] = [
            "format_version": backupFormatVersion,
            "app_version": appVersion,
            "db_version": currentDbVersion,
            "exported_at": iso8601String(Date()),
            "counts": [
                "documents": store.documents.count,
                "photos": photoFiles.count,
                "source_pdfs": pdfFiles.count,
            ],
        ]
        let manifestData = try JSONSerialization.data(withJSONObject: manifestDict, options: [])

        var entries: [(name: String, data: Data)] = []
        entries.append((name: manifestName, data: manifestData))

        // 照片/PDF 原始文件字节进 zip（顶层文件，路径序）。
        var fileEntries: [(name: String, data: Data)] = []
        for file in photoFiles {
            let data = try Data(contentsOf: file)
            fileEntries.append((name: "\(photosDirName)/\(file.lastPathComponent)", data: data))
        }
        for file in pdfFiles {
            let data = try Data(contentsOf: file)
            fileEntries.append((name: "\(sourcePdfsDirName)/\(file.lastPathComponent)", data: data))
        }

        // 关库再拷 DB，保证无未落盘 journal；拷完立刻 reopen。
        store.closeDB()
        var dbData: Data? = nil
        var dbError: Error? = nil
        if FileManager.default.fileExists(atPath: store.dbURL.path) {
            do {
                dbData = try Data(contentsOf: store.dbURL)
            } catch {
                dbError = error
            }
        }
        store.reopen()
        guard let databaseData = dbData else {
            if dbError != nil {
                throw dbError!
            }
            throw BackupError.message("备份失败：找不到数据库文件，请重试。")
        }
        entries.append((name: databaseName, data: databaseData))
        entries.append(contentsOf: fileEntries)

        let zipData = try ZipWriter.makeZip(entries: entries)
        try? FileManager.default.removeItem(at: destination)
        try zipData.write(to: destination, options: [.atomic])
        return destination
    }

    // MARK: - 导入（整库覆盖替换，无合并）

    static func importBackup(url: URL, store: Store) throws
        -> (manifest: BackupManifest, documents: Int) {
        let scoped = url.startAccessingSecurityScopedResource()
        defer {
            if scoped {
                url.stopAccessingSecurityScopedResource()
            }
        }

        // 校验链：manifest/版本（inspect 内）+ DB 条目存在。
        let entries = try readEntries(url: url)
        let manifest = try manifest(from: entries)
        var hasDatabase = false
        for entry in entries {
            if entry.name == databaseName {
                hasDatabase = true
                break
            }
        }
        if !hasDatabase {
            throw BackupError.message("备份文件不完整：里面没有数据库，请换一个备份文件。")
        }

        // 本机有数据先做安全备份并保留（不照抄 Flutter 版 finally 删除的缺陷）。
        store.reload()
        var safetyURL: URL? = nil
        if store.documents.count > 0 {
            let exported = try exportBackup(store: store, appVersion: manifest.appVersion)
            let safetyName = "id-wallet-backup-before-import-"
                + dateStamp(Date(), format: "yyyyMMdd-HHmmss") + ".zip"
            let safety = store.documentsDir.appendingPathComponent(safetyName)
            try? FileManager.default.removeItem(at: safety)
            try FileManager.default.copyItem(at: exported, to: safety)
            try? FileManager.default.removeItem(at: exported)
            safetyURL = safety
        }

        // 暂存解包 + 校验暂存 DB 可打开（未动本机数据）。
        let staging = try stageEntries(entries)
        defer {
            try? FileManager.default.removeItem(at: staging)
        }
        try validateStagedDatabase(staging.appendingPathComponent(databaseName))

        // 替换阶段：失败尝试从安全备份恢复。
        do {
            try replaceFromStaging(store: store, staging: staging)
        } catch {
            let original = error
            if let safety = safetyURL {
                do {
                    try restoreFromBackupFile(safety, store: store)
                } catch {
                    // 恢复也失败：保留安全备份文件，文案带文件名。
                    store.reopen()
                    throw BackupError.message(
                        "导入失败，且自动恢复也失败了。导入前的安全备份还在：\(safety.lastPathComponent)，请用它重新导入。")
                }
            } else {
                store.reopen()
            }
            if let backupError = original as? BackupError {
                throw backupError
            }
            throw BackupError.message("导入失败：\(shortError(original))")
        }

        store.reload()
        return (manifest: manifest, documents: store.documents.count)
    }

    private static func restoreFromBackupFile(_ url: URL, store: Store) throws {
        let entries = try readEntries(url: url)
        let staging = try stageEntries(entries)
        defer {
            try? FileManager.default.removeItem(at: staging)
        }
        try validateStagedDatabase(staging.appendingPathComponent(databaseName))
        try replaceFromStaging(store: store, staging: staging)
    }

    /// 解包到暂存区。防路径穿越：只落位已知条目，
    /// photos/source_pdfs 只取 basename，未知条目与目录条目忽略。
    private static func stageEntries(_ entries: [ZipEntry]) throws -> URL {
        let staging = FileManager.default.temporaryDirectory
            .appendingPathComponent("id-wallet-import-\(Int64(Date().timeIntervalSince1970 * 1000))",
                                    isDirectory: true)
        let fm = FileManager.default
        try? fm.removeItem(at: staging)
        try fm.createDirectory(at: staging, withIntermediateDirectories: true, attributes: nil)
        try fm.createDirectory(at: staging.appendingPathComponent(photosDirName),
                               withIntermediateDirectories: true, attributes: nil)
        try fm.createDirectory(at: staging.appendingPathComponent(sourcePdfsDirName),
                               withIntermediateDirectories: true, attributes: nil)

        for entry in entries {
            let name = entry.name
            if name.hasSuffix("/") || name == manifestName {
                continue
            }
            if name == databaseName {
                try entry.data.write(to: staging.appendingPathComponent(databaseName))
            } else if name.hasPrefix(photosDirName + "/") {
                let base = (name as NSString).lastPathComponent
                if !base.isEmpty && base != ".." && base != "." {
                    try entry.data.write(
                        to: staging.appendingPathComponent(photosDirName)
                            .appendingPathComponent(base))
                }
            } else if name.hasPrefix(sourcePdfsDirName + "/") {
                let base = (name as NSString).lastPathComponent
                if !base.isEmpty && base != ".." && base != "." {
                    try entry.data.write(
                        to: staging.appendingPathComponent(sourcePdfsDirName)
                            .appendingPathComponent(base))
                }
            }
            // 未知条目不落入本机。
        }
        return staging
    }

    /// 暂存 DB 只读打开并查 sqlite_master（含 documents 表）。
    private static func validateStagedDatabase(_ url: URL) throws {
        var handle: OpaquePointer? = nil
        let flags = SQLITE_OPEN_READONLY | SQLITE_OPEN_FULLMUTEX
        let rc = sqlite3_open_v2(url.path, &handle, flags, nil)
        if rc != SQLITE_OK {
            var detail = "sqlite 错误码 \(rc)"
            if let h = handle {
                if let msg = sqlite3_errmsg(h) {
                    detail = String(cString: msg)
                }
                sqlite3_close(h)
            }
            throw BackupError.message("备份里的数据库打不开（可能已损坏）：\(detail)")
        }
        guard let db = handle else {
            throw BackupError.message("备份里的数据库打不开（可能已损坏）：无法打开")
        }
        defer { sqlite3_close(db) }

        var stmt: OpaquePointer? = nil
        let sql = "SELECT COUNT(*) FROM sqlite_master WHERE type = 'table' AND name = 'documents'"
        let prepareRc = sqlite3_prepare_v2(db, sql, -1, &stmt, nil)
        if prepareRc != SQLITE_OK {
            var detail = "sqlite 错误码 \(prepareRc)"
            if let msg = sqlite3_errmsg(db) {
                detail = String(cString: msg)
            }
            if let s = stmt {
                sqlite3_finalize(s)
            }
            throw BackupError.message("备份里的数据库打不开（可能已损坏）：\(detail)")
        }
        var count: Int64 = 0
        if let s = stmt {
            if sqlite3_step(s) == SQLITE_ROW {
                count = sqlite3_column_int64(s, 0)
            }
            sqlite3_finalize(s)
        }
        if count == 0 {
            throw BackupError.message("备份里的数据库打不开（可能已损坏）：缺少证件数据表")
        }
    }

    /// 关库 → 替换 photos/source_pdfs 顶层文件 → 替换 DB → 删边车文件 → reopen。
    private static func replaceFromStaging(store: Store, staging: URL) throws {
        store.closeDB()
        try replaceDirectoryContents(target: store.photosDir,
                                     staging: staging.appendingPathComponent(photosDirName))
        try replaceDirectoryContents(target: store.pdfsDir,
                                     staging: staging.appendingPathComponent(sourcePdfsDirName))
        let fm = FileManager.default
        try? fm.removeItem(at: store.dbURL)
        try fm.copyItem(at: staging.appendingPathComponent(databaseName), to: store.dbURL)
        for suffix in ["-wal", "-shm", "-journal"] {
            try? fm.removeItem(atPath: store.dbURL.path + suffix)
        }
        store.reopen()
        store.reload()
    }

    private static func replaceDirectoryContents(target: URL, staging: URL) throws {
        let fm = FileManager.default
        try fm.createDirectory(at: target, withIntermediateDirectories: true, attributes: nil)
        let existing = try fm.contentsOfDirectory(at: target,
                                                  includingPropertiesForKeys: nil,
                                                  options: [])
        for item in existing {
            try fm.removeItem(at: item)
        }
        if fm.fileExists(atPath: staging.path) {
            for file in listTopLevelFiles(staging) {
                try fm.copyItem(at: file,
                                to: target.appendingPathComponent(file.lastPathComponent))
            }
        }
    }

    // MARK: - 工具

    private static func readEntries(url: URL) throws -> [ZipEntry] {
        let fm = FileManager.default
        if !fm.fileExists(atPath: url.path) {
            throw BackupError.message("找不到备份文件，请重新选择。")
        }
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw BackupError.message("备份文件读不出来：\(shortError(error))")
        }
        do {
            return try ZipReader.readEntries(data: data)
        } catch {
            throw BackupError.message("这个文件不是有效的备份（可能已损坏）：\(shortError(error))")
        }
    }

    private static func listTopLevelFiles(_ dir: URL) -> [URL] {
        let fm = FileManager.default
        guard let items = try? fm.contentsOfDirectory(
            at: dir,
            includingPropertiesForKeys: [.isRegularFileKey],
            options: [.skipsHiddenFiles]) else {
            return []
        }
        var files: [URL] = []
        for item in items {
            let values = try? item.resourceValues(forKeys: [.isRegularFileKey])
            if let isFile = values?.isRegularFile, isFile {
                files.append(item)
            }
        }
        files.sort { (a: URL, b: URL) -> Bool in
            return a.lastPathComponent < b.lastPathComponent
        }
        return files
    }

    private static func shortError(_ error: Error) -> String {
        var text = String(describing: error)
        if let backupError = error as? BackupError,
           let description = backupError.errorDescription {
            text = description
        }
        if text.count > 120 {
            text = String(text.prefix(120)) + "…"
        }
        return text
    }

    private static func dateStamp(_ date: Date, format: String) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = format
        return formatter.string(from: date)
    }

    private static func iso8601String(_ date: Date) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ss.SSSZZZZZ"
        return formatter.string(from: date)
    }
}

// MARK: - CRC32

private enum CRC32 {
    private static let table: [UInt32] = {
        var table: [UInt32] = []
        for i in 0..<256 {
            var c = UInt32(i)
            for _ in 0..<8 {
                if c & 1 != 0 {
                    c = 0xEDB88320 ^ (c >> 1)
                } else {
                    c = c >> 1
                }
            }
            table.append(c)
        }
        return table
    }()

    static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        for byte in data {
            let index = Int((crc ^ UInt32(byte)) & 0xFF)
            crc = table[index] ^ (crc >> 8)
        }
        return crc ^ 0xFFFFFFFF
    }
}

// MARK: - Zip 写入（stored 不压缩）

private enum ZipWriter {
    static func makeZip(entries: [(name: String, data: Data)]) throws -> Data {
        if entries.count >= 0xFFFF {
            throw BackupError.message("文件太多，无法打包备份。")
        }
        var out = Data()
        var central = Data()
        let dos = dosDateTime(Date())

        for entry in entries {
            let nameBytes = [UInt8](entry.name.utf8)
            if entry.data.count > Int(UInt32.max) || out.count > Int(UInt32.max) {
                throw BackupError.message("备份文件太大，无法打包。")
            }
            let crc = CRC32.checksum(entry.data)
            let size = UInt32(entry.data.count)
            let localOffset = UInt32(out.count)

            // 本地文件头
            out.appendZipUInt32(0x04034b50)
            out.appendZipUInt16(20)          // version needed
            out.appendZipUInt16(0x0800)      // flags: UTF-8 文件名
            out.appendZipUInt16(0)           // method: stored
            out.appendZipUInt16(dos.time)
            out.appendZipUInt16(dos.date)
            out.appendZipUInt32(crc)
            out.appendZipUInt32(size)        // compressed size
            out.appendZipUInt32(size)        // uncompressed size
            out.appendZipUInt16(UInt16(nameBytes.count))
            out.appendZipUInt16(0)           // extra length
            out.append(contentsOf: nameBytes)
            out.append(entry.data)

            // 中央目录条目
            central.appendZipUInt32(0x02014b50)
            central.appendZipUInt16(20)      // version made by
            central.appendZipUInt16(20)      // version needed
            central.appendZipUInt16(0x0800)
            central.appendZipUInt16(0)
            central.appendZipUInt16(dos.time)
            central.appendZipUInt16(dos.date)
            central.appendZipUInt32(crc)
            central.appendZipUInt32(size)
            central.appendZipUInt32(size)
            central.appendZipUInt16(UInt16(nameBytes.count))
            central.appendZipUInt16(0)       // extra
            central.appendZipUInt16(0)       // comment
            central.appendZipUInt16(0)       // disk number
            central.appendZipUInt16(0)       // internal attrs
            central.appendZipUInt32(0)       // external attrs
            central.appendZipUInt32(localOffset)
            central.append(contentsOf: nameBytes)
        }

        let centralOffset = UInt32(out.count)
        out.append(central)
        // 中央目录结束记录
        out.appendZipUInt32(0x06054b50)
        out.appendZipUInt16(0)
        out.appendZipUInt16(0)
        out.appendZipUInt16(UInt16(entries.count))
        out.appendZipUInt16(UInt16(entries.count))
        out.appendZipUInt32(UInt32(central.count))
        out.appendZipUInt32(centralOffset)
        out.appendZipUInt16(0)               // comment length
        return out
    }

    private static func dosDateTime(_ date: Date) -> (time: UInt16, date: UInt16) {
        let comps = Calendar.current.dateComponents(
            [.year, .month, .day, .hour, .minute, .second], from: date)
        var year = (comps.year ?? 1980) - 1980
        if year < 0 { year = 0 }
        if year > 127 { year = 127 }
        let month = comps.month ?? 1
        let day = comps.day ?? 1
        let hour = comps.hour ?? 0
        let minute = comps.minute ?? 0
        let second = (comps.second ?? 0) / 2
        let dosDate = UInt16((year << 9) | (month << 5) | day)
        let dosTime = UInt16((hour << 11) | (minute << 5) | second)
        return (time: dosTime, date: dosDate)
    }
}

// MARK: - Zip 读取（stored + deflate，校验 CRC）

private struct ZipEntry {
    var name: String
    var data: Data
}

private enum ZipReaderError: Error, CustomStringConvertible {
    case invalid(String)

    var description: String {
        switch self {
        case .invalid(let text):
            return text
        }
    }
}

private enum ZipReader {
    static func readEntries(data: Data) throws -> [ZipEntry] {
        let bytes = [UInt8](data)
        if bytes.count < 22 {
            throw ZipReaderError.invalid("文件太小")
        }
        // 从尾部找中央目录结束记录（EOCD），注释最长 64KB。
        var eocdOffset: Int? = nil
        let minOffset = max(0, bytes.count - 22 - 65536)
        var i = bytes.count - 22
        while i >= minOffset {
            if bytes[i] == 0x50 && bytes[i + 1] == 0x4B
                && bytes[i + 2] == 0x05 && bytes[i + 3] == 0x06 {
                eocdOffset = i
                break
            }
            i -= 1
        }
        guard let eocd = eocdOffset else {
            throw ZipReaderError.invalid("找不到 zip 目录")
        }
        let totalEntries = Int(readUInt16(bytes, eocd + 10))
        let centralSize = Int(readUInt32(bytes, eocd + 12))
        let centralOffset = Int(readUInt32(bytes, eocd + 16))
        if totalEntries == 0xFFFF || centralSize == Int(UInt32.max)
            || centralOffset == Int(UInt32.max) {
            throw ZipReaderError.invalid("不支持 ZIP64 备份")
        }
        if centralOffset < 0 || centralOffset + centralSize > bytes.count {
            throw ZipReaderError.invalid("zip 目录越界")
        }

        var entries: [ZipEntry] = []
        var offset = centralOffset
        for _ in 0..<totalEntries {
            if offset + 46 > bytes.count {
                throw ZipReaderError.invalid("zip 目录损坏")
            }
            if readUInt32(bytes, offset) != 0x02014b50 {
                throw ZipReaderError.invalid("zip 目录损坏")
            }
            let method = readUInt16(bytes, offset + 10)
            let crc = readUInt32(bytes, offset + 16)
            let compressedSize = Int(readUInt32(bytes, offset + 20))
            let uncompressedSize = Int(readUInt32(bytes, offset + 24))
            let nameLength = Int(readUInt16(bytes, offset + 28))
            let extraLength = Int(readUInt16(bytes, offset + 30))
            let commentLength = Int(readUInt16(bytes, offset + 32))
            let localOffset = Int(readUInt32(bytes, offset + 42))
            let nameStart = offset + 46
            if nameStart + nameLength > bytes.count {
                throw ZipReaderError.invalid("zip 条目名损坏")
            }
            let nameData = Data(bytes[nameStart..<(nameStart + nameLength)])
            let name = String(data: nameData, encoding: .utf8) ?? ""

            let entryData = try extract(bytes: bytes,
                                        localOffset: localOffset,
                                        method: method,
                                        compressedSize: compressedSize,
                                        uncompressedSize: uncompressedSize)
            if entryData.count != uncompressedSize {
                throw ZipReaderError.invalid("条目 \(name) 大小不符")
            }
            if CRC32.checksum(entryData) != crc {
                throw ZipReaderError.invalid("条目 \(name) CRC 校验失败")
            }
            entries.append(ZipEntry(name: name, data: entryData))

            offset = nameStart + nameLength + extraLength + commentLength
        }
        return entries
    }

    private static func extract(bytes: [UInt8], localOffset: Int, method: UInt16,
                                compressedSize: Int, uncompressedSize: Int) throws -> Data {
        if localOffset < 0 || localOffset + 30 > bytes.count {
            throw ZipReaderError.invalid("zip 本地头越界")
        }
        if readUInt32(bytes, localOffset) != 0x04034b50 {
            throw ZipReaderError.invalid("zip 本地头损坏")
        }
        let nameLength = Int(readUInt16(bytes, localOffset + 26))
        let extraLength = Int(readUInt16(bytes, localOffset + 28))
        let dataStart = localOffset + 30 + nameLength + extraLength
        if dataStart < 0 || dataStart + compressedSize > bytes.count {
            throw ZipReaderError.invalid("zip 条目数据越界")
        }
        let compressed = Data(bytes[dataStart..<(dataStart + compressedSize)])
        switch method {
        case 0:
            return compressed
        case 8:
            guard let inflated = inflate(compressed, expectedSize: uncompressedSize) else {
                throw ZipReaderError.invalid("deflate 解压失败")
            }
            return inflated
        default:
            throw ZipReaderError.invalid("不支持的压缩方式 \(method)")
        }
    }

    /// zip 的 deflate 是 raw deflate（RFC1951，无 zlib 头尾）。
    /// Apple Compression 框架的 COMPRESSION_ZLIB 实际处理的正是
    /// raw deflate 流（已知行为：编码结果不带 zlib 头尾，
    /// 要拼 zlib 格式需自己加 0x78 头与 Adler32 尾），
    /// 因此可直接解 zip deflate 条目。
    /// 若直解失败，再兜底尝试拼 zlib 头尾后解一次。
    private static func inflate(_ data: Data, expectedSize: Int) -> Data? {
        if expectedSize == 0 {
            return Data()
        }
        if let result = decodeZlib(data, expectedSize: expectedSize) {
            return result
        }
        var wrapped = Data([0x78, 0x9C])
        wrapped.append(data)
        wrapped.append(contentsOf: [0, 0, 0, 1] as [UInt8])
        return decodeZlib(wrapped, expectedSize: expectedSize)
    }

    private static func decodeZlib(_ data: Data, expectedSize: Int) -> Data? {
        if data.isEmpty {
            return nil
        }
        var destination = [UInt8](repeating: 0, count: expectedSize + 64)
        var written = 0
        destination.withUnsafeMutableBufferPointer { dstBuffer in
            data.withUnsafeBytes { srcRaw in
                guard let dstBase = dstBuffer.baseAddress,
                      let srcBase = srcRaw.baseAddress else {
                    return
                }
                let srcPtr = srcBase.assumingMemoryBound(to: UInt8.self)
                written = compression_decode_buffer(dstBase, expectedSize + 64,
                                                    srcPtr, data.count,
                                                    nil, COMPRESSION_ZLIB)
            }
        }
        if written != expectedSize {
            return nil
        }
        return Data(destination[0..<expectedSize])
    }

    private static func readUInt16(_ bytes: [UInt8], _ offset: Int) -> UInt16 {
        let low = UInt16(bytes[offset])
        let high = UInt16(bytes[offset + 1])
        return low | (high << 8)
    }

    private static func readUInt32(_ bytes: [UInt8], _ offset: Int) -> UInt32 {
        var value: UInt32 = 0
        value |= UInt32(bytes[offset])
        value |= UInt32(bytes[offset + 1]) << 8
        value |= UInt32(bytes[offset + 2]) << 16
        value |= UInt32(bytes[offset + 3]) << 24
        return value
    }
}

// MARK: - Data 小端追加

fileprivate extension Data {
    mutating func appendZipUInt16(_ value: UInt16) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
    }

    mutating func appendZipUInt32(_ value: UInt32) {
        append(UInt8(value & 0xFF))
        append(UInt8((value >> 8) & 0xFF))
        append(UInt8((value >> 16) & 0xFF))
        append(UInt8((value >> 24) & 0xFF))
    }
}
