//
//  ReaderView.swift
//  LinguaDigestLite
//
//  Created for LinguaDigestLite
//

import SwiftUI
import UIKit
#if canImport(Translation)
import Translation
#endif

/// 阅读器视图
struct ReaderView: View {
    let article: Article
    /// P0-04: 收藏句跳转原文的定位目标（可选；普通打开文章时为 nil）
    let navigationTarget: ArticleNavigationTarget?
    /// 是否嵌入在 iPad NavigationSplitView 详情栏（隐藏左侧关闭按钮）
    var embeddedInSplitView: Bool = false

    @StateObject private var viewModel: ReaderViewModel
    @StateObject private var textTranslationViewModel = TextTranslationViewModel()
    @ObservedObject private var userSettings = UserSettings.shared
    @Environment(\.dismiss) private var dismiss

    // P0-02: 阅读进度追踪与断点续读
    @State private var showingQuickSettings = false
    @State private var scrollOffset: CGFloat = 0
    @State private var contentHeight: CGFloat = 0
    @State private var viewportHeight: CGFloat = 0
    @State private var lastSavedProgress: Double = 0
    @State private var progressSaveTask: Task<Void, Never>?
    @State private var hasRestoredPosition = false
    @State private var showingRestoreHint = false
    @State private var restoredProgress: Int = 0
    @State private var scrollToTopRequest: Int = 0
    /// P0-03/P0-04: 朗读跟随或收藏句跳转的比例滚动请求（使用 ScrollViewProxy 真实驱动滚动）
    @State private var scrollFractionRequestID: Int = 0
    @State private var requestedScrollFraction: CGFloat = 0
    /// P0-03: 朗读倍速（0.75/1.0/1.25/1.5）
    @State private var speechRateMultiplier: Double = 1.0
    /// P0-04: 原文定位高亮文本（2.5 秒后渐隐）
    @State private var targetHighlightText: String? = nil
    @State private var highlightFadeTask: Task<Void, Never>?
    /// P1-02: 阅读会话起始时间（用于统计有效阅读时长）
    @State private var readingSessionStart: Date? = nil
    /// P1-03: AI 分析面板
    @State private var aiAnalysisKind: AIAnalysisKind? = nil
    @State private var showingAISettings = false
    /// P3-02: AI 全文导读（本地缓存）
    @State private var showingArticleSummary = false
    /// P2-04: 跟读练习句子
    @State private var shadowingSentence: String? = nil

    /// P1-03: 是否配置了 AI Key
    private var aiConfigured: Bool { AISettingsStore.shared.isConfigured }

    /// 是否为外部网页链接（local:// 本地导入文章不展示浏览器/复制链接项）
    private var hasExternalLink: Bool {
        !article.link.hasPrefix("local://") && URL(string: article.link)?.scheme?.lowercased().hasPrefix("http") == true
    }

    init(article: Article, navigationTarget: ArticleNavigationTarget? = nil, embeddedInSplitView: Bool = false) {
        self.article = article
        self.navigationTarget = navigationTarget
        self.embeddedInSplitView = embeddedInSplitView
        self._viewModel = StateObject(wrappedValue: ReaderViewModel(article: article))
    }

    var body: some View {
        NavigationStack {
            ZStack {
                // 主题背景色
                themeBackgroundColor

                // 主内容区域
                mainContent

                // 朗读控制栏
                if viewModel.isSpeaking {
                    speakingControlBar
                }

                // 单词悬浮卡片
                if viewModel.showingWordDefinition {
                    wordFloatingCard
                }

                // P0-02: 断点续读提示（顶部）
                if showingRestoreHint {
                    VStack {
                        HStack(spacing: 12) {
                            Image(systemName: "bookmark.fill")
                                .foregroundColor(.accentColor)
                            Text(String(format: L("reader.restorePosition"), restoredProgress))
                                .font(.subheadline)
                            Spacer()
                            Button {
                                withAnimation {
                                    scrollToTopRequest += 1
                                    showingRestoreHint = false
                                }
                            } label: {
                                Text(L("reader.backToTop"))
                                    .font(.subheadline)
                                    .foregroundColor(.accentColor)
                            }
                            .buttonStyle(.borderless)
                            Button {
                                withAnimation { showingRestoreHint = false }
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .foregroundColor(.secondary)
                            }
                            .buttonStyle(.borderless)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 10)
                        .background(Color(hex: theme.cardBackgroundColor).opacity(0.96))
                        .cornerRadius(12)
                        .shadow(radius: 4)
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        Spacer()
                    }
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(10)
                }
            }
            .navigationTitle("")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if !embeddedInSplitView {
                    ToolbarItem(placement: .navigationBarLeading) {
                        Button(L("common.close")) {
                            viewModel.markAsRead()
                            dismiss()
                        }
                    }
                }

                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    // 收藏按钮
                    Button {
                        viewModel.toggleFavorite()
                    } label: {
                        Image(systemName: viewModel.isFavorite ? "star.fill" : "star")
                            .foregroundColor(viewModel.isFavorite ? .yellow : .gray)
                    }

                    // 朗读按钮
                    Button {
                        if viewModel.isSpeaking {
                            viewModel.stopSpeaking()
                        } else {
                            viewModel.speakArticle()
                        }
                    } label: {
                        Image(systemName: viewModel.isSpeaking ? "stop.fill" : "speaker.wave.3")
                    }

                    // P3-02: 段落级双语对照切换
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            viewModel.isBilingualMode.toggle()
                        }
                    } label: {
                        Image(systemName: viewModel.isBilingualMode ? "character.book.closed.fill" : "character.book.closed")
                            .foregroundColor(viewModel.isBilingualMode ? .accentColor : .primary)
                    }
                    .accessibilityLabel(L("reader.bilingualMode"))

