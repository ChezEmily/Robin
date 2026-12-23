// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// Extract an editable draft. Never follow URLs, read the pasteboard or retain the invitation.
struct MeetingNotice {
    var title: String?
    var location = ""
    var platform = ""
    var meetingID = ""
    var meetingURL = ""
    var timeText = ""
    var warnings = [String]()
    var isNotice = false

    private static let zoom = "Zoom"
    private static let tencent = "腾讯会议"
    private static let edges = CharacterSet.whitespacesAndNewlines.union(
        CharacterSet(charactersIn: "，、,:：;；|｜•·"))
    private static func trimmed(_ text: String) -> String {
        text.trimmingCharacters(in: edges)
    }
    private static func regex(_ pattern: String) -> NSRegularExpression {
        // Only constant patterns from this file are passed here.
        try! NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
    }
    private static func matches(_ value: String, _ pattern: String) -> Bool {
        value.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    /// Only offer links to meeting endpoints. An arbitrary page or redirect on
    /// a trusted host is not a meeting. Validate the *raw* authority as well as
    /// the parsed host, before any mapping of Unicode or percent escapes.
    static func invitation(_ text: String) -> (url: URL, provider: String, id: String)? {
        let raw = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard raw.utf8.count <= 4096, raw.utf8.allSatisfy({ $0 > 32 && $0 < 127 }),
              !raw.contains("\\"), !matches(raw, #"%0[ad]"#),
              matches(raw, #"^https://(?:[a-z0-9-]+\.)+[a-z]+(?::443)?/"#),
              let url = URL(string: raw, encodingInvalidCharacters: false),
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "https", parts.user == nil, parts.password == nil,
              parts.port == nil || parts.port == 443, let host = parts.host?.lowercased() else { return nil }
        func belongsTo(_ domain: String) -> Bool {
            host == domain || host.hasSuffix("." + domain)
        }
        let path = parts.percentEncodedPath
        if ["zoom.us", "zoom.com", "zoom.com.cn"].contains(where: belongsTo) {
            // A host's start URL and access token do not belong in a participant's event.
            guard parts.queryItems?.contains(where: { $0.name.lowercased() == "zak" }) != true else { return nil }
            if matches(path, #"^/(?:j|w|wc/join)/[0-9]{9,11}/?$|^/wc/[0-9]{9,11}/join/?$"#) {
                return (url, zoom, path.filter(\.isNumber))
            }
            if matches(path, #"^/(?:wc/)?join/?$"#),
               let id = parts.queryItems?.first(where: { $0.name.lowercased() == "confno" })?.value,
               matches(id, #"^[0-9]{9,11}$"#) {
                return (url, zoom, id)
            }
            if matches(path, #"^/my/[a-z0-9][a-z0-9._-]*/?$"#) { return (url, zoom, "") }
        }
        if belongsTo("meeting.tencent.com") || belongsTo("voovmeeting.com") {
            // The opaque invitation token cannot be used as a numeric meeting ID.
            if matches(path, #"^/(?:dm|dw|s)/[a-z0-9_-]+/?$"#) { return (url, tencent, "") }
            if matches(path, #"^/join/[0-9]{9,11}/?$"#) { return (url, tencent, path.filter(\.isNumber)) }
        }
        return nil
    }
    static func safeURL(_ value: String) -> URL? { invitation(value)?.url }

    private static let links = regex(#"(?<![a-z0-9+.-])(?:[a-z][a-z0-9+.-]{0,30}://|www\.)[^\s<>"“”‘’《》【】（）\p{Han}，；。！？、]+"#)
    private static let providers = #"(?:腾讯会议|VooV(?:[ \t]*Meeting)?|Tencent[ \t]*Meeting|Zoom)"#
    private static let numberValue = #"[ \t:#：＃]*([0-9](?:[ \t\-–—]*[0-9]){8,10})(?![0-9]|[:点时/])"#
    private static let numbers = regex(
        #"(?:[#＃][ \t]*)?(?:("# + providers + #")[ \t]*)?(?:会议(?:室)?[ \t]*(?:号码?|ID|编号)|入会号|Meeting[ \t]*(?:ID|Number)|会号|会议代码)"# + numberValue)
    private static let shortNumbers = regex(
        #"(?:[#＃][ \t]*)?("# + providers + #")(?:[ \t]*会议)?(?:[ \t]*(?:ID|号码?|接入号|编号))?"# + numberValue)
    private static let password = regex(
        #"(?:入会|会议|参会|访问|加入|主持人)?(?:密码|口令|密碼|Pass[ \t]*(?:code|word)|\bPWD\b)(?:[ \t]*[:：=是为][ \t]*(?:\n[ \t]*(?=[a-z0-9]))?|[ \t]+|(?=[0-9]))[^\s,，;；]+"#)
    private static let fields = [
        #"(?:学术讲座|学术报告|讲座|会议|报告会|报告|活动|研讨会|分享|演讲|课程|培训|专题)?(?:名称|主题|标题|题目|题名)|(?:meeting |lecture |talk |seminar |event )?(?:topic|subject|title|name)"#,
        #"(?:会议|讲座|报告|活动|上课|开会|举办|开始|召开|报告会|研讨会|课程|培训|分享|开讲|直播)?(?:日期|时间|时段)|(?:meeting |start |lecture |event )?(?:time|date(?:[ \t]*(?:&|and)[ \t]*time)?)|\b(?:when|starts?)"#,
        #"(?:结束|散会)时间|\bends?(?: time)?"#,
        #"(?:线下|会议|讲座|报告|活动|上课|开会|举办|报告会|地点|研讨会|课程|培训)?(?:地点|地址)|会场|会议室|教室|location|venue|room|address|place|\bwhere"#,
        #"报告人|报告者|主讲人?|演讲者|讲者|主持人?|组织者|嘉宾|摘要|简介|内容|联系人|联系方式|电话|邮箱|单位|备注|主办方|主办单位|主讲人简介|报告摘要|嘉宾介绍|参会方式|参与方式|入会方式|会议链接|线上链接|参会链接|入会链接|讲座链接|直播链接|链接|线上会议|会议形式|形式|报名方式|报名时间|报名截止时间|speaker|host|organizer|abstract|contact|description|join link|link|password|passcode|会议密码|入会密码|密码|会议号|会议ID|meeting id|线上"#,
        #"学术报告|学术讲座|学术报告会|讲座|讲座预告|报告会|研讨会|seminar|lecture"#
    ]
    private static let markers = regex(
        #"(?:【|\[)?("# + fields.map { "(?:" + $0 + ")" }.joined(separator: "|") +
        #")[ \t]*(?:[】\]][ \t]*[:：]?|[:：])[ \t]*"#)
    // Also used for single-line quick entry. Avoid matching fragments of titles.
    static let englishTime = #"\b(?:today|tomorrow|yesterday|all[ -]day|(?:mon|tues|wednes|thurs|fri|satur|sun)day|(?:next|this|last)\s+(?:mon|tue|wed|thu|fri|sat|sun)|[0-9]{1,2}\s*(?:am|pm)|(?:jan|feb|mar|apr|may|jun|jul|aug|sep|oct|nov|dec)[a-z]{0,6}\.?\s+[0-9]{1,2}(?:st|nd|rd|th)?)\b(?!\.[a-z]|['’]s\b)"#
    private static let hasTime = englishTime + #"|今天|明天|后天|明早|明晚|今晚|(?:星期|周|礼拜)[一二三四五六日天]|[0-9]{1,2}月[0-9]{1,2}|[0-9]{1,2}:[0-9]{2}|[0-9]{4}[./-][0-9]|[零一两二三四五六七八九十0-9]+[点时]"#
    private static let boilerplate = #"邀请(?:您|你)?(?:参加|加入|参与)|(?:点击|单击|复制|打开).{0,24}(?:链接|入会|会议列表|腾讯会议|邀请)|^(?:join (?:the )?(?:zoom|meeting|via|by|from)|find your local|one tap mobile|dial by|more ways to join|meeting info|会议邀请|加入(?:腾讯|Zoom)?会议|加入\s*Zoom|扫码|拨号|快速拨号|通过电话|欢迎|请点击|[+][0-9])|is inviting you|https?://"#

    static func parse(_ text: String) -> MeetingNotice {
        var result = MeetingNotice()
        var raw = String(text.prefix(24000)).replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        if raw.count < text.count && text.count > 24000 {
            result.warnings.append("通知较长，只识别了开头部分。")
        }
        // Replace recognisable spans with whitespace before date and title extraction.
        func remove(_ re: NSRegularExpression, action: ([String]) -> Void) {
            let source = raw as NSString
            let range = NSRange(location: 0, length: source.length)
            let found = re.matches(in: raw, range: range)
            if found.isEmpty { return }
            let clean = NSMutableString(string: raw)
            for hit in found {
                action((0..<hit.numberOfRanges).map { i in
                    let part = hit.range(at: i)
                    return part.location == NSNotFound ? "" : source.substring(with: part)
                })
            }
            for hit in found.reversed() { clean.replaceCharacters(in: hit.range, with: " ") }
            raw = clean as String
        }
        var inviteCount = 0
        var skippedLink = false
        remove(links) { pieces in
            var candidate = pieces[0]
            while let tail = candidate.last, ".,;!?：:)]}'»".contains(tail) { candidate.removeLast() }
            guard let link = invitation(candidate) else {
                if matches(candidate, #"zoom\.|meeting\.tencent|voovmeeting"#) { skippedLink = true }
                return
            }
            guard result.meetingURL != candidate else { return }
            inviteCount += 1
            if inviteCount == 1 {
                result.platform = link.provider
                result.meetingURL = candidate
                result.meetingID = link.id
            }
        }
        if skippedLink { result.warnings.append("有链接无法确认为 Zoom 或腾讯会议入会地址，已略过。") }
        raw = raw.folding(options: .widthInsensitive, locale: Locale(identifier: "zh_CN"))
            .replacingOccurrences(of: "\u{a0}", with: " ")
        remove(password) { _ in }
        var ids = [(provider: String, id: String)]()
        func collect(_ pieces: [String]) {
            let provider = pieces[1].isEmpty ? "" : pieces[1].lowercased() == "zoom" ? zoom : tencent
            ids.append((provider, pieces[2].filter(\.isNumber)))
        }
        remove(shortNumbers, action: collect)
        remove(numbers, action: collect)
        let ambiguous = inviteCount > 1 || Set(ids.map(\.id)).count > 1 ||
            Set(ids.map(\.provider).filter { !$0.isEmpty }).count > 1 ||
            ids.contains { (!$0.provider.isEmpty && !result.platform.isEmpty && $0.provider != result.platform) ||
                (!result.meetingID.isEmpty && $0.id != result.meetingID) }
        if ambiguous {
            result.warnings.append("发现多个入会链接或会议号不一致，请核对会议详情。")
        } else if let item = ids.first {
            result.meetingID = item.id
            if result.platform.isEmpty { result.platform = ids.first(where: { !$0.provider.isEmpty })?.provider ?? "" }
        }
        if result.platform.isEmpty {
            let isZoom = matches(raw, #"(?<![a-z])zoom(?![a-z])"#)
            let isTencent = matches(raw, #"腾讯会议|VooV Meeting|Tencent Meeting"#)
            if isZoom != isTencent { result.platform = isZoom ? zoom : tencent }
        }
        result.isNotice = !result.meetingID.isEmpty || !result.meetingURL.isEmpty
        if result.isNotice {
            // In WeChat single-line forwards, the join prompt often follows the time directly.
            raw = raw.replacingOccurrences(of: #"(?i)(?:加入\s*(?:Zoom|腾讯)\s*会议|Join (?:the )?Zoom Meeting|(?:点击|单击)链接入会|复制该信息)"#,
                                           with: "\n$0", options: .regularExpression)
        }
        // Explicit field boundaries also handle notices pasted as one long line.
        raw = raw.replacingOccurrences(of: #"(地点|会场|地址)\s*(?:定在|设在|在|为|是)\s*"#,
                                       with: "$1:", options: .regularExpression)
        let separated = markers.stringByReplacingMatches(in: raw, range: NSRange(raw.startIndex..., in: raw),
                                                        withTemplate: "\n$1:")
        var lines = [String]()
        var times = [String]()
        var pending: Int?
        var heading: String?
        var structured = false
        for part in separated.components(separatedBy: .newlines) {
            var line = part.trimmingCharacters(in: .whitespaces)
            guard !line.isEmpty else { continue }
            var kind: Int?
            if let colon = line.firstIndex(of: ":") {
                let key = String(line[..<colon])
                if let index = fields.firstIndex(where: { matches(key, "^(?:" + $0 + ")$") }) {
                    kind = index
                    pending = nil
                    line = trimmed(String(line[line.index(after: colon)...]))
                    if index != 4 { structured = true }
                    if line.isEmpty { pending = index == 4 ? nil : index; continue }
                }
            }
            if kind == nil, let field = pending { kind = field; pending = nil }
            line = trimmed(line)
            if line.isEmpty || matches(line, boilerplate) { continue }
            switch kind {
            case 0:
                if result.title == nil { result.title = line }
                else if result.title != line { result.warnings.append("检测到多个主题，请一次粘贴一场会议。") }
            case 1: times.append(line)
            case 2:
                if let last = times.popLast() { times.append(last + "–" + line) }
                else { times.append(line); result.warnings.append("只找到结束时间，请补充开始时间。") }
            case 3:
                if result.location.isEmpty && !matches(line, #"^(?:线上|在线|腾讯会议|zoom|zoom meeting)$"#) {
                    result.location = line
                }
            case 4: continue
            case 5: if heading == nil { heading = line }
            default:
                if !matches(line, #"^(?:【.*通知】|[#]?(?:腾讯会议|Zoom(?: Meeting|会议)?)(?:链接|入会链接)?|[-—=_]+)$"#) {
                    lines.append(line)
                }
            }
        }
        result.isNotice = result.isNotice || structured
        if result.title == nil { result.title = heading }
        let hasDateLine = !times.isEmpty || lines.dropFirst().contains(where: { matches($0, hasTime) })
        if result.title == nil && result.isNotice && hasDateLine, let first = lines.first,
           first.count <= 120, !matches(first, hasTime), !matches(first, #"问好|好[!！]|^各位|^尊敬|^通知|^学术讲座$"#) {
            result.title = first
        }
        if !times.isEmpty { result.timeText = times.joined(separator: " ") }
        else if result.title != nil || lines.count > 1 && result.isNotice {
            result.timeText = lines.filter { matches($0, hasTime) }.joined(separator: " ")
        } else { result.timeText = lines.joined(separator: " ") }
        result.timeText = trimmed(result.timeText)
        // Limit unlabelled places to recognizable venues, leaving ordinary
        // verbs such as “在准备” and phrases like “在周三” intact.
        if result.location.isEmpty && result.title == nil && result.timeText.count <= 180 {
            let venue = regex(#"(?:在|于)\s*([\p{Han}a-z0-9·\-]{0,16}?(?:会议室|教室|报告厅|图书馆|办公室|体育馆|球馆|实验室|咖啡厅|咖啡馆|大楼|楼|校区)(?:\s*[a-z]?\-?[0-9]{1,5}[a-z]?(?:室|号)?)?)\s*(?=和|跟|与|开|上课|讨论|听|做|参加|见|打|讲|[,，。;；]|$)"#)
            if let match = venue.firstMatch(in: result.timeText, range: NSRange(result.timeText.startIndex..., in: result.timeText)) {
                let value = result.timeText as NSString
                result.location = value.substring(with: match.range(at: 1))
                result.timeText = trimmed(value.replacingCharacters(in: match.range, with: " "))
            }
        }
        return result
    }
}
