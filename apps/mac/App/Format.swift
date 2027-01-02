import Foundation
import ModlightEngine

/// Numbers, money and times as people read them, in their own locale.
enum Format {
    /// The currency money is shown in and the rate to it; set from the settings on each state reload.
    /// Every amount Modlight keeps is in US dollars and goes through `display(_:)`.
    nonisolated(unsafe) private(set) static var currency: Currency = .usd
    nonisolated(unsafe) private(set) static var rates: ExchangeRates = .fallback

    static func show(in currency: Currency, rates: ExchangeRates) {
        self.currency = currency
        self.rates = rates
    }

    /// US dollars in the display currency.
    static func display(_ usd: Double) -> Double { rates.amount(usd: usd, in: currency) }

    /// The other way round: an amount entered in the display currency, in US dollars.
    static func usd(_ amount: Double) -> Double { rates.usd(amount, from: currency) }

    static func money(_ usd: Double) -> String {
        let amount = display(usd)
        return amount.formatted(.currency(code: currency.code).precision(.fractionLength(amount < 10 ? 2 : 0)))
    }

    /// An amount in its own currency, as a provider bills it: "€12.50".
    static func money(_ amount: Double, in currency: Currency) -> String {
        amount.formatted(.currency(code: currency.code).precision(.fractionLength(amount < 10 ? 2 : 0)))
    }

    /// The display currency's symbol, e.g. "€", for labels next to a number field.
    static var currencySymbol: String { symbol(of: currency) }

    static func symbol(of currency: Currency) -> String {
        let f = NumberFormatter()
        f.numberStyle = .currency
        f.currencyCode = currency.code
        return f.currencySymbol ?? currency.code
    }

    /// This build's version, e.g. "0.6.1 (10)". Read from the bundle, which takes it from
    /// MARKETING_VERSION and CURRENT_PROJECT_VERSION in project.yml, so every release shows its own.
    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        guard let build = info?["CFBundleVersion"] as? String, !build.isEmpty else { return version }
        return "\(version) (\(build))"
    }

    static func perHour(_ usd: Double) -> String {
        String(localized: "\(money(usd))/h")
    }

    /// Storage costs fractions of a cent per hour, so it gets a third decimal place.
    static func storagePerHour(_ usd: Double) -> String {
        if usd <= 0 { return String(localized: "nothing") }
        let amount = display(usd)
        let code = currency.code
        if amount < 0.0005 { return "< " + String(localized: "\(0.001.formatted(.currency(code: code).precision(.fractionLength(3))))/h") }
        let digits = amount < 0.1 ? 3 : 2
        return String(localized: "\(amount.formatted(.currency(code: code).precision(.fractionLength(digits))))/h")
    }

    /// A kept disk while its pod is stopped: per hour, as RunPod bills it, and per month.
    static func keptDisk(gb: Int) -> String {
        keptDisk(perHour: StoragePricing.stoppedPerHour(volumeGB: gb), perMonth: StoragePricing.stoppedPerMonth(volumeGB: gb))
    }

    static func keptDisk(perHour: Double, perMonth: Double) -> String {
        String(localized: "\(storagePerHour(perHour)) · about \(money(perMonth)) a month")
    }

    static func tokens(_ count: Int) -> String {
        count >= 1024 ? "\(count / 1024)k" : "\(count)"
    }

    static func gigabytes(_ bytes: Double) -> String {
        (bytes / 1_000_000_000).formatted(.number.precision(.fractionLength(1))) + " GB"
    }

    static func time(_ date: Date) -> String {
        date.formatted(date: Calendar.current.isDateInToday(date) ? .omitted : .abbreviated, time: .shortened)
    }

    static func remaining(until date: Date, now: Date = .now) -> String {
        let seconds = max(0, date.timeIntervalSince(now))
        let formatter = DateComponentsFormatter()
        formatter.allowedUnits = seconds >= 3600 ? [.hour, .minute] : [.minute]
        formatter.unitsStyle = .abbreviated
        return formatter.string(from: seconds) ?? ""
    }

    /// Token counts as people read them: 950, 12.4k, 3.2M.
    static func tokenCount(_ count: Int) -> String {
        let n = Double(count)
        if count < 1000 { return count.formatted() }
        if count < 1_000_000 { return (n / 1000).formatted(.number.precision(.fractionLength(count < 10_000 ? 1 : 0))) + "k" }
        return (n / 1_000_000).formatted(.number.precision(.fractionLength(count < 100_000_000 ? 1 : 0))) + " M"
    }

    /// A price per million tokens in the currency the provider sets it in: "$0.50", "0,63 €";
    /// small prices get more decimals. Prices are shown as billed, not converted.
    static func perMillion(_ price: Double, in currency: Currency = .usd) -> String {
        price.formatted(.currency(code: currency.code).precision(.fractionLength(price < 0.1 ? 3 : 2)))
    }

    /// Cost of API use, down to a hundredth of a cent.
    static func smallMoney(_ usd: Double) -> String {
        let amount = display(usd)
        let code = currency.code
        if amount > 0 && amount < 0.0001 { return "< " + 0.0001.formatted(.currency(code: code).precision(.fractionLength(4))) }
        return amount.formatted(.currency(code: code).precision(.fractionLength(amount < 1 ? 4 : 2)))
    }

    static func speed(_ tokensPerSecond: Double?) -> String {
        guard let t = tokensPerSecond else { return "–" }
        return String(localized: "about \(Int(t.rounded())) tok/s")
    }
}

