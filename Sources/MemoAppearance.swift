// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

@MainActor
final class MemoAppearance: ObservableObject {
    static let bounds = 0.4...1.0
    private static let noteKey = "appearance.noteOpacity"
    private static let backgroundKey = "appearance.weekBackground"
    private let defaults: UserDefaults
    let skins: SkinSettings
    @Published private var note: Double
    @Published var background: WeekBackground {
        didSet {
            if background != oldValue { defaults.set(background.rawValue, forKey: Self.backgroundKey) }
        }
    }
    var didChange: (() -> Void)?

    init(defaults: UserDefaults, skinDirectory: URL? = nil) {
        self.defaults = defaults
        skins = SkinSettings(defaults: defaults, directory: skinDirectory)
        note = Self.read(defaults, Self.noteKey)
        background = defaults.string(forKey: Self.backgroundKey).flatMap(WeekBackground.init(rawValue:)) ?? .cabin
    }

    private static func normalized(_ value: Double) -> Double {
        guard value.isFinite else { return bounds.upperBound }
        return min(bounds.upperBound, max(bounds.lowerBound, value))
    }

    private static func read(_ defaults: UserDefaults, _ key: String) -> Double {
        guard let number = defaults.object(forKey: key) as? NSNumber,
              CFGetTypeID(number) != CFBooleanGetTypeID() else { return bounds.upperBound }
        return normalized(number.doubleValue)
    }

    var noteOpacity: Double {
        get { note }
        set {
            let value = Self.normalized(newValue)
            guard value != note else { return }
            note = value
            defaults.set(value, forKey: Self.noteKey)
            didChange?()
        }
    }
}

struct AppearancePane: View {
    @ObservedObject var appearance: MemoAppearance
    @State private var showCredits = false
    private let accent = Color(red: 0.66, green: 0.84, blue: 1)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                Label(L("周历背景", "Week Background"), systemImage: "photo.on.rectangle")
                    .font(.system(size: 17, weight: .semibold))
                Spacer()
                Button {
                    appearance.background = .solid
                } label: {
                    Label(L("蓝灰纯色", "Solid blue-gray"), systemImage: appearance.background == .solid ? "checkmark.circle.fill" : "circle")
                }.buttonStyle(.bordered)
                .help(L("隐藏周历插画，保留蓝灰底色", "Use a solid blue-gray background"))
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), spacing: 11) {
                ForEach(WeekBackground.photos) { photo in
                    tile(photo)
                }
            }
            HStack {
                Text(L("点图即切换，下次打开自动沿用。", "Click an illustration to use it. Robin remembers your choice."))
                Spacer()
                Button(L("插画与许可", "Artwork and License")) { showCredits = true }
                    .buttonStyle(.link).foregroundStyle(accent)
            }.font(.callout).foregroundStyle(.secondary)
            Divider()
            HStack(spacing: 18) {
                NoteSample(opacity: appearance.noteOpacity).frame(width: 144, height: 90)
                    .accessibilityHidden(true)
                VStack(spacing: 8) {
                    let percent = String(Int((appearance.noteOpacity * 100).rounded())) + "%"
                    HStack {
                        Text(L("桌面便签不透明度", "Notes Opacity")).font(.system(size: 14, weight: .medium))
                        Spacer()
                        Text(percent).monospacedDigit().foregroundStyle(.secondary)
                    }
                    Slider(value: $appearance.noteOpacity, in: MemoAppearance.bounds) {
                        Text(L("桌面便签不透明度", "Notes Opacity"))
                    }.labelsHidden().accessibilityValue(percent).tint(accent)
                    HStack {
                        Text(L("周历始终保持不透明。", "Week is always opaque.")).font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button(L("还原便签", "Reset")) { appearance.noteOpacity = 1 }.disabled(appearance.noteOpacity == 1)
                            .help(L("将桌面便签恢复为完全不透明", "Reset Notes to full opacity"))
                    }
                }
            }
            .padding(12)
            .background(.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 12))
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 20).padding(.top, 17)
        .sheet(isPresented: $showCredits) {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Text(L("插画与许可", "Artwork and License")).font(.headline)
                    Spacer()
                    Button(L("完成", "Done")) { showCredits = false }.keyboardShortcut(.defaultAction)
                }
                ScrollView {
                    Text(verbatim: WeekBackground.creditsText)
                        .font(.callout).textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.trailing, 12)
                }
            }.padding(20).frame(width: 520, height: 430)
        }
    }

    private func tile(_ photo: WeekBackground) -> some View {
        let selected = photo == appearance.background
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        return Button {
            if !selected { appearance.background = photo }
        } label: {
            VStack(spacing: 5) {
                WeekPhoto(photo: photo, thumbnail: true)
                    .frame(height: 74)
                    .background(.black.opacity(0.13))
                    .clipShape(shape)
                    .overlay(alignment: .topLeading) {
                        Text(photo.id).font(.system(size: 10, weight: .semibold))
                            .padding(.vertical, 2).padding(.horizontal, 5)
                            .background(.black.opacity(0.52), in: RoundedRectangle(cornerRadius: 5))
                            .padding(5)
                    }
                    .overlay(alignment: .topTrailing) {
                        if selected {
                            Image(systemName: "checkmark.circle.fill").font(.system(size: 18))
                                .symbolRenderingMode(.palette).foregroundStyle(.white, Color.blue)
                                .background(.white, in: Circle()).padding(5)
                        }
                    }
                    .overlay { shape.strokeBorder(selected ? accent : .white.opacity(0.18), lineWidth: selected ? 3 : 1) }
                Text(photo.scene.name)
                    .font(.system(size: 12, weight: selected ? .semibold : .regular))
                    .foregroundStyle(selected ? accent : .white)
                    .lineLimit(1).minimumScaleFactor(0.85)
            }.contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(photo.id + " " + photo.scene.name)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .help(L("使用\(photo.scene.name)作为周历背景", "Set \(photo.scene.name) as the Week background"))
    }
}

private struct NoteSample: View {
    let opacity: Double
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.23, green: 0.39, blue: 0.62),
                                    Color(red: 0.59, green: 0.8, blue: 0.85),
                                    Color(red: 1, green: 0.85, blue: 0.69)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(spacing: 6) {
                HStack {
                    Capsule().fill(.white).frame(width: 26, height: 3)
                    Spacer()
                    Image(systemName: "lock.fill").font(.system(size: 8))
                }
                Divider()
                ForEach(0..<3, id: \.self) { index in
                    HStack(spacing: 6) {
                        Capsule().fill(.white.opacity(0.65)).frame(width: 8, height: 3)
                        Capsule().fill(Color(red: 0.52, green: 0.79, blue: 1)).frame(width: 35, height: 3)
                        Capsule().fill(Color(red: 0.45, green: 0.93, blue: 0.81)).frame(width: 31, height: 3)
                            .opacity(index == 1 ? 0 : 1)
                    }
                }
            }
            .frame(width: 88).padding(9)
            .background(Color(red: 0.12, green: 0.2, blue: 0.3), in: RoundedRectangle(cornerRadius: 8))
            .opacity(opacity)
        }.clipShape(RoundedRectangle(cornerRadius: 9))
    }
}
