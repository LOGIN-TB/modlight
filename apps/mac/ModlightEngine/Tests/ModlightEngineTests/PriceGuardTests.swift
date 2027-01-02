import Foundation
import Testing
@testable import ModlightEngine

// A start whose chosen card is taken may fall back to other cards, but not to any price: a start
// for a card at 0.79 $/h once ended on one at 7.99 $/h. Above the price step Modlight books
// nothing, offers the pricier cards and keeps trying within the price.

enum PriceFixture {
    /// Community-only, so the order of cards does not depend on the cloud.
    static let gpus = """
    [{"id":"NVIDIA RTX A4000","name":"RTX A4000","manufacturer":"NVIDIA","memory":16,"secure":false,"community":true,"price":{"community":0.17},"availability":"HIGH"},
     {"id":"NVIDIA RTX A5000","name":"RTX A5000","manufacturer":"NVIDIA","memory":24,"secure":false,"community":true,"price":{"community":0.22},"availability":"HIGH"},
     {"id":"NVIDIA H100 80GB HBM3","name":"H100 SXM","manufacturer":"NVIDIA","memory":80,"secure":false,"community":true,"price":{"community":2.69},"availability":"HIGH"}]
    """
    static func catalog() throws -> [RunpodGPUType] {
        try RunpodClient.decoder.decode(RunpodGPUCatalog.self, from: Data(#"{"gpus":\#(gpus)}"#.utf8)).gpus
    }
    static let a4000 = GPUChoice(gpuId: "NVIDIA RTX A4000", cloud: .community)
    static let a5000 = GPUChoice(gpuId: "NVIDIA RTX A5000", cloud: .community)
    static let h100 = GPUChoice(gpuId: "NVIDIA H100 80GB HBM3", cloud: .community)
}

@Suite("Price step for fallback cards")
struct PriceGuardTests {
    @Test func fallbacksUpToTheStepPricierOnesOffered() throws {
        let catalog = try PriceFixture.catalog()
        let g = PodPlan.priceGuard(choices: [PriceFixture.a4000, PriceFixture.h100, PriceFixture.a5000], catalog: catalog, stepPercent: 50)
        #expect(g.wanted?.pricePerHour == 0.17 && g.wanted?.name == "RTX A4000")
        #expect(g.ceiling == 0.255)
        #expect(g.within == [PriceFixture.a4000, PriceFixture.a5000], "the original order, without the pricey one")
        #expect(g.above.map(\.name) == ["H100 SXM"] && g.above.first?.pricePerHour == 2.69)
    }

    @Test func zeroMeansAnyExtraCostAsksAndAnApprovalRaisesTheCeiling() throws {
        let catalog = try PriceFixture.catalog()
        let choices = [PriceFixture.a4000, PriceFixture.a5000, PriceFixture.h100]
        let strict = PodPlan.priceGuard(choices: choices, catalog: catalog, stepPercent: 0)
        #expect(strict.within == [PriceFixture.a4000] && strict.above.map(\.name) == ["RTX A5000", "H100 SXM"])
        let approved = PodPlan.priceGuard(choices: choices, catalog: catalog, stepPercent: 0, maxPricePerHour: 2.69)
        #expect(approved.ceiling == 2.69 && approved.within == choices && approved.above.isEmpty)
    }

    @Test func severalCardsCountTimesThePriceAndAnUnknownPriceNeverBooks() throws {
        let catalog = try PriceFixture.catalog()
        let two = GPUChoice(gpuId: "NVIDIA RTX A5000", cloud: .community, count: 2)
        let unknown = GPUChoice(gpuId: "NVIDIA B200", cloud: .community)
        let g = PodPlan.priceGuard(choices: [PriceFixture.a4000, two, unknown], catalog: catalog, stepPercent: 200)
        #expect(g.ceiling == 0.51)
        #expect(g.within == [PriceFixture.a4000, two] && g.above.isEmpty, "0.44 for two cards is within; B200 has no price")
        #expect(PodPlan.priceGuard(choices: [unknown, PriceFixture.h100], catalog: catalog, stepPercent: 50).within.count == 2,
                "no reference price: nothing held back")
    }
}

@Suite("Starting when the chosen card is taken", .serialized, .enabled(if: ProcessInfo.processInfo.environment["CI"] == nil,
                                                                       "uses the login keychain; runs on a developer Mac"))
struct PriceGuardFlowTests {
    static func model() -> ModlightModel {
        ModlightModel(name: "coder", repoId: "Org/Coder-AWQ", format: .awq, weightBytes: 6e9, nativeContextTokens: 131_072,
                      toolCallParser: nil, reasoningParser: nil, contextTokens: 16_384, preferredGPU: PriceFixture.a4000)
    }

