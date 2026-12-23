// SPDX-License-Identifier: GPL-3.0-only
import Foundation

// All contacts, codes and invitations below are synthetic. The provider domains
// exercise the parser’s allowlist offline. These tests never open a URL.
@main
struct MeetingNoticeTests {
    static func main() {
        let tencent = MeetingNotice.parse("""
        示例发起人 邀请您参加腾讯会议
        会议主题：论文讨论
        会议时间：2026/12/28 14:00-15:00 (GMT+08:00) 中国标准时间 - 北京
        点击链接入会，或添加至会议列表：
        https://meeting.tencent.com/dm/Example_1?from=calendar
        #腾讯会议：000-000-001
        会议密码：000000
        复制该信息，打开手机腾讯会议即可参与
        """)
        precondition(tencent.isNotice && tencent.warnings.isEmpty)
        precondition(tencent.platform == "腾讯会议" && tencent.meetingID == "000000001")
        precondition(tencent.meetingURL == "https://meeting.tencent.com/dm/Example_1?from=calendar")
        precondition(tencent.title == "论文讨论" && tencent.location.isEmpty)
        precondition(tencent.timeText == "2026/12/28 14:00-15:00 (GMT+08:00) 中国标准时间 - 北京")
        let zoom = MeetingNotice.parse("""
        Example Host is inviting you to a scheduled Zoom meeting.
        Topic: Reading Group
        Time: Dec 28, 2026 02:30 PM Beijing, Shanghai
        Join Zoom Meeting
        https://example-4.zoom.us/j/00000000004?pwd=Example.Only-0%2B&omn=000000
        Meeting ID: 000 0000 0004
        Passcode: dont-keep-this
        One tap mobile
        +10000000000,,00000000004#,,,,*000000#
        """)
        precondition(zoom.isNotice && zoom.warnings.isEmpty)
        precondition(zoom.platform == "Zoom" && zoom.meetingID == "00000000004")
        precondition(zoom.meetingURL == "https://example-4.zoom.us/j/00000000004?pwd=Example.Only-0%2B&omn=000000")
        precondition(zoom.title == "Reading Group" && zoom.timeText == "Dec 28, 2026 02:30 PM Beijing, Shanghai")
        precondition(!String(describing: zoom).contains("dont-keep-this"))

        let english = MeetingNotice.parse("""
        Subject: Building Tomorrow’s Cities
        Date & Time: Next Wednesday from 10 AM to 11 AM
        Where: Seminar Room 207
        Speaker: Example Presenter
        """)
        precondition(english.isNotice && english.title == "Building Tomorrow’s Cities")
        precondition(english.timeText == "Next Wednesday from 10 AM to 11 AM")
        precondition(english.location == "Seminar Room 207")
        let startsEnds = MeetingNotice.parse("Topic: Lab meeting\nDate: Tomorrow\nStarts: 2 PM\nEnds: 3 PM")
        precondition(startsEnds.title == "Lab meeting" && startsEnds.timeText == "Tomorrow 2 PM–3 PM")
        let short = MeetingNotice.parse("Research group\nNext Wednesday 2 PM\nZoom ID: 000000002")
        precondition(short.title == "Research group" && short.timeText == "Next Wednesday 2 PM")

        let talk = MeetingNotice.parse("""
        【学术讲座预告】
        【报告题目】Statistics in Medicine
        主讲人：示例老师
        日期：2026年12月28日（周一）
        开始时间：14:30
        结束时间：16:00
        线下地点：示例楼 B001
        报告摘要：明天9点联系工作人员
        联系人：示例联系人 00000000000
        """)
        precondition(talk.title == "Statistics in Medicine" && talk.location == "示例楼 B001")
        precondition(talk.meetingID.isEmpty && talk.platform.isEmpty && talk.meetingURL.isEmpty)
        precondition(talk.timeText == "2026年12月28日(周一) 14:30–16:00")
        let inline = MeetingNotice.parse("讲座主题：统计分析；时间：明天下午两点到三点；地点：教室 102，Zoom 会议号：000 000 0003，密码: 000000")
        precondition(inline.title == "统计分析" && inline.location == "教室 102")
        precondition(inline.timeText == "明天下午两点到三点")
        precondition(inline.platform == "Zoom" && inline.meetingID == "0000000003")
        let loose = MeetingNotice.parse("明天下午三点讨论论文，腾讯会议号 000-000-001，链接：https://meeting.tencent.com/dm/Example_0。会议密码：example-only")
        precondition(loose.title == nil && loose.timeText == "明天下午三点讨论论文")
        precondition(loose.meetingID == "000000001" && loose.meetingURL == "https://meeting.tencent.com/dm/Example_0")
        let chinese = MeetingNotice.parse("主题：组会 时间：周三下午三点 会议号：０００ ００００ ０００５ 加入Zoom会议：https://zoom.us/j/00000000005?pwd=Example，密码：example-only")
        precondition(chinese.title == "组会" && chinese.meetingID == "00000000005")
        precondition(chinese.platform == "Zoom" && chinese.meetingURL == "https://zoom.us/j/00000000005?pwd=Example")
        precondition(chinese.timeText == "周三下午三点")
        let generic = "下周二下午两点半到四点和示例老师讨论论文"
        let simple = MeetingNotice.parse(generic)
        precondition(!simple.isNotice && simple.title == nil && simple.timeText == generic)
        let compact = MeetingNotice.parse("读书会\n明晚七点半\nZoom：000-000-001\n口令：\n111111")
        precondition(compact.title == "读书会" && compact.timeText == "明晚七点半")
        precondition(compact.meetingID == "000000001" && !String(describing: compact).contains("111111"))
        precondition(MeetingNotice.parse("明天9点联系 00000000000").meetingID.isEmpty)
        precondition(MeetingNotice.parse("订单号：00000000000").meetingID.isEmpty)
        precondition(MeetingNotice.parse("腾讯会议 2026/12/28").meetingID.isEmpty)
        let conflict = MeetingNotice.parse("腾讯会议：000-000-001\nhttps://example-2.zoom.us/j/000000002")
        precondition(!conflict.warnings.isEmpty && conflict.meetingID == "000000002" && conflict.platform == "Zoom")
        let multiple = MeetingNotice.parse("https://meeting.tencent.com/dm/ExampleOnly\nhttps://zoom.us/j/000000002\n会议号 000000001")
        precondition(!multiple.warnings.isEmpty && multiple.platform == "腾讯会议" && multiple.meetingID.isEmpty)
        for value in [
            "https://meeting.tencent.com/dm/Example_Only", "https://voovmeeting.com/dm/Example2?x=000",
            "https://sub.zoom.us/j/000000001", "https://zoom.com.cn/j/00000000006?pwd=Example",
            "https://zoom.com/my/ExampleOnlyMeeting", "https://zoom.us/wc/join/0000000003?pwd=Example",
            "https://zoom.us/wc/000000001/join", "https://zoom.us/w/0000000003"
        ] { precondition(MeetingNotice.safeURL(value)?.absoluteString == value) }
        // A valid meeting host with a user component must also be rejected.
        var withUser = URLComponents(string: "https://zoom.us/j/000000001")!
        withUser.user = "evil.example"
        for value in [
            "https://zoom.us.evil.example/j/000000001", "https://zoom.us@evil.example/j/000000001",
            withUser.string!, "https://notzoom.us/j/000000001",
            "https://zoom.us/j/000000001/../redirect", "https://zoom.us/j/000",
            "https://zoom.us/redirect?url=https://zoom.us/j/000000001", "https://zoom.us:444/j/000000001",
            "https://zoom.us/s/000000001","https://zoom.us/j/000000001?zak=host-only",
            "https://zoom.us/j/000000001%0a", "https://zoom.us\\@example.com/j/000000001",
            "https://meeting.tencent.com.example/dm/ExampleOnly", "http://meeting.tencent.com/dm/ExampleOnly",
            "javascript:alert(0)", "file:///example.invalid/offline", "https://example.com"
        ] {
            precondition(MeetingNotice.safeURL(value) == nil)
            precondition(MeetingNotice.parse(value).meetingURL.isEmpty)
        }
        print("PASS single-line input, WeChat talks, Tencent and Zoom notices, conflict and link checks")
    }
}
