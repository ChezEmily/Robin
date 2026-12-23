// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI

// A brighter version for the dark timeline and a darker ink for light lists.
extension ColumnColor {
    func ink(_ scheme: ColorScheme) -> Color {
        let dark = scheme == .dark
        switch self {
        case .blue: return dark ? WeekInk.blue : Color(red: 0.08, green: 0.34, blue: 0.67)
        case .mint: return dark ? WeekInk.green : Color(red: 0.02, green: 0.42, blue: 0.35)
        case .lavender: return dark ? Color(red: 0.80, green: 0.73, blue: 1) : Color(red: 0.38, green: 0.26, blue: 0.73)
        case .lemon: return dark ? Color(red: 1, green: 0.91, blue: 0.51) : Color(red: 0.51, green: 0.37, blue: 0.02)
        case .aqua: return dark ? Color(red: 0.47, green: 0.89, blue: 1) : Color(red: 0, green: 0.40, blue: 0.51)
        case .lime: return dark ? Color(red: 0.74, green: 0.92, blue: 0.53) : Color(red: 0.26, green: 0.42, blue: 0.04)
        case .plum: return dark ? Color(red: 0.96, green: 0.71, blue: 1) : Color(red: 0.58, green: 0.19, blue: 0.64)
        case .sand: return dark ? Color(red: 1, green: 0.85, blue: 0.71) : Color(red: 0.56, green: 0.31, blue: 0.13)
        }
    }

    var label: String {
        switch self {
        case .blue: return L("天蓝", "Sky blue")
        case .mint: return L("薄荷绿", "Mint")
        case .lavender: return L("薰衣草紫", "Lavender")
        case .lemon: return L("柠檬黄", "Lemon")
        case .aqua: return L("湖蓝", "Aqua")
        case .lime: return L("青柠绿", "Lime")
        case .plum: return L("梅紫", "Plum")
        case .sand: return L("沙色", "Sand")
        }
    }
}

struct ColumnSettings: View {
    let defaults: UserDefaults

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(L("便签分栏", "Note Columns"), systemImage: "rectangle.split.2x1")
                .font(.system(size: 17, weight: .semibold))
            Text(L("更改名称和颜色会同时更新便签、周历和列表。名称留空时，使用当前语言的默认名称。",
                   "Names and colors apply to Notes, Week, and All Items. Leave a name blank to use the default in your language."))
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            ForEach(ItemArea.allCases, id: \.self) { area in
                ColumnRow(area: area, defaults: defaults)
            }
        }
        .padding(20)
    }
}

private struct ColumnRow: View {
    let area: ItemArea
    let defaults: UserDefaults
    @State private var editing: String?
    @FocusState private var focused: Bool

    private var label: String {
        area == .work ? L("第一栏", "First column") : L("第二栏", "Second column")
    }

    // Persist every change. Keep untrimmed input while typing so an interior
    // space or an in-progress composition survives the next SwiftUI update.
    private var name: Binding<String> {
        Binding(get: { editing ?? ColumnPreferences.name(for: area) ?? "" }, set: { value in
            editing = value
            ColumnPreferences.setName(value, for: area, defaults: defaults)
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 10) {
                Text(label).font(.headline).fixedSize()
                Text(verbatim: area.displayName).fontWeight(.semibold)
                    .foregroundStyle(WeekInk.areaColor(area)).lineLimit(1).help(area.displayName)
                Spacer(minLength: 0)
                Button(L("恢复默认", "Reset")) {
                    focused = false
                    editing = nil
                    ColumnPreferences.reset(area, defaults: defaults)
                }
                .accessibilityIdentifier("columns.\(area.columnID).reset")
                .accessibilityLabel(L("恢复\(label)默认名称和颜色", "Reset the name and color of the \(label.lowercased())"))
                .disabled(ColumnPreferences.name(for: area) == nil && ColumnPreferences.color(for: area) == area.defaultColor)
                .fixedSize()
            }
            HStack(spacing: 16) {
                TextField(label, text: name, prompt: Text(area.defaultName))
                    .textFieldStyle(.roundedBorder).focused($focused)
                    .accessibilityIdentifier("columns.\(area.columnID).name")
                    .accessibilityLabel(L("\(label)名称", "\(label) name"))
                    .onSubmit { focused = false }
                    .onChange(of: focused) { _, active in if !active { editing = nil } }
                HStack(spacing: 7) {
                    ForEach(ColumnColor.allCases, id: \.self) { color in
                        swatch(color)
                    }
                }
            }
        }
        .padding(14)
        .background(.black.opacity(0.13), in: RoundedRectangle(cornerRadius: 12))
    }

    private func swatch(_ color: ColumnColor) -> some View {
        let selected = ColumnPreferences.color(for: area) == color
        return Button {
            ColumnPreferences.setColor(color, for: area, defaults: defaults)
        } label: {
            Circle().fill(color.ink(.dark)).frame(width: 22, height: 22)
                .overlay {
                    if selected {
                        Image(systemName: "checkmark").font(.system(size: 12, weight: .bold))
                            .foregroundStyle(WeekInk.eventBase)
                    }
                }
                .padding(2).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(color.label)
        .accessibilityIdentifier("columns.\(area.columnID).\(color.rawValue)")
        .accessibilityLabel(label + " · " + color.label)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
