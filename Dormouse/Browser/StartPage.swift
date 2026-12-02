import Foundation
import WebKit

/// New-tab page. Marks ship as PNGs under `Resources/StartPage` and are loaded
/// via `loadFileURL` so each tab's document stays ~7KB instead of embedding
/// ~180KB of base64.
enum StartPage {
    /// Install the start page into `webView` (file URL + relative mark PNGs).
    static func load(into webView: WKWebView, searchEngineName: String, isPrivate: Bool) {
        let file = htmlFileURL(searchEngineName: searchEngineName, isPrivate: isPrivate)
        webView.loadFileURL(file, allowingReadAccessTo: workingDirectory)
    }

    static func isResourceURL(_ url: URL) -> Bool {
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

    private static var stagedEngine: String?
    private static var stagedPrivate = false
    private static var stagedNormal = false

    private static func htmlFileURL(searchEngineName: String, isPrivate: Bool) -> URL {
        if stagedEngine != searchEngineName {
            stagedEngine = searchEngineName
            stagedPrivate = false
            stagedNormal = false
        }
        let name = isPrivate ? "private.html" : "normal.html"
        let file = workingDirectory.appendingPathComponent(name)
        let already = isPrivate ? stagedPrivate : stagedNormal
        if !already || !FileManager.default.fileExists(atPath: file.path) {
            let html = template
                .replacingOccurrences(of: "{{ENGINE}}", with: escape(searchEngineName))
                .replacingOccurrences(of: "{{BODY_CLASS}}", with: isPrivate ? "private" : "")
            try? html.write(to: file, atomically: true, encoding: .utf8)
            if isPrivate { stagedPrivate = true } else { stagedNormal = true }
        }
        return file
    }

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

    private static func escape(_ value: String) -> String {
        value
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }

    private static let template = ##"""
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="utf-8">
<title>New Tab</title>
<style>
  :root {
    color-scheme: light dark;
    --bg: #f5f5f7;
    --fg: #1d1d1f;
    --muted: rgba(60, 60, 67, 0.64);
    --faint: rgba(60, 60, 67, 0.46);
    --field: rgba(0, 0, 0, 0.045);
    --field-focus: #ffffff;
    --accent: #007aff;
    --accent-ring: rgba(0, 122, 255, 0.32);
    --key-bg: rgba(255, 255, 255, 0.72);
    --key-stroke: rgba(0, 0, 0, 0.06);
    --tile: #ffffff;
    --tile-stroke: rgba(0, 0, 0, 0.06);
    --pill: rgba(60, 60, 67, 0.72);
    --pill-bg: rgba(0, 0, 0, 0.05);
  }

  @media (prefers-color-scheme: dark) {
    :root {
      --bg: #1c1c1e;
      --fg: #f5f5f7;
      --muted: rgba(235, 235, 245, 0.6);
      --faint: rgba(235, 235, 245, 0.42);
      --field: rgba(255, 255, 255, 0.08);
      --field-focus: rgba(255, 255, 255, 0.14);
      --accent: #0a84ff;
      --accent-ring: rgba(10, 132, 255, 0.45);
      --key-bg: rgba(255, 255, 255, 0.08);
      --key-stroke: rgba(255, 255, 255, 0.1);
      --tile: rgba(255, 255, 255, 0.08);
      --tile-stroke: rgba(255, 255, 255, 0.08);
      --pill: rgba(235, 235, 245, 0.7);
      --pill-bg: rgba(255, 255, 255, 0.08);
    }
  }

  * { box-sizing: border-box; }

  html, body {
    height: 100%;
    margin: 0;
    background: var(--bg);
    color: var(--fg);
    font: 14px/1.4 -apple-system, BlinkMacSystemFont, "SF Pro Text", "Segoe UI", sans-serif;
    -webkit-font-smoothing: antialiased;
  }

  body.private {
    --bg: #1c1c1e;
    --fg: #f5f5f7;
    --muted: rgba(235, 235, 245, 0.6);
    --faint: rgba(235, 235, 245, 0.42);
    --field: rgba(255, 255, 255, 0.08);
    --field-focus: rgba(255, 255, 255, 0.14);
    --accent: #64b5ff;
    --accent-ring: rgba(100, 181, 255, 0.4);
    --key-bg: rgba(255, 255, 255, 0.08);
    --key-stroke: rgba(255, 255, 255, 0.1);
    --tile: rgba(255, 255, 255, 0.08);
    --tile-stroke: rgba(255, 255, 255, 0.08);
    --pill: rgba(235, 235, 245, 0.78);
    --pill-bg: rgba(255, 255, 255, 0.08);
    color-scheme: dark;
  }

  main {
    min-height: 100%;
    display: flex;
    flex-direction: column;
    align-items: center;
    padding: 11vh 28px 32px;
  }

  .mark {
    width: min(72px, 22vw);
    height: auto;
    user-select: none;
    -webkit-user-drag: none;
  }

  .mark.light { display: none; }

  @media (prefers-color-scheme: light) {
    .mark.dark { display: none; }
    .mark.light { display: block; }
  }

  body.private .mark.dark { display: block; }
  body.private .mark.light { display: none; }

  h1 {
    margin: 10px 0 0;
    font-size: 22px;
    font-weight: 600;
    letter-spacing: -0.022em;
    line-height: 1.1;
  }

  .tagline {
    margin: 6px 0 0;
    color: var(--muted);
    font-size: 13px;
    letter-spacing: -0.011em;
  }

  body.private .tagline { display: none; }

  .meta {
    display: none;
    margin: 8px 0 0;
  }

  body.private .meta { display: flex; }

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
    background: currentColor;
    display: block;
  }

