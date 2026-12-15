//
//  SettingsView.swift
//  LinguaDigestLite
//
//  Created for LinguaDigestLite
//

import SwiftUI
import UniformTypeIdentifiers
import AVFoundation

/// 设置视图
struct SettingsView: View {
    @ObservedObject var userSettings = UserSettings.shared
    @ObservedObject var speechService = SpeechService.shared
    @ObservedObject var importService = DictionaryImportService.shared

    // 词典导入相关状态
    @State private var showingDictionaryImport: Bool = false
    @State private var showingImportFormatGuide: Bool = false
    @State private var showingImportResult: Bool = false
    @State private var importResult: DictionaryImportResult?
    @State private var selectedImportMode: DictionaryImportMode = .enhance
    @State private var showingExportSheet: Bool = false
    @State private var showingClearConfirmation: Bool = false
    // P2-01: 重置所有设置二次确认
    @State private var showingResetConfirmation: Bool = false
    @State private var showingNotificationDeniedAlert: Bool = false
    @State private var showingTestNotificationSentAlert: Bool = false
    // P1-03: AI 设置面板
    @State private var showingAISettings: Bool = false
    // P2-01: 数据备份与恢复
    @State private var showingBackupRestore: Bool = false

    var body: some View {
        NavigationStack {
            Form {
                // 阅读设置
                readingSettingsSection

                // 语音设置
                speechSettingsSection

                // 学习设置
                learningSettingsSection

                // ECDICT 完整词典
                ecdictDictionarySection

                // 词典导入设置
                dictionaryImportSection

                // P1-03: BYOK AI 深度精读助手
                aiSettingsSection

                // P2-01: 数据备份与恢复
                backupRestoreSection

                // P2-02: iCloud 增量同步
                CloudSyncSettingsView()

                // 关于
                aboutSection
            }
            .navigationTitle(L("nav.settings"))
            .sheet(isPresented: $showingAISettings) {
                AISettingsView()
            }
            .sheet(isPresented: $showingBackupRestore) {
                BackupRestoreSheet()
            }
            .sheet(isPresented: $showingDictionaryImport) {
                DictionaryImportSheet(
                    importMode: selectedImportMode,
                    onImportComplete: { result in
                        importResult = result
                        showingImportResult = true
                    }
                )
            }
            .sheet(isPresented: $showingImportFormatGuide) {
                DictionaryFormatGuideSheet()
            }
            .sheet(isPresented: $showingExportSheet) {
                DictionaryExportSheet()
            }
            .alert(L("alert.importResult"), isPresented: $showingImportResult) {
                Button(L("common.ok"), role: .cancel) {}
            } message: {
                Text(importResult?.summary ?? L("alert.importComplete"))
            }
            .alert(L("alert.confirmClear"), isPresented: $showingClearConfirmation) {
                Button(L("common.cancel"), role: .cancel) {}
                Button(L("common.clear"), role: .destructive) {
                    // P1-08: 走 importService 以同步刷新 customEntryCount
                    importService.clearCustomEntries()
                }
            } message: {
                Text(L("alert.clearCustomDictMsg"))
            }
            // P2-01: 重置所有设置二次确认，确认后同步取消已注册的每日提醒
            .alert(L("alert.confirmReset"), isPresented: $showingResetConfirmation) {
                Button(L("common.cancel"), role: .cancel) {}
                Button(L("action.resetAll"), role: .destructive) {
                    NotificationService.shared.cancelDailyReviewReminder()
                    userSettings.resetToDefaults()
                }
            } message: {
                Text(L("alert.confirmResetMsg"))
            }
            .alert(L("setting.dailyReminder"), isPresented: $showingNotificationDeniedAlert) {
                Button(L("common.cancel"), role: .cancel) {}
                Button(L("tab.settings")) {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
            } message: {
                Text(L("error.unknown"))
            }
            .alert(L("action.sendTestReminder"), isPresented: $showingTestNotificationSentAlert) {
                Button(L("common.ok"), role: .cancel) {}
            }
        }
    }

    /// 阅读设置部分
    private var readingSettingsSection: some View {
        Section(L("section.reading")) {
            // 字体大小
            VStack(alignment: .leading, spacing: 8) {
                Text(L("setting.fontSize"))

                HStack {
                    Text("A")
                        .font(.caption)

                    Slider(value: $userSettings.readingSettings.fontSize, in: 12...28, step: 1)

                    Text("A")
                        .font(.title2)
                }

                Text("\(Int(userSettings.readingSettings.fontSize)) pt")
                    .font(.caption)
                    .foregroundColor(.secondary)
            }

            // 行间距
            VStack(alignment: .leading, spacing: 8) {
                Text(L("setting.lineSpacing"))

                HStack {
                    ForEach([1.0, 1.25, 1.5, 1.75, 2.0], id: \.self) { spacing in
                        Button {
                            userSettings.readingSettings.lineHeight = spacing
                        } label: {
                            Text("\(spacing, specifier: "%.2f")")
                                .font(.subheadline)
                                .padding(8)
                                .background(
                                    userSettings.readingSettings.lineHeight == spacing
                                        ? Color.blue.opacity(0.2)
                                        : Color.clear
                                )
                                .cornerRadius(8)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }

            // 段落间距
            Stepper(String(format: L("setting.paragraphSpacing"), Int(userSettings.readingSettings.paragraphSpacing)), value: $userSettings.readingSettings.paragraphSpacing, in: 8...24)

            // 边距
            Stepper(String(format: L("setting.pageMargin"), Int(userSettings.readingSettings.marginSize)), value: $userSettings.readingSettings.marginSize, in: 8...32)

            // 字体选择
            NavigationLink {
                FontPickerView(selectedFont: $userSettings.readingSettings.fontName)
            } label: {
                HStack {
                    Text(L("setting.font"))
                    Spacer()
                    Text(fontDisplayName)
                        .foregroundColor(.secondary)
                }
            }

            // 主题选择
            NavigationLink {
                ThemePickerView(selectedTheme: $userSettings.readingSettings.theme)
            } label: {
                HStack {
                    Text(L("setting.readingTheme"))
                    Spacer()

                    Circle()
                        .fill(Color(hex: userSettings.readingSettings.theme.backgroundColor))
                        .frame(width: 24, height: 24)
                        .overlay(
                            Circle()
                                .stroke(Color.gray, lineWidth: 1)
                        )
                }
            }
        }
    }

    /// 语音设置部分
    private var speechSettingsSection: some View {
        Section(L("section.tts")) {
            NavigationLink {
                VoicePickerView()
            } label: {
                HStack {
                    Text(L("setting.voice"))
                    Spacer()
                    Text(selectedVoiceDisplayName)
                        .foregroundColor(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: 8) {
                Text(L("setting.speechRate"))

                HStack {
                    Image(systemName: "tortoise")
                        .foregroundColor(.gray)

                    Slider(value: $userSettings.readingSettings.speechRate, in: 0.3...0.8, step: 0.1)

                    Image(systemName: "hare")
                        .foregroundColor(.gray)
                }

                Text(speechRateDescription)
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
    }

    /// 学习设置部分
    private var learningSettingsSection: some View {
        Section(L("section.learning")) {
            // 自动高亮生词
            Toggle(L("setting.autoHighlight"), isOn: $userSettings.readingSettings.autoHighlightNewWords)

            // 显示音标
            Toggle(L("setting.showPhonetic"), isOn: $userSettings.readingSettings.showPhonetic)

            // 词汇等级
            NavigationLink {
                VocabularyLevelPickerView(selectedLevel: $userSettings.readingSettings.vocabularyLevel)
            } label: {
                HStack {
                    Text(L("setting.vocabLevel"))
                    Spacer()
                    Text(userSettings.readingSettings.vocabularyLevel.displayName)
                        .foregroundColor(.secondary)
                }
            }

            // 每日复习提醒
            Toggle(L("setting.dailyReminder"), isOn: Binding(
                get: { userSettings.reminderSettings.dailyReviewEnabled },
                set: { newValue in
                    if newValue {
                        // 开启提醒时请求权限
                        NotificationService.shared.requestAuthorization { granted, error in
                            if granted {
                                userSettings.reminderSettings.dailyReviewEnabled = true
                                // 设置通知
                                let reviewCount = DatabaseManager.shared.fetchTodayReviewVocabulary(for: nil).count
                                NotificationService.shared.setDailyReviewReminderWithCount(
                                    hour: userSettings.reminderSettings.reminderHour,
                                    minute: userSettings.reminderSettings.reminderMinute,
                                    enabled: true,
                                    reviewCount: reviewCount
                                ) { _ in }
                            } else {
                                showingNotificationDeniedAlert = true
                            }
                        }
                    } else {
                        userSettings.reminderSettings.dailyReviewEnabled = false
                        NotificationService.shared.cancelDailyReviewReminder()
                    }
                }
            ))

            if userSettings.reminderSettings.dailyReviewEnabled {
                // 提醒时间选择
                DatePicker(
                    L("setting.reminderTime"),
                    selection: Binding(
                        get: {
                            let calendar = Calendar.current
                            var components = DateComponents()
                            components.hour = userSettings.reminderSettings.reminderHour
                            components.minute = userSettings.reminderSettings.reminderMinute
                            return calendar.date(from: components) ?? Date()
                        },
                        set: { newDate in
                            let calendar = Calendar.current
                            let hour = calendar.component(.hour, from: newDate)
                            let minute = calendar.component(.minute, from: newDate)
                            userSettings.reminderSettings.reminderHour = hour
                            userSettings.reminderSettings.reminderMinute = minute
                            // 更新通知
                            let reviewCount = DatabaseManager.shared.fetchTodayReviewVocabulary(for: nil).count
                            NotificationService.shared.setDailyReviewReminderWithCount(
                                hour: hour,
                                minute: minute,
                                enabled: true,
                                reviewCount: reviewCount
                            ) { _ in }
                        }
                    ),
                    displayedComponents: [.hourAndMinute]
                )

                // 显示今日待复习数量
                HStack {
                    Text(L("setting.todayReview"))
                    Spacer()
                    let reviewCount = DatabaseManager.shared.fetchTodayReviewVocabulary(for: nil).count
                    Text(String(format: L("setting.reviewCountSuffix"), reviewCount))
                        .foregroundColor(reviewCount > 0 ? .orange : .secondary)
                }

                // 测试提醒按钮
                Button {
                    NotificationService.shared.sendTestNotification { success in
                        if success {
                            showingTestNotificationSentAlert = true
                        }
                    }
                } label: {
                    HStack {
                        Image(systemName: "bell.fill")
                        Text(L("action.sendTestReminder"))
                    }
                    .foregroundColor(.blue)
                }
            }
        }
    }

    /// ECDICT 完整词典部分
    private var ecdictDictionarySection: some View {
        Section(L("section.ecdict")) {
            // 状态显示
            HStack {
                Text(L("setting.dictStatus"))
                Spacer()
                if DictionaryDatabaseManager.shared.isECDICTAvailable {
                    Text(L("status.ready"))
                        .foregroundColor(.green)
                } else {
                    Text(L("status.notFound"))
                        .foregroundColor(.orange)
                }
            }

            // 词条数量
            if DictionaryDatabaseManager.shared.isECDICTAvailable {
                HStack {
                    Text(L("setting.entryCount"))
                    Spacer()
                    Text(String(format: L("setting.entryCountSuffix"), DictionaryDatabaseManager.shared.ecdictEntryCount))
                        .foregroundColor(.secondary)
                }
            }

            // 说明
            Text(L("setting.ecdictDesc"))
                .font(.caption)
                .foregroundColor(.secondary)
        }
    }

    /// 词典导入部分
    private var dictionaryImportSection: some View {
        Section(L("section.dictManagement")) {
            // 当前自定义词条数量
            HStack {
                Text(L("setting.customEntries"))
                Spacer()
                Text(String(format: L("setting.entryCountSuffix"), importService.customEntryCount))
                    .foregroundColor(.secondary)
            }

            // 导入模式选择
            Picker(L("setting.importMode"), selection: $selectedImportMode) {
                ForEach(DictionaryImportMode.allCases, id: \.self) { mode in
                    Text(mode.displayName).tag(mode)
                }
            }

            // 导入词典按钮
            Button {
                showingDictionaryImport = true
            } label: {
                HStack {
                    Image(systemName: "square.and.arrow.down")
                    Text(L("action.importDict"))
                }
            }

            // 导出词典按钮
            Button {
                showingExportSheet = true
            } label: {
                HStack {
                    Image(systemName: "square.and.arrow.up")
                    Text(L("action.exportCustomDict"))
                }
            }
            .disabled(importService.customEntryCount == 0)

            // 格式说明
            Button {
                showingImportFormatGuide = true
            } label: {
                HStack {
                    Image(systemName: "questionmark.circle")
                    Text(L("action.dictFormatInfo"))
                }
            }

            // 清除自定义词条
            Button {
                showingClearConfirmation = true
            } label: {
                HStack {
                    Image(systemName: "trash")
                    Text(L("action.clearCustomEntries"))
                }
                .foregroundColor(.red)
            }
            .disabled(importService.customEntryCount == 0)

            // 下载示例文件
            VStack(alignment: .leading, spacing: 12) {
                Text(L("section.downloadSample"))
                    .font(.headline)

                // P1-08: borderless 避免 Form 同一行多 Button 被误判为同一个可点击区域，
                // 点击 JSON 时同时触发 CSV/TXT。
                HStack(spacing: 16) {
                    Button {
                        downloadSampleFile(format: .json)
                    } label: {
                        Label("JSON", systemImage: "doc.text")
                    }
                    .buttonStyle(.borderless)

                    Button {
                        downloadSampleFile(format: .csv)
                    } label: {
                        Label("CSV", systemImage: "doc.text")
                    }
                    .buttonStyle(.borderless)

                    Button {
                        downloadSampleFile(format: .txt)
                    } label: {
                        Label("TXT", systemImage: "doc.text")
                    }
                    .buttonStyle(.borderless)
                }
            }
        }
    }

    /// 下载示例文件
    private func downloadSampleFile(format: DictionaryFileFormat) {
        if let fileURL = DictionaryImportService.shared.generateSampleDictionary(format: format) {
            // P1-08: 用最顶层控制器弹出，避免 Sheet 遮挡；iPad 自动配置 Popover
            UIApplication.shared.presentShareSheet([fileURL])
        }
    }

    /// P1-03: BYOK AI 设置入口
    private var aiSettingsSection: some View {
        Section {
            Button {
                showingAISettings = true
            } label: {
                HStack {
                    Image(systemName: "sparkles")
                        .foregroundColor(.purple)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(L("ai.title"))
                            .foregroundColor(.primary)
                        Text(L("ai.subtitle"))
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                    Spacer()
                    if AISettingsStore.shared.isConfigured {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundColor(.green)
                    } else {
                        Image(systemName: "chevron.right")
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }
            }
            .buttonStyle(.plain)
        } footer: {
            Text(L("ai.privacy.hint"))
                .font(.caption)
        }
    }

    /// P2-01: 数据备份与恢复入口
    private var backupRestoreSection: some View {
        Section {
            Button {
                showingBackupRestore = true
            } label: {
                HStack {
                    Image(systemName: "externaldrive.fill")
                        .foregroundColor(.blue)
                    Text(L("backup.title"))
                        .foregroundColor(.primary)
                    Spacer()
                    Image(systemName: "chevron.right")
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
            }
            .buttonStyle(.plain)
        } footer: {
            Text(L("backup.section.footer"))
                .font(.caption)
        }
    }

    /// 关于部分
    private var aboutSection: some View {
        Section(L("section.about")) {
            HStack {
                Text(L("setting.version"))
                Spacer()
                Text(appVersion)
                    .foregroundColor(.secondary)
            }

            HStack {
                Text(L("setting.appName"))
                Spacer()
                Text("LinguaDigestLite")
                    .foregroundColor(.secondary)
            }

            Link(destination: URL(string: "https://github.com/ruY9527/LinguaDigestLite")!) {
                HStack {
                    Text("GitHub")
                    Spacer()
                    Image(systemName: "arrow.up.right.square")
                        .foregroundColor(.secondary)
                }
            }

            Button {
                showingResetConfirmation = true
            } label: {
                Text(L("action.resetAll"))
                    .foregroundColor(.red)
            }
        }
    }

    /// P2-04: 从 Bundle 动态读取版本号
    private var appVersion: String {
        Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
    }

    /// 字体显示名称
    private var fontDisplayName: String {
        if let fontName = userSettings.readingSettings.fontName {
            return ReadingSettings.standardFonts.first { $0.value == fontName }?.key ?? L("custom.font")
        }
        return L("default.font")
    }

    /// 当前选择发音人的展示名称（动态跟随设置，不再写死“美式英语”）
    private var selectedVoiceDisplayName: String {
        if let identifier = userSettings.readingSettings.voiceIdentifier,
           let voice = AVSpeechSynthesisVoice(identifier: identifier) {
            return SpeechService.voiceDisplayName(voice)
        }
        return L("setting.americanEnglish")
    }

    /// 朗读速度描述
    private var speechRateDescription: String {
        let rate = userSettings.readingSettings.speechRate
        if rate < 0.4 {
            return L("speed.slow")
        } else if rate < 0.55 {
            return L("speed.medium")
        } else if rate < 0.7 {
            return L("speed.fast")
        } else {
            return L("speed.veryFast")
        }
    }
}
