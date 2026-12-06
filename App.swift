import SwiftUI
import WebKit
import UIKit

@main
struct ArenaPocketApp: App {
    var body: some Scene { WindowGroup { BrowserScreen() } }
}

private struct SharedDownload: Identifiable {
    let id = UUID()
    let url: URL
}

private struct BrowserScreen: View {
    @State private var loading = true
    @State private var error: String?
    @State private var retry = UUID()
    @State private var shared: SharedDownload?

    var body: some View {
        ZStack {
            Color(uiColor: .systemBackground).ignoresSafeArea()
            ArenaWebView(loading: $loading, error: $error, share: { shared = SharedDownload(url: $0) })
                .id(retry)
            if loading && error == nil {
                ProgressView().padding(12).background(.regularMaterial, in: Capsule())
                    .frame(maxHeight: .infinity, alignment: .top).padding(.top, 8)
                    .allowsHitTesting(false)
            }
            if let error {
                VStack(spacing: 16) {
                    Image(systemName: "wifi.exclamationmark").font(.largeTitle)
                    Text("Не удалось открыть Arena").font(.headline)
                    Text(error).font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
                    Button("Повторить") { self.error = nil; loading = true; retry = UUID() }
                        .buttonStyle(.borderedProminent)
                }.padding(28).frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(Color(uiColor: .systemBackground))
            }
        }
        .sheet(item: $shared) { item in ShareSheet(url: item.url) }
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let url: URL
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: [url], applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}

private struct ArenaWebView: UIViewRepresentable {
    @Binding var loading: Bool
    @Binding var error: String?
    let share: (URL) -> Void

    func makeCoordinator() -> Coordinator { Coordinator(parent: self) }
    func makeUIView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .default()
        config.allowsInlineMediaPlayback = true
        let web = WKWebView(frame: .zero, configuration: config)
        web.navigationDelegate = context.coordinator
        web.uiDelegate = context.coordinator
        web.allowsBackForwardNavigationGestures = false
        let menuSwipe = UIScreenEdgePanGestureRecognizer(target: context.coordinator,
                                                        action: #selector(Coordinator.openChatsFromEdge(_:)))
        menuSwipe.edges = .left
        menuSwipe.cancelsTouchesInView = true
        web.addGestureRecognizer(menuSwipe)
        web.isOpaque = false
        web.backgroundColor = .systemBackground
        web.load(URLRequest(url: URL(string: "https://arena.ai/agent")!))
        return web
    }
    func updateUIView(_ view: WKWebView, context: Context) { context.coordinator.parent = self }
    static func dismantleUIView(_ view: WKWebView, coordinator: Coordinator) {
        view.stopLoading()
        view.navigationDelegate = nil
        view.uiDelegate = nil
    }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
        var parent: ArenaWebView
        private var downloadFiles: [ObjectIdentifier: URL] = [:]
        init(parent: ArenaWebView) { self.parent = parent }
        @objc func openChatsFromEdge(_ gesture: UIScreenEdgePanGestureRecognizer) {
            guard gesture.state == .ended, let web = gesture.view as? WKWebView,
                  gesture.translation(in: web).x > 35,
                  let host = web.url?.host?.lowercased(),
                  host == "arena.ai" || host == "www.arena.ai" else { return }
            // Only activate a visible, semantically identified sidebar control.
            // Never inspect messages or touch login / security-check controls.
            let script = """
            (() => {
              const visible = e => !!(e && e.getClientRects().length &&
                getComputedStyle(e).visibility !== 'hidden');
              const names = /^(open (sidebar|menu|navigation|chat history)|toggle (sidebar|menu|navigation)|sidebar|open chats|открыть (меню|боковую панель|историю чатов)|меню)$/i;
              const buttons = [...document.querySelectorAll('button,[role="button"]')];
              let target = buttons.find(e => visible(e) && names.test(
                (e.getAttribute('aria-label') || e.getAttribute('title') || '').trim()));
              if (!target) {
                const icon = [...document.querySelectorAll(
                  'button svg.lucide-panel-left, button svg.lucide-panel-left-open, button svg.lucide-menu, button svg.lucide-sidebar'
                )].find(visible);
                target = icon && icon.closest('button');
              }
              if (!target || target.disabled) return false;
              // Do not toggle an explicitly expanded menu closed.
              if (target.getAttribute('aria-expanded') === 'true') return true;
              target.click();
              return true;
            })()
            """
            web.evaluateJavaScript(script, completionHandler: nil)
        }

        func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
            parent.loading = true; parent.error = nil
        }
        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { parent.loading = false }
        private func failed(_ error: Error) {
            let ns = error as NSError
            if ns.code == NSURLErrorCancelled { return }
            parent.loading = false
            parent.error = error.localizedDescription
        }
        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { failed(error) }
        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { failed(error) }
        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            parent.loading = false
            parent.error = "iOS остановила страницу. Нажмите «Повторить», чтобы открыть её снова."
        }
        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
            guard let url = navigationAction.request.url else { decisionHandler(.cancel); return }
            let scheme = url.scheme?.lowercased() ?? ""
            if ["http", "https", "about", "blob", "data"].contains(scheme) {
                decisionHandler(navigationAction.shouldPerformDownload ? .download : .allow)
            } else {
                decisionHandler(.cancel)
                if ["mailto", "tel"].contains(scheme), navigationAction.navigationType == .linkActivated {
                    UIApplication.shared.open(url)
                }
            }
        }
        func webView(_ webView: WKWebView, decidePolicyFor navigationResponse: WKNavigationResponse,
                     decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
            decisionHandler(navigationResponse.canShowMIMEType ? .allow : .download)
        }
        // A target=_blank link opens in the same view instead of silently doing nothing.
        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if navigationAction.targetFrame == nil { webView.load(navigationAction.request) }
            return nil
        }
        func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
            download.delegate = self; parent.loading = false
        }
        func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
            download.delegate = self; parent.loading = false
        }
        func download(_ download: WKDownload, decideDestinationUsing response: URLResponse,
                      suggestedFilename: String, completionHandler: @escaping (URL?) -> Void) {
            let directory = FileManager.default.temporaryDirectory.appendingPathComponent("ArenaDownloads", isDirectory: true)
                .appendingPathComponent(UUID().uuidString, isDirectory: true)
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                let clean = (suggestedFilename as NSString).lastPathComponent
                let file = directory.appendingPathComponent(clean.isEmpty || clean == "." || clean == ".." ? "download" : clean)
                downloadFiles[ObjectIdentifier(download)] = file
                completionHandler(file)
            } catch { completionHandler(nil); failed(error) }
        }
        func downloadDidFinish(_ download: WKDownload) {
            if let url = downloadFiles.removeValue(forKey: ObjectIdentifier(download)) { parent.share(url) }
        }
        func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
            if let file = downloadFiles.removeValue(forKey: ObjectIdentifier(download)) {
                try? FileManager.default.removeItem(at: file.deletingLastPathComponent())
            }
            failed(error)
        }
    }
}
