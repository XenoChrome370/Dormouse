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
//! cosmetic filters, etc.) are skipped rather than failing the whole list.
//!
//! Hot path is allocation-light: domain anchors and options borrow the source
//! line. Only the translated `url-filter` regex is owned, because it is not a
//! substring of the input.

#[derive(Debug, Clone, PartialEq, Eq)]
pub enum FilterKind {
    /// Block matching network requests.
    NetworkBlock,
    /// Allow / exception (`@@` prefix).
    NetworkAllow,
    /// Cosmetic element hiding (`##`).
    ElementHide,
}

#[derive(Debug, Clone)]
pub struct ParsedFilter<'a> {
    pub kind: FilterKind,
    /// Host for `||host^…` rules; empty for generic patterns.
    pub domain_anchor: Option<&'a str>,
    /// URL-filter pattern suitable for WebKit `url-filter` (after conversion).
    pub url_pattern: String,
    /// Domains the rule applies to (`domain=` option or cosmetic left-hand side).
    pub if_domain: Vec<&'a str>,
    /// Domains the rule must NOT apply to (`~domain`).
    pub unless_domain: Vec<&'a str>,
    /// WebKit resource-type strings. Empty = all types.
    pub resource_types: Vec<&'static str>,
    /// `Some(true)` = third-party only; `Some(false)` = first-party only.
    pub load_type_third_party: Option<bool>,
    /// CSS selector for element-hiding rules.
    pub selector: Option<&'a str>,
    pub is_regex: bool,
}

/// A cosmetic `##` rule borrowed from the source line, or a construct we drop.
pub enum LineClass<'a> {
    Network,
    Cosmetic {
        domains: &'a str,
        selector: &'a str,
    },
    Unsupported,
}

/// Classify a trimmed filter line. Network rules are the common case and return
/// after a single scan for `#`.
#[inline]
pub fn classify_line(line: &str) -> LineClass<'_> {
    let bytes = line.as_bytes();
    if !bytes.contains(&b'#') {
        return LineClass::Network;
    }
    if let Some(i) = memchr2(bytes, b'#', b'#') {
        let selector = &line[i + 2..];
        if selector.is_empty() || selector.as_bytes()[0] == b'+' {
            return LineClass::Unsupported;
        }
        return LineClass::Cosmetic {
            domains: &line[..i],
            selector,
        };
    }
    if contains_procedural_marker(bytes) {
        return LineClass::Unsupported;
    }
    LineClass::Network
}

/// Parse a single filter list line. Returns `None` for comments, empties, and
/// unsupported constructs.
pub fn parse_line(raw: &str) -> Option<ParsedFilter<'_>> {
    let line = raw.trim();
    if line.is_empty() {
        return None;
    }
    let first = line.as_bytes()[0];
    if first == b'!' || first == b'[' {
        return None;
    }

    match classify_line(line) {
        LineClass::Cosmetic { domains, selector } => {
            return Some(cosmetic_filter(domains, selector));
        }
        LineClass::Unsupported => return None,
        LineClass::Network => {}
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

    if let Some(opts) = options_part {
        if options_unsupported(opts) {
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

    // `/regex/` style — copied through. WebKit may still reject these later.
    if pattern_part.len() > 2
        && pattern_part.as_bytes()[0] == b'/'
        && pattern_part.as_bytes()[pattern_part.len() - 1] == b'/'
    {
        filter.is_regex = true;
        filter.url_pattern = pattern_part[1..pattern_part.len() - 1].to_string();
    } else {
        filter.domain_anchor = domain_anchor(pattern_part);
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

fn cosmetic_filter<'a>(domains_raw: &'a str, selector: &'a str) -> ParsedFilter<'a> {
    let mut if_domain = Vec::new();
    let mut unless_domain = Vec::new();
    if !domains_raw.is_empty() {
        for d in domains_raw.split(',') {
            let d = d.trim();
            if d.is_empty() {
                continue;
            }
            if let Some(stripped) = d.strip_prefix('~') {
                unless_domain.push(stripped);
            } else {
                if_domain.push(d);
            }
        }
    }

    ParsedFilter {
        kind: FilterKind::ElementHide,
        domain_anchor: None,
        url_pattern: ".*".to_string(),
        if_domain,
        unless_domain,
        resource_types: Vec::new(),
        load_type_third_party: None,
        selector: Some(selector),
        is_regex: true,
    }
}

/// `true` when a cosmetic left-hand side names at least one positive domain.
#[inline]
pub fn has_positive_domain(domains: &str) -> bool {
    if domains.is_empty() {
        return false;
    }
    domains.split(',').any(|d| {
        let d = d.trim();
        !d.is_empty() && !d.starts_with('~')
    })
}

fn split_options(body: &str) -> (&str, Option<&str>) {
    // Options follow the last unescaped `$`.
    if let Some(idx) = body.rfind('$') {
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

fn options_unsupported(opts: &str) -> bool {
    contains_ascii_ignore_case(opts, "csp=")
        || contains_ascii_ignore_case(opts, "rewrite=")
        || contains_ascii_ignore_case(opts, "removeparam")
        || contains_ascii_ignore_case(opts, "header")
        || contains_ascii_ignore_case(opts, "permissions=")
}

fn apply_options<'a>(filter: &mut ParsedFilter<'a>, options: &'a str) {
    for opt in options.split(',') {
        let opt = opt.trim();
        if opt.is_empty() {
            continue;
        }
        let (key_raw, value) = match opt.split_once('=') {
            Some((k, v)) => (k.trim(), Some(v.trim())),
            None => (opt, None),
        };
        let inverted = key_raw.as_bytes().first() == Some(&b'~');
        let key = key_raw.trim_start_matches('~');

        match key {
            "domain" | "from" => {
                if let Some(v) = value {
                    for d in v.split('|') {
                        let d = d.trim();
                        if d.is_empty() {
                            continue;
                        }
                        if let Some(stripped) = d.strip_prefix('~') {
                            filter.unless_domain.push(stripped);
                        } else {
                            filter.if_domain.push(d);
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
                        filter.resource_types.push(wk);
                    }
                }
            }
            "important" | "match-case" | "elemhide" | "generichide" | "genericblock"
            | "badfilter" | "inline-script" | "inline-font" => {}
            _ => {}
        }
    }
}

pub(crate) fn map_resource_type(abp: &str) -> Option<&'static str> {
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

fn domain_anchor(pattern: &str) -> Option<&str> {
    let b = pattern.as_bytes();
    if b.len() < 3 || b[0] != b'|' || b[1] != b'|' {
        return None;
    }
    let mut i = 2;
    while i < b.len() && b[i] != b'/' && b[i] != b'^' {
        i += 1;
    }
    if i == 2 {
        None
    } else {
        Some(&pattern[2..i])
    }
}

/// Convert an Adblock Plus hostname/path pattern into a WebKit `url-filter` regex.
///
/// WebKit content blockers reject disjunctions (`|`), so patterns must stay in a
/// restricted regex subset (no alternation / lookaround / backreferences).
pub fn abp_to_webkit_regex(pattern: &str) -> String {
    let mut out = String::with_capacity(pattern.len().saturating_mul(2).saturating_add(32));
    write_abp_regex(pattern, &mut out);
    out
}

pub(crate) fn write_abp_regex(pattern: &str, out: &mut String) {
    let bytes = pattern.as_bytes();
    let mut i = 0;

    // Leading `||` → http(s) host anchor with optional subdomain prefix.
    // Avoid `|` alternation — WebKit throws "Disjunctions are not supported yet".
    if bytes.len() >= 2 && bytes[0] == b'|' && bytes[1] == b'|' {
        out.push_str("^https?://([a-zA-Z0-9-]+\\.)*");
        i = 2;
    } else if bytes.first() == Some(&b'|') {
        out.push('^');
        i = 1;
    }

    let end_anchor = bytes.last() == Some(&b'|') && !(bytes.len() >= 2 && bytes[bytes.len() - 2] == b'|');
    let end = if end_anchor { bytes.len() - 1 } else { bytes.len() };

    while i < end {
        match bytes[i] {
            b'*' => out.push_str(".*"),
            b'^' => {
                // ABP separator. A single char class — no `|$` disjunction.
                // Trailing separators are omitted; the host/path match is enough.
                if i + 1 < end {
                    out.push_str("[^a-zA-Z0-9_.%-]");
                }
            }
            b'.' | b'+' | b'?' | b'(' | b')' | b'[' | b']' | b'{' | b'}' | b'|' | b'\\' => {
                out.push('\\');
                out.push(bytes[i] as char);
            }
            c => out.push(c as char),
        }
        i += 1;
    }

    if end_anchor {
        out.push('$');
    }
}

/// Index of the first `aa` byte pair. Filters are short; a linear scan beats
/// pulling in the regex crate for one anchored pattern.
#[inline]
fn memchr2(hay: &[u8], a: u8, b: u8) -> Option<usize> {
    if hay.len() < 2 {
        return None;
    }
    let mut i = 0;
    let last = hay.len() - 1;
    while i < last {
        if hay[i] == a && hay[i + 1] == b {
            return Some(i);
        }
        i += 1;
    }
    None
}

fn contains_procedural_marker(bytes: &[u8]) -> bool {
    // `#@#`, `#$#`, `#%#`, `#?#` — no WKContentRuleList equivalent.
    if bytes.len() < 3 {
        return false;
    }
    let mut i = 0;
    let last = bytes.len() - 2;
    while i < last {
        if bytes[i] == b'#'
            && bytes[i + 2] == b'#'
            && matches!(bytes[i + 1], b'@' | b'$' | b'%' | b'?')
        {
            return true;
        }
        i += 1;
    }
    false
}

fn contains_ascii_ignore_case(hay: &str, needle: &str) -> bool {
    let h = hay.as_bytes();
    let n = needle.as_bytes();
    if n.is_empty() || h.len() < n.len() {
        return false;
    }
    let last = h.len() - n.len();
    let mut i = 0;
    while i <= last {
        let mut matched = true;
        let mut j = 0;
        while j < n.len() {
            if h[i + j].to_ascii_lowercase() != n[j] {
                matched = false;
                break;
            }
            j += 1;
        }
        if matched {
            return true;
        }
        i += 1;
    }
    false
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn parses_domain_block() {
        let f = parse_line("||ads.example.com^$third-party").unwrap();
        assert_eq!(f.kind, FilterKind::NetworkBlock);
        assert_eq!(f.domain_anchor, Some("ads.example.com"));
        assert_eq!(f.load_type_third_party, Some(true));
        assert_eq!(
            f.url_pattern,
            "^https?://([a-zA-Z0-9-]+\\.)*ads\\.example\\.com"
        );
    }

    #[test]
    fn parses_exception() {
        let f = parse_line("@@||cdn.example.com^$script").unwrap();
        assert_eq!(f.kind, FilterKind::NetworkAllow);
        assert!(f.resource_types.contains(&"script"));
    }

    #[test]
    fn parses_cosmetic() {
        let f = parse_line("example.com##.sponsored").unwrap();
        assert_eq!(f.kind, FilterKind::ElementHide);
        assert_eq!(f.selector, Some(".sponsored"));
        assert_eq!(f.if_domain, vec!["example.com"]);
    }

    #[test]
    fn skips_comments_and_scriptlets() {
        assert!(parse_line("! Title: EasyList").is_none());
        assert!(parse_line("").is_none());
        assert!(parse_line("##+js(nobab)").is_none());
        assert!(parse_line("example.com#?#.ad:has(.x)").is_none());
    }

    #[test]
    fn wildcard_host_regex() {
        assert_eq!(
            abp_to_webkit_regex("||adservice.google.*/"),
            "^https?://([a-zA-Z0-9-]+\\.)*adservice\\.google\\..*/"
        );
    }
}