  form {
    width: min(560px, 100%);
    margin-top: 22px;
  }

  .field {
    position: relative;
    display: block;
  }

  .field svg {
    position: absolute;
    left: 12px;
    top: 50%;
    transform: translateY(-50%);
    color: var(--faint);
    pointer-events: none;
  }

  .field:focus-within svg { color: var(--accent); }

  input {
    width: 100%;
    height: 38px;
    margin: 0;
    padding: 0 14px 0 36px;
    border-radius: 10px;
    border: 0;
    background: var(--field);
    color: var(--fg);
    font: 15px/1.2 -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
    letter-spacing: -0.011em;
    outline: none;
    caret-color: var(--accent);
  }

  input::placeholder { color: var(--faint); }

  input:focus {
    background: var(--field-focus);
    box-shadow: 0 0 0 3px var(--accent-ring);
  }

  .hints {
    display: flex;
    flex-wrap: wrap;
    justify-content: center;
    gap: 8px 18px;
    margin: 22px 0 0;
    padding: 0;
    list-style: none;
    color: var(--muted);
    font-size: 12px;
    user-select: none;
  }

  .hints li {
    display: inline-flex;
    align-items: center;
    gap: 6px;
  }

  kbd {
    font: 600 11px/1 -apple-system, BlinkMacSystemFont, sans-serif;
    color: var(--fg);
    padding: 3px 5px 2px;
    border-radius: 5px;
    background: var(--key-bg);
    box-shadow: inset 0 0 0 1px var(--key-stroke);
  }

  ::selection { background: var(--accent-ring); }

  .shortcuts[hidden] { display: none !important; }

  .shortcuts:not([hidden]) {
    display: flex;
    flex-wrap: wrap;
    justify-content: center;
    gap: 2px 0;
    width: min(560px, 100%);
    margin: 26px 0 0;
    padding: 0;
  }

  .shortcuts:not([hidden])::before {
    content: "Favorites";
    flex: 1 0 100%;
    margin: 0 0 8px;
    text-align: center;
    font-size: 13px;
    font-weight: 600;
    letter-spacing: -0.01em;
    color: var(--muted);
  }

  body.private .shortcuts { display: none !important; }

  .shortcut {
    position: relative;
    width: 84px;
    margin: 0;
    padding: 6px 4px 8px;
    border: 0;
    border-radius: 10px;
    background: transparent;
    color: var(--fg);
    cursor: pointer;
    font: inherit;
  }

  .shortcut:hover,
  .shortcut:focus-visible {
    background: color-mix(in srgb, var(--fg) 6%, transparent);
    outline: none;
  }

  .shortcut .glyph {
    width: 52px;
    height: 52px;
    margin: 0 auto;
    border-radius: 12px;
    display: flex;
    align-items: center;
    justify-content: center;
    background: var(--tile);
    box-shadow: inset 0 0 0 1px var(--tile-stroke);
    font: 600 20px/1 -apple-system, BlinkMacSystemFont, sans-serif;
  }

  .shortcut .label {
    display: block;
    margin-top: 6px;
    font-size: 11px;
    font-weight: 500;
    color: var(--muted);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }

