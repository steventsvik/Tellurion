#if os(macOS)
import AppKit
import UniformTypeIdentifiers
import WebKit

/// The web view hosting the VS Code–style editor (macos/EditorWeb, built on Monaco).
///
/// One instance is shared by the whole app and moved into whichever window shows the
/// editor panel. It runs in WebKit's own process and is only created the first time the
/// panel opens, so the terminal pays nothing for it otherwise.
final class EditorWebView: WKWebView {
    static let scheme = "ghostty-editor"

    private let files = EditorFileBridge()
    private let navigationGuard = EditorNavigationGuard()
    private(set) var isReady = false
    /// Called (on a background queue) after the editor saves a file.
    var onFileSaved: ((String, String) -> Void)?
    /// Called when the page's close button is clicked.
    var onClose: (() -> Void)?
    /// Called with a checkpoint's id when "Restore to before this" is clicked in the timeline.
    var onRestore: ((String) -> Void)?
    private var pending: [String] = []

    init() {
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(EditorAssetHandler(), forURLScheme: Self.scheme)
        // The editor's page has a bridge to your files: it must only ever show its own pages.
        super.init(frame: .zero, configuration: configuration)
        configuration.userContentController.addScriptMessageHandler(files, contentWorld: .page, name: "fs")
        files.onReady = { [weak self] in self?.didBecomeReady() }
        files.onWrite = { [weak self] path, content in self?.onFileSaved?(path, content) }
        files.onBrowser = { [weak self] body in self?.povBrowser(body) }
        files.onClose = { [weak self] in self?.onClose?() }
        files.onRestore = { [weak self] id in self?.onRestore?(id) }
        uiDelegate = self
        navigationDelegate = navigationGuard
        setValue(false, forKey: "drawsBackground")
        load(URLRequest(url: URL(string: "\(Self.scheme)://app/index.html")!))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) {
        fatalError("init(coder:) is not supported")
    }

    /// Stops the page and lets WebKit release it (and its web content process).
    func close() {
        stopLoading()
        configuration.userContentController.removeAllScriptMessageHandlers()
        pending.removeAll()
        onFileSaved = nil
        onClose = nil
        onRestore = nil
    }

    // MARK: Commands from the app

    /// The folder shown in the Explorer.
    var currentFolder: String? { files.root }

    func openFolder(_ path: String) {
        let root = (path as NSString).standardizingPath
        guard root != files.root else { return }
        files.root = root
        files.allowedRoots.insert(root)
        // The sidebar usually knows the branch already. Reading it from the repository is
        // file work, so when it doesn't, the folder opens now and the branch follows.
        let known = VerticalTabsGit.shared.info(for: path)?.branch ?? VerticalTabsGit.shared.info(for: root)?.branch
        run("app.openFolder(\(Self.js(root)), \(Self.js((root as NSString).lastPathComponent)), \(Self.js(known ?? "")))")
        guard known == nil else { return }
        DispatchQueue.global(qos: .utility).async { [weak self] in
            guard let branch = Self.branch(of: root) else { return }
            DispatchQueue.main.async {
                guard let self, self.files.root == root else { return }
                self.run("app.setBranch(\(Self.js(branch)))")
            }
        }
    }

    func openFile(_ path: String, line: Int? = nil) {
        if files.root == nil { openFolder((path as NSString).deletingLastPathComponent) }
        run("app.openFile(\(Self.js(path)), \(line.map(String.init) ?? "undefined"))")
    }

    /// Whether the panel is on screen. While it isn't, the page only records what the agent
    /// does; when it appears, it reveals the agent's latest work.
    func setPanelVisible(_ visible: Bool) {
        run("app.setVisible(\(visible))")
    }

    func focusEditor() {
        window?.makeFirstResponder(self)
        run("app.focus()")
    }

    private func run(_ script: String) {
        if isReady { evaluateJavaScript(script) } else { pending.append(script) }
    }

    private func didBecomeReady() {
        isReady = true
        pending.forEach { evaluateJavaScript($0) }
        pending.removeAll()
    }

