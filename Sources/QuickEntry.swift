// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// One tentative event. This layer has no calendar, pasteboard or file access.
struct QuickEntry {
    var item: DeadlineItem
    var warnings: [String]
    var reveal: Bool

    static let limit = 16_384
    private static func has(_ pattern: String, in text: String) -> Bool {
        text.range(of: pattern, options: [.regularExpression, .caseInsensitive]) != nil
    }

    // Ordinary short titles should keep the kind, day and time chosen in the grid.
    static func shouldRecognize(_ text: String) -> Bool {
        text.utf16.count > 180 || has(MeetingNotice.englishTime, in: text) || has(PhraseTime.lunarHint, in: text) ||
        has(RepeatPhrase.hint, in: text) || has(
            #"[\r\n\u2028\u2029]|://|会议(?:号|编号|号码)|会议\s*ID|腾讯会议|zoom\s*(?:会议|号码?|ID|[:：0-9])|meeting\s*(?:id|number)|密码|口令|pass(?:code|word)|(?:时间|地点|主题|题目)[:：]|今天|明天|后天|今日|明日|[今明后][早晚]|(?:周|星期|礼拜)[一二三四五六日天末1-7]|每年|全天|月底|下个?月|[0-9０-９零〇一二三四五六七八九十两]+(?:月|[点时]|[:：][0-9０-９]{2}|[./-][0-9]{1,2}(?![0-9]))"#, in: text)
    }

    /// Only fill a date if the rest of the sentence contains no other date.
    /// The selected day is a fallback for incomplete drafts, never the year
    /// from which to start an annual rule.
    private static func lunarPreview(_ text: String, now: Date, calendar: Calendar) -> (LunarBirthday, PhraseTime)? {
        guard let fields = PhraseTime.lunarFields(in: text) else { return nil }
        let rule = LunarBirthday(month: fields.month, day: fields.day, isLeapMonth: fields.leap)
        guard rule.isValid else { return nil }
        var time = PhraseTime.parse(fields.remainder, now: now, calendar: calendar)
        guard time.day == nil, !time.needsConfirmation else { return nil }
        let year = LunarBirthday.year(of: now, timeZone: calendar.timeZone)
        let today = calendar.startOfDay(for: now)
        for y in year...(year + 1) {
            guard let date = rule.occurrence(in: y, timeZone: calendar.timeZone) else { return nil }
            if date >= today {
                time.day = date
                return (rule, time)
            }
        }
        return nil
    }

    static func parse(_ text: String, selected: Date, now: Date, calendar: Calendar) -> QuickEntry {
        guard text.utf16.count <= limit else {
            return Self(item: DeadlineItem(title: "", due: selected),
                        warnings: ["通知过长，请只粘贴一场的主题、时间、地点和入会信息。"], reveal: false)
        }
        let notice = MeetingNotice.parse(text)
        let mentionsLunar = has(PhraseTime.lunarHint, in: notice.timeText)
        let lunar = mentionsLunar && !notice.isNotice ? lunarPreview(notice.timeText, now: now, calendar: calendar) : nil
        let repetition = mentionsLunar ? nil : RepeatPhrase.parse(notice.timeText, selected: selected, now: now, calendar: calendar)
        let time = lunar?.1 ?? repetition?.time ?? PhraseTime.parse(notice.timeText, now: now, calendar: calendar)
        var warnings = notice.warnings + time.warnings
        let details = MeetingDetails(location: notice.location, platform: notice.platform,
                                     meetingID: notice.meetingID, meetingURL: notice.meetingURL)
        let body = notice.title ?? time.remainder
        let edges = CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "，,。；;：:、-—｜|"))
        var title = body.trimmingCharacters(in: edges)
        let automaticAnnual = repetition == nil || repetition?.rule == RepeatRule(frequency: .yearly)
        let annual = automaticAnnual && time.start == nil && !notice.isNotice && (!mentionsLunar || lunar != nil) &&
            !has(#"生日会|生日宴|生日聚|生日派对|庆祝|聚餐|晚餐|晚饭|蛋糕|礼物|买|提醒|\b(?:party|dinner|lunch|celebrat(?:e|ion)|gift|cake|remind(?:er)?|buy)\b"#, in: title)
        let birthday = title.contains("生日") || (time.day != nil && has(#"\bbirthday$|^birthday\s+of\b"#, in: title))
        let anniversary = title.contains("纪念日") || (time.day != nil && has(#"\banniversary$"#, in: title))
        let special: SpecialDay? = annual && birthday ? .birthday : (annual && anniversary ? .anniversary : nil)
        let explicit = EventClassification.forTitle(body).deadlineHint ||
            (repetition?.rule?.until == nil && notice.timeText.contains("截至")) ||
            has(#"最迟|最晚|交稿|截稿|(?:点半?|时|[0-9]{2}|周[一二三四五六日天]|[日号天])\s*(?:之?前|以前)(?!往|去)"#, in: notice.timeText)
        let deadline = special == nil && !time.allDay && time.end == nil &&
            (explicit || (!notice.isNotice && has(#"提交|上交|交论文|交报告|交材料|交作业|交初稿|交周报|^submit\b"#, in: title)))
        if explicit && !deadline { warnings.append("同时提到了截止和行程，请核对事项类型。") }
        if special == nil && lunar != nil { warnings.append("仅创建本次行程，请确认日期。") }
        if notice.title == nil {
            func strip(_ pattern: String) {
                title = title.replacingOccurrences(of: pattern, with: " ", options: [.regularExpression,.caseInsensitive])
                    .trimmingCharacters(in: edges)
            }
            strip(#"^(?:请|帮我|帮忙|记一下|提醒我|安排一下|安排一个|新增|添加|记得|我要|我想|需要|在\s+|于\s+|\s)+"#)
            if deadline {
                strip(#"(?<![a-z])(?:ddl|deadline|due)(?![a-z])|截止(?:时间|日期)?|截至|最迟|最晚"#)
                strip(#"^(?:之?前(?!往|去|台|端|景|期|沿|后)|以前)\s*|(?:之?前|以前)$"#)
            }
            if special != nil {
                strip(#"每年"#)
                strip(#"^是|是$"#)
                if special == .birthday { strip(#"的?\s*生日$|^生日(?:是)?"#) }
                if special == .birthday { strip(#"(?:['’]s\s+)?\bbirthday$|^birthday\s+(?:of\s+)?"#) }
            }
            strip(#"\s+(?:是|在|于|从)$|(?<=\p{Han})\s+(?=\p{Han})"#)
        }
        // Never fall back to using an entire invitation as a calendar title.
        if title.count > 160 || has(#"https?[:：]|密码|口令|pass(?:word|code)|会议号|meeting\s*id|[0-9]{9,}|[前后]往.*入会|点击链接|[\r\n]"#, in: title) ||
            (notice.title == nil && (time.remainder.count > 90 || (text.contains("\n") && time.start == nil && time.day == nil))) {
            title = ""
        }
        if title.isEmpty { warnings.append("请补充事项名称。") }
        let day = time.day ?? calendar.startOfDay(for: selected)
        if time.day == nil { warnings.append("日期未确定，暂用周历选中的日期。") }
        func place(_ clock: Date, on date: Date) -> Date {
            let hm = calendar.dateComponents([.hour, .minute], from: clock)
            return calendar.date(bySettingHour: hm.hour ?? 0, minute: hm.minute ?? 0, second: 0, of: date) ?? date
        }
        let allDay = time.allDay || special != nil
        var start = day
        var end: Date?
        if allDay {
            end = calendar.date(byAdding: .day, value: 1, to: day)
        } else {
            start = place(time.start ?? selected, on: day)
            if time.start == nil && !time.needsConfirmation { warnings.append("具体时间未确定，请核对下方时间。") }
            if !deadline {
                if let from = time.start, let to = time.end {
                    end = start.addingTimeInterval(to.timeIntervalSince(from))
                } else if time.start == nil, let duration = time.durationMinutes {
                    end = start.addingTimeInterval(TimeInterval(duration * 60))
                } else {
                    end = start.addingTimeInterval(3600)
                    warnings.append("暂按 1 小时安排，请确认结束时间。")
                }
            }
        }
        if special == nil, (end ?? start) < now, time.day != nil {
            warnings.append("日期或时间已过，请核对。")
        }
        var item = DeadlineItem(title: title, due: start, end: end, allDay: allDay ? true : nil)
        item.special = special
        if special == nil { item.repeatRule = repetition?.rule }
        if special != nil { item.lunar = lunar?.0 }
        item.meeting = details.isEmpty ? nil : details
        return Self(item: item, warnings: warnings, reveal: time.day != nil && (allDay || time.start != nil))
    }
}
