// SPDX-License-Identifier: GPL-3.0-only
import AppKit

@main
struct Main {
    @MainActor static func main() {
        let args = CommandLine.arguments
        if args.contains("--enable-login") || args.contains("--login-status") {
            print("Login items are disabled.")
            return
        }
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        if args.contains("--isolated-check") {
            guard args[1] == "--isolated-check" else { exit(64) }
            IsolatedCheck.launch(app, arguments: args)
            return
        }
        let access = CalendarAccess(defaults: .standard, readerFactory: { SystemCalendarReader() })
        let delegate = MemoApp(calendarAccess: access)
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}
