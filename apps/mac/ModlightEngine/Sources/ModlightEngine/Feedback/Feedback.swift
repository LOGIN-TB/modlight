import Foundation

// "Send Feedback…": a message to the makers of ModLight, sent to modlight.ai without an account.
// Diagnostics go along only when the user ticks the box, and exactly as the form showed them.

public enum FeedbackKind: String, Codable, Sendable, CaseIterable, Identifiable {
    case bug, idea, question, praise, other
    public var id: String { rawValue }
}

public struct FeedbackMessage: Sendable, Equatable {
    /// What it is about: the Mac app, or a server it controls.
    public enum Source: String, Codable, Sendable { case mac, server }

    /// The portal refuses shorter and longer messages.
    public static let messageLength = 3...20_000
    /// Far more than the diagnostics need, and well under the portal's 640 KB for the whole request.
    public static let maxDiagnostics = 200_000

    public var kind: FeedbackKind
    public var message: String
    /// Only for an answer; nil or empty sends none.
    public var email: String?
    public var locale: String?
    public var source: Source
    public var appVersion: String?
    public var os: String?
    /// The text the user read and agreed to send; nil without consent.
    public var diagnostics: String?

    public init(kind: FeedbackKind, message: String, email: String? = nil, locale: String? = nil, source: Source = .mac,
                appVersion: String? = nil, os: String? = nil, diagnostics: String? = nil) {
        self.kind = kind
        self.message = message
        self.email = email
        self.locale = locale
        self.source = source
        self.appVersion = appVersion
        self.os = os
        self.diagnostics = diagnostics
    }

    public static func isValidMessage(_ text: String) -> Bool {
        messageLength.contains(text.trimmingCharacters(in: .whitespacesAndNewlines).utf16.count)
    }

    /// Empty is fine: the address is optional. The portal checks more closely.
    public static func isValidEmail(_ text: String) -> Bool {
        let email = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return email.isEmpty || email.wholeMatch(of: /[^\s@]+@[^\s@.]+(\.[^\s@.]+)+/) != nil
    }
}

public enum FeedbackError: Error, Sendable, Equatable {
    case unreachable(String)
    /// The portal takes a few messages per hour and address.
    case tooMany
    case invalidEmail
    case refused(Int)
}

public struct FeedbackClient: Sendable {
    public static let endpoint = URL(string: "https://modlight.ai/account/api/v1/feedback")!

    private let transport: HTTPTransport

    public init(transport: HTTPTransport = URLSession.shared) { self.transport = transport }

