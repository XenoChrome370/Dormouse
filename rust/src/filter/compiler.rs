//! Emit Safari / WebKit Content Blocker JSON from parsed Adblock filters.
//!
//! Format reference:
//! https://developer.apple.com/documentation/safariservices/creating_a_content_blocker
//!
//! WebKit hard-caps compiled rule lists (~50k rules on recent macOS). We keep a
//! configurable budget and prefer network blocks over cosmetics when trimming.

use serde::Serialize;
use serde_json::{json, Value};

use super::parser::{parse_line, FilterKind, ParsedFilter};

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
        let mut stats = CompileStats::default();
        let mut rules: Vec<Value> = Vec::new();

        // Pass 1: network rules (highest impact, engine-side blocking).
        for line in filter_text.lines() {
            stats.lines_seen += 1;
            let Some(parsed) = parse_line(line) else {
                stats.skipped += 1;
                continue;
            };
            if parsed.kind == FilterKind::ElementHide {
                continue;
            }
            if rules.len() >= self.budget {
                stats.truncated = true;
                break;
            }
            if let Some(rule) = network_rule_json(&parsed) {
                rules.push(rule);
                stats.network_rules += 1;
            } else {
                stats.skipped += 1;
            }
        }

        // Pass 2: cosmetic css rules into remaining budget.
        if rules.len() < self.budget {
            for line in filter_text.lines() {
                let Some(parsed) = parse_line(line) else {
                    continue;
                };
                if parsed.kind != FilterKind::ElementHide {
                    continue;
                }
                if rules.len() >= self.budget {
                    stats.truncated = true;
                    break;
                }
                if let Some(rule) = cosmetic_rule_json(&parsed) {
                    rules.push(rule);
                    stats.cosmetic_rules += 1;
                } else {
                    stats.skipped += 1;
                }
            }
        }

        let json = serde_json::to_string(&rules).unwrap_or_else(|_| "[]".to_string());
        (json, stats)
    }

    /// Build a single CSS stylesheet of element-hiding rules for document-start injection.
    /// Domain-specific selectors are wrapped in `@-moz-document`–style comments and
    /// emitted as plain selectors; the Swift layer scopes injection per-host.
    pub fn compile_cosmetic_css(&self, filter_text: &str) -> (String, Vec<CosmeticEntry>) {
        let mut generic = Vec::new();
        let mut entries = Vec::new();

        for line in filter_text.lines() {
            let Some(parsed) = parse_line(line) else {
                continue;
            };
            if parsed.kind != FilterKind::ElementHide {
                continue;
            }
            let Some(selector) = parsed.selector.clone() else {
                continue;
            };
            if parsed.if_domain.is_empty() {
                generic.push(selector);
            } else {
                entries.push(CosmeticEntry {
                    domains: parsed.if_domain,
                    unless_domains: parsed.unless_domain,
                    selector,
                });
            }
        }

        let mut css = String::from("/* dormouse cosmetic filters */\n");
        if !generic.is_empty() {
            // Chunk to avoid enormous selectors.
            for chunk in generic.chunks(50) {
                css.push_str(&chunk.join(",\n"));
                css.push_str(" { display: none !important; }\n");
            }
        }

        (css, entries)
    }
}

#[derive(Debug, Clone, Serialize)]
pub struct CosmeticEntry {
    pub domains: Vec<String>,
    pub unless_domains: Vec<String>,
    pub selector: String,
}

/// Public helper used by FFI.
pub fn compile_content_rules(filter_text: &str) -> Result<String, String> {
    let compiler = ContentRuleCompiler::default();
    let (json, stats) = compiler.compile(filter_text);
    if stats.network_rules == 0 && stats.cosmetic_rules == 0 {
        // Empty input is valid — return empty array.
        return Ok(json);
    }
    Ok(json)
}

/// Public helper used by FFI — returns CSS for generic cosmetics only.
/// Domain-scoped cosmetics are applied via content-rule `css-display-none`.
pub fn compile_cosmetic_css(filter_text: &str) -> Result<String, String> {
    let compiler = ContentRuleCompiler::default();
    let (css, _) = compiler.compile_cosmetic_css(filter_text);
    Ok(css)
}

fn network_rule_json(f: &ParsedFilter) -> Option<Value> {
    if f.url_pattern.is_empty() {
        return None;
    }

    let mut trigger = json!({
        "url-filter": f.url_pattern,
    });

    if !f.resource_types.is_empty() {
        trigger["resource-type"] = Value::Array(
            f.resource_types
                .iter()
                .map(|t| Value::String(t.clone()))
                .collect(),
        );
    }

    match f.load_type_third_party {
        Some(true) => trigger["load-type"] = json!(["third-party"]),
        Some(false) => trigger["load-type"] = json!(["first-party"]),
        None => {}
    }

    if !f.if_domain.is_empty() {
        trigger["if-domain"] = Value::Array(
            f.if_domain
                .iter()
                .map(|d| Value::String(normalize_domain(d)))
                .collect(),
        );
    }
    if !f.unless_domain.is_empty() {
        trigger["unless-domain"] = Value::Array(
            f.unless_domain
                .iter()
                .map(|d| Value::String(normalize_domain(d)))
                .collect(),
        );
    }

    let action_type = match f.kind {
        FilterKind::NetworkBlock => "block",
        FilterKind::NetworkAllow => "ignore-previous-rules",
        FilterKind::ElementHide => return None,
    };

    Some(json!({
        "trigger": trigger,
        "action": { "type": action_type }
    }))
}

fn cosmetic_rule_json(f: &ParsedFilter) -> Option<Value> {
    let selector = f.selector.as_ref()?;
    if selector.is_empty() {
        return None;
    }

    let mut trigger = json!({
        "url-filter": ".*",
    });

    if !f.if_domain.is_empty() {
        trigger["if-domain"] = Value::Array(
            f.if_domain
                .iter()
                .map(|d| Value::String(normalize_domain(d)))
                .collect(),
        );
    }
    if !f.unless_domain.is_empty() {
        trigger["unless-domain"] = Value::Array(
            f.unless_domain
                .iter()
                .map(|d| Value::String(normalize_domain(d)))
                .collect(),
        );
    }

    Some(json!({
        "trigger": trigger,
        "action": {
            "type": "css-display-none",
            "selector": selector
        }
    }))
}

/// WebKit `if-domain` entries are hostname with optional leading `*`.
fn normalize_domain(d: &str) -> String {
    let d = d.trim().trim_start_matches('.');
    if d.starts_with('*') {
        d.to_string()
    } else {
        format!("*{d}")
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn compiles_basic_block() {
        let (json, stats) = ContentRuleCompiler::default()
            .compile("||ads.example.com^$third-party\n! comment\nexample.com##.ad\n");
        assert!(stats.network_rules >= 1);
        assert!(stats.cosmetic_rules >= 1);
        let v: Value = serde_json::from_str(&json).unwrap();
        assert!(v.as_array().unwrap().len() >= 2);
    }
}
