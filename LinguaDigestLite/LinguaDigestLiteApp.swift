//
//  LinguaDigestLiteApp.swift
//  LinguaDigestLite
//
//  Created for LinguaDigestLite
//

import SwiftUI

@main
struct LinguaDigestLiteApp: App {
    init() {
        // P2-01: 冷启动不再弹窗请求权限，只检查现有授权状态并静默刷新
        setupNotifications()
    }
    
    var body: some Scene {
        WindowGroup {
            MainTabView()
        }
    }
    
    /// P2-01: 冷启动只读取授权状态；仅在已授权且用户开启了提醒时重建每日定时通知。
    /// 只有用户在设置页主动打开开关时才调用 requestAuthorization。
    /// FIX-02: 直接调用 setDailyReviewReminderWithCount，即使旧版本丢失 pending 请求也能自恢复。
    private func setupNotifications() {
        NotificationService.shared.checkAuthorizationStatus { status in
            guard status == .authorized,
                  UserSettings.shared.reminderSettings.dailyReviewEnabled else {
                return
            }
            let settings = UserSettings.shared.reminderSettings
            let reviewCount = DatabaseManager.shared.fetchTodayReviewVocabulary(for: nil).count
            NotificationService.shared.setDailyReviewReminderWithCount(
                hour: settings.reminderHour,
                minute: settings.reminderMinute,
                enabled: true,
                reviewCount: reviewCount
            ) { _ in }
        }
    }
}

/// 主标签视图
struct MainTabView: View {
    @StateObject private var articleViewModel = ArticleViewModel()
    @StateObject private var feedViewModel = FeedViewModel()
    @StateObject private var vocabularyViewModel = VocabularyViewModel()
    @StateObject private var sentenceViewModel = SentenceViewModel()
    @State private var selectedTab = 0
    /// P0-04: 升级为携带定位信息的导航目标（收藏句跳转原文）
    @State private var navigationTarget: ArticleNavigationTarget?
    /// P0-04: RSS 源页点击源后共享的文章筛选（跨 Tab）
    @State private var selectedFeedFilterId: UUID?
    /// P2-03: iPad / 大屏横屏用双栏，iPhone 保持原 sheet 阅读器
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    var body: some View {
        TabView(selection: $selectedTab) {
            // 文章列表：P2-03 大屏双栏 / 小屏单栏
            Group {
                if horizontalSizeClass == .regular {
                    IPadArticleSplitView(
                        articleViewModel: articleViewModel,
                        feedViewModel: feedViewModel,
                        navigationTarget: $navigationTarget,
                        selectedFeedFilterId: $selectedFeedFilterId
                    )
                } else {
                    ArticleListView(
                        viewModel: articleViewModel,
                        feedViewModel: feedViewModel,
                        selectedTab: $selectedTab,
                        navigationTarget: $navigationTarget,
                        selectedFeedFilterId: $selectedFeedFilterId
                    )
                }
            }
                .tabItem {
                    Label(L("tab.articles"), systemImage: "newspaper.fill")
                }
                .tag(0)

            // RSS源管理
            FeedListView(viewModel: feedViewModel, selectedTab: $selectedTab, selectedFeedFilterId: $selectedFeedFilterId)
                .tabItem {
                    Label(L("tab.feeds"), systemImage: "link.circle.fill")
                }
                .tag(1)

            // 生词本
            VocabularyListView(viewModel: vocabularyViewModel, sentenceViewModel: sentenceViewModel, selectedTab: $selectedTab, navigationTarget: $navigationTarget)
                .tabItem {
                    Label(L("tab.vocabulary"), systemImage: "book.fill")
                }
                .tag(2)

            // 设置
            SettingsView()
                .tabItem {
                    Label(L("tab.settings"), systemImage: "gearshape.fill")
                }
                .tag(3)
        }
        // P2-01: 点击复习提醒 → 切到生词本（Tab 2），刷新数据并自动进入复习
        // FIX-03: 显式切回主线程，避免 @State/@Published 在非主线程更新
        .onReceive(
            NotificationCenter.default.publisher(for: .didTapReviewReminder)
                .receive(on: DispatchQueue.main)
        ) { _ in
            selectedTab = 2
            vocabularyViewModel.reloadData()
            if !vocabularyViewModel.todayReviewWords.isEmpty {
                vocabularyViewModel.startReview()
            }
        }
        // P0-04: 收到原文导航目标 → 切到文章 Tab
        .onChange(of: navigationTarget) { target in
            guard target != nil else { return }
            selectedTab = 0
        }
        // P0-04: RSS 源页设置筛选 → 切到文章 Tab 并应用筛选
        .onChange(of: selectedFeedFilterId) { feedId in
            guard feedId != nil else { return }
            articleViewModel.selectFeed(feedId: feedId)
            selectedTab = 0
        }
        // P1-04: URL Scheme / Share Extension 接收 linguadigest://import?url=...
        .onOpenURL { url in
            handleIncomingURL(url)
        }
        // P2-01: 备份恢复完成后重新载入所有 ViewModel，避免展示旧句柄数据
        .onReceive(
            NotificationCenter.default.publisher(for: .didRestoreBackup)
                .receive(on: DispatchQueue.main)
        ) { _ in
            articleViewModel.loadArticles()
            feedViewModel.loadFeeds()
            vocabularyViewModel.reloadData()
            sentenceViewModel.reloadData()
        }
        // P2-03: 冷启动写入一次 Widget 快照，保证小组件首次即有数据
        .onAppear {
            WidgetSnapshotService.shared.refresh()
        }
    }

    /// P1-04: 解析 URL Scheme 导入链接，抓取网页文章并立即打开阅读器。
    /// 供 Share Extension / 浏览器「在 LinguaDigest 中打开」调用。
    private func handleIncomingURL(_ url: URL) {
        guard url.scheme?.lowercased() == "linguadigest" else { return }

        // P2-03: Widget「今日复习卡」Deep Link —— linguadigest://review
        if url.host?.lowercased() == "review" {
            Task { @MainActor in
                selectedTab = 2
                vocabularyViewModel.reloadData()
                if !vocabularyViewModel.todayReviewWords.isEmpty {
                    vocabularyViewModel.startReview()
                }
            }
            return
        }

        // P1-04: 网页文章导入 —— linguadigest://import?url=...
        guard url.host?.lowercased() == "import",
              let components = URLComponents(url: url, resolvingAgainstBaseURL: false),
              let target = components.queryItems?.first(where: { $0.name == "url" })?.value,
              !target.isEmpty else { return }
        Task { @MainActor in
            guard let article = await articleViewModel.importArticleFromURL(target) else { return }
            navigationTarget = ArticleNavigationTarget(articleId: article.id)
            selectedTab = 0
        }
    }
}
