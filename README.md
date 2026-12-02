# Dormouse

A fast, efficient WebKit browser for **macOS**. SwiftUI chrome, `WKWebView` for pages, and background tabs that stay loaded so switching back does not reload.

The page renderer is WebKit, the same engine as Safari. Dormouse stays quick by keeping each tab's page resident, blocking ads with a content rule list instead of a page script, and keeping the host blocklist compact. A hidden tab is throttled and taken out of the window, so it does not keep a second framebuffer.

## Features

- **Tabs** — top bar or a vertical sidebar, split view with two live panes, private tabs, and reopen closed tabs. Background tabs keep their `WKWebView`, scroll position, and back-forward list.
- **Omnibox** — resolves a typed address to a URL, otherwise searches with Google, Bing, DuckDuckGo, or Startpage. Suggestions come from this launch's session history.
- **Favorites** — ⌘D pins the current page. The bar under the toolbar reorders by drag, folds extra sites into an overflow menu, and is capped at 200 entries.
- **History** — a searchable tab list for the current launch, capped at 400 pages. It is memory-only, private tabs are never recorded, and quitting clears it.
- **Find and zoom** — in-page find with ⌘F/⌘G, plus per-tab zoom.
- **Settings** — search engine and tab layout on General; background-tab unloading, ad blocking status, and history clearing on Performance; a searchable shortcut reference on Shortcuts.

## Architecture

```
Dormouse/                 SwiftUI app
├── App/                  Entry, app state, menu commands, settings, preferences
├── Browser/              Tab manager, WKWebView hosts, split view, start page, session history
├── Chrome/               Tab bar, location bar, favorites bar, find bar, history panel, favicons
├── Engine/               WKWebView configuration + content-rule install
└── Resources/            Bundled blocklist and start-page artwork

rust/                     Build-time compiler (not linked into the app)
├── src/filter/           EasyList host rules → WebKit content-rule JSON
└── src/bin/              compile_blocklist command

scripts/                  Blocklist refresh script
```

### Background tabs

Every tab keeps its `WKWebView`. Switching back is the same page, including scroll position and the back-forward list. Hidden pages are not in the window, so only the visible tab — and both split-view panes — hold a compositor surface. Tabs playing audio or video keep running.

Unloading idle background tabs is off by default. Turn it on in Settings → Performance: the tab you just left stays loaded for a few seconds, then the rest drop their pages. The two most recent unloaded pages still restore scroll position and the back-forward list.

### Favorites and history

Favorites are a JSON file at `Application Support/Dormouse/favorites.json`, so they survive launches and stay separate from the visit log. The start page shows up to eight favorites and five recent pages.

History is a per-launch, in-memory log. It never touches disk and private tabs are excluded. "Clear History…" in Settings → Performance empties it without changing favorites.

### Ad blocking

`scripts/update-blocklist.sh` downloads EasyList and keeps 12,000 simple `||host^` network rules, plus the exceptions that cover those hosts. The result is committed at `Dormouse/Resources/Blocker/blocker.json`.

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
| ⌘⇧C | Copy Current URL |
| ⌘D | Favorite This Page |

### View

| Key | Action |
|-----|--------|
| ⌘+ / ⌘- | Zoom In / Out |
| ⌘0 | Actual Size |
| ⌘⇧S | Toggle Split View |
| ⌘⇧B | Toggle Vertical Tabs |
| ⌘, | Settings |

## Performance

Background tabs stay loaded, and ad blocking is a native content-rule list. The user agent is the system WebKit string, so sites stay on the current Safari code path. Private tabs use an in-memory cookie store and are left out of the session log. Session history is capped and memory-only, so the browser's footprint does not grow across a long session.
