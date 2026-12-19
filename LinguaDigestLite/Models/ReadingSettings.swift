//
//  ReadingSettings.swift
//  LinguaDigestLite
//
//  Created for LinguaDigestLite
//

import Foundation

/// 阅读设置
struct ReadingSettings: Codable {
    var fontSize: CGFloat
    var lineHeight: CGFloat
    var paragraphSpacing: CGFloat
    var marginSize: CGFloat
    var theme: ReadingTheme
    var fontName: String?
    var autoHighlightNewWords: Bool
    var vocabularyLevel: VocabularyLevel
    var showPhonetic: Bool
    var speechRate: Float // 朗读速度 0.3-0.8
    /// 选中的系统发音人 identifier；Codable 合成解码用 decodeIfPresent，旧存档缺失时为 nil
    var voiceIdentifier: String?

    init() {
        self.fontSize = 17
        self.lineHeight = 1.5
        self.paragraphSpacing = 12
        self.marginSize = 16
        self.theme = .light
        self.autoHighlightNewWords = true
        self.vocabularyLevel = .intermediate
        self.showPhonetic = true
        self.speechRate = 0.5
        self.voiceIdentifier = nil
    }

    static let standardFonts = [
        "System": nil,
        "Georgia": "Georgia",
        "Charter": "Charter",
        "Avenir Next": "AvenirNext-Regular",
        "Palatino": "Palatino",
        "Times New Roman": "TimesNewRomanPSMT"
    ]

    private enum CodingKeys: String, CodingKey {
        case fontSize, lineHeight, paragraphSpacing, marginSize, theme, fontName
        case autoHighlightNewWords, vocabularyLevel, showPhonetic, speechRate, voiceIdentifier
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        fontSize = try container.decode(CGFloat.self, forKey: .fontSize)
        lineHeight = try container.decode(CGFloat.self, forKey: .lineHeight)
        paragraphSpacing = try container.decode(CGFloat.self, forKey: .paragraphSpacing)
        marginSize = try container.decode(CGFloat.self, forKey: .marginSize)
        theme = try container.decode(ReadingTheme.self, forKey: .theme)
        fontName = try container.decodeIfPresent(String.self, forKey: .fontName)
        autoHighlightNewWords = try container.decode(Bool.self, forKey: .autoHighlightNewWords)
        vocabularyLevel = try container.decode(VocabularyLevel.self, forKey: .vocabularyLevel)
        showPhonetic = try container.decode(Bool.self, forKey: .showPhonetic)
        speechRate = try container.decode(Float.self, forKey: .speechRate)
        // 旧存档没有该 key，decodeIfPresent 返回 nil，向后兼容
        voiceIdentifier = try container.decodeIfPresent(String.self, forKey: .voiceIdentifier)
    }
}

    /// 每日复习提醒设置
struct ReminderSettings: Codable {
    /// 是否启用每日复习提醒
    var dailyReviewEnabled: Bool
    
    /// 提醒时间（小时，0-23）
    var reminderHour: Int
    
    /// 提醒时间（分钟，0-59）
    var reminderMinute: Int
    
    /// 提醒标题
    var reminderTitle: String
    
    init() {
        self.dailyReviewEnabled = false
        self.reminderHour = 9      // 默认早上9点
        self.reminderMinute = 0
        self.reminderTitle = L("setting.dailyReminder")
    }
    
    /// 提醒时间字符串
    var reminderTimeString: String {
        String(format: "%02d:%02d", reminderHour, reminderMinute)
    }
    
    /// 设置提醒时间
    func setTime(hour: Int, minute: Int) -> ReminderSettings {
        var newSettings = self
        newSettings.reminderHour = max(0, min(23, hour))
        newSettings.reminderMinute = max(0, min(59, minute))
        return newSettings
    }
}

/// P3-03: 每日学习目标设置
struct DailyGoalSettings: Codable, Equatable {
    var targetArticles: Int = 2
    var targetReviewWords: Int = 20
    var targetListeningMinutes: Int = 10

    init(
        targetArticles: Int = 2,
        targetReviewWords: Int = 20,
        targetListeningMinutes: Int = 10
    ) {
        self.targetArticles = max(1, min(20, targetArticles))
        self.targetReviewWords = max(5, min(200, targetReviewWords))
        self.targetListeningMinutes = max(5, min(120, targetListeningMinutes))
    }
}

/// 阅读主题
enum ReadingTheme: String, Codable, CaseIterable {
    case light = "light"
    case dark = "dark"
    case sepia = "sepia"
    case green = "green"
    
    var displayName: String {
        switch self {
        case .light: return L("theme.light")
        case .dark: return L("theme.dark")
        case .sepia: return L("theme.sepia")
        case .green: return L("theme.green")
        }
    }
    
    var backgroundColor: String {
        switch self {
        case .light: return "#F6F7F9"
        case .dark: return "#121214"
        case .sepia: return "#EFE6D5"
        case .green: return "#DFEFE1"
        }
    }
    
    var textColor: String {
        switch self {
        case .light: return "#1C1C1E"
        case .dark: return "#F2F2F7"
        case .sepia: return "#4A3728"
        case .green: return "#1F4E24"
        }
    }

