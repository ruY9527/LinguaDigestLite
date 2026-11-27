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
    @State private var navigateToArticleId: UUID?

    var body: some View {
        TabView(selection: $selectedTab) {
            // 文章列表
            ArticleListView(viewModel: articleViewModel, feedViewModel: feedViewModel, selectedTab: $selectedTab, navigateToArticleId: $navigateToArticleId)
                .tabItem {
                    Label(L("tab.articles"), systemImage: "newspaper.fill")
                }
                .tag(0)

            // RSS源管理
            FeedListView(viewModel: feedViewModel)
                .tabItem {
                    Label(L("tab.feeds"), systemImage: "link.circle.fill")
                }
                .tag(1)

            // 生词本
            VocabularyListView(viewModel: vocabularyViewModel, sentenceViewModel: sentenceViewModel, selectedTab: $selectedTab, navigateToArticleId: $navigateToArticleId)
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
        .onChange(of: navigateToArticleId) { articleId in
            guard articleId != nil else { return }
            selectedTab = 0
        }
    }
}
