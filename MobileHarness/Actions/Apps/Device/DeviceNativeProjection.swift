import Foundation
import PlatformKit

/// Device owns formatting and model-facing interpretation of typed native results.
enum DeviceNativeProjection {
    static func clock(_ value: NativeClockReading) throws -> ClockFacts {
        guard value.date.timeIntervalSince1970.isFinite else { throw NativeClockError.invalidTimestamp }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = value.timeZone
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = calendar
        formatter.timeZone = value.timeZone
        formatter.dateFormat = "yyyy-MM-dd'T'HH:mm:ssXXXXX"
        let days = ["Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"]
        return .init(
            localDateTime: formatter.string(from: value.date),
            weekday: days[calendar.component(.weekday, from: value.date) - 1], timeZone: value.timeZone.identifier)
    }
}
