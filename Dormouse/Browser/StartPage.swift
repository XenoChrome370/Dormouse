import Foundation
import WebKit

/// New-tab page. Marks ship as PNGs under `Resources/StartPage`. Favorite icons
/// are copied next to the HTML so the document stays small. The file is rewritten
/// only when the search engine or favorites change.
enum StartPage {
    /// Cmd-click and middle-click. The rest of the message is a query or URL.
    static let newTabPrefix = "__dormouse_tab__"

    /// Cache folder the page is allowed to read: HTML, marks, and copied icons.
    static var directory: URL { workingDirectory }

    private static let favoriteLimit = 8

    /// Install the start page into `webView` (file URL + relative images).
    @MainActor
    static func load(into webView: WKWebView, searchEngineName: String, isPrivate: Bool) {
        let file = prepare(searchEngineName: searchEngineName, isPrivate: isPrivate)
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
        var letter: String
        var color: String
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
                    letter: monogramLetter(host),
                    color: monogramHex(host),
                    iconName: iconName(for: host),
                    iconSource: source,
                    stamp: source.map { fileStamp($0) } ?? "0"
                )
            )
        }
        return favorites
    }

    private static func pageStamp(engine: String, isPrivate: Bool, favorites: [PageLink]) -> String {
        var parts = [engine, isPrivate ? "p" : "n"]
        for link in favorites {
            parts.append("f|\(link.url)|\(link.title)|\(link.stamp)")
        }
        return parts.joined(separator: "\n")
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
        return "<section class=\"tiles\" aria-label=\"Favorites\">\(tiles)</section>"
    }

    private static func tileHTML(_ link: PageLink, staged: Set<String>) -> String {
        let tip = escape(link.title) + "&#10;" + escape(link.url)
        return "<button type=\"button\" class=\"tile\" data-go=\"\(escape(link.url))\" title=\"\(tip)\">\(glyphHTML(link, staged: staged))<span class=\"name\">\(escape(link.title))</span></button>"
    }

    private static func glyphHTML(_ link: PageLink, staged: Set<String>) -> String {
        if let name = link.iconName, staged.contains(name) {
            return "<span class=\"glyph\"><img src=\"icons/\(name).png\" alt=\"\" draggable=\"false\"></span>"
        }
        return "<span class=\"glyph mono\" style=\"background:\(link.color)\">\(escape(link.letter))</span>"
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
    --bg: #ffffff;
    --fg: #202124;
    --muted: #5f6368;
    --field: #ffffff;
    --field-hover: #ffffff;
    --field-focus: #ffffff;
    --icon: #9aa0a6;
    --placeholder: #80868b;
    --chip: #f1f3f4;
    --chip-hover: #e8eaed;
    --chip-press: #dadce0;
    --accent: #0c8f8a;
    --shadow: 0 1px 6px rgba(32, 33, 36, 0.28);
    --shadow-hover: 0 1px 6px rgba(32, 33, 36, 0.28), 0 2px 8px rgba(32, 33, 36, 0.12);
    --shadow-focus: 0 1px 6px rgba(32, 33, 36, 0.28), 0 2px 8px rgba(32, 33, 36, 0.16);
  }

  @media (prefers-color-scheme: dark) {
    :root {
      --bg: #202124;
      --fg: #e8eaed;
      --muted: #9aa0a6;
      --field: #303134;
      --field-hover: #3c4043;
      --field-focus: #3c4043;
      --icon: #9aa0a6;
      --placeholder: #9aa0a6;
      --accent: #7ee0db;
      --shadow: none;
      --shadow-hover: none;
      --shadow-focus: none;
    }
  }

  * { box-sizing: border-box; }

  html {
    min-height: 100%;
    background: var(--bg);
  }

  body {
    min-height: 100vh;
    min-height: 100dvh;
    margin: 0;
    color: var(--fg);
    background: var(--bg);
    font: 13px/1.4 -apple-system, BlinkMacSystemFont, "SF Pro Text", "Segoe UI", sans-serif;
    -webkit-font-smoothing: antialiased;
  }

  /* On <html> so the canvas behind the page matches, including overscroll. */
  html.private {
    color-scheme: dark;
    --bg: #202124;
    --fg: #e8eaed;
    --muted: #9aa0a6;
    --field: #303134;
    --field-hover: #3c4043;
    --field-focus: #3c4043;
    --icon: #9aa0a6;
    --placeholder: #9aa0a6;
    --accent: #7ee0db;
    --shadow: none;
    --shadow-hover: none;
    --shadow-focus: none;
  }

  main {
    min-height: 100vh;
    min-height: 100dvh;
    display: flex;
    align-items: center;
    justify-content: safe center;
    padding: 48px 16px 14vh;
  }

  .column {
    width: min(640px, 100%);
    display: flex;
    flex-direction: column;
    align-items: center;
  }

  .hero {
    position: relative;
    display: flex;
    flex-direction: column;
    align-items: center;
    margin-bottom: 24px;
    user-select: none;
    -webkit-user-select: none;
  }

  .mark-wrap {
    display: grid;
    width: min(120px, 32vw);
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

  .mark.light { display: none; }

  @media (prefers-color-scheme: light) {
    .mark.dark { display: none; }
    .mark.light { display: block; }
  }

  html.private .mark.dark { display: block; }
  html.private .mark.light { display: none; }

  h1 {
    position: absolute;
    width: 1px;
    height: 1px;
    margin: -1px;
    padding: 0;
    overflow: hidden;
    clip: rect(0 0 0 0);
    clip-path: inset(50%);
    white-space: nowrap;
    border: 0;
  }

  .meta {
    display: none;
    flex-direction: column;
    align-items: center;
    gap: 6px;
    margin: 18px 0 4px;
    text-align: center;
  }

  html.private .meta { display: flex; }

  .meta-title {
    font-size: 22px;
    font-weight: 400;
    letter-spacing: 0;
    line-height: 1.2;
    color: var(--fg);
  }

  .meta-note {
    font-size: 13px;
    line-height: 1.4;
    color: var(--muted);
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
    left: 16px;
    top: 50%;
    width: 20px;
    height: 20px;
    margin-top: -10px;
    color: var(--icon);
    pointer-events: none;
  }

  input {
    appearance: none;
    -webkit-appearance: none;
    width: 100%;
    height: 48px;
    margin: 0;
    padding: 0 20px 0 48px;
    border: 0;
    border-radius: 24px;
    background: var(--field);
    box-shadow: var(--shadow);
    color: var(--fg);
    font: 16px/1.2 -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
    letter-spacing: normal;
    outline: none;
    caret-color: var(--accent);
    transition: background-color 0.12s ease, box-shadow 0.12s ease;
  }

  input::placeholder { color: var(--placeholder); }

  input:hover {
    background: var(--field-hover);
    box-shadow: var(--shadow-hover);
  }

  input:focus,
  input:focus:hover {
    background: var(--field-focus);
    box-shadow: var(--shadow-focus);
  }

  ::selection { background: color-mix(in srgb, var(--accent) 32%, transparent); }

  .below {
    width: 100%;
    margin-top: 32px;
  }

  .below:not(:has(> :not([hidden]))) { display: none; }

  .tiles {
    display: grid;
    grid-template-columns: repeat(auto-fit, minmax(72px, 80px));
    justify-content: center;
    width: 100%;
    row-gap: 12px;
  }

  button {
    appearance: none;
    -webkit-appearance: none;
    font: inherit;
    color: inherit;
    cursor: default;
  }

  .tile {
    width: 100%;
    min-width: 0;
    display: flex;
    flex-direction: column;
    align-items: center;
    gap: 8px;
    margin: 0;
    padding: 4px 4px 0;
    border: 0;
    border-radius: 8px;
    background: transparent;
    text-align: center;
    user-select: none;
    -webkit-user-select: none;
  }

  .name {
    display: block;
    width: 100%;
    font-size: 12px;
    font-weight: 400;
    line-height: 16px;
    letter-spacing: 0;
    color: var(--fg);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }

  .glyph {
    width: 48px;
    height: 48px;
    border-radius: 50%;
    border: 0;
    /* Light plate in both appearances so a black favicon stays visible. */
    background: var(--chip);
    display: flex;
    align-items: center;
    justify-content: center;
    flex: none;
    line-height: 1;
    overflow: hidden;
    transition: background-color 0.12s ease;
  }

  .tile:hover .glyph:not(.mono) { background: var(--chip-hover); }
  .tile:active .glyph:not(.mono) { background: var(--chip-press); }
  .tile:active .glyph.mono { filter: brightness(0.92); }

  .glyph img {
    width: 24px;
    height: 24px;
    object-fit: contain;
    pointer-events: none;
    -webkit-user-drag: none;
  }

  .glyph.mono {
    color: #fff;
    font-size: 20px;
    font-weight: 500;
    letter-spacing: 0;
  }

  .tile:focus-visible {
    outline: none;
  }

  .tile:focus-visible .glyph {
    outline: 2px solid var(--accent);
    outline-offset: 3px;
  }

  @media (max-height: 700px) {
    main { padding-top: 28px; padding-bottom: 28px; align-items: flex-start; }
    .hero { margin-bottom: 18px; }
    .mark-wrap { width: min(96px, 28vw); }
    .meta { margin-top: 12px; }
    .meta-title { font-size: 18px; }
    .below { margin-top: 22px; }
  }

  @media (prefers-reduced-motion: reduce) {
    .glyph, input { transition: none; }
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
        <span class="meta-title">Private</span>
        <span class="meta-note">Not saved to history</span>
      </p>
    </header>
    <form id="go" role="search" aria-label="Search">
      <label class="field">
        <svg class="glass" viewBox="0 0 24 24" aria-hidden="true">
          <circle cx="10.5" cy="10.5" r="6.25" fill="none" stroke="currentColor" stroke-width="2"/>
          <path d="M15.2 15.2 L20 20" fill="none" stroke="currentColor" stroke-width="2" stroke-linecap="round"/>
        </svg>
        <input id="q" type="text" autocomplete="off" autocorrect="off" autocapitalize="off" spellcheck="false" placeholder="Search {{ENGINE}} or type a URL" aria-label="Search {{ENGINE}} or type a URL">
      </label>
    </form>
    <div class="below">{{FAVORITES}}</div>
  </div>
</main>
<script>
  (function () {
    var field = document.getElementById("q");
    var form = document.getElementById("go");
    var tabPrefix = "{{TAB_PREFIX}}";

    function post(message) {
      if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.dormouse) {
        window.webkit.messageHandlers.dormouse.postMessage(message);
      }
    }

    function openTarget(raw, newTab) {
      var value = (raw || "").trim();
      if (!value) return;
      post(newTab ? (tabPrefix + value) : value);
    }

    field.addEventListener("keydown", function (event) {
      if (event.key === "Escape") {
        if (!field.value) return;
        field.value = "";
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
