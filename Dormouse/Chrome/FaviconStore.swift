import AppKit
import WebKit

/// Tiny in-memory favicons for the tab strip.
///
/// Caps are deliberate: 64 hosts, each stored as a 16pt bitmap, ephemeral
/// URL session with no disk cache. Nothing here survives quitting the app.
@MainActor
final class FaviconStore: ObservableObject {
    static let shared = FaviconStore()

    @Published private(set) var images: [UUID: NSImage] = [:]

    private let memory: NSCache<NSString, NSImage> = {
        let cache = NSCache<NSString, NSImage>()
        cache.countLimit = 64
        cache.totalCostLimit = 64 * 32 * 32 * 4
        return cache
    }()

    private var jobs: [UUID: Task<Void, Never>] = [:]
    private var hosts: [UUID: String] = [:]

    private static let session: URLSession = {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = URLCache(memoryCapacity: 512 * 1024, diskCapacity: 0)
        config.httpMaximumConnectionsPerHost = 4
        config.timeoutIntervalForRequest = 6
        config.requestCachePolicy = .returnCacheDataElseLoad
        config.httpShouldSetCookies = false
        config.httpCookieAcceptPolicy = .never
        return URLSession(configuration: config)
    }()

    /// Call when a navigation starts so a cached icon appears immediately
    /// and the previous site's icon doesn't linger on a new host.
    func prepare(tabID: UUID, url: URL?) {
        jobs[tabID]?.cancel()
        jobs[tabID] = nil
        guard let host = Self.hostKey(url) else {
            hosts[tabID] = nil
            images.removeValue(forKey: tabID)
            return
        }
        hosts[tabID] = host
        if let cached = memory.object(forKey: host as NSString) {
            images[tabID] = cached
        } else {
            images.removeValue(forKey: tabID)
        }
    }

    /// Fetch only when this tab doesn't already have an icon (cache miss).
    /// Private tabs never write the shared host cache — a later normal tab would
    /// otherwise show an icon fetched during private browsing.
    func noteFinished(tabID: UUID, url: URL, webView: WKWebView, isPrivate: Bool) {
        guard !isPrivate else { return }
        guard images[tabID] == nil, let host = Self.hostKey(url) else { return }
        hosts[tabID] = host
        jobs[tabID]?.cancel()
        jobs[tabID] = Task { [weak self, weak webView] in
            guard let self, let webView else { return }
            let iconURL = await Self.resolveIconURL(from: webView, page: url)
            guard !Task.isCancelled, let iconURL else { return }
            let data = await Self.loadData(from: iconURL)
            guard !Task.isCancelled, let data, let image = Self.thumbnail(from: data) else { return }
            guard self.hosts[tabID] == host else { return }
            self.memory.setObject(image, forKey: host as NSString, cost: 32 * 32 * 4)
            self.images[tabID] = image
            self.jobs[tabID] = nil
        }
    }

    func remove(tabID: UUID) {
        jobs[tabID]?.cancel()
        jobs[tabID] = nil
        hosts[tabID] = nil
        images.removeValue(forKey: tabID)
    }

    private static func hostKey(_ url: URL?) -> String? {
        guard let url, let host = url.host?.lowercased(), !host.isEmpty else { return nil }
        let scheme = url.scheme?.lowercased()
        guard scheme == "http" || scheme == "https" else { return nil }
        return host
    }

    private static func resolveIconURL(from webView: WKWebView, page: URL) async -> URL? {
        let js = """
        (() => {
          const nodes = document.querySelectorAll('link[rel~="icon"], link[rel="shortcut icon"]');
          let best = "";
          let bestScore = 1e9;
          for (const node of nodes) {
            const href = node.href || "";
            if (!href) continue;
            const size = parseInt(node.getAttribute("sizes") || "", 10) || 0;
            const score = size === 0 ? 48 : Math.abs(size - 32);
            if (score < bestScore) { best = href; bestScore = score; }
          }
          return best;
        })()
        """
        let raw = try? await webView.evaluateJavaScript(js) as? String
        if let raw, let candidate = URL(string: raw), isUsableIcon(candidate, page: page) {
            return candidate
        }
        return URL(string: "/favicon.ico", relativeTo: page)?.absoluteURL
    }