    @Test func pricierCardsAreOfferedNotBookedAndModlightWaitsWithinThePrice() async throws {
        let runpod = SharedRunPod()
        await runpod.setCatalog(PriceFixture.gpus)
        let a = try await TakeOverFlowTests.mac(runpod, tag: "mac-a-aaaa")
        let model = Self.model()
        try await a.manager.save(model)
        defer { a.cleanUp(models: [model.id]) }

        // A4000 and A5000 taken, only the H100 (16 times the price) free: nothing is booked.
        await runpod.setTaken(["NVIDIA RTX A4000", "NVIDIA RTX A5000"])
        let until = Date().addingTimeInterval(3600)
        do {
            try await a.manager.start(model.id, until: until)
            Issue.record("started although only a pricier card was free")
        } catch ModlightError.cardTooExpensive(let wanted, let ceiling, let pricier) {
            #expect(wanted?.name == "RTX A4000" && ceiling == 0.255 && pricier.map(\.name) == ["H100 SXM"])
        }
        #expect(await runpod.createdOn == [], "no pod on the H100")
        var run = await a.manager.state().run(model.id)
        #expect(run.phase == .stopped && run.lastReason == "card-too-expensive" && run.podId == nil)
        #expect(run.waitingForCard?.until == until && run.waitingForCard?.maxPricePerHour == 0.255)
        #expect(run.waitingForCard?.pricier?.first?.pricePerHour == 2.69)

        // Still taken: still waiting, still nothing booked.
        await a.manager.tick()
        #expect(await runpod.createdOn == [])
        #expect(await a.manager.state().run(model.id).waitingForCard != nil)

        // The A5000 comes free (0.22 $/h, within +50 %): the next tick starts on it.
        await runpod.setTaken(["NVIDIA RTX A4000"])
        await a.manager.tick()
        run = await a.manager.state().run(model.id)
        #expect(await runpod.createdOn == ["NVIDIA RTX A5000"])
        #expect(run.podId != nil && run.waitingForCard == nil && run.gpu == PriceFixture.a5000 && run.runUntil == until)
        #expect(run.fellBackFrom == ["RTX A4000"] && run.wantedPricePerHour == 0.17)
        try await a.manager.stop(model.id)
    }

    @Test func anApprovedPriceStartsOnThePricierCardAndAWokenStartWaitsHalfAnHour() async throws {
        let runpod = SharedRunPod()
        await runpod.setCatalog(PriceFixture.gpus)
        let a = try await TakeOverFlowTests.mac(runpod, tag: "mac-a-aaaa")
        let model = Self.model()
        try await a.manager.save(model)
        defer { a.cleanUp(models: [model.id]) }
        await runpod.setTaken(["NVIDIA RTX A4000", "NVIDIA RTX A5000"])

        // A request woke it: nobody to ask, so it waits half an hour instead of booking the H100.
        let before = Date()
        await #expect(throws: ModlightError.self) { try await a.manager.start(model.id, until: nil, manual: false) }
        let waiting = try #require(await a.manager.state().run(model.id).waitingForCard)
        #expect(waiting.manual == false && waiting.until >= before.addingTimeInterval(1790))
        #expect(LocalGateway.failure(for: .cardTooExpensive(wanted: waiting.wanted, ceiling: 0.255, pricier: waiting.pricier ?? []),
                                     model: "coder").code == "card_too_expensive")

        // The user approves the H100's price: it starts there, and the waiting ends.
        try await a.manager.start(model.id, until: Date().addingTimeInterval(3600), maxPricePerHour: 2.69)
        let run = await a.manager.state().run(model.id)
        #expect(await runpod.createdOn == ["NVIDIA H100 80GB HBM3"])
        #expect(run.gpu == PriceFixture.h100 && run.waitingForCard == nil && run.wantedPricePerHour == 0.17)
        try await a.manager.stop(model.id)
    }
}

@Suite("Price rule and schedule of a model", .serialized, .enabled(if: ProcessInfo.processInfo.environment["CI"] == nil,
                                                                   "uses the login keychain; runs on a developer Mac"))
