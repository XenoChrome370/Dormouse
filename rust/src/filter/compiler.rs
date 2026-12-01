//! Emit Safari / WebKit Content Blocker JSON from parsed Adblock filters.
//!
//! Format reference:
//! https://developer.apple.com/documentation/safariservices/creating_a_content_blocker
//!
//! WebKit hard-caps compiled rule lists (~50k rules on recent macOS). We keep a
//! configurable budget and prefer network blocks over cosmetics when trimming.
//!
//! JSON is written straight into one buffer. The common EasyList shape
//! (`||host^` plus a few options) never builds an intermediate rule object.

use std::collections::HashSet;

use super::parser::{
    classify_line, has_positive_domain, map_resource_type, parse_line, FilterKind, LineClass,
    ParsedFilter,
};

/// Default WebKit-friendly rule budget (network + cosmetic css rules).
pub const DEFAULT_RULE_BUDGET: usize = 45_000;

#[derive(Debug, Default)]
pub struct CompileStats {
    pub lines_seen: usize,
    pub network_rules: usize,
    pub cosmetic_rules: usize,
    pub skipped: usize,
    pub truncated: bool,
}

#[derive(Debug)]
pub struct ContentRuleCompiler {
    budget: usize,
}

/// JSON for `WKContentRuleList` plus generic cosmetic CSS, produced in one scan.
pub struct CompiledFilters {
    pub json: String,
    pub css: String,
}

impl Default for ContentRuleCompiler {
    fn default() -> Self {
        Self {
            budget: DEFAULT_RULE_BUDGET,
        }
    }
}

impl ContentRuleCompiler {
    pub fn new(budget: usize) -> Self {
        Self { budget }
    }

    /// Compile filter list text into a JSON array string for `WKContentRuleListStore`.
    pub fn compile(&self, filter_text: &str) -> (String, CompileStats) {
        let (json, _, stats) = self.compile_pair(filter_text);
        (json, stats)
    }

    /// One pass over `filter_text`: network JSON first, then cosmetic content
    /// rules if budget remains, plus generic `##` CSS for document-start injection.
    pub fn compile_pair(&self, filter_text: &str) -> (String, String, CompileStats) {
        let mut stats = CompileStats::default();
        let mut json = String::with_capacity(
            filter_text
                .len()
                .min(self.budget.saturating_mul(160))
                .max(2),
        );
        json.push('[');
        let mut first = true;

        let mut generic: Vec<&str> = Vec::new();
        let mut seen_generic: HashSet<&str> = HashSet::new();
        // Byte spans of cosmetic lines, kept only while network rules still fit.
        // A second walk emits them after every network rule so block rules stay
        // ahead of `ignore-previous-rules` / cosmetic actions.
        let mut cosmetic_spans: Vec<(u32, u32)> = Vec::new();

        let bytes = filter_text.as_bytes();
        let mut i = 0;
        while i < bytes.len() {
            let start = i;
            while i < bytes.len() && bytes[i] != b'\n' {
                i += 1;
            }
            let mut end = i;
            if end > start && bytes[end - 1] == b'\r' {
                end -= 1;
            }
            if i < bytes.len() {
                i += 1;
            }

            stats.lines_seen += 1;
            let line = filter_text[start..end].trim();
            if line.is_empty() {
                stats.skipped += 1;
                continue;
            }
            let lead = line.as_bytes()[0];
            if lead == b'!' || lead == b'[' {
                stats.skipped += 1;
                continue;
            }

            match classify_line(line) {
                LineClass::Cosmetic { domains, selector } => {
                    if !has_positive_domain(domains) && seen_generic.insert(selector) {
                        generic.push(selector);
                    }
                    if stats.network_rules < self.budget && end <= u32::MAX as usize {
                        cosmetic_spans.push((start as u32, (end - start) as u32));
                    }
                    continue;
                }
                LineClass::Unsupported => {
                    stats.skipped += 1;
                    continue;
                }
                LineClass::Network => {}
            }

            if stats.network_rules >= self.budget {
                stats.truncated = true;
                stats.skipped += 1;
                continue;
            }

            match write_simple_network(line, &mut json, &mut first) {
                SimpleWrite::Written => {
                    stats.network_rules += 1;
                    continue;
                }
                SimpleWrite::Skipped => {
                    stats.skipped += 1;
                    continue;
                }
                SimpleWrite::NotSimple => {}
            }

            let Some(parsed) = parse_line(line) else {
                stats.skipped += 1;
                continue;
            };
            if parsed.kind == FilterKind::ElementHide {
                stats.skipped += 1;
                continue;
            }
            if write_network_rule(&mut json, &mut first, &parsed) {
                stats.network_rules += 1;
            } else {
                stats.skipped += 1;
            }
        }

        if stats.network_rules < self.budget {
            for (span_start, span_len) in cosmetic_spans {
                if stats.network_rules + stats.cosmetic_rules >= self.budget {
                    stats.truncated = true;
                    break;
                }
                let start = span_start as usize;
                let end = start + span_len as usize;
                if end > filter_text.len() {
                    continue;
                }
                let Some(parsed) = parse_line(&filter_text[start..end]) else {
                    stats.skipped += 1;
                    continue;
                };
                if parsed.kind != FilterKind::ElementHide {
                    continue;
                }
                if write_cosmetic_rule(&mut json, &mut first, &parsed) {
                    stats.cosmetic_rules += 1;
                } else {
                    stats.skipped += 1;
                }
            }
        }

        json.push(']');
        (json, build_generic_css(&generic), stats)
    }
}

