//
//  BackupService.swift
//  LinguaDigestLite
//
//  P2-01: 本地全量数据备份与恢复
//

import Foundation

/// 备份文件载荷。数据库以 base64 内嵌，设置以 Codable 并存，
/// 单文件即可经「文件」App / AirDrop 传到另一台设备。
/// 明确不含 Keychain 中的 AI API Key（containsAPIKey 恒为 false）。
private struct BackupPayload: Codable {
    let version: Int
    let createdAt: String
    let databaseBase64: String
    let readingSettings: ReadingSettings
    let reminderSettings: ReminderSettings
    let containsAPIKey: Bool
}

enum BackupError: LocalizedError {
    case exportFailed(String)
    case invalidFormat
    case unsupportedVersion
    case integrityFailed
    case restoreFailed(String)

    var errorDescription: String? {
        switch self {
        case .exportFailed(let message): return String(format: L("backup.error.export"), message)
        case .invalidFormat: return L("backup.error.invalidFormat")
        case .unsupportedVersion: return L("backup.error.unsupportedVersion")
        case .integrityFailed: return L("backup.error.integrity")
        case .restoreFailed(let message): return String(format: L("backup.error.restore"), message)
        }
    }
}

extension Notification.Name {
    /// 恢复完成后广播，所有 ViewModel 重新载入数据库
    static let didRestoreBackup = Notification.Name("didRestoreBackup")
}

@MainActor
final class BackupService {
    static let shared = BackupService()

    private let dbManager = DatabaseManager.shared
    private let settings = UserSettings.shared
    private let payloadVersion = 1
    private init() {}

    // MARK: - Export

    /// 在递归锁内用 VACUUM INTO 生成一致性快照，打包设置后返回可分享的文件 URL。
    func exportBackup() -> Result<URL, BackupError> {
        let fm = FileManager.default
        let stamp = Self.stampFormatter.string(from: Date())
        let suffix = UUID().uuidString.prefix(8)
        let workDir = fm.temporaryDirectory.appendingPathComponent(
            "linguadigest-backup-\(stamp)-\(suffix)", isDirectory: true
        )
        do {
            try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
            guard let db = dbManager.db else {
                return .failure(.exportFailed(L("backup.error.dbUnavailable")))
            }
            let dbCopyPath = workDir.appendingPathComponent("linguadigest.sqlite").path
            defer { try? fm.removeItem(atPath: dbCopyPath) }
            try db.backup(to: dbCopyPath)
            guard let dbData = try? Data(contentsOf: URL(fileURLWithPath: dbCopyPath)) else {
                return .failure(.exportFailed(L("backup.error.readDb")))
            }
            let payload = BackupPayload(
                version: payloadVersion,
                createdAt: stamp,
                databaseBase64: dbData.base64EncodedString(),
                readingSettings: settings.readingSettings,
                reminderSettings: settings.reminderSettings,
                containsAPIKey: false
            )
            let json = try JSONEncoder().encode(payload)
            let outURL = workDir.appendingPathComponent("LinguaDigest-backup-\(stamp).json")
            try json.write(to: outURL, options: .atomic)
            return .success(outURL)
        } catch {
            return .failure(.exportFailed(error.localizedDescription))
        }
    }

    // MARK: - Restore

