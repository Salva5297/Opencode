import SwiftUI
import WebKit

/// El navegador de la app: WKWebView nativo, sin proxy y sin credenciales
/// inyectadas. Solo carga http/https alcanzables desde el iPhone.
@MainActor
final class BrowserModel: NSObject, ObservableObject, WKNavigationDelegate {
    @Published var currentURL: String
    @Published var pageTitle: String = ""
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var isLoading = false
    @Published var errorText: String?
    @Published var address: String

    let webView: WKWebView

    init(url: String) {
        self.currentURL = url
        self.address = url

        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        self.webView = WKWebView(frame: .zero, configuration: configuration)

        super.init()

        webView.navigationDelegate = self
        webView.allowsBackForwardNavigationGestures = true

        if let url = BrowserURL.normalize(url) {
            load(url)
        } else {
            errorText = "La dirección no es válida. Usa http:// o https://."
        }
    }

    func submitAddress() {
        guard let url = BrowserURL.normalize(address) else {
            errorText = "La dirección no es válida. Usa http:// o https://."
            return
        }
        load(url)
    }

    func load(_ url: URL) {
        errorText = nil
        currentURL = url.absoluteString
        address = url.absoluteString
        webView.load(URLRequest(url: url))
    }

    func goBack() {
        guard webView.canGoBack else { return }
        webView.goBack()
    }

    func goForward() {
        guard webView.canGoForward else { return }
        webView.goForward()
    }

    func reload() {
        if webView.isLoading {
            webView.stopLoading()
        } else if webView.url != nil {
            webView.reload()
        } else if let url = BrowserURL.normalize(currentURL) {
            load(url)
        }
    }

    private func syncFromWebView() {
        if let url = webView.url?.absoluteString, !url.isEmpty, url != "about:blank" {
            currentURL = url
            address = url
        }
        if let title = webView.title, !title.isEmpty {
            pageTitle = title
        }
        canGoBack = webView.canGoBack
        canGoForward = webView.canGoForward
        isLoading = webView.isLoading
    }

    // MARK: - WKNavigationDelegate

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }

        if let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            decisionHandler(.allow)
        } else {
            decisionHandler(.cancel)
        }
    }

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        isLoading = true
        errorText = nil
        syncFromWebView()
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        syncFromWebView()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        syncFromWebView()
        isLoading = false
    }

    func webView(
        _ webView: WKWebView,
        didFailProvisionalNavigation navigation: WKNavigation!,
        withError error: Error
    ) {
        isLoading = false
        errorText = error.localizedDescription
        syncFromWebView()
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        isLoading = false
        errorText = error.localizedDescription
        syncFromWebView()
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        errorText = "El navegador se cerró por falta de memoria. Recarga la página."
    }
}

struct BrowserPane: View {
    @ObservedObject var browser: BrowserModel
    let onLocationChange: (String, String) -> Void

    var body: some View {
        VStack(spacing: 0) {
            toolbar
            BrowserWebViewContainer(webView: browser.webView)

            if let error = browser.errorText {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(Color.black.opacity(0.35))
            }
        }
        .onChange(of: browser.currentURL) { _, newValue in
            onLocationChange(newValue, browser.pageTitle)
        }
        .onChange(of: browser.pageTitle) { _, newValue in
            onLocationChange(browser.currentURL, newValue)
        }
    }

    private var toolbar: some View {
        HStack(spacing: 6) {
            Button { browser.goBack() } label: {
                Image(systemName: "chevron.left")
            }
            .disabled(!browser.canGoBack)

            Button { browser.goForward() } label: {
                Image(systemName: "chevron.right")
            }
            .disabled(!browser.canGoForward)

            Button { browser.reload() } label: {
                Image(systemName: browser.isLoading ? "xmark" : "arrow.clockwise")
            }

            TextField("http://192.168.1.10:3000", text: $browser.address)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
                .textFieldStyle(.roundedBorder)
                .onSubmit { browser.submitAddress() }

            Button { browser.submitAddress() } label: {
                Image(systemName: "arrow.right.circle.fill")
            }
        }
        .font(.system(size: 15))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(.bar)
    }
}

struct BrowserWebViewContainer: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView {
        webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}