/// Error sentences that say what happened and what to do, in the user's language.
/// "de" or "en", for everything outside the app that it writes commands or files for.
enum AppLanguage {
    static var code: String { Bundle.main.preferredLocalizations.first?.hasPrefix("de") == true ? "de" : "en" }
}

enum Describe {
    static func error(_ error: Error) -> String {
        switch error {
        case let e as ModlightError:
            switch e {
            case .missingRunpodKey:
                return String(localized: "Add your RunPod key first (ModLight → Devices → This Mac).")
            case .limitReached(let which):
                return which == "monthly-limit"
                    ? String(localized: "The monthly spending limit is reached. Raise it under Costs to start again.")
                    : String(localized: "Today's spending limit is reached. Raise it under Costs or start again tomorrow.")
            case .noCapacity(let tried):
                return String(localized: "RunPod has no free card right now (tried: \(tried.joined(separator: ", "))). Try again in a few minutes, or choose \"Fast\" for more card types.")
            case .noSuitableCard:
                return String(localized: "No RunPod card can hold this model with its context. Choose a smaller context or a 4-bit variant.")
            case .unknownModel(let name):
                return String(localized: "There is no model named \(name).")
            case .runpod(let status, let message):
                return status == 401
                    ? String(localized: "RunPod did not accept the key. Check it under Devices → This Mac.")
                    : String(localized: "RunPod refused: \(message)")
            case .notReadyInTime:
                return String(localized: "The model is still loading. A new pod can take up to 25 minutes; resuming one takes about a minute.")
            case .wakeDisabled, .wakeFromOutsideDisabled:
                return String(localized: "The model is stopped. Start it in ModLight.")
            case .keychain(let message):
                return String(localized: "ModLight could not use the keychain: \(message)")
            case .managedElsewhere(let mac):
                return String(localized: "\(mac) manages this model now. Take it back to use it on this Mac.")
            case .nameTaken(let name):
                return String(localized: "This Mac already has a model named \(name). Rename or remove it first, then take the pod over.")
            case .hostBusy:
                return String(localized: "The card on the machine of this model's pod is taken right now. The pod and its disk with the model are kept, and ModLight keeps trying to resume it until the end you chose. You can also start on a new card (the model is downloaded again).")
            case .busy:
                return String(localized: "The model is starting, stopping or waiting for a card. Hand it over once it runs or has stopped.")
            case .cardTooExpensive(let wanted, let ceiling, _):
                let card = wanted?.name ?? String(localized: "The chosen card")
                return String(localized: "\(card) is taken, and the free cards cost more than \(Format.perHour(ceiling)). Nothing was booked.")
            case .modelLookup(let message):
                return String(localized: "Hugging Face could not describe the model, so it cannot be taken over yet: \(message)")
            case .missingProviderKey(let provider):
                return String(localized: "Add your \(provider.keyName) first (ModLight → Devices → This Mac).")
            case .provider(let failure):
                return failure.message
            case .unsupportedPath(let path, let provider):
                return String(localized: "\(provider.displayName) does not serve \(path).")
            }
        case let e as RunpodError:
            return String(localized: "RunPod refused (\(e.status)).")
        case let e as ServerError:
            return serverError(e)
        case let e as ServerAddress.Problem:
            return address(e)
        default:
            return error.localizedDescription
        }
    }

