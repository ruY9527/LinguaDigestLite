//
//  VoiceRecordingService.swift
//  LinguaDigestLite
//
//  P2-04: 口语跟读录音与波形回放。
//  纯 Apple 原生 AVFoundation，临时 .m4a 落本地 tmp，关闭页面即清理。
//

import AVFoundation
import Combine
import Speech

/// 跟读练习服务：TTS 示范 → 录音 → 波形 → 听原声/听自己。
@MainActor
final class VoiceRecordingService: ObservableObject {
    static let shared = VoiceRecordingService()

    @Published private(set) var isRecording = false
    @Published private(set) var isPlayingRecording = false
    @Published private(set) var isPlayingDemo = false
    @Published private(set) var waveform: [Float] = [Float](repeating: 0, count: 28)
    @Published private(set) var recordingURL: URL?
    @Published private(set) var permissionGranted = false
    @Published var errorMessage: String?
    /// P3-05: 端侧语音识别转写与逐词打分状态
    @Published private(set) var isTranscribing = false
    @Published private(set) var scoreResult: ShadowingScoreResult?
    @Published private(set) var transcriptionNotice: String?
    @Published private(set) var lastRecordingDuration: TimeInterval = 0

    private var recorder: AVAudioRecorder?
    private var player: AVAudioPlayer?
    private var meteringTimer: Timer?
    private var demoText: String?
    private var recordingStartedAt: Date?
    private let speech = SpeechService.shared

    private init() {
        permissionGranted = AVAudioSession.sharedInstance().recordPermission == .granted
    }

    // MARK: - Permission

    /// 请求麦克风权限，结果回主线程。
    func ensurePermission() async -> Bool {
        let session = AVAudioSession.sharedInstance()
        switch session.recordPermission {
        case .granted:
            permissionGranted = true
            return true
        case .denied:
            permissionGranted = false
            errorMessage = L("shadow.permissionDenied")
            return false
        case .undetermined:
            let granted = await withCheckedContinuation { continuation in
                session.requestRecordPermission { allowed in
                    continuation.resume(returning: allowed)
                }
            }
            permissionGranted = granted
            if !granted {
                errorMessage = L("shadow.permissionDenied")
            }
            return granted
        @unknown default:
            permissionGranted = false
            errorMessage = L("shadow.permissionDenied")
            return false
        }
    }

    // MARK: - Demo TTS

    /// 播放标准 TTS 示范发音（使用 SpeechService.speak 的完成回调准确复位状态）。
    func playDemo(_ text: String) {
        guard !text.isEmpty else { return }
        stopPlayback()
        demoText = text
        isPlayingDemo = true
        speech.speak(text) { [weak self] in
            Task { @MainActor in
                self?.isPlayingDemo = false
            }
        }
    }

    /// 停止示范朗读。
    func stopDemo() {
        speech.stop()
        isPlayingDemo = false
    }

    // MARK: - Recording

