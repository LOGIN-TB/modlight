import Foundation

/// The currencies Modlight counts in. RunPod and Venice bill in US dollars, Hetzner in euros.
/// Modlight books every cost in USD (as it always has) and shows it in the currency the user chose.
public enum Currency: String, Codable, Sendable, CaseIterable {
    case usd = "USD"
    case eur = "EUR"

    /// The ISO code, as `FormatStyle.currency(code:)` takes it.
    public var code: String { rawValue }

    /// Euro where the user's region pays in euros, else US dollars.
    public static func localDefault(_ locale: Locale = .current) -> Currency {
        locale.currency?.identifier == "EUR" ? .eur : .usd
    }
}

/// The euro's reference rate against the US dollar, as the European Central Bank publishes it
/// each working day. Pure; shared with the server (spec/cases/currency.json).
public struct ExchangeRates: Codable, Sendable, Equatable {
    /// US dollars for one euro, e.g. 1.08.
    public var usdPerEur: Double
    /// The ECB's reference day (`yyyy-MM-dd`); nil for the built-in rate.
    public var date: String?

    public init(usdPerEur: Double, date: String?) {
        self.usdPerEur = usdPerEur
        self.date = date
    }

    /// Used until the first rate was read: close enough to show amounts, marked as approximate.
    public static let fallback = ExchangeRates(usdPerEur: 1.08, date: nil)

    /// Where the daily rates come from. Public, no key, nothing about the user is sent.
    public static let ecbDaily = URL(string: "https://www.ecb.europa.eu/stats/eurofxref/eurofxref-daily.xml")!

    /// `amount` in `currency` as US dollars.
    public func usd(_ amount: Double, from currency: Currency) -> Double {
        switch currency {
        case .usd: amount
        case .eur: amount * usdPerEur
        }
    }

    /// US dollars as `currency`.
    public func amount(usd: Double, in currency: Currency) -> Double {
        switch currency {
        case .usd: usd
        case .eur: usdPerEur > 0 ? usd / usdPerEur : usd
        }
    }

    /// `amount` from one currency into another.
    public func convert(_ amount: Double, from: Currency, to: Currency) -> Double {
        from == to ? amount : self.amount(usd: usd(amount, from: from), in: to)
    }

    /// Reads the ECB's daily file: `<Cube time='2026-12-07'>` and `<Cube currency='USD' rate='1.0812'/>`.
    /// Nil when either is missing or the rate is not a positive number.
    public static func ecb(_ xml: String) -> ExchangeRates? {
        func attribute(_ name: String, in tag: Substring) -> String? {
            guard let start = tag.range(of: "\(name)=") else { return nil }
            let rest = tag[start.upperBound...]
            guard let quote = rest.first, quote == "'" || quote == "\"" else { return nil }
            let value = rest.dropFirst()
            guard let end = value.firstIndex(of: quote) else { return nil }
            return String(value[..<end])
        }
        var date: String?
        var rate: Double?
        for part in xml.split(separator: "<") where part.hasPrefix("Cube") {
            if date == nil, let time = attribute("time", in: part) { date = time }
            if attribute("currency", in: part) == "USD", let text = attribute("rate", in: part) { rate = Double(text) }
        }
        guard let rate, rate > 0, let date else { return nil }
        return ExchangeRates(usdPerEur: rate, date: date)
    }

    /// Reads today's rate from the ECB.
    public static func fetch(transport: HTTPTransport = URLSession.shared, from url: URL = ecbDaily) async throws -> ExchangeRates {
        var request = URLRequest(url: url)
        request.timeoutInterval = 20
        let (data, response) = try await transport.send(request)
        guard (200..<300).contains(response.statusCode), let rates = ecb(String(decoding: data, as: UTF8.self)) else {
            throw URLError(.cannotParseResponse)
        }
        return rates
    }
}