    // MARK: Keyboard

    /// Command-key shortcuts normally go to the app's menus first (⌘W would close the
    /// terminal tab). While the editor has focus, send them to the page instead so VS Code
    /// shortcuts work. App-level shortcuts and the clipboard (handled through the Edit
    /// menu, which WebKit supports) still go to the app.
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        guard let responder = window?.firstResponder as? NSView, responder === self || responder.isDescendant(of: self),
              event.modifierFlags.contains(.command) else {
            return super.performKeyEquivalent(with: event)
        }
        let key = event.charactersIgnoringModifiers?.lowercased() ?? ""
        let flags = event.modifierFlags.intersection([.command, .shift, .control, .option])
        let appLevel: Set<String> = ["q", "h", "t", "n", ",", "`", "c", "v", "x", "a", "m"]
        if flags.contains(.control) || appLevel.contains(key) {
            return super.performKeyEquivalent(with: event)
        }
        keyDown(with: event)
        return true
    }

    /// Streams the agent timeline to the page. Files the agent touches become readable
    /// so follow mode can open them even outside the Explorer's folder.
    func sendAgentItems(_ items: [AgentFeed.Item], reset: Bool) {
        for item in items {
            if let path = item["path"] as? String, path.hasPrefix("/") {
                files.allowedFiles.insert((path as NSString).standardizingPath)
            }
        }
        guard let data = try? JSONSerialization.data(withJSONObject: items),
              let json = String(data: data, encoding: .utf8) else { return }
        run("app.agentItems(\(json), \(reset))")
    }

    /// A file the agent changed on disk, with exactly which lines (see `AgentChangeWatcher`).
    /// `live` is false when no agent is working, so the page updates without animating.
    func sendAgentChange(_ change: AgentChangeWatcher.Change, live: Bool) {
        files.allowedFiles.insert((change.path as NSString).standardizingPath)
        var json = change.json
        json["live"] = live
        guard let data = try? JSONSerialization.data(withJSONObject: json),
              let text = String(data: data, encoding: .utf8) else { return }
        run("app.agentChange(\(text))")
    }

    /// Everything the agent has changed so far this turn, for an editor opened mid-prompt.
    func sendAgentCatchUp(_ changes: [AgentChangeWatcher.Change]) {
        changes.forEach { files.allowedFiles.insert(($0.path as NSString).standardizingPath) }
        guard let data = try? JSONSerialization.data(withJSONObject: changes.prefix(60).map(\.json)),
              let text = String(data: data, encoding: .utf8) else { return }
        run("app.agentCatchUp(\(text))")
    }

    /// The turns that can be restored, for the timeline's prompts: [{id, time (ms), title}].
    func sendCheckpoints(_ checkpoints: [[String: Any]]) {
        guard let data = try? JSONSerialization.data(withJSONObject: checkpoints),
              let json = String(data: data, encoding: .utf8) else { return }
        run("app.setCheckpoints(\(json))")
    }

    func sendAgentStatus(_ status: [String: Any]?) {
        guard let status else { run("app.agentStatus(null)"); return }
        guard let data = try? JSONSerialization.data(withJSONObject: status),
              let json = String(data: data, encoding: .utf8) else { return }
        run("app.agentStatus(\(json))")
    }

    // MARK: AI POV browser

    /// A real browser laid over AI POV's browser pane, showing the page the agent visits.
    /// (Web pages mostly refuse to load inside another page, so this is a native view.)
    private var browser: WKWebView?
    private var browserURL: String?
    private let browserGuard = BrowserGuard()

    /// Whether the browser pane loads an address an agent visited: web pages only, and never
    /// one on this Mac or its own network, where a request from here could reach what the
    /// agent's own fetch can't.
    static func mayShow(_ url: URL) -> Bool {
        (url.scheme == "https" || url.scheme == "http") && url.host?.isEmpty == false && !VisualFixSession.isLocal(url)
    }

    static func maySave(_ path: String, roots: Set<String>, files: Set<String>) -> Bool {
        // A file that isn't there yet has no links of its own to follow: its folder's are.
        let url = URL(fileURLWithPath: path)
        let real = FileManager.default.fileExists(atPath: path) ? url.resolvingSymlinksInPath().path
            : url.deletingLastPathComponent().resolvingSymlinksInPath().appendingPathComponent(url.lastPathComponent).path
        guard !real.lowercased().components(separatedBy: "/").contains(".git") else { return false }
        if files.contains(path) { return true }
        let lower = real.lowercased()
        return roots.contains { root in
            let base = URL(fileURLWithPath: root).resolvingSymlinksInPath().path.lowercased()
            return lower == base || lower.hasPrefix(base == "/" ? "/" : base + "/")
        }
    }

    private func povBrowser(_ body: [String: Any]) {
        if body["hide"] as? Bool == true {
            // Out of sight, the page stops too.
            browser?.isHidden = true
            browser?.stopLoading()
            return
        }
        guard let x = body["x"] as? Double, let y = body["y"] as? Double,
              let w = body["w"] as? Double, let h = body["h"] as? Double, w > 20, h > 20 else { return }
        let view: WKWebView
        if let browser {
            view = browser
        } else {
            let configuration = WKWebViewConfiguration()
            configuration.websiteDataStore = .nonPersistent()
            view = WKWebView(frame: .zero, configuration: configuration)
            view.navigationDelegate = browserGuard
            view.uiDelegate = browserGuard
            view.setValue(false, forKey: "drawsBackground")
            addSubview(view)
            browser = view
        }
        // Page coordinates are top-down; convert when this view isn't flipped.
        let top = isFlipped ? y : bounds.height - y - h
        view.frame = NSRect(x: x, y: top, width: w, height: h)
        view.isHidden = false
        if let url = body["url"] as? String, url != browserURL, let target = URL(string: url),
           Self.mayShow(target) {
            browserURL = url
            view.load(URLRequest(url: target))
        }
    }

    /// Applies the terminal's colors and font (see `EditorTheme`).
    func setTheme(_ json: String) {
        run("app.setTheme(\(json))")
    }

    // MARK: Helpers

    /// Reads the repository's files: off the main thread.
    static func branch(of root: String) -> String? {
        OffMain.require("reading a folder's branch")
        guard let repo = VerticalTabsGit.repoRoot(containing: root),
              let head = try? String(contentsOfFile: repo.gitDir + "/HEAD", encoding: .utf8) else { return nil }
        let trimmed = head.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.hasPrefix("ref: refs/heads/") ? String(trimmed.dropFirst(16)) : String(trimmed.prefix(7))
    }

    static func js(_ string: String) -> String {
        let data = try? JSONSerialization.data(withJSONObject: [string])
        let array = data.flatMap { String(data: $0, encoding: .utf8) } ?? "[\"\"]"
        return String(array.dropFirst().dropLast())
    }
}

