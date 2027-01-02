import Foundation

// What the interface says about a schedule: its hours, the next start and what it can cost. The
// rules themselves are in `Scheduler`.

extension Schedule {
    /// A start takes 10 to 25 minutes, so a new schedule begins it this long ahead.
    public static let usualLeadMinutes = 30

    /// Hours a pod runs per window when it runs all the way through, the lead included.
    public var hoursPerWindow: Double {
        guard let startAt, let stopAt else { return 0 }
        let length = Scheduler.lengthMinutes(from: startAt, to: stopAt)
        return length == 0 ? 0 : Double(length + max(0, leadMinutes ?? 0)) / 60
    }

    public var hoursPerWeek: Double { hoursPerWindow * Double(Set(weekdays).count) }

    /// When the schedule next starts the model, its lead included; nil without one.
    public func nextStart(after now: Date) -> Date? {
        guard enabled, let startAt, hoursPerWindow > 0 else { return nil }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: timezone) ?? .gmt
        let parts = startAt.split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        let lead = TimeInterval(max(0, leadMinutes ?? 0) * 60)
        return weekdays.compactMap { day in
            calendar.nextDate(after: now.addingTimeInterval(lead), matching: DateComponents(hour: parts[0], minute: parts[1], weekday: day + 1),
                              matchingPolicy: .nextTime)
        }.min()?.addingTimeInterval(-lead)
    }
}

/// What a schedule costs when the model runs through every window, in US dollars.
public struct ScheduleCost: Equatable, Sendable {
    public var perDay: Double
    public var perWeek: Double
    public var perMonth: Double

    public init(_ schedule: Schedule, pricePerHour: Double) {
        perDay = schedule.hoursPerWindow * pricePerHour
        perWeek = schedule.hoursPerWeek * pricePerHour
        perMonth = perWeek * 52 / 12
    }

    /// The spending limits it would reach, which would then stop the model.
    public func exceeds(daily: Double?, monthly: Double?) -> (daily: Bool, monthly: Bool) {
        (daily.map { perDay > $0 } ?? false, monthly.map { perMonth > $0 } ?? false)
    }
}

extension ModelRun {
    /// The run as the schedule's rules see it.
    public func podState(inFlight: Int = 0) -> PodState {
        PodState(status: podId == nil ? nil : podStatus, startedAt: startedAt, lastRequestAt: lastRequestAt, engineReady: engineReady,
                 inFlightRequests: inFlight, startedManually: startedManually, idleStoppedAt: idleStoppedAt, paused: false,
                 readyAt: readyAt, heldAt: heldAt, woken: woken, scheduledStarts: scheduledStarts, scheduleTriedAt: scheduleTriedAt)
    }
}
