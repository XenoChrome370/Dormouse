import Foundation
import WebKit

/// New-tab page. Marks ship as PNGs under `Resources/StartPage`. Favorite icons
/// are copied next to the HTML so the document stays small. The file is rewritten
/// only when the search engine or favorites change. Recent pages are injected
/// when the document loads and are not written to the cache.
enum StartPage {
    /// Cmd-click and middle-click. The rest of the message is a query or URL.
    static let newTabPrefix = "__dormouse_tab__"

    /// Cache folder the page is allowed to read: HTML, marks, and copied icons.
    static var directory: URL { workingDirectory }

    private static let favoriteLimit = 8
    private static let recentLimit = 5

    /// Install the start page into `webView` (file URL + relative images).
    @MainActor
    static func load(into webView: WKWebView, searchEngineName: String, isPrivate: Bool) {
        let file = prepare(searchEngineName: searchEngineName, isPrivate: isPrivate)
        installPageScripts(on: webView, isPrivate: isPrivate)
        webView.loadFileURL(file, allowingReadAccessTo: directory)
    }

    /// Write `normal.html` or `private.html` when favorites or the engine change.
    @MainActor
    @discardableResult
    static func prepare(searchEngineName: String, isPrivate: Bool) -> URL {
        let favorites = collectFavorites()
        let filename = isPrivate ? "private.html" : "normal.html"
        let file = workingDirectory.appendingPathComponent(filename)
        let stamp = pageStamp(engine: searchEngineName, isPrivate: isPrivate, favorites: favorites)
        if stamps[filename] == stamp, FileManager.default.fileExists(atPath: file.path) {
            return file
        }
        let staged = stageIcons(favorites)
        let html = render(
            engine: searchEngineName,
            isPrivate: isPrivate,
            favorites: favorites,
            stagedIcons: staged
        )
        do {
            try html.write(to: file, atomically: true, encoding: .utf8)
            stamps[filename] = stamp
        } catch {
            stamps[filename] = nil
        }
        return file
    }

    /// The status script, plus a document-end fill for Recent.
    /// Replaces any previous fill so a second visit doesn't stack scripts.
    /// Recent titles stay in the web view, not in the HTML file.
    @MainActor
    static func installPageScripts(on webView: WKWebView, isPrivate: Bool) {
        let controller = webView.configuration.userContentController
        controller.removeAllUserScripts()
        controller.addUserScript(PageBridge.statusScript)
        guard !isPrivate, let source = recentsScriptSource() else { return }
        controller.addUserScript(
            WKUserScript(source: source, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
        )
    }

    nonisolated static func isResourceURL(_ url: URL) -> Bool {
        guard url.scheme?.lowercased() == "file" else { return false }
        let path = url.path
        return path.contains("/StartPage/") || path.hasSuffix("/StartPage")
    }

    // MARK: - Staging

    private static let workingDirectory: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Dormouse/StartPage", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        stageMarks(into: base)
        return base
    }()

    private static var stamps: [String: String] = [:]

    private static func stageMarks(into directory: URL) {
        let fm = FileManager.default
        for name in ["mark-dark.png", "mark-light.png"] {
            let dest = directory.appendingPathComponent(name)
            let bundled = Bundle.main.url(
                forResource: String(name.dropLast(4)),
                withExtension: "png",
                subdirectory: "StartPage"
            ) ?? Bundle.main.resourceURL?.appendingPathComponent("StartPage/\(name)")
            guard let bundled, fm.fileExists(atPath: bundled.path) else { continue }
            let bundledSize = (try? fm.attributesOfItem(atPath: bundled.path)[.size] as? NSNumber)?.intValue
            let destSize = (try? fm.attributesOfItem(atPath: dest.path)[.size] as? NSNumber)?.intValue
            if destSize == bundledSize { continue }
            try? fm.removeItem(at: dest)
            try? fm.copyItem(at: bundled, to: dest)
        }
    }

    /// Copies favorite icons into the page folder. Returns the hosts that made it.
    private static func stageIcons(_ links: [PageLink]) -> Set<String> {
        let fm = FileManager.default
        let folder = workingDirectory.appendingPathComponent("icons", isDirectory: true)
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)