    /// Same-site icons and small data URLs only — no third-party favicon services.
    private static func isUsableIcon(_ icon: URL, page: URL) -> Bool {
        let scheme = icon.scheme?.lowercased() ?? ""
        if scheme == "data" { return icon.absoluteString.count <= 200_000 }
        guard scheme == "http" || scheme == "https" else { return false }
        guard let iconHost = icon.host?.lowercased(), let pageHost = page.host?.lowercased() else { return false }
        if iconHost == pageHost { return true }
        return iconHost == "www.\(pageHost)" || pageHost == "www.\(iconHost)"
    }

    private static func loadData(from url: URL) async -> Data? {
        if url.scheme?.lowercased() == "data" {
            return dataFromDataURL(url)
        }
        guard isFetchable(url) else { return nil }
        var request = URLRequest(url: url)
        request.timeoutInterval = 6
        request.cachePolicy = .returnCacheDataElseLoad
        request.setValue("image/*,*/*;q=0.8", forHTTPHeaderField: "Accept")
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else { return nil }
            guard data.count >= 16, data.count <= 200_000 else { return nil }
            if let mime = http.mimeType?.lowercased(), mime.contains("text/html") || mime.contains("json") {
                return nil
            }
            return data
        } catch {
            return nil
        }
    }

    private static func isFetchable(_ url: URL) -> Bool {
        let scheme = url.scheme?.lowercased()
        return scheme == "http" || scheme == "https"
    }

    private static func dataFromDataURL(_ url: URL) -> Data? {
        let raw = url.absoluteString
        guard raw.count <= 200_000, let comma = raw.firstIndex(of: ",") else { return nil }
        let meta = raw[..<comma]
        let payload = String(raw[raw.index(after: comma)...])
        if meta.contains(";base64") {
            return Data(base64Encoded: payload, options: .ignoreUnknownCharacters)
        }
        return payload.removingPercentEncoding?.data(using: .utf8)
    }

    /// Draw into a 32×32 bitmap so a 512px PNG can't stay resident behind a tab.
    private static func thumbnail(from data: Data) -> NSImage? {
        guard let source = NSImage(data: data),
              let cg = source.cgImage(forProposedRect: nil, context: nil, hints: nil)
        else { return nil }
        let width = cg.width
        let height = cg.height
        guard width > 0, height > 0, width <= 1024, height <= 1024 else { return nil }

        let pixels = 32
        let scale = min(CGFloat(pixels) / CGFloat(width), CGFloat(pixels) / CGFloat(height))
        let drawW = max(1, floor(CGFloat(width) * scale))
        let drawH = max(1, floor(CGFloat(height) * scale))
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixels,
            pixelsHigh: pixels,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: pixels * 4,
            bitsPerPixel: 32
        ) else { return nil }
        // Point size must match the pixel buffer while drawing. A 16pt size on a
        // 32px buffer scales the context 2× and clips the icon down to a fragment.
        rep.size = NSSize(width: pixels, height: pixels)
        NSGraphicsContext.saveGraphicsState()
        defer { NSGraphicsContext.restoreGraphicsState() }
        guard let ctx = NSGraphicsContext(bitmapImageRep: rep) else { return nil }
        NSGraphicsContext.current = ctx
        ctx.imageInterpolation = .high
        ctx.cgContext.clear(CGRect(x: 0, y: 0, width: pixels, height: pixels))
        let origin = CGPoint(x: (CGFloat(pixels) - drawW) / 2, y: (CGFloat(pixels) - drawH) / 2)
        ctx.cgContext.draw(cg, in: CGRect(origin: origin, size: CGSize(width: drawW, height: drawH)))
        rep.size = NSSize(width: 16, height: 16)
        let image = NSImage(size: NSSize(width: 16, height: 16))
        image.addRepresentation(rep)
        return image
    }
}
