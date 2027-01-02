import ModlightEngine
import SwiftUI

/// Fixed times of a model on its page: what is set, when it starts next, and why it is off now.
struct ScheduleSection: View {
    @Environment(AppModel.self) private var model
    let item: ModlightModel
    let run: ModelRun
    @State private var editing = false

    private var source: Source { model.source(of: item.id) }

    var body: some View {
        Section {
            if item.schedule.enabled {
                LabeledContent("Ready", value: Describe.schedule(item.schedule))
                if item.schedule.alwaysOn == true { LabeledContent("Between requests", value: String(localized: "stays on, without idle stop")) }
                if let status { Text(status).font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            HStack {
                if !model.supportsSchedules(source) {
                    Text("Needs ModLight server 0.18. Update the server to use it.").foregroundStyle(.secondary)
                } else if !item.schedule.enabled {
                    Text("Have the model ready at fixed times, for example on weekdays from 8 to 18.").foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                Button(item.schedule.enabled ? "Edit Schedule…" : "Set Up Schedule…") { editing = true }
                    .disabled(!model.supportsSchedules(source))
            }
        } header: {
            Text("Schedule")
        }
        .sheet(isPresented: $editing) { ScheduleSheet(item: item) }
    }

    private var status: String? {
        guard run.phase == .stopped || run.phase == .failed else {
            guard item.schedule.alwaysOn == true, run.woken != true, run.runUntil == nil,
                  let window = Scheduler.scheduleWindow(item.schedule, now: .now) else { return nil }
            return String(localized: "Runs until \(Format.time(window.closesAt)).")
        }
        let action = Scheduler.decide(schedule: item.schedule, pod: run.podState(), spend: model.spend(in: source), now: .now)
        let until = Scheduler.scheduleWindow(item.schedule, now: .now).map { Format.time($0.closesAt) } ?? ""
        switch action.because {
        case .held: return String(localized: "Off until the next window, because it was stopped or interrupted. A request or Start switches it on again.")
        case .idleUntilRequested: return String(localized: "Off because no requests came in. The next request starts it again.")
        case .startFailed: return String(localized: "\(Scheduler.maxScheduledStarts) starts failed in this window, so ModLight does not try again before the next one. That keeps the cost down.")
        case .insideSchedule where Scheduler.admitWake(spend: model.spend(in: source)).admit == false:
            return String(localized: "Off because a spending limit is reached.")
        case .insideSchedule, .retrySoon: return run.waitingForCard == nil ? String(localized: "ModLight keeps trying to start it until \(until).") : nil
        default:
            return item.schedule.nextStart(after: .now).map { String(localized: "Starts next: \($0.formatted(.dateTime.weekday(.wide).day().month().hour().minute())).") }
        }
    }
}

/// Setting up a model's fixed times, with what they cost.
struct ScheduleSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let item: ModlightModel
    @State private var schedule: Schedule
    @State private var saving = false
    @AppStorage(AppModel.keepAwakeKey) private var keepsAwake = false

    init(item: ModlightModel) {
        self.item = item
        var schedule = item.schedule
        if !schedule.enabled {
            // Set up anew: this Mac's time, ready on time, and on.
            schedule.enabled = true
            schedule.timezone = TimeZone.current.identifier
            schedule.leadMinutes = Schedule.usualLeadMinutes
            schedule.alwaysOn = schedule.alwaysOn ?? true
        }
        _schedule = State(initialValue: schedule)
    }

    private var source: Source { model.source(of: item.id) }
    private var isLocal: Bool { source == .local }
    private var isValid: Bool { !schedule.enabled || schedule.hoursPerWeek > 0 }

    /// The chosen card with its storage.
    private var price: Double? {
        let own = item.expectedPricePerHour ?? model.run(item.id).pricePerHour
        return own.map { $0 + PodPlan.storagePerHour(for: item) }
    }

    /// The same on the dearest card the model may take by itself.
    private var highestPrice: Double? {
        guard let most = item.otherCards?.allowed == true ? item.otherCards?.maxPricePerHour : nil else { return price }
        return max(price ?? 0, most + PodPlan.storagePerHour(for: item))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Schedule for \(item.name)").font(.title2.weight(.semibold))
            Form {
                Section {
                    Toggle("Have the model ready at fixed times", isOn: $schedule.enabled)
                    if schedule.enabled {
                        LabeledContent("Days") { WeekdayPicker(days: $schedule.weekdays) }
                        DatePicker("Ready from", selection: time(\.startAt), displayedComponents: .hourAndMinute)
                        DatePicker("Until", selection: time(\.stopAt), displayedComponents: .hourAndMinute)
                        if schedule.timezone != TimeZone.current.identifier { LabeledContent("Time zone", value: schedule.timezone) }
                        Toggle(isOn: Binding(get: { schedule.alwaysOn == true }, set: { schedule.alwaysOn = $0 })) {
                            Text("Available throughout")
                            Text(schedule.alwaysOn == true
                                 ? "The model stays on the whole time, also without requests."
                                 : "It stops after \(schedule.idleStopMinutes) minutes without requests. The next request starts it again, which takes 10–25 minutes.")
                        }
                    }
                } footer: {
                    if schedule.enabled {
                        Text("ModLight starts \(schedule.leadMinutes ?? 0) minutes earlier, because a start takes 10–25 minutes. Outside these times a request still starts the model, and it stops when idle.")
                            .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                }
                if schedule.enabled, isValid { costs }
                if schedule.enabled { place }
            }
            .formStyle(.grouped)
            HStack {
                if schedule.enabled, !isValid {
                    Label("Choose at least one day, and an end after the start.", systemImage: "exclamationmark.triangle").foregroundStyle(.orange)
                }
                if let error = model.actionError { Text(error).foregroundStyle(.red).lineLimit(3) }
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") { Task { await save() } }
                    .keyboardShortcut(.defaultAction)
                    .buttonStyle(.glassProminent)
                    .disabled(saving || !isValid)
            }
        }
        .padding(20)
        .frame(width: 520)
    }

    @ViewBuilder private var costs: some View {
        if let price, let highestPrice {
            let usual = ScheduleCost(schedule, pricePerHour: price)
            let highest = ScheduleCost(schedule, pricePerHour: highestPrice)
            let limits = model.spend(in: source)
            let over = highest.exceeds(daily: limits.dailyLimitUsd, monthly: limits.monthlyLimitUsd)
            Section("Costs") {
                LabeledContent(schedule.alwaysOn == true ? "A week" : "A week at most",
                               value: String(localized: "about \(Format.money(usual.perWeek)) at \(Format.perHour(price))"))
                if highestPrice > price + 0.005 {
                    LabeledContent("On the most expensive allowed card", value: String(localized: "up to \(Format.money(highest.perWeek)) a week"))
                }
                if over.daily || over.monthly {
                    Label(over.daily
                          ? String(localized: "That can be up to \(Format.money(highest.perDay)) a day, more than the daily limit of \(Format.money(limits.dailyLimitUsd ?? 0)). The limit would stop the model early.")
                          : String(localized: "That can be up to \(Format.money(highest.perMonth)) a month, more than the monthly limit of \(Format.money(limits.monthlyLimitUsd ?? 0)). The limit would stop the model early."),
                          systemImage: "exclamationmark.triangle")
                        .foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
                }
            }
        }
    }

    @ViewBuilder private var place: some View {
        Section {
            if isLocal {
                Label("This works only while this Mac is awake and ModLight is running. If it sleeps, the model stops after \(model.heartbeatMinutes(in: source)) minutes without contact, and the next request starts it again. A ModLight server starts it reliably.",
                      systemImage: "laptopcomputer")
                    .font(.callout).fixedSize(horizontal: false, vertical: true)
                Toggle(isOn: $keepsAwake) {
                    Text("Keep this Mac awake during these times")
                    Text("It still sleeps when you close the lid or choose Sleep. Applies to all models on this Mac.")
                }
            } else {
                Label("\(model.name(of: source)) starts and stops the model, also while this Mac is off.", systemImage: "server.rack").font(.callout)
            }
        }
    }

    /// `HH:MM` as a date of today for the picker. Only hour and minute are read back.
    private func time(_ path: WritableKeyPath<Schedule, String?>) -> Binding<Date> {
        Binding(get: {
            let parts = (schedule[keyPath: path] ?? "08:00").split(separator: ":").compactMap { Int($0) }
            return Calendar.current.date(bySettingHour: parts.first ?? 8, minute: parts.last ?? 0, second: 0, of: .now) ?? .now
        }, set: {
            let parts = Calendar.current.dateComponents([.hour, .minute], from: $0)
            schedule[keyPath: path] = String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
        })
    }

    private func save() async {
        saving = true
        defer { saving = false }
        // The model as it is now: it may have changed while the sheet was open.
        var saved = model.model(item.id) ?? item
        schedule.idleStopMinutes = saved.schedule.idleStopMinutes
        saved.schedule = schedule
        if await model.save(saved) { dismiss() }
    }
}

/// The days of the week as buttons, in the order of the user's calendar.
private struct WeekdayPicker: View {
    @Binding var days: [Int]

    var body: some View {
        HStack(spacing: 4) {
            ForEach(Describe.weekOrder, id: \.self) { day in
                Toggle(Calendar.current.shortStandaloneWeekdaySymbols[day], isOn: Binding(
                    get: { days.contains(day) },
                    set: { on in days = on ? (days + [day]).sorted() : days.filter { $0 != day } }))
                    .toggleStyle(.button)
                    .accessibilityLabel(Calendar.current.standaloneWeekdaySymbols[day])
            }
        }
    }
}

/// An hourly price in the display currency. It counts with every keystroke: a field with a number
/// format would only hand it over on Return, and a click on Save would lose it.
private struct PriceField: View {
    @Binding var usd: Double?
    @State private var text = ""
    @FocusState private var focused: Bool

    private var shown: String { Format.display(usd ?? 0).formatted(.number.precision(.fractionLength(2)).grouping(.never)) }

    var body: some View {
        TextField("At most per hour", text: $text)
            .labelsHidden().frame(width: 80).multilineTextAlignment(.trailing)
            .focused($focused)
            .onAppear { text = shown }
            .onChange(of: text) { _, typed in
                // Only what the user typed: the shown amount is rounded.
                guard typed != shown else { return }
                usd = Self.amount(typed).map { Format.usd($0) } ?? 0
            }
            .onChange(of: usd) { if !focused, Self.amount(text) != Self.amount(shown) { text = shown } }
            .onChange(of: focused) { if !focused { text = shown } }
    }

    /// "0,70" and "0.70" alike, whatever the Mac's region.
    static func amount(_ text: String) -> Double? {
        Double(text.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: ".")).flatMap { $0 >= 0 && $0.isFinite ? $0 : nil }
    }
}

/// What to do when a model's card is taken: wait for it, or take another up to a price.
struct OtherCardsSection: View {
    @Binding var rule: OtherCards
    /// The model as it would be saved, with the catalog its cards come from.
    let draft: ModlightModel
    let catalog: [RunpodGPUType]
    let hosting: HostingPolicy

