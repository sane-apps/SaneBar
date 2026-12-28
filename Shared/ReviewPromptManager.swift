#if !SETAPP
import Foundation

@MainActor
enum ReviewPromptManager {
    static func recordSuccessfulUse(defaults: UserDefaults = .standard, now: Date = Date(), request: () -> Void) {
        let lastDay = "SaneBarLastRecordedDay"
        let days = "SaneBarSuccessfulUseDays"
        let history = "SaneBarReviewRequests"
        if let last = defaults.object(forKey: lastDay) as? Date,
           Calendar.current.isDate(last, inSameDayAs: now) { return }
        defaults.set(now, forKey: lastDay)
        let count = defaults.integer(forKey: days) + 1
        defaults.set(count, forKey: days)
        guard count >= 3 else { return }

        var dates = (defaults.array(forKey: history) as? [Date] ?? []).filter {
            now.timeIntervalSince($0) < 365 * 86400
        }
        guard dates.count < 3 else { return }
        if let last = dates.last, now.timeIntervalSince(last) < 90 * 86400 { return }
        dates.append(now)
        defaults.set(dates, forKey: history)
        request()
    }
}
#endif
