import Foundation

struct Address: Equatable {
    var street = ""
    var city = ""
    var state = ""
    var zip = ""
}

struct LookupError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

enum AddressTools {
    static let tpsBase = "https://www.truepeoplesearch.com/resultaddress"
    static let sceURL = URL(string: "https://www.sce.com/customer-service-center/help-center/copy-of-bill")!

    static let states: [String: String] = [
        "alabama": "AL", "alaska": "AK", "arizona": "AZ", "arkansas": "AR", "california": "CA",
        "colorado": "CO", "connecticut": "CT", "delaware": "DE", "district of columbia": "DC",
        "florida": "FL", "georgia": "GA", "hawaii": "HI", "idaho": "ID", "illinois": "IL",
        "indiana": "IN", "iowa": "IA", "kansas": "KS", "kentucky": "KY", "louisiana": "LA",
        "maine": "ME", "maryland": "MD", "massachusetts": "MA", "michigan": "MI",
        "minnesota": "MN", "mississippi": "MS", "missouri": "MO", "montana": "MT",
        "nebraska": "NE", "nevada": "NV", "new hampshire": "NH", "new jersey": "NJ",
        "new mexico": "NM", "new york": "NY", "north carolina": "NC",
        "north dakota": "ND", "ohio": "OH", "oklahoma": "OK", "oregon": "OR",
        "pennsylvania": "PA", "rhode island": "RI", "south carolina": "SC",
        "south dakota": "SD", "tennessee": "TN", "texas": "TX", "utah": "UT",
        "vermont": "VT", "virginia": "VA", "washington": "WA", "west virginia": "WV",
        "wisconsin": "WI", "wyoming": "WY",
    ]

    // MARK: - Small helpers

    static func clean(_ s: String) -> String {
        s.split(whereSeparator: { $0.isWhitespace })
            .joined(separator: " ")
            .trimmingCharacters(in: CharacterSet(charactersIn: ", "))
    }

    static func capture(_ pattern: String, in text: String, group: Int = 1,
                        options: NSRegularExpression.Options = []) -> String? {
        guard let re = try? NSRegularExpression(pattern: pattern, options: options),
              let m = re.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              m.numberOfRanges > group,
              let r = Range(m.range(at: group), in: text) else { return nil }
        return String(text[r])
    }

    static func digits(_ s: String) -> String { s.filter(\.isNumber) }

    /// Same as JavaScript encodeURIComponent for the characters that matter here.
    static func encode(_ s: String) -> String {
        let allowed = CharacterSet(charactersIn:
            "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_.!~*'()")
        return s.addingPercentEncoding(withAllowedCharacters: allowed) ?? s
    }

    static func normState(_ s: String) -> String? {
        let t = clean(s)
        if t.count == 2 {
            let up = t.uppercased()
            return Set(states.values).contains(up) ? up : nil
        }
        return states[t.lowercased()]
    }

    // MARK: - URL building / checking

    static func buildURL(_ a: Address) throws -> URL {
        let street = clean(a.street)
        let city = clean(a.city)
        let st = normState(a.state)
        let zip = capture(#"(\d{5})"#, in: a.zip) ?? ""
        var missing: [String] = []
        if street.isEmpty { missing.append("street") }
        if city.isEmpty { missing.append("city") }
        if st == nil { missing.append("state") }
        if zip.isEmpty { missing.append("ZIP") }
        if !missing.isEmpty {
            throw LookupError(message: "Address is missing or invalid: \(missing.joined(separator: ", ")).")
        }
        let s = "\(tpsBase)?streetaddress=\(encode(street))&citystatezip=\(encode(city))+\(st!)+\(zip)"
        guard let url = URL(string: s) else { throw LookupError(message: "Couldn't build the lookup link.") }
        return url
    }

    /// Returns nil when OK, otherwise the reason it's bad.
    static func checkURL(_ url: String) -> String? {
        guard let q = capture(#"^https://www\.truepeoplesearch\.com/resultaddress\?(.+)$"#,
                              in: url, options: .caseInsensitive) else {
            return "Not a truepeoplesearch resultaddress link."
        }
        var params: [String: String] = [:]
        for kv in q.split(separator: "&") {
            if let i = kv.firstIndex(of: "="), i != kv.startIndex {
                params[kv[..<i].lowercased()] = String(kv[kv.index(after: i)...])
            }
        }
        guard let street = params["streetaddress"], !street.isEmpty else { return "Link is missing the street." }
        if street.contains(where: { $0.isWhitespace }) { return "Street must use %20 for spaces." }
        let csz = params["citystatezip"] ?? ""
        if capture(#"^([^+\s]+\+[A-Z]{2}\+\d{5})$"#, in: csz) == nil {
            return "citystatezip must look like City+ST+12345."
        }
        return nil
    }

    static func findTPSLink(in text: String) -> String? {
        capture(#"(https?://(?:www\.)?truepeoplesearch\.com/resultaddress\?\S+)"#,
                in: text, options: .caseInsensitive)
    }

    static func parseFields(_ text: String) -> Address {
        func get(_ p: String) -> String {
            clean(capture(p, in: text, options: [.caseInsensitive, .anchorsMatchLines]) ?? "")
        }
        return Address(
            street: get(#"^\s*street(?:\s*address)?\s*[:=]\s*(.+)$"#),
            city: get(#"^\s*city\s*[:=]\s*(.+)$"#),
            state: get(#"^\s*state\s*[:=]\s*(.+)$"#),
            zip: get(#"^\s*zip(?:\s*code)?\s*[:=]\s*(.+)$"#)
        )
    }

    // MARK: - Contacts

    static func monYear(_ s: String) -> Int {
        let months = ["jan", "feb", "mar", "apr", "may", "jun", "jul", "aug", "sep", "oct", "nov", "dec"]
        guard let mon = capture(#"([A-Za-z]{3})[a-z]*\.?\s+\d{4}"#, in: s),
              let year = capture(#"[A-Za-z]{3}[a-z]*\.?\s+(\d{4})"#, in: s),
              let mi = months.firstIndex(of: mon.lowercased()),
              let y = Int(year) else { return 0 }
        return y * 12 + mi + 1
    }

    /// Mobile first, then most recently reported, then original order.
    static func rank(_ phones: [Phone]) -> [Phone] {
        func mobile(_ p: Phone) -> Int {
            p.type.range(of: "wireless|mobile|cell", options: [.regularExpression, .caseInsensitive]) != nil ? 1 : 0
        }
        return phones.enumerated().sorted { a, b in
            let ma = mobile(a.element), mb = mobile(b.element)
            if ma != mb { return ma > mb }
            let da = monYear(a.element.last), db = monYear(b.element.last)
            if da != db { return da > db }
            return a.offset < b.offset
        }.map(\.element)
    }

    static func formatPhone(_ d: String) -> String {
        let x = Array(d.suffix(10))
        guard x.count == 10 else { return d }
        return "(\(String(x[0..<3]))) \(String(x[3..<6]))-\(String(x[6..<10]))"
    }

    static func splitName(_ full: String) -> (first: String, last: String) {
        let parts = clean(full).split(separator: " ").map(String.init)
        return (parts.first ?? "", parts.dropFirst().joined(separator: " "))
    }
}
