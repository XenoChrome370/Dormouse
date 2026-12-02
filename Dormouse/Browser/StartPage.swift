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
    --bg: #ffffff;
    --fg: #202124;
    --muted: rgba(60, 64, 67, 0.72);
    --faint: rgba(95, 99, 104, 0.88);
    --field: #ffffff;
    --stroke: rgba(223, 225, 229, 1);
    --accent: #1a73e8;
    --accent-ring: rgba(26, 115, 232, 0.18);
    --key-bg: #f1f3f4;
    --key-stroke: rgba(218, 220, 224, 1);
    --key-shadow: transparent;
    --mark-shadow: drop-shadow(0 10px 24px rgba(32, 33, 36, 0.10));
    --field-shadow: 0 1px 6px rgba(32, 33, 36, 0.12);
    --pill: #5f6368;
    --pill-bg: rgba(232, 234, 237, 0.9);
    --pill-stroke: rgba(218, 220, 224, 1);
  }

  @media (prefers-color-scheme: dark) {
    :root {
      --bg: #202124;
      --fg: #e8eaed;
      --muted: rgba(232, 234, 237, 0.64);
      --faint: rgba(154, 160, 166, 0.95);
      --field: #303134;
      --stroke: #5f6368;
      --accent: #8ab4f8;
      --accent-ring: rgba(138, 180, 248, 0.22);
      --key-bg: #303134;
      --key-stroke: #5f6368;
      --key-shadow: transparent;
      --mark-shadow: drop-shadow(0 14px 28px rgba(0, 0, 0, 0.35));
      --field-shadow: 0 1px 6px rgba(0, 0, 0, 0.35);
      --pill: #9aa0a6;
      --pill-bg: rgba(60, 64, 67, 0.9);
      --pill-stroke: #5f6368;
    }
  }

  * { box-sizing: border-box; }

  html, body {
    height: 100%;
    margin: 0;
    overflow: hidden;
    background: var(--bg);
    color: var(--fg);
    font: 14px/1.4 -apple-system, BlinkMacSystemFont, "SF Pro Text", "Segoe UI", sans-serif;
    -webkit-font-smoothing: antialiased;
  }

  body.private { --bg: #f8f9fa; }
  @media (prefers-color-scheme: dark) {
    body.private { --bg: #292a2d; }
  }

  main {
    position: relative;
    min-height: 100%;
    display: flex;
    flex-direction: column;
    align-items: center;
    justify-content: center;
    padding: 28px 28px 9vh;
  }

  .mark {
    width: min(188px, 46vw);
    height: auto;
    filter: var(--mark-shadow);
    user-select: none;
    -webkit-user-drag: none;
  }

  .mark.light { display: none; }

  @media (prefers-color-scheme: light) {
    .mark.dark { display: none; }
    .mark.light { display: block; }
  }

  h1 {
    margin: 18px 0 0;
    font-size: 26px;
    font-weight: 500;
    letter-spacing: -0.02em;
    line-height: 1.1;
  }

  .meta {
    margin: 8px 0 0;
    min-height: 22px;
    display: flex;
    flex-wrap: wrap;
    justify-content: center;
    align-items: center;
    gap: 10px;
    color: var(--muted);
    font-size: 13px;
    font-weight: 450;
    letter-spacing: -0.01em;
  }

  .pill {
    display: none;
    align-items: center;
    gap: 6px;
    padding: 3px 9px 3px 8px;
    border-radius: 999px;
    border: 1px solid var(--pill-stroke);
    background: var(--pill-bg);
    color: var(--pill);
    font-size: 11px;
    font-weight: 600;
    letter-spacing: 0.02em;
  }

  .pill i {
    width: 6px;
    height: 6px;
    border-radius: 50%;
    background: currentColor;
    display: block;
  }

  body.private .pill { display: inline-flex; }

  form {
    width: min(584px, 100%);
    margin-top: 28px;
  }

  .field {
    position: relative;
    display: block;
  }

  .field svg {
    position: absolute;
    left: 16px;
    top: 50%;
    transform: translateY(-50%);
    color: var(--faint);
    pointer-events: none;
  }

  .field:focus-within svg { color: var(--accent); }

  input {
    width: 100%;
    height: 46px;
    margin: 0;
    padding: 0 18px 0 48px;
    border-radius: 24px;
    border: 1px solid var(--stroke);
    background: var(--field);
    color: var(--fg);
    font: 16px/1.2 -apple-system, BlinkMacSystemFont, "SF Pro Text", sans-serif;
    letter-spacing: -0.011em;
    outline: none;
    caret-color: var(--accent);
    box-shadow: var(--field-shadow);
    transition: border-color 0.15s ease, box-shadow 0.15s ease, background 0.15s ease;
  }

  input::placeholder { color: var(--faint); }

  input:hover {
    border-color: color-mix(in srgb, var(--fg) 12%, var(--stroke));
    box-shadow: 0 1px 8px rgba(32, 33, 36, 0.18);
  }

  input:focus {
    border-color: transparent;
    box-shadow: 0 1px 8px rgba(32, 33, 36, 0.22), 0 0 0 1px var(--accent-ring);
  }

  .hints {
    display: flex;
    flex-wrap: wrap;
    justify-content: center;
    gap: 8px 22px;
    margin: 18px 0 0;
    padding: 0;
    list-style: none;
    color: var(--muted);
    font-size: 12.5px;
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
    padding: 3px 6px 2px;
    border-radius: 5px;
    border: 1px solid var(--key-stroke);
    background: var(--key-bg);
    box-shadow: 0 1px 0 var(--key-shadow);
  }

  ::selection { background: var(--accent-ring); }

  .shortcuts:not([hidden]) {
    display: flex;
    flex-wrap: wrap;
    justify-content: center;
    gap: 4px;
    width: min(640px, 100%);
    margin: 22px 0 0;
    padding: 0;
  }

  body.private .shortcuts { display: none !important; }

  .shortcut {
    position: relative;
    width: 92px;
    margin: 0;
    padding: 8px 6px 10px;
    border: 0;
    border-radius: 12px;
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
    width: 48px;
    height: 48px;
    margin: 0 auto;
    border-radius: 50%;
    display: flex;
    align-items: center;
    justify-content: center;
    background: var(--key-bg);
    border: 1px solid var(--key-stroke);
    font: 600 18px/1 -apple-system, BlinkMacSystemFont, sans-serif;
  }

  .shortcut .label {
    display: block;
    margin-top: 8px;
    font-size: 12px;
    font-weight: 450;
    color: var(--muted);
    white-space: nowrap;
    overflow: hidden;
    text-overflow: ellipsis;
  }

  .shortcut .tools {
    position: absolute;
    top: 4px;
    right: 4px;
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
    background: var(--field);
    color: var(--fg);
    box-shadow: 0 0 0 1px var(--stroke);
    font: 600 12px/18px -apple-system, BlinkMacSystemFont, sans-serif;
    cursor: pointer;
  }

  .mark, h1, .meta, form, .shortcuts, .hints {
    animation: rise 420ms cubic-bezier(0.22, 1, 0.36, 1) both;
  }
  h1 { animation-delay: 40ms; }
  .meta { animation-delay: 80ms; }
  form { animation-delay: 110ms; }
  .shortcuts { animation-delay: 140ms; }
  .hints { animation-delay: 180ms; }

  @keyframes rise {
    from { opacity: 0; transform: translateY(10px); }
    to { opacity: 1; transform: none; }
  }

  @media (max-height: 560px) {
    html, body { overflow: auto; }
    main { padding: 36px 28px 24px; justify-content: flex-start; }
    .mark { width: min(132px, 40vw); }
    h1 { font-size: 22px; margin-top: 12px; }
    form { margin-top: 16px; }
  }

  @media (prefers-reduced-motion: reduce) {
    input { transition: none; }
    .mark, h1, .meta, form, .shortcuts, .hints { animation: none; }
  }
</style>
</head>
<body class="{{BODY_CLASS}}">
<main>
  <img class="mark dark" src="mark-dark.png" alt="" draggable="false">
  <img class="mark light" src="mark-light.png" alt="" draggable="false">
  <h1>Dormouse</h1>
  <p class="meta">
    <span id="when"></span>
    <span class="pill"><i></i>Private</span>
  </p>
  <form id="go" role="search">
    <label class="field">
      <svg width="16" height="16" viewBox="0 0 16 16" aria-hidden="true">
        <circle cx="7" cy="7" r="4.25" fill="none" stroke="currentColor" stroke-width="1.6"/>
        <path d="M10.3 10.3 L13.4 13.4" stroke="currentColor" stroke-width="1.6" stroke-linecap="round"/>
      </svg>
      <input id="q" type="text" autocomplete="off" autocorrect="off" autocapitalize="off" spellcheck="false" autofocus placeholder="Search {{ENGINE}} or type a URL">
    </label>
  </form>
  <nav id="shortcuts" class="shortcuts" aria-label="Shortcuts" hidden></nav>
  <ul class="hints">
    <li><kbd>⌘</kbd><kbd>L</kbd> Focus address bar</li>
    <li><kbd>⌘</kbd><kbd>T</kbd> New tab</li>
    <li><kbd>⌘</kbd><kbd>⇧</kbd><kbd>N</kbd> New private tab</li>
  </ul>
</main>
<script>
  (function () {
    function renderWhen() {
      var now = new Date();
      var time = now.toLocaleTimeString([], { hour: "numeric", minute: "2-digit" });
      var date = now.toLocaleDateString([], { weekday: "long", month: "long", day: "numeric" });
      document.getElementById("when").textContent = time + "  ·  " + date;
    }
    renderWhen();
    setInterval(renderWhen, 30000);

    var field = document.getElementById("q");
    try { field.focus(); } catch (e) {}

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
