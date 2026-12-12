import SwiftUI
import WebKit

@main
struct ClientLookupApp: App {
    @StateObject private var model = LookupModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .onOpenURL { model.handle(url: $0) }
        }
    }
}

/// The web view is always in the window (pages load and run normally);
/// the step screens sit on top of it until a page needs to be seen.
struct ContentView: View {
    @EnvironmentObject var model: LookupModel

    var body: some View {
        VStack(spacing: 0) {
            if model.showWeb { WebBar() }
            WebViewHost(webView: model.web.webView)
        }
        .overlay {
            if !model.showWeb { StepScreen() }
        }
    }
}

struct WebViewHost: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct WebBar: View {
    @EnvironmentObject var model: LookupModel

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(model.webMessage)
                .font(.subheadline.weight(.semibold))
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                switch model.webMode {
                case .check:
                    Button("Hide page") { model.showWeb = false }
                case .sceFilling:
                    ProgressView()
                    Spacer()
                    Button("Cancel") { model.finish() }
                case .sceReady:
                    Spacer()
                    Button("Done – clear everything") { model.finish() }
                        .buttonStyle(.borderedProminent)
                case .sceFailed:
                    Button("Copy form info") { model.copyFormInfo() }
                    Spacer()
                    Button("Done – clear") { model.finish() }
                        .buttonStyle(.borderedProminent)
                }
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(.thinMaterial)
    }
}

struct StepScreen: View {
    @EnvironmentObject var model: LookupModel

    var body: some View {
        NavigationStack {
            content
                .navigationTitle("Client Lookup")
                .navigationBarTitleDisplayMode(.inline)
        }
    }

    @ViewBuilder private var content: some View {
        switch model.step {
        case .address:
            AddressForm()
        case .working(let message):
            VStack(spacing: 18) {
                ProgressView()
                Text(message)
                Button("Show page") { model.showPage() }
                Button("Cancel", role: .cancel) { model.finish() }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
        case .pickPerson:
            PeopleList()
        case .pickContact:
            ContactList()
        case .confirm:
            ConfirmForm()
        case .failed(let message):
            VStack(spacing: 16) {
                Image(systemName: "exclamationmark.triangle").font(.largeTitle)
                Text(message).multilineTextAlignment(.center)
                Button("Retry") { model.retry() }.buttonStyle(.borderedProminent)
                Button("Show page") { model.showPage() }
                Button("Start over") { model.finish() }
            }
            .padding()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemGroupedBackground).ignoresSafeArea())
        }
    }
}

struct AddressForm: View {
    @EnvironmentObject var model: LookupModel

    var body: some View {
        Form {
            Section("Address") {
                TextField("Street", text: $model.address.street)
                    .textContentType(.streetAddressLine1)
                TextField("City", text: $model.address.city)
                TextField("State", text: $model.address.state)
                    .textInputAutocapitalization(.characters)
                TextField("ZIP", text: $model.address.zip)
                    .keyboardType(.numberPad)
            }
            if let error = model.addressError {
                Section { Text(error).foregroundStyle(.red) }
            }
            Section {
                Button { model.searchAddress() } label: {
                    Label("Search", systemImage: "magnifyingglass")
                }
                Button { model.useLocation() } label: {
                    Label(model.locating ? "Locating…" : "Use my location", systemImage: "location")
                }
                .disabled(model.locating)
                Button { model.pasteLink() } label: {
                    Label("Paste TruePeopleSearch link", systemImage: "doc.on.clipboard")
                }
            }
        }
    }
}

struct PeopleList: View {
    @EnvironmentObject var model: LookupModel

    var body: some View {
        List {
            Section("Who is the client?") {
                ForEach(model.people) { p in
                    Button { model.choose(p) } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(p.name).font(.headline).foregroundStyle(.primary)
                            if !p.info.isEmpty {
                                Text(p.info).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            Section { Button("Start over") { model.finish() } }
        }
    }
}

struct ContactList: View {
    @EnvironmentObject var model: LookupModel

    private var phones: [Contact] { model.contacts.filter { $0.method == "Phone" } }
    private var emails: [Contact] { model.contacts.filter { $0.method == "Email" } }

    var body: some View {
        List {
            Section {
                Text("Which contact did the client confirm? ⭐ = mobile, most recent. It's only a hint.")
                    .font(.footnote)
            }
            Section("Phones") {
                if phones.isEmpty { Text("None listed").foregroundStyle(.secondary) }
                ForEach(phones) { row($0) }
            }
            Section("Emails") {
                if emails.isEmpty { Text("None listed").foregroundStyle(.secondary) }
                ForEach(emails) { row($0) }
            }
            Section { Button("← Back to people") { model.step = .pickPerson } }
        }
    }

    private func row(_ c: Contact) -> some View {
        Button { model.choose(c) } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(c.title).foregroundStyle(.primary)
                    if !c.subtitle.isEmpty {
                        Text(c.subtitle).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if c.recommended {
                    Text("⭐ Recommended").font(.caption).foregroundStyle(.orange)
                }
            }
        }
    }
}

struct ConfirmForm: View {
    @EnvironmentObject var model: LookupModel

    var body: some View {
        Form {
            Section("Name on the SCE account (fix the split if needed)") {
                TextField("First", text: $model.firstName)
                TextField("Last", text: $model.lastName)
            }
            Section("Contact") {
                LabeledContent(model.contact?.method ?? "", value: model.contact?.title ?? "")
            }
            Section {
                Button("Fill SCE form") { model.fillSCE() }.bold()
            } footer: {
                Text("I fill the form only. You press CONTINUE.")
            }
            Section { Button("← Back") { model.step = .pickContact } }
        }
    }
}
