//
//  CloudSyncSettingsView.swift
//  LinguaDigestLite
//
//  P2-02: iCloud sync settings — enable/disable switch, last-sync time and a
//  manual "sync now" button. Rendered as a Form section inside SettingsView.
//

import SwiftUI

struct CloudSyncSettingsView: View {
    @ObservedObject private var cloudSync = CloudSyncService.shared

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        return f
    }()

    var body: some View {
        Section {
            Toggle(isOn: Binding(
                get: { cloudSync.isEnabled },
                set: { newValue in
                    Task { await cloudSync.setEnabled(newValue) }
                }
            )) {
                HStack {
                    Image(systemName: "icloud")
                        .foregroundColor(.blue)
                    Text(L("cloudSync.enable"))
                }
            }
            .disabled(cloudSync.isSyncing)

            HStack {
                Text(L("cloudSync.lastSync"))
                Spacer()
                Text(lastSyncText)
                    .foregroundColor(.secondary)
                    .font(.caption)
            }

            Button {
                Task { await cloudSync.sync() }
            } label: {
                HStack {
                    if cloudSync.isSyncing {
                        ProgressView()
                            .frame(width: 16, height: 16)
                    } else {
                        Image(systemName: "arrow.triangle.2.circlepath")
                    }
                    Text(cloudSync.isSyncing ? L("cloudSync.syncing") : L("cloudSync.syncNow"))
                }
            }
            .disabled(cloudSync.isSyncing || !cloudSync.isEnabled)

            if let error = cloudSync.syncErrorMessage, !error.isEmpty {
                VStack(alignment: .leading, spacing: 4) {
                    Text(L("cloudSync.error"))
                        .font(.caption)
                        .foregroundColor(.red)
                    Text(error)
                        .font(.caption2)
                        .foregroundColor(.secondary)
                }
            }
        } header: {
            Text(L("cloudSync.title"))
        } footer: {
            Text(L("cloudSync.footer"))
                .font(.caption)
        }
    }

    private var lastSyncText: String {
        guard let date = cloudSync.lastSyncDate else { return L("cloudSync.neverSynced") }
        return Self.dateFormatter.string(from: date)
    }
}
