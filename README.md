# Dormouse

A lightweight WebKit browser for **macOS**. SwiftUI chrome, `WKWebView` for pages, and background tabs that stay loaded so switching back does not reload.

The page renderer is WebKit, the same engine as Safari. Dormouse stays light by keeping each tab's document resident without a spare content process, blocking ads and trackers in the network stack, and suspending idle hidden tabs so their graphics memory can be released. The user agent stays the system WebKit string.

## Features

- **Tabs** — top bar or a vertical sidebar, split view with two live panes, private tabs, and reopen closed tabs. Background tabs keep their `WKWebView`, scroll position, and back-forward list.
- **Omnibox** — resolves a typed address to a URL, otherwise searches with Google, Bing, DuckDuckGo, or Startpage. Suggestions use local browsing history.
- **History** — searchable, persistent local history, capped at 10,000 pages. Private tabs are never recorded.
- **Bookmarks** — add or remove the active page with the Safari-style star or ⌘D, with a searchable persistent favorites grid. Cards render lazily with text/vector icons only; they do not create WebViews or page thumbnails.
- **Downloads** — native WebKit downloads with progress, cancel, open/reveal, and a searchable downloads list. Files are stored in the user's Downloads folder.
- **Find and zoom** — in-page find with ⌘F/⌘G, plus per-tab zoom.
- **Settings** — search engine and tab layout on General; background-tab unloading, video autoplay, ad blocking status, and history clearing on Performance; a searchable shortcut reference on Shortcuts.

## Architecture

```
Dormouse/                 SwiftUI app
├── App/                  Entry, app state, menu commands, settings, preferences
├── Browser/              Tab manager, WKWebView hosts, split view, start page, history and downloads
├── Chrome/               Tab bar, location bar, find bar, history/download panels, favicons
├── Engine/               WKWebView configuration + content-rule install
└── Resources/            Bundled blocklist and start page (`StartPage/index.html`)

rust/                     Build-time compiler (not linked into the app)
├── src/filter/           EasyList host rules → WebKit content-rule JSON
└── src/bin/              compile_blocklist command

scripts/                  Blocklist refresh script
```

### Background tabs

Every tab keeps its `WKWebView`. Switching back is the same page, including scroll position and the back-forward list. Hidden pages are not in the window. Once a hidden page is idle, WebKit suspends it and releases its graphics surfaces; coming back thaws that process instead of loading the page again. Video does not start until you press play, so an autoplaying clip does not pin those surfaces. Audio still plays. Tabs playing media you started, and pages that are still loading, keep running. Only the visible tab — and both split-view panes — hold a compositor surface.

Unloading idle background tabs is off by default. Turn it on in Settings → Performance: the tab you just left stays loaded for a few seconds, then the rest drop their pages. The two most recent unloaded pages still restore scroll position and the back-forward list.

If macOS warns that memory is low, Dormouse clears WebKit's in-memory resource cache and returns free memory to the system. Open pages stay loaded.

### History

History is saved locally in the app's Application Support directory and is capped at 10,000 pages. Private tabs are excluded. Use "Clear History…" in Settings → Performance to erase it.

### Downloads

WebKit handles downloads and writes files to the user's Downloads folder. The Downloads page (⌘J) tracks progress and completed files across launches; clearing its list does not delete downloaded files.

### Ad blocking

`scripts/update-blocklist.sh` downloads EasyList and EasyPrivacy and keeps the 45,000 highest-value simple `||host^` network rules, plus the exceptions that cover those hosts. The total stays at or under 50,000 rules, which is what WebKit will compile. Cosmetic filters are left out: they run during style resolution on every page and do not stop the download. The result is committed at `Dormouse/Resources/Blocker/blocker.json`.

At launch the app installs that JSON once through `WKContentRuleListStore`. Later launches reuse WebKit's compiled cache, keyed by a content hash and file stamp. Blocking is a content rule list, not a page script. Turn it off in Settings → Performance.

A normal Xcode build does not need Rust or a network connection. Rust is only for refreshing the list and for `cargo test`.

## Requirements

- macOS 14+
- Xcode 15.3+ (Swift 5.10)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`), only when regenerating the project after editing `project.yml`
- Rust toolchain, only when refreshing the blocklist or running compiler tests

## Build

Build and run entirely from Xcode:

1. Open `Dormouse.xcodeproj` in Xcode.
2. Select the **Dormouse** scheme and the **My Mac** destination.
3. Press **⌘R** (Product → Run).

The checked-in `Dormouse.xcodeproj` is generated from `project.yml` and is what you open. If you change `project.yml` — sources, targets, settings, or entitlements — regenerate the project with `xcodegen generate` and reopen it. There is no separate CLI build step.

### Refresh the blocklist

```bash
./scripts/update-blocklist.sh
```

This is a maintenance script, not part of the app build. It downloads EasyList, compiles it with the Rust tool, and rewrites `Dormouse/Resources/Blocker/blocker.json`. Commit the updated JSON.

### Rust unit tests

```bash
cd rust && cargo test
```

## Shortcuts

The same catalog appears in Settings → Shortcuts, where it can be filtered.

### Tabs

| Key | Action |
|-----|--------|
| ⌘T | New Tab |
| ⌘⇧N | New Private Tab |
| ⌘W | Close Tab |
| ⌘⇧W | Close Window |
| ⌘⇧T | Reopen Closed Tab |
| ⌘⇧] / ⌘⇧[ | Next / Previous Tab |
| ⌃Tab / ⌃⇧Tab | Next / Previous Tab |
| ⌘1 … ⌘8 | Jump to Tab 1–8 |
| ⌘9 | Jump to Last Tab |

### Navigation

| Key | Action |
|-----|--------|
| ⌘L | Focus Omnibox |
| ⌘R | Reload |
| ⌘. | Stop Loading |
| ⌘[ / ⌘] | Back / Forward |
| ⌘F | Find in Page |
| ⌘G / ⌘⇧G | Find Next / Previous |
| ⌘Y | History |
| ⌘J | Downloads |
| ⌘D | Add/Remove Bookmark |
| ⌘⇧C | Copy Current URL |

### View

| Key | Action |
|-----|--------|
| ⌘+ / ⌘- | Zoom In / Out |
| ⌘0 | Actual Size |
| ⌘⇧S | Toggle Split View |
| ⌘⇧B | Toggle Vertical Tabs |
| ⌘, | Settings |

## Performance

Dormouse and Safari use the same system WebKit engine, but that alone does not make their page-load times equal: process startup, caches, page content, and network conditions all matter. Native content rules can reduce requests for blocked ads and trackers, and the omnibox does not open speculative connections while you type. These are design choices, not a measured guarantee that Dormouse is faster than Safari. For a basic comparison, use `https://example.com`, `https://www.iana.org/domains/reserved`, and `https://info.cern.ch` on the same Mac with consistent cache state, and compare repeated-run medians. Private tabs use an in-memory cookie store and are excluded from persistent history.
