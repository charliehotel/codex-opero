import AppKit
import WebKit

final class Probe: NSObject, NSApplicationDelegate, WKUIDelegate {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 740),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
    let status = NSTextField(labelWithString: "Sign in on Muse if needed, then open Settings → General.")
    var backgroundCheckRunning = false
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
        window.title = "Opero · Muse Session Test 3"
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
        startCheck()
    }

    func startCheck() {
        guard !backgroundCheckRunning else { return }
        guard web.url?.scheme == "https", web.url?.host == "muse.ai" else {
            status.stringValue = "Sign in on Muse before checking."
            return
        }
        backgroundCheckRunning = true
        status.stringValue = "Opening Muse Usage…"
        status.toolTip = nil
        Task { @MainActor in
            defer { backgroundCheckRunning = false }
            let deadline = Date().addingTimeInterval(12)
            var clicked = Set<String>()
            var reason = "No Usage card appeared."
            repeat {
                guard web.url?.scheme == "https", web.url?.host == "muse.ai" else {
                    reason = "Sign-in or navigation required."
                    break
                }
                do {
                    let values = try await web.callAsyncJavaScript(
                        Self.usageBody, arguments: ["clickedMenu": clicked.contains("menu"),
                                                    "clickedSettings": clicked.contains("settings"),
                                                    "clickedGeneral": clicked.contains("general")],
                        in: nil, contentWorld: .defaultClient
                    ) as? [String: Any]
                    if let remaining = (values?["remaining"] as? NSNumber)?.intValue,
                       let reset = values?["reset"] as? String,
                       let topup = values?["topup"] as? String {
                        status.stringValue = "Usage found · Weekly \(remaining)% left · \(reset) · \(topup)"
                        status.toolTip = status.stringValue
                        return
                    }
                    if let step = values?["step"] as? String,
                       ["menu", "settings", "general"].contains(step),
                       let x = (values?["x"] as? NSNumber)?.doubleValue,
                       let y = (values?["y"] as? NSNumber)?.doubleValue {
                        guard clickInWebView(x: x, y: y) else {
                            reason = "Keep the test window active during the check."
                            break
                        }
                        clicked.insert(step)
                    }
                    if let detail = values?["reason"] as? String { reason = detail }
                } catch {
                    reason = "Could not read Muse yet."
                }
                try? await Task.sleep(for: .milliseconds(400))
            } while Date() < deadline
            status.stringValue = "Check stopped: \(reason) Open Settings → General manually to retry."
            status.toolTip = status.stringValue
        }
    }

    @MainActor
    func clickInWebView(x: Double, y: Double) -> Bool {
        guard x.isFinite, y.isFinite, window.isKeyWindow, window.isVisible, NSApp.isActive else { return false }
        let cssScale = web.pageZoom
        let localY = web.isFlipped ? y * cssScale : web.bounds.height - y * cssScale
        let local = NSPoint(x: x * cssScale, y: localY)
        guard web.bounds.contains(local) else { return false }
        let point = web.convert(local, to: nil)
        let now = ProcessInfo.processInfo.systemUptime
        guard let down = NSEvent.mouseEvent(with: .leftMouseDown, location: point, modifierFlags: [], timestamp: now,
                                            windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                            clickCount: 1, pressure: 1),
              let up = NSEvent.mouseEvent(with: .leftMouseUp, location: point, modifierFlags: [], timestamp: now + 0.01,
                                          windowNumber: window.windowNumber, context: nil, eventNumber: 0,
                                          clickCount: 1, pressure: 0) else { return false }
        window.sendEvent(down)
        window.sendEvent(up)
        return true
    }

    static let usageBody = #"""
        if (location.origin !== 'https://muse.ai') return {reason: 'Unexpected page.'};
        const visible = el => el.getClientRects().length > 0 &&
                              getComputedStyle(el).visibility !== 'hidden' &&
                              !el.closest('[aria-hidden="true"], [inert]');
        const norm = s => (s || '').replace(/\s+/g, ' ').trim();
        const hasName = (e, p) => [e.getAttribute('aria-label'), e.getAttribute('title'), e.innerText].some(s => p.test(norm(s)));
        const enabled = e => visible(e) && !e.disabled && e.getAttribute('aria-disabled') !== 'true';
        const query = (root, selector) => [...root.querySelectorAll(selector)].filter(enabled);
        const pressUnique = (items, step) => {
          if (items.length !== 1) return null;
          const rect = items[0].getBoundingClientRect();
          const x = (rect.left + rect.right) / 2;
          const y = (rect.top + rect.bottom) / 2;
          const hit = document.elementFromPoint(x, y);
          if (!hit || !items[0].contains(hit)) return null;
          return {step, x, y, reason: 'Pressed ' + step + '; waiting for confirmation.'};
        };
        const controls = 'button,[role="button"],[role="menuitem"],[role="tab"]';
        const dialogs = query(document, '[role="dialog"], dialog');
        const settingsDialog = dialogs.find(d =>
          hasName(d, /^(?:설정|settings)$/i) ||
          [...d.querySelectorAll('h1,h2,h3,h4,[role="heading"]')].some(h =>
            visible(h) && /^(?:설정|settings)$/i.test(norm(h.innerText))));
        const value = (() => {
          const extraLabel = /^(?:추가\s*토큰|additional tokens|extra tokens|purchased tokens|top[- ]?up tokens)$/i;
          const heading = /^(?:사용량|usage)$/i;
          const used = /(\d{1,3})\s*%\s*(?:사용함|used)/i;
          const reset = /재설정|resets?|resetting/i;
          const balance = /남음|remaining|left|tokens?/i;
          const headings = [...document.querySelectorAll('h1,h2,h3,h4,[role="heading"]')].filter(visible);
          const looksLikeSettings = headings.some(h => /^(?:설정|settings)$/i.test(norm(h.innerText))) &&
                                    headings.some(h => /^(?:일반|general)$/i.test(norm(h.innerText)));
          const roots = settingsDialog ? [settingsDialog] : (dialogs.length ? dialogs : (looksLikeSettings ? [document.body] : []));
          for (const root of roots) {
            const labels = [...root.querySelectorAll('span,p,div,label,h1,h2,h3,h4')];
            if (!labels.some(e => e.children.length === 0 && visible(e) && heading.test(norm(e.innerText)))) continue;
            for (const start of labels) {
              if (start.children.length !== 0 || !visible(start) || !extraLabel.test(norm(start.innerText))) continue;
              let node = start.parentElement;
              for (let i = 0; node && root.contains(node) && i < 8; i++, node = node.parentElement) {
                const lines = node.innerText.split('\n').map(norm).filter(Boolean);
                if (lines.length > 24) break;
                const extra = lines.findIndex(x => extraLabel.test(x));
                if (extra < 0) continue;
                const before = lines.slice(0, extra);
                const week = before.map(x => x.match(used)).filter(Boolean);
                const date = before.find(x => reset.test(x));
                const top = lines.slice(extra + 1).find(x => used.test(x) && balance.test(x));
                if (week.length !== 1 || !date || !top) continue;
                const pct = Number(week[0][1]);
                if (Number.isInteger(pct) && pct >= 0 && pct <= 100 && date.length <= 120 && top.length <= 120) {
                  return {remaining: 100 - pct, reset: date, topup: top};
                }
              }
            }
          }
          return null;
        })();
        if (value) return value;
        if (settingsDialog) {
          if (!clickedGeneral) {
            const general = query(settingsDialog, controls).filter(e => hasName(e, /^(?:일반|general)$/i));
            if (general.length === 1 && !general[0].matches('[aria-selected="true"], [aria-current="page"], [data-state="active"]')) {
              return pressUnique(general, 'general');
            }
          }
          return {reason: 'Settings opened but Usage is not ready.'};
        }
        if (dialogs.length) return {reason: 'Another dialog is open.'};
        if (!clickedSettings) {
          const menuParents = query(document, '[role="menu"],[role="listbox"],[data-state="open"][data-side]');
          const candidates = menuParents.flatMap(m =>
            query(m, controls + ',a,[role="option"],[data-slot="dropdown-menu-item"],[tabindex="0"]'));
          const unique = new Set(candidates.length ? candidates : query(document, controls + ',a'));
          const settings = [...unique].filter(e => hasName(e, /^(?:설정|settings)$/i));
          const pressed = pressUnique(settings, 'settings');
          if (pressed) return pressed;
        }
        if (!clickedMenu && !clickedSettings) {
          const menu = query(document, 'button,[role="button"]').filter(e => {
            const rect = e.getBoundingClientRect();
            return rect.left < Math.min(180, innerWidth / 3) && rect.bottom > innerHeight * 0.65 &&
              hasName(e, /^(?:메뉴(?:\s*열기)?|더\s*보기|열기\s*메뉴|설정\s*메뉴|menu|open menu|main menu|more|more options|settings menu|account menu|profile menu)$/i);
          });
          let pressed = pressUnique(menu, 'menu');
          if (pressed) return pressed;
          if (menu.length === 0) {
            // Muse's icon-only sidebar menu is the last control at bottom-left.
            const corner = query(document, 'button,[role="button"]').filter(e => {
              const r = e.getBoundingClientRect();
              return r.left >= 0 && r.right <= Math.min(100, innerWidth / 5) &&
                r.top >= innerHeight - 85 && r.bottom <= innerHeight &&
                r.width >= 20 && r.height >= 20 && r.height <= 75 &&
                !norm(e.innerText) && !e.closest('form, [role="dialog"]') && !!e.querySelector('svg');
            });
            pressed = pressUnique(corner, 'menu');
            if (pressed) return pressed;
          }
          return {reason: 'Could not identify one menu button.'};
        }
        return {reason: clickedSettings ? 'Settings button was pressed but no Usage panel appeared.'
                                        : 'Menu button was pressed but no unique Settings item appeared.'};
    """#
}

let app = NSApplication.shared
let delegate = Probe()
app.delegate = delegate
app.setActivationPolicy(.regular)
withExtendedLifetime(delegate) { app.run() }
