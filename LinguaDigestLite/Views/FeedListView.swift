//
//  FeedListView.swift
//  LinguaDigestLite
//
//  Created for LinguaDigestLite
//

import SwiftUI
import UniformTypeIdentifiers

/// RSS源列表视图
struct FeedListView: View {
    @ObservedObject var viewModel: FeedViewModel
    /// P0-04: 点击源跳转到文章 Tab 并筛选
    @Binding var selectedTab: Int
    @Binding var selectedFeedFilterId: UUID?

    @State private var showingAddFeed: Bool = false
    @State private var showingErrorMessage: Bool = false
    @State private var showingRebuildConfirmation: Bool = false
    @State private var showingRefreshLog: Bool = false

    // P1-04: OPML 导入导出 + 单源编辑
    @State private var showingOPMLImporter: Bool = false
    @State private var editingFeed: Feed?
    @State private var opmlResultMessage: String?
    @State private var showingOPMLResult: Bool = false

    var body: some View {
        NavigationStack {
            Group {
                if viewModel.feeds.isEmpty {
                    emptyStateView
                } else {
                    feedList
                }
            }
            .navigationTitle(L("nav.feeds"))
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    HStack(spacing: 12) {
                        // P1-04: OPML 导入导出 + 网页文章导入
                        Menu {
                            Button {
                                showingOPMLImporter = true
                            } label: {
                                Label(L("opml.import"), systemImage: "square.and.arrow.down")
                            }
                            Button {
                                exportOPML()
                            } label: {
                                Label(L("opml.export"), systemImage: "square.and.arrow.up")
                            }
                        } label: {
                            Image(systemName: "ellipsis.circle")
                        }

                        Button {
                            showingRebuildConfirmation = true
                        } label: {
                            Image(systemName: "arrow.triangle.2.circlepath.circle")
                        }

                        Button {
                            viewModel.loadRefreshLogs()
                            showingRefreshLog = true
                        } label: {
                            Image(systemName: "clock.arrow.circlepath")
                        }
                    }
                }

                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        showingAddFeed = true
                    } label: {
                        Image(systemName: "plus")
                    }
                }
            }
            .refreshable {
                await viewModel.refreshAllFeeds()
            }
            .sheet(isPresented: $showingAddFeed) {
                AddFeedSheetView(feedViewModel: viewModel)
            }
            .sheet(isPresented: $showingRefreshLog) {
                RefreshLogView(viewModel: viewModel)
            }
            .alert(L("common.error"), isPresented: $showingErrorMessage) {
                Button(L("common.ok"), role: .cancel) {
                    viewModel.errorMessage = nil
                }
            } message: {
                Text(viewModel.errorMessage ?? L("error.unknown"))
            }
            .alert(L("action.resubscribeAll"), isPresented: $showingRebuildConfirmation) {
                Button(L("common.cancel"), role: .cancel) { }
                Button(L("action.resubscribe"), role: .destructive) {
                    Task {
                        await viewModel.rebuildAllBuiltInSubscriptions()
                    }
                }
            } message: {
                Text(L("alert.resubscribeMsg"))
            }
            .onChange(of: viewModel.errorMessage) { newValue in
                if !showingAddFeed {
                    showingErrorMessage = newValue != nil
                }
            }
            // P1-04: OPML 文件导入
            .fileImporter(
                isPresented: $showingOPMLImporter,
                allowedContentTypes: [.xml, .data],
                allowsMultipleSelection: false
            ) { result in
                handleOPMLImport(result: result)
            }
            // P1-04: 单源编辑
            .sheet(item: $editingFeed) { feed in
                EditFeedSheetView(feed: feed, viewModel: viewModel)
            }
            .alert(L("opml.result"), isPresented: $showingOPMLResult) {
                Button(L("common.ok"), role: .cancel) { }
            } message: {
                Text(opmlResultMessage ?? "")
            }
        }
    }

    // MARK: - P1-04: OPML 导入导出

    private func handleOPMLImport(result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            opmlResultMessage = String(format: L("opml.importFailed"), error.localizedDescription)
            showingOPMLResult = true
        case .success(let urls):
            guard let url = urls.first else { return }
            let didAccess = url.startAccessingSecurityScopedResource()
            defer { if didAccess { url.stopAccessingSecurityScopedResource() } }
            do {
                let data = try Data(contentsOf: url)
                let importResult = viewModel.importOPML(data: data)
                if let err = importResult.errorMessage {
                    opmlResultMessage = String(format: L("opml.importFailed"), err)
                } else {
                    opmlResultMessage = String(
                        format: L("opml.imported"),
                        importResult.imported,
                        importResult.skipped
                    )
                }
                showingOPMLResult = true
            } catch {
                opmlResultMessage = String(format: L("opml.importFailed"), error.localizedDescription)
                showingOPMLResult = true
            }
        }
    }

    private func exportOPML() {
        let content = viewModel.exportOPML()
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("LinguaDigestLite-Subscriptions.opml")
        do {
            try content.write(to: url, atomically: true, encoding: .utf8)
            UIApplication.shared.presentShareSheet([url])
        } catch {
            opmlResultMessage = String(format: L("opml.exportFailed"), error.localizedDescription)
            showingOPMLResult = true
        }
    }

    /// RSS源列表
    private var feedList: some View {
        List {
            if let summary = viewModel.lastRefreshSummary {
                Section {
                    Button {
                        viewModel.loadRefreshLogs()
                        showingRefreshLog = true
                    } label: {
                        HStack(spacing: 8) {
                            Image(systemName: viewModel.lastRefreshHadFailure ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                .foregroundColor(viewModel.lastRefreshHadFailure ? .orange : .green)
                            Text(summary)
                                .font(.subheadline)
                                .foregroundColor(.primary)
                            Spacer()
                            Image(systemName: "chevron.right")
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                        .padding(.vertical, 4)
                    }
                }
            }

            // 内置RSS源
            Section(L("section.builtInFeeds")) {
                ForEach(viewModel.builtInFeeds, id: \.id) { feed in
                    let refreshing = viewModel.isRefreshing(feed.id)
                    FeedRowView(
                        feed: feed,
                        lastRefreshLog: viewModel.latestRefreshLog(for: feed.id),
                        isRefreshing: refreshing,
                        onToggleActive: {
                            viewModel.toggleFeedActive(feed)
                        }
                    )
                    .contentShape(Rectangle())
                    .onTapGesture {
                        selectedFeedFilterId = feed.id
                        selectedTab = 0
                    }
                    .contextMenu {
                        Button {
                            editingFeed = feed
                        } label: {
                            Label(L("action.editFeed"), systemImage: "pencil")
                        }
                        Button {
                            Task { await viewModel.refreshFeed(feed) }
                        } label: {
                            Label(L("action.refresh"), systemImage: "arrow.clockwise")
                        }
                    }
                    .swipeActions(edge: .leading) {
                        Button {
                            Task { await viewModel.refreshFeed(feed) }
                        } label: {
                            Label(refreshing ? L("action.refreshing") : L("action.refresh"), systemImage: "arrow.clockwise")
                        }
                        .tint(.blue)
                        .disabled(refreshing)
                    }
                    .swipeActions(edge: .trailing) {
                        Button {
                            viewModel.toggleFeedActive(feed)
                        } label: {
                            Label(feed.isActive ? L("action.disable") : L("action.enable"), systemImage: feed.isActive ? "pause" : "play")
                        }
                        .tint(feed.isActive ? .gray : .green)
                        .disabled(refreshing)
                    }
                }
            }

            // 用户添加的RSS源
            if !viewModel.userFeeds.isEmpty {
                Section(L("section.myFeeds")) {
                    ForEach(viewModel.userFeeds, id: \.id) { feed in
                        let refreshing = viewModel.isRefreshing(feed.id)
                        FeedRowView(
                            feed: feed,
                            lastRefreshLog: viewModel.latestRefreshLog(for: feed.id),
                            isRefreshing: refreshing,
                            onToggleActive: {
                                viewModel.toggleFeedActive(feed)
                            }
                        )
                        .contentShape(Rectangle())
                        .onTapGesture {
                            selectedFeedFilterId = feed.id
                            selectedTab = 0
                        }
                        .contextMenu {
                            Button {
                                editingFeed = feed
                            } label: {
                                Label(L("action.editFeed"), systemImage: "pencil")
                            }
                            Button {
                                Task { await viewModel.refreshFeed(feed) }
                            } label: {
                                Label(L("action.refresh"), systemImage: "arrow.clockwise")
                            }
                        }
                        .swipeActions(edge: .leading) {
                            Button {
                                Task { await viewModel.refreshFeed(feed) }
                            } label: {
                                Label(refreshing ? L("action.refreshing") : L("action.refresh"), systemImage: "arrow.clockwise")
                            }
                            .tint(.blue)
                            .disabled(refreshing)
                        }
                        .swipeActions(edge: .trailing) {
                            Button {
                                viewModel.toggleFeedActive(feed)
                            } label: {
                                Label(feed.isActive ? L("action.disable") : L("action.enable"), systemImage: feed.isActive ? "pause" : "play")
                            }
                            .tint(feed.isActive ? .gray : .green)
                            .disabled(refreshing)

                            Button(role: .destructive) {
                                viewModel.deleteFeed(feed)
                            } label: {
                                Label(L("common.delete"), systemImage: "trash")
                            }
                            .disabled(refreshing)
                        }
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
        .overlay {
            if viewModel.isLoading {
                ProgressView(L("status.processing"))
                    .padding()
                    .background(.ultraThinMaterial)
                    .cornerRadius(12)
            }
        }
    }

    /// 空状态视图
    private var emptyStateView: some View {
        VStack(spacing: 16) {
            Image(systemName: "link.circle")
                .font(.system(size: 60))
                .foregroundColor(.gray)

            Text(L("empty.noFeeds"))
                .font(.headline)
                .foregroundColor(.secondary)

            Text(L("empty.noFeedsHint"))
                .font(.subheadline)
                .foregroundColor(.secondary)

            Button {
                showingAddFeed = true
            } label: {
                Text(L("action.addFeed"))
                    .font(.headline)
                    .foregroundColor(.white)
                    .padding(.horizontal, 20)
                    .padding(.vertical, 10)
                    .background(Color.blue)
                    .cornerRadius(10)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// RSS源行视图
struct FeedRowView: View {
    let feed: Feed
    let lastRefreshLog: RefreshLogEntry?
    let isRefreshing: Bool
    let onToggleActive: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            // RSS源图标 / 刷新中转圈
            if isRefreshing {
                ProgressView()
                    .frame(width: 40, height: 40)
            } else if let imageUrl = feed.imageUrl, let url = URL(string: imageUrl) {
                AsyncImage(url: url) { phase in
                    switch phase {
                    case .success(let image):
                        image
                            .resizable()
                            .aspectRatio(contentMode: .fill)
                            .frame(width: 40, height: 40)
                            .cornerRadius(8)
                            .clipped()
                    case .failure:
                        feedIconPlaceholder
                    case .empty:
                        ProgressView()
                            .frame(width: 40, height: 40)
                    @unknown default:
                        feedIconPlaceholder
                    }
                }
            } else {
                feedIconPlaceholder
            }

            // RSS源信息
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(feed.title)
                        .font(.headline)
                        .lineLimit(1)

                    // 用户备注标签
                    if let notes = feed.notes, !notes.isEmpty {
                        Text(notes)
                            .font(.caption2)
                            .foregroundColor(.blue)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.blue.opacity(0.15))
                            .cornerRadius(4)
                            .lineLimit(1)
                    }
                }

                if let description = feed.description {
                    Text(description)
                        .font(.caption)
                        .foregroundColor(.secondary)
                        .lineLimit(1)
                }

                // 刷新状态行
                if isRefreshing {
                    HStack(spacing: 4) {
                        ProgressView()
                            .controlSize(.mini)
                        Text(L("status.refreshing"))
                            .font(.caption2)
                            .foregroundColor(.blue)
                    }
                } else if let log = lastRefreshLog {
                    HStack(spacing: 4) {
                        if log.isSuccess {
                            Text(String(format: L("status.refreshSuccess"), log.addedCount))
                                .font(.caption2)
                                .foregroundColor(.green)
                        } else {
                            Text(log.errorDetail)
                                .font(.caption2)
                                .foregroundColor(.red)
                                .lineLimit(1)
                        }
                        Text("·")
                            .font(.caption2)
                            .foregroundColor(.secondary)
                        Text(formatDate(log.timestamp))
                            .font(.caption2)
                            .foregroundColor(.secondary)
                    }
                } else if let lastUpdated = feed.lastUpdated {
                    Text(String(format: L("status.lastUpdated"), formatDate(lastUpdated)))
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }

            Spacer()

            // P2-02: 用明确的 Toggle 开关替代整行点击，避免误触
            Toggle(isOn: Binding(
                get: { feed.isActive },
                set: { _ in onToggleActive() }
            )) {
                EmptyView()
            }
            .labelsHidden()
            .toggleStyle(SwitchToggleStyle(tint: .green))
            .disabled(isRefreshing)
        }
    }

    /// RSS源图标占位
    private var feedIconPlaceholder: some View {
        Image(systemName: "newspaper.fill")
            .foregroundColor(.gray)
            .frame(width: 40, height: 40)
            .background(Color.gray.opacity(0.1))
            .cornerRadius(8)
    }

    private static let relativeDateFormatter: RelativeDateTimeFormatter = {
        let formatter = RelativeDateTimeFormatter()
        formatter.unitsStyle = .abbreviated
        return formatter
    }()

    /// 格式化日期
    private func formatDate(_ date: Date) -> String {
        Self.relativeDateFormatter.localizedString(for: date, relativeTo: Date())
    }
}