        var staged = Set<String>()
        var keep = Set<String>()
        for link in links {
            guard let name = link.iconName, let source = link.iconSource else { continue }
            let dest = folder.appendingPathComponent(name).appendingPathExtension("png")
            keep.insert(dest.lastPathComponent)
            if shouldReplace(source: source, dest: dest) {
                try? fm.removeItem(at: dest)
                do {
                    try fm.copyItem(at: source, to: dest)
                } catch {
                    continue
                }
            }
            if fm.fileExists(atPath: dest.path) {
                staged.insert(name)
            }
        }
        if let files = try? fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) {
            for file in files where file.pathExtension.lowercased() == "png" && !keep.contains(file.lastPathComponent) {
                try? fm.removeItem(at: file)
            }
        }
        return staged
    }

    private static func shouldReplace(source: URL, dest: URL) -> Bool {
        guard let sourceAttrs = try? FileManager.default.attributesOfItem(atPath: source.path),
              let sourceSize = sourceAttrs[.size] as? NSNumber,
              let sourceDate = sourceAttrs[.modificationDate] as? Date
        else { return false }
        guard let destAttrs = try? FileManager.default.attributesOfItem(atPath: dest.path),
              let destSize = destAttrs[.size] as? NSNumber,
              let destDate = destAttrs[.modificationDate] as? Date
        else { return true }
        if sourceSize.intValue != destSize.intValue { return true }
        return sourceDate > destDate
    }

    private static func fileStamp(_ url: URL) -> String {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = attrs[.size] as? NSNumber
        else { return "0" }
        let modified = (attrs[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
        return "\(size.intValue)-\(Int(modified))"
    }

    // MARK: - Model

    private struct PageLink {
        var url: String
        var title: String
        var detail: String
        var letter: String
        var color: String
        var when: String
        var iconName: String?
        var iconSource: URL?
        var stamp: String
    }

    @MainActor
    private static func collectFavorites() -> [PageLink] {
        var favorites: [PageLink] = []
        for pin in BrowserPreferences.shared.pinnedShortcuts.prefix(favoriteLimit) {
            guard let url = URL(string: pin.url) else { continue }
            let host = url.host ?? ""
            let source = BookmarkIcons.shared.iconFile(for: url)
            favorites.append(
                PageLink(
                    url: pin.url,
                    title: siteTitle(pin.title, host: host, fallback: pin.url),
                    detail: "",
                    letter: monogramLetter(host),
                    color: monogramHex(host),
                    when: "",
                    iconName: iconName(for: host),
                    iconSource: source,
                    stamp: source.map { fileStamp($0) } ?? "0"
                )
            )
        }
        return favorites
    }

    /// This launch only, skipping sites already shown as favorites. Not stored.
    @MainActor
    private static func collectRecents() -> [PageLink] {
        let pinned = Set(BrowserPreferences.shared.pinnedShortcuts.map(\.url))
        var recents: [PageLink] = []
        for entry in SessionHistory.shared.entries {
            if recents.count == recentLimit { break }
            let key = entry.url.absoluteString
            if pinned.contains(key) { continue }
            let title = siteTitle(entry.title, host: entry.host, fallback: key)
            let shown = displayHost(entry.host)
            let detail = title.compare(shown, options: .caseInsensitive) == .orderedSame ? "" : shown
            recents.append(
                PageLink(
                    url: key,
                    title: title,
                    detail: detail,
                    letter: monogramLetter(entry.host),
                    color: monogramHex(entry.host),
                    when: entry.lastVisited.formatted(date: .omitted, time: .shortened),
                    iconName: nil,
                    iconSource: nil,
                    stamp: ""
                )
            )
        }
        return recents
    }

    private static func pageStamp(engine: String, isPrivate: Bool, favorites: [PageLink]) -> String {
        var parts = [engine, isPrivate ? "p" : "n"]
        for link in favorites {
            parts.append("f|\(link.url)|\(link.title)|\(link.stamp)")
        }
        return parts.joined(separator: "\n")
    }

    /// Runs at document end. No-ops on any page that isn't the new tab.
    @MainActor
    private static func recentsScriptSource() -> String? {
        let html = recentsHTML(collectRecents())
        guard !html.isEmpty, let literal = jsStringLiteral(html) else { return nil }
        return """
        (function(){
          var slot = document.getElementById("recents");
          if (!slot || slot.childElementCount) return;
          slot.innerHTML = \(literal);
          slot.hidden = false;
        })();
        """
    }

    /// A JavaScript string literal. JSON quoting keeps titles from breaking out of the script.
    private static func jsStringLiteral(_ value: String) -> String? {
        guard let data = try? JSONEncoder().encode(value),
              var literal = String(data: data, encoding: .utf8)
        else { return nil }
        literal = literal
            .replacingOccurrences(of: "\u{2028}", with: "\\u2028")
            .replacingOccurrences(of: "\u{2029}", with: "\\u2029")
        return literal
    }

    private static func render(
        engine: String,
        isPrivate: Bool,
        favorites: [PageLink],
        stagedIcons: Set<String>
    ) -> String {
        template
            .replacingOccurrences(of: "{{TAB_PREFIX}}", with: newTabPrefix)
            .replacingOccurrences(of: "{{ENGINE}}", with: escape(engine))
            .replacingOccurrences(of: "{{COLOR_SCHEME}}", with: isPrivate ? "dark" : "light dark")
            .replacingOccurrences(of: "{{BODY_CLASS}}", with: isPrivate ? "private" : "")
            .replacingOccurrences(of: "{{FAVORITES}}", with: favoritesHTML(favorites, staged: stagedIcons))
    }

    private static func favoritesHTML(_ links: [PageLink], staged: Set<String>) -> String {
        guard !links.isEmpty else { return "" }
        let tiles = links.map { tileHTML($0, staged: staged) }.joined()
        return "<section class=\"block\"><h2>Favorites</h2><div class=\"tiles\">\(tiles)</div></section>"
    }

    private static func recentsHTML(_ links: [PageLink]) -> String {
        guard !links.isEmpty else { return "" }
        let rows = links.map { rowHTML($0) }.joined()
        return "<section class=\"block\"><h2>Recent</h2><div class=\"card\">\(rows)</div></section>"
    }

    private static func tileHTML(_ link: PageLink, staged: Set<String>) -> String {
        let tip = escape(link.title) + "&#10;" + escape(link.url)
        return "<button type=\"button\" class=\"tile\" data-go=\"\(escape(link.url))\" title=\"\(tip)\">\(glyphHTML(link, staged: staged, compact: false))<span class=\"name\">\(escape(link.title))</span></button>"
    }

    private static func rowHTML(_ link: PageLink) -> String {
        let host = link.detail.isEmpty ? "" : "<span class=\"host\">\(escape(link.detail))</span>"
        let tip = escape(link.title) + "&#10;" + escape(link.url)
        return "<button type=\"button\" class=\"row\" data-go=\"\(escape(link.url))\" title=\"\(tip)\">\(glyphHTML(link, staged: [], compact: true))<span class=\"copy\"><span class=\"label\">\(escape(link.title))</span>\(host)</span><span class=\"when\">\(escape(link.when))</span></button>"
    }

    private static func glyphHTML(_ link: PageLink, staged: Set<String>, compact: Bool) -> String {
        if !compact, let name = link.iconName, staged.contains(name) {
            return "<span class=\"glyph\"><img src=\"icons/\(name).png\" alt=\"\" draggable=\"false\"></span>"
        }
        let size = compact ? " sm" : ""
        return "<span class=\"glyph mono\(size)\" style=\"background:\(link.color)\">\(escape(link.letter))</span>"
    }

    private static func escape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "{", with: "&#123;")
    }

    private static func siteTitle(_ raw: String, host: String, fallback: String) -> String {
        let title = clipped(raw)
        let pretty = displayHost(host)
        if title.isEmpty {
            if !pretty.isEmpty { return pretty }
            return clipped(fallback)
        }
        if !pretty.isEmpty,
           title.compare(host, options: .caseInsensitive) == .orderedSame
            || title.compare(pretty, options: .caseInsensitive) == .orderedSame
        {
            return pretty
        }
        return title
    }

    private static func clipped(_ value: String) -> String {
        let flat = value
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if flat.count <= 120 { return flat }
        return String(flat.prefix(119)) + "…"
    }

    private static func displayHost(_ host: String) -> String {
        if host.lowercased().hasPrefix("www.") {
            return String(host.dropFirst(4))
        }
        return host
    }

    private static func monogramLetter(_ host: String) -> String {
        let source = displayHost(host)
        let character = source.first(where: { $0.isLetter || $0.isNumber }) ?? "?"
        return String(character).uppercased()
    }

    /// Same hash as `ChromePalette.monogramColor`, written as sRGB so the page matches the tab strip.
    private static func monogramHex(_ host: String) -> String {
        var hash: UInt64 = 5381
        for byte in host.utf8 {
            hash = ((hash << 5) &+ hash) &+ UInt64(byte)
        }
        let hue = Double(hash % 360) / 360.0
        let (red, green, blue) = hsb(hue, 0.48, 0.72)
        return String(format: "#%02X%02X%02X", channel(red), channel(green), channel(blue))
    }

    private static func channel(_ value: Double) -> Int {
        Int((min(1, max(0, value)) * 255).rounded())
    }

    private static func hsb(_ hue: Double, _ saturation: Double, _ brightness: Double) -> (Double, Double, Double) {
        let scaled = hue * 6
        let sector = Int(scaled) % 6
        let fraction = scaled - Double(Int(scaled))
        let p = brightness * (1 - saturation)
        let q = brightness * (1 - fraction * saturation)
        let t = brightness * (1 - (1 - fraction) * saturation)
        switch sector {
        case 0: return (brightness, t, p)
        case 1: return (q, brightness, p)
        case 2: return (p, brightness, t)
        case 3: return (p, q, brightness)
        case 4: return (t, p, brightness)
        default: return (brightness, p, q)
        }
    }

    /// A filename-safe host. Rejects anything that could leave the icons folder.
    private static func iconName(for host: String) -> String? {
        let host = host.lowercased()
        guard !host.isEmpty,
              !host.contains(".."),
              !host.hasPrefix("."),
              !host.hasSuffix("."),
              host.range(of: #"^[a-z0-9.-]{1,253}$"#, options: .regularExpression) != nil
        else { return nil }
        return host
    }

    // MARK: - Document

    private static let template = ##"""
<!DOCTYPE html>
<html lang="en" translate="no" class="{{BODY_CLASS}}">
<head>
<meta charset="utf-8">
<meta name="color-scheme" content="{{COLOR_SCHEME}}">
<title>New Tab</title>
<style>
  :root {
    color-scheme: light dark;
    --bg: #f5f5f7;
    --glow: rgba(255, 255, 255, 0.92);
    --fg: #1d1d1f;
    --muted: rgba(60, 60, 67, 0.72);
    --faint: rgba(60, 60, 67, 0.55);
    --field: #ffffff;
    --field-stroke: rgba(0, 0, 0, 0.10);
    --field-stroke-hover: rgba(0, 0, 0, 0.18);
    --accent: #0c8f8a;
    --accent-ring: rgba(12, 143, 138, 0.28);
    --card: #ffffff;
    --tile-stroke: rgba(0, 0, 0, 0.08);
    --hover: rgba(0, 0, 0, 0.05);
    --press: rgba(0, 0, 0, 0.08);
    --pill: rgba(60, 60, 67, 0.78);
    --pill-bg: rgba(0, 0, 0, 0.05);
    --ground: rgba(0, 0, 0, 0.16);
    --shadow: 0 1px 1px rgba(0, 0, 0, 0.04), 0 8px 24px rgba(0, 0, 0, 0.05);
  }

  @media (prefers-color-scheme: dark) {
    :root {
      --bg: #1c1c1e;
      --glow: rgba(255, 255, 255, 0.05);
      --fg: #f5f5f7;
      --muted: rgba(235, 235, 245, 0.68);
      --faint: rgba(235, 235, 245, 0.50);
      --field: rgba(255, 255, 255, 0.08);
      --field-stroke: rgba(255, 255, 255, 0.12);
      --field-stroke-hover: rgba(255, 255, 255, 0.22);
      --accent: #7ee0db;
      --accent-ring: rgba(126, 224, 219, 0.32);
      --card: rgba(255, 255, 255, 0.06);
      --tile-stroke: rgba(255, 255, 255, 0.10);
      --hover: rgba(255, 255, 255, 0.07);
      --press: rgba(255, 255, 255, 0.12);
      --pill: rgba(235, 235, 245, 0.86);
      --pill-bg: rgba(255, 255, 255, 0.08);
      --ground: rgba(0, 0, 0, 0.55);
      --shadow: none;
    }
  }

  * { box-sizing: border-box; }

  html {
    min-height: 100%;
    background: var(--bg);
  }

  body {
    min-height: 100vh;
    margin: 0;
    color: var(--fg);
    background:
      radial-gradient(880px 420px at 50% -40px, var(--glow), transparent 70%),
      var(--bg);
    font: 14px/1.4 -apple-system, BlinkMacSystemFont, "SF Pro Text", "Segoe UI", sans-serif;
    -webkit-font-smoothing: antialiased;
  }

  /* On <html> so the canvas behind the page matches, including overscroll. */
  html.private {
    color-scheme: dark;
    --bg: #1c1c1e;
    --glow: rgba(126, 224, 219, 0.12);
    --fg: #f5f5f7;
    --muted: rgba(235, 235, 245, 0.68);
    --faint: rgba(235, 235, 245, 0.50);
    --field: rgba(255, 255, 255, 0.08);
    --field-stroke: rgba(255, 255, 255, 0.12);
    --field-stroke-hover: rgba(255, 255, 255, 0.22);
    --accent: #7ee0db;
    --accent-ring: rgba(126, 224, 219, 0.32);
    --card: rgba(255, 255, 255, 0.06);
    --tile-stroke: rgba(255, 255, 255, 0.10);
    --hover: rgba(255, 255, 255, 0.07);
    --press: rgba(255, 255, 255, 0.12);
    --pill: #f5f5f7;
    --pill-bg: rgba(255, 255, 255, 0.08);
    --ground: rgba(0, 0, 0, 0.55);
    --shadow: none;
  }

  main {
    min-height: 100%;
    display: flex;
    flex-direction: column;
    align-items: center;
    padding: clamp(36px, 11vh, 112px) 24px 48px;
  }

  .column {
    width: min(560px, 100%);
    display: flex;
    flex-direction: column;
    align-items: center;
    container-type: inline-size;
  }

  .hero {
    display: flex;
    flex-direction: column;
    align-items: center;
    margin-bottom: 22px;
    user-select: none;
    -webkit-user-select: none;
  }

  .mark-wrap {
    display: grid;
    width: min(112px, 30vw);
  }

  .mark {
    grid-area: 1 / 1;
    position: relative;
    z-index: 1;
    width: 100%;
    height: auto;
    display: block;
    -webkit-user-drag: none;
  }

  .mark-wrap::after {
    content: "";
    grid-area: 1 / 1;
    align-self: end;
    justify-self: center;
    z-index: 0;
    width: 54%;
    height: 9px;
    margin-bottom: 1px;
    border-radius: 50%;
    background: radial-gradient(closest-side, var(--ground), transparent);
    pointer-events: none;
  }

  .mark.light { display: none; }

  @media (prefers-color-scheme: light) {
    .mark.dark { display: none; }
    .mark.light { display: block; }
  }

  html.private .mark.dark { display: block; }
  html.private .mark.light { display: none; }

  h1 {
    margin: 10px 0 0;
    font-size: 17px;
    font-weight: 600;
    letter-spacing: -0.022em;
    line-height: 1.15;
  }

  .meta {
    display: none;
    align-items: center;
    justify-content: center;
    flex-wrap: wrap;
    gap: 8px;
    margin-top: 8px;
    color: var(--faint);
    font-size: 12px;
    letter-spacing: -0.011em;
  }

  html.private .meta { display: flex; }

  .pill {
    display: inline-flex;
    align-items: center;
    gap: 6px;
    padding: 2px 8px 2px 7px;
    border-radius: 999px;
    background: var(--pill-bg);
    color: var(--pill);
    font-size: 11px;
    font-weight: 600;
  }

  .pill i {
    width: 6px;
    height: 6px;
    border-radius: 50%;
    background: var(--accent);
    display: block;
  }

  form {
    width: 100%;
    margin: 0;
  }

  .field {
    position: relative;
    display: block;
  }

  .glass {
    position: absolute;
    left: 14px;
    top: 50%;
    width: 16px;
    height: 16px;
    margin-top: -8px;
    color: var(--faint);
    pointer-events: none;
  }

  .engine {
    position: absolute;
    right: 14px;
    top: 50%;
    transform: translateY(-50%);
    color: var(--faint);
    font-size: 12px;
    font-weight: 600;
    letter-spacing: -0.011em;
    pointer-events: none;
    user-select: none;
    -webkit-user-select: none;
  }

  .field:focus-within .glass,
  .field:focus-within .engine { color: var(--accent); }

  .field.has-text .engine { visibility: hidden; }

  input {
    appearance: none;
    -webkit-appearance: none;
    width: 100%;
    height: 44px;
    margin: 0;
    padding: 0 112px 0 40px;
    border-radius: 12px;
    border: 1px solid var(--field-stroke);
    background: var(--field);
    box-shadow: var(--shadow);
    color: var(--fg);
    font: 15px/1.2 -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
    letter-spacing: -0.011em;
    outline: none;
    caret-color: var(--accent);
    transition: border-color 0.12s ease, box-shadow 0.12s ease;
  }

  .field.has-text input { padding-right: 16px; }

  input::placeholder { color: var(--muted); }

  input:hover { border-color: var(--field-stroke-hover); }

  input:focus,
  input:focus:hover {
    border-color: var(--accent);
    box-shadow: 0 0 0 4px var(--accent-ring);
  }

  ::selection { background: var(--accent-ring); }

  .below {
    width: 100%;
    display: flex;
    flex-direction: column;
    gap: 26px;
    margin-top: 30px;
  }

  .below:not(:has(> :not([hidden]))) { display: none; }

  h2 {
    margin: 0 6px 8px;
    font-size: 13px;
    font-weight: 600;
    letter-spacing: -0.011em;
    color: var(--muted);
  }

  .tiles {
    display: flex;
    flex-wrap: wrap;
    justify-content: center;
    row-gap: 2px;
  }

  button {
    appearance: none;
    -webkit-appearance: none;
    font: inherit;
    color: inherit;
    cursor: default;
  }

  .tile {
    width: 25%;
    min-width: 0;
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 7px;
    margin: 0;
    padding: 8px 4px;
    border: 0;
    border-radius: 12px;
    background: transparent;
    text-align: center;
    user-select: none;
    -webkit-user-select: none;
  }

  .tile:hover { background: var(--hover); }
  .tile:active { background: var(--press); }

  .name {
    display: block;
    width: 100%;
    padding: 0 2px;
    font-size: 12px;
    line-height: 1.25;
    letter-spacing: -0.011em;
    color: var(--muted);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }

  .tile:hover .name,
  .tile:focus-visible .name { color: var(--fg); }

  .glyph {
    width: 42px;
    height: 42px;
    border-radius: 12px;
    border: 1px solid rgba(0, 0, 0, 0.08);
    /* Light plate in both appearances so a black favicon stays visible. */
    background: #fff;
    display: flex;
    align-items: center;
    justify-content: center;
    flex: none;
    line-height: 1;
    overflow: hidden;
  }

  .glyph img {
    width: 26px;
    height: 26px;
    object-fit: contain;
    pointer-events: none;
    -webkit-user-drag: none;
  }

  .glyph.mono {
    border-color: transparent;
    color: #fff;
    font-size: 18px;
    font-weight: 600;
    letter-spacing: -0.02em;
  }

  .glyph.sm {
    width: 26px;
    height: 26px;
    border-radius: 7px;
    font-size: 12px;
  }

  .card {
    padding: 4px;
    border-radius: 14px;
    border: 1px solid var(--tile-stroke);
    background: var(--card);
  }

  .row {
    width: 100%;
    min-height: 44px;
    display: flex;
    align-items: center;
    gap: 10px;
    margin: 0;
    padding: 5px 8px;
    border: 0;
    border-radius: 10px;
    background: transparent;
    text-align: left;
    user-select: none;
    -webkit-user-select: none;
  }

  .row:hover { background: var(--hover); }
  .row:active { background: var(--press); }

  .copy {
    flex: 1;
    min-width: 0;
    display: flex;
    flex-direction: column;
    gap: 1px;
  }

  .label, .host {
    display: block;
    overflow: hidden;
    white-space: nowrap;
    text-overflow: ellipsis;
  }

  .label {
    font-size: 13px;
    font-weight: 500;
    letter-spacing: -0.011em;
  }

  .host, .when {
    font-size: 11px;
    color: var(--faint);
  }

  .when {
    flex: none;
    margin-left: 8px;
    font-variant-numeric: tabular-nums;
  }

  .tile:focus-visible,
  .row:focus-visible {
    outline: 2px solid var(--accent);
    outline-offset: 1px;
  }

  @container (max-width: 420px) {
    .engine { display: none; }
    .field input,
    .field.has-text input { padding-right: 16px; }
    .tile { width: 33.333%; }
  }

  @media (max-height: 700px) {
    main { padding-top: 28px; padding-bottom: 28px; }
    .hero { margin-bottom: 16px; }
    .mark-wrap { width: min(88px, 26vw); }
    h1 { margin-top: 8px; font-size: 16px; }
    .below { margin-top: 22px; gap: 18px; }
  }

  @media (prefers-reduced-motion: reduce) {
    input { transition: none; }
  }
</style>
</head>
<body>
<main>
  <div class="column">
    <header class="hero">
      <div class="mark-wrap">
        <img class="mark dark" src="mark-dark.png" alt="" width="376" height="273" draggable="false">
        <img class="mark light" src="mark-light.png" alt="" width="376" height="273" draggable="false">
      </div>
      <h1>Dormouse</h1>
      <p class="meta">
        <span class="pill"><i></i>Private</span>
        <span>Not saved to history</span>
      </p>
    </header>
    <form id="go" role="search" aria-label="Search">
      <label class="field">
        <svg class="glass" viewBox="0 0 16 16" aria-hidden="true">
          <circle cx="7" cy="7" r="4.25" fill="none" stroke="currentColor" stroke-width="1.6"/>
          <path d="M10.2 10.2 L13.5 13.5" fill="none" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"/>
        </svg>
        <input id="q" type="text" autocomplete="off" autocorrect="off" autocapitalize="off" spellcheck="false" placeholder="Search or enter an address" aria-label="Search with {{ENGINE}}, or enter an address">
        <span class="engine" aria-hidden="true">{{ENGINE}}</span>
      </label>
    </form>
    <div class="below">{{FAVORITES}}<div id="recents" hidden></div></div>
  </div>
</main>
<script>
  (function () {
    var field = document.getElementById("q");
    var form = document.getElementById("go");
    var label = form.querySelector(".field");
    var tabPrefix = "{{TAB_PREFIX}}";

    function post(message) {
      if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.dormouse) {
        window.webkit.messageHandlers.dormouse.postMessage(message);
      }
    }

    function sync() {
      label.classList.toggle("has-text", field.value.length > 0);
    }

    function openTarget(raw, newTab) {
      var value = (raw || "").trim();
      if (!value) return;
      post(newTab ? (tabPrefix + value) : value);
    }

    field.addEventListener("input", sync);

    field.addEventListener("keydown", function (event) {
      if (event.key === "Escape") {
        if (!field.value) return;
        field.value = "";
        sync();
        event.preventDefault();
        return;
      }
      if (event.key === "Enter" && (event.metaKey || event.ctrlKey)) {
        event.preventDefault();
        openTarget(field.value, true);
      }
    });

    form.addEventListener("submit", function (event) {
      event.preventDefault();
      openTarget(field.value, false);
    });

    document.addEventListener("click", function (event) {
      var button = event.target.closest("[data-go]");
      if (!button) return;
      openTarget(button.getAttribute("data-go"), event.metaKey || event.ctrlKey);
    });

    document.addEventListener("auxclick", function (event) {
      if (event.button !== 1) return;
      var button = event.target.closest("[data-go]");
      if (!button) return;
      event.preventDefault();
      openTarget(button.getAttribute("data-go"), true);
    });
  })();
</script>
</body>
</html>
"""##
}
