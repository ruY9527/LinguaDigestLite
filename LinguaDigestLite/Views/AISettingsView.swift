//
//  AISettingsView.swift
//  LinguaDigestLite
//
//  P1-03: BYOK AI 配置界面（Provider/Key/Base URL/Model/Prompt/测试连接）
//

import SwiftUI

/// P1-03: AI 设置页
struct AISettingsView: View {
    @State private var settings = AISettingsStore.shared.settings
    @State private var apiKey = KeychainHelper.shared.read(forKey: "ai.api.key")
    @State private var testing = false
    @State private var testResult: String?
    @State private var showingKey = false
    @Environment(\.dismiss) private var dismiss

    private var canTest: Bool {
        !apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty &&
        !settings.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker(L("ai.provider"), selection: $settings.provider) {
                        ForEach(AIProvider.allCases) { p in
                            Text(p.displayName).tag(p)
                        }
                    }
                    .onChange(of: settings.provider) { newProvider in
                        settings.baseURL = newProvider.defaultBaseURL
                        settings.model = newProvider.defaultModel
                        persist()
                    }

                    Toggle(L("ai.enable"), isOn: $settings.isEnabled)
                        .onChange(of: settings.isEnabled) { _ in persist() }
                } header: {
                    Text(L("ai.section.provider"))
                } footer: {
                    Text(L("ai.privacy.hint"))
                }

                Section(L("ai.section.credentials")) {
                    HStack {
                        if showingKey {
                            TextField(L("ai.apiKey"), text: $apiKey)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        } else {
                            SecureField(L("ai.apiKey"), text: $apiKey)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                        }
                        Button {
                            showingKey.toggle()
                        } label: {
                            Image(systemName: showingKey ? "eye.slash" : "eye")
                        }
                    }
                    .onChange(of: apiKey) { _ in
                        KeychainHelper.shared.save(apiKey, forKey: "ai.api.key")
                    }

                    TextField(L("ai.baseURL"), text: $settings.baseURL)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onChange(of: settings.baseURL) { _ in persist() }

                    if settings.provider != .deepl {
                        TextField(L("ai.model"), text: $settings.model)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .onChange(of: settings.model) { _ in persist() }
                    }
                }

                Section {
                    Button {
                        Task { await runTest() }
                    } label: {
                        HStack {
                            Label(L("ai.testConnection"), systemImage: "network")
                            Spacer()
                            if testing { ProgressView() }
                        }
                    }
                    .disabled(!canTest || testing)
                    if let result = testResult {
                        Text(result)
                            .font(.caption)
                            .foregroundColor(.secondary)
                    }
                }

                Section(L("ai.section.prompts")) {
                    PromptEditor(title: L("ai.prompt.grammar"), text: Binding(
                        get: { settings.grammarPrompt },
                        set: { settings.grammarPrompt = $0; persist() }
                    ))
                    PromptEditor(title: L("ai.prompt.word"), text: Binding(
                        get: { settings.wordPrompt },
                        set: { settings.wordPrompt = $0; persist() }
                    ))
                    PromptEditor(title: L("ai.prompt.summary"), text: Binding(
                        get: { settings.summaryPrompt },
                        set: { settings.summaryPrompt = $0; persist() }
                    ))
                }
            }
            .navigationTitle(L("ai.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(L("common.done")) {
                        persist()
                        KeychainHelper.shared.save(apiKey, forKey: "ai.api.key")
                        dismiss()
                    }
                }
            }
        }
    }

    private func persist() {
        AISettingsStore.shared.settings = settings
    }

    private func runTest() async {
        testing = true
        testResult = nil
        defer { testing = false }
        KeychainHelper.shared.save(apiKey, forKey: "ai.api.key")
        persist()
        let ok = await AIService.shared.testConnection()
        testResult = ok ? L("ai.test.ok") : (AIService.shared.errorMessage ?? L("ai.test.fail"))
    }
}

/// P1-03: Prompt 多行编辑器
private struct PromptEditor: View {
    let title: String
    @Binding var text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption).foregroundColor(.secondary)
            TextEditor(text: $text)
                .frame(minHeight: 90)
                .font(.footnote)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.gray.opacity(0.3)))
        }
        .padding(.vertical, 4)
    }
}
