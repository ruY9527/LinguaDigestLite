//
//  WidgetSnapshotService.swift
//  LinguaDigestLite
//
//  P2-03: 主 App 侧 Widget 数据桥接。
//  在生词/复习/收藏句变化时，把轻量快照写入 App Group 共享容器，
//  并通知 WidgetCenter 刷新时间线。真正的 Widget Extension 需在 Xcode(macOS)
//  新建 target 并勾选 App Group（见 plan/P2-03-Widget与iPad配置说明.md）。
//  本文件只依赖 Apple 原生框架（WidgetKit / Foundation）。
//

import Foundation
import WidgetKit

/// Widget 展示用的一条金句（收藏句）
struct WidgetQuote: Codable, Identifiable, Hashable {
    var id: String
    var text: String
    var translation: String?
    var articleTitle: String?
    /// 点击直达文章的 Deep Link 标识（文章 UUID 字符串）
    var articleId: String?
}

/// 写入 App Group 共享容器的轻量快照
struct WidgetSnapshot: Codable {
    var reviewCount: Int
    /// 随机最多 5 个今日待复习词
    var words: [String]
    /// 最新 3 条收藏金句
    var quotes: [WidgetQuote]
    var updatedAt: Date

    static let empty = WidgetSnapshot(reviewCount: 0, words: [], quotes: [], updatedAt: Date())
}

/// 负责生成并写入 Widget 快照；同步方法，开销小，可在主线程调用。
final class WidgetSnapshotService {
    static let shared = WidgetSnapshotService()

    /// 与 Widget Extension 必须一致；同时是 entitlements 里的 App Group 标识。
    static let appGroupIdentifier = "group.com.linguadigestlite.widget"
    private static let snapshotFileName = "widget-snapshot.json"

    private let fileManager = FileManager.default

    private static func makeEncoder() -> JSONEncoder {
        let e = JSONEncoder()
        e.dateEncodingStrategy = .secondsSince1970
        e.outputFormatting = [.sortedKeys]
        return e
    }

    private init() {}

    /// App Group 容器目录；未配置 App Group 时返回 nil（此时静默跳过，不影响主 App）。
    private var containerURL: URL? {
        fileManager.containerURL(forSecurityApplicationGroupIdentifier: Self.appGroupIdentifier)
    }

    private var snapshotURL: URL? {
        containerURL?.appendingPathComponent(Self.snapshotFileName)
    }

    /// 从数据库读取当前轻量数据并写入共享容器，然后刷新 Widget 时间线。
    /// 线程安全：只读取 DatabaseManager.shared.db（内部递归锁）+ 写文件。
    @discardableResult
    func refresh() -> Bool {
        guard let url = snapshotURL else { return false }

        let snapshot = buildSnapshot()
        do {
            let data = try Self.makeEncoder().encode(snapshot)
            try data.write(to: url, options: [.atomic])
        } catch {
            print("❌ WidgetSnapshotService.refresh write failed: \(error)")
            return false
        }

        WidgetCenter.shared.reloadAllTimelines()
        return true
    }

    /// 读取当前快照（供 Widget 侧或调试用；Widget Extension 自带解码逻辑）。
    func currentSnapshot() -> WidgetSnapshot? {
        guard let url = snapshotURL,
              let data = try? Data(contentsOf: url) else { return nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try? decoder.decode(WidgetSnapshot.self, from: data)
    }

    /// 从本地数据库聚合快照数据。今日待复习词随机取 5 个，收藏句取最新 3 条。
    private func buildSnapshot() -> WidgetSnapshot {
        let db = DatabaseManager.shared
        let reviewWords = db.fetchTodayReviewVocabulary(for: nil)
        let wordSample = Array(reviewWords.shuffled().prefix(5)).map { $0.word }

        let sentences = db.fetchAllSentences()
        let quotes = Array(sentences.prefix(3)).map { sentence in
            WidgetQuote(
                id: sentence.id.uuidString,
                text: sentence.sentence,
                translation: sentence.translation,
                articleTitle: sentence.articleTitle,
                articleId: sentence.articleId?.uuidString
            )
        }

        return WidgetSnapshot(
            reviewCount: reviewWords.count,
            words: wordSample,
            quotes: quotes,
            updatedAt: Date()
        )
    }
}
