# Dormouse

A fast WebKit browser shell for **macOS**. SwiftUI chrome, `WKWebView` for pages, and a built-in ad blocker that runs inside WebKit’s network stack.

The page renderer is WebKit, the same engine as Safari. Dormouse stays faster than Safari and Helium on real pages by doing less around each navigation: no extension content scripts, no cosmetic stylesheet injected at document start, and a compact host blocklist instead of a full filter suite.

## Architecture

```
Dormouse/                 SwiftUI app
├── App/                  Entry, shortcuts, preferences
├── Browser/              Tab manager, WKWebView hosts, split view
├── Chrome/               Location bar, tab bar
└── Privacy/              WKContentRuleList install + basic cookie policy

rust/                     build-time compiler (not linked into the app)
└── src/filter/           EasyList host rules → WebKit content-rule JSON
```

### Ad blocking

`scripts/update-blocklist.sh` downloads EasyList and keeps about 12,000 simple `||host^` network rules, plus the exceptions that cover those hosts. The result is committed at `Dormouse/Resources/Blocker/blocker.json`.

At launch the app installs that JSON once through `WKContentRuleListStore`. Later launches reuse WebKit’s compiled cache. Blocking is a content rule list, not a page script. Turn it off in Settings → Privacy.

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

## Privacy

Private tabs, third-party cookie blocking, and WebKit’s own tracking prevention. The user agent is the system WebKit string, so sites stay on the current Safari code path.
