// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import AVFoundation
import Combine
import UniformTypeIdentifiers

/// One user-selected local file can play at a time across all windows.
@MainActor
final class SkinMusic: ObservableObject {
    @Published private(set) var playing: String?
    @Published private(set) var loading = false
    @Published private var playbackIssue: PlaybackIssue?
    var errorMessage: String? { playbackIssue?.message }
    @Published private var custom: [String: URL] = [:]

    private let defaults: UserDefaults
    // A desktop test can inject an output muted before its first sample.
    var makePlayer: @MainActor () -> AVPlayer
    private var player: AVPlayer?
    private var playback: Task<Void, Never>?
    private(set) var owner: UUID?
    private var namespace = "default"
    private func key(_ id: String) -> String { "appearance.skins." + namespace + ".music." + id }

    init(defaults: UserDefaults, makePlayer: @escaping @MainActor () -> AVPlayer = { AVPlayer() }) {
        self.defaults = defaults
        self.makePlayer = makePlayer
        useNamespace("default")
    }

    func useNamespace(_ id: String) {
        stop()
        namespace = id
        custom.removeAll()
        for track in SkinTrack.all {
            let id = track.id
            if let url = defaults.url(forKey: key(id)), Self.isFileURL(url) { custom[id] = url }
        }
    }

    func customName(_ id: String) -> String? { custom[id]?.lastPathComponent }
    func name(_ id: String) -> String {
        customName(id) ?? L("未选择音乐", "No music selected")
    }

    private static func isFileURL(_ url: URL) -> Bool {
        url.isFileURL && (url.host?.isEmpty != false || url.host?.lowercased() == "localhost")
    }

    // Preferences keep only file locations. Recheck on click in case the file
    // moved, was replaced, or is no longer downloaded on this Mac.
    private static func readable(_ url: URL) -> Bool {
        guard isFileURL(url),
              let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .volumeIsLocalKey,
                                                            .ubiquitousItemDownloadingStatusKey]),
              info.isRegularFile == true, info.volumeIsLocal == true,
              info.ubiquitousItemDownloadingStatus != .notDownloaded,
              let audio = try? AVAudioPlayer(contentsOf: url) else { return false }
        return audio.duration.isFinite && audio.duration > 0
    }

    func choose(_ id: String) {
        guard SkinTrack.track(id) != nil else { return }
        stop()
        let panel = NSOpenPanel()
        panel.title = L("选择本地音乐", "Choose Audio File")
        panel.message = L("点击贴纸时播放开头最多 15 秒。请把本机音乐文件保留在原位置。", "Clicking the sticker plays up to the first 15 seconds. Keep the audio file on this Mac in its original location.")
        panel.allowedContentTypes = [.audio]
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.prompt = L("选用", "Choose")
        guard panel.runModal() == .OK, let url = panel.url, url.isFileURL else { return }
        setCustom(url, for: id)
    }

    @discardableResult
    func setCustom(_ url: URL, for id: String) -> Bool {
        guard SkinTrack.track(id) != nil else { return false }
        guard Self.readable(url) else {
            playbackIssue = .unreadable
            return false
        }
        if playing == id || playing == nil { stop() }
        defaults.set(url, forKey: key(id))
        custom[id] = url
        return true
    }

    func reset(_ id: String) {
        guard custom[id] != nil else { return }
        if playing == id || playing == nil { stop() }
        defaults.removeObject(forKey: key(id))
        custom[id] = nil
    }

    func play(_ id: String, from source: UUID) {
        stop()
        guard let url = custom[id] else { return }
        owner = source
        guard Self.readable(url) else {
            playbackIssue = .local
            return
        }
        let output = makePlayer()
        player = output
        playing = id
        loading = true
        let asset = AVURLAsset(url: url, options: [
            AVURLAssetReferenceRestrictionsKey: AVAssetReferenceRestrictions.forbidAll.rawValue
        ])
        let item = AVPlayerItem(asset: asset)
        output.volume = 0
        output.replaceCurrentItem(with: item)
        playback = Task { [weak self] in
            do {
                let deadline = ContinuousClock.now + .seconds(12)
                while item.status == .unknown && ContinuousClock.now < deadline {
                    try await Task.sleep(for: .milliseconds(60))
                }
                guard !Task.isCancelled, self?.player === output else { return }
                guard item.status == .readyToPlay else { throw PlaybackError.unavailable }
                let length = item.duration.seconds
                guard length.isFinite, length > 0 else { throw PlaybackError.unavailable }
                let end = min(length, 15)
                let fade = length > 15 ? 0.55 : 0.16
                // Enforce the cutoff in the audio pipeline even when the main run loop is busy.
                item.forwardPlaybackEndTime = CMTime(seconds: end, preferredTimescale: 44100)
                output.play()
                var lastPosition = 0.0
                var lastAdvance = ContinuousClock.now
                while !Task.isCancelled && self?.player === output {
                    let position = output.currentTime().seconds
                    guard item.status != .failed, position.isFinite else { throw PlaybackError.unavailable }
                    if position >= end - 0.008 { self?.finish(); return }
                    if position > lastPosition {
                        if self?.loading == true { self?.loading = false }
                        lastPosition = position
                        lastAdvance = .now
                    } else if ContinuousClock.now - lastAdvance > .seconds(10) {
                        throw PlaybackError.unavailable
                    }
                    let envelope = max(0, min(1, position / 0.13, (end - position) / fade))
                    let volume = 0.38 * Float(envelope)
                    if output.volume != volume { output.volume = volume }
                    try await Task.sleep(for: .milliseconds(envelope < 1 ? 20 : 100))
                }
            } catch {
                guard !Task.isCancelled, self?.player === output else { return }
                self?.finish(error: .local)
            }
        }
    }

    private enum PlaybackError: Error { case unavailable }

    private enum PlaybackIssue {
        case unreadable, local

        var message: String {
            switch self {
            case .unreadable:
                return L("无法读取这首音乐，已保留原来的选择。请试试 MP3 或 M4A 文件。",
                         "Robin couldn’t read this file and kept your previous choice. Try an MP3 or M4A file.")
            case .local:
                return L("无法播放本机音乐，请在皮肤设置中重新选择或恢复静音。",
                         "Can’t play this file. Choose another file or clear the music under Skins.")
            }
        }
    }

    func stop() { finish() }

    private func finish(error: PlaybackIssue? = nil) {
        playback?.cancel()
        playback = nil
        player?.pause()
        player?.replaceCurrentItem(with: nil)
        player = nil
        if playing != nil { playing = nil }
        if loading { loading = false }
        if error == nil { owner = nil }
        if playbackIssue != error { playbackIssue = error }
    }
}