struct ScheduleFlowTests {
    private func mac(_ runpod: SharedRunPod, _ model: ModlightModel) async throws -> TakeOverFlowTests.Mac {
        await runpod.setCatalog(PriceFixture.gpus)
        let mac = try await TakeOverFlowTests.mac(runpod, tag: "mac-a-aaaa")
        try await mac.manager.save(model)
        return mac
    }

    /// A window around now in UTC, from `before` minutes ago to `after` minutes ahead.
    private func window(_ before: Int, _ after: Int, alwaysOn: Bool? = nil, lead: Int? = nil) -> Schedule {
        func at(_ minutes: Int) -> String {
            let parts = Scheduler.localParts(Date().addingTimeInterval(Double(minutes) * 60), timeZone: "UTC")
            return String(format: "%02d:%02d", parts.hour, parts.minute)
        }
        return Schedule(enabled: true, timezone: "UTC", weekdays: Array(0...6), startAt: at(-before), stopAt: at(after),
                        idleStopMinutes: 30, maxRuntimeHours: 12, alwaysOn: alwaysOn, leadMinutes: lead)
    }

    @Test func onlyThisCardWaitsAndTheModelsOwnPriceBooks() async throws {
        let runpod = SharedRunPod()
        var model = PriceGuardFlowTests.model()
        model.otherCards = OtherCards(allowed: false)
        let a = try await mac(runpod, model)
        defer { a.cleanUp(models: [model.id]) }
        await runpod.setTaken(["NVIDIA RTX A4000"])
        await #expect(throws: ModlightError.self) { try await a.manager.start(model.id, until: Date().addingTimeInterval(3600)) }
        await a.manager.tick()
        #expect(await runpod.createdOn == [], "the A5000 is free and within the device's step, but not allowed")
        #expect(await a.manager.state().run(model.id).lastReason == "card-busy")

        // Up to 3 $/h, whatever the device's step says: the waiting start takes the new rule.
        await runpod.setTaken(["NVIDIA RTX A4000", "NVIDIA RTX A5000"])
        model.otherCards = OtherCards(allowed: true, maxPricePerHour: 3)
        try await a.manager.save(model)
        await a.manager.tick()
        #expect(await runpod.createdOn == ["NVIDIA H100 80GB HBM3"])
        try await a.manager.stop(model.id)
    }

    /// A model with a kept, stopped pod that was made for Strata; the model itself uses vLLM.
    private func madeForStrata(_ runpod: SharedRunPod) async throws -> (TakeOverFlowTests.Mac, ModlightModel, String) {
        var model = PriceGuardFlowTests.model()
        model.keepDisk = true
        model.otherCards = OtherCards(allowed: false)
        let a = try await mac(runpod, model)
        try await a.manager.start(model.id, until: nil)
        try await a.manager.stop(model.id)
        let old = try #require(await a.manager.state().run(model.id).podId)
        await runpod.setEnv(old, "MODLIGHT_ENGINE", "strata")
        let id = model.id
        try await a.manager.store.update { $0.runs[id]?.engine = "strata" }
        return (a, model, old)
    }

    @Test func anotherEngineChosenWhileWaitingReplacesTheOldPod() async throws {
        let runpod = SharedRunPod()
        let (a, model, old) = try await madeForStrata(runpod)
        defer { a.cleanUp(models: [model.id]) }
        let until = Date().addingTimeInterval(3600), id = model.id
        try await a.manager.store.update { $0.runs[id]?.waitingForCard = WaitingForCard(until: until, runUntil: until, manual: true) }
        await a.manager.tick()
        let run = await a.manager.state().run(model.id)
        #expect(run.podId != old && run.engine == "vllm")
        #expect(await runpod.pods[old]?.status != "RUNNING")
    }

    @Test func afterAChangeOfEngineATakenCardIsWaitedFor() async throws {
        let runpod = SharedRunPod()
        let (a, model, old) = try await madeForStrata(runpod)
        defer { a.cleanUp(models: [model.id]) }
        #expect(PodPlan.isForOtherEngine(await a.manager.state().run(model.id), than: model), "the next start costs the new card's price")
        await runpod.setTaken(["NVIDIA RTX A4000"])
        await #expect(throws: ModlightError.self) { try await a.manager.start(model.id, until: Date().addingTimeInterval(3600)) }
        var run = await a.manager.state().run(model.id)
        #expect(run.podId == old && run.engine == "strata" && run.waitingForCard != nil, "the old pod is put back, the start waits")
        await a.manager.tick()
        #expect(await a.manager.state().run(model.id).waitingForCard != nil, "still taken: still waiting")
        await runpod.setTaken([])
        await a.manager.tick()
        run = await a.manager.state().run(model.id)
        #expect(run.podId != old && run.waitingForCard == nil && run.engine == "vllm")
        #expect(!PodPlan.isForOtherEngine(run, than: model))
    }

