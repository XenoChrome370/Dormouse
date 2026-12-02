# Dormouse

A fast, efficient WebKit browser for **macOS**. SwiftUI chrome, `WKWebView` for pages, and lazy loading so tabs you are not looking at do not keep a live page in memory.

The page renderer is WebKit, the same engine as Safari. Dormouse stays quick by doing less around each navigation: background tabs unload after a short idle, ad blocking is a content rule list instead of a page script, and the host blocklist stays compact.

## Architecture

```
Dormouse/                 SwiftUI app
├── App/                  Entry, shortcuts, preferences
├── Browser/              Tab manager, WKWebView hosts, split view
├── Chrome/               Location bar, tab bar
└── Engine/               WKWebView configuration + content-rule install

rust/                     build-time compiler (not linked into the app)
└── src/filter/           EasyList host rules → WebKit content-rule JSON
```

### Lazy loading

Only the tab you just left keeps a live page, and only for a few seconds, so switching back is instant. Every other background tab drops its `WKWebView` immediately. The two most recent unloaded pages also keep WebKit’s interaction state (scroll position and the back-forward list). The active tab and both split-view panes stay resident. Tabs playing audio or video are left alone. Turn this off in Settings → Performance.

### Ad blocking

`scripts/update-blocklist.sh` downloads EasyList and keeps about 12,000 simple `||host^` network rules, plus the exceptions that cover those hosts. The result is committed at `Dormouse/Resources/Blocker/blocker.json`.

At launch the app installs that JSON once through `WKContentRuleListStore`. Later launches reuse WebKit’s compiled cache. Blocking is a content rule list, not a page script. Turn it off in Settings → Performance.

A normal build does not need Rust or a network connection. Rust is only for refreshing the list and for `cargo test`.

## Requirements

- macOS 14+
- Xcode 15+
- [XcodeGen](https://github.com/yonaskolb/XcodeGen) (`brew install xcodegen`)
- Rust toolchain, only when refreshing the blocklist or running compiler tests

## Build

```bash
xcodegen generate
open Dormouse.xcodeproj
```

### Refresh the blocklist

```bash
./scripts/update-blocklist.sh
```

### Rust unit tests

```bash
cd rust && cargo test
```

## Shortcuts

| Key | Action |
|-----|--------|
| ⌘T | New Tab |
| ⌘⇧N | New Private Tab |
| ⌘W | Close Tab |
| ⌘L | Focus location bar |
| ⌘⇧S | Toggle split view |
| ⌘[ / ⌘] | Back / Forward |
| ⌘⇧B | Toggle vertical tabs |

## Performance

Lazy-loaded background tabs and a native content-rule blocklist. The user agent is the system WebKit string, so sites stay on the current Safari code path. Private tabs use an in-memory cookie store and are left out of session history.
