#if os(macOS)
import AppKit
import WebKit

/// Takes a picture of a page on this Mac without showing it: loads it in a web view of its own,
/// waits for it to settle, and lets go of everything. One at a time, and only this Mac's own
/// addresses, followed or typed.
@MainActor
final class ProofCamera: NSObject, WKNavigationDelegate {
    static let size = CGSize(width: 1280, height: 800)
    /// How long a page may take to load, and to draw what it draws after loading.
    private static let limit: UInt64 = 15_000_000_000
    private static let settle: UInt64 = 900_000_000

    private static var last: Task<Data?, Never>?

    /// A JPEG of the page at `url`; nil when it isn't on this Mac, didn't load or took too long.
    static func picture(of url: URL) async -> Data? {
        guard isAllowed(url) else { return nil }
        let before = last
        let task = Task { () -> Data? in
            _ = await before?.value
            return await ProofCamera().take(url)
        }
        last = task
        return await task.value
    }

    nonisolated static func isAllowed(_ url: URL) -> Bool {
        (url.scheme == "http" || url.scheme == "https") && SmallJobClient.isLoopback(url.host)
    }

    private let web: WKWebView
    private var loaded: CheckedContinuation<Bool, Never>?

    private override init() {
        let configuration = WKWebViewConfiguration()
        // Nothing it stores outlives the picture, and nothing plays.
        configuration.websiteDataStore = .nonPersistent()
        configuration.mediaTypesRequiringUserActionForPlayback = .all
        web = WKWebView(frame: CGRect(origin: .zero, size: Self.size), configuration: configuration)
        super.init()
        web.navigationDelegate = self
    }

    private func take(_ url: URL) async -> Data? {
        let timeout = Task { [weak self] in
            try? await Task.sleep(nanoseconds: Self.limit)
            if !Task.isCancelled { self?.finish(false) }
        }
        defer {
            timeout.cancel()
            web.navigationDelegate = nil
            web.stopLoading()
        }
        let ok = await withCheckedContinuation { continuation in
            loaded = continuation
            web.load(URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData))
        }
        guard ok else { return nil }
        try? await Task.sleep(nanoseconds: Self.settle)
        let configuration = WKSnapshotConfiguration()
        configuration.snapshotWidth = 960
        guard let image = try? await web.takeSnapshot(configuration: configuration), let tiff = image.tiffRepresentation else { return nil }
        return NSBitmapImageRep(data: tiff)?.representation(using: .jpeg, properties: [.compressionFactor: 0.8])
    }

    private func finish(_ ok: Bool) {
        loaded?.resume(returning: ok)
        loaded = nil
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        // A frame inside the page (a video, a map) may be from anywhere; the page itself may not.
        guard action.targetFrame?.isMainFrame ?? true, let url = action.request.url else { return .allow }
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
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { finish(false) }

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
