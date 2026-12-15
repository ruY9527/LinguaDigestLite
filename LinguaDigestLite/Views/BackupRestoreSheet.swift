//
//  BackupRestoreSheet.swift
//  LinguaDigestLite
//
//  P2-01: 数据备份与恢复界面
//

import SwiftUI
import UniformTypeIdentifiers

struct BackupRestoreSheet: View {
    @State private var showingImporter = false
    @State private var showingRestoreConfirm = false
    @State private var pendingRestoreURL: URL?
    @State private var resultMessage: String?
    @State private var showingResult = false
    @State private var isProcessing = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(L("backup.description"))
                        .font(.subheadline)
                        .foregroundColor(.secondary)
                    Text(L("backup.noApiKeyHint"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                } header: {
                    Text(L("backup.section.about"))
                }

                Section {
                    Button {
                        performExport()
                    } label: {
                        HStack {
                            Label(L("backup.action.export"), systemImage: "square.and.arrow.up")
                            if isProcessing {
                                Spacer()
                                ProgressView()
                            }
                        }
                    }
                    .disabled(isProcessing)
                } footer: {
                    Text(L("backup.export.footer"))
                        .font(.caption)
                }

                Section {
                    Button {
                        showingImporter = true
                    } label: {
                        Label(L("backup.action.restore"), systemImage: "square.and.arrow.down")
                    }
                    .disabled(isProcessing)
                } footer: {
                    Text(L("backup.restore.footer"))
                        .font(.caption)
                        .foregroundColor(.red)
                }
            }
            .navigationTitle(L("backup.title"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("common.done")) { dismiss() }
                }
            }
            .fileImporter(
                isPresented: $showingImporter,
                allowedContentTypes: [.json],
                allowsMultipleSelection: false
            ) { result in
                switch result {
                case .success(let urls):
                    if let first = urls.first {
                        pendingRestoreURL = first
                        showingRestoreConfirm = true
                    }
                case .failure:
                    resultMessage = L("backup.error.invalidFormat")
                    showingResult = true
                }
            }
            .alert(L("backup.restore.confirmTitle"), isPresented: $showingRestoreConfirm) {
                Button(L("common.cancel"), role: .cancel) { pendingRestoreURL = nil }
                Button(L("backup.action.restore"), role: .destructive) {
                    if let url = pendingRestoreURL {
                        performRestore(from: url)
                    }
                }
            } message: {
                Text(L("backup.restore.confirmMessage"))
            }
            .alert(L("backup.result.title"), isPresented: $showingResult) {
                Button(L("common.ok"), role: .cancel) {}
            } message: {
                Text(resultMessage ?? "")
            }
        }
    }

    private func performExport() {
        guard !isProcessing else { return }
        isProcessing = true
        Task {
            let result = await BackupService.shared.exportBackupAsync()
            isProcessing = false
            switch result {
            case .success(let url):
                UIApplication.shared.presentShareSheet([url])
            case .failure(let error):
                resultMessage = error.errorDescription
                showingResult = true
            }
        }
    }

    private func performRestore(from url: URL) {
        guard !isProcessing else { return }
        isProcessing = true
        Task {
            let error = await BackupService.shared.restoreBackupAsync(from: url)
            isProcessing = false
            if let error {
                resultMessage = error.errorDescription
            } else {
                resultMessage = L("backup.restore.success")
            }
            showingResult = true
            pendingRestoreURL = nil
        }
    }
}
