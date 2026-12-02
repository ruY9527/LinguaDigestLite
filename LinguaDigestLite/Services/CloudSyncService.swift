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
        await ensureZone()
        let ok = syncErrorMessage == nil
        if ok { await sync() }
        return ok
    }

    /// Pulls remote changes since the stored token, then pushes local changes.
    func sync() async {
        guard isEnabled else { return }
        guard !isSyncing else { return }
        isSyncing = true
        syncErrorMessage = nil
        defer { isSyncing = false }

        await ensureZone()
        await pullChanges()
        await pushChanges()

        lastSyncDate = Date()
        defaults.set(lastSyncDate, forKey: lastSyncKey)
    }

    // MARK: - Zone provisioning

    private func ensureZone() async {
        if defaults.bool(forKey: zoneReadyKey) { return }
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            let op = CKModifyRecordZonesOperation(
                recordZonesToSave: [CKRecordZone(zoneID: zoneID)],
                recordZoneIDsToDelete: nil
            )
            let once = Once()
            op.modifyRecordZonesResultBlock = { [weak self] result in
                guard let self else { once.run { cont.resume() }; return }
                if case .failure(let error) = result {
                    Task { @MainActor in self.syncErrorMessage = error.localizedDescription }
                } else {
                    Task { @MainActor in self.defaults.set(true, forKey: self.zoneReadyKey) }
                }
                once.run { cont.resume() }
            }
            database.add(op)
        }
    }

    // MARK: - Pull

    private func pullChanges() async {
        let config = CKFetchRecordZoneChangesOperation.ZoneConfiguration()
        config.previousServerChangeToken = loadToken()

        let op = CKFetchRecordZoneChangesOperation(
            recordZoneIDs: [zoneID],
            configurationsByRecordZoneID: [zoneID: config]
        )
        op.fetchAllChanges = true

        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            let once = Once()
            op.recordWasChangedBlock = { [weak self] _, result in
                guard let self else { return }
                guard case .success(let record) = result else { return }
                Task { @MainActor in self.applyIncoming(record) }
            }
            op.recordWithIDWasDeletedBlock = { [weak self] recordID, _ in
                guard let self else { return }
                Task { @MainActor in self.applyRemoteDeletion(recordID) }
            }
            op.recordZoneChangeTokensUpdatedBlock = { [weak self] _, token, _ in
                guard let self, let token else { return }
                Task { @MainActor in self.saveToken(token) }
            }
            op.recordZoneFetchResultBlock = { [weak self] _, result in
                guard let self else { once.run { cont.resume() }; return }
                if case .failure(let error) = result {
                    Task { @MainActor in self.syncErrorMessage = error.localizedDescription }
                }
                once.run { cont.resume() }
            }
            database.add(op)
        }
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

    private func pushChanges() async {
        guard let db = DatabaseManager.shared.db else { return }
        for table in Self.tables {
            let lastPush = defaults.double(forKey: pushPrefix + table)
            let rows = (try? db.query(
                "SELECT * FROM \(table) WHERE updatedAt > ?", params: [lastPush]
            )) ?? []
            guard !rows.isEmpty else { continue }

            let records = rows.compactMap { buildRecord(table: table, row: $0) }
            guard !records.isEmpty else { continue }

            await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
                let op = CKModifyRecordsOperation(recordsToSave: records, recordIDsToDelete: nil)
                op.savePolicy = .allKeys
                let once = Once()
                op.modifyRecordsResultBlock = { [weak self] result in
                    guard let self else { once.run { cont.resume() }; return }
                    if case .failure(let error) = result {
                        Task { @MainActor in self.syncErrorMessage = error.localizedDescription }
                    }
                    once.run { cont.resume() }
                }
                database.add(op)
            }

            if let newest = rows.compactMap({ $0["updatedAt"] as? Double }).max() {
                defaults.set(newest, forKey: pushPrefix + table)
            }
        }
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

        let localRows = (try? db.query(
            "SELECT updatedAt, categoryIds, reviewCount FROM \(table) WHERE id = ? LIMIT 1",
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
        let params: [Any] = present.map { key -> Any in
            if let null = payload[key] as? NSNull { return null }
            return payload[key] ?? NSNull()
        }
        let sql = "INSERT OR REPLACE INTO \(table) (\(colList)) VALUES (\(placeholders))"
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
        var set = Set(a.split(separator: ",").map(String.init))
        set.formUnion(b.split(separator: ",").map(String.init))
        return set.sorted().joined(separator: ",")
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
