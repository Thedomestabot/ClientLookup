import SwiftUI
import UIKit
import CoreLocation

struct Contact: Identifiable, Hashable {
    let id = UUID()
    let method: String      // "Phone" or "Email"
    let value: String       // 10 digits for phone, address for email
    let title: String
    let subtitle: String
    let recommended: Bool
}

struct FillArgs: Encodable {
    let first: String
    let last: String
    let method: String
    let value: String
}

enum Step: Equatable {
    case address
    case working(String)
    case pickPerson
    case pickContact
    case confirm
    case failed(String)
}

enum WebMode { case check, sceFilling, sceReady, sceFailed }

@MainActor
final class LookupModel: ObservableObject {
    @Published var step: Step = .address
    @Published var address = Address()
    @Published var addressError: String?
    @Published var locating = false
    @Published var people: [Person] = []
    @Published var person: Person?
    @Published var contacts: [Contact] = []
    @Published var contact: Contact?
    @Published var firstName = ""
    @Published var lastName = ""
    @Published var showWeb = false
    @Published var webMode: WebMode = .check
    @Published var webMessage = ""

    let web = WebDriver()
    private let locator = LocationFetcher()
    private var task: Task<Void, Never>?
    private var retryAction: (() -> Void)?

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
            if let url = URL(string: link) { search(url) }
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
            search(try AddressTools.buildURL(address))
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

    // MARK: - Flow

    private func run(_ message: String, retry: @escaping () -> Void,
                     _ body: @escaping @MainActor () async -> Void) {
        task?.cancel()
        retryAction = retry
        step = .working(message)
        task = Task { await body() }
    }

    func retry() { retryAction?() }

    func showPage() {
        webMode = .check
        webMessage = "This is the page the app is working on. Tap Hide page to go back."
        showWeb = true
    }

    func search(_ url: URL) {
        run("Finding residents…", retry: { [weak self] in self?.search(url) }) { [weak self] in
            guard let self else { return }
            let r = await self.openAndPoll(url, probe: "tpsNamesProbe")
            switch r.state {
            case "ready":
                self.people = r.people ?? []
                self.step = self.people.isEmpty ? .failed("No residents listed at this address.") : .pickPerson
            case "no_results":
                self.step = .failed("No residents listed at this address.")
            case "cancelled":
                break
            default:
                self.step = .failed("The results page didn't load within 60 seconds.")
            }
        }
    }

    func choose(_ p: Person) {
        person = p
        guard let url = URL(string: p.url) else { return }
        run("Opening \(p.name)…", retry: { [weak self] in self?.choose(p) }) { [weak self] in
            guard let self else { return }
            let r = await self.openAndPoll(url, probe: "tpsProfileProbe")
            if r.state == "cancelled" { return }
            guard r.state == "ready" else { self.step = .failed("The profile page didn't load."); return }
            self.contacts = Self.buildContacts(phones: r.phones ?? [], emails: r.emails ?? [])
            self.step = .pickContact
        }
    }

    static func buildContacts(phones: [Phone], emails: [String]) -> [Contact] {
        var out: [Contact] = []
        for (i, p) in AddressTools.rank(phones).enumerated() {
            let d = String(AddressTools.digits(p.number).suffix(10))
            out.append(Contact(method: "Phone", value: d, title: AddressTools.formatPhone(d),
                               subtitle: [p.type, p.last.isEmpty ? nil : "Last reported \(p.last)"]
                                   .compactMap { $0 }.joined(separator: " · "),
                               recommended: i == 0))
        }
        for e in emails {
            out.append(Contact(method: "Email", value: e, title: e, subtitle: "", recommended: false))
        }
        return out
    }

    func choose(_ c: Contact) {
        contact = c
        let n = AddressTools.splitName(person?.name ?? "")
        firstName = n.first
        lastName = n.last
        step = .confirm
    }

    /// Shows the SCE page, then fills it while you watch. Never presses Continue.
    func fillSCE() {
        guard let c = contact else { return }
        let args = FillArgs(first: AddressTools.clean(firstName), last: AddressTools.clean(lastName),
                            method: c.method, value: c.value)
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

    /// Ends the lookup: hides the page, wipes web data and all client details.
    func finish(clearWeb: Bool = true) {
        task?.cancel()
        task = nil
        retryAction = nil
        showWeb = false
        webMode = .check
        webMessage = ""
        people = []
        person = nil
        contacts = []
        contact = nil
        firstName = ""
        lastName = ""
        address = Address()
        addressError = nil
        step = .address
        if clearWeb { Task { await web.clear() } }
    }

    // MARK: - Page polling

    private func openAndPoll(_ url: URL, probe: String) async -> ProbeResult {
        await web.load(url)
        var deadline = Date().addingTimeInterval(60)
        var checkShown = false
        while Date() < deadline {
            if Task.isCancelled { return ProbeResult(state: "cancelled") }
            let r = await web.run(probe, checkVerification: true)
            if r.state == "verification" {
                if !checkShown {
                    checkShown = true
                    webMode = .check
                    webMessage = "Tap the human check yourself. This closes on its own once the page loads."
                    showWeb = true
                }
                deadline = Date().addingTimeInterval(120)
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                continue
            }
            if checkShown && webMode == .check { showWeb = false }
            if r.state != "loading" { return r }
            try? await Task.sleep(nanoseconds: 1_500_000_000)
        }
        return ProbeResult(state: "timeout")
    }
}
