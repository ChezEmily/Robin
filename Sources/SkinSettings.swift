// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import UniformTypeIdentifiers

extension SkinPack {
    var displayName: String { L(nameZH, nameEN) }
}

/// The ordinary appearance has no dependency on a skin or its preferences.
@MainActor
final class SkinSettings: ObservableObject {
    private let defaults: UserDefaults
    private let store: SkinStore?
    @Published private(set) var packs: [SkinPack]
    @Published private(set) var selectedPack: SkinPack?
    @Published private var active = false
    let music: SkinMusic
    let note = SkinEffects()
    let week = SkinEffects()
    @Published var weekInFullScreen = false
    var didToggle: (() -> Void)?

    var enabled: Bool {
        get { active && selectedPack != nil }
        set {
            guard selectedPack != nil, active != newValue else { return }
            active = newValue
            defaults.set(selectedPack?.id, forKey: "appearance.skins.selection")
            defaults.set(active, forKey: "appearance.skins.enabled")
            if !active { stopEffects() }
            didToggle?()
        }
    }
    @Published var sound = false {
        didSet {
            if let id = selectedPack?.id { defaults.set(sound, forKey: "appearance.skins." + id + ".sound") }
            if !sound { music.stop() }
        }
    }
    @Published var snow = 1 {
        didSet {
            if let id = selectedPack?.id { defaults.set(snow, forKey: "appearance.skins." + id + ".snow") }
        }
    }

    init(defaults: UserDefaults, directory: URL? = nil) {
        self.defaults = defaults
        music = SkinMusic(defaults: defaults)
        let library = directory.map(SkinStore.init(directory:))
        store = library
        let available = library?.installed() ?? []
        packs = available
        let saved = defaults.string(forKey: "appearance.skins.selection")
        let restored = available.first { $0.id == saved }
        load(restored ?? available.first)
        active = restored != nil && defaults.bool(forKey: "appearance.skins.enabled")
    }

    private func stopEffects() {
        music.stop()
        note.stop(music)
        week.stop(music)
    }

    private func load(_ pack: SkinPack?) {
        selectedPack = pack
        music.useNamespace(pack?.id ?? "default")
        guard let pack else { sound = false; snow = 1; return }
        let key = "appearance.skins." + pack.id
        sound = defaults.bool(forKey: key + ".sound")
        let value = defaults.object(forKey: key + ".snow") as? Int ?? 1
        snow = (0...2).contains(value) ? value : 1
    }

    func label(_ id: String) -> String {
        guard let pack = selectedPack else { return id }
        return L(pack.labelsZH[id] ?? id, pack.labelsEN[id] ?? id)
    }

    func select(_ id: String) {
        guard let pack = packs.first(where: { $0.id == id }) else { return }
        stopEffects()
        load(pack)
        active = true
        defaults.set(id, forKey: "appearance.skins.selection")
        defaults.set(true, forKey: "appearance.skins.enabled")
        didToggle?()
    }

    func install(from file: URL) throws {
        guard let store else { throw SkinPackError.storage }
        let pack = try store.install(from: file)
        packs.append(pack)
        select(pack.id)
    }

    func removeSelected() throws {
        guard let store, let pack = selectedPack else { throw SkinPackError.storage }
        try store.remove(id: pack.id)
        stopEffects()
        active = false
        packs.removeAll { $0.id == pack.id }
        let key = "appearance.skins." + pack.id
        for suffix in [".snow", ".sound"] + SkinTrack.all.map({ ".music." + $0.id }) {
            defaults.removeObject(forKey: key + suffix)
        }
        load(packs.first)
        defaults.set(false, forKey: "appearance.skins.enabled")
        defaults.set(selectedPack?.id, forKey: "appearance.skins.selection")
        didToggle?()
    }
}

struct SkinPane: View {
    @ObservedObject var settings: SkinSettings
    @ObservedObject var music: SkinMusic
    @Environment(\.accessibilityReduceMotion) private var reducedMotion
    @State private var selected = SkinTrack.all[0]
    private let gold = Color(red: 1, green: 0.83, blue: 0.52)
    private let accent = Color(red: 0.59, green: 0.82, blue: 1)
    private let mint = Color(red: 0.52, green: 0.94, blue: 0.81)

