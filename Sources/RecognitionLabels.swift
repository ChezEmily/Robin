// SPDX-License-Identifier: GPL-3.0-only
import Foundation

/// The parsers keep their original warnings. Translate only when rendering
/// so switching languages never reinterprets dates or overwrites a draft.
enum RecognitionLabels {
    static func warning(_ source: String) -> String {
        guard AppLanguage.isEnglish else { return source }
        switch source {
        // QuickEntry
        case "通知过长，请只粘贴一场的主题、时间、地点和入会信息。":
            return "The notice is too long. Paste only the title, time, location, and joining details for one event."
        case "同时提到了截止和行程，请核对事项类型。":
            return "The text mentions both a deadline and an event. Check the item type."
        case "仅创建本次行程，请确认日期。":
            return "Only this occurrence will be added. Check the date."
        case "请补充事项名称。":
            return "Enter a title."
        case "日期未确定，暂用周历选中的日期。":
            return "No clear date found. Using the date selected in Week."
        case "具体时间未确定，请核对下方时间。":
            return "No exact time found. Check the time below."
        case "暂按 1 小时安排，请确认结束时间。":
            return "Assuming a one-hour event. Check the end time."
        case "日期或时间已过，请核对。":
            return "This date or time is in the past. Check the schedule."

        // MeetingNotice
        case "通知较长，只识别了开头部分。":
            return "The notice is long. Only the beginning was processed."
        case "有链接无法确认为 Zoom 或腾讯会议入会地址，已略过。":
            return "A link was skipped because it couldn’t be verified as a Zoom or Tencent Meeting invitation."
        case "发现多个入会链接或会议号不一致，请核对会议详情。":
            return "Multiple joining links or conflicting meeting IDs found. Check the meeting details."
        case "检测到多个主题，请一次粘贴一场会议。":
            return "Multiple topics found. Paste one meeting at a time."
        case "只找到结束时间，请补充开始时间。":
            return "Only the end time was found. Enter a start time."

        // PhraseTime
        case "通知较长，请只保留一场会议的日期和时间。":
            return "The notice is long. Keep only the date and time for one meeting."
        case "请核对农历月日，每次只填写一个日期。":
            return "Check the lunar month and day. Enter one date at a time."
        case PhraseTime.repeatReview:
            return "No repeat rule was applied. Check the first date, repeat frequency and end condition."
        case "日期范围不明确，请指定哪一天。":
            return "The date range is unclear. Choose a specific day."
        case "通知时区与本地时间不同或不明确，请换算后填写。":
            return "The time zone is different or unclear. Convert the time to local time."
        case "请确认截止日是否包含当天，并补充截止时刻。":
            return "Check whether the deadline includes that day and enter the exact time."
        case "识别到多个日期，请一次只填写一件事。":
            return "Multiple dates found. Enter one item at a time."
        case "日期无效，请核对年月日。":
            return "Invalid date. Check the year, month, and day."
        case "日期与星期不一致，请核对。":
            return "The date and weekday don’t match. Check the date."
        case "请核对时长或提醒时间。":
            return "Check the duration or reminder time."
        case "请核对行程时长。":
            return "Check the event duration."
        case "检测到多个时段，请一次填写一场。":
            return "Multiple time slots found. Enter one event at a time."
        case "时间不止一个，请确认起止时刻。":
            return "Multiple times found. Check the start and end times."
        case "只识别到大致时段，请补充具体时间。":
            return "Only an approximate time was found. Enter the exact time."
        case "同时出现全天和具体时间，请核对。":
            return "Both all-day and specific times were found. Check the schedule."
        case "开始时间无效，请重新填写。":
            return "Enter a valid start time."
        case "未注明上午或下午，请确认时间。":
            return "AM or PM wasn’t specified. Check the time."
        case "结束时间无效，请重新填写。":
            return "Enter a valid end time."
        case "结束时间早于或等于开始时间，请确认是否跨天。":
            return "The end time is at or before the start time. Does the event end the next day?"
        case "时长与起止时间不一致，请核对。":
            return "The duration doesn’t match the start and end times."
        default:
            if let match = source.wholeMatch(of: #/时长为 ([0-9]+) 分钟，请补充开始时间。/#) {
                return "Enter the start time for this \(match.1)-minute event."
            }
            return source
        }
    }
}
