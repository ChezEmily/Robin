// SPDX-License-Identifier: GPL-3.0-only
import Foundation
import Observation
import os

/// UI preference only. Never use a localized string as a storage or calendar key.
enum AppLanguage: String, CaseIterable, Sendable {
    case chinese = "zh-Hans"
    case english = "en"
    case system

    static let key = "interface.language"
    static var current: Self { state.selection }
    static var isEnglish: Bool { current.usesEnglish }
    static var locale: Locale { isEnglish ? en : zh }
    private static let en = Locale(identifier: "en_US")
    private static let zh = Locale(identifier: "zh_CN")
    private static let state = LanguageState()
    private static let systemEnglish = !(Locale.preferredLanguages.first ?? "en").lowercased().hasPrefix("zh")

    var usesEnglish: Bool {
        self == .english || (self == .system && Self.systemEnglish)
    }

    var label: String {
        switch self {
        case .chinese: return "简体中文"
        case .english: return "English"
        case .system: return L("跟随系统", "System Default")
        }
    }

    @MainActor static func load(from defaults: UserDefaults) {
        state.selection = defaults.string(forKey: key).flatMap(Self.init(rawValue:)) ?? .system
    }

    @MainActor static func select(_ language: Self, defaults: UserDefaults) {
        defaults.set(language.rawValue, forKey: key)
        state.selection = language
    }
}

// Calendar reads and recognition may build temporary display values off the
// main thread. SwiftUI observes the selection without recreating draft editors.
@Observable
private final class LanguageState: Sendable {
    @ObservationIgnored private let value = OSAllocatedUnfairLock(initialState: AppLanguage.chinese)
    var selection: AppLanguage {
        get {
            access(keyPath: \.selection)
            return value.withLock { $0 }
        }
        set {
            guard value.withLock({ $0 != newValue }) else { return }
            withMutation(keyPath: \.selection) { value.withLock { $0 = newValue } }
        }
    }
}

func L(_ chinese: String, _ english: String) -> String {
    AppLanguage.isEnglish ? english : chinese
}