    /// Why a server would not take a model from this Mac, in the app's language.
    static func handOverRefused(_ error: ServerError) -> String {
        guard case .refused(_, let message, let code) = error else { return serverError(error) }
        switch code {
        case "name_taken": return String(localized: "The server already has a model with this name. Rename one of them first.")
        case "already_here": return String(localized: "This model is already on the server.")
        case "not_a_mac_pod": return String(localized: "The pod was not created by ModLight on a Mac, so the server does not take it.")
        case "pod_busy": return String(localized: "The pod is starting or stopping. Hand the model over once it runs or has stopped.")
        case "outside_region": return String(localized: "The pod runs outside the server's region, and the server would delete it there. Allow that region on the server first. (\(message))")
        case "setup_incomplete": return String(localized: "The server has no RunPod API key yet. Copy this Mac's key to it first.")
        default: return message
        }
    }

    static func serverError(_ error: ServerError) -> String {
        switch error {
        case .unreachable(let message):
            String(localized: "The server does not answer: \(message)")
        case .notPaired:
            String(localized: "The server no longer accepts this Mac. Remove it under Devices and add it again with a new code.")
        // What a server says about ModLight Cloud, in the language of this app.
        case .refused(_, _, "invalid_code"): cloudError(.invalidCode)
        case .refused(_, _, "subscription_inactive"): cloudError(.subscriptionInactive)
        case .refused(_, _, "rate_limited"): cloudError(.rateLimited)
        // Every other reason a server gives comes in English with a code; the app says it itself.
        case .refused(_, let message, let code):
            serverReason(code) ?? message
        case .unexpected(let message):
            String(localized: "The server sent an answer ModLight does not understand. Is it a ModLight server of the same version? (\(message))")
        }
    }

    /// What a server's error code means, in the app's language; nil for one without a sentence here.
    private static func serverReason(_ code: String) -> String? {
        switch code {
        case "pairing_wrong": String(localized: "This pairing code is not right. Check it, or make a new one on the server with modlight-code.")
        case "pairing_expired": String(localized: "This pairing code has expired. Make a new one on the server with modlight-code.")
        case "pairing_used": String(localized: "This pairing code has already been used. Make a new one on the server with modlight-code, or in an app that is already paired.")
        case "pairing_attempts": String(localized: "Too many wrong attempts. Make a new pairing code on the server with modlight-code.")
        case "pairing_none": String(localized: "No pairing code is open on the server. Make one there with modlight-code, or in an app that is already paired.")
        case "name_taken": String(localized: "The server already has a model with this name. Rename one of them first.")
        case "model_not_found": String(localized: "The server no longer has this model.")
        case "setup_incomplete": String(localized: "The server has no key for this provider yet. Add it under Devices.")
        case "spend_limit": String(localized: "The server's spending limit is reached. Raise it under Costs to start again.")
        case "no_capacity": String(localized: "RunPod has no free card for this model right now. Try again in a few minutes.")
        case "no_suitable_card": String(localized: "No RunPod card can hold this model with its context. Choose a smaller context or a 4-bit variant.")
        case "host_busy": String(localized: "The card on the machine of this model's pod is taken right now. The disk with the model is kept, and the server keeps trying for half an hour. You can also start on a new card.")
        case "starting": String(localized: "The model is still loading. A new pod can take up to 25 minutes; resuming one takes about a minute.")
        case "still_active": String(localized: "Revoke the access key before deleting it.")
        default: nil
        }
    }

