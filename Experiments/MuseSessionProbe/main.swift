import AppKit
import WebKit

final class Probe: NSObject, NSApplicationDelegate, WKUIDelegate {
    let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1040, height: 740),
                          styleMask: [.titled, .closable, .miniaturizable, .resizable],
                          backing: .buffered, defer: false)
    let status = NSTextField(labelWithString: "Sign in on Muse if needed, then open Settings → General.")
    var backgroundCheckRunning = false
    var detachedProbe: WKWebView?
    var detachedRun: UUID?
    let menuBar = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
    let menuNote = NSMenuItem(title: "Not checked", action: nil, keyEquivalent: "")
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
        let detached = NSButton(title: "Test Background Usage", target: self, action: #selector(testBackgroundUsage))
        status.lineBreakMode = .byTruncatingTail
        status.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        let bar = NSStackView(views: [open, read, detached, status])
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
        window.title = "Opero · Muse Session Test 6"
        window.isReleasedWhenClosed = false
        window.contentView = panel
        window.center()
        let menu = NSMenu()
        menuBar.button?.title = "Muse —"
        menu.addItem(menuNote)
        menu.addItem(.separator())
        let refresh = NSMenuItem(title: "Check Usage", action: #selector(testBackgroundUsage), keyEquivalent: "")
        refresh.target = self
        menu.addItem(refresh)
        let login = NSMenuItem(title: "Open Muse Login…", action: #selector(showLogin), keyEquivalent: "")
        login.target = self
        menu.addItem(login)
        menu.addItem(.separator())
        menu.addItem(withTitle: "Quit Muse Test", action: #selector(NSApplication.terminate(_:)), keyEquivalent: "q")
        menuBar.menu = menu
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    @objc func showLogin() {
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        if web.url == nil { openMuse() }
    }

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

    @objc func testBackgroundUsage() {
        guard !backgroundCheckRunning, detachedRun == nil else { return }
        let config = WKWebViewConfiguration()
        config.websiteDataStore = WKWebsiteDataStore.default()
        config.preferences.inactiveSchedulingPolicy = .none
        let probe = WKWebView(frame: NSRect(x: 0, y: 0, width: 1040, height: 700), configuration: config)
        let run = UUID()
        detachedProbe = probe
        detachedRun = run
        menuBar.button?.title = "Muse …"
        menuNote.title = "Checking usage without opening a window…"
        status.stringValue = "Checking in a separate web view with no window…"
        status.toolTip = nil
        probe.load(URLRequest(url: home, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 14))

        DispatchQueue.main.asyncAfter(deadline: .now() + 20) { [weak self] in
            self?.completeBackground(run, message: "Background check timed out. No new value.")
        }

        Task { @MainActor [weak self, weak probe] in
            guard let self, let probe else { return }
            var triedShortcut = false
            var everReady = false
            var everGeneral = false
            var signedOut = false
            let deadline = Date().addingTimeInterval(16)
            repeat {
                guard self.detachedRun == run else { return }
                if let url = probe.url, url.scheme == "https", url.host == "muse.ai", !probe.isLoading {
                    do {
                        let state = try await probe.callAsyncJavaScript(Self.backgroundState, arguments: [:],
                                                                      in: nil, contentWorld: .defaultClient) as? [String: Any]
                        guard self.detachedRun == run else { return }
                        signedOut = state?["signin"] as? Bool == true
                        if signedOut { break }
                        everReady = everReady || state?["ready"] as? Bool == true
                        let values = try await probe.callAsyncJavaScript(Self.usageBody,
                            arguments: ["openedWithShortcut": triedShortcut, "clickedGeneral": false],
                            in: nil, contentWorld: .defaultClient) as? [String: Any]
                        guard self.detachedRun == run else { return }
                        if let remaining = (values?["remaining"] as? NSNumber)?.intValue,
                           let reset = values?["reset"] as? String,
                           let topup = values?["topup"] as? String {
                            self.completeBackground(run, message: "Weekly \(remaining)% left · \(reset) · \(topup)", remaining: remaining)
                            return
                        }
                        let step = values?["step"] as? String
                        if step == "general" { everGeneral = true }
                        if !triedShortcut, everReady, step == "shortcut" {
                            triedShortcut = true
                            _ = try await probe.callAsyncJavaScript(Self.backgroundShortcut, arguments: [:],
                                                                   in: nil, contentWorld: .page)
                        }
                    } catch {
                        // A loading or suspended web process can reject script evaluation.
                    }
                } else if let url = probe.url, url.scheme == "https", let host = url.host, host != "muse.ai" {
                    signedOut = true
                    break
                }
                try? await Task.sleep(for: .milliseconds(500))
            } while Date() < deadline
            let reason: String
            if signedOut { reason = "Muse sign-in required. Test stopped; no login attempted." }
            else if everGeneral { reason = "Background Settings opened, but General did not show a Usage card." }
            else if triedShortcut { reason = "Background page loaded, but Command-comma did not open Usage." }
            else if !everReady { reason = "Background Muse page did not reach the signed-in chat." }
            else { reason = "Background Usage was unavailable. No new value." }
            self.completeBackground(run, message: reason)
        }
    }

    func completeBackground(_ run: UUID, message: String, remaining: Int? = nil) {
        guard detachedRun == run else { return }
        detachedRun = nil
        detachedProbe?.stopLoading()
        detachedProbe = nil
        menuBar.button?.title = remaining.map { "Muse \($0)%" } ?? "Muse —"
        menuNote.title = message
        status.stringValue = message
        status.toolTip = message
    }

    static let backgroundState = #"""
        if (location.origin !== 'https://muse.ai') return {signin: true};
        const shown = el => !!el.getClientRects().length && getComputedStyle(el).visibility !== 'hidden';
        const signin = /^(?:\/login|\/signin|\/auth)(?:\/|$)/i.test(location.pathname) ||
                         [...document.querySelectorAll('input[type="password"]')].some(shown);
        const ready = [...document.querySelectorAll('[contenteditable="true"],textarea,[role="textbox"]')].some(shown);
        return {signin, ready};
    """#

    static let backgroundShortcut = #"""
        if (location.origin !== 'https://muse.ai') return false;
        const target = document.body;
        if (!target || document.querySelector('input[type="password"]')) return false;
        const options = { key: ',', code: 'Comma', metaKey: true, bubbles: true, cancelable: true, composed: true };
        target.dispatchEvent(new KeyboardEvent('keydown', options));
        target.dispatchEvent(new KeyboardEvent('keyup', options));
        return true;
    """#

    func startCheck() {
        guard !backgroundCheckRunning, detachedRun == nil else { return }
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
            var openedWithShortcut = false
            var clickedGeneral = false
            var reason = "No Usage card appeared."
            repeat {
                guard web.url?.scheme == "https", web.url?.host == "muse.ai" else {
                    reason = "Sign-in or navigation required."
                    break
                }
                do {
                    let values = try await web.callAsyncJavaScript(
                        Self.usageBody, arguments: ["openedWithShortcut": openedWithShortcut,
                                                    "clickedGeneral": clickedGeneral],
                        in: nil, contentWorld: .defaultClient
                    ) as? [String: Any]
                    if let remaining = (values?["remaining"] as? NSNumber)?.intValue,
                       let reset = values?["reset"] as? String,
                       let topup = values?["topup"] as? String {
                        status.stringValue = "Usage found · Weekly \(remaining)% left · \(reset) · \(topup)"
                        status.toolTip = status.stringValue
                        return
                    }
                    if values?["step"] as? String == "shortcut" {
                        guard sendSettingsShortcut() else {
                            reason = "Keep the Muse window active so it can receive Command-comma."
                            break
                        }
                        openedWithShortcut = true
                    } else if values?["step"] as? String == "general",
                       let x = (values?["x"] as? NSNumber)?.doubleValue,
                       let y = (values?["y"] as? NSNumber)?.doubleValue {
                        guard clickInWebView(x: x, y: y) else {
                            reason = "Keep the test window active during the check."
                            break
                        }
                        clickedGeneral = true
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
    func sendSettingsShortcut() -> Bool {
        guard window.isKeyWindow, window.isVisible, NSApp.isActive,
              window.makeFirstResponder(web) else { return false }
        let now = ProcessInfo.processInfo.systemUptime
        guard let down = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command,
                                         timestamp: now, windowNumber: window.windowNumber, context: nil,
                                         characters: ",", charactersIgnoringModifiers: ",", isARepeat: false, keyCode: 43),
              let up = NSEvent.keyEvent(with: .keyUp, location: .zero, modifierFlags: .command,
                                       timestamp: now + 0.01, windowNumber: window.windowNumber, context: nil,
                                       characters: ",", charactersIgnoringModifiers: ",", isARepeat: false, keyCode: 43)
        else { return false }
        window.sendEvent(down)
        window.sendEvent(up)
        return true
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
        if (!openedWithShortcut) return {step: 'shortcut', reason: 'Opening Settings with Command-comma.'};
        return {reason: 'Command-comma was sent but the Settings panel did not appear.'};
    """#
}

let app = NSApplication.shared
let delegate = Probe()
app.delegate = delegate
app.setActivationPolicy(.accessory)
withExtendedLifetime(delegate) { app.run() }
