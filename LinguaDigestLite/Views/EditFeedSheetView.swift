//
//  EditFeedSheetView.swift
//  LinguaDigestLite
//
//  P1-04: 单源编辑（标题/备注/刷新间隔 + 最近刷新错误详情）
//

import SwiftUI

/// P1-04: 单源编辑弹窗
struct EditFeedSheetView: View {
    let feed: Feed
    @ObservedObject var viewModel: FeedViewModel
    @Environment(\.dismiss) private var dismiss

    @State private var title: String
    @State private var notes: String
    @State private var updateInterval: Int

    private static let intervalOptions = [15, 30, 60, 180, 360, 1440]

    init(feed: Feed, viewModel: FeedViewModel) {
        self.feed = feed
        self.viewModel = viewModel
        _title = State(initialValue: feed.title)
        _notes = State(initialValue: feed.notes ?? "")
        let clampedInterval = Self.intervalOptions.contains(feed.updateInterval) ? feed.updateInterval : 60
        _updateInterval = State(initialValue: clampedInterval)
    }

    private var lastError: RefreshLogEntry? {
        viewModel.lastError(for: feed.id)
    }

    var body: some View {
        NavigationStack {
            Form {
                Section(L("feed.info")) {
                    TextField(L("feed.nameOptional"), text: $title)
                    Text(feed.feedUrl)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .textSelection(.enabled)
                }

                Section(L("feed.notes")) {
                    TextField(L("feed.notesPlaceholder"), text: $notes, axis: .vertical)
                        .lineLimit(2...4)
                }

                Section(L("feed.updateInterval")) {
                    Picker(L("feed.updateInterval"), selection: $updateInterval) {
                        ForEach(Self.intervalOptions, id: \.self) { minutes in
                            Text(intervalLabel(minutes)).tag(minutes)
                        }
                    }
                }

                if let error = lastError, !error.isSuccess {
                    Section(L("feed.lastError")) {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundColor(.orange)
                                Text(error.errorDetail)
                                    .font(.subheadline)
                            }
                            Text(error.timestamp.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
            .navigationTitle(L("action.editFeed"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(L("common.cancel")) { dismiss() }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(L("common.save")) {
                        let trimmedTitle = title.trimmingCharacters(in: .whitespacesAndNewlines)
                        let trimmedNotes = notes.trimmingCharacters(in: .whitespacesAndNewlines)
                        viewModel.updateFeed(
                            title: trimmedTitle.isEmpty ? feed.title : trimmedTitle,
                            notes: trimmedNotes.isEmpty ? nil : trimmedNotes,
                            updateInterval: updateInterval,
                            for: feed
                        )
                        dismiss()
                    }
                }
            }
        }
    }

    private func intervalLabel(_ minutes: Int) -> String {
        if minutes < 60 { return String(format: L("feed.interval.minutes"), minutes) }
        let hours = minutes / 60
        return String(format: L("feed.interval.hours"), hours)
    }
}