// MARK: - Alerts and confirms from the page

extension EditorWebView {
    /// The file's time now, when it is there and isn't the one the editor last saw. Nil: save.
    static func changed(_ path: String, since seen: Double?) -> Double? {
        guard let seen, let now = mtime(path), abs(now - seen) > 0.000_001 else { return nil }
        return now
    }

    static func mtime(_ path: String) -> Double? {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path),
              let date = attributes[.modificationDate] as? Date else { return nil }
        return date.timeIntervalSince1970
    }
}

extension EditorWebView: WKUIDelegate {
    func webView(_ webView: WKWebView, runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping () -> Void) {
        let alert = NSAlert()
        alert.messageText = message
        alert.runModal()
        completionHandler()
    }

    func webView(_ webView: WKWebView, runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo, completionHandler: @escaping (Bool) -> Void) {
        let alert = NSAlert()
        let parts = message.components(separatedBy: "\n\n")
        alert.messageText = parts.first ?? message
        if parts.count > 1 { alert.informativeText = "Your changes will be lost if you don't save them." }
        alert.addButton(withTitle: "Save")
        alert.addButton(withTitle: "Don't Save")
        completionHandler(alert.runModal() == .alertFirstButtonReturn)
    }
}

// MARK: - Serving the bundled page

/// Keeps the editor on its own pages. Its page can read and write your project's files, so
/// it never navigates anywhere else; web links open in your browser instead.
private final class EditorNavigationGuard: NSObject, WKNavigationDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = action.request.url else { decisionHandler(.cancel); return }
        if url.scheme == EditorWebView.scheme || url.absoluteString == "about:blank" {
            decisionHandler(.allow)
            return
        }
        if action.navigationType == .linkActivated, url.scheme == "https" || url.scheme == "http" {
            NSWorkspace.shared.open(url)
        }
        decisionHandler(.cancel)
    }
}