    private var own: Double { draft.expectedPricePerHour ?? 0 }
    private var tooLow: Bool { rule.allowed && (rule.maxPricePerHour ?? 0) < own - 0.0005 }

    /// The cards a start would try after the chosen one, as the start itself picks them.
    private var others: [String] {
        var model = draft
        model.otherCards = rule
        let guarded = PodPlan.priceGuard(choices: PodPlan.choices(for: model, catalog: catalog, hosting: hosting), catalog: catalog,
                                         stepPercent: 0, maxPricePerHour: nil, otherCards: rule)
        return guarded.within.filter { $0 != draft.preferredGPU }.compactMap { choice in
            guard let card = catalog.first(where: { $0.id == choice.gpuId }), let price = card.pricePerHour(in: choice.cloud) else { return nil }
            let name = choice.count > 1 ? "\(choice.count) × \(card.name)" : card.name
            return "\(name) \(Format.perHour(price * Double(choice.count)))"
        }
    }

    var body: some View {
        Section {
            Picker("If the card is taken", selection: $rule.allowed) {
                Text("Wait for this card only").tag(false)
                Text("Use another card, up to a price").tag(true)
            }
            .pickerStyle(.radioGroup)
            if rule.allowed {
                LabeledContent("At most per hour") {
                    HStack(spacing: 4) {
                        PriceField(usd: $rule.maxPricePerHour)
                        Text(Format.currencySymbol)
                    }
                }
                if tooLow {
                    Text("That is less than the chosen card costs (\(Format.perHour(own))).").font(.caption).foregroundStyle(.red)
                } else {
                    Text(others.isEmpty ? String(localized: "No other suitable card costs that little.")
                                        : String(localized: "Then also possible: \(others.joined(separator: ", "))."))
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            }
            Text(rule.allowed
                 ? "ModLight always tries the chosen card first. This also holds for starts by a request or the schedule. If the model is on a disk at a busy machine, it is downloaded again on the other card."
                 : "ModLight tries again every 30 seconds and starts as soon as the card is free, for at most as long as the run or the schedule lasts, or half an hour after a request.")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
}
