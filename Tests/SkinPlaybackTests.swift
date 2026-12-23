// SPDX-License-Identifier: GPL-3.0-only
import AVFoundation
import Foundation

@main @MainActor
struct SkinPlaybackTests {
    private static func wait(_ seconds: Double, for ready: () -> Bool) async -> Bool {
        let end = ContinuousClock.now + .seconds(seconds)
        while !ready(), ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(35)) }
        return ready()
    }

    // No recording, input device, or bundled music is needed. The optional
    // destination supplies the same short synthetic file to desktop UI tests.
    private static func writeTone(_ url: URL, seconds: Int) throws {
        let rate = 16_000
        let format = AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 1)!
        let frames = AVAudioFrameCount(seconds * rate)
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: frames)!
        buffer.frameLength = frames
        let samples = buffer.floatChannelData![0]
        for i in 0..<Int(frames) {
            samples[i] = 0.005 * Float(sin(2 * .pi * 440 * Double(i) / Double(rate)))
        }
        let audio = try AVAudioFile(forWriting: url, settings: format.settings)
        try audio.write(from: buffer)
    }

    static func main() async throws {
        setbuf(stdout, nil)
        let suite = "local.Robin.music-test." + UUID().uuidString
        let defaults = UserDefaults(suiteName: suite)!
        let manager = FileManager.default
        let directory = manager.temporaryDirectory.appendingPathComponent(suite, isDirectory: true)
        try manager.createDirectory(at: directory, withIntermediateDirectories: false)
        defer {
            defaults.removePersistentDomain(forName: suite)
            try? manager.removeItem(at: directory)
        }
        let short = directory.appendingPathComponent("tone.wav")
        let long = directory.appendingPathComponent("音乐 16.wav")
        let missing = directory.appendingPathComponent("missing.wav")
        let invalid = directory.appendingPathComponent("invalid.wav")
        try writeTone(short, seconds: 3)
        try writeTone(long, seconds: 16)
        try Data("not audio".utf8).write(to: invalid)
        if let export = CommandLine.arguments.dropFirst().first {
            try manager.copyItem(at: short, to: URL(fileURLWithPath: export))
        }

        var output: AVPlayer?
        let factory = {
            let player = AVPlayer()
            player.isMuted = true
            output = player
            return player
        }
        let tracks = SkinTrack.all
        let owner = UUID()
        // Preserve old local choices, ignore the former playlist setting and
        // never create a player for a sticker without a local assignment.
        defaults.set(true, forKey: "appearance.skins.originals")
        defaults.set(short, forKey: "appearance.skins.default.music.cat")
        defaults.set(long, forKey: "appearance.skins.default.music.stocking")
        let previous = SkinMusic(defaults: defaults, makePlayer: factory)
        precondition(previous.customName("cat") == short.lastPathComponent)
        precondition(previous.customName("stocking") == long.lastPathComponent)
        previous.useNamespace("other")
        precondition(previous.customName("cat") == nil && previous.customName("stocking") == nil)
        previous.useNamespace("default")
        precondition(previous.customName("cat") == short.lastPathComponent)
        previous.reset("cat")
        precondition(previous.customName("stocking") == long.lastPathComponent)
        previous.reset("stocking")
        let music = SkinMusic(defaults: defaults, makePlayer: factory)
        for track in tracks {
            music.play(track.id, from: owner)
            precondition(output == nil && music.playing == nil && music.owner == nil)
            precondition(music.customName(track.id) == nil && !music.loading && music.errorMessage == nil)
        }
        AppLanguage.select(.english, defaults: defaults)
        precondition(music.name("cat") == "No music selected")
        AppLanguage.select(.chinese, defaults: defaults)
        precondition(music.name("cat") == "未选择音乐")
        print("PASS legacy settings, silent launch and unassigned stickers without opening any player")

        precondition(!music.setCustom(short, for: "unknown"))
        for track in tracks {
            precondition(music.customName(track.id) == nil)
            precondition(music.setCustom(short, for: track.id))
            for rejected in [missing, invalid, directory, URL(string: "data:audio/wav;base64,")!] {
                precondition(!music.setCustom(rejected, for: track.id))
                precondition(music.name(track.id) == short.lastPathComponent && music.errorMessage != nil)
            }
        }
        let restored = SkinMusic(defaults: defaults, makePlayer: factory)
        for (index, track) in tracks.enumerated() {
            let id = track.id
            precondition(restored.customName(id) == short.lastPathComponent)
            restored.play(id, from: owner)
            guard let player = output, let asset = player.currentItem?.asset as? AVURLAsset else {
                fatalError("No player created for \(id)")
            }
            precondition(player.isMuted && restored.owner == owner && restored.playing == id)
            precondition(asset.url.resolvingSymlinksInPath().path == short.resolvingSymlinksInPath().path)
            precondition(asset.referenceRestrictions == .forbidAll)
            let started = await wait(5) { !restored.loading && player.currentTime().seconds > 0.2 }
            precondition(started && restored.playing == id && restored.errorMessage == nil)
            precondition(abs(player.currentItem!.forwardPlaybackEndTime.seconds - 3) < 0.02)
            restored.reset(id)
            precondition(restored.playing == nil && player.currentItem == nil && restored.owner == nil)
            let reopened = SkinMusic(defaults: defaults, makePlayer: factory)
            for (otherIndex, other) in tracks.enumerated() {
                let expected = otherIndex <= index ? nil : short.lastPathComponent
                precondition(reopened.customName(other.id) == expected && restored.customName(other.id) == expected)
            }
        }
        precondition(manager.fileExists(atPath: short.path))
        print("PASS nine independent local files, muted playback, invalid choices and persistent clears")

        precondition(restored.setCustom(short, for: "robin"))
        precondition(restored.setCustom(long, for: "cat"))
        restored.play("robin", from: owner)
        let first = output!
        restored.play("cat", from: UUID())
        precondition(first.currentItem == nil && output !== first && restored.owner != owner)
        let player = output!
        let playing = await wait(5) { !restored.loading && player.currentTime().seconds > 0.3 }
        precondition(playing && player.isMuted && abs(player.volume - 0.38) < 0.01)
        precondition(player.currentItem?.forwardPlaybackEndTime.seconds == 15)
        let sought = await player.seek(to: CMTime(seconds: 14.25, preferredTimescale: 44100),
                                       toleranceBefore: .zero, toleranceAfter: .zero)
        precondition(sought)
        let ended = await wait(5) { restored.playing == nil }
        precondition(ended && player.currentItem == nil && restored.owner == nil && restored.errorMessage == nil)
        try manager.moveItem(at: short, to: missing)
        restored.play("robin", from: owner)
        precondition(output === player && restored.errorMessage != nil && restored.playing == nil)
        precondition(restored.customName("robin") == short.lastPathComponent)
        restored.reset("robin")
        precondition(restored.errorMessage == nil && restored.owner == nil)
        print("PASS rapid switch, 15-second cutoff, teardown and missing local file without fallback")
    }
}