    /// 校验快照完整性与表结构后原子替换当前库，并恢复设置、广播刷新。
    /// 返回 nil 表示成功，否则返回可供 UI 展示的错误。
    func restoreBackup(from url: URL) -> BackupError? {
        let didAccess = url.startAccessingSecurityScopedResource()
        defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            let payload = try JSONDecoder().decode(BackupPayload.self, from: data)
            guard payload.version == payloadVersion else { return .unsupportedVersion }
            guard let dbData = Data(base64Encoded: payload.databaseBase64) else {
                return .invalidFormat
            }
            let fm = FileManager.default
            let workDir = fm.temporaryDirectory.appendingPathComponent(
                "linguadigest-restore-\(UUID().uuidString)", isDirectory: true
            )
            defer { try? fm.removeItem(at: workDir) }
            try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
            let snapshotPath = workDir.appendingPathComponent("restored.sqlite").path
            try dbData.write(to: URL(fileURLWithPath: snapshotPath), options: .atomic)
            guard SQLiteHelper.isRestorableSnapshot(at: snapshotPath) else {
                return .integrityFailed
            }
            try dbManager.replaceDatabase(with: snapshotPath)
            settings.readingSettings = payload.readingSettings
            settings.reminderSettings = payload.reminderSettings
            CloudSyncService.shared.resetSyncState()
            WidgetSnapshotService.shared.refresh()
            NotificationCenter.default.post(name: .didRestoreBackup, object: nil)
            return nil
        } catch {
            return .restoreFailed(error.localizedDescription)
        }
    }

    /// 异步导出备份：把 VACUUM INTO、Base64 与 JSON 编码移到后台线程，避免大库阻塞主线程。
    func exportBackupAsync() async -> Result<URL, BackupError> {
        guard let db = dbManager.db else {
            return .failure(.exportFailed(L("backup.error.dbUnavailable")))
        }
        let reading = settings.readingSettings
        let reminder = settings.reminderSettings
        let version = payloadVersion
        let stamp = Self.stampFormatter.string(from: Date())
        let suffix = UUID().uuidString.prefix(8)

        return await Task.detached(priority: .userInitiated) {
            let fm = FileManager.default
            let workDir = fm.temporaryDirectory.appendingPathComponent(
                "linguadigest-backup-\(stamp)-\(suffix)", isDirectory: true
            )
            do {
                try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
                let dbCopyPath = workDir.appendingPathComponent("linguadigest.sqlite").path
                defer { try? fm.removeItem(atPath: dbCopyPath) }
                try db.backup(to: dbCopyPath)
                guard let dbData = try? Data(contentsOf: URL(fileURLWithPath: dbCopyPath)) else {
                    return .failure(.exportFailed(L("backup.error.readDb")))
                }
                let payload = BackupPayload(
                    version: version,
                    createdAt: stamp,
                    databaseBase64: dbData.base64EncodedString(),
                    readingSettings: reading,
                    reminderSettings: reminder,
                    containsAPIKey: false
                )
                let json = try JSONEncoder().encode(payload)
                let outURL = workDir.appendingPathComponent("LinguaDigest-backup-\(stamp).json")
                try json.write(to: outURL, options: .atomic)
                return .success(outURL)
            } catch {
                return .failure(.exportFailed(error.localizedDescription))
            }
        }.value
    }

    /// 异步恢复备份：在后台解码并校验快照完整性，仅在最后切回 @MainActor 原子替换数据库句柄并刷新 UI。
    func restoreBackupAsync(from url: URL) async -> BackupError? {
        let version = payloadVersion
        let prepared: Result<(payload: BackupPayload, workDir: URL, snapshotPath: String), BackupError> =
            await Task.detached(priority: .userInitiated) {
                let didAccess = url.startAccessingSecurityScopedResource()
                defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
                do {
                    let data = try Data(contentsOf: url)
                    let payload = try JSONDecoder().decode(BackupPayload.self, from: data)
                    guard payload.version == version else { return .failure(.unsupportedVersion) }
                    guard let dbData = Data(base64Encoded: payload.databaseBase64) else {
                        return .failure(.invalidFormat)
                    }
                    let fm = FileManager.default
                    let workDir = fm.temporaryDirectory.appendingPathComponent(
                        "linguadigest-restore-\(UUID().uuidString)", isDirectory: true
                    )
                    try fm.createDirectory(at: workDir, withIntermediateDirectories: true)
                    let snapshotPath = workDir.appendingPathComponent("restored.sqlite").path
                    try dbData.write(to: URL(fileURLWithPath: snapshotPath), options: .atomic)
                    guard SQLiteHelper.isRestorableSnapshot(at: snapshotPath) else {
                        try? fm.removeItem(at: workDir)
                        return .failure(.integrityFailed)
                    }
                    return .success((payload, workDir, snapshotPath))
                } catch {
                    return .failure(.restoreFailed(error.localizedDescription))
                }
            }.value

        switch prepared {
        case .failure(let err):
            return err
        case .success(let item):
            defer { try? FileManager.default.removeItem(at: item.workDir) }
            do {
                try dbManager.replaceDatabase(with: item.snapshotPath)
                settings.readingSettings = item.payload.readingSettings
                settings.reminderSettings = item.payload.reminderSettings
                CloudSyncService.shared.resetSyncState()
                WidgetSnapshotService.shared.refresh()
                NotificationCenter.default.post(name: .didRestoreBackup, object: nil)
                return nil
            } catch {
                return .restoreFailed(error.localizedDescription)
            }
        }
    }

    // MARK: - Private

    private static let stampFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter
    }()
}
