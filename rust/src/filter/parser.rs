//! Lightweight Adblock Plus / uBlock Origin filter-line parser.
//!
//! Supports the subset that maps cleanly onto WebKit content blockers:
//! - Network block / allow (`||example.com^`, `@@||…`)
//! - Domain options (`$domain=a.com|~b.com`)
//! - Resource type options (`$script`, `$image`, `$stylesheet`, …)
//! - Third-party / first-party (`$third-party`, `$first-party`)
//! - Element hiding (`example.com##.ad`, `##.ad`)
//!
//! Unsupported advanced uBlock features (scriptlets, `:style()`, procedural
//! cosmetic filters, etc.) are skipped with a counter rather than failing.

use regex::Regex;
use once_cell::sync::Lazy;

static DOMAIN_ANCHOR: Lazy<Regex> =
    Lazy::new(|| Regex::new(r"^\|\|(?P<host>[^/^]+)(?P<rest>.*)").unwrap());

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum FilterKind {
    /// Block matching network requests.
    NetworkBlock,
    /// Allow / exception (`@@` prefix).
    NetworkAllow,
    /// Cosmetic element hiding (`##` / `#?#`).
    ElementHide,
}

#[derive(Debug, Clone)]
pub struct ParsedFilter {
    pub kind: FilterKind,
    /// Host for `||host^…` rules; empty for generic patterns.
    pub domain_anchor: Option<String>,
    /// Raw URL-filter pattern suitable for WebKit `url-filter` (after conversion).
    pub url_pattern: String,
    /// Domains the rule applies to (`domain=` option or cosmetic left-hand side).
    pub if_domain: Vec<String>,
    /// Domains the rule must NOT apply to (`~domain`).
    pub unless_domain: Vec<String>,
    /// WebKit resource-type strings (lowercase). Empty = all types.
    pub resource_types: Vec<String>,
    /// `Some(true)` = third-party only; `Some(false)` = first-party only.
    pub load_type_third_party: Option<bool>,
    /// CSS selector for element-hiding rules.
    pub selector: Option<String>,
    pub is_regex: bool,
}

/// Parse a single filter list line. Returns `None` for comments, empties, and
/// unsupported constructs.
pub fn parse_line(raw: &str) -> Option<ParsedFilter> {
    let line = raw.trim();
    if line.is_empty() || line.starts_with('!') || line.starts_with('[') {
        return None;
    }

    // Cosmetic: `domains##selector` or `##selector`
    if let Some(idx) = find_cosmetic_separator(line) {
        return parse_cosmetic(line, idx);
    }

    let (kind, body) = if let Some(rest) = line.strip_prefix("@@") {
        (FilterKind::NetworkAllow, rest)
    } else {
        (FilterKind::NetworkBlock, line)
    };

    let (pattern_part, options_part) = split_options(body);
    if pattern_part.is_empty() {
        return None;
    }

    // Skip CSP / rewrite / removeparam — no WKContentRuleList equivalent.
    if let Some(opts) = options_part {
        let lower = opts.to_ascii_lowercase();
        if lower.contains("csp=")
            || lower.contains("rewrite=")
            || lower.contains("removeparam")
            || lower.contains("header")
            || lower.contains("permissions=")
        {
            return None;
        }
    }

    let mut filter = ParsedFilter {
        kind,
        domain_anchor: None,
        url_pattern: String::new(),
        if_domain: Vec::new(),
        unless_domain: Vec::new(),
        resource_types: Vec::new(),
        load_type_third_party: None,
        selector: None,
        is_regex: false,
    };

    // `/regex/` style
    if pattern_part.starts_with('/') && pattern_part.ends_with('/') && pattern_part.len() > 2 {
        filter.is_regex = true;
        filter.url_pattern = pattern_part[1..pattern_part.len() - 1].to_string();
    } else if let Some(caps) = DOMAIN_ANCHOR.captures(pattern_part) {
        let host = caps.name("host")?.as_str().to_string();
        let rest = caps.name("rest").map(|m| m.as_str()).unwrap_or("");
        filter.domain_anchor = Some(host.clone());
        filter.url_pattern = abp_to_webkit_regex(&format!("||{host}{rest}"));
    } else {
        filter.url_pattern = abp_to_webkit_regex(pattern_part);
    }

    if filter.url_pattern.is_empty() {
        return None;
    }

    if let Some(opts) = options_part {
        apply_options(&mut filter, opts);
    }

    Some(filter)
}

fn find_cosmetic_separator(line: &str) -> Option<usize> {
    // Prefer `##` over `#?#` (procedural — we skip those later).
    if let Some(i) = line.find("##") {
        // Avoid matching `###` id selectors incorrectly: `##` is the separator.
        return Some(i);
    }
    if let Some(i) = line.find("#?#") {
        return Some(i);
    }
    None
}

fn parse_cosmetic(line: &str, sep: usize) -> Option<ParsedFilter> {
    let (domains_raw, sep_and_rest) = line.split_at(sep);
    // Skip procedural `#?#`
    if sep_and_rest.starts_with("#?#") {
        return None;
    }
    let selector = sep_and_rest.trim_start_matches('#').trim();
    // After `##`, selector starts; trim_start_matches('#') handles `##`.
    let selector = if sep_and_rest.starts_with("##") {
        &sep_and_rest[2..]
    } else {
        selector
    };
    if selector.is_empty() || selector.starts_with('+') {
        // `+js(...)` scriptlets — unsupported in WK content rules.
        return None;
    }

    let mut if_domain = Vec::new();
    let mut unless_domain = Vec::new();
    if !domains_raw.is_empty() {
        for d in domains_raw.split(',') {
            let d = d.trim();
            if d.is_empty() {
                continue;
            }
            if let Some(stripped) = d.strip_prefix('~') {
                unless_domain.push(stripped.to_string());
            } else {
                if_domain.push(d.to_string());
            }
        }
    }

    Some(ParsedFilter {
        kind: FilterKind::ElementHide,
        domain_anchor: None,
        url_pattern: ".*".to_string(),
        if_domain,
        unless_domain,
        resource_types: Vec::new(),
        load_type_third_party: None,
        selector: Some(selector.to_string()),
        is_regex: true,
    })
}

fn split_options(body: &str) -> (&str, Option<&str>) {
    // Options follow the last unescaped `$`.
    if let Some(idx) = body.rfind('$') {
        // Heuristic: if `$` is inside a regex `/...$/` leave it alone — rare.
        let pattern = &body[..idx];
        let options = &body[idx + 1..];
        if options.is_empty() {
            (body, None)
        } else {
            (pattern, Some(options))
        }
    } else {
        (body, None)
    }
}

fn apply_options(filter: &mut ParsedFilter, options: &str) {
    for opt in options.split(',') {
        let opt = opt.trim();
        if opt.is_empty() {
            continue;
        }
        let (key, value) = match opt.split_once('=') {
            Some((k, v)) => (k.trim(), Some(v.trim())),
            None => (opt, None),
        };
        let inverted = key.starts_with('~');
        let key = key.trim_start_matches('~');

        match key {
            "domain" | "from" => {
                if let Some(v) = value {
                    for d in v.split('|') {
                        let d = d.trim();
                        if d.is_empty() {
                            continue;
                        }
                        if let Some(stripped) = d.strip_prefix('~') {
                            filter.unless_domain.push(stripped.to_string());
                        } else {
                            filter.if_domain.push(d.to_string());
                        }
                    }
                }
            }
            "third-party" | "3p" => {
                filter.load_type_third_party = Some(!inverted);
            }
            "first-party" | "1p" => {
                filter.load_type_third_party = Some(inverted);
            }
            "script" | "image" | "stylesheet" | "font" | "media" | "raw" | "document"
            | "popup" | "ping" | "websocket" | "other" | "svgdocument" | "xmlhttprequest"
            | "xhr" | "subdocument" | "object" | "fetch" => {
                if let Some(wk) = map_resource_type(key) {
                    if !inverted {
                        filter.resource_types.push(wk.to_string());
                    }
                    // Inverted resource types are awkward in WK — skip for now.
                }
            }
            "important" | "match-case" | "elemhide" | "generichide" | "genericblock"
            | "badfilter" | "inline-script" | "inline-font" => {
                // No-op / unsupported metadata.
            }
            _ => {}
        }
    }
}

fn map_resource_type(abp: &str) -> Option<&'static str> {
    Some(match abp {
        "script" => "script",
        "image" => "image",
        "stylesheet" => "style-sheet",
        "font" => "font",
        "media" => "media",
        "raw" | "xmlhttprequest" | "xhr" | "fetch" | "ping" | "websocket" | "other" => "raw",
        "document" | "subdocument" | "popup" => "document",
        "svgdocument" => "svg-document",
        "object" => "media",
        _ => return None,
    })
}

/// Convert an Adblock Plus hostname/path pattern into a WebKit `url-filter` regex.
///
/// WebKit expects ICU regexes and automatically anchors are NOT applied — we
/// must encode `||`, `|`, `^`, `*` ourselves.
pub fn abp_to_webkit_regex(pattern: &str) -> String {
    let mut out = String::with_capacity(pattern.len() * 2);
    let bytes = pattern.as_bytes();
    let mut i = 0;

    // Leading `||` → scheme-optional host anchor
    if pattern.starts_with("||") {
        out.push_str("^https?://([^/]*\\.)?");
        i = 2;
    } else if pattern.starts_with('|') && !pattern.starts_with("||") {
        out.push('^');
        i = 1;
    }

    let end_anchor = pattern.ends_with('|') && !pattern.ends_with("||");
    let end = if end_anchor {
        pattern.len() - 1
    } else {
        pattern.len()
    };

    while i < end {
        let c = bytes[i] as char;
        match c {
            '*' => out.push_str(".*"),
            '^' => {
                // Separator: end of string or any non-alphanumeric / non-_ / non-% / non-.-
                out.push_str("([^a-zA-Z0-9_.%-]|$)");
            }
            '.' | '+' | '?' | '(' | ')' | '[' | ']' | '{' | '}' | '|' | '\\' => {
                out.push('\\');
                out.push(c);
            }
            _ => out.push(c),
        }
        i += 1;
    }

    if end_anchor {
        out.push('$');
    }

    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_domain_block() {
        let f = parse_line("||ads.example.com^$third-party").unwrap();
        assert_eq!(f.kind, FilterKind::NetworkBlock);
        assert_eq!(f.domain_anchor.as_deref(), Some("ads.example.com"));
        assert_eq!(f.load_type_third_party, Some(true));
    }

    #[test]
    fn parses_exception() {
        let f = parse_line("@@||cdn.example.com^$script").unwrap();
        assert_eq!(f.kind, FilterKind::NetworkAllow);
        assert!(f.resource_types.contains(&"script".to_string()));
    }

    #[test]
    fn parses_cosmetic() {
        let f = parse_line("example.com##.sponsored").unwrap();
        assert_eq!(f.kind, FilterKind::ElementHide);
        assert_eq!(f.selector.as_deref(), Some(".sponsored"));
        assert_eq!(f.if_domain, vec!["example.com".to_string()]);
    }

    #[test]
    fn skips_comments() {
        assert!(parse_line("! Title: EasyList").is_none());
        assert!(parse_line("").is_none());
    }
}
