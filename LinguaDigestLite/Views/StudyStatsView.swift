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
    @State private var stats: StudyStats = StudyStats()
    @State private var range: StatsRange = .week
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
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(L("common.done")) { dismiss() }
                }
            }
            .onAppear { loadStats() }
        }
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