    /// Activating this Mac.
    static func cloudError(_ error: CloudError) -> String {
        switch error {
        case .invalidCode: String(localized: "This activation code is not valid. Copy it again from your account at modlight.ai.")
        case .subscriptionInactive: String(localized: "The ModLight Cloud subscription is not active. Your account at modlight.ai shows why.")
        case .rateLimited: String(localized: "Too many attempts from your connection just now. Please try again in 15 minutes.")
        case .unauthorized: String(localized: "modlight.cloud does not know this Mac any more. Connect it again.")
        case .unreachable: String(localized: "modlight.cloud does not answer. Check the internet connection and try again.")
        case .badAnswer: String(localized: "modlight.cloud answered in a way this version does not understand. Update ModLight and try again.")
        case .keychain: String(localized: "ModLight could not store the keys in the keychain. This Mac was not connected.")
        }
    }

    static func cloudLinkError(_ error: CloudLinkError) -> String {
        switch error {
        case .unreachable(let message): String(localized: "modlight.ai does not answer: \(message)")
        case .tooMany: String(localized: "Too many attempts from your connection just now. Please try again in 15 minutes.")
        case .denied: String(localized: "You declined the connection in the browser. Nothing was connected.")
        case .expired: String(localized: "The request was not confirmed within 15 minutes. Connect again to get a new one.")
        case .inactive: String(localized: "The ModLight Cloud subscription is not active. Your account at modlight.ai shows why.")
        case .refused(let status): String(localized: "modlight.ai did not accept the request (error \(status)). Please try again later.")
        case .cancelled: String(localized: "Cancelled.")
        }
    }

    static func feedbackError(_ error: FeedbackError) -> String {
        switch error {
        case .unreachable(let message): String(localized: "modlight.ai does not answer: \(message)")
        case .tooMany: String(localized: "Several messages came from your connection just now. Please try again in an hour.")
        case .invalidEmail: String(localized: "The email address does not look right. Check it, or leave the field empty.")
        case .refused(let status): String(localized: "modlight.ai did not take the message (error \(status)). Please try again later.")
        }
    }

    static func address(_ problem: ServerAddress.Problem) -> String {
        switch problem {
        case .invalid: String(localized: "Enter the server's address, e.g. modlight.example.com.")
        case .insecure: String(localized: "Use an https:// address. Plain http is allowed only for this Mac and your local network, because the keys would travel unencrypted.")
        }
    }

