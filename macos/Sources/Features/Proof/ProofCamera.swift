#if os(macOS)
import AppKit
import WebKit

/// Takes a picture of a page on this Mac without showing it: loads it in a web view of its own,
/// waits for it to settle, and lets go of everything. One at a time, and only this Mac's own
/// addresses, followed or typed.
@MainActor
final class ProofCamera: NSObject, WKNavigationDelegate, WKUIDelegate {
    static let size = CGSize(width: 1280, height: 800)
    /// How long a page may take to load, and to draw what it draws after loading.
    private let limit: UInt64
    private static let settle: UInt64 = 900_000_000

    private static var last: Task<Data?, Never>?

    /// A JPEG of the page at `url`; nil when it isn't on this Mac, didn't load or took too long.
    static func picture(of url: URL, limit: UInt64 = 15_000_000_000) async -> Data? {
        guard isAllowed(url) else { return nil }
        let before = last
        let task = Task { () -> Data? in
            _ = await before?.value
            return await ProofCamera(limit: limit).take(url)
        }
        last = task
        return await task.value
    }

    nonisolated static func isAllowed(_ url: URL) -> Bool {
        (url.scheme == "http" || url.scheme == "https") && SmallJobClient.isLoopback(url.host)
    }

    private let web: WKWebView
    private var loaded: CheckedContinuation<Bool, Never>?
    private var drawn: CheckedContinuation<NSImage?, Never>?
    private var isOver = false

    private init(limit: UInt64) {
        self.limit = limit
        let configuration = WKWebViewConfiguration()
        // Nothing it stores outlives the picture, and nothing plays.
        configuration.websiteDataStore = .nonPersistent()
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        web = WKWebView(frame: CGRect(origin: .zero, size: Self.size), configuration: configuration)
        super.init()
        web.navigationDelegate = self
        web.uiDelegate = self
    }

    private func take(_ url: URL) async -> Data? {
        // Over the picture as well as the loading: a page whose script never stops can load and
        // then never draw, and every later picture waits for this one.
        let timeout = Task { [weak self, limit] in
            try? await Task.sleep(nanoseconds: limit)
            if !Task.isCancelled { self?.giveUp() }
        }
        defer {
            timeout.cancel()
            web.navigationDelegate = nil
            web.uiDelegate = nil
            web.stopLoading()
        }
        let ok = await withCheckedContinuation { continuation in
            loaded = continuation
            web.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
        }
        guard ok, !isOver else { return nil }
        try? await Task.sleep(nanoseconds: Self.settle)
        let configuration = WKSnapshotConfiguration()
        configuration.snapshotWidth = 960
        guard !isOver else { return nil }
        let image = await withCheckedContinuation { continuation in
            drawn = continuation
            web.takeSnapshot(with: configuration) { [weak self] image, _ in self?.finish(drawing: image) }
        }
        guard let image = image?.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        return await Task.detached(priority: .utility) {
            NSBitmapImageRep(cgImage: image).representation(using: .jpeg, properties: [.compressionFactor: 0.8])
        }.value
    }

    private func giveUp() {
        isOver = true
        finish(false)
        finish(drawing: nil)
    }

    private func finish(drawing image: NSImage?) {
        drawn?.resume(returning: image)
        drawn = nil
    }

    private func finish(_ ok: Bool) {
        loaded?.resume(returning: ok)
        loaded = nil
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        // A frame inside the page (a video, a map) may be from anywhere; the page itself may not.
        guard let url = action.request.url else { return .cancel }
        guard action.targetFrame?.isMainFrame ?? true else {
            return ["http", "https", "about", "data", "blob"].contains(url.scheme?.lowercased() ?? "") ? .allow : .cancel
        }
        if Self.isAllowed(url) || url.absoluteString == "about:blank" { return .allow }
        finish(false)
        return .cancel
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse) async -> WKNavigationResponsePolicy {
        if response.isForMainFrame, let http = response.response as? HTTPURLResponse, http.statusCode >= 400 {
            finish(false)
            return .cancel
        }
        return response.canShowMIMEType ? .allow : .cancel
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) { finish(true) }
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { finish(false) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { finish(false) }
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { giveUp() }

    // MARK: WKUIDelegate

    /// Nobody sees the page, so nobody can be asked.
    func webView(_ webView: WKWebView, decideMediaCapturePermissionsFor origin: WKSecurityOrigin, initiatedBy frame: WKFrameInfo,
                 type: WKMediaCaptureType) async -> WKPermissionDecision { .deny }

    // MARK: Comparing

    /// How much of two pictures differs, from 0 to 1; nil when either can't be read.
    nonisolated static func difference(_ one: Data, _ other: Data) -> Double? {
        guard let a = pixels(one), let b = pixels(other) else { return nil }
        var changed = 0
        for pixel in stride(from: 0, to: a.count, by: 4)
        where (0..<3).contains(where: { abs(Int(a[pixel + $0]) - Int(b[pixel + $0])) > 20 }) { changed += 1 }
        return Double(changed) / Double(a.count / 4)
    }

    /// The picture drawn small: enough to tell two pages apart, too little to see a blinking cursor.
    private nonisolated static func pixels(_ data: Data) -> [UInt8]? {
        let width = 320, height = 200
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        else { return nil }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        let drawn = bytes.withUnsafeMutableBytes { buffer -> Bool in
            guard let context = CGContext(data: buffer.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)
            else { return false }
            context.interpolationQuality = .medium
            context.draw(image, in: CGRect(x: 0, y: 0, width: width, height: height))
            return true
        }
        return drawn ? bytes : nil
    }
}
#endif
