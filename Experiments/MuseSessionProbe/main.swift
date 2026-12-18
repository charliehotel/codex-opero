import AppKit
import WebKit

final class Probe: NSObject, NSApplicationDelegate, WKUIDelegate {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 740),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
    let status = NSTextField(labelWithString: "Sign in on Muse if needed, then open Settings → General.")
    let home = URL(string: "https://muse.ai/")!
    lazy var web: WKWebView = {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = WKWebsiteDataStore.default()
        let view = WKWebView(frame: .zero, configuration: config)
        view.uiDelegate = self
        return view
    }()

    func applicationDidFinishLaunching(_ notification: Notification) {
        let mainMenu = NSMenu()
        let appItem = NSMenuItem()
        mainMenu.addItem(appItem)
        let appMenu = NSMenu()
        appMenu.addItem(withTitle: "Quit Muse Session Test", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        appItem.submenu = appMenu
        NSApp.mainMenu = mainMenu
        let panel = NSView()
        let open = NSButton(title: "Open Muse", target: self, action: #selector(openMuse))
        let read = NSButton(title: "Check Usage", target: self, action: #selector(readUsage))
        status.lineBreakMode = .byTruncatingTail
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let bar = NSStackView(views: [open, read, status])
        bar.orientation = .horizontal
        bar.spacing = 10
        bar.translatesAutoresizingMaskIntoConstraints = false
        web.translatesAutoresizingMaskIntoConstraints = false
        panel.addSubview(bar)
        panel.addSubview(web)
        NSLayoutConstraint.activate([
            bar.topAnchor.constraint(equalTo: panel.topAnchor, constant: 10),
            bar.leadingAnchor.constraint(equalTo: panel.leadingAnchor, constant: 12),
            bar.trailingAnchor.constraint(equalTo: panel.trailingAnchor, constant: -12),
            web.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 10),
            web.leadingAnchor.constraint(equalTo: panel.leadingAnchor),
            web.trailingAnchor.constraint(equalTo: panel.trailingAnchor),
            web.bottomAnchor.constraint(equalTo: panel.bottomAnchor)
        ])
        window.minSize = NSSize(width: 620, height: 440)
        window.title = "Opero · Muse Session Test"
        window.contentView = panel
        window.center()
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        openMuse()
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if navigationAction.targetFrame == nil, navigationAction.request.url?.scheme == "https" {
            webView.load(navigationAction.request)
        }
        return nil
    }

    @objc func openMuse() {
        status.stringValue = "Sign in on Muse if needed, then open Settings → General."
        web.load(URLRequest(url: home))
    }

    @objc func readUsage() {
        guard web.url?.scheme == "https", web.url?.host == "muse.ai" else {
            status.stringValue = "Open the Muse settings page before checking."
            return
        }
        status.stringValue = "Checking visible Usage values…"
        let script = #"""
        (() => {
          if (location.origin !== 'https://muse.ai') return null;
          const visible = el => el.getClientRects().length > 0 && !!el.innerText &&
                                getComputedStyle(el).visibility !== 'hidden';
          const extraLabel = /^(?:추가\s*토큰|additional tokens|extra tokens|purchased tokens|top[- ]?up tokens)$/i;
          const used = /(\d{1,3})\s*%\s*(?:사용함|used)/i;
          const reset = /재설정|resets?|resetting/i;
          const balance = /남음|remaining|left|tokens?/i;
          const roots = [...document.querySelectorAll('[role="dialog"], dialog')].filter(visible);
          if (!roots.length) roots.push(document.body);
          const exact = [];
          for (const root of roots) {
            for (const el of root.querySelectorAll('h1,h2,h3,h4,span,p,div,label')) {
              if (el.children.length === 0 && visible(el) && extraLabel.test(el.innerText.trim())) exact.push(el);
            }
          }
          for (const start of exact) {
            let node = start.parentElement;
            for (let i = 0; node && i < 7; i++, node = node.parentElement) {
              if (node === document.body || node === document.documentElement) break;
              const lines = node.innerText.split('\n').map(x => x.trim()).filter(Boolean);
              if (lines.length > 24) break;
              const extra = lines.findIndex(x => extraLabel.test(x));
              if (extra < 0) continue;
              const before = lines.slice(0, extra);
              const week = before.map(x => x.match(used)).filter(Boolean);
              const date = before.find(x => reset.test(x));
              const top = lines.slice(extra + 1).find(x => used.test(x) && balance.test(x));
              if (week.length !== 1 || !date || !top) continue;
              const pct = Number(week[0][1]);
              if (!Number.isInteger(pct) || pct < 0 || pct > 100 || date.length > 120 || top.length > 120) continue;
              return {remaining: 100 - pct, reset: date, topup: top};
            }
          }
          return null;
        })()
        """#
        web.evaluateJavaScript(script, in: nil, in: .defaultClient) { [weak self] result in
            guard let self else { return }
            switch result {
            case .success(let output):
                if let values = output as? [String: Any],
                   let remaining = (values["remaining"] as? NSNumber)?.intValue,
                   let reset = values["reset"] as? String,
                   let topup = values["topup"] as? String {
                    self.status.stringValue = "Weekly \(remaining)% left  ·  \(reset)  ·  \(topup)"
                    self.status.toolTip = self.status.stringValue
                } else {
                    self.status.stringValue = "Usage not found. Open Settings → General and check again."
                    self.status.toolTip = nil
                }
            case .failure:
                self.status.stringValue = "Could not read Usage on this page."
                self.status.toolTip = nil
            }
        }
    }
}

let app = NSApplication.shared
let delegate = Probe()
app.delegate = delegate
app.setActivationPolicy(.regular)
withExtendedLifetime(delegate) { app.run() }
