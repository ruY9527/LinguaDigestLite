//
//  SpeechService.swift
//  LinguaDigestLite
//
//  Created for LinguaDigestLite
//  语音朗读服务 - 支持全文朗读、分段朗读、高亮追踪、后台播放
//

import Foundation
import AVFoundation
import Combine
import NaturalLanguage

/// 语音朗读服务
final class SpeechService: NSObject, ObservableObject, @unchecked Sendable {
    static let shared = SpeechService()

    private let synthesizer = AVSpeechSynthesizer()
    /// 单词朗读专用合成器，持有为实例属性，避免函数返回后被 ARC 提前释放导致无声
    private let wordSynthesizer = AVSpeechSynthesizer()

    // MARK: - 状态发布
    
    /// 是否正在朗读
    @Published var isSpeaking: Bool = false
    
    /// 是否暂停
    @Published var isPaused: Bool = false
    
    /// 当前朗读的字符范围
    @Published var currentWordRange: NSRange?
    
    /// 朗读进度（0-1）
    @Published var speakingProgress: Double = 0.0
    
    /// 当前朗读的句子索引（分段朗读模式）
    @Published var currentSentenceIndex: Int = 0
    
    /// 当前朗读的句子文本
    @Published var currentSentenceText: String?
    
    /// P0-03: 当前朗读句在原文（composedText）中的 UTF-16 范围，供正文高亮与自动滚动
    @Published var currentSentenceRange: NSRange?

    /// P0-03: 单句复读模式（当前句读完自动重播）
    @Published var isRepeatCurrentSentence: Bool = false
    
    /// 总句子数
    @Published var totalSentences: Int = 0
    
    /// 朗读模式
    @Published var speakingMode: SpeakingMode = .fullText

    private var currentUtterance: AVSpeechUtterance?
    private var speakText: String?
    
    /// 分段朗读时的句子列表
    private var sentences: [String] = []
    /// P0-03: 每句在原全文中的 UTF-16 范围（与 sentences 一一对应）
    private var sentenceRanges: [NSRange] = []
    
    /// 朗读设置
    private var settings: SpeechSettings = SpeechSettings()
    
    /// 朗读完成回调
    private var onCompletion: (() -> Void)?
    
    /// 每个句子朗读完成回调（用于高亮）
    private var onSentenceComplete: ((Int) -> Void)?

    override private init() {
        super.init()
        synthesizer.delegate = self
        setupAudioSession()
        observeAudioSessionInterruptions()
    }

    /// 监听来电/Siri 音频中断与耳机拔出事件，及时暂停朗读并同步锁屏状态
    private func observeAudioSessionInterruptions() {
        NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            guard let self,
                  let userInfo = notification.userInfo,
                  let rawType = userInfo[AVAudioSessionInterruptionTypeKey] as? UInt,
                  let type = AVAudioSession.InterruptionType(rawValue: rawType) else { return }
            if type == .began, self.isSpeaking, !self.isPaused {
                self.pause()
                NowPlayingService.shared.setPlaying(false)
            }
        }

        NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            guard let self,
                  let userInfo = notification.userInfo,
                  let rawReason = userInfo[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: rawReason) else { return }
            if reason == .oldDeviceUnavailable, self.isSpeaking, !self.isPaused {
                self.pause()
                NowPlayingService.shared.setPlaying(false)
            }
        }
    }
    
    // MARK: - 音频会话设置
    
    private func setupAudioSession() {
        do {
            // 支持后台播放与锁屏 Now Playing 控制（不加 .mixWithOthers，否则系统会屏蔽锁屏/耳机线控）
            try AVAudioSession.sharedInstance().setCategory(.playback, mode: .spokenAudio, options: [.duckOthers])
            try AVAudioSession.sharedInstance().setActive(true)
        } catch {
            print("音频会话设置失败: \(error)")
        }
    }
    
    // MARK: - 朗读模式
    
    enum SpeakingMode {
        case fullText       // 全文朗读
        case sentence       // 分段朗读（按句子）
        case paragraph      // 分段朗读（按段落）
    }

    // MARK: - 朗读设置
    
    struct SpeechSettings {
        var voice: AVSpeechSynthesisVoice?
        var rate: Float = 0.5
        var pitch: Float = 1.0
        var volume: Float = 1.0
        var delayBetweenSentences: Double = 0.3  // 句子间隔（秒）
        
        /// 每次读取都跟随用户在设置页配置的语速与发音人，保证朗读实时生效
        static var `default`: SpeechSettings {
            let reading = UserSettings.shared.readingSettings
            return SpeechSettings(
                voice: SpeechService.voice(fromIdentifier: reading.voiceIdentifier),
                rate: reading.speechRate,
                pitch: 1.0,
                volume: 1.0
            )
        }
    }

    /// 按持久化 identifier 解析发音人；缺失或失效时回退到默认语音
    private static func voice(fromIdentifier identifier: String?) -> AVSpeechSynthesisVoice? {
        if let identifier, let voice = AVSpeechSynthesisVoice(identifier: identifier) {
            return voice
        }
        return defaultVoice()
    }

    // MARK: - 可用语音

    /// 获取可用的英语语音
    static func availableVoices() -> [AVSpeechSynthesisVoice] {
        let voices = AVSpeechSynthesisVoice.speechVoices()
        return voices.filter { $0.language.hasPrefix("en") }
    }

    /// 语音显示名称
    static func voiceDisplayName(_ voice: AVSpeechSynthesisVoice) -> String {
        let locale = Locale(identifier: voice.language)
        let languageName = locale.localizedString(forLanguageCode: voice.language) ?? voice.language
        return "\(languageName) - \(voice.name)"
    }

    // MARK: - 朗读控制

    /// 朗读文本（全文模式）
    func speak(_ text: String, settings: SpeechSettings? = nil, onCompletion: (() -> Void)? = nil) {
        stop()
        setupAudioSession()
        
        self.settings = settings ?? SpeechSettings.default
        self.onCompletion = onCompletion
        self.speakingMode = .fullText
        self.speakText = text

        let utterance = AVSpeechUtterance(string: text)
        utterance.voice = self.settings.voice ?? AVSpeechSynthesisVoice(language: "en-US")
        utterance.rate = self.settings.rate
        utterance.pitchMultiplier = self.settings.pitch
        utterance.volume = self.settings.volume
        utterance.preUtteranceDelay = 0

        currentUtterance = utterance
        synthesizer.speak(utterance)
    }

    /// 分段朗读（按句子）
    func speakBySentences(_ text: String, settings: SpeechSettings? = nil, onSentenceComplete: ((Int) -> Void)? = nil, onCompletion: (() -> Void)? = nil) {
        stop()
        setupAudioSession()
        
        self.settings = settings ?? SpeechSettings.default
        self.onSentenceComplete = onSentenceComplete
        self.onCompletion = onCompletion
        self.speakingMode = .sentence
        self.speakText = text
        
        // P0-03: 使用 NLP 分割句子，同时保存每句在原文中的 UTF-16 范围
        let tokenizer = NLTokenizer(unit: .sentence)
        tokenizer.string = text

        sentences = []
        sentenceRanges = []
        tokenizer.enumerateTokens(in: text.startIndex..<text.endIndex) { range, _ in
            let sentence = String(text[range])
            sentences.append(sentence)
            // String.Range<String.Index> → NSRange（UTF-16 偏移），与正文 attributedText 对齐
            sentenceRanges.append(NSRange(range, in: text))
            return true
        }

        totalSentences = sentences.count
        currentSentenceIndex = 0
        
        if !sentences.isEmpty {
            speakSentenceAtIndex(0)
        }
    }
    
    /// 朗读指定句子
    private func speakSentenceAtIndex(_ index: Int) {
        guard index < sentences.count else {
            // 所有句子朗读完成
            finishSpeaking()
            return
        }
        
        currentSentenceIndex = index
        currentSentenceText = sentences[index]
        // P0-03: 发布当前句范围，驱动正文高亮与自动滚动
        if index < sentenceRanges.count {
            currentSentenceRange = sentenceRanges[index]
        } else {
            currentSentenceRange = nil
        }

        // P0-03: 每次朗读都读取最新设置，实时调速生效
        let utterance = AVSpeechUtterance(string: sentences[index])
        utterance.voice = settings.voice ?? AVSpeechSynthesisVoice(language: "en-US")
        utterance.rate = settings.rate
        utterance.pitchMultiplier = settings.pitch
        utterance.volume = settings.volume
        utterance.preUtteranceDelay = index == 0 ? 0 : settings.delayBetweenSentences
        
        currentUtterance = utterance
        synthesizer.speak(utterance)
    }
    
    /// 仅停止当前发音，不清空句子列表与回调——供上下句切换使用
    private func stopCurrentUtteranceOnly() {
        synthesizer.stopSpeaking(at: .immediate)
        currentUtterance = nil
    }

    /// 朗读下一句
    func speakNextSentence() {
        guard speakingMode == .sentence, currentSentenceIndex < sentences.count - 1 else { return }
        stopCurrentUtteranceOnly()
        speakSentenceAtIndex(currentSentenceIndex + 1)
    }
    
    /// 朗读上一句
    func speakPreviousSentence() {
        guard speakingMode == .sentence, currentSentenceIndex > 0 else { return }
        stopCurrentUtteranceOnly()
        speakSentenceAtIndex(currentSentenceIndex - 1)
    }
    
    /// 从指定句子开始朗读
    func speakFromSentence(_ index: Int) {
        guard speakingMode == .sentence, index >= 0, index < sentences.count else { return }
        stopCurrentUtteranceOnly()
        speakSentenceAtIndex(index)
    }

    /// P0-03: 把正文中的字符偏移换算为朗读句索引（用于长按「从此处朗读」）
    func sentenceIndex(forCharacterOffset offset: Int) -> Int {
        guard !sentenceRanges.isEmpty else { return 0 }
        for (index, range) in sentenceRanges.enumerated() {
            if offset >= range.location && offset < range.location + range.length {
                return index
            }
            if offset < range.location {
                return max(0, index - 1)
            }
        }
        return sentenceRanges.count - 1
    }

    /// P0-03: 切换单句复读模式
    func setRepeatCurrentSentence(_ enabled: Bool) {
        isRepeatCurrentSentence = enabled
    }

    /// P0-03: 实时调整语速（写入 UserSettings 并同步当前会话，下一句或重播当前句生效）
    func updateSpeechRate(_ rate: Float) {
        var reading = UserSettings.shared.readingSettings
        reading.speechRate = rate
        UserSettings.shared.readingSettings = reading
        // 同步到当前朗读会话，使下一句 speakSentenceAtIndex 立即采用新语速
        settings.rate = rate
    }

    /// P0-03: 重播当前句（切换语速后立即可听到效果）
    func replayCurrentSentence() {
        guard speakingMode == .sentence, currentSentenceIndex < sentences.count else { return }
        stopCurrentUtteranceOnly()
        speakSentenceAtIndex(currentSentenceIndex)
    }

    /// 朗读完成处理
    private func finishSpeaking() {
        DispatchQueue.main.async {
            self.isSpeaking = false
            self.isPaused = false
            self.speakingProgress = 1.0
            self.currentWordRange = nil
            self.currentSentenceText = nil
            self.currentSentenceRange = nil

            if let completion = self.onCompletion {
                completion()
            }
        }
    }

    /// 朗读文本段落
    func speakParagraph(_ text: String, settings: SpeechSettings? = nil) {
        speak(text, settings: settings)
    }

    /// 朗读单词（用于查词）
    func speakWord(_ word: String, voice: AVSpeechSynthesisVoice? = nil, rate: Float = 0.4) {
        // 单词朗读不影响当前朗读状态
        let utterance = AVSpeechUtterance(string: word)
        utterance.voice = voice ?? settings.voice ?? SpeechService.defaultVoice()
        utterance.rate = rate
        utterance.pitchMultiplier = 1.0

        // 使用持有为实例属性的专用合成器，避免函数返回后被 ARC 释放导致无声。
        // 该合成器未设置 delegate，其回调不会污染主朗读状态。
        wordSynthesizer.stopSpeaking(at: .immediate)
        wordSynthesizer.speak(utterance)
    }

    /// 停止朗读
    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        currentUtterance = nil
        isSpeaking = false
        isPaused = false
        currentWordRange = nil
        speakingProgress = 0.0
        currentSentenceIndex = 0
        currentSentenceText = nil
        currentSentenceRange = nil
        totalSentences = 0
        sentences = []
        sentenceRanges = []
        isRepeatCurrentSentence = false
        onCompletion = nil
        onSentenceComplete = nil
    }

    /// 暂停朗读
    func pause() {
        synthesizer.pauseSpeaking(at: .word)
        isPaused = true
    }

    /// 继续朗读
    func resume() {
        synthesizer.continueSpeaking()
        isPaused = false
    }

    // MARK: - 语音设置

    /// 获取默认语音（P0-08: 安全回退，不再强制解包）
    static func defaultVoice() -> AVSpeechSynthesisVoice? {
        return AVSpeechSynthesisVoice(language: "en-US")
            ?? AVSpeechSynthesisVoice(language: "en-GB")
            ?? AVSpeechSynthesisVoice.speechVoices().first
    }

    /// 获取语音选项列表
    static func voiceOptions() -> [(name: String, voice: AVSpeechSynthesisVoice?)] {
        let voices = availableVoices()
        var options: [(name: String, voice: AVSpeechSynthesisVoice?)] = []

        // P2-03: 常用选项名称统一走本地化
        options.append((L("voice.americanDefault"), AVSpeechSynthesisVoice(language: "en-US")))
        options.append((L("voice.british"), AVSpeechSynthesisVoice(language: "en-GB")))
        options.append((L("voice.australian"), AVSpeechSynthesisVoice(language: "en-AU")))
        options.append((L("voice.irish"), AVSpeechSynthesisVoice(language: "en-IE")))
        options.append((L("voice.southAfrican"), AVSpeechSynthesisVoice(language: "en-ZA")))

        // 添加系统其他可用语音
        for voice in voices {
            let name = voiceDisplayName(voice)
            if !options.contains(where: { $0.name == name }) {
                options.append((name, voice))
            }
        }

        return options
    }
    
    /// 获取特定语言的语音标识符
    static func voiceIdentifier(forLocale locale: String) -> String? {
        AVSpeechSynthesisVoice(language: locale)?.identifier
    }
    
    /// 速度描述（P2-03: 本地化）
    static func rateDescription(_ rate: Float) -> String {
        if rate < 0.35 {
            return L("speech.rate.verySlow")
        } else if rate < 0.45 {
            return L("speech.rate.slow")
        } else if rate < 0.55 {
            return L("speech.rate.normal")
        } else if rate < 0.65 {
            return L("speech.rate.fast")
        } else {
            return L("speech.rate.veryFast")
        }
    }
}