    @Test func automaticGoesToTheServerAsAnExplicitNull() throws {
        var model = PriceGuardFlowTests.model()
        func sent() throws -> Any? { (try JSONSerialization.jsonObject(with: ServerClient.saved(model)) as? [String: Any])?["engineChoice"] }
        #expect(try sent() is NSNull)
        model.engineChoice = .strata
        #expect(try sent() as? String == "strata")
    }

    @Test func aBusyMachineIsLeftForAnotherCardWhenTheModelMayMove() async throws {
        let runpod = SharedRunPod()
        var model = PriceGuardFlowTests.model()
        model.keepDisk = true
        model.otherCards = OtherCards(allowed: true, maxPricePerHour: 3)
        let a = try await mac(runpod, model)
        defer { a.cleanUp(models: [model.id]) }
        try await a.manager.start(model.id, until: nil)
        try await a.manager.stop(model.id)
        let old = try #require(await a.manager.state().run(model.id).podId)

        // No card anywhere: it waits with its old pod.
        await runpod.setHostBusy(1000)
        await runpod.setTaken(["NVIDIA RTX A4000", "NVIDIA RTX A5000", "NVIDIA H100 80GB HBM3"])
        await #expect(throws: ModlightError.hostBusy) { try await a.manager.start(model.id, until: nil) }
        await a.manager.tick()
        var run = await a.manager.state().run(model.id)
        #expect(run.podId == old && run.lastReason == "host-busy" && run.waitingForCard != nil && run.replacing == nil)

        // One elsewhere comes free: it moves there, and the old pod goes once the new one answers.
        await runpod.setTaken(["NVIDIA RTX A4000"])
        await a.manager.tick()
        run = await a.manager.state().run(model.id)
        #expect(run.podId != old && run.replacing?.podId == old && run.waitingForCard == nil)
        await a.manager.refresh(model.id)
        #expect(await runpod.deleted == [old])
        try await a.manager.stop(model.id)
    }

    @Test func theScheduleStartsAheadAndLeavesAModelStoppedByHandOff() async throws {
        let runpod = SharedRunPod()
        var model = PriceGuardFlowTests.model()
        model.schedule = window(-20, 120, alwaysOn: true, lead: 30)
        let a = try await mac(runpod, model)
        defer { a.cleanUp(models: [model.id]) }
        await a.manager.tick()
        var run = await a.manager.state().run(model.id)
        #expect(run.podStatus == .running && !run.startedManually && run.woken == false && run.scheduledStarts == 1)
        try await a.manager.extend(model.id, until: Date().addingTimeInterval(60))
        await a.manager.tick()
        #expect(await a.manager.state().run(model.id).runUntil == nil, "the end is the window's")

        try await a.manager.stop(model.id)
        await a.manager.tick()
        run = await a.manager.state().run(model.id)
        #expect(run.phase == .stopped && run.heldAt != nil)
        #expect(await runpod.createdOn.count == 1)

        // A request wakes it; outside the window only the idle stop would end it.
        try await a.manager.start(model.id, until: nil, manual: false)
        #expect(await a.manager.state().run(model.id).woken == true)
        try await a.manager.stop(model.id)
    }

    @Test func withoutAFreeCardTheScheduleWaitsUntilTheWindowEnds() async throws {
        let runpod = SharedRunPod()
        var model = PriceGuardFlowTests.model()
        model.schedule = window(10, 120)
        let a = try await mac(runpod, model)
        defer { a.cleanUp(models: [model.id]) }
        await runpod.setTaken(["NVIDIA RTX A4000", "NVIDIA RTX A5000", "NVIDIA H100 80GB HBM3"])
        await a.manager.tick()
        let waiting = try #require(await a.manager.state().run(model.id).waitingForCard)
        #expect(abs(waiting.until.timeIntervalSinceNow - 7200) < 120)
        await runpod.setTaken([])
        await a.manager.tick()
        let run = await a.manager.state().run(model.id)
        #expect(run.podStatus == .running && run.woken == false && run.scheduledStarts == 1)
        try await a.manager.stop(model.id)
    }
}