  .shortcut .tools {
    position: absolute;
    top: 2px;
    right: 2px;
    display: none;
    gap: 2px;
  }

  .shortcut:hover .tools,
  .shortcut:focus-within .tools { display: flex; }

  .shortcut .tools button {
    width: 18px;
    height: 18px;
    padding: 0;
    border: 0;
    border-radius: 50%;
    background: var(--bg);
    color: var(--fg);
    box-shadow: inset 0 0 0 1px var(--tile-stroke);
    font: 600 12px/18px -apple-system, BlinkMacSystemFont, sans-serif;
    cursor: pointer;
  }

  @media (max-height: 560px) {
    main { padding-top: 28px; }
    .mark { width: 56px; }
    h1 { font-size: 18px; }
    form { margin-top: 14px; }
  }
</style>
</head>
<body class="{{BODY_CLASS}}">
<main>
  <img class="mark dark" src="mark-dark.png" alt="" draggable="false">
  <img class="mark light" src="mark-light.png" alt="" draggable="false">
  <h1>Dormouse</h1>
  <p class="tagline">Background tabs load when you open them.</p>
  <p class="meta">
    <span class="pill"><i></i>Private</span>
  </p>
  <form id="go" role="search">
    <label class="field">
      <svg width="15" height="15" viewBox="0 0 16 16" aria-hidden="true">
        <circle cx="7" cy="7" r="4.25" fill="none" stroke="currentColor" stroke-width="1.6"/>
        <path d="M10.3 10.3 L13.4 13.4" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"/>
      </svg>
      <input id="q" type="text" autocomplete="off" autocorrect="off" autocapitalize="off" spellcheck="false" placeholder="Search or enter website name">
    </label>
  </form>
  <nav id="shortcuts" class="shortcuts" aria-label="Favorites" hidden></nav>
  <ul class="hints">
    <li><kbd>⌘</kbd><kbd>L</kbd> Address field</li>
    <li><kbd>⌘</kbd><kbd>T</kbd> New tab</li>
    <li><kbd>⌘</kbd><kbd>⇧</kbd><kbd>N</kbd> Private tab</li>
  </ul>
</main>
<script>
  (function () {
    var field = document.getElementById("q");

    function post(message) {
      if (window.webkit && window.webkit.messageHandlers && window.webkit.messageHandlers.dormouse) {
        window.webkit.messageHandlers.dormouse.postMessage(message);
      }
    }

    document.getElementById("go").addEventListener("submit", function (event) {
      event.preventDefault();
      var q = field.value.trim();
      if (!q) return;
      post(q);
    });

    window.dormouseRenderShortcuts = function (items) {
      var row = document.getElementById("shortcuts");
      if (!row) return;
      row.replaceChildren();
      if (!items || !items.length) {
        row.hidden = true;
        return;
      }
      row.hidden = false;
      items.forEach(function (item) {
        var tile = document.createElement("button");
        tile.type = "button";
        tile.className = "shortcut";
        tile.title = item.url || "";

        var glyph = document.createElement("div");
        glyph.className = "glyph";
        glyph.textContent = item.monogram || "?";

        var label = document.createElement("span");
        label.className = "label";
        label.textContent = item.title || item.host || item.url || "";

        var tools = document.createElement("div");
        tools.className = "tools";

        if (!item.pinned && item.canPin) {
          var pin = document.createElement("button");
          pin.type = "button";
          pin.textContent = "\u2605";
          pin.title = "Pin";
          pin.addEventListener("click", function (event) {
            event.stopPropagation();
            post("__dormouse_pin__:" + (item.url || ""));
          });
          tools.appendChild(pin);
        }

        var remove = document.createElement("button");
        remove.type = "button";
        remove.textContent = "\u00d7";
        remove.title = item.pinned ? "Unpin" : "Hide";
        remove.addEventListener("click", function (event) {
          event.stopPropagation();
          if (item.pinned) post("__dormouse_unpin__:" + (item.url || ""));
          else post("__dormouse_hide__:" + (item.host || ""));
        });
        tools.appendChild(remove);

        tile.appendChild(glyph);
        tile.appendChild(label);
        tile.appendChild(tools);
        tile.addEventListener("click", function () {
          post("__dormouse_open__:" + (item.url || ""));
        });
        row.appendChild(tile);
      });
    };
  })();
</script>
</body>
</html>
"""##
}
