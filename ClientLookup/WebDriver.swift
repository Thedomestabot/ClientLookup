import Foundation
import WebKit

struct Person: Decodable, Identifiable, Hashable {
    let name: String
    let info: String
    let url: String
    var id: String { url }
}

struct Phone: Decodable, Hashable {
    let number: String
    let type: String
    let last: String
}

struct Filled: Decodable {
    var first: String? = nil
    var last: String? = nil
    var value: String? = nil
}

struct ProbeResult: Decodable {
    var state: String
    var why: String? = nil
    var people: [Person]? = nil
    var phones: [Phone]? = nil
    var emails: [String]? = nil
    var filled: Filled? = nil
    var fields: [String]? = nil
}

/// Owns the one web view the app uses. Its storage lives in memory only
/// (nonPersistent) and is wiped by clear(), so nothing is written to disk.
@MainActor
final class WebDriver: NSObject, WKNavigationDelegate {
    let webView: WKWebView
    private var loadContinuation: CheckedContinuation<Void, Never>?
    private var currentNavigation: WKNavigation?
    private var loadID = 0

    override init() {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = true
    }

    /// Loads a page and returns when it finishes (or after 30 s).
    func load(_ url: URL) async {
        finishLoad()
        loadID += 1
        let myID = loadID
        await withCheckedContinuation { (c: CheckedContinuation<Void, Never>) in
            loadContinuation = c
            currentNavigation = webView.load(URLRequest(url: url))
            Task { @MainActor [weak self] in
                try? await Task.sleep(nanoseconds: 30_000_000_000)
                if let self, self.loadID == myID { self.finishLoad() }
            }
        }
    }

    private func finishLoad() {
        let c = loadContinuation
        loadContinuation = nil
        currentNavigation = nil
        c?.resume()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if navigation === currentNavigation { finishLoad() }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        if navigation === currentNavigation { finishLoad() }
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        if navigation === currentNavigation { finishLoad() }
    }

    /// Runs one probe function from Probes.library inside the current page.
    func run(_ probe: String, argJSON: String = "", checkVerification: Bool) async -> ProbeResult {
        let js = """
        (function(){
        try {
        \(Probes.library)
        if (\(checkVerification ? "true" : "false") && pageIsVerification()) return JSON.stringify({state:"verification"});
        return JSON.stringify(\(probe)(\(argJSON)));
        } catch (e) { return JSON.stringify({state:"loading", why:String(e && e.message || e)}); }
        })()
        """
        let raw: Any? = await withCheckedContinuation { (c: CheckedContinuation<Any?, Never>) in
            webView.evaluateJavaScript(js) { result, _ in c.resume(returning: result) }
        }
        guard let s = raw as? String, let data = s.data(using: .utf8),
              let r = try? JSONDecoder().decode(ProbeResult.self, from: data) else {
            return ProbeResult(state: "loading")
        }
        return r
    }

    /// Blank page + wipe cookies, cache and storage.
    func clear() async {
        webView.stopLoading()
        await load(URL(string: "about:blank")!)
        await webView.configuration.websiteDataStore.removeData(
            ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
    }
}