    /// 开始录音，返回是否成功。
    func startRecording() async -> Bool {
        guard await ensurePermission() else { return false }
        if isRecording { stopRecording() }
        stopDemo()
        stopPlayback()

        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker])
            try session.setActive(true)
        } catch {
            errorMessage = String(format: L("shadow.audioSessionFailed"), error.localizedDescription)
            return false
        }

        // 清理上一次临时录音文件，避免重复录制泄漏磁盘空间
        if let previousURL = recordingURL {
            try? FileManager.default.removeItem(at: previousURL)
            recordingURL = nil
        }

        let fileName = "shadow-\(UUID().uuidString).m4a"
        let fileURL = FileManager.default.temporaryDirectory.appendingPathComponent(fileName)
        let settings: [String: Any] = [
            AVFormatIDKey: Int(kAudioFormatMPEG4AAC),
            AVSampleRateKey: 44100.0,
            AVNumberOfChannelsKey: 1,
            AVEncoderAudioQualityKey: AVAudioQuality.medium.rawValue
        ]
        do {
            let rec = try AVAudioRecorder(url: fileURL, settings: settings)
            rec.isMeteringEnabled = true
            rec.delegate = recorderDelegate
            let ok = rec.record()
            if !ok {
                deactivateSessionIfIdle()
                errorMessage = L("shadow.recordStartFailed")
                return false
            }
            recorder = rec
            recordingURL = fileURL
            recordingStartedAt = Date()
            lastRecordingDuration = 0
            scoreResult = nil
            transcriptionNotice = nil
            isRecording = true
            waveform = [Float](repeating: 0, count: 28)
            errorMessage = nil
            startMetering()
            return true
        } catch {
            deactivateSessionIfIdle()
            errorMessage = String(format: L("shadow.recordStartFailedDetail"), error.localizedDescription)
            return false
        }
    }

    /// 停止录音。
    func stopRecording() {
        stopMetering()
        if let start = recordingStartedAt {
            lastRecordingDuration = max(0, Date().timeIntervalSince(start))
            recordingStartedAt = nil
        }
        recorder?.stop()
        recorder = nil
        isRecording = false
        deactivateSessionIfIdle()
    }

    // MARK: - P3-05: 端侧语音识别转写与打分

    /// 使用 Apple 原生 Speech 框架转写刚录制的跟读音频并进行逐词对比打分
    func transcribeAndScore(referenceText: String, localeIdentifier: String = "en-US") async {
        guard let url = recordingURL, FileManager.default.fileExists(atPath: url.path) else {
            return
        }
        isTranscribing = true
        transcriptionNotice = nil
        scoreResult = nil
        defer { isTranscribing = false }

        let authStatus = await requestSpeechAuthorization()
        guard authStatus == .authorized else {
            transcriptionNotice = L("shadow.speechPermissionDenied")
            return
        }

        let (text, failureHint) = await recognizeAudioFile(at: url, localeIdentifier: localeIdentifier)
        if let text, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            scoreResult = ShadowingScorer.score(
                referenceText: referenceText,
                recognizedText: text,
                durationSeconds: lastRecordingDuration
            )
        } else {
            transcriptionNotice = failureHint ?? L("shadow.speechUnavailable")
        }
    }

    private func requestSpeechAuthorization() async -> SFSpeechRecognizerAuthorizationStatus {
        let current = SFSpeechRecognizer.authorizationStatus()
        if current != .notDetermined {
            return current
        }
        return await withCheckedContinuation { continuation in
            SFSpeechRecognizer.requestAuthorization { status in
                continuation.resume(returning: status)
            }
        }
    }

    private func recognizeAudioFile(at url: URL, localeIdentifier: String) async -> (String?, String?) {
        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: localeIdentifier)),
              recognizer.isAvailable else {
            return (nil, L("shadow.speechUnavailable"))
        }

        let request = SFSpeechURLRecognitionRequest(url: url)
        request.shouldReportPartialResults = false
        if recognizer.supportsOnDeviceRecognition {
            request.requiresOnDeviceRecognition = true
        }

        return await withCheckedContinuation { continuation in
            let resumeLock = NSLock()
            var didResume = false
            func finish(_ value: (String?, String?)) {
                resumeLock.lock()
                defer { resumeLock.unlock() }
                guard !didResume else { return }
                didResume = true
                continuation.resume(returning: value)
            }

            let task = recognizer.recognitionTask(with: request) { result, error in
                if let result, result.isFinal {
                    finish((result.bestTranscription.formattedString, nil))
                } else if let error {
                    finish((nil, error.localizedDescription))
                }
            }
            if task == nil {
                finish((nil, L("shadow.speechUnavailable")))
            }
        }
    }

    // MARK: - Playback

    /// 听自己：播放刚录制的音频。
    func playOwnRecording() {
        if isRecording { stopRecording() }
        guard let url = recordingURL, FileManager.default.fileExists(atPath: url.path) else {
            errorMessage = L("shadow.noRecording")
            return
        }
        stopDemo()
        do {
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .default)
            try AVAudioSession.sharedInstance().setActive(true)
            let player = try AVAudioPlayer(contentsOf: url)
            player.delegate = playerDelegate
            guard player.play() else {
                deactivateSessionIfIdle()
                errorMessage = String(format: L("shadow.playFailed"), L("error.unknown"))
                return
            }
            self.player = player
            isPlayingRecording = true
            errorMessage = nil
        } catch {
            deactivateSessionIfIdle()
            errorMessage = String(format: L("shadow.playFailed"), error.localizedDescription)
        }
    }

    /// 听原声：重新播放 TTS 示范。
    func playOriginal() {
        stopPlayback()
        if let text = demoText {
            playDemo(text)
        }
    }

    func stopPlayback() {
        player?.stop()
        player = nil
        isPlayingRecording = false
        deactivateSessionIfIdle()
    }

    // MARK: - Cleanup

    /// 清理临时录音文件（关闭页面时调用）。
    func cleanup() {
        stopRecording()
        stopPlayback()
        stopDemo()
        if let url = recordingURL {
            try? FileManager.default.removeItem(at: url)
        }
        recordingURL = nil
        demoText = nil
        recordingStartedAt = nil
        lastRecordingDuration = 0
        scoreResult = nil
        transcriptionNotice = nil
        isTranscribing = false
        waveform = [Float](repeating: 0, count: 28)
    }

    // MARK: - Metering

    private func startMetering() {
        stopMetering()
        let timer = Timer(timeInterval: 0.09, repeats: true) { [weak self] _ in
            guard let self else { return }
            Task { @MainActor in
                self.recorder?.updateMeters()
                let power = self.recorder?.averagePower(forChannel: 0) ?? -160
                // -160dB..0dB → 0..1
                let level = max(0, min(1, (power + 160) / 160))
                self.waveform.append(level)
                if self.waveform.count > 28 {
                    self.waveform.removeFirst(self.waveform.count - 28)
                }
            }
        }
        RunLoop.main.add(timer, forMode: .common)
        meteringTimer = timer
    }

    private func stopMetering() {
        meteringTimer?.invalidate()
        meteringTimer = nil
    }

    private func deactivateSessionIfIdle() {
        guard !isRecording, !isPlayingRecording else { return }
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    // MARK: - Delegates

    private lazy var recorderDelegate: RecorderDelegate = RecorderDelegate { [weak self] in
        Task { @MainActor in
            self?.stopMetering()
            self?.recorder = nil
            self?.isRecording = false
            self?.deactivateSessionIfIdle()
        }
    }

    private lazy var playerDelegate: PlayerDelegate = PlayerDelegate { [weak self] in
        Task { @MainActor in
            self?.isPlayingRecording = false
            self?.deactivateSessionIfIdle()
        }
    }
}

/// AVAudioRecorder 完成回调代理。
private final class RecorderDelegate: NSObject, AVAudioRecorderDelegate {
    private let onFinish: () -> Void
    init(onFinish: @escaping () -> Void) { self.onFinish = onFinish }

    func audioRecorderDidFinishRecording(_ recorder: AVAudioRecorder, successfully flag: Bool) {
        onFinish()
    }
}

/// AVAudioPlayer 完成回调代理。
private final class PlayerDelegate: NSObject, AVAudioPlayerDelegate {
    private let onFinish: () -> Void
    init(onFinish: @escaping () -> Void) { self.onFinish = onFinish }

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        onFinish()
    }
}
