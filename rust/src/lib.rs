//! Dormouse Core — filter compilation and bang resolution for the macOS browser shell.
//!
//! The SwiftUI front-end links this crate as a static library and calls the C ABI
//! declared in `include/dormouse_core.h`. Heavy lifting (list parsing, rule
//! compilation) stays in Rust so the WKWebView process only consumes prebuilt
//! `WKContentRuleList` JSON.

mod bang;
mod ffi;
mod filter;

pub use bang::resolve_bang;
pub use filter::{compile_content_rules, compile_cosmetic_css, compile_filters, ContentRuleCompiler};
