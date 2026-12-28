import AppKit
import ImageIO
import WebKit

// Only the local parent frame may invoke the native save panel. Photopea exchanges
// image buffers with that frame using its documented cross-origin messaging API.
@MainActor final class WebEditor: NSObject, WKNavigationDelegate {
    private static let maxEncodedPNGCharacters = 64 * 1024 * 1024

    private final class WeakMessageHandler: NSObject, WKScriptMessageHandler {
        weak var owner: WebEditor?
        init(owner: WebEditor) { self.owner = owner }
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            owner?.handleScriptMessage(message)
        }
    }

    let view: WKWebView
    var onSave: ((Data) -> Void)?
    private var messageProxy: WeakMessageHandler?

    init(image: CGImage) throws {
        let data = try ImageFile.data(image, as: .png)
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let contentController = WKUserContentController()
        config.userContentController = contentController
        self.view = WKWebView(frame: .zero, configuration: config)
        super.init()

        let proxy = WeakMessageHandler(owner: self)
        self.messageProxy = proxy
        contentController.add(proxy, name: "savePNG")
        view.navigationDelegate = self
        view.loadHTMLString("""
        <!doctype html><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="default-src 'none'; frame-src https://www.photopea.com; style-src 'unsafe-inline'; script-src 'unsafe-inline';">
        <style>
        *{box-sizing:border-box}:root{color-scheme:light dark}body{margin:0;height:100vh;display:flex;flex-direction:column;background:Canvas;color:CanvasText;font:13px -apple-system,sans-serif}
        header{height:40px;display:flex;align-items:center;justify-content:space-between;padding:0 12px;border-bottom:1px solid color-mix(in srgb,CanvasText 14%,transparent)}
        iframe{width:100%;flex:1;border:0}button{border:0;border-radius:999px;padding:5px 14px;font:inherit;font-weight:600;background:AccentColor;color:AccentColorText}button:disabled{opacity:.4}
        </style>
        <header><span id="status" aria-live="polite">Loading</span><button id="save" disabled>Save PNG</button></header>
        <script>
        const originURL = "https://www.photopea.com";
        const statusLabel = document.getElementById("status");
        const save = document.getElementById("save");
        let phase = "loading";
        let saveTimer = null;
        window.addEventListener("message", event => {
          const editor = document.getElementById("editor");
          if (!editor || event.origin !== originURL || event.source !== editor.contentWindow) return;
          if (event.data === "done" && phase === "loading") {
            phase = "opening";
            const raw = atob("\(data.base64EncodedString())");
            const bytes = new Uint8Array(raw.length);
            for (let i = 0; i < raw.length; i++) bytes[i] = raw.charCodeAt(i);
            editor.contentWindow.postMessage(bytes.buffer, originURL, [bytes.buffer]);
          } else if (event.data === "done" && phase === "opening") {
            phase = "ready"; save.disabled = false; statusLabel.textContent = "";
          } else if (event.data instanceof ArrayBuffer && phase === "saving") {
            if (saveTimer !== null) { clearTimeout(saveTimer); saveTimer = null; }
            const bytes = new Uint8Array(event.data);
            const chunks = [];
            for (let i = 0; i < bytes.length; i += 32768) {
              chunks.push(String.fromCharCode(...bytes.subarray(i, i + 32768)));
            }
            window.webkit.messageHandlers.savePNG.postMessage(btoa(chunks.join("")));
            phase = "ready"; save.disabled = false; statusLabel.textContent = "";
          }
        });
        save.onclick = () => {
          if (phase !== "ready") return;
          phase = "saving"; save.disabled = true; statusLabel.textContent = "Preparing PNG";
          document.getElementById("editor").contentWindow.postMessage('app.activeDocument.saveToOE("png");', originURL);
          if (saveTimer !== null) clearTimeout(saveTimer);
          saveTimer = setTimeout(() => {
            saveTimer = null;
            if (phase === "saving") { phase = "ready"; save.disabled = false; statusLabel.textContent = "Couldn’t export. Try saving again."; }
          }, 20000);
        };
        setTimeout(() => {
          if (phase === "loading" || phase === "opening") {
            statusLabel.textContent = "Photopea is taking longer to load. ";
            const retry = document.createElement("button"); retry.textContent = "Reload";
            retry.onclick = () => { phase = "loading"; statusLabel.textContent = "Opening Photopea"; document.getElementById("editor").src = originURL; };
            statusLabel.append(retry);
          }
        }, 25000);
        </script><iframe id="editor" title="Photopea image editor" sandbox="allow-scripts allow-same-origin allow-downloads allow-forms allow-popups" src="https://www.photopea.com/"></iframe>
        """, baseURL: nil)
    }

    func close() {
        onSave = nil
        view.navigationDelegate = nil
        view.configuration.userContentController.removeScriptMessageHandler(forName: "savePNG")
        view.configuration.userContentController.removeAllUserScripts()
        messageProxy?.owner = nil
        messageProxy = nil
        view.stopLoading()
        view.loadHTMLString("", baseURL: nil)
    }

    func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping @MainActor (WKNavigationActionPolicy) -> Void
    ) {
        if navigationAction.targetFrame?.isMainFrame == true {
            let url = navigationAction.request.url
            if url == nil || url?.absoluteString == "about:blank" {
                decisionHandler(.allow)
            } else {
                decisionHandler(.cancel)
            }
            return
        }
        decisionHandler(.allow)
    }

    private func handleScriptMessage(_ message: WKScriptMessage) {
        guard message.frameInfo.isMainFrame,
              message.name == "savePNG",
              let value = message.body as? String,
              value.count <= Self.maxEncodedPNGCharacters,
              let data = Data(base64Encoded: value),
              data.starts(with: [137, 80, 78, 71, 13, 10, 26, 10]) else { return }
        onSave?(data)
    }
}
