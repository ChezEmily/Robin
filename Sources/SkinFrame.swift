// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

/// Keep the calendar, inspector and note at stable identities when toggling the
/// skin. Only the trim takes extra space. It owns no calendar state or gestures.
enum SkinSurface {
    case note, week, window

    var trim: EdgeInsets {
        switch self {
        case .note:   return EdgeInsets(top: 37, leading: 0, bottom: 45, trailing: 0)
        case .week:   return EdgeInsets()
        case .window: return EdgeInsets(top: 38, leading: 0, bottom: 47, trailing: 0)
        }
    }
    var extraHeight: CGFloat { trim.top + trim.bottom }
}

struct SkinPlacement: Identifiable, Equatable {
    let id: String
    let frame: CGRect
    let angle: Double

    // In full screen the title bar can disappear. Use a single compact row
    // within the content area instead of attaching anything over the menu bar.
    static let fullScreenHeight: CGFloat = 48

    static func layout(in size: CGSize, surface: SkinSurface) -> [Self] {
        let w = size.width, h = size.height
        let wide = surface == .week
        func item(_ id: String, _ x: CGFloat, _ y: CGFloat,
                  _ width: CGFloat, _ height: CGFloat, _ angle: Double) -> Self {
            Self(id: id, frame: CGRect(x: (x - width/2).rounded(), y: (y - height/2).rounded(),
                                                 width: width, height: height), angle: angle)
        }
        if wide {
            return SkinWeekLayout.compact(width: w, height: fullScreenHeight)
        }
        return [
            item("robin", w*0.13, 21, 39, 41, -10),
            item("bell", w*0.54, 20, 35, 34, 15),
            item("stocking", w*0.54+45, 26, 35, 39, -17),
            item("tree", max(29,w*0.07), h-28, 43, 53, -9),
            item("gift", max(29,w*0.07)+41, h-20, 34, 33, 12),
            item("cat", w*0.71, h-28, 69, 53, -3)
        ]
    }
}

// Resolve anchors in the decoration's coordinate space, including scroll
// offsets. The snow layer needs only the rectangles, never any event data.
private struct SnowTextAreas: PreferenceKey {
    static let defaultValue: [Anchor<CGRect>] = []
    static func reduce(value: inout [Anchor<CGRect>], nextValue: () -> [Anchor<CGRect>]) {
        value.append(contentsOf: nextValue())
    }
}
extension View {
    func softenSnow() -> some View {
        anchorPreference(key: SnowTextAreas.self, value: .bounds) { [$0] }
    }
}

/// Each surface has its own animation state. A week shares it across the
/// transparent artwork, its native buttons and the snow inside the calendar.
@MainActor
final class SkinEffects: ObservableObject {
    @Published private(set) var pulses: [String: Int] = [:]
    @Published var message: String?
    private(set) var messageID = 0
    let source = UUID()
    private var wishes: [String] {
        [L("今晚留一点时间给自己", "Take a little time for yourself tonight."),
         L("愿今天有暖烘烘的好消息", "May today bring heartwarming news."),
         L("送你一个不用赶时间的下午", "Here’s to a slow, easy afternoon."),
         L("愿今天有一件意外的小好事", "May today bring you a happy surprise.")]
    }

    func press(_ id: String, settings: SkinSettings) {
        guard settings.enabled else { return }
        let music = settings.music
        pulses[id, default: 0] += 1
        var caption: String?
        if settings.sound {
            if music.playing == id {
                music.stop()
            } else {
                music.play(id, from: source)
                caption = music.errorMessage ?? music.customName(id) ??
                    L("请在皮肤设置中为这枚贴纸选择音乐。", "Choose music for this sticker under Skins.")
            }
        } else if id == "gift" {
            caption = wishes[(pulses[id, default: 1]-1) % wishes.count]
        }
        messageID += 1
        message = caption
    }

    func stop(_ music: SkinMusic) {
        if music.owner == source { music.stop() }
        message = nil
    }
    func report(_ error: String) {
        messageID += 1
        message = error
    }
}

struct SkinFrame: ViewModifier {
    @ObservedObject var settings: SkinSettings
    @StateObject private var local = SkinEffects()
    let surface: SkinSurface

    private var trim: EdgeInsets {
        var inset = surface.trim
        if surface == .week && settings.weekInFullScreen { inset.top = SkinPlacement.fullScreenHeight }
        return inset
    }

    func body(content: Content) -> some View {
        content
            .padding(settings.enabled ? trim : EdgeInsets())
            .background {
                if settings.enabled && surface == .window {
                    LinearGradient(colors: [Color(red: 0.20, green: 0.27, blue: 0.34),
                                            Color(red: 0.14, green: 0.21, blue: 0.28)],
                                   startPoint: .topLeading, endPoint: .bottomTrailing)
                        .allowsHitTesting(false)
                }
            }
            .overlayPreferenceValue(SnowTextAreas.self) { zones in
                if settings.enabled {
                    SkinTrim(settings: settings, music: settings.music,
                                  effects: surface == .week ? settings.week : surface == .note ? settings.note : local,
                                  surface: surface, trim: trim, zones: zones)
                }
            }
    }
}

private struct SkinTrim: View {
    @ObservedObject var settings: SkinSettings
    @ObservedObject var music: SkinMusic
    @ObservedObject var effects: SkinEffects
    let surface: SkinSurface
    let trim: EdgeInsets
    let zones: [Anchor<CGRect>]
    @Environment(\.accessibilityReduceMotion) private var reduce
    private var wide: Bool { surface == .week }