/// Keeps AI POV's browser to showing pages: only web addresses,
/// no downloads, no camera or microphone, and a new window opens in the same view.
private final class BrowserGuard: NSObject, WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        let scheme = action.request.url?.scheme?.lowercased() ?? ""
        // Every page it goes to is checked, not only the first: a page an agent visited can
        // send the browser on to an address on this Mac or its network.
        if let url = action.request.url, scheme == "http" || scheme == "https", !EditorWebView.mayShow(url) {
            decisionHandler(.cancel)
            return
        }
        if ["http", "https", "about", "data", "blob"].contains(scheme) || action.request.url == nil {
            decisionHandler(action.shouldPerformDownload ? .cancel : .allow)
            return
        }
        decisionHandler(.cancel)
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        // What the page can't show would be a download: refused.
        decisionHandler(response.canShowMIMEType ? .allow : .cancel)
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url { webView.load(URLRequest(url: url)) }
        return nil
    }

    @available(macOS 12.0, *)
    func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                 initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                 decisionHandler: @escaping (WKPermissionDecision) -> Void) {
        decisionHandler(.deny)
    }
}

/// Serves macos/EditorWeb from the app bundle under ghostty-editor://app/. A custom
/// scheme (rather than file://) lets Monaco start its web workers.
private final class EditorAssetHandler: NSObject, WKURLSchemeHandler {
    private let base = Bundle.main.resourceURL!.appendingPathComponent("EditorWeb")

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        let relative = url.path.hasPrefix("/") ? String(url.path.dropFirst()) : url.path
        let file = base.appendingPathComponent(relative).standardizedFileURL
        let root = base.standardizedFileURL.path
        guard file.path == root || file.path.hasPrefix(root + "/"),
              let data = try? Data(contentsOf: file) else {
            task.didFailWithError(URLError(.fileDoesNotExist))
            return
        }
        let mime = UTType(filenameExtension: file.pathExtension)?.preferredMIMEType ?? "application/octet-stream"
        let response = HTTPURLResponse(
            url: url, statusCode: 200, httpVersion: "HTTP/1.1",
            headerFields: ["Content-Type": mime, "Content-Length": String(data.count)])!
        task.didReceive(response)
        task.didReceive(data)
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) {}
}

// MARK: - File access for the page

/// Answers the page's `fs` requests. Access is limited to the open workspace folder.
private final class EditorFileBridge: NSObject, WKScriptMessageHandlerWithReply {
    var root: String?
    /// Every folder shown this session. Open tabs from earlier folders stay editable.
    var allowedRoots: Set<String> = []
    /// Files an agent touched, which follow mode may open.
    var allowedFiles: Set<String> = []
    var onReady: (() -> Void)?
    var onWrite: ((String, String) -> Void)?
    var onBrowser: (([String: Any]) -> Void)?
    var onClose: (() -> Void)?
    var onRestore: ((String) -> Void)?