    /// Why a pod last stopped, for the model's detail and the menu bar.
    static func reason(_ code: String?) -> String? {
        switch code {
        case nil: nil
        case "manual": String(localized: "Stopped by you.")
        case "app-quit": String(localized: "Stopped when ModLight quit.")
        case "run-until": String(localized: "Stopped at the end you chose.")
        case "idle-timeout": String(localized: "Stopped because no requests came in.")
        case "max-runtime": String(localized: "Stopped at the maximum runtime.")
        case "daily-limit": String(localized: "Stopped at today's spending limit.")
        case "monthly-limit": String(localized: "Stopped at the monthly spending limit.")
        case "outside-schedule": String(localized: "Stopped when the schedule window closed.")
        case "stopped-outside": String(localized: "Stopped outside ModLight, most likely by its own safety stop (no contact with ModLight, or its end passed).")
        case "pod-gone": String(localized: "The pod no longer exists at RunPod.")
        case "deleted-unused": String(localized: "Deleted after three days unused. The next start builds a new pod.")
        case "no-capacity": String(localized: "No free card at RunPod.")
        case "no-suitable-card": String(localized: "No card can hold this model.")
        case "runpod-error": String(localized: "RunPod reported an error.")
        case "pod-error": String(localized: "The pod is in an error state at RunPod.")
        case "engine-exited": String(localized: "The engine stopped with an error, so ModLight ended the pod:")
        case "outside-region": String(localized: "RunPod placed the pod outside your chosen region, so ModLight deleted it straight away. Try again, or allow more regions under Edit.")
        case "host-busy": String(localized: "The card on the pod's machine was taken, so it could not resume. Its disk with the model is kept.")
        case "card-too-expensive": String(localized: "The chosen card was taken, and the free ones cost more than the set extra cost. Nothing was booked.")
        case "card-busy": String(localized: "The chosen card is taken. This model waits for it instead of using another.")
        case "engine-stuck": String(localized: "The engine made no progress for 10 minutes while loading (often a stalled download on that machine), so ModLight stopped the pod. Start again, or start on a new card. Its last line:")
        case "gpu-unusable": String(localized: "The RunPod machine could not use its card (a CUDA error before the model was loaded). That is the machine, not the model: start on a new card, or choose another card type under Edit.")
        case "garbage-output": String(localized: "Start test failed: the model answered only with repeated characters, so ModLight stopped it. This build of the model does not work on this card (often a broken quantisation); try another build, such as a GGUF, or another card. Its answer:")
        case "taken-over": String(localized: "Taken over from another Mac.")
        case "taken-back": String(localized: "Taken back from another Mac.")
        default: code
        }
    }

    /// The days of the week (0 = Sunday) in the order of the user's calendar.
    static var weekOrder: [Int] { (0..<7).map { ($0 + Calendar.current.firstWeekday - 1) % 7 } }

    /// "Mon–Fri, 08:00–18:00", in the schedule's own time.
    static func schedule(_ schedule: Schedule) -> String {
        let names = Calendar.current.shortStandaloneWeekdaySymbols
        let order = weekOrder
        let places = order.indices.filter { schedule.weekdays.contains(order[$0]) }
        let days: String
        if places.count == 7 {
            days = String(localized: "every day")
        } else if let first = places.first, let last = places.last, places.count > 2, last - first == places.count - 1 {
            days = "\(names[order[first]])–\(names[order[last]])"
        } else {
            days = places.map { names[order[$0]] }.joined(separator: ", ")
        }
        func clock(_ text: String?) -> String {
            let parts = (text ?? "").split(separator: ":").compactMap { Int($0) }
            guard parts.count == 2, let date = Calendar.current.date(bySettingHour: parts[0], minute: parts[1], second: 0, of: .now) else { return "–" }
            return date.formatted(date: .omitted, time: .shortened)
        }
        return "\(days), \(clock(schedule.startAt))–\(clock(schedule.stopAt))"
    }

    /// "EU only · Secure Cloud", for summaries and the model's detail.
    static func hosting(_ policy: HostingPolicy) -> String {
        let region = switch policy.region {
        case .anywhere: String(localized: "Anywhere")
        case .eu: String(localized: "EU only")
        case .euEEA: String(localized: "EU and EEA")
        }
        return policy.clouds == [.secure] ? String(localized: "\(region) · Secure Cloud") : region
    }

    /// "8.99 $/h + 0.02 $/h storage": the card price and the disks, kept apart so the card's
    /// price matches the one in the list.
    static func price(gpu: Double, storage: Double) -> String {
        if storage <= 0 { return Format.perHour(gpu) }
        return String(localized: "\(Format.perHour(gpu)) + \(Format.storagePerHour(storage)) storage")
    }
}