    init(settings: SkinSettings) {
        self.settings = settings
        music = settings.music
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let pack = settings.selectedPack {
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 5) {
                            Text(pack.displayName).font(.title2.weight(.semibold)).lineLimit(1)
                            Text(settings.enabled ? L("已应用到便签、周历和其他窗口。", "Active on Notes, Week, and other windows.") :
                                L("当前使用普通外观。开启开关可应用所选皮肤。", "Using the default appearance. Turn on to apply this skin."))
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle(L("启用皮肤", "Enable Skin"), isOn: $settings.enabled)
                            .toggleStyle(.switch).labelsHidden().accessibilityLabel(L("启用皮肤", "Enable Skin"))
                    }
                    HStack {
                        Picker(L("已安装", "Installed"), selection: Binding(get: { pack.id }, set: settings.select)) {
                            ForEach(settings.packs) { skin in
                                Text(skin.displayName + " · " + skin.version).tag(skin.id)
                            }
                        }
                        Spacer()
                        importButton
                        Button(L("移除皮肤…", "Remove Skin…"), role: .destructive) { confirmRemoval = true }
                    }
                    .alert(L("移除「\(pack.displayName)」？", "Remove “\(pack.displayName)”?"), isPresented: $confirmRemoval) {
                        Button(L("取消", "Cancel"), role: .cancel) {}
                        Button(L("移除", "Remove"), role: .destructive) { perform { try settings.removeSelected() } }
                    } message: {
                        Text(L("将恢复普通外观并清除此皮肤的设置。原皮肤包和音乐文件会保留。", "The default appearance will return and this skin’s preferences will be cleared. Your original skin and audio files will stay in place."))
                    }
                    Divider()
                    VStack(spacing: 15) {
                        HStack {
                            Label(L("窗内飘雪", "Snowfall"), systemImage: "snowflake")
                            Spacer()
                            Picker(L("窗内飘雪", "Snowfall"), selection: pack.snowfall ? $settings.snow : .constant(0)) {
                                Text(L("关闭", "Off")).tag(0)
                                Text(L("小雪", "Light")).tag(1)
                                Text(L("大雪", "Heavy")).tag(2)
                            }.labelsHidden().pickerStyle(.segmented).frame(width: 205)
                        }.disabled(!pack.snowfall)
                        HStack {
                            Label(L("点击装饰", "Clicking ornaments"), systemImage: settings.sound ? "speaker.wave.2" : "speaker.slash")
                            Spacer()
                            Picker(L("点击装饰", "Clicking ornaments"), selection: $settings.sound) {
                                Text(L("无声", "Silent")).tag(false)
                                Text(L("有声", "Music")).tag(true)
                            }.labelsHidden().pickerStyle(.segmented).frame(width: 205)
                        }
                        Text(reducedMotion ? L("系统已开启「减弱动态效果」，将简化飘雪和点击动画。", "Reduce Motion is on. Snowfall and other animations are simplified.") :
                             L("无声时也有小动画。有声时，点另一枚装饰可以换曲，再点同一枚即可停止。", "Animations also play in silent mode. With music on, click another ornament to change songs, or click the same one to stop."))
                            .font(.callout).foregroundStyle(.secondary)
                            .frame(maxWidth: .infinity, alignment: .leading).fixedSize(horizontal: false, vertical: true)
                    }
                    .disabled(!settings.enabled)
                    Divider()
                    HStack {
                        Text(L("装饰音乐", "Ornament Music")).font(.headline)
                        Spacer()
                        if let id = music.playing {
                            Text(music.name(id)).lineLimit(1).foregroundStyle(gold)
                            Button(L("停止", "Stop")) { music.stop() }
                        }
                    }
                    VStack(alignment: .leading, spacing: 11) {
                        Text(L("点选贴纸，选择本机音乐。未选音乐的贴纸保持无声。", "Select a sticker and choose a local audio file. Unassigned stickers stay silent."))
                            .font(.callout).foregroundStyle(.secondary)
                        HStack(spacing: 6) {
                            ForEach(SkinTrack.all) { track in
                                stickerButton(track)
                            }
                        }
                        trackControls
                        Text(L("每次播放开头最多 15 秒。请保留原文件。恢复静音只清除这枚贴纸的选择，不会删除文件。", "Robin plays up to the first 15 seconds. Keep the file in its original location. Clearing a sticker’s music leaves the file intact."))
                            .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    if let message = music.errorMessage {
                        Text(message).font(.callout).foregroundStyle(gold).fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    VStack(spacing: 14) {
                        Image(systemName: "paintpalette").font(.system(size: 38)).foregroundStyle(accent)
                        Text(L("普通外观", "Default Appearance")).font(.title2.weight(.semibold))
                        Text(L("所有日程功能都可以直接使用。想装饰窗口时，导入单独下载的 .robinskin 文件即可。", "All scheduling features are ready. For a new look, import a separate .robinskin file."))
                            .multilineTextAlignment(.center).frame(maxWidth: 330).foregroundStyle(.secondary)
                        importButton.buttonStyle(.borderedProminent).controlSize(.large)
                    }.frame(maxWidth: .infinity).padding(.top, 80)
                }
                if let issue {
                    Text(issue).foregroundStyle(gold).fixedSize(horizontal: false, vertical: true)
                }
            }
            .padding(.horizontal, 24).padding(.vertical, 17)
        }
    }

    @State private var issue: String?
    @State private var confirmRemoval = false

    private func perform(_ operation: () throws -> Void) {
        do { try operation(); issue = nil }
        catch {
            let failure = error as? SkinPackError ?? .storage
            issue = L(failure.zh, failure.en)
        }
    }

    private var importButton: some View {
        Button(L("导入皮肤…", "Import Skin…")) {
            let panel = NSOpenPanel()
            panel.title = L("导入皮肤", "Import Skin")
            panel.allowedContentTypes = [UTType(filenameExtension: "robinskin") ?? .data]
            panel.canChooseDirectories = false
            panel.allowsMultipleSelection = false
            panel.resolvesAliases = false
            guard panel.runModal() == .OK, let url = panel.url else { return }
            perform { try settings.install(from: url) }
        }
    }

    private func stickerButton(_ track: SkinTrack) -> some View {
        let active = selected.id == track.id
        let isCustom = music.customName(track.id) != nil
        let shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button { selected = track } label: {
            SkinSticker(pack: settings.selectedPack, id: track.id, pulse: 0, playing: music.playing == track.id)
                .frame(height: 39)
                .padding(.horizontal, 3)
                .frame(maxWidth: .infinity, minHeight: 51)
                .background(active ? accent.opacity(0.20) : Color.black.opacity(0.12), in: shape)
                .overlay(shape.strokeBorder(active ? accent : .white.opacity(0.08), lineWidth: active ? 1.6 : 1))
                .overlay(alignment: .topTrailing) {
                    if isCustom {
                        Circle().fill(mint).frame(width: 7, height: 7)
                            .overlay(Circle().stroke(.black.opacity(0.35))).padding(4)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(settings.label(track.id) + " · " + music.name(track.id))
        .accessibilityIdentifier("music.select." + track.id)
        .accessibilityLabel(settings.label(track.id))
        .accessibilityValue(music.name(track.id))
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private var trackControls: some View {
        let id = selected.id
        let custom = music.customName(id) != nil
        let color = custom ? mint : accent
        return HStack(spacing: 9) {
            Text(settings.label(selected.id))
                .font(.system(size: 11, weight: .semibold)).foregroundStyle(color)
                .lineLimit(1).truncationMode(.tail).layoutPriority(1)
                .padding(.horizontal, 7).padding(.vertical, 3)
                .background(color.opacity(0.14), in: RoundedRectangle(cornerRadius: 5))
            Text(music.name(id)).font(.system(size: 13, weight: .medium))
                .lineLimit(1).truncationMode(custom ? .middle : .tail)
                .help(music.name(id))
            Spacer(minLength: 0)
            if custom {
                Button(L("恢复静音", "Clear Music")) { music.reset(id) }
                    .accessibilityIdentifier("music.reset." + id)
                    .fixedSize()
            }
            Button(custom ? L("更换音乐…", "Change Music…") : L("自选本地音乐…", "Choose Audio File…")) { music.choose(id) }
                .accessibilityIdentifier("music.choose." + id)
                .fixedSize()
        }
        .padding(10)
        .background(.black.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
    }
}
