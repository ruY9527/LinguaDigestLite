//
//  VoicePickerView.swift
//  LinguaDigestLite
//
//  Extracted from SettingsView.swift
//

import SwiftUI

/// 语音选择视图
struct VoicePickerView: View {
    @ObservedObject private var userSettings = UserSettings.shared

    let voices = SpeechService.voiceOptions()

    /// 当前持久化的发音人 identifier（未设置时视为默认美式英语）
    private var selectedIdentifier: String? {
        userSettings.readingSettings.voiceIdentifier
    }

    var body: some View {
        List {
            ForEach(0..<voices.count, id: \.self) { index in
                Button {
                    // 持久化用户选择的发音人，重启后仍保持
                    userSettings.readingSettings.voiceIdentifier = voices[index].voice?.identifier
                } label: {
                    HStack {
                        Text(voices[index].name)

                        Spacer()

                        if voices[index].voice?.identifier == selectedIdentifier {
                            Image(systemName: "checkmark")
                                .foregroundColor(.blue)
                        }

                        // 试听按钮
                        Button {
                            SpeechService.shared.speakWord("Hello", voice: voices[index].voice)
                        } label: {
                            Image(systemName: "speaker.wave.3")
                                .foregroundColor(.blue)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .navigationTitle(L("nav.selectVoice"))
    }
}