/// Public helper used by FFI.
pub fn compile_content_rules(filter_text: &str) -> Result<String, String> {
    let (json, _) = ContentRuleCompiler::default().compile(filter_text);
    Ok(json)
}

/// Public helper used by FFI — generic cosmetic CSS for document-start injection.
/// Domain-scoped cosmetics are emitted as content-rule `css-display-none` instead.
pub fn compile_cosmetic_css(filter_text: &str) -> Result<String, String> {
    let (_, css, _) = ContentRuleCompiler::default().compile_pair(filter_text);
    Ok(css)
}

/// Single scan that returns both WKContentRuleList JSON and generic cosmetic CSS.
pub fn compile_filters(filter_text: &str) -> Result<CompiledFilters, String> {
    let (json, css, _) = ContentRuleCompiler::default().compile_pair(filter_text);
    Ok(CompiledFilters { json, css })
}

enum SimpleWrite {
    Written,
    /// Recognized as a rule we deliberately drop (unsupported option).
    Skipped,
    NotSimple,
}

/// `||host^` / `@@||host^$script,third-party` — the bulk of EasyList network rules.
fn write_simple_network(line: &str, out: &mut String, first: &mut bool) -> SimpleWrite {
    let bytes = line.as_bytes();
    let mut i = 0;
    let mut allow = false;
    if bytes.len() >= 2 && bytes[0] == b'@' && bytes[1] == b'@' {
        allow = true;
        i = 2;
    }
    if i + 2 > bytes.len() || bytes[i] != b'|' || bytes[i + 1] != b'|' {
        return SimpleWrite::NotSimple;
    }
    i += 2;
    let host_start = i;
    while i < bytes.len() {
        match bytes[i] {
            b'a'..=b'z' | b'A'..=b'Z' | b'0'..=b'9' | b'.' | b'-' | b'_' | b'%' => i += 1,
            _ => break,
        }
    }
    if i == host_start {
        return SimpleWrite::NotSimple;
    }
    let host = &line[host_start..i];
    if i < bytes.len() && bytes[i] == b'^' {
        i += 1;
    }

    let options = if i == bytes.len() {
        ""
    } else if bytes[i] == b'$' {
        if i + 1 == bytes.len() {
            return SimpleWrite::NotSimple;
        }
        &line[i + 1..]
    } else {
        return SimpleWrite::NotSimple;
    };

    let mut third_party: Option<bool> = None;
    let mut resources: Vec<&'static str> = Vec::new();
    if !options.is_empty() {
        for opt in options.split(',') {
            let opt = opt.trim();
            if opt.is_empty() {
                continue;
            }
            if opt.as_bytes().contains(&b'=') {
                return SimpleWrite::NotSimple;
            }
            let inverted = opt.as_bytes().first() == Some(&b'~');
            let key = opt.trim_start_matches('~');
            match key {
                "third-party" | "3p" => third_party = Some(!inverted),
                "first-party" | "1p" => third_party = Some(inverted),
                "important" | "match-case" | "elemhide" | "generichide" | "genericblock"
                | "badfilter" | "inline-script" | "inline-font" => {}
                "csp" | "rewrite" | "removeparam" | "header" | "permissions" => {
                    return SimpleWrite::Skipped;
                }
                other => match map_resource_type(other) {
                    Some(wk) if !inverted => resources.push(wk),
                    Some(_) => {}
                    None => return SimpleWrite::NotSimple,
                },
            }
        }
    }

    begin_rule(out, first);
    // Regex `^https?://([a-zA-Z0-9-]+\.)*host` with dots escaped, then JSON-escaped.
    out.push_str("{\"trigger\":{\"url-filter\":\"^https?://([a-zA-Z0-9-]+\\\\.)*");
    for b in host.bytes() {
        if b == b'.' {
            out.push_str("\\\\.");
        } else {
            out.push(b as char);
        }
    }
    out.push('"');
    push_resource_types(out, &resources);
    push_load_type(out, third_party);
    let action = if allow {
        "ignore-previous-rules"
    } else {
        "block"
    };
    out.push_str("},\"action\":{\"type\":\"");
    out.push_str(action);
    out.push_str("\"}}");
    SimpleWrite::Written
}

