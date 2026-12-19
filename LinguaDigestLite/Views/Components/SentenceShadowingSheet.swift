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
            ScrollView {
                VStack(spacing: 20) {
                    // 原句（打分后展示逐词红绿标注，点击红词可单字示范发音）
                    if let result = recording.scoreResult {
                        scoredSentenceCard(result)
                    } else {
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
                    }

                    // P3-05: 转写进度或优雅降级提示
                    if recording.isTranscribing {
                        HStack(spacing: 8) {
                            ProgressView()
                            Text(L("shadow.scoring"))
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    } else if let notice = recording.transcriptionNotice {
                        Text(notice)
                            .font(.caption)
                            .foregroundColor(.secondary)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal)
                    }

                    // 波形
                    waveformView
                        .frame(height: 70)
                        .padding(.horizontal)

                    // 状态提示
                    Text(statusText)
                        .font(.subheadline)
                        .foregroundColor(.secondary)

                    // 控制按钮
                    controlRow
                        .padding(.horizontal)
                }
                .padding(.vertical)
            }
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
        .presentationDetents([.medium, .large])
        .onDisappear {
            recording.cleanup()
        }
    }

    // MARK: - P3-05: 逐词评分结果卡片

    private func scoredSentenceCard(_ result: ShadowingScoreResult) -> some View {
        let scoreColor: Color = result.accuracyScore >= 80 ? .green : (result.accuracyScore >= 60 ? .orange : .red)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                HStack(spacing: 6) {
                    Text("\(result.accuracyScore)%")
                        .font(.title2.bold())
                        .foregroundColor(scoreColor)
                    Text(L("shadow.score.accuracy"))
                        .font(.caption)
                        .foregroundColor(.secondary)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(scoreColor.opacity(0.14))
                .cornerRadius(8)

                if result.estimatedWPM > 0 {
                    Label("\(result.estimatedWPM) WPM", systemImage: "speedometer")
                        .font(.caption.weight(.medium))
                        .foregroundColor(.blue)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 6)
                        .background(Color.blue.opacity(0.12))
                        .cornerRadius(8)
                }

                Spacer()

                Text("\(result.matchedCount)/\(result.totalCount)")
                    .font(.caption.monospacedDigit())
                    .foregroundColor(.secondary)
            }

            ShadowingWordWrapView(diffs: result.wordDiffs) { missedWord in
                SpeechService.shared.speakWord(missedWord)
            }

            Text(L("shadow.score.tapMissedHint"))
                .font(.caption2)
                .foregroundColor(.secondary)
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(.secondarySystemBackground))
        .cornerRadius(12)
        .padding(.horizontal)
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
                        await recording.transcribeAndScore(referenceText: sentence)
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

/// P3-05: 逐词流式换行布局（绿色=读准，红色下划线=漏读，点击红词示范发音）
private struct ShadowingWordWrapView: View {
    let diffs: [ShadowingWordDiff]
    let onTapWord: (String) -> Void

    private let columns = [GridItem(.adaptive(minimum: 56), spacing: 6, alignment: .leading)]

    var body: some View {
        LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
            ForEach(diffs) { diff in
                Button {
                    onTapWord(diff.normalizedWord.isEmpty ? diff.displayWord : diff.normalizedWord)
                } label: {
                    Text(diff.displayWord)
                        .font(.subheadline.weight(diff.isMatched ? .regular : .semibold))
                        .foregroundColor(diff.isMatched ? .green : .red)
                        .underline(!diff.isMatched, color: .red)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background((diff.isMatched ? Color.green : Color.red).opacity(0.1))
                        .cornerRadius(6)
                }
                .buttonStyle(.plain)
            }
        }
    }
}
