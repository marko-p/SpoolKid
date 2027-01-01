//
//  PrinterPageView.swift
//  SpoolKid
//
//  Purpose: A web page from the printer in the camera card (multiACE's
//  panel), touched directly, as tall as its content, with the page's own
//  questions ("Unload head 2?") shown as alerts: WebKit shows none by itself
//  and would answer No to each.
//

//
// Copyright (c) 2026 Marko Praprotnik. All rights reserved.
// Licensed under the GNU AGPL v3.0 only; commercial licenses: see COMMERCIAL.md.
// See LICENSE in the project root for details.
//

import SwiftUI
import WebKit

struct PrinterPageView: View {
    /// Nil while not connected or not on screen: no page is kept loaded.
    let request: URLRequest?
    let name: String
    let isFullscreen: Bool
    let toggleFullscreen: () -> Void
    @State private var contentHeight: CGFloat = 0
    @State private var failed = false
    @State private var attempt = 0

    /// Room for the panel's own pickers, which open over it.
    private static let minimumHeight: CGFloat = 300

    private var height: CGFloat { max(contentHeight, Self.minimumHeight) }

    var body: some View {
        VStack(spacing: 6) {
            page
                .frame(maxWidth: .infinity)
                .frame(minHeight: isFullscreen ? nil : height, maxHeight: height)
                .background(.black)
                .clipShape(RoundedRectangle(cornerRadius: isFullscreen ? 0 : 10, style: .continuous))
            if !isFullscreen {
                HStack {
                    Spacer(minLength: 0)
                    CameraExpandButton(action: toggleFullscreen)
                }
            }
        }
    }

    @ViewBuilder
    private var page: some View {
        if failed {
            VStack(spacing: 12) {
                Text("Can't load \(name) from the printer.", comment: "Printer tab camera card: a web page the printer serves did not load. The placeholder is the page's name, such as multiACE.")
                    .multilineTextAlignment(.center)
                Button {
                    failed = false
                    attempt += 1
                } label: {
                    Text("Try Again", comment: "Printer tab camera card: loads the printer's web page again after it failed.")
                        .frame(minHeight: 44)
                }
                .buttonStyle(.bordered)
            }
            .foregroundStyle(.white)
            .padding()
            .frame(maxHeight: .infinity)
        } else if let request {
            PrinterWebView(request: request, contentHeight: $contentHeight, failed: $failed)
                .id(attempt)
        } else {
            Color.black
        }
    }
}

private struct PrinterWebView: UIViewRepresentable {
    let request: URLRequest
    @Binding var contentHeight: CGFloat
    @Binding var failed: Bool

    private static let heightMessage = "height"

    /// Reports the panel's height as it changes, and stops iOS zooming in on
    /// the panel's small menus (below 16 pt) and enlarging text in landscape.
    private static let script = """
    document.querySelector('meta[name=viewport]')?.setAttribute('content', 'width=device-width, initial-scale=1, maximum-scale=1');
    document.documentElement.style.webkitTextSizeAdjust = '100%';
    let last = 0;
    setInterval(() => {
      const panel = document.querySelector('.panel');
      const height = panel ? Math.ceil(panel.getBoundingClientRect().height) : 0;
      if (height && height !== last) { last = height; window.webkit.messageHandlers.height.postMessage(height); }
    }, 500);
    """

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.addUserScript(
            WKUserScript(source: Self.script, injectionTime: .atDocumentEnd, forMainFrameOnly: true))
        configuration.userContentController.add(context.coordinator, name: Self.heightMessage)
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.navigationDelegate = context.coordinator
        webView.uiDelegate = context.coordinator
        webView.isOpaque = false
        webView.backgroundColor = .black
        // A panel that fits leaves the drag to the tab.
        webView.scrollView.bounces = false
        webView.load(request)
        return webView
    }

    func updateUIView(_ webView: WKWebView, context: Context) {
        context.coordinator.parent = self
        webView.isUserInteractionEnabled = context.environment.isEnabled
    }

    static func dismantleUIView(_ webView: WKWebView, coordinator: Coordinator) {
        webView.stopLoading()
        // The controller keeps its handler alive, and with it this page.
        webView.configuration.userContentController.removeAllScriptMessageHandlers()
    }

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {
        var parent: PrinterWebView

        init(_ parent: PrinterWebView) { self.parent = parent }

        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            guard let height = message.body as? Double else { return }
            parent.contentHeight = height
        }

        // MARK: Loading

        func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
            guard response.isForMainFrame, let http = response.response as? HTTPURLResponse, http.statusCode >= 400 else { return .allow }
            parent.failed = true
            return .cancel
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
            parent.failed = true
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            parent.failed = true
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            webView.load(parent.request)
        }

        // MARK: The page's windows and questions

        /// A link that opens a new window (the panel's full page) goes to the browser.
        func webView(
            _ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
            for action: WKNavigationAction, windowFeatures: WKWindowFeatures
        ) -> WKWebView? {
            if let url = action.request.url, ["http", "https"].contains(url.scheme) { UIApplication.shared.open(url) }
            return nil
        }

        func webView(
            _ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor () -> Void
        ) {
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: Self.ok, style: .default) { _ in completionHandler() })
            if !present(alert, over: webView) { completionHandler() }
        }

        func webView(
            _ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
            initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (Bool) -> Void
        ) {
            let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
            alert.addAction(UIAlertAction(title: Self.cancel, style: .cancel) { _ in completionHandler(false) })
            alert.addAction(UIAlertAction(title: Self.ok, style: .default) { _ in completionHandler(true) })
            if !present(alert, over: webView) { completionHandler(false) }
        }

        func webView(
            _ webView: WKWebView, runJavaScriptTextInputPanelWithPrompt prompt: String, defaultText: String?,
            initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping @MainActor (String?) -> Void
        ) {
            let alert = UIAlertController(title: nil, message: prompt, preferredStyle: .alert)
            alert.addTextField { $0.text = defaultText }
            alert.addAction(UIAlertAction(title: Self.cancel, style: .cancel) { _ in completionHandler(nil) })
            alert.addAction(UIAlertAction(title: Self.ok, style: .default) { [weak alert] _ in
                completionHandler(alert?.textFields?.first?.text ?? "")
            })
            if !present(alert, over: webView) { completionHandler(nil) }
        }

        private static var ok: String { String(localized: "OK") }
        private static var cancel: String { String(localized: "Cancel") }

        /// False when nothing can show it now; WebKit must still get an answer.
        private func present(_ alert: UIAlertController, over webView: WKWebView) -> Bool {
            guard var top = webView.window?.rootViewController else { return false }
            while let presented = top.presentedViewController { top = presented }
            guard !top.isBeingDismissed, !(top is UIAlertController) else { return false }
            top.present(alert, animated: true)
            return true
        }
    }
}