                    // P0-02: Aa 快捷设置
                    Button {
                        showingQuickSettings = true
                    } label: {
                        Image(systemName: "textformat.size")
                            .accessibilityLabel(L("reader.quickSettings"))
                    }

                    // 更多选项
                    Menu {
                        // P3-02: AI 全文导读与核心词提取（SQLite 缓存）
                        Button {
                            showingArticleSummary = true
                        } label: {
                            Label(L("summary.menuEntry"), systemImage: "doc.text.magnifyingglass")
                        }

                        // P1-03: AI 全文摘要入口（流式）
                        Button {
                            if aiConfigured {
                                aiAnalysisKind = .summary(title: article.title, content: viewModel.content)
                            } else {
                                showingAISettings = true
                            }
                        } label: {
                            Label(L("ai.menu.summary"), systemImage: "sparkles")
                        }

                        Button {
                            shareArticle()
                        } label: {
                            Label(L("action.share"), systemImage: "square.and.arrow.up")
                        }

                        if hasExternalLink {
                            Button {
                                openInBrowser()
                            } label: {
                                Label(L("action.openInBrowser"), systemImage: "safari")
                            }

                            Button {
                                copyLink()
                            } label: {
                                Label(L("action.copyLink"), systemImage: "link")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
            }
            .onAppear {
                viewModel.markAsRead()
                // P1-02: 记录阅读会话起点
                readingSessionStart = Date()
            }
            .onDisappear {
                viewModel.stopSpeaking()
                viewModel.cancelBackgroundTasks()
                // P0-02: 离开时强制保存最终进度
                progressSaveTask?.cancel()
                saveCurrentProgress()
                // P0-04: 取消目标句渐隐任务
                highlightFadeTask?.cancel()
                // P1-02: 落库有效阅读会话
                recordReadingSessionIfNeeded()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
                // P1-02: 切后台时结束当前会话，避免虚增时长
                recordReadingSessionIfNeeded()
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                // P1-02: 回到前台时恢复阅读计时
                if readingSessionStart == nil {
                    readingSessionStart = Date()
                }
            }
            .sheet(isPresented: $showingArticleSummary) {
                ArticleSummarySheet(article: article, content: viewModel.content)
            }
            .sheet(isPresented: $viewModel.showingSystemDictionarySheet, onDismiss: {
                viewModel.closeWordDefinition()
            }) {
                if let word = viewModel.selectedWord {
                    SystemDictionarySheetView(viewModel: viewModel, word: word)
                }
            }
            .systemTranslationPresentation(
                isPresented: $textTranslationViewModel.showingNativeTranslation,
                text: textTranslationViewModel.selectedText ?? ""
            )
            .onChange(of: textTranslationViewModel.showingNativeTranslation) { isPresented in
                if !isPresented, textTranslationViewModel.selectedText != nil {
                    textTranslationViewModel.close()
                }
            }
            .sheet(isPresented: $textTranslationViewModel.showingFallbackSheet, onDismiss: {
                textTranslationViewModel.close()
            }) {
                SentenceTranslationSheet(viewModel: textTranslationViewModel)
            }
            .sheet(isPresented: $viewModel.showingSentenceSaveSheet) {
                SentenceSaveSheet(viewModel: viewModel)
            }
            // P0-02: Aa 快捷设置半屏面板
            .sheet(isPresented: $showingQuickSettings) {
                ReaderQuickSettingsSheet()
            }
            // P1-03: AI 分析结果
            .sheet(item: $aiAnalysisKind) { kind in
                AIAnalysisSheet(kind: kind)
            }
            // P1-03: AI 设置引导
            .sheet(isPresented: $showingAISettings) {
                AISettingsView()
            }
            // P2-04: 跟读练习
            .sheet(isPresented: Binding(
                get: { shadowingSentence != nil },
                set: { if !$0 { shadowingSentence = nil } }
            )) {
                SentenceShadowingSheet(sentence: shadowingSentence ?? "")
            }
        }
    }