fn write_network_rule(out: &mut String, first: &mut bool, f: &ParsedFilter<'_>) -> bool {
    if f.url_pattern.is_empty() {
        return false;
    }
    let action = match f.kind {
        FilterKind::NetworkBlock => "block",
        FilterKind::NetworkAllow => "ignore-previous-rules",
        FilterKind::ElementHide => return false,
    };

    begin_rule(out, first);
    out.push_str("{\"trigger\":{\"url-filter\":\"");
    push_json_escaped(out, &f.url_pattern);
    out.push('"');
    push_resource_types(out, &f.resource_types);
    push_load_type(out, f.load_type_third_party);
    push_domains(out, "if-domain", &f.if_domain);
    push_domains(out, "unless-domain", &f.unless_domain);
    out.push_str("},\"action\":{\"type\":\"");
    out.push_str(action);
    out.push_str("\"}}");
    true
}

fn write_cosmetic_rule(out: &mut String, first: &mut bool, f: &ParsedFilter<'_>) -> bool {
    let Some(selector) = f.selector else {
        return false;
    };
    if selector.is_empty() {
        return false;
    }

    begin_rule(out, first);
    out.push_str("{\"trigger\":{\"url-filter\":\".*\"");
    push_domains(out, "if-domain", &f.if_domain);
    push_domains(out, "unless-domain", &f.unless_domain);
    out.push_str("},\"action\":{\"type\":\"css-display-none\",\"selector\":\"");
    push_json_escaped(out, selector);
    out.push_str("\"}}");
    true
}

fn begin_rule(out: &mut String, first: &mut bool) {
    if !*first {
        out.push(',');
    }
    *first = false;
}

fn push_resource_types(out: &mut String, types: &[&str]) {
    if types.is_empty() {
        return;
    }
    out.push_str(",\"resource-type\":[");
    for (i, t) in types.iter().enumerate() {
        if i > 0 {
            out.push(',');
        }
        out.push('"');
        out.push_str(t);
        out.push('"');
    }
    out.push(']');
}

fn push_load_type(out: &mut String, third_party: Option<bool>) {
    match third_party {
        Some(true) => out.push_str(",\"load-type\":[\"third-party\"]"),
        Some(false) => out.push_str(",\"load-type\":[\"first-party\"]"),
        None => {}
    }
}

fn push_domains(out: &mut String, key: &str, domains: &[&str]) {
    if domains.is_empty() {
        return;
    }
    out.push_str(",\"");
    out.push_str(key);
    out.push_str("\":[");
    for (i, d) in domains.iter().enumerate() {
        if i > 0 {
            out.push(',');
        }
        out.push('"');
        let trimmed = d.trim().trim_start_matches('.');
        if !trimmed.starts_with('*') {
            out.push('*');
        }
        push_json_escaped(out, trimmed);
        out.push('"');
    }
    out.push(']');
}

fn push_json_escaped(out: &mut String, s: &str) {
    for c in s.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            '\t' => out.push_str("\\t"),
            c if (c as u32) < 0x20 => {
                const HEX: &[u8; 16] = b"0123456789abcdef";
                let n = c as u8;
                out.push_str("\\u00");
                out.push(HEX[(n >> 4) as usize] as char);
                out.push(HEX[(n & 0xf) as usize] as char);
            }
            c => out.push(c),
        }
    }
}

