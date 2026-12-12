import SwiftUI
import WebKit
import SafariServices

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

/// The SCE web view is always in the window (so it loads normally);
/// the step screens sit on top of it until the SCE page needs to be seen.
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
        .fullScreenCover(item: $model.safariPage) { page in
            SafariView(url: page.url).ignoresSafeArea()
        }
    }
}

struct WebViewHost: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

/// Real Safari (Apple's SFSafariViewController). The app can't read or
/// script this page; you look up the client there yourself.
struct SafariView: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> SFSafariViewController {
        let vc = SFSafariViewController(url: url)
        vc.dismissButtonStyle = .done
        return vc
    }
    func updateUIViewController(_ vc: SFSafariViewController, context: Context) {}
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
                case .info:
                    Button("Back") { model.backToEntry() }
                case .sceFilling:
                    ProgressView()
                    Spacer()
                    Button("Back") { model.backToEntry() }
                case .sceReady:
                    Button("Back") { model.backToEntry() }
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
        case .client:
            ClientForm()
        case .failed(let message):
            VStack(spacing: 16) {
                Image(systemName: "exclamationmark.triangle").font(.largeTitle)
                Text(message).multilineTextAlignment(.center)
                Button("Start over") { model.finish() }.buttonStyle(.borderedProminent)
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
                    Label("Look up residents", systemImage: "magnifyingglass")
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

struct ClientForm: View {
    @EnvironmentObject var model: LookupModel

    var body: some View {
        Form {
            Section {
                Button { model.reopenResults() } label: {
                    Label("Open residents in Safari", systemImage: "safari")
                }
            } footer: {
                Text("Find the client there, copy their name and the contact they confirm, then tap Done.")
            }

            Section("Name on the SCE account") {
                TextField("First", text: $model.firstName)
                    .textContentType(.givenName)
                TextField("Last", text: $model.lastName)
                    .textContentType(.familyName)
                Button { model.pasteName() } label: {
                    Label("Paste full name", systemImage: "doc.on.clipboard")
                }
            }

            Section("Contact the client confirmed") {
                Picker("Method", selection: $model.method) {
                    Text("Phone").tag("Phone")
                    Text("Email").tag("Email")
                }
                .pickerStyle(.segmented)
                TextField(model.method == "Phone" ? "Phone number" : "Email", text: $model.contactValue)
                    .keyboardType(model.method == "Phone" ? .phonePad : .emailAddress)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button { model.pasteContact() } label: {
                    Label("Paste phone or email", systemImage: "doc.on.clipboard")
                }
            }

            if let error = model.entryError {
                Section { Text(error).foregroundStyle(.red) }
            }

            Section {
                Button("Fill SCE form") { model.fillSCE() }.bold()
            } footer: {
                Text("I fill the form only. You press CONTINUE.")
            }

            Section { Button("Start over") { model.finish() } }
        }
    }
}