    var body: some View {
        GeometryReader { geo in
            let size = geo.size
            ZStack(alignment: .topLeading) {
                if settings.selectedPack?.snowfall == true && settings.snow > 0 {
                    SkinSnow(intensity: settings.snow, burst: effects.pulses["snowman", default: 0], week: wide,
                                  quiet: zones.map { geo[$0].offsetBy(dx: -trim.leading, dy: -trim.top) })
                        .clipShape(RoundedRectangle(cornerRadius: surface == .note ? 20 : 8))
                        .padding(trim).allowsHitTesting(false).accessibilityHidden(true)
                }
                if !wide || settings.weekInFullScreen {
                    if settings.selectedPack?.layered == true {
                        Garland(pulse: effects.pulses["tree", default: 0])
                            .frame(width: max(1, size.width - trim.leading - trim.trailing), height: 22)
                            .offset(x: trim.leading, y: wide ? -5 : trim.top - 12)
                            .allowsHitTesting(false).accessibilityHidden(true)
                    }
                    ForEach(SkinPlacement.layout(in: size, surface: surface)) { place in
                        let active = music.playing == place.id
                        let tune = music.name(place.id)
                        let label = settings.sound ? settings.label(place.id) + " · " + tune : settings.label(place.id)
                        Button { effects.press(place.id, settings: settings) } label: {
                            SkinSticker(pack: settings.selectedPack, id: place.id, pulse: effects.pulses[place.id, default: 0], playing: active)
                                .frame(width: place.frame.width, height: place.frame.height)
                                .rotationEffect(.degrees(place.angle))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).focusEffectDisabled()
                        .help(active ? L("停止播放", "Stop playback") : label)
                        .accessibilityLabel(active ? L("停止播放", "Stop playback") : label)
                        .accessibilityIdentifier("skins." + place.id)
                        .position(x: place.frame.midX, y: place.frame.midY)
                    }
                }
                if let message = effects.message {
                    Text(message).font(.system(size: 12, weight: .medium)).foregroundStyle(.white)
                        .multilineTextAlignment(.center).lineLimit(2).padding(.horizontal, 13).padding(.vertical, 7)
                        .background(Color(red: 0.1, green: 0.19, blue: 0.27).opacity(0.97), in: Capsule())
                        .frame(maxWidth: min(320, size.width-28))
                        .position(x: size.width/2, y: size.height-trim.bottom-(wide ? 54 : 26))
                        .transition(.opacity).allowsHitTesting(false)
                }
            }.frame(width: size.width, height: size.height, alignment: .topLeading)
        }
        .task(id: effects.messageID) {
            guard effects.message != nil else { return }
            do { try await Task.sleep(for: .seconds(2.5)) } catch { return }
            withAnimation(reduce ? nil : .easeOut(duration: 0.15)) { effects.message = nil }
        }
        .onChange(of: music.errorMessage) { _, error in
            if let error, music.owner == effects.source { effects.report(error) }
        }
        .onChange(of: music.owner) { old, new in
            if old == effects.source, let new, new != old { effects.message = nil }
        }
        .onDisappear { effects.stop(music) }
    }
}

/// The string is static while idle. Only a tree press sweeps a glow across it.
struct Garland: View {
    let pulse: Int
    @Environment(\.accessibilityReduceMotion) private var reduce
    @State private var start: Date?

    var body: some View {
        Group {
            if let start, !reduce {
                TimelineView(.animation(minimumInterval: 1/24)) { tick in
                    lights(phase: tick.date.timeIntervalSince(start) / 1.7)
                }
            } else {
                lights(phase: start == nil ? nil : 0.5)
            }
        }
        .onChange(of: pulse) { _, _ in start = Date() }
        .task(id: start) {
            guard start != nil else { return }
            do { try await Task.sleep(for: .seconds(1.8)) } catch { return }
            start = nil
        }
    }

    private func lights(phase: Double?) -> some View {
        Canvas { context, size in
            let span = max(1, size.width-32)
            var wire = Path()
            wire.move(to: CGPoint(x: 16, y: 4))
            for arc in 0..<3 {
                let x = 16 + CGFloat(arc) * span / 3
                wire.addQuadCurve(to: CGPoint(x: x + span/3, y: 4),
                                  control: CGPoint(x: x + span/6, y: 18))
            }
            context.stroke(wire, with: .color(.black.opacity(0.55)), lineWidth: 1.1)
            let count = max(10, Int(span / 23))
            let gold = Color(red: 1, green: 0.78, blue: 0.32)
            for i in 0..<count {
                let p = (Double(i) + 0.5) / Double(count)
                let t = (3*p).truncatingRemainder(dividingBy: 1)
                let center = CGPoint(x: 16 + span*p, y: 7 + 28*t*(1-t))
                let lit = phase.map { abs(p - ($0 * 1.45 - 0.2)) < 0.17 } ?? false
                let r: CGFloat = lit ? 13 : 8
                let halo = CGRect(x: center.x-r, y: center.y-r, width: 2*r, height: 2*r)
                context.fill(Path(ellipseIn: halo), with: .radialGradient(
                    Gradient(colors: [gold.opacity(lit ? 1 : 0.73), gold.opacity(0)]),
                    center: center, startRadius: 0, endRadius: r))
                let bulb = CGRect(x: center.x-2, y: center.y-2.6, width: 4, height: 5.2)
                context.fill(Path(ellipseIn: bulb), with: .color(Color(red: 1, green: 0.94, blue: 0.71)))
            }
        }
    }
}
