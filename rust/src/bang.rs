//! DuckDuckGo-style `!bang` shortcuts for the unified location bar.

use std::collections::HashMap;

use once_cell::sync::Lazy;
use serde::Serialize;

#[derive(Debug, Clone, Serialize)]
pub struct Bang {
    pub trigger: &'static str,
    pub name: &'static str,
    /// `{}` is replaced with a percent-encoded query.
    pub url_template: &'static str,
}

static BANGS: Lazy<HashMap<&'static str, Bang>> = Lazy::new(|| {
    let list = [
        Bang {
            trigger: "g",
            name: "Google",
            url_template: "https://www.google.com/search?q={}",
        },
        Bang {
            trigger: "ddg",
            name: "DuckDuckGo",
            url_template: "https://duckduckgo.com/?q={}",
        },
        Bang {
            trigger: "yt",
            name: "YouTube",
            url_template: "https://www.youtube.com/results?search_query={}",
        },
        Bang {
            trigger: "w",
            name: "Wikipedia",
            url_template: "https://en.wikipedia.org/wiki/Special:Search?search={}",
        },
        Bang {
            trigger: "gh",
            name: "GitHub",
            url_template: "https://github.com/search?q={}",
        },
        Bang {
            trigger: "so",
            name: "Stack Overflow",
            url_template: "https://stackoverflow.com/search?q={}",
        },
        Bang {
            trigger: "r",
            name: "Reddit",
            url_template: "https://www.reddit.com/search/?q={}",
        },
        Bang {
            trigger: "mdn",
            name: "MDN",
            url_template: "https://developer.mozilla.org/en-US/search?q={}",
        },
        Bang {
            trigger: "a",
            name: "Amazon",
            url_template: "https://www.amazon.com/s?k={}",
        },
        Bang {
            trigger: "maps",
            name: "Apple Maps",
            url_template: "https://maps.apple.com/?q={}",
        },
    ];
    list.into_iter().map(|b| (b.trigger, b)).collect()
});

/// Resolve `!trigger rest of query` into a destination URL.
///
/// Returns `Ok(url)` when a bang matched, `Err(())` when the query is not a bang.
pub fn resolve_bang(query: &str) -> Result<String, ()> {
    let trimmed = query.trim();
    if !trimmed.starts_with('!') {
        return Err(());
    }

    let without = &trimmed[1..];
    let (trigger, rest) = match without.split_once(char::is_whitespace) {
        Some((t, r)) => (t.to_ascii_lowercase(), r.trim()),
        None => (without.to_ascii_lowercase(), ""),
    };

    let bang = BANGS.get(trigger.as_str()).ok_or(())?;
    let encoded = urlencoding_lite(rest);
    Ok(bang.url_template.replace("{}", &encoded))
}

/// Minimal percent-encoder (avoids pulling in the `urlencoding` crate).
fn urlencoding_lite(s: &str) -> String {
    let mut out = String::with_capacity(s.len() * 3);
    for b in s.bytes() {
        match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => {
                out.push(b as char);
            }
            b' ' => out.push_str("%20"),
            _ => {
                out.push('%');
                out.push(nibble(b >> 4));
                out.push(nibble(b & 0xf));
            }
        }
    }
    out
}

fn nibble(n: u8) -> char {
    b"0123456789ABCDEF"[n as usize] as char
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn google_bang() {
        let url = resolve_bang("!g rust ownership").unwrap();
        assert_eq!(
            url,
            "https://www.google.com/search?q=rust%20ownership"
        );
    }

    #[test]
    fn no_bang() {
        assert!(resolve_bang("https://example.com").is_err());
    }
}
