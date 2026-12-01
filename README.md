# Dormouse

Privacy-first, WebKit-based desktop browser shell for **macOS** — SwiftUI front-end, Rust filter/bang core, lazy MV3 extension runtime.

Modeled after Helium’s workflow (minimal chrome, bangs, split view, native blocking) but rendered with **WKWebView** instead of Chromium.

## Architecture

```
Dormouse/                 SwiftUI app
├── App/                  Entry, shortcuts, app state
├── Browser/              Tab manager, WKWebView hosts, split view
├── Chrome/               Location bar, bangs, tab bar
├── Privacy/              WKContentRuleList + ITP defaults
├── Extensions/           LazyExtensionManager (metadata-only at boot)
└── Bridging/             Rust FFI (dormouse_core)

rust/                     dormouse_core staticlib
└── src/filter/           EasyList/uBO → WebKit content-rule JSON
```

### Lazy extensions

1. **Startup** — parse `manifest.json` only; register id / title / icons / permissions / entry points.
2. **Activate** — toolbar click, shortcut, or (opt-in) host match spawns a popup / content-script context.
3. **Teardown** — 60s after idle, destroy the JS context and drop the WKWebView.

No background service workers are started at launch.

### Native ad blocking

Filter lists are compiled in Rust to Safari content-blocker JSON, then installed via `WKContentRuleListStore`. Cosmetic hiding injects CSS at `document-start`. Blocking runs in WebKit’s engine, not a persistent JS interceptor.

## Requirements

- macOS 14+
- Xcode 15+
- Rust toolchain (`rustup`)
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)

## Build

```bash
# 1. Compile Rust core + stage headers/lib for Xcode
./scripts/build-rust.sh

# 2. Generate the Xcode project
xcodegen generate

# 3. Open & run
open Dormouse.xcodeproj
```

Or from Xcode: the **Build Rust dormouse_core** pre-build script runs automatically.

### Rust unit tests

```bash
cd rust && cargo test
```

## Shortcuts

| Key | Action |
|-----|--------|
| ⌘T | New Tab |
| ⌘⇧T | New Private Tab |
| ⌘W | Close Tab |
| ⌘L | Focus location bar |
| ⌘⇧S | Toggle split view |
| ⌘[ / ⌘] | Back / Forward |
| ⌘⇧B | Toggle vertical tabs |

## Bangs

Location bar supports `!g`, `!ddg`, `!yt`, `!w`, `!gh`, `!so`, `!r`, `!mdn`, `!a`, `!maps`.

## Filter lists

Drop full lists into `Dormouse/Resources/Filters/` as:

- `easylist.txt`
- `easyprivacy.txt`
- `ublock-filters.txt`

A sample subset ships as `sample-filters.txt` so the shell boots without downloading lists.

## Status

Scaffold complete for Steps 1–4:

- WKWebView tab bar manager + privacy defaults
- Rust content-rule compiler + Swift `ContentRuleStore`
- `LazyExtensionManager` with on-demand popup / idle reclaim
- Bang location bar, split view, vertical tabs, keyboard commands