fn build_generic_css(selectors: &[&str]) -> String {
    if selectors.is_empty() {
        return String::from("/* dormouse cosmetic filters */\n");
    }
    let bytes = selectors.iter().map(|s| s.len() + 2).sum::<usize>() + 64;
    let mut css = String::with_capacity(bytes);
    css.push_str("/* dormouse cosmetic filters */\n");
    for chunk in selectors.chunks(50) {
        for (i, sel) in chunk.iter().enumerate() {
            if i > 0 {
                css.push_str(",\n");
            }
            css.push_str(sel);
        }
        css.push_str(" { display: none !important; }\n");
    }
    css
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::Value;

    #[test]
    fn compiles_basic_block() {
        let (json, stats) = ContentRuleCompiler::default().compile(
            "||ads.example.com^$third-party\n! comment\nexample.com##.ad\n",
        );
        assert!(stats.network_rules >= 1);
        assert!(stats.cosmetic_rules >= 1);
        let v: Value = serde_json::from_str(&json).unwrap();
        assert!(v.as_array().unwrap().len() >= 2);
        assert_eq!(v[0]["action"]["type"], "block");
        assert_eq!(v[1]["action"]["type"], "css-display-none");
        assert_eq!(v[1]["trigger"]["if-domain"][0], "*example.com");
    }

    #[test]
    fn simple_rule_matches_general_parser() {
        let line = "||ads.example.com^$third-party,script";
        let parsed = parse_line(line).unwrap();
        let (json, css, stats) = ContentRuleCompiler::default().compile_pair(line);
        assert_eq!(stats.network_rules, 1);
        assert!(css.contains("dormouse cosmetic"));
        let v: Value = serde_json::from_str(&json).unwrap();
        assert_eq!(v[0]["trigger"]["url-filter"], parsed.url_pattern);
        assert_eq!(v[0]["trigger"]["load-type"][0], "third-party");
        assert_eq!(v[0]["trigger"]["resource-type"][0], "script");
        assert_eq!(v[0]["action"]["type"], "block");
    }

    #[test]
    fn allow_and_generic_css() {
        let (json, css, stats) = ContentRuleCompiler::default().compile_pair(
            "@@||cdn.jsdelivr.net^$script\n##.adsbygoogle\n##.adsbygoogle\nexample.com##.promo\n",
        );
        assert_eq!(stats.network_rules, 1);
        assert_eq!(stats.cosmetic_rules, 3);
        let v: Value = serde_json::from_str(&json).unwrap();
        assert_eq!(v[0]["action"]["type"], "ignore-previous-rules");
        assert_eq!(v[0]["trigger"]["resource-type"][0], "script");
        assert!(css.contains(".adsbygoogle"));
        // Duplicate generic selector is emitted once.
        assert_eq!(css.matches(".adsbygoogle").count(), 1);
        assert!(!css.contains(".promo"));
    }

    #[test]
    fn wildcard_rule_round_trips() {
        let line = "||adservice.google.*/";
        let parsed = parse_line(line).unwrap();
        let (json, _, _) = ContentRuleCompiler::default().compile_pair(line);
        let v: Value = serde_json::from_str(&json).unwrap();
        assert_eq!(v[0]["trigger"]["url-filter"], parsed.url_pattern);
    }

    #[test]
    fn escapes_selector_quotes() {
        let (json, css, _) = ContentRuleCompiler::default()
            .compile_pair("##[id^=\"google_ads_\"]\n");
        let v: Value = serde_json::from_str(&json).unwrap();
        assert_eq!(v[0]["action"]["selector"], "[id^=\"google_ads_\"]");
        assert!(css.contains("[id^=\"google_ads_\"]"));
    }

    #[test]
    fn respects_budget() {
        let mut text = String::new();
        for i in 0..10 {
            text.push_str(&format!("||ads{i}.example.com^\n"));
        }
        text.push_str("##.slot\n");
        let (_, _, stats) = ContentRuleCompiler::new(3).compile_pair(&text);
        assert_eq!(stats.network_rules, 3);
        assert_eq!(stats.cosmetic_rules, 0);
        assert!(stats.truncated);
    }

    #[test]
    fn compiles_thousands_of_rules() {
        let mut text = String::with_capacity(8_000 * 48);
        for i in 0..8_000 {
            text.push_str("||ads");
            text.push_str(&i.to_string());
            text.push_str(".example.com^$third-party,script\n");
        }
        for i in 0..2_000 {
            text.push_str("##.ad-slot-");
            text.push_str(&i.to_string());
            text.push('\n');
        }
        let start = std::time::Instant::now();
        let (json, css, stats) = ContentRuleCompiler::new(50_000).compile_pair(&text);
        let elapsed = start.elapsed();
        assert_eq!(stats.network_rules, 8_000);
        assert!(json.starts_with('['));
        assert!(json.ends_with(']'));
        assert!(css.contains(".ad-slot-0"));
        assert!(css.contains(".ad-slot-1999"));
        // Debug builds are looser; this still catches a quadratic regression.
        assert!(
            elapsed.as_millis() < 3_000,
            "compile took {elapsed:?} for 10k lines"
        );
        let v: Value = serde_json::from_str(&json).expect("json");
        assert_eq!(v.as_array().unwrap().len(), 10_000);
    }
}
