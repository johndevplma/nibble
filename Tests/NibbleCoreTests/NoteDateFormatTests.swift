import Foundation
import Testing
@testable import NibbleCore

@Suite struct NoteDateFormatTests {
    let locale = Locale(identifier: "en_US")
    var cal: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "UTC")!
        return c
    }
    func d(_ y: Int, _ m: Int, _ day: Int, _ h: Int = 12, _ min: Int = 0) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: day, hour: h, minute: min))!
    }
    func s(_ date: Date, now: Date) -> String {
        NoteDateFormat.string(for: date, now: now, calendar: cal, locale: locale)
    }

    // Monday, 2 Nov 2026, 15:00 UTC.
    var now: Date { d(2026, 11, 2, 15) }

    @Test func todayShowsTime() {
        #expect(s(d(2026, 11, 2, 9, 41), now: now) == "9:41\u{202F}AM" || s(d(2026, 11, 2, 9, 41), now: now) == "9:41 AM")
        #expect(s(d(2026, 11, 2, 0, 5), now: now).contains("12:05"))
    }

    @Test func yesterday() {
        #expect(s(d(2026, 11, 1, 23, 59), now: now) == "Yesterday")
        #expect(s(d(2026, 11, 1, 0, 1), now: now) == "Yesterday")
    }

    @Test func lastSixDaysShowWeekday() {
        #expect(s(d(2026, 10, 31), now: now) == "Saturday")
        #expect(s(d(2026, 10, 27), now: now) == "Tuesday")
    }

    @Test func olderThisYearShowsMonthDay() {
        #expect(s(d(2026, 10, 26), now: now) == "Oct 26")
        #expect(s(d(2026, 3, 4), now: now) == "Mar 4")
    }

    @Test func previousYearsIncludeYear() {
        #expect(s(d(2025, 12, 30), now: now) == "Dec 30, 2025")
    }

    @Test func futureDatesShowTime() {
        // Clock skew (file from another machine): don't say "Tomorrow" in a list of edits.
        #expect(s(d(2026, 11, 3, 8), now: now).contains("8:00"))
    }
}

@Suite struct NoteTitleEditTests {
    @Test func replacesPlainFirstLine() {
        #expect(NoteTitleEdit.replacingTitle(in: "Old\nbody", with: "New") == "New\nbody")
        #expect(NoteTitleEdit.replacingTitle(in: "", with: "New") == "New")
        #expect(NoteTitleEdit.replacingTitle(in: "Only", with: "  Spaced  ") == "Spaced")
    }

    @Test func keepsHeadingPrefix() {
        #expect(NoteTitleEdit.replacingTitle(in: "# Old\nbody", with: "New") == "# New\nbody")
        #expect(NoteTitleEdit.replacingTitle(in: "## Old", with: "New") == "## New")
        #expect(NoteTitleEdit.replacingTitle(in: "#Hashtag\nx", with: "New") == "New\nx")
    }

    @Test func typedHeadingReplacesLevel() {
        #expect(NoteTitleEdit.replacingTitle(in: "# Old", with: "## New") == "## New")
    }

    @Test func newlinesInTitleBecomeSpaces() {
        #expect(NoteTitleEdit.replacingTitle(in: "Old\nbody", with: "a\nb") == "a b\nbody")
    }
}
