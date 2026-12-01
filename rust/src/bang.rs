//! DuckDuckGo-style `!bang` shortcuts for the unified location bar.

/// Resolve `!trigger rest of query` into a destination URL.
///
/// Returns `Ok(url)` when a bang matched, `Err(())` when the query is not a bang.
pub fn resolve_bang(query: &str) -> Result<String, ()> {
    let trimmed = query.trim();
    let without = trimmed.strip_prefix('!').ok_or(())?;
    if without.is_empty() {
        return Err(());
    }

    let (trigger, rest) = match without.split_once(char::is_whitespace) {
        Some((t, r)) => (t, r.trim()),
        None => (without, ""),
    };

    let template = bang_template(trigger).ok_or(())?;
    let encoded = urlencoding_lite(rest);
    Ok(template.replacen("{}", &encoded, 1))
}

fn bang_template(trigger: &str) -> Option<&'static str> {
    const BANGS: &[(&str, &str)] = &[
        ("g", "https://www.google.com/search?q={}"),
        ("ddg", "https://duckduckgo.com/?q={}"),
        ("yt", "https://www.youtube.com/results?search_query={}"),
        ("w", "https://en.wikipedia.org/wiki/Special:Search?search={}"),
        ("gh", "https://github.com/search?q={}"),
        ("so", "https://stackoverflow.com/search?q={}"),
        ("r", "https://www.reddit.com/search/?q={}"),
        ("mdn", "https://developer.mozilla.org/en-US/search?q={}"),
        ("a", "https://www.amazon.com/s?k={}"),
        ("maps", "https://maps.apple.com/?q={}"),
    ];
    BANGS.iter()
        .find(|(name, _)| eq_ignore_ascii(trigger, name))
        .map(|(_, template)| *template)
}

fn eq_ignore_ascii(left: &str, right: &str) -> bool {
    let a = left.as_bytes();
    let b = right.as_bytes();
    if a.len() != b.len() {
        return false;
    }
    a.iter()
        .zip(b.iter())
        .all(|(x, y)| x.to_ascii_lowercase() == y.to_ascii_lowercase())
}

/// Minimal percent-encoder (avoids pulling in the `urlencoding` crate).
fn urlencoding_lite(s: &str) -> String {
    let mut out = String::with_capacity(s.len().saturating_mul(3));
    for b in s.bytes() {
        match b {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'_' | b'.' | b'~' => {
                out.push(b as char);
            }
            b' ' => out.push_str("%20"),
            _ => {
                const HEX: &[u8; 16] = b"0123456789ABCDEF";
                out.push('%');
                out.push(HEX[(b >> 4) as usize] as char);
                out.push(HEX[(b & 0xf) as usize] as char);
            }
        }
    }
    out
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn google_bang() {
        let url = resolve_bang("!g rust ownership").unwrap();
        assert_eq!(url, "https://www.google.com/search?q=rust%20ownership");
    }

    #[test]
    fn bang_is_case_insensitive() {
        let url = resolve_bang("!G rust").unwrap();
        assert_eq!(url, "https://www.google.com/search?q=rust");
    }

    #[test]
    fn no_bang() {
        assert!(resolve_bang("https://example.com").is_err());
        assert!(resolve_bang("!").is_err());
    }
}
