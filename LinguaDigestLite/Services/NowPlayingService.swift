//
//  NowPlayingService.swift
//  LinguaDigestLite
//
//  P0-03: 锁屏/控制中心媒体信息与耳机线控（基于 MediaPlayer）
//

import Foundation
import MediaPlayer

/// 锁屏与控制中心的朗读信息与远程控制（单例）。
/// 只负责系统媒体层，不持有朗读状态；所有操作主 App 侧可独立编译，
/// 后台音频能力已在 Info.plist 的 UIBackgroundModes 中声明（audio）。
final class NowPlayingService {
    static let shared = NowPlayingService()

    private let speech = SpeechService.shared
    private var commandsRegistered = false

    private init() {}

    // MARK: - 生命周期

    /// 朗读开始时注册远程控制命令并写入初始媒体信息
    func start(title: String, sourceName: String?) {
        registerCommandsIfNeeded()
        update(title: title, sourceName: sourceName, sentenceIndex: 0, total: 0)
        MPNowPlayingInfoCenter.default().playbackState = .playing
    }

    /// 朗读暂停/继续时同步播放状态
    func setPlaying(_ playing: Bool) {
        MPNowPlayingInfoCenter.default().playbackState = playing ? .playing : .paused
    }

    /// 朗读切句时刷新媒体信息
    func update(title: String, sourceName: String?, sentenceIndex: Int, total: Int) {
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: title,
            MPMediaItemPropertyMediaType: MPMediaType.anyAudio.rawValue,
            MPNowPlayingInfoPropertyPlaybackRate: 1.0
        ]
        if let sourceName, !sourceName.isEmpty {
            info[MPMediaItemPropertyArtist] = sourceName
        }
        if total > 0 {
            let elapsed = Double(max(0, sentenceIndex))
            let duration = Double(total)
            info[MPNowPlayingInfoPropertyElapsedPlaybackTime] = elapsed
            info[MPMediaItemPropertyPlaybackDuration] = duration
            info[MPNowPlayingInfoPropertyPlaybackProgress] = max(0, min(1, elapsed / max(duration, 1)))
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    /// 停止朗读时清理锁屏信息
    func stop() {
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
        MPNowPlayingInfoCenter.default().playbackState = .stopped
    }

    // MARK: - 远程控制命令

    private func registerCommandsIfNeeded() {
        guard !commandsRegistered else { return }
        commandsRegistered = true
        let center = MPRemoteCommandCenter.shared()

        center.playCommand.addTarget { [weak self] _ in
            guard let self, self.speech.isSpeaking else { return .commandFailed }
            self.speech.resume()
            self.setPlaying(true)
            return .success
        }
        center.pauseCommand.addTarget { [weak self] _ in
            guard let self, self.speech.isSpeaking else { return .commandFailed }
            self.speech.pause()
            self.setPlaying(false)
            return .success
        }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in
            guard let self, self.speech.isSpeaking else { return .commandFailed }
            if self.speech.isPaused {
                self.speech.resume()
                self.setPlaying(true)
            } else {
                self.speech.pause()
                self.setPlaying(false)
            }
            return .success
        }
        center.nextTrackCommand.addTarget { [weak self] _ in
            guard let self, self.speech.isSpeaking else { return .commandFailed }
            self.speech.speakNextSentence()
            return .success
        }
        center.previousTrackCommand.addTarget { [weak self] _ in
            guard let self, self.speech.isSpeaking else { return .commandFailed }
            self.speech.speakPreviousSentence()
            return .success
        }
    }
}
