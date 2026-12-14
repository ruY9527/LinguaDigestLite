//
//  CloudSyncService.swift
//  LinguaDigestLite
//
//  P2-02: Lightweight iCloud (CloudKit private database) incremental sync.
//
//  Design notes
//  - Every synchronisable table gained `updatedAt` (LWW timestamp) and
//    `isDeleted` (tombstone) columns plus maintainance triggers (see
//    DatabaseManager.ensureCloudSyncSchema). Existing CRUD call sites are
//    untouched.
//  - Each local row is stored as ONE CKRecord whose `payload` field is the JSON
//    encoding of the row. Pull uses CKFetchRecordZoneChangesOperation with a
//    persisted CKServerChangeToken, so only changed records are transferred.
//  - Merge policy: last-writer-wins on `updatedAt`; for vocabulary the
//    `categoryIds` set is unioned and `reviewCount` takes the maximum.
//  - No third-party dependency, iOS 16+ native CloudKit only. When iCloud is
//    not configured the operations report an error which is surfaced in the UI;
//    all offline features keep working.
//

import Foundation
import CloudKit

@MainActor
final class CloudSyncService: ObservableObject {
    static let shared = CloudSyncService()

    // MARK: - Published state

    @Published var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: enabledKey) }
    }
    @Published private(set) var isSyncing = false
    @Published private(set) var lastSyncDate: Date?
    @Published var syncErrorMessage: String?

    // MARK: - Private

    private let defaults = UserDefaults.standard
    private let database = CKContainer.default().privateCloudDatabase
    private let zoneID = CKRecordZone.ID(zoneName: CloudSyncService.zoneName, ownerName: CKCurrentUserDefaultName)

    private static let zoneName = "LinguaDigestSyncZone"
    private static let tables = ["feeds", "articles", "vocabulary", "categories", "saved_sentences"]

    private let enabledKey = "cloudSync.enabled"
    private let tokenKey = "cloudSync.zoneToken"
    private let zoneReadyKey = "cloudSync.zoneReady"
    private let lastSyncKey = "cloudSync.lastSync"
    private let pushPrefix = "cloudSync.push."

    /// Column whitelist: cloud payload is untrusted input, so only known
    /// columns are ever written into the local database.
    private let allowedColumns: [String: [String]] = [
        "feeds": ["id", "title", "link", "feedUrl", "description", "notes", "imageUrl",
                  "lastUpdated", "isActive", "isBuiltIn", "createdAt", "updateInterval",
                  "etag", "lastModified", "lastRefreshTime", "consecutiveErrors",
                  "updatedAt", "isDeleted"],
        "articles": ["id", "feedId", "title", "link", "author", "summary", "content",
                     "htmlContent", "imageUrl", "publishedAt", "fetchedAt", "isRead",
                     "isFavorite", "readingProgress", "updatedAt", "isDeleted"],
        "vocabulary": ["id", "word", "definition", "phonetic", "partOfSpeech",
                       "contextSnippet", "exampleSentence", "articleId", "categoryId",
                       "categoryIds", "englishDefinition", "groupedDefinitions",
                       "masteredLevel", "nextReviewDate", "addedAt", "lastReviewedAt",
                       "reviewCount", "easeFactor", "interval", "updatedAt", "isDeleted"],
        "categories": ["id", "name", "description", "color", "icon", "createdAt",
                       "isDefault", "order", "updatedAt", "isDeleted"],
        "saved_sentences": ["id", "sentence", "translation", "notes", "articleId",
                            "articleTitle", "paragraphIndex", "charOffset", "source",
                            "categoryIds", "createdAt", "updatedAt", "isDeleted"]
    ]

    private init() {
        self.isEnabled = UserDefaults.standard.bool(forKey: "cloudSync.enabled")
        self.lastSyncDate = UserDefaults.standard.object(forKey: "cloudSync.lastSync") as? Date
    }

    /// A tiny thread-safe one-shot guard for operation callbacks.
    private final class Once {
        private let lock = NSLock()
        private var fired = false
        func run(_ block: () -> Void) {
            lock.lock()
            defer { lock.unlock() }
            if !fired { fired = true; block() }
        }
    }

    // MARK: - Public API

    /// Enables sync and provisions the private record zone. Returns true on
    /// success; the error is surfaced through `syncErrorMessage`.
    func setEnabled(_ enabled: Bool) async -> Bool {
        isEnabled = enabled
        guard enabled else { return true }
        let ok = await ensureZone()
        if ok { await sync() }
        return ok
    }

    /// 重置同步水位线与变更令牌（如本地备份恢复后调用）
    func resetSyncState() {
        defaults.removeObject(forKey: tokenKey)
        for table in Self.tables {
            defaults.removeObject(forKey: pushPrefix + table)
        }
    }

    /// Pulls remote changes since the stored token, then pushes local changes.
    func sync() async {
        guard isEnabled else { return }
        guard !isSyncing else { return }
        isSyncing = true
        syncErrorMessage = nil
        defer { isSyncing = false }

        guard await ensureZone() else { return }
        guard await pullChanges() else { return }
        guard await pushChanges() else { return }

        lastSyncDate = Date()
        defaults.set(lastSyncDate, forKey: lastSyncKey)
    }

    // MARK: - Zone provisioning

    @discardableResult
    private func ensureZone() async -> Bool {
        if defaults.bool(forKey: zoneReadyKey) { return true }
        let error: Error? = await withCheckedContinuation { cont in
            let op = CKModifyRecordZonesOperation(
                recordZonesToSave: [CKRecordZone(zoneID: zoneID)],
                recordZoneIDsToDelete: nil
            )
            let once = Once()
            op.modifyRecordZonesResultBlock = { result in
                switch result {
                case .success:
                    once.run { cont.resume(returning: nil) }
                case .failure(let err):
                    once.run { cont.resume(returning: err) }
                }
            }
            database.add(op)
        }
        if let error {
            syncErrorMessage = error.localizedDescription
            return false
        }
        defaults.set(true, forKey: zoneReadyKey)
        return true
    }

    // MARK: - Pull

    private struct PullBatchResult {
        var changedRecords: [CKRecord] = []
        var deletedRecordIDs: [CKRecord.ID] = []
        var latestToken: CKServerChangeToken?
        var error: Error?
    }

    private func pullChanges() async -> Bool {
        let config = CKFetchRecordZoneChangesOperation.ZoneConfiguration()
        config.previousServerChangeToken = loadToken()

        let op = CKFetchRecordZoneChangesOperation(
            recordZoneIDs: [zoneID],
            configurationsByRecordZoneID: [zoneID: config]
        )
        op.fetchAllChanges = true

        let batch: PullBatchResult = await withCheckedContinuation { cont in
            let lock = NSLock()
            var collected = PullBatchResult()
            let once = Once()

            op.recordWasChangedBlock = { _, result in
                guard case .success(let record) = result else { return }
                lock.lock()
                collected.changedRecords.append(record)
                lock.unlock()
            }
            op.recordWithIDWasDeletedBlock = { recordID, _ in
                lock.lock()
                collected.deletedRecordIDs.append(recordID)
                lock.unlock()
            }
            op.recordZoneChangeTokensUpdatedBlock = { _, token, _ in
                guard let token else { return }
                lock.lock()
                collected.latestToken = token
                lock.unlock()
            }
            op.recordZoneFetchResultBlock = { _, result in
                lock.lock()
                switch result {
                case .success(let info):
                    collected.latestToken = info.serverChangeToken
                case .failure(let error):
                    collected.error = error
                }
                lock.unlock()
            }
            op.fetchRecordZoneChangesResultBlock = { result in
                lock.lock()
                if case .failure(let error) = result, collected.error == nil {
                    collected.error = error
                }
                let finalResult = collected
                lock.unlock()
                once.run { cont.resume(returning: finalResult) }
            }
            database.add(op)
        }

        if let error = batch.error {
            if let ckError = error as? CKError, ckError.code == .changeTokenExpired {
                defaults.removeObject(forKey: tokenKey)
            }
            syncErrorMessage = error.localizedDescription
            return false
        }

        for record in batch.changedRecords {
            applyIncoming(record)
        }
        for recordID in batch.deletedRecordIDs {
            applyRemoteDeletion(recordID)
        }
        if let token = batch.latestToken {
            saveToken(token)
        }
        if !batch.changedRecords.isEmpty || !batch.deletedRecordIDs.isEmpty {
            NotificationCenter.default.post(name: .vocabularyDidChange, object: nil)
            NotificationCenter.default.post(name: .sentenceDidChange, object: nil)
        }
        return true
    }

    private func applyIncoming(_ record: CKRecord) {
        guard let json = record["payload"] as? String,
              let data = json.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data),
              var payload = obj as? [String: Any] else { return }
        let table = Self.table(for: record.recordType)
        guard !table.isEmpty else { return }

        let deleted = (payload["isDeleted"] as? NSNumber)?.intValue ??
                      (payload["isDeleted"] as? Int ?? 0)
        if deleted == 1 {
            deleteLocal(table: table, id: payload["id"] as? String)
            return
        }
        mergeIntoLocal(table: table, payload: &payload)
    }

    private func applyRemoteDeletion(_ recordID: CKRecord.ID) {
        // Record name is the local row id; determine table from a quick lookup.
        for table in Self.tables {
            let rows = (try? DatabaseManager.shared.db?.query(
                "SELECT id FROM \(table) WHERE id = ? LIMIT 1", params: [recordID.recordName]
            )) ?? []
            if !rows.isEmpty {
                deleteLocal(table: table, id: recordID.recordName)
                return
            }
        }
    }

    // MARK: - Push

    private func pushChanges() async -> Bool {
        guard let db = DatabaseManager.shared.db else { return false }
        let maxBatchSize = 350

        for table in Self.tables {
            let lastPush = defaults.double(forKey: pushPrefix + table)
            let rows = (try? db.query(
                "SELECT * FROM \(table) WHERE updatedAt > ? ORDER BY updatedAt ASC",
                params: [lastPush]
            )) ?? []
            guard !rows.isEmpty else { continue }

            let pairs: [(record: CKRecord, updatedAt: Double)] = rows.compactMap { row in
                guard let record = buildRecord(table: table, row: row) else { return nil }
                return (record, doubleValue(row["updatedAt"]))
            }
            guard !pairs.isEmpty else { continue }

            var start = 0
            while start < pairs.count {
                let end = min(start + maxBatchSize, pairs.count)
                let slice = Array(pairs[start..<end])
                let batchRecords = slice.map(\.record)

                let batchError: Error? = await withCheckedContinuation { cont in
                    let op = CKModifyRecordsOperation(recordsToSave: batchRecords, recordIDsToDelete: nil)
                    op.savePolicy = .allKeys
                    let once = Once()
                    op.modifyRecordsResultBlock = { result in
                        switch result {
                        case .success:
                            once.run { cont.resume(returning: nil) }
                        case .failure(let error):
                            once.run { cont.resume(returning: error) }
                        }
                    }
                    database.add(op)
                }

                if let batchError {
                    syncErrorMessage = batchError.localizedDescription
                    return false
                }

                // 仅在本批真正写入 CloudKit 成功后推进水位线，失败绝不丢变更
                if let newest = slice.map(\.updatedAt).max() {
                    defaults.set(newest, forKey: pushPrefix + table)
                }
                start = end
            }
        }
        return true
    }

    private func buildRecord(table: String, row: [String: Any]) -> CKRecord? {
        guard let id = row["id"] as? String else { return nil }
        let record = CKRecord(
            recordType: Self.recordType(for: table),
            recordID: CKRecord.ID(recordName: id, zoneID: zoneID)
        )
        // Normalise values into JSON-safe primitives.
        var safe: [String: Any] = [:]
        for (key, value) in row {
            switch value {
            case is NSNull:
                safe[key] = NSNull()
            case let v as Data:
                safe[key] = v.base64EncodedString()
            case let v as Int64:
                safe[key] = NSNumber(value: v)
            default:
                safe[key] = value
            }
        }
        guard let jsonData = try? JSONSerialization.data(withJSONObject: safe, options: []),
              let json = String(data: jsonData, encoding: .utf8) else { return nil }
        record["payload"] = json as NSString
        record["entityUpdatedAt"] = NSNumber(value: doubleValue(row["updatedAt"]))
        let deleted = intValue(row["isDeleted"]) == 1 ? 1 : 0
        record["entityDeleted"] = NSNumber(value: deleted)
        return record
    }

    // MARK: - Merge (LWW + collection union)

    private func mergeIntoLocal(table: String, payload: inout [String: Any]) {
        guard let db = DatabaseManager.shared.db,
              let id = payload["id"] as? String else { return }
        let incomingUpdated = doubleValue(payload["updatedAt"])

        // 按表结构选择存在的列，避免非 vocabulary 表查询不存在的列导致 SQL 错误跳过 LWW
        let selectColumns = (table == "vocabulary") ? "updatedAt, categoryIds, reviewCount" : "updatedAt"
        let localRows = (try? db.query(
            "SELECT \(selectColumns) FROM \(table) WHERE id = ? LIMIT 1",
            params: [id]
        )) ?? []

        if let local = localRows.first {
            let localUpdated = doubleValue(local["updatedAt"])
            if incomingUpdated > localUpdated {
                upsert(table: table, payload: payload)
            } else if incomingUpdated == localUpdated && table == "vocabulary" {
                // Equal timestamps: merge collections instead of overwriting.
                if let remoteIds = payload["categoryIds"] as? String,
                   let localIds = local["categoryIds"] as? String {
                    payload["categoryIds"] = Self.unionIDs(localIds, remoteIds)
                }
                let localCount = intValue(local["reviewCount"])
                let remoteCount = intValue(payload["reviewCount"])
                payload["reviewCount"] = NSNumber(value: max(localCount, remoteCount))
                upsert(table: table, payload: payload)
            }
            // Older incoming payload: keep local (LWW).
        } else {
            upsert(table: table, payload: payload)
        }
    }

    private func upsert(table: String, payload: [String: Any]) {
        guard let db = DatabaseManager.shared.db else { return }
        let columns = allowedColumns[table] ?? []
        let present = columns.filter { payload[$0] != nil }
        guard !present.isEmpty else { return }
        let colList = present.map { "\"\($0)\"" }.joined(separator: ",")
        let placeholders = present.map { _ in "?" }.joined(separator: ",")
        let updateColumns = present.filter { $0 != "id" }
        let params: [Any] = present.map { key -> Any in
            if let null = payload[key] as? NSNull { return null }
            return payload[key] ?? NSNull()
        }
        // 使用 ON CONFLICT(id) DO UPDATE 而非 INSERT OR REPLACE，避免对 feeds 先删后插触发 ON DELETE SET NULL 清空 articles.feedId
        let sql: String
        if updateColumns.isEmpty {
            sql = "INSERT OR IGNORE INTO \(table) (\(colList)) VALUES (\(placeholders))"
        } else {
            let assignments = updateColumns.map { "\"\($0)\" = excluded.\"\($0)\"" }.joined(separator: ", ")
            sql = "INSERT INTO \(table) (\(colList)) VALUES (\(placeholders)) ON CONFLICT(id) DO UPDATE SET \(assignments)"
        }
        do {
            try db.execute(sql, params: params)
        } catch {
            print("❌ CloudSyncService.upsert \(table) failed: \(error)")
        }
    }

    private func deleteLocal(table: String, id: String?) {
        guard let id, let db = DatabaseManager.shared.db else { return }
        do {
            try db.execute("DELETE FROM \(table) WHERE id = ?", params: [id])
        } catch {
            print("❌ CloudSyncService.deleteLocal \(table) failed: \(error)")
        }
    }

    // MARK: - Token persistence

    private func loadToken() -> CKServerChangeToken? {
        guard let data = defaults.data(forKey: tokenKey) else { return nil }
        return try? NSKeyedUnarchiver.unarchivedObject(
            ofClass: CKServerChangeToken.self, from: data
        )
    }

    private func saveToken(_ token: CKServerChangeToken) {
        guard let data = try? NSKeyedArchiver.archivedData(
            withRootObject: token, requiringSecureCoding: true
        ) else { return }
        defaults.set(data, forKey: tokenKey)
    }

    // MARK: - Helpers

    private func doubleValue(_ value: Any?) -> Double {
        if let v = value as? Double { return v }
        if let v = value as? NSNumber { return v.doubleValue }
        if let v = value as? Int64 { return Double(v) }
        if let v = value as? Int { return Double(v) }
        return 0
    }

    private func intValue(_ value: Any?) -> Int {
        if let v = value as? Int { return v }
        if let v = value as? NSNumber { return v.intValue }
        if let v = value as? Int64 { return Int(v) }
        return 0
    }

    private static func unionIDs(_ a: String, _ b: String) -> String {
        func decodeList(_ raw: String) -> [String] {
            if let data = raw.data(using: .utf8),
               let arr = try? JSONDecoder().decode([String].self, from: data) {
                return arr
            }
            return raw.split(separator: ",")
                .map { $0.trimmingCharacters(in: CharacterSet(charactersIn: " []\"")) }
                .filter { !$0.isEmpty }
        }
        var set = Set(decodeList(a))
        set.formUnion(decodeList(b))
        let sorted = set.sorted()
        if let data = try? JSONEncoder().encode(sorted),
           let json = String(data: data, encoding: .utf8) {
            return json
        }
        return "[]"
    }

    private static func recordType(for table: String) -> String {
        switch table {
        case "feeds": return "CloudFeed"
        case "articles": return "CloudArticle"
        case "vocabulary": return "CloudVocabulary"
        case "categories": return "CloudCategory"
        case "saved_sentences": return "CloudSentence"
        default: return ""
        }
    }

    private static func table(for recordType: String) -> String {
        switch recordType {
        case "CloudFeed": return "feeds"
        case "CloudArticle": return "articles"
        case "CloudVocabulary": return "vocabulary"
        case "CloudCategory": return "categories"
        case "CloudSentence": return "saved_sentences"
        default: return ""
        }
    }
}
