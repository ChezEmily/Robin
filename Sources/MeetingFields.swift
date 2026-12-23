// SPDX-License-Identifier: GPL-3.0-only
import SwiftUI
import AppKit

extension MeetingDetails {
    // The parser and calendar writer share the original platform values.
    var platformLabel: String {
        if platform.isEmpty { return L("会议号", "Meeting ID") }
        return platform == "腾讯会议" ? L(platform, "Tencent Meeting") : platform
    }

    var normalized: Self {
        func clean(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines) }
        return Self(location: clean(location), platform: platform,
                    meetingID: clean(meetingID).filter { !" -–—".contains($0) }, meetingURL: clean(meetingURL))
    }
    var issue: String? {
        let d = normalized
        if !d.meetingID.isEmpty && d.meetingID.range(of: #"^[0-9]{9,11}$"#, options: .regularExpression) == nil {
            return L("会议号应为 9 至 11 位数字。", "The meeting ID must have 9 to 11 digits.")
        }
        if !d.meetingURL.isEmpty {
            guard let parsed = MeetingNotice.invitation(d.meetingURL) else {
                return L("请填写 Zoom 或腾讯会议的 HTTPS 入会链接，或清空链接。", "Enter an HTTPS invitation link for Zoom or Tencent Meeting, or leave it blank.")
            }
            if !d.platform.isEmpty && parsed.provider != d.platform { return L("所选平台和链接不一致。", "The link doesn’t match the selected platform.") }
            if !d.meetingID.isEmpty && !parsed.id.isEmpty && d.meetingID != parsed.id {
                return L("会议号和链接中的号码不一致。", "The meeting ID doesn’t match the ID in the link.")
            }
        }
        if d.location.contains(where: \.isNewline) || d.location.count > 240 { return L("请仅填写地点。", "Enter only the location.") }
        return nil
    }
}

struct MeetingFields: View {
    @Binding var details: MeetingDetails
    @Binding var expanded: Bool
    let localOnly: Bool

    private func field(_ name: String, _ placeholder: String, text: Binding<String>) -> some View {
        HStack(spacing: 7) {
            Text(name).foregroundStyle(WeekInk.soft).frame(width: AppLanguage.isEnglish ? 74 : 44, alignment: .leading)
            TextField(placeholder, text: text).labelsHidden().textFieldStyle(.plain)
                .accessibilityLabel(name).lineLimit(1).padding(.horizontal, 8).frame(height: 27)
                .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 6))
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { expanded.toggle() } label: {
                HStack {
                    Label(L("地点与会议", "Meeting details"), systemImage: "video").fontWeight(.medium)
                    Spacer()
                    if !details.isEmpty {
                        Text(localOnly ? L("仅存本机", "On This Mac") : L("随日历同步", "Syncs to calendar"))
                            .font(.caption).foregroundStyle(WeekInk.soft)
                    }
                    Image(systemName: expanded ? "chevron.up" : "chevron.down").font(.caption)
                }.lineLimit(1).minimumScaleFactor(0.85).contentShape(Rectangle())
            }.buttonStyle(.plain)
            if expanded {
                field(L("地点", "Location"), L("楼宇、教室或会场", "Building, room, or venue"), text: $details.location)
                Picker(L("平台", "Platform"), selection: $details.platform) {
                    Text(L("未指定", "None")).tag("")
                    Text(L("腾讯会议", "Tencent")).tag("腾讯会议")
                        .accessibilityLabel(L("腾讯会议", "Tencent Meeting"))
                    Text("Zoom").tag("Zoom")
                }.labelsHidden().pickerStyle(.segmented)
                field(L("会议号", "Meeting ID"), L("会议 ID", "9–11 digits"), text: $details.meetingID)
                field(L("链接", "Link"), "https://…", text: $details.meetingURL)
            }
            if !localOnly && !details.isEmpty {
                Text(L("地点、会议号和完整链接会写入所选日历。", "The location, meeting ID, and full link will be saved to the selected calendar."))
                    .font(.caption).foregroundStyle(WeekInk.soft).fixedSize(horizontal: false, vertical: true)
            }
            if !details.meetingURL.isEmpty {
                Text(localOnly
                     ? L("链接可能含入会密码，分享前请核对。", "The link may contain a passcode. Check it before sharing.")
                     : L("链接可能含入会密码，共享日历的读者也可能看到。", "Anyone who can view the shared calendar may see a passcode included in the link."))
                    .font(.caption).foregroundStyle(WeekInk.orange).fixedSize(horizontal: false, vertical: true)
            }
            if let issue = details.issue {
                Text(issue).font(.callout).foregroundStyle(WeekInk.orange).fixedSize(horizontal: false, vertical: true)
            }
        }
    }
}

struct MeetingSummary: View {
    let details: MeetingDetails
    private enum CopyTarget { case meetingID, link }
    @State private var copied: CopyTarget?

    private func copy(_ value: String, _ target: CopyTarget) -> some View {
        let title = target == .meetingID ? L("复制号码", "Copy ID") : L("复制链接", "Copy link")
        return Button(copied == target ? L("已复制", "Copied") : title) {
            NSPasteboard.general.clearContents()
            if NSPasteboard.general.setString(value, forType: .string) { copied = target }
        }.buttonStyle(.borderless)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if !details.location.isEmpty {
                Label { Text(verbatim: details.location).textSelection(.enabled) } icon: { Image(systemName: "mappin.and.ellipse") }
            }
            if !details.platform.isEmpty || !details.meetingID.isEmpty {
                HStack(spacing: 6) {
                    Label(details.platformLabel, systemImage: "video")
                        .lineLimit(1).minimumScaleFactor(0.8)
                    if !details.meetingID.isEmpty {
                        Text(verbatim: details.meetingID).monospacedDigit().textSelection(.enabled).fixedSize()
                        Spacer(minLength: 2)
                        copy(details.meetingID, .meetingID).fixedSize()
                    }
                }
            }
            if let url = MeetingNotice.safeURL(details.meetingURL) {
                HStack {
                    Link(destination: url) { Label(L("打开入会链接", "Join meeting"), systemImage: "arrow.up.right.square") }
                        .help(url.host ?? "")
                    Spacer()
                    copy(details.meetingURL, .link)
                }
            }
        }.fixedSize(horizontal: false, vertical: true)
    }
}
