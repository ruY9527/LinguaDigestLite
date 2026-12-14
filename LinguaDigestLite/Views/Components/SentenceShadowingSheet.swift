//
//  SentenceShadowingSheet.swift
//  LinguaDigestLite
//
//  P2-04: 跟读练习弹窗——标准 TTS 示范 → 录音 → 波形 → 听原声/听自己。
//

import SwiftUI

/// 单句跟读练习 Sheet。传入要练习的英文句子。
struct SentenceShadowingSheet: View {
    let sentence: String
    @ObservedObject private var recording: VoiceRecordingService
    @Environment(\.dismiss) private var dismiss

    @MainActor
    init(sentence: String) {
        self.sentence = sentence
        self._recording = ObservedObject(wrappedValue: VoiceRecordingService.shared)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 24) {
                // 原句
                Text(sentence)
                    .font(.title3)
                    .fontWeight(.medium)
                    .foregroundColor(.primary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding()
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemBackground))
                    .cornerRadius(12)
                    .padding(.horizontal)

                Spacer()

                // 波形
                waveformView
                    .frame(height: 80)
                    .padding(.horizontal)

                // 状态提示
                Text(statusText)
                    .font(.subheadline)
                    .foregroundColor(.secondary)

                // 控制按钮
                controlRow
                    .padding(.horizontal)

                Spacer()
            }
            .padding(.vertical)
            .navigationTitle(L("shadow.title"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(L("common.done")) {
                        recording.cleanup()
                        dismiss()
                    }
                }
            }
            .alert(L("shadow.error.title"), isPresented: Binding(
                get: { recording.errorMessage != nil },
                set: { if !$0 { recording.errorMessage = nil } }
            )) {
                Button(L("common.ok"), role: .cancel) { }
            } message: {
                Text(recording.errorMessage ?? "")
            }
        }
        .presentationDetents([.medium])
        .onDisappear {
            recording.cleanup()
        }
    }

    // MARK: - Subviews

    private var waveformView: some View {
        HStack(alignment: .center, spacing: 4) {
            ForEach(recording.waveform.indices, id: \.self) { index in
                Capsule()
                    .fill(recording.isRecording ? Color.accentColor : Color.secondary.opacity(0.5))
                    .frame(width: 4, height: max(4, CGFloat(recording.waveform[index]) * 70))
            }
        }
        .frame(maxWidth: .infinity)
        .animation(.easeOut(duration: 0.08), value: recording.waveform)
    }

    private var controlRow: some View {
        HStack(spacing: 20) {
            // 听原声（传入当前句子触发 TTS 示范）
            Button {
                recording.playDemo(sentence)
            } label: {
                VStack(spacing: 6) {
                    Image(systemName: recording.isPlayingDemo ? "speaker.wave.3.fill" : "speaker.wave.2")
                        .font(.title2)
                    Text(L("shadow.playOriginal"))
                        .font(.caption)
                }
                .frame(maxWidth: .infinity)
                .foregroundColor(recording.isPlayingDemo ? .accentColor : .primary)
            }
            .buttonStyle(.plain)
            .disabled(recording.isRecording)

            // 录音 / 停止
            Button {
                Task {
                    if recording.isRecording {
                        recording.stopRecording()
                    } else {
                        _ = await recording.startRecording()
                    }
                }
            } label: {
                VStack(spacing: 6) {
                    Image(systemName: recording.isRecording ? "stop.circle.fill" : "mic.circle.fill")
                        .font(.system(size: 40))
                        .foregroundColor(recording.isRecording ? .red : .accentColor)
                    Text(recording.isRecording ? L("shadow.stop") : L("shadow.record"))
                        .font(.caption)
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(.plain)

            // 听自己
            Button {
                recording.playOwnRecording()
            } label: {
                VStack(spacing: 6) {
                    Image(systemName: recording.isPlayingRecording ? "waveform" : "play.circle")
                        .font(.title2)
                    Text(L("shadow.playOwn"))
                        .font(.caption)
                }
                .frame(maxWidth: .infinity)
                .foregroundColor(recording.isPlayingRecording ? .accentColor : .primary)
            }
            .buttonStyle(.plain)
            .disabled(recording.isRecording || recording.recordingURL == nil)
        }
    }

    private var statusText: String {
        if recording.isRecording {
            return L("shadow.recording")
        }
        if recording.recordingURL != nil {
            return L("shadow.readyToPlay")
        }
        return L("shadow.hint")
    }
}
