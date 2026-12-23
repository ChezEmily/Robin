// SPDX-License-Identifier: GPL-3.0-only
import AppKit
import SwiftUI

struct StudioAbout: View {
    static let mark = Bundle.main.resourceURL
        .flatMap { NSImage(contentsOf: $0.appendingPathComponent("chez-emily-product.png")) }

    var info = Bundle.main.infoDictionary ?? [:]
    let license: () -> Void

    private let ink = Color(red: 0.12, green: 0.29, blue: 0.23)
    private let accent = Color(red: 0.67, green: 0.24, blue: 0.13)

    var body: some View {
        VStack(spacing: 0) {
            if let mark = Self.mark {
                Image(nsImage: mark).resizable().interpolation(.high).scaledToFit()
                    .frame(width: 120, height: 120).clipShape(Circle())
                    .accessibilityLabel(L("绿篷下打盹的红猫米耶", "Miel, a red cat asleep under a green awning"))
            }
            Text(L("知更 · Robin", "Robin"))
                .font(.system(size: 28, weight: .bold, design: .rounded)).padding(.top, 10)
            Text(verbatim: "Chez Emily")
                .font(.system(size: 16, weight: .semibold, design: .rounded))
                .foregroundStyle(accent).padding(.top, 4)
            Text(L("米耶在打盹，小鸟在帮你记事。", "Miel naps while Robin keeps your notes."))
                .font(.system(size: 14)).padding(.top, 12)
            VStack(alignment: .leading, spacing: 6) {
                Text(L("欢迎下载、修改知更的源码，也可以商用。",
                       "You can download and modify Robin’s source code, including for commercial use."))
                    .fontWeight(.semibold)
                Text(L("分享或出售修改版时，须沿用 GPL 第 3 版，并让接收者按许可取得对应源码。不能闭源出售修改版。",
                       "If you share or sell a modified version, keep it under GPLv3 and make its corresponding source available to recipients. You can’t sell it as closed-source software."))
            }
            .font(.system(size: 13)).lineSpacing(3)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 16).padding(.vertical, 12)
            .background(ink.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
            .padding(.vertical, 16)
            HStack {
                if let version = info["CFBundleShortVersionString"] as? String,
                   let build = info["CFBundleVersion"] as? String {
                    Text(L("版本 ", "Version ") + version + " (\(build))")
                }
                Spacer()
                Button("GPL-3.0-only", action: license).buttonStyle(.link).foregroundStyle(accent)
                    .help(L("查看许可与版权", "View license and copyright"))
            }
            .font(.system(size: 13))
            if let copyright = info["NSHumanReadableCopyright"] as? String {
                Text(verbatim: copyright)
                    .font(.system(size: 12)).foregroundStyle(ink.opacity(0.82)).padding(.top, 10)
            }
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .foregroundStyle(ink)
        .background(Color(red: 1, green: 0.98, blue: 0.92))
    }
}