// MARK: - AVSpeechSynthesizerDelegate

extension SpeechService: AVSpeechSynthesizerDelegate {
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didStart utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            guard utterance === self.currentUtterance else { return }
            self.isSpeaking = true
            self.isPaused = false
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            guard utterance === self.currentUtterance else { return }
            // P0-03: 单句复读模式——当前句读完重播本句，不前进
            if self.speakingMode == .sentence && self.isRepeatCurrentSentence {
                if let callback = self.onSentenceComplete {
                    callback(self.currentSentenceIndex)
                }
                self.speakSentenceAtIndex(self.currentSentenceIndex)
                return
            }
            // 分段朗读模式：继续下一个句子
            if self.speakingMode == .sentence && self.currentSentenceIndex < self.sentences.count - 1 {
                // 回调当前句子完成
                if let callback = self.onSentenceComplete {
                    callback(self.currentSentenceIndex)
                }
                
                // 更新进度
                self.speakingProgress = Double(self.currentSentenceIndex + 1) / Double(self.totalSentences)
                
                // 朗读下一句
                self.speakSentenceAtIndex(self.currentSentenceIndex + 1)
            } else {
                // 全文朗读完成或分段朗读全部完成
                self.isSpeaking = false
                self.isPaused = false
                self.currentWordRange = nil
                self.currentSentenceText = nil
                self.currentSentenceRange = nil
                self.speakingProgress = 1.0
                
                // 分段朗读最后一句完成回调
                if self.speakingMode == .sentence, let callback = self.onSentenceComplete {
                    callback(self.currentSentenceIndex)
                }
                
                if let completion = self.onCompletion {
                    completion()
                }
            }
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didPause utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            guard utterance === self.currentUtterance else { return }
            self.isPaused = true
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didContinue utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            guard utterance === self.currentUtterance else { return }
            self.isPaused = false
            self.isSpeaking = true
        }
    }

    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, willSpeakRangeOfSpeechString characterRange: NSRange, utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            guard utterance === self.currentUtterance else { return }
            self.currentWordRange = characterRange

            // P0-08: 所有分母加 max(_, 1) 保护，杜绝 0 分母产出 NaN/inf
            // 计算进度（全文模式）
            if self.speakingMode == .fullText, let text = self.speakText {
                let total = max(text.utf16.count, 1)
                self.speakingProgress = Double(characterRange.location + characterRange.length) / Double(total)
            }

            // 分段模式：进度基于句子索引
            if self.speakingMode == .sentence {
                let totalSentences = max(self.totalSentences, 1)
                let sentenceProgress = Double(self.currentSentenceIndex) / Double(totalSentences)
                let sentenceLength = max(self.currentSentenceText?.utf16.count ?? 0, 1)
                let intraProgress = Double(characterRange.location + characterRange.length) / Double(sentenceLength)
                self.speakingProgress = min(1.0, sentenceProgress + intraProgress / Double(totalSentences))
            }
        }
    }
    
    func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didCancel utterance: AVSpeechUtterance) {
        DispatchQueue.main.async {
            // 只处理当前 utterance 的取消事件，旧朗读被 stop 后的 didCancel 不得污染新朗读
            guard utterance === self.currentUtterance else { return }
            self.isSpeaking = false
            self.isPaused = false
            self.currentWordRange = nil
        }
    }
}