    /// 卡片背景色（与页面背景分层），避免暗色主题白字白底
    var cardBackgroundColor: String {
        switch self {
        case .light: return "#FFFFFF"
        case .dark: return "#1C1C1E"
        case .sepia: return "#F7F0E2"
        case .green: return "#EAF6EC"
        }
    }

    /// 次级文字色（元信息、摘要标题等）
    var secondaryTextColor: String {
        switch self {
        case .light: return "#6E6E73"
        case .dark: return "#AEAEB2"
        case .sepia: return "#7D6552"
        case .green: return "#4B7550"
        }
    }

    /// 卡片描边色
    var borderColor: String {
        switch self {
        case .light: return "#E5E5EA"
        case .dark: return "#3A3A3C"
        case .sepia: return "#D9C9AC"
        case .green: return "#C4DEC8"
        }
    }
}

/// 词汇等级
enum VocabularyLevel: String, Codable, CaseIterable {
    case beginner = "beginner"
    case elementary = "elementary"
    case intermediate = "intermediate"
    case advanced = "advanced"
    case expert = "expert"
    
    var displayName: String {
        switch self {
        case .beginner: return L("level.beginnerFull")
        case .elementary: return L("level.elementaryFull")
        case .intermediate: return L("level.intermediateFull")
        case .advanced: return L("level.advancedFull")
        case .expert: return L("level.expertFull")
        }
    }
    
    /// 返回已知词汇表名称
    var knownWordsSetName: String {
        switch self {
        case .beginner: return "oxford_1000"
        case .elementary: return "oxford_2000"
        case .intermediate: return "oxford_3000"
        case .advanced: return "oxford_5000"
        case .expert: return "all_words"
        }
    }
}

/// 用户设置管理
class UserSettings: ObservableObject {
    static let shared = UserSettings()

    private let defaults = UserDefaults.standard
    private let readingSettingsKey = "readingSettings"
    private let reminderSettingsKey = "reminderSettings"
    /// P1-01: 上次使用的复习模式（仅存 rawValue，模式选择器进入时读取）
    private let lastReviewModeKey = "lastReviewMode"
    /// P3-03: 每日学习目标
    private let dailyGoalsKey = "dailyGoalSettings"
    /// P3-04: 复习切词自动朗读
    private let autoSpeakOnReviewCardKey = "autoSpeakOnReviewCard"

    @Published var readingSettings: ReadingSettings {
        didSet {
            saveReadingSettings()
        }
    }
    
    @Published var reminderSettings: ReminderSettings {
        didSet {
            saveReminderSettings()
        }
    }

    /// P1-01: 记住上次选择的复习模式，默认经典闪卡
    @Published var lastReviewMode: ReviewMode = {
        if let raw = UserDefaults.standard.string(forKey: "lastReviewMode"),
           let mode = ReviewMode(rawValue: raw) {
            return mode
        }
        return .flashcard
    }() {
        didSet {
            defaults.set(lastReviewMode.rawValue, forKey: lastReviewModeKey)
        }
    }

    /// P3-03: 每日学习目标设置
    @Published var dailyGoals: DailyGoalSettings {
        didSet {
            saveDailyGoals()
        }
    }

    /// P3-04: 复习切词自动朗读开关
    @Published var autoSpeakOnReviewCard: Bool {
        didSet {
            defaults.set(autoSpeakOnReviewCard, forKey: autoSpeakOnReviewCardKey)
        }
    }

    private init() {
        if let data = defaults.data(forKey: readingSettingsKey),
           let settings = try? JSONDecoder().decode(ReadingSettings.self, from: data) {
            self.readingSettings = settings
        } else {
            self.readingSettings = ReadingSettings()
        }
        
        if let data = defaults.data(forKey: reminderSettingsKey),
           let settings = try? JSONDecoder().decode(ReminderSettings.self, from: data) {
            self.reminderSettings = settings
        } else {
            self.reminderSettings = ReminderSettings()
        }

        if let data = defaults.data(forKey: dailyGoalsKey),
           let goals = try? JSONDecoder().decode(DailyGoalSettings.self, from: data) {
            self.dailyGoals = goals
        } else {
            self.dailyGoals = DailyGoalSettings()
        }

        self.autoSpeakOnReviewCard = defaults.bool(forKey: autoSpeakOnReviewCardKey)
    }

    private func saveReadingSettings() {
        guard let data = try? JSONEncoder().encode(readingSettings) else { return }
        defaults.set(data, forKey: readingSettingsKey)
    }
    
    private func saveReminderSettings() {
        guard let data = try? JSONEncoder().encode(reminderSettings) else { return }
        defaults.set(data, forKey: reminderSettingsKey)
    }

    private func saveDailyGoals() {
        guard let data = try? JSONEncoder().encode(dailyGoals) else { return }
        defaults.set(data, forKey: dailyGoalsKey)
    }

    func resetToDefaults() {
        readingSettings = ReadingSettings()
        reminderSettings = ReminderSettings()
        dailyGoals = DailyGoalSettings()
        autoSpeakOnReviewCard = false
    }
    
    /// 切换每日提醒开关
    func toggleDailyReminder(_ enabled: Bool) {
        reminderSettings.dailyReviewEnabled = enabled
    }
    
    /// 设置提醒时间
    func setReminderTime(hour: Int, minute: Int) {
        reminderSettings.reminderHour = max(0, min(23, hour))
        reminderSettings.reminderMinute = max(0, min(59, minute))
    }
}