import SwiftUI
import UIKit
import CoreLocation

struct FillArgs: Encodable {
    let first: String
    let last: String
    let method: String
    let value: String
}

struct SafariPage: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

enum Step: Equatable {
    case address
    case client
    case failed(String)
}

enum WebMode { case info, sceFilling, sceReady, sceFailed }

@MainActor
final class LookupModel: ObservableObject {
    @Published var step: Step = .address
    @Published var address = Address()
    @Published var addressError: String?
    @Published var locating = false

    /// TruePeopleSearch is shown in a real Safari window (SFSafariViewController).
    /// You read the residents there yourself; the app never reads that page.
    @Published var safariPage: SafariPage?
    private var resultsURL: URL?

    @Published var firstName = ""
    @Published var lastName = ""
    @Published var method = "Phone"
    @Published var contactValue = ""
    @Published var entryError: String?

    @Published var showWeb = false
    @Published var webMode: WebMode = .info
    @Published var webMessage = ""

    let web = WebDriver()
    private let locator = LocationFetcher()
    private var task: Task<Void, Never>?

    // MARK: - Starting

    /// clientlookup://run?input=<text>  (from your Shortcut)
    func handle(url: URL) {
        let comps = URLComponents(url: url, resolvingAgainstBaseURL: false)
        let input = comps?.queryItems?.first(where: { $0.name == "input" })?.value ?? ""
        start(input: input)
    }

    func start(input: String) {
        finish(clearWeb: false)
        if let link = AddressTools.findTPSLink(in: input) {
            if let reason = AddressTools.checkURL(link) { step = .failed(reason); return }
            if let url = URL(string: link) { openResults(url) }
        } else if input.range(of: "CLIENT LOOKUP", options: .caseInsensitive) != nil {
            address = AddressTools.parseFields(input)
            searchAddress()
        } else if input.isEmpty {
            useLocation()
        } else {
            addressError = "Couldn't read an address from that text."
        }
    }

    func pasteLink() {
        start(input: UIPasteboard.general.string ?? "")
    }

    func searchAddress() {
        do {
            addressError = nil
            openResults(try AddressTools.buildURL(address))
        } catch {
            addressError = error.localizedDescription
            step = .address
        }
    }

    func useLocation() {
        addressError = nil
        locating = true
        Task {
            defer { locating = false }
            do {
                let loc = try await locator.current()
                let marks = try await CLGeocoder().reverseGeocodeLocation(loc)
                if let p = marks.first {
                    address = Address(
                        street: [p.subThoroughfare, p.thoroughfare].compactMap { $0 }.joined(separator: " "),
                        city: p.locality ?? "",
                        state: p.administrativeArea ?? "",
                        zip: p.postalCode ?? "")
                }
            } catch {
                addressError = "Couldn't get your location. Type the address instead."
            }
        }
    }

    // MARK: - TruePeopleSearch (in Safari)

    private func openResults(_ url: URL) {
        resultsURL = url
        step = .client
        safariPage = SafariPage(url: url)
    }

    func reopenResults() {
        if let url = resultsURL { safariPage = SafariPage(url: url) }
    }

    // MARK: - Pasting from Safari

    func pasteName() {
        let n = AddressTools.splitName(UIPasteboard.general.string ?? "")
        firstName = n.first
        lastName = n.last
    }

    func pasteContact() {
        let text = UIPasteboard.general.string ?? ""
        if let email = AddressTools.capture(#"([A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,})"#, in: text) {
            method = "Email"
            contactValue = email.lowercased()
        } else {
            method = "Phone"
            contactValue = AddressTools.formatPhone(String(AddressTools.digits(text).suffix(10)))
        }
    }

    // MARK: - SCE

    /// Shows the SCE page, then fills it while you watch. Never presses Continue.
    func fillSCE() {
        entryError = nil
        let first = AddressTools.clean(firstName)
        let last = AddressTools.clean(lastName)
        var value = AddressTools.clean(contactValue)
        if method == "Phone" {
            value = String(AddressTools.digits(value).suffix(10))
            guard value.count == 10 else { entryError = "Enter a 10-digit phone number."; return }
        } else {
            guard value.contains("@") else { entryError = "Enter a valid email."; return }
        }
        guard !first.isEmpty, !last.isEmpty else { entryError = "Enter the first and last name."; return }

        let args = FillArgs(first: first, last: last, method: method, value: value)
        let argJSON = (try? JSONEncoder().encode(args)).flatMap { String(data: $0, encoding: .utf8) } ?? "{}"
        webMode = .sceFilling
        webMessage = "Filling the SCE form…"
        showWeb = true
        task?.cancel()
        task = Task { [weak self] in
            guard let self else { return }
            await self.web.load(AddressTools.sceURL)
            var r = ProbeResult(state: "retry")
            for i in 0..<25 {
                if Task.isCancelled { return }
                try? await Task.sleep(nanoseconds: i == 0 ? 800_000_000 : 1_000_000_000)
                r = await self.web.run("sceFillProbe", argJSON: argJSON, checkVerification: false)
                if r.state == "filled" { break }
            }
            if Task.isCancelled { return }
            if Self.matches(r.filled, args) {
                self.webMode = .sceReady
                self.webMessage = "✅ Filled. Press CONTINUE when the client is ready. They receive and enter the code themselves."
            } else {
                self.webMode = .sceFailed
                self.webMessage = "Couldn't fill every field" + (r.why.map { " (\($0))" } ?? "") +
                    ". Finish it by hand, or tap Copy form info and send it to Claude."
            }
        }
    }

    static func matches(_ f: Filled?, _ a: FillArgs) -> Bool {
        guard let f else { return false }
        guard f.first == a.first, f.last == a.last else { return false }
        if a.method == "Phone" {
            return AddressTools.digits(f.value ?? "").hasSuffix(AddressTools.digits(a.value))
        }
        return f.value == a.value
    }

    /// Copies only the form's field labels/types (no client data).
    func copyFormInfo() {
        Task {
            let r = await web.run("sceDescribeProbe", checkVerification: false)
            UIPasteboard.general.string = (r.fields ?? ["(no fields found)"]).joined(separator: "\n")
            webMessage = "Form info copied. Paste it to Claude."
        }
    }

    func backToEntry() {
        task?.cancel()
        showWeb = false
    }

    /// Ends the lookup: hides the page, wipes web data and all client details.
    func finish(clearWeb: Bool = true) {
        task?.cancel()
        task = nil
        showWeb = false
        webMode = .info
        webMessage = ""
        safariPage = nil
        resultsURL = nil
        firstName = ""
        lastName = ""
        method = "Phone"
        contactValue = ""
        entryError = nil
        address = Address()
        addressError = nil
        step = .address
        if clearWeb { Task { await web.clear() } }
    }
}