    public func send(_ feedback: FeedbackMessage) async throws(FeedbackError) {
        struct Body: Encodable {
            var kind: FeedbackKind, message: String, email: String?, locale: String?, source: FeedbackMessage.Source
            var appVersion: String?, os: String?, diagnostics: String?, diagnosticsConsent: Bool
        }
        let email = feedback.email?.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = Body(kind: feedback.kind, message: feedback.message.trimmingCharacters(in: .whitespacesAndNewlines),
                        email: email?.isEmpty == false ? email : nil, locale: feedback.locale, source: feedback.source,
                        appVersion: feedback.appVersion, os: feedback.os,
                        diagnostics: feedback.diagnostics.map { String($0.prefix(FeedbackMessage.maxDiagnostics)) },
                        diagnosticsConsent: feedback.diagnostics != nil)
        var request = URLRequest(url: Self.endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 30
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        do { request.httpBody = try JSONEncoder().encode(body) } catch { throw .refused(0) }

        let data: Data
        let response: HTTPURLResponse
        do { (data, response) = try await transport.send(request) } catch { throw .unreachable(error.localizedDescription) }
        switch response.statusCode {
        case 200..<300: return
        case 429: throw .tooMany
        case 400 where Self.fields(in: data).contains("email"): throw .invalidEmail
        default: throw .refused(response.statusCode)
        }
    }

    private static func fields(in data: Data) -> [String] {
        let answer = try? JSONSerialization.jsonObject(with: data) as? [String: Any]
        return (answer?["data"] as? [String: Any])?["fields"] as? [String] ?? []
    }
}

/// What the app offers to attach: versions, setup, model states and errors. Never keys, addresses,
/// prompts or the names the user gave models and servers.
public enum Diagnostics {
    /// Takes addresses, keys and given names out of a message. The server runs the same rules
    /// (server/src/diagnostics.ts); spec/cases/feedback.json holds both to them.
    public static func redact(_ text: String, names: [String] = []) -> String {
        var out = text
        let numbered = names.enumerated().filter { $0.element.count >= 3 }.sorted { $0.element.count > $1.element.count }
        // Longest first, so "coder-30b" is not cut up by "coder".
        for (index, name) in numbered { out = out.replacingOccurrences(of: name, with: "<model \(index + 1)>") }
        for (pattern, template) in rules {
            out = out.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return out
    }

    private static let rules: [(String, String)] = [
        (#"(?i)https?://[^\s"'<>)]+"#, "<address>"),
        (#"[A-Za-z0-9._%+-]+@[A-Za-z0-9-]+(?:\.[A-Za-z0-9-]+)+"#, "<email>"),
        (#"(?i)\b(?:[A-Za-z0-9-]+\.)+(?:local|modlight\.cloud|runpod\.net)\b"#, "<address>"),
        (#"\b[0-9]{1,3}(?:\.[0-9]{1,3}){3}\b"#, "<ip>"),
        (#"(?i)\bBearer\s+[^\s"']+"#, "Bearer <key>"),
        (#"\b(?:rpa_|hf_|sk-|mld-|ml-|MLC-|VENICE)[A-Za-z0-9_-]{8,}"#, "<key>"),
        (#"\b[A-Za-z0-9_]{32,}\b"#, "<key>"),
        (#"/(Users|home)/[^\s/"']+"#, "/$1/<user>"),
    ]

    /// This Mac's part, in English whatever the app's language: it is read by its makers.
    public static func mac(state: ModlightState, version: String, os: String, keys: Set<ModelProvider>, hasHuggingFaceToken: Bool,
                           gateway: String, now: Date = .now) -> String {
        func yes(_ value: Bool) -> String { value ? "yes" : "no" }
        let settings = state.settings
        let names = state.models.map(\.name)
        var lines = [
            "ModLight for Mac \(version)",
            "Created: \(now.formatted(.iso8601))",
            "System: \(os)",
            "",
            "Setup",
            "  Keys stored: " + ModelProvider.allCases.map { "\($0.displayName) \(yes(keys.contains($0)))" }.joined(separator: ", ")
                + ", Hugging Face \(yes(hasHuggingFaceToken))",
            "  Gateway: \(redact(gateway, names: names)), port \(settings.gatewayPort), local network: \(yes(settings.allowLAN))",
            "  Region: \(settings.hostingRegion.rawValue), Secure Cloud only: \(yes(settings.secureCloudOnly)), wake on request: \(yes(settings.wakeOnRequest))",
            "  Safety stop: \(settings.heartbeatMinutes) min, wait for a start: \(settings.wakeWaitSeconds) s, replacement card: +\(settings.fallbackPriceStepPercent) %",
            "  Limits set: day \(yes(settings.dailyLimit != nil)), month \(yes(settings.monthlyLimit != nil)), currency \(settings.currency.rawValue)",
            "  Servers: \(state.servers.count)",
            "",
            "Models: \(state.models.count)",
        ]
        for (index, model) in state.models.enumerated() {
            let run = state.run(model.id)
            lines.append("  \(index + 1). \(model.provider.rawValue), \(model.api?.providerModelId ?? model.repoId), \(model.format.rawValue), "
                + "context \(model.contextTokens), concurrency \(model.concurrency)")
            guard model.isPod else { continue }
            let card = run.gpuName ?? model.preferredGPUName ?? model.preferredGPU?.gpuId ?? "not chosen"
            lines.append("     \(run.phase.rawValue), pod \(run.podStatus?.rawValue ?? "none"), card \(card), "
                + "data center \(run.dataCenterId ?? "unknown"), keeps its disk: \(yes(model.keepDisk))"
                + (run.managedBy == nil ? "" : ", taken over by another Mac"))
            if let reason = run.lastReason { lines.append("     Last reason: \(reason)") }
            if let message = run.lastMessage { lines.append("     Last message: \(redact(message, names: names))") }
        }
        return lines.joined(separator: "\n") + "\n"
    }
}
