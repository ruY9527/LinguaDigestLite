//
//  ReaderQuickSettingsSheet.swift
//  LinguaDigestLite
//
//  P0-02: 阅读器 Aa 快捷设置面板（半屏，直接绑定 UserSettings）
//

import SwiftUI

/// 阅读器快捷设置面板：主题 / 字号 / 行距 / 字体 / 生词高亮 / 语速
/// 所有修改直接写入 UserSettings.shared.readingSettings，正文通过 @ObservedObject 即时生效
struct ReaderQuickSettingsSheet: View {
    @ObservedObject private var userSettings = UserSettings.shared
    @Environment(\.dismiss) private var dismiss

    private let lineSpacingOptions: [CGFloat] = [1.0, 1.25, 1.5, 1.75, 2.0]

    var body: some View {
        NavigationStack {
            Form {
                themeSection
                fontSizeSection
                lineSpacingSection
                fontSection
                vocabularySection
                speechSection
            }
            .navigationTitle(L("reader.quickSettings"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(L("reader.done")) {
                        dismiss()
                    }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    // MARK: - 主题四宫格

    private var themeSection: some View {
        Section(L("setting.readingTheme")) {
            LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 12) {
                ForEach(ReadingTheme.allCases, id: \.self) { item in
                    themeTile(item)
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func themeTile(_ item: ReadingTheme) -> some View {
        let selected = userSettings.readingSettings.theme == item
        return Button {
            userSettings.readingSettings.theme = item
        } label: {
            VStack(spacing: 6) {
                RoundedRectangle(cornerRadius: 8)
                    .fill(Color(hex: item.backgroundColor))
                    .frame(height: 40)
                    .overlay(
                        RoundedRectangle(cornerRadius: 8)
                            .stroke(selected ? Color.accentColor : Color.gray.opacity(0.3), lineWidth: selected ? 2 : 1)
                    )
                    .overlay(
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .foregroundColor(selected ? .accentColor : .gray)
                            .font(.caption)
                    )
                Text(item.displayName)
                    .font(.caption)
                    .foregroundColor(selected ? .primary : .secondary)
            }
        }
        .buttonStyle(.borderless)
        .accessibilityLabel(item.displayName)
    }

    // MARK: - 字号

    private var fontSizeSection: some View {
        Section {
            HStack(spacing: 12) {
                Button {
                    userSettings.readingSettings.fontSize = max(12, userSettings.readingSettings.fontSize - 1)
                } label: {
                    Image(systemName: "minus.circle.fill")
                        .font(.title3)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(L("reader.fontSizeDecrease"))

                Slider(value: fontSizeBinding, in: 12...28, step: 1)

                Button {
                    userSettings.readingSettings.fontSize = min(28, userSettings.readingSettings.fontSize + 1)
                } label: {
                    Image(systemName: "plus.circle.fill")
                        .font(.title3)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel(L("reader.fontSizeIncrease"))

                Text("\(Int(userSettings.readingSettings.fontSize)) pt")
                    .font(.subheadline.monospacedDigit())
                    .frame(width: 52, alignment: .trailing)
            }
        } header: {
            Text(L("setting.fontSize"))
        }
    }

    private var fontSizeBinding: Binding<CGFloat> {
        let settings = userSettings
        return Binding(
            get: { settings.readingSettings.fontSize },
            set: { settings.readingSettings.fontSize = $0 }
        )
    }

    // MARK: - 行距

    private var lineSpacingSection: some View {
        Section(L("setting.lineSpacing")) {
            Picker(L("setting.lineSpacing"), selection: lineHeightBinding) {
                ForEach(lineSpacingOptions, id: \.self) { value in
                    Text(String(format: "%.2f", value)).tag(value)
                }
            }
            .pickerStyle(.segmented)
        }
    }

    private var lineHeightBinding: Binding<CGFloat> {
        let settings = userSettings
        return Binding(
            get: { settings.readingSettings.lineHeight },
            set: { settings.readingSettings.lineHeight = $0 }
        )
    }

    // MARK: - 字体

    private var fontSection: some View {
        Section(L("setting.font")) {
            Picker(L("setting.font"), selection: fontNameBinding) {
                ForEach(Array(ReadingSettings.standardFonts.keys.sorted()), id: \.self) { name in
                    Text(name == "System" ? L("default.font") : name).tag(name)
                }
            }
            .pickerStyle(.menu)
        }
    }

    private var fontNameBinding: Binding<String> {
        let settings = userSettings
        return Binding(
            get: {
                guard let stored = settings.readingSettings.fontName else { return "System" }
                if let matched = ReadingSettings.standardFonts.first(where: { $0.value == stored })?.key {
                    return matched
                }
                if ReadingSettings.standardFonts[stored] != nil {
                    return stored
                }
                return "System"
            },
            set: { displayName in
                settings.readingSettings.fontName = ReadingSettings.standardFonts[displayName] ?? nil
            }
        )
    }

    // MARK: - 生词高亮与词汇等级

    private var vocabularySection: some View {
        Section {
            Toggle(L("setting.autoHighlight"), isOn: autoHighlightBinding)
            Picker(L("setting.vocabLevel"), selection: vocabularyLevelBinding) {
                ForEach(VocabularyLevel.allCases, id: \.self) { level in
                    Text(level.displayName).tag(level)
                }
            }
            .pickerStyle(.menu)
            .disabled(!userSettings.readingSettings.autoHighlightNewWords)
        } header: {
            Text(L("reader.highlightSection"))
        }
    }

    private var autoHighlightBinding: Binding<Bool> {
        let settings = userSettings
        return Binding(
            get: { settings.readingSettings.autoHighlightNewWords },
            set: { settings.readingSettings.autoHighlightNewWords = $0 }
        )
    }

    private var vocabularyLevelBinding: Binding<VocabularyLevel> {
        let settings = userSettings
        return Binding(
            get: { settings.readingSettings.vocabularyLevel },
            set: { settings.readingSettings.vocabularyLevel = $0 }
        )
    }

    // MARK: - 朗读语速

    private var speechSection: some View {
        Section(L("setting.speechRate")) {
            HStack(spacing: 12) {
                Text(L("speech.rate.verySlow"))
                    .font(.caption)
                    .foregroundColor(.secondary)
                Slider(value: speechRateBinding, in: 0.3...0.8, step: 0.05)
                Text(L("speech.rate.veryFast"))
                    .font(.caption)
                    .foregroundColor(.secondary)
            }
        }
    }

    private var speechRateBinding: Binding<Float> {
        let settings = userSettings
        return Binding(
            get: { min(0.8, max(0.3, settings.readingSettings.speechRate)) },
            set: { newRate in
                settings.readingSettings.speechRate = newRate
                SpeechService.shared.updateSpeechRate(newRate)
            }
        )
    }
}
