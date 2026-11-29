//
//  ReviewModePickerView.swift
//  LinguaDigestLite
//
//  P1-01: 复习模式选择器
//

import SwiftUI

/// P1-01: 轻量复习模式选择器（记住上次选择）
struct ReviewModePickerView: View {
    @Environment(\.dismiss) private var dismiss
    let currentMode: ReviewMode
    let onSelect: (ReviewMode) -> Void

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(ReviewMode.allCases) { mode in
                        Button {
                            onSelect(mode)
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: mode.icon)
                                    .font(.title3)
                                    .foregroundColor(.blue)
                                    .frame(width: 30)

                                VStack(alignment: .leading, spacing: 4) {
                                    Text(mode.displayName)
                                        .font(.headline)
                                        .foregroundColor(.primary)
                                    Text(mode.hint)
                                        .font(.caption)
                                        .foregroundColor(.secondary)
                                        .fixedSize(horizontal: false, vertical: true)
                                }

                                Spacer()

                                if mode == currentMode {
                                    Image(systemName: "checkmark")
                                        .foregroundColor(.blue)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                    }
                } header: {
                    Text(L("review.chooseModeHint"))
                }
            }
            .navigationTitle(L("review.chooseMode"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(L("common.done")) { dismiss() }
                }
            }
        }
    }
}