    private let maxFileSize = 8 * 1024 * 1024
    private let hidden: Set<String> = [".git", ".DS_Store", "node_modules", ".zig-cache", "zig-out", ".build", "build", "DerivedData"]

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage,
                               replyHandler: @escaping (Any?, String?) -> Void) {
        // Only the editor's own page, in its own window: never a frame from anywhere else.
        guard message.frameInfo.isMainFrame, message.webView?.url?.scheme == EditorWebView.scheme,
              let body = message.body as? [String: Any], let op = body["op"] as? String else {
            replyHandler(nil, "bad request")
            return
        }
        if op == "log" {
            let line = "[editor] \(body["message"] ?? "")"
            NSLog("%@", line)
            TestHooks.note(line)
            replyHandler(true, nil)
            return
        }
        if op == "ready" {
            onReady?()
            replyHandler(true, nil)
            return
        }
        if op == "close" {
            onClose?()
            replyHandler(true, nil)
            return
        }
        if op == "browser" {
            onBrowser?(body)
            replyHandler(true, nil)
            return
        }
        if op == "restore" {
            // The app asks before changing any file.
            if let id = body["id"] as? String { onRestore?(id) }
            replyHandler(true, nil)
            return
        }
        // File work happens off the main thread.
        DispatchQueue.global(qos: .userInitiated).async { [self] in
            let result = handle(op, body)
            DispatchQueue.main.async { replyHandler(result, nil) }
        }
    }

    private func handle(_ op: String, _ body: [String: Any]) -> Any {
        switch op {
        case "list":
            guard let path = allowed(body["path"]) else { return [] as [Any] }
            return list(path)
        case "read":
            guard let path = allowed(body["path"]) else { return ["error": "Outside the open folder"] }
            return read(path)
        case "write":
            guard let path = allowed(body["path"]), let content = body["content"] as? String else {
                return ["error": "Outside the open folder"]
            }
            guard mayWrite(path) else {
                return ["error": "\((path as NSString).lastPathComponent) isn't saved from here: it's part of git's own folder, or a link to somewhere outside the open folder."]
            }
            // The editor says what the file's time was when it last read it, unless the user has
            // agreed to save over what changed since.
            if let changed = EditorWebView.changed(path, since: body["expect"] as? Double) {
                return ["conflict": true, "mtime": changed]
            }
            return write(path, content)
        case "stat":
            let paths = (body["paths"] as? [Any] ?? []).compactMap(allowed)
            var result: [String: Double] = [:]
            for path in paths { result[path] = mtime(path) }
            return result
        case "files":
            return allFiles()
        case "backend":
            guard let root, let action = body["action"] as? String else { return ["error": "No folder open"] }
            return BackendProbe.run(action, root: root, body: body)
        default:
            return ["error": "unknown op \(op)"]
        }
    }

    private func allowed(_ value: Any?) -> String? {
        guard let raw = value as? String else { return nil }
        let path = (raw as NSString).standardizingPath
        if allowedFiles.contains(path) { return path }
        // Case-insensitive: the shell's folder and the disk's can differ in case (projects vs Projects).
        let roots = allowedRoots.union(root.map { [$0] } ?? []).map { $0.lowercased() }
        let lower = path.lowercased()
        return roots.contains { lower == $0 || lower.hasPrefix($0 == "/" ? "/" : $0 + "/") } ? path : nil
    }

    /// Whether the page may save `path` (one `allowed` let through). Not into a repository's
    /// own `.git` folder, where a file can be a program git runs; and not through a link that
    /// leads out of the open folders, which a project can carry to make a save land on, say,
    /// your shell's startup file. A file an agent itself touched is saved wherever it is.
    private func mayWrite(_ path: String) -> Bool {
        EditorWebView.maySave(path, roots: allowedRoots.union(root.map { [$0] } ?? []), files: allowedFiles)
    }

    private func list(_ path: String) -> [[String: Any]] {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: path) else { return [] }
        var entries: [[String: Any]] = []
        for name in names where !hidden.contains(name) {
            let full = path + "/" + name
            var isDir: ObjCBool = false
            fm.fileExists(atPath: full, isDirectory: &isDir)
            entries.append(["name": name, "path": full, "isDir": isDir.boolValue])
        }
        return entries.sorted {
            let (a, b) = ($0["isDir"] as? Bool ?? false, $1["isDir"] as? Bool ?? false)
            if a != b { return a }
            return ($0["name"] as? String ?? "").localizedStandardCompare($1["name"] as? String ?? "") == .orderedAscending
        }
    }

    private func read(_ path: String) -> [String: Any] {
        guard let attributes = try? FileManager.default.attributesOfItem(atPath: path) else {
            return ["error": "Can't read \(path)"]
        }
        if (attributes[.size] as? Int ?? 0) > maxFileSize {
            return ["error": "\((path as NSString).lastPathComponent) is too large to open in the editor."]
        }
        guard let data = FileManager.default.contents(atPath: path) else { return ["error": "Can't read \(path)"] }
        guard !data.prefix(8000).contains(0), let text = String(data: data, encoding: .utf8) else {
            return ["error": "\((path as NSString).lastPathComponent) is a binary file."]
        }
        return ["content": text, "mtime": mtime(path) ?? 0]
    }

    private func write(_ path: String, _ content: String) -> [String: Any] {
        do {
            onWrite?(path, content)
            try content.write(toFile: path, atomically: true, encoding: .utf8)
            return ["mtime": mtime(path) ?? 0]
        } catch {
            return ["error": error.localizedDescription]
        }
    }

    private func mtime(_ path: String) -> Double? { EditorWebView.mtime(path) }

    /// Relative paths for quick open. Uses git (respects .gitignore) when possible.
    private func allFiles() -> [String] {
        guard let root else { return [] }
        if VerticalTabsGit.repoRoot(containing: root) != nil {
            // 50,000 paths at most are used; eight megabytes holds far more than that.
            let listing = AgentTools.git(["ls-files", "--cached", "--others", "--exclude-standard"], in: root,
                                         maxOutput: 8 * 1024 * 1024)
            if listing.ok { return listing.output.split(separator: "\n").prefix(50_000).map(String.init) }
        }
        // Not a repository: walk the folder, but cheaply. Hidden folders and bundles are
        // skipped, a home folder (or anything above it) is only read two levels deep, and
        // the walk stops at 20,000 files or 1.5 seconds. Answers are reused for a while, so
        // several editor pages asking at once (one per tab) walk it once.
        return Self.walkCache.value(for: root, ttl: 30) { Self.walk(root) }
    }

    private static let walkCache = WalkCache()

    private static func walk(_ root: String) -> [String] {
        let home = NSHomeDirectory()
        let shallow = root == home || home.hasPrefix(root + "/") || root == "/"
        let skip: Set<String> = ["node_modules", "Library", "Applications", "Pictures", "Movies", "Music", "build",
                                 "DerivedData", "zig-out", ".build", "dist", "Pods", "venv", ".venv", "__pycache__"]
        let base = URL(fileURLWithPath: root)
        guard let enumerator = FileManager.default.enumerator(
            at: base, includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]) else { return [] }
        let deadline = Date().addingTimeInterval(1.5)
        var results: [String] = []
        let prefix = base.standardizedFileURL.path.count + 1
        while let url = enumerator.nextObject() as? URL, results.count < 20_000 {
            if results.count % 500 == 0 && Date() > deadline { break }
            let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey])
            if values?.isDirectory == true {
                if skip.contains(url.lastPathComponent) || (shallow && enumerator.level >= 2) { enumerator.skipDescendants() }
                continue
            }
            if values?.isRegularFile == true {
                let path = url.standardizedFileURL.path
                if path.count > prefix { results.append(String(path.dropFirst(prefix))) }
            }
        }
        return results
    }
}

/// Recent folder listings, shared by every editor page; concurrent requests for the same
/// folder wait for one walk.
private final class WalkCache {
    private var entries: [String: (Date, [String])] = [:]
    private var running: Set<String> = []
    private let condition = NSCondition()

    func value(for key: String, ttl: TimeInterval, _ compute: () -> [String]) -> [String] {
        condition.lock()
        while running.contains(key) { condition.wait() }
        if let (time, value) = entries[key], Date().timeIntervalSince(time) < ttl {
            condition.unlock()
            return value
        }
        running.insert(key)
        condition.unlock()
        let value = compute()
        condition.lock()
        entries[key] = (Date(), value)
        running.remove(key)
        condition.broadcast()
        condition.unlock()
        return value
    }
}
#endif
