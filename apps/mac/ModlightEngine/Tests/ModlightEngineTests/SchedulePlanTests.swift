import Foundation
@testable import ModlightEngine
import Testing

@Suite struct SchedulePlanTests {
    private let schedule = Schedule(enabled: true, timezone: "Europe/Berlin", weekdays: [1, 2, 3, 4, 5], startAt: "08:00", stopAt: "18:00",
                                    idleStopMinutes: 30, maxRuntimeHours: 12, alwaysOn: true, leadMinutes: 30)
    private func date(_ text: String) throws -> Date { try Date(text, strategy: .iso8601) }

    @Test func theNextStartIsTheLeadBeforeTheNextWindow() throws {
        // Tuesday, September 1st 2026; Berlin is two hours ahead of UTC.
        #expect(schedule.nextStart(after: try date("2026-09-01T05:00:00Z")) == (try date("2026-09-01T05:30:00Z")))
        #expect(schedule.nextStart(after: try date("2026-09-01T05:30:00Z")) == (try date("2026-09-02T05:30:00Z")))
        #expect(schedule.nextStart(after: try date("2026-09-04T12:00:00Z")) == (try date("2026-09-07T05:30:00Z")), "Friday to Monday")
        var off = schedule
        off.enabled = false
        #expect(off.nextStart(after: .now) == nil)
        off = schedule
        off.weekdays = []
        #expect(off.nextStart(after: .now) == nil)
    }

    @Test func costsIncludeTheLeadAndMeetTheLimits() {
        let cost = ScheduleCost(schedule, pricePerHour: 1)
        #expect(cost.perDay == 10.5 && cost.perWeek == 52.5 && cost.perMonth == 227.5)
        #expect(cost.exceeds(daily: 10, monthly: nil) == (true, false))
        #expect(cost.exceeds(daily: 10.5, monthly: 200) == (false, true))
        var night = schedule
        (night.startAt, night.stopAt, night.leadMinutes) = ("22:00", "06:00", nil)
        #expect(night.hoursPerWindow == 8)
        (night.startAt, night.stopAt) = ("08:00", "08:00")
        #expect(night.hoursPerWeek == 0)
    }

    /// Every field the server's contract knows survives being saved by the app and sent on.
    @Test func aModelKeepsEveryFieldOfTheContract() throws {
        var model = PriceGuardFlowTests.model()
        model.nativeContextTokens = 1
        model.toolCallParser = "a"
        model.reasoningParser = "b"
        model.preferredGPU = PriceFixture.a4000
        model.expectedPricePerHour = 0.17
        model.otherCards = OtherCards(allowed: true, maxPricePerHour: 0.5)
        model.schedule = schedule
        model.hosting = .anywhere
        model.preferredGPUName = "c"
        model.quant = "d"
        model.engineChoice = .basalt
        let data = try JSONEncoder().encode(model)
        let back = try JSONDecoder().decode(ModlightModel.self, from: data)
        #expect(back.otherCards == model.otherCards && back.schedule == model.schedule)

        let sent = Set(try #require(JSONSerialization.jsonObject(with: data) as? [String: Any]).keys)
        let schema = Spec.root.appending(path: "schema/model.json")
        let contract = try #require(JSONSerialization.jsonObject(with: Data(contentsOf: schema)) as? [String: Any])
        let known = Set(try #require(contract["properties"] as? [String: Any]).keys)
        // Not set for this model: what only API models and measured context profiles carry.
        #expect(known.subtracting(sent).subtracting(["api", "kvProfile"]).isEmpty, "the app drops \(known.subtracting(sent))")
    }
}