    /// 主内容区域
    private var mainContent: some View {
        Group {
            if viewModel.isLoadingContent {
                VStack(spacing: 16) {
                    ProgressView(L("status.loadingContent"))

                    if let summary = article.summary, !summary.isEmpty {
                        Text(FeedService.cleanHTMLContent(summary))
                            .lineLimit(6)
                            .font(.body)
                            .foregroundColor(.secondary)
                            .padding()
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if viewModel.content.isEmpty {
                // 如果没有内容，显示摘要
                VStack(spacing: 16) {
                    if let summary = article.summary, !summary.isEmpty {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 16) {
                                articleTitleView
                                articleHeader
                                Text(FeedService.cleanHTMLContent(summary))
                                    .font(.body)
                                    .foregroundColor(Color(hex: theme.textColor))
                                    .multilineTextAlignment(.leading)
                                Spacer(minLength: 100)
                            }
                            .padding()
                        }
                    } else {
                        VStack(spacing: 16) {
                            Image(systemName: "doc.text")
                                .font(.system(size: 50))
                                .foregroundColor(.gray)
                            Text(L("error.loadFailed"))
                                .font(.headline)
                                .foregroundColor(.secondary)
                            Button(L("action.openInBrowser")) {
                                openInBrowser()
                            }
                            .buttonStyle(.borderedProminent)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                    }
                }
            } else {
                ScrollView {
                    ScrollViewReader { proxy in
                        // P0-02: 读取滚动偏移（顶部探针，滚动后 minY 变负）
                        GeometryReader { probe in
                            Color.clear.preference(
                                key: ScrollOffsetPreferenceKey.self,
                                value: probe.frame(in: .named("readerScroll")).minY
                            )
                        }
                        .frame(width: 0, height: 0)

                        VStack(alignment: .leading, spacing: 22) {
                            readingHeroCard
                            if let summary = viewModel.displaySummary {
                                summaryCard(summary)
                            }
                            if viewModel.isBilingualMode {
                                bilingualBodyCard
                                    .id("articleBodyCard")
                            } else {
                                articleBodyCard
                                    .id("articleBodyCard")
                            }
                        }
                        .frame(maxWidth: 760)
                        .padding(.horizontal, userSettings.readingSettings.marginSize)
                        .padding(.top, 18)
                        .padding(.bottom, viewModel.isSpeaking ? 120 : 40)
                        .id("contentRoot")
                        .background(
                            GeometryReader { contentProbe in
                                Color.clear.preference(
                                    key: ContentHeightPreferenceKey.self,
                                    value: contentProbe.size.height
                                )
                            }
                        )
                        // P0-02/P0-04: 内容分支挂载即已完成加载，立即恢复阅读位置或高亮跳转目标
                        .onAppear {
                            if navigationTarget?.highlightText != nil {
                                applyNavigationTargetIfNeeded()
                            } else {
                                restorePositionIfNeeded(proxy: proxy)
                            }
                        }
                        // P0-02: 回到顶部请求
                        .onChange(of: scrollToTopRequest) { _ in
                            withAnimation {
                                proxy.scrollTo("contentRoot", anchor: .top)
                            }
                        }
                        // P0-03/P0-04: 朗读跟随 / 收藏句跳转，使用 ScrollViewProxy 真正驱动滚动
                        .onChange(of: scrollFractionRequestID) { _ in
                            let clamped = min(0.95, max(0.0, requestedScrollFraction))
                            withAnimation(.easeInOut(duration: 0.28)) {
                                proxy.scrollTo("articleBodyCard", anchor: UnitPoint(x: 0.5, y: clamped))
                            }
                        }
                    }
                }
                .coordinateSpace(name: "readerScroll")
                .overlay(
                    GeometryReader { viewportProbe in
                        Color.clear.preference(
                            key: ViewportHeightPreferenceKey.self,
                            value: viewportProbe.size.height
                        )
                    }
                )
                .onPreferenceChange(ScrollOffsetPreferenceKey.self) { offset in
                    handleScrollOffsetChange(offset)
                }
                .onPreferenceChange(ContentHeightPreferenceKey.self) { contentHeight = $0 }
                .onPreferenceChange(ViewportHeightPreferenceKey.self) { viewportHeight = $0 }
            }
        }
    }

    private var readingHeroCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            articleHeader
            articleTitleView

            HStack(spacing: 10) {
                ReaderMetaPill(icon: "clock", text: String(format: L("meta.readTime"), viewModel.estimatedReadingMinutes))
                ReaderMetaPill(icon: "text.justify", text: String(format: L("vocab.countSuffix"), viewModel.wordCount))
                // P0-01：分析完成后展示生词率 / 难度胶囊
                if let stats = viewModel.difficultyStats {
                    ReaderMetaPill(
                        icon: "chart.bar",
                        text: String(format: L("difficulty.summary"), stats.levelLabel, Int((stats.difficultyRate * 100).rounded()))
                    )
                }
                if let author = viewModel.article.author, !author.isEmpty {
                    ReaderMetaPill(icon: "person", text: author)
                }
            }

            Text(L("help.doubleTap"))
                .font(.caption)
                .foregroundColor(Color(hex: theme.secondaryTextColor))
        }
        .padding(20)
        .background(
            LinearGradient(
                colors: [
                    Color(hex: theme.cardBackgroundColor),
                    Color(hex: theme.backgroundColor)
                ],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
        .overlay(
            RoundedRectangle(cornerRadius: 24)
                .stroke(Color(hex: theme.borderColor), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .shadow(color: Color.black.opacity(0.05), radius: 16, x: 0, y: 8)
    }

    private func summaryCard(_ summary: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(L("card.summary"))
                .font(.caption.weight(.semibold))
                .foregroundColor(Color(hex: theme.secondaryTextColor))
            Text(summary)
                .font(.body)
                .foregroundColor(Color(hex: theme.textColor))
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(18)
        .background(Color(hex: theme.cardBackgroundColor))
        .overlay(
            RoundedRectangle(cornerRadius: 18)
                .stroke(Color(hex: theme.borderColor), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 18))
    }

    private var articleBodyCard: some View {
        ArticleReaderTextView(
            content: viewModel.content,
            fontSize: userSettings.readingSettings.fontSize,
            lineHeight: userSettings.readingSettings.lineHeight,
            paragraphSpacing: userSettings.readingSettings.paragraphSpacing,
            fontName: userSettings.readingSettings.fontName,
            textColor: UIColor(hex: theme.textColor),
            backgroundColor: UIColor.clear,
            highlights: viewModel.highlights,
            autoHighlightEnabled: userSettings.readingSettings.autoHighlightNewWords,
            speakingSentenceRange: viewModel.isSpeaking ? viewModel.currentSentenceRange : nil,
            targetHighlightRange: targetHighlightRange,
            onTargetHighlightFraction: { fraction in
                handleTargetHighlightFraction(fraction)
            },
            onWordDoubleTap: { word, position, characterIndex in
                handleWordDoubleTap(word, position: position, characterIndex: characterIndex)
            },
            onCloseWordDefinition: {
                viewModel.closeWordDefinition()
            },
            clearSelectionRequestID: textTranslationViewModel.clearSelectionRequestID + viewModel.clearSelectionRequestID,
            onTranslateSelection: { text, range in
                textTranslationViewModel.requestTranslation(for: text, range: range)
            },
            onSaveSentence: { text, range, paragraphIndex in
                viewModel.saveSentence(text, paragraphIndex: paragraphIndex, range: range)
            },
            onSpeakFromSentence: { range in
                // 先确保分句列表已建立，再按 UTF-16 偏移定位到对应句子起播
                viewModel.speakFromCharacterOffset(range.location)
            },
            onAnalyzeSentence: { text, _ in
                if aiConfigured {
                    aiAnalysisKind = .grammar(sentence: text, context: nil)
                } else {
                    showingAISettings = true
                }
            },
            onShadowSentence: { text in
                shadowingSentence = text
            },
            onSpeakingSentenceFraction: { fraction in
                handleSpeakingScroll(fraction: fraction)
            }
        )
        .padding(20)
        .background(Color(hex: theme.cardBackgroundColor))
        .overlay(
            RoundedRectangle(cornerRadius: 24)
                .stroke(Color(hex: theme.borderColor), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .shadow(color: Color.black.opacity(0.04), radius: 14, x: 0, y: 8)
    }

    /// P3-02: 段落级双语对照视图（已缓存段落秒开，支持单段点译与一键翻译全文）
    private var bilingualBodyCard: some View {
        let total = viewModel.paragraphs.count
        let translatedCount = viewModel.paragraphTranslations.count

        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 10) {
                Label(
                    String(format: L("bilingual.progressFormat"), translatedCount, total),
                    systemImage: "character.book.closed.fill"
                )
                .font(.caption.weight(.semibold))
                .foregroundColor(Color(hex: theme.secondaryTextColor))

                Spacer()

                if translatedCount < total {
                    Button {
                        if aiConfigured {
                            Task { await viewModel.translateAllRemainingParagraphs() }
                        } else {
                            showingAISettings = true
                        }
                    } label: {
                        HStack(spacing: 4) {
                            if viewModel.isTranslatingAllParagraphs {
                                ProgressView()
                                    .scaleEffect(0.75)
                            } else {
                                Image(systemName: "sparkles")
                            }
                            Text(L("bilingual.translateAll"))
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundColor(.accentColor)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(Color.accentColor.opacity(0.12))
                        .cornerRadius(8)
                    }
                    .disabled(viewModel.isTranslatingAllParagraphs)
                }
            }

            if let error = viewModel.bilingualErrorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundColor(.orange)
                    Text(error)
                        .font(.caption)
                        .foregroundColor(.orange)
                }
            }

            Divider()

            ForEach(Array(viewModel.paragraphs.enumerated()), id: \.offset) { idx, paragraph in
                VStack(alignment: .leading, spacing: 8) {
                    Text(paragraph)
                        .font(.system(size: userSettings.readingSettings.fontSize))
                        .foregroundColor(Color(hex: theme.textColor))
                        .lineSpacing(max(4, userSettings.readingSettings.fontSize * (userSettings.readingSettings.lineHeight - 1.0)))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    if let translation = viewModel.paragraphTranslations[idx] {
                        Text(translation)
                            .font(.system(size: max(13, userSettings.readingSettings.fontSize - 1.5)))
                            .foregroundColor(Color(hex: theme.secondaryTextColor))
                            .lineSpacing(4)
                            .padding(10)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(Color(hex: theme.backgroundColor).opacity(0.7))
                            .cornerRadius(10)
                    } else {
                        HStack {
                            Button {
                                if aiConfigured {
                                    Task { await viewModel.translateParagraph(at: idx) }
                                } else {
                                    showingAISettings = true
                                }
                            } label: {
                                HStack(spacing: 4) {
                                    if viewModel.translatingParagraphIndices.contains(idx) {
                                        ProgressView()
                                            .scaleEffect(0.7)
                                    } else {
                                        Image(systemName: "translate")
                                    }
                                    Text(L("bilingual.translateParagraph"))
                                }
                                .font(.caption)
                                .foregroundColor(.accentColor)
                            }
                            .buttonStyle(.plain)
                            .disabled(viewModel.translatingParagraphIndices.contains(idx))
                            Spacer()
                        }
                    }

                    if idx < total - 1 {
                        Divider()
                            .opacity(0.5)
                    }
                }
            }
        }
        .padding(20)
        .background(Color(hex: theme.cardBackgroundColor))
        .overlay(
            RoundedRectangle(cornerRadius: 24)
                .stroke(Color(hex: theme.borderColor), lineWidth: 1)
        )
        .clipShape(RoundedRectangle(cornerRadius: 24))
        .shadow(color: Color.black.opacity(0.04), radius: 14, x: 0, y: 8)
    }

    /// 文章标题视图
    private var articleTitleView: some View {
        Text(viewModel.article.title)
            .font(.title2)
            .fontWeight(.bold)
            .foregroundColor(Color(hex: theme.textColor))
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
    }

    /// 文章头部
    private var articleHeader: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(viewModel.sourceName.uppercased())
                        .font(.caption.weight(.semibold))
                        .foregroundColor(Color(hex: theme.textColor))
                    Text(viewModel.publishedDate)
                        .font(.subheadline)
                        .foregroundColor(Color(hex: theme.secondaryTextColor))
                }

                Spacer()

                if viewModel.article.isFavorite {
                    Image(systemName: "star.fill")
                        .foregroundColor(.yellow)
                }
            }
        }
    }

    /// 当前阅读主题（跟随设置实时刷新）
    private var theme: ReadingTheme {
        userSettings.readingSettings.theme
    }

    /// 是否显示音标
    private var showPhonetic: Bool {
        userSettings.readingSettings.showPhonetic
    }

    /// 主题背景色
    private var themeBackgroundColor: some View {
        Color(hex: theme.backgroundColor)
            .ignoresSafeArea()
    }

    /// 朗读控制栏（P0-03: 逐句高亮 + 上一句/播放暂停/下一句/单句复读/倍速/停止）
    private var speakingControlBar: some View {
        VStack {
            Spacer()

            VStack(spacing: 10) {
                // 第 X / Y 句 + 进度
                HStack {
                    Text(L("status.speaking"))
                        .font(.caption.weight(.semibold))
                    Spacer()
                    if viewModel.totalSentences > 0 {
                        Text(String(format: L("reader.sentenceProgress"),
                                     viewModel.currentSentenceIndex + 1,
                                     viewModel.totalSentences))
                            .font(.caption)
                            .monospacedDigit()
                    }
                }
                ProgressView(value: viewModel.speakingProgress)
                    .progressViewStyle(.linear)

                // 控制按钮行
                HStack(spacing: 18) {
                    Button { viewModel.stopSpeaking() } label: {
                        Image(systemName: "stop.fill").font(.title3)
                    }
                    Button { viewModel.speakPreviousSentence() } label: {
                        Image(systemName: "backward.fill").font(.title3)
                    }
                    Button { viewModel.togglePauseSpeaking() } label: {
                        Image(systemName: viewModel.isPaused ? "play.fill" : "pause.fill")
                            .font(.title)
                    }
                    Button { viewModel.speakNextSentence() } label: {
                        Image(systemName: "forward.fill").font(.title3)
                    }
                    // 单句复读
                    Button { viewModel.toggleRepeatCurrentSentence() } label: {
                        Image(systemName: "repeat")
                            .font(.title3)
                            .foregroundColor(viewModel.isRepeatCurrentSentence ? .accentColor : .primary)
                    }
                    .accessibilityLabel(L("reader.repeatSentence"))
                }

                // 倍速切换
                HStack(spacing: 8) {
                    Text(L("speech.speed"))
                        .font(.caption)
                    Picker("", selection: $speechRateMultiplier) {
                        ForEach([0.75, 1.0, 1.25, 1.5], id: \.self) { rate in
                            Text(String(format: "%.2gx", rate)).tag(rate)
                        }
                    }
                    .pickerStyle(.segmented)
                    .onChange(of: speechRateMultiplier) { newValue in
                        viewModel.setSpeechRateMultiplier(newValue)
                    }
                }
            }
            .padding()
            .background(.ultraThinMaterial)
            .cornerRadius(16)
            .padding()
        }
    }

    /// 单词悬浮卡片
    private var wordFloatingCard: some View {
        GeometryReader { geometry in
            VStack {
                Spacer()

                VStack(alignment: .leading, spacing: 0) {
                    if let word = viewModel.selectedWord {
                        VStack(alignment: .leading, spacing: 12) {
                            // 单词标题和操作按钮
                            wordHeader(word)

                            Divider()

                            // 释义内容（限高可滚动，防止多义词在小屏溢出裁切）
                            ScrollView {
                                wordDefinitions(word)
                            }
                            .frame(maxHeight: min(geometry.size.height * 0.42, 320))

                            Divider()

                            // 分类选择和添加按钮
                            categorySelectionAndAdd(word)
                        }
                        .padding(16)
                        .background(
                            RoundedRectangle(cornerRadius: 16)
                                .fill(Color(UIColor.secondarySystemBackground))
                                .shadow(color: Color.black.opacity(0.25), radius: 12, x: 0, y: 6)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 16)
                                .stroke(Color.blue.opacity(0.5), lineWidth: 1)
                        )
                    }
                }
                .frame(maxWidth: min(max(geometry.size.width * 0.85, 280), 400))
                .padding(.horizontal, 20)
                .padding(.bottom, 30)
            }
        }
        .transition(.opacity.combined(with: .move(edge: .bottom)))
        .zIndex(100)
        .background(
            Color.black.opacity(0.2)
                .ignoresSafeArea()
                .onTapGesture {
                    viewModel.closeWordDefinition()
                }
        )
    }

    /// 单词头部
    private func wordHeader(_ word: String) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 4) {
                Text(word)
                    .font(.title2)
                    .fontWeight(.bold)

                // P1-04: 音标（受 showPhonetic 控制）
                if showPhonetic, let phonetic = viewModel.selectedWordPhonetic, !phonetic.isEmpty {
                    Text(phonetic)
                        .font(.subheadline)
                        .foregroundColor(Color(hex: theme.secondaryTextColor))
                }

                if let pos = viewModel.selectedWordPartOfSpeech {
                    Text(DictionaryService.displayNameForPartOfSpeech(pos))
                        .font(.caption)
                        .foregroundColor(.blue)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 4)
                        .background(Color.blue.opacity(0.15))
                        .cornerRadius(6)
                }
            }

            Spacer()

            // P1-03: AI 语境精讲
            Button {
                if aiConfigured {
                    aiAnalysisKind = .word(
                        word: word,
                        sentence: viewModel.selectedWordContext ?? ""
                    )
                } else {
                    showingAISettings = true
                }
            } label: {
                Image(systemName: "sparkles")
                    .font(.title2)
                    .foregroundColor(.purple)
            }

            Button {
                viewModel.speakWord(word)
            } label: {
                Image(systemName: "speaker.wave.3.fill")
                    .font(.title2)
                    .foregroundColor(.blue)
            }

            Button {
                viewModel.closeWordDefinition()
            } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.title2)
                    .foregroundColor(.gray)
            }
        }
    }

    /// 释义内容
    private func wordDefinitions(_ word: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            if let analysis = viewModel.wordAnalysis {
                HStack(spacing: 12) {
                    Label(DictionaryService.displayNameForPartOfSpeech(analysis.partOfSpeech), systemImage: "tag")
                        .font(.subheadline)
                        .foregroundColor(Color(hex: DictionaryService.colorForPartOfSpeech(analysis.partOfSpeech)))

                    if let lemma = analysis.lemma, lemma.lowercased() != word.lowercased() {
                        Label(String(format: L("lemma.label"), lemma), systemImage: "arrow.turn.down.left")
                            .font(.subheadline)
                            .foregroundColor(.secondary)
                    }

                    Spacer()
                }
            }

            // 按词性分组显示释义
            if !viewModel.selectedWordGroupedDefinitions.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(Array(viewModel.selectedWordGroupedDefinitions.enumerated()), id: \.offset) { groupIndex, group in
                        VStack(alignment: .leading, spacing: 6) {
                            if groupIndex > 0 {
                                Divider()
                            }
                            // 词性标签
                            Text(DictionaryService.displayNameForPartOfSpeech(group.pos))
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Color(hex: DictionaryService.colorForPartOfSpeech(group.pos)).opacity(0.15))
                                .foregroundColor(Color(hex: DictionaryService.colorForPartOfSpeech(group.pos)))
                                .cornerRadius(4)

                            // 该词性下的所有释义
                            ForEach(Array(group.definitions.enumerated()), id: \.offset) { index, definition in
                                HStack(alignment: .top, spacing: 6) {
                                    Text("\(index + 1).")
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(.blue)
                                        .frame(minWidth: 20, alignment: .trailing)
                                    Text(definition)
                                        .font(.subheadline)
                                        .foregroundColor(.primary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            } else if !viewModel.selectedWordDefinitions.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text(L("section.definitions"))
                        .font(.caption)
                        .foregroundColor(.secondary)

                    ForEach(Array(viewModel.selectedWordDefinitions.enumerated()), id: \.offset) { index, definition in
                        HStack(alignment: .top, spacing: 6) {
                            Text("\(index + 1).")
                                .font(.caption.weight(.semibold))
                                .foregroundColor(.blue)
                                .frame(minWidth: 20, alignment: .trailing)
                            Text(definition)
                                .font(.subheadline)
                                .foregroundColor(.primary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .frame(maxWidth: .infinity)
            } else if let definition = viewModel.selectedWordDefinition {
                let items = DictionaryService.shared.splitDefinitions(definition)
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("section.definitions"))
                        .font(.caption)
                        .foregroundColor(.secondary)

                    if items.count > 1 {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                                HStack(alignment: .top, spacing: 6) {
                                    Text("\(index + 1).")
                                        .font(.caption.weight(.semibold))
                                        .foregroundColor(.blue)
                                        .frame(minWidth: 20, alignment: .trailing)
                                    Text(item)
                                        .font(.subheadline)
                                        .foregroundColor(.primary)
                                        .frame(maxWidth: .infinity, alignment: .leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                            }
                        }
                    } else {
                        Text(definition)
                            .font(.subheadline)
                            .foregroundColor(.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
                .frame(maxWidth: .infinity)
            } else {
                // P1-04: 无离线释义时的空态提示（提示语只在 UI 显示，不写入释义数据）
                Text(L("hint.noOfflineDefinition"))
                    .font(.subheadline)
                    .foregroundColor(Color(hex: theme.secondaryTextColor))
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            if let context = viewModel.selectedWordContext {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("section.context"))
                        .font(.caption)
                        .foregroundColor(.secondary)

                    Text(context)
                        .font(.subheadline)
                        .italic()
                        .foregroundColor(.primary)
                        .padding(8)
                        .background(Color.gray.opacity(0.1))
                        .cornerRadius(6)
                }
            }

            // P1-04: 系统词典提示改为可点击按钮，点击查看系统词典详细释义
            if UIReferenceLibraryViewController.dictionaryHasDefinition(forTerm: word) {
                Button {
                    viewModel.showingSystemDictionarySheet = true
                } label: {
                    HStack {
                        Image(systemName: "book.fill")
                            .font(.caption)
                        Text(L("hint.systemDict"))
                            .font(.caption)
                    }
                    .foregroundColor(.blue)
                }
                .buttonStyle(.plain)
            }
        }
    }

    /// 分类选择和添加按钮
    private func categorySelectionAndAdd(_ word: String) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            // 英文释义
            if let englishDef = viewModel.selectedWordEnglishDefinition, !englishDef.isEmpty {
                let normalizedDef = englishDef.replacingOccurrences(of: "\\n", with: "\n")
                VStack(alignment: .leading, spacing: 4) {
                    // P2-03: 展示英文释义，标题不应误用"中文释义"
                    Text(L("section.englishDefLabel"))
                        .font(.caption)
                        .foregroundColor(.secondary)

                    ScrollView(.vertical, showsIndicators: true) {
                        Text(normalizedDef)
                            .font(.subheadline)
                            .foregroundColor(.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .frame(maxHeight: 120)
                }
            }

            Text(L("section.addToCategory"))
                .font(.caption)
                .foregroundColor(.secondary)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(viewModel.selectableCategoriesForWord, id: \.id) { category in
                        Button {
                            viewModel.toggleCategorySelection(for: category)
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: category.icon)
                                    .font(.caption2)
                                Text(category.name)
                                    .font(.caption)
                                if viewModel.isCategorySelectedForWord(category) {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.caption)
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(
                                viewModel.isCategorySelectedForWord(category)
                                    ? Color(hex: category.color)
                                    : Color(hex: category.color).opacity(0.2)
                            )
                            .foregroundColor(
                                viewModel.isCategorySelectedForWord(category)
                                    ? .white
                                    : Color(hex: category.color)
                            )
                            .cornerRadius(8)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            Button {
                viewModel.addToVocabulary(
                    word: word,
                    context: viewModel.selectedWordContext,
                    categoryIds: Array(viewModel.selectedCategoryIdsForWord)
                )
                viewModel.closeWordDefinition()
            } label: {
                HStack {
                    Image(systemName: "plus.circle.fill")
                    Text(L("action.addToVocab"))
                }
                .font(.headline)
                .foregroundColor(.white)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(Color.blue)
                .cornerRadius(12)
            }
        }
    }

    /// 处理单词双击（携带点击处 UTF-16 偏移，供精准提取上下文）
    private func handleWordDoubleTap(_ word: String, position: CGPoint, characterIndex: Int) {
        viewModel.lookupWord(word, near: characterIndex)
    }

    /// P0-03: 当前朗读句在正文中的相对位置 → 通过 ScrollViewProxy 驱动自动滚动（不修改 scrollOffset）
    private func handleSpeakingScroll(fraction: CGFloat) {
        guard viewModel.isSpeaking else { return }
        requestedScrollFraction = fraction
        scrollFractionRequestID &+= 1
    }

    // MARK: - P0-02 阅读进度追踪与断点续读

    /// P0-04: 收藏句跳转原文的临时高亮范围（复用缓存的 composedContent）
    private var targetHighlightRange: NSRange? {
        guard let text = targetHighlightText, !text.isEmpty else { return nil }
        let composed = viewModel.composedContent
        guard !composed.isEmpty,
              let swiftRange = composed.range(of: text, options: [.caseInsensitive]) else { return nil }
        return NSRange(swiftRange, in: composed)
    }

    /// P0-04: 收到目标句在正文中的相对位置 → 通过 ScrollViewProxy 精确定位滚动
    private func handleTargetHighlightFraction(_ fraction: CGFloat) {
        guard targetHighlightText != nil else { return }
        requestedScrollFraction = fraction
        scrollFractionRequestID &+= 1
    }

    /// P0-04: 应用收藏句定位并启动 2.5 秒后渐隐
    private func applyNavigationTargetIfNeeded() {
        guard let target = navigationTarget, let text = target.highlightText, !text.isEmpty else { return }
        targetHighlightText = text
        highlightFadeTask?.cancel()
        highlightFadeTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 2_500_000_000)
            if !Task.isCancelled {
                withAnimation(.easeOut(duration: 0.4)) {
                    targetHighlightText = nil
                }
            }
        }
    }

    /// 处理滚动偏移：计算进度并防抖保存（≥2% 变化或停 500ms）
    private func handleScrollOffsetChange(_ offset: CGFloat) {
        scrollOffset = offset
        let scrollable = max(contentHeight - viewportHeight, 1)
        let rawProgress = Double(-offset / scrollable)
        let progress = min(1.0, max(0.0, rawProgress))

        // 变化小于 2% 时仅重置防抖计时器，不立即写库
        if abs(progress - lastSavedProgress) >= 0.02 {
            scheduleProgressSave(progress)
        } else {
            progressSaveTask?.cancel()
            progressSaveTask = Task { @MainActor in
                try? await Task.sleep(nanoseconds: 500_000_000)
                if !Task.isCancelled {
                    saveCurrentProgress()
                }
            }
        }
    }

    /// 防抖保存阅读进度
    private func scheduleProgressSave(_ progress: Double) {
        progressSaveTask?.cancel()
        progressSaveTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 300_000_000)
            if !Task.isCancelled {
                saveCurrentProgress()
            }
        }
    }

    /// 立即保存当前进度到数据库（主线程）
    private func saveCurrentProgress() {
        let scrollable = max(contentHeight - viewportHeight, 1)
        let rawProgress = Double(-scrollOffset / scrollable)
        let progress = min(1.0, max(0.0, rawProgress))
        lastSavedProgress = progress
        viewModel.updateReadingProgress(progress)
    }

    /// P1-02: 结束并落库阅读会话（幂等，切后台与 onDisappear 均调用）
    private func recordReadingSessionIfNeeded() {
        guard let start = readingSessionStart else { return }
        readingSessionStart = nil
        let words = viewModel.content.split(whereSeparator: { $0.isWhitespace || $0.isNewline }).count
        StudyStatsStorage.shared.recordReadingSession(
            articleId: article.id,
            startedAt: start,
            wordsRead: words
        )
    }

    /// 内容加载完成后恢复上次阅读位置（仅一次，进度在 5%~98% 之间）
    private func restorePositionIfNeeded(proxy: ScrollViewProxy) {
        guard !hasRestoredPosition else { return }
        hasRestoredPosition = true

        let savedProgress = viewModel.article.readingProgress
        guard savedProgress > 0.05, savedProgress < 0.98 else { return }

        restoredProgress = Int((savedProgress * 100).rounded())
        lastSavedProgress = savedProgress

        // 等待正文布局完成后，按保存的百分比锚点滚动到上次阅读位置。
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 150_000_000)
            let anchorY = min(0.95, max(0.0, CGFloat(savedProgress)))
            withAnimation {
                proxy.scrollTo("articleBodyCard", anchor: UnitPoint(x: 0.5, y: anchorY))
            }
            showingRestoreHint = true
        }
    }

    /// 分享文章
    private func shareArticle() {
        // P0-08: 非法链接或 local:// 内部链接回退为分享纯文本标题与正文节选。
        var items: [Any] = [article.title]
        if hasExternalLink, let url = URL(string: article.link) {
            items.insert(url, at: 0)
        }
        // P1-08: 用最顶层控制器弹出，避免被当前 Sheet 遮挡导致静默失败；iPad 自动配置 Popover
        UIApplication.shared.presentShareSheet(items)
    }

    /// 在浏览器中打开
    private func openInBrowser() {
        if let url = URL(string: article.link) {
            UIApplication.shared.open(url)
        }
    }

    /// 复制链接
    private func copyLink() {
        UIPasteboard.general.string = article.link
    }
}

// MARK: - View Extensions

private extension View {
    @ViewBuilder
    func systemTranslationPresentation(isPresented: Binding<Bool>, text: String) -> some View {
#if canImport(Translation)
        if #available(iOS 17.4, *) {
            self.translationPresentation(
                isPresented: isPresented,
                text: text,
                attachmentAnchor: .rect(.bounds),
                arrowEdge: .bottom
            )
        } else {
            self
        }
#else
        self
#endif
    }
}

// MARK: - P0-02 阅读进度 PreferenceKey

/// 滚动偏移（以 readerScroll 坐标空间的 minY 为准，向上滚动为负值）
private struct ScrollOffsetPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}

/// 正文内容总高度
private struct ContentHeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = max(value, nextValue())
    }
}

/// 可视区域高度
private struct ViewportHeightPreferenceKey: PreferenceKey {
    static var defaultValue: CGFloat = 0
    static func reduce(value: inout CGFloat, nextValue: () -> CGFloat) {
        value = nextValue()
    }
}
