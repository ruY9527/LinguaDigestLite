//
//  StudyStatsView.swift
//  LinguaDigestLite
//
//  P1-02: 学习统计看板（Swift Charts）
//

import SwiftUI
import Charts

/// P1-02: 学习统计看板
struct StudyStatsView: View {
    @ObservedObject private var userSettings = UserSettings.shared
    @State private var stats: StudyStats = StudyStats()
    @State private var todayProgress: TodayGoalProgress = TodayGoalProgress()
    @State private var range: StatsRange = .week
    @State private var showingEditGoals: Bool = false
    @Environment(\.dismiss) private var dismiss

    private enum StatsRange: String, CaseIterable {
        case week, month
        var days: Int { self == .week ? 7 : 30 }
        var displayName: String {
            switch self {
            case .week: return L("stats.range.week")
            case .month: return L("stats.range.month")
            }
        }
    }

    private var visibleDays: [DayStudyStats] {
        Array(stats.dailyStats.suffix(range.days))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    dailyGoalCard
                    if !stats.hasData {
                        emptyGuide
                    } else {
                        summaryGrid
                        readingChart
                        streakHeatmap
                        masterySection
                    }
                }
                .padding()
            }
            .navigationTitle(L("stats.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button {
                        showingEditGoals = true
                    } label: {
                        Image(systemName: "target")
                    }
                    .accessibilityLabel(L("stats.goal.edit"))
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(L("common.done")) { dismiss() }
                }
            }
            .sheet(isPresented: $showingEditGoals) {
                DailyGoalEditorSheet(goals: $userSettings.dailyGoals)
            }
            .onAppear { loadStats() }
        }
    }

    // MARK: - P3-03: 今日学习目标进度卡

    private var dailyGoalCard: some View {
        let goals = userSettings.dailyGoals
        let allMet = todayProgress.articlesReadToday >= goals.targetArticles
            && todayProgress.reviewWordsToday >= goals.targetReviewWords
            && todayProgress.readingMinutesToday >= goals.targetListeningMinutes

        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Label(L("stats.goal.title"), systemImage: allMet ? "checkmark.seal.fill" : "target")
                    .font(.headline)
                    .foregroundColor(allMet ? .green : .primary)
                Spacer()
                if stats.currentStreak > 0 {
                    HStack(spacing: 4) {
                        Image(systemName: "flame.fill")
                            .foregroundColor(.orange)
                        Text(String(format: L("stats.goal.streakBadge"), stats.currentStreak))
                            .font(.caption.weight(.semibold))
                            .foregroundColor(.orange)
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color.orange.opacity(0.14))
                    .cornerRadius(8)
                }
                Button(L("stats.goal.editShort")) {
                    showingEditGoals = true
                }
                .font(.caption.weight(.medium))
            }

            DailyGoalProgressRow(
                title: L("stats.goal.articles"),
                current: todayProgress.articlesReadToday,
                target: goals.targetArticles,
                unit: L("stats.unit.article"),
                color: .blue
            )
            DailyGoalProgressRow(
                title: L("stats.goal.reviews"),
                current: todayProgress.reviewWordsToday,
                target: goals.targetReviewWords,
                unit: L("stats.unit.word"),
                color: .orange
            )
            DailyGoalProgressRow(
                title: L("stats.goal.minutes"),
                current: todayProgress.readingMinutesToday,
                target: goals.targetListeningMinutes,
                unit: L("stats.unit.minute"),
                color: .purple
            )
        }
        .padding()
        .background(Color(UIColor.secondarySystemBackground))
        .cornerRadius(14)
    }

    // MARK: - 空态引导

    private var emptyGuide: some View {
        VStack(spacing: 12) {
            Image(systemName: "chart.bar.xaxis")
                .font(.system(size: 48))
                .foregroundColor(.blue)
            Text(L("stats.empty.title"))
                .font(.headline)
            Text(L("stats.empty.hint"))
                .font(.subheadline)
                .foregroundColor(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity, minHeight: 260)
    }

    // MARK: - 核心指标

    private var summaryGrid: some View {
        LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
            StatCard(title: L("stats.streak"), value: "\(stats.currentStreak)", suffix: L("stats.unit.day"), color: .orange, icon: "flame.fill")
            StatCard(title: L("stats.articles"), value: "\(stats.totalArticlesRead)", suffix: L("stats.unit.article"), color: .blue, icon: "doc.text.fill")
            StatCard(title: L("stats.words"), value: "\(stats.totalWordsRead)", suffix: L("stats.unit.word"), color: .green, icon: "textformat")
            StatCard(title: L("stats.duration"), value: formatDuration(stats.totalReadingSeconds), suffix: "", color: .purple, icon: "clock.fill")
            StatCard(title: L("stats.reviews"), value: "\(stats.totalReviews)", suffix: L("stats.unit.time"), color: .red, icon: "arrow.triangle.2.circlepath")
            StatCard(title: L("stats.masteryRate"), value: String(format: "%.0f%%", stats.masteryRate * 100), suffix: "", color: .teal, icon: "graduationcap.fill")
        }
    }

    // MARK: - 阅读时长图表

    private var readingChart: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(L("stats.readingChart.title"))
                    .font(.headline)
                Spacer()
                Picker("", selection: $range) {
                    ForEach(StatsRange.allCases, id: \.self) { r in
                        Text(r.displayName).tag(r)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 160)
            }
            Chart(visibleDays) { day in
                BarMark(
                    x: .value(L("stats.axis.date"), shortDate(day.dateKey)),
                    y: .value(L("stats.axis.minutes"), Double(day.readingSeconds) / 60.0)
                )
                .foregroundStyle(Color.blue.gradient)
            }
            .frame(height: 180)
        }
        .padding()
        .background(Color(UIColor.secondarySystemBackground))
        .cornerRadius(14)
    }

    // MARK: - 打卡热力图

    private var streakHeatmap: some View {
        let days = Array(stats.dailyStats.suffix(84))
        return VStack(alignment: .leading, spacing: 8) {
            Text(L("stats.heatmap.title"))
                .font(.headline)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 12), spacing: 4) {
                ForEach(days) { day in
                    let active = day.readingSeconds > 0 || day.reviewCount > 0
                    Rectangle()
                        .fill(active ? Color.green : Color.gray.opacity(0.2))
                        .aspectRatio(1, contentMode: .fit)
                        .cornerRadius(3)
                        .help(day.dateKey)
                }
            }
        }
        .padding()
        .background(Color(UIColor.secondarySystemBackground))
        .cornerRadius(14)
    }

    // MARK: - 掌握度分布

    private var masterySection: some View {
        let m = stats.mastery
        let total = max(m.unlearned + m.learning + m.familiar + m.mastered, 1)
        let segments: [(String, Int, Color)] = [
            (L("stats.mastery.unlearned"), m.unlearned, .gray),
            (L("stats.mastery.learning"), m.learning, .orange),
            (L("stats.mastery.familiar"), m.familiar, .blue),
            (L("stats.mastery.mastered"), m.mastered, .green),
        ]
        return VStack(alignment: .leading, spacing: 10) {
            Text(L("stats.mastery.title"))
                .font(.headline)
            Chart(segments, id: \.0) { seg in
                BarMark(
                    x: .value(L("stats.axis.count"), seg.1),
                    y: .value(L("stats.axis.level"), seg.0)
                )
                .foregroundStyle(seg.2)
            }
            .frame(height: 160)
            ForEach(segments, id: \.0) { seg in
                HStack {
                    Circle().fill(seg.2).frame(width: 8, height: 8)
                    Text(seg.0).font(.caption)
                    Spacer()
                    Text("\(seg.1) (\(String(format: "%.0f%%", Double(seg.1) / Double(total) * 100)))")
                        .font(.caption).foregroundColor(.secondary)
                }
            }
        }
        .padding()
        .background(Color(UIColor.secondarySystemBackground))
        .cornerRadius(14)
    }

    // MARK: - Helpers

    private func loadStats() {
        let vocabulary = DatabaseManager.shared.fetchVocabulary(for: nil)
        stats = StudyStatsStorage.shared.aggregateStats(vocabulary: vocabulary)
        todayProgress = StudyStatsStorage.shared.todayGoalProgress()
    }

    private static let keyDateParser: DateFormatter = {
        let parser = DateFormatter()
        parser.dateFormat = "yyyy-MM-dd"
        parser.locale = Locale(identifier: "en_US_POSIX")
        return parser
    }()

    private static let shortDateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateFormat = "M/d"
        return f
    }()

    private func shortDate(_ key: String) -> String {
        guard let d = Self.keyDateParser.date(from: key) else { return key }
        return Self.shortDateFormatter.string(from: d)
    }

    private func formatDuration(_ seconds: Int) -> String {
        if seconds < 60 { return "\(seconds)s" }
        let minutes = seconds / 60
        if minutes < 60 { return "\(minutes)m" }
        return String(format: "%.1fh", Double(minutes) / 60.0)
    }
}

/// P1-02: 单个指标卡
private struct StatCard: View {
    let title: String
    let value: String
    let suffix: String
    let color: Color
    let icon: String

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Image(systemName: icon).foregroundColor(color)
                Text(title).font(.caption).foregroundColor(.secondary)
            }
            HStack(alignment: .firstTextBaseline, spacing: 2) {
                Text(value).font(.title2.bold()).foregroundColor(.primary)
                if !suffix.isEmpty {
                    Text(suffix).font(.caption).foregroundColor(.secondary)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding()
        .background(Color(UIColor.secondarySystemBackground))
        .cornerRadius(12)
    }
}

/// P3-03: 单项今日目标进度条
private struct DailyGoalProgressRow: View {
    let title: String
    let current: Int
    let target: Int
    let unit: String
    let color: Color

    private var ratio: Double {
        guard target > 0 else { return 0 }
        return min(1.0, Double(current) / Double(target))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                    .font(.subheadline)
                Spacer()
                Text("\(current) / \(target) \(unit)")
                    .font(.caption.monospacedDigit())
                    .foregroundColor(current >= target ? .green : .secondary)
                if current >= target {
                    Image(systemName: "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundColor(.green)
                }
            }
            ProgressView(value: ratio)
                .progressViewStyle(.linear)
                .tint(current >= target ? .green : color)
        }
    }
}

/// P3-03: 编辑每日目标表单
private struct DailyGoalEditorSheet: View {
    @Binding var goals: DailyGoalSettings
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                Section(footer: Text(L("stats.goal.editorFooter"))) {
                    Stepper(value: $goals.targetArticles, in: 1...20) {
                        HStack {
                            Text(L("stats.goal.articles"))
                            Spacer()
                            Text("\(goals.targetArticles) \(L("stats.unit.article"))")
                                .foregroundColor(.secondary)
                        }
                    }
                    Stepper(value: $goals.targetReviewWords, in: 5...200, step: 5) {
                        HStack {
                            Text(L("stats.goal.reviews"))
                            Spacer()
                            Text("\(goals.targetReviewWords) \(L("stats.unit.word"))")
                                .foregroundColor(.secondary)
                        }
                    }
                    Stepper(value: $goals.targetListeningMinutes, in: 5...120, step: 5) {
                        HStack {
                            Text(L("stats.goal.minutes"))
                            Spacer()
                            Text("\(goals.targetListeningMinutes) \(L("stats.unit.minute"))")
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
            .navigationTitle(L("stats.goal.edit"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(L("common.done")) { dismiss() }
                }
            }
        }
    }
}
