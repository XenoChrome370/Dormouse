#ifndef DORMOUSE_CORE_H
#define DORMOUSE_CORE_H

#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// Opaque result buffer owned by Rust. Free with `dormouse_string_free`.
typedef struct {
    char *ptr;
    size_t len;
} DormouseString;

/// Compile EasyList / EasyPrivacy / uBlock-style text filters into WebKit
/// `WKContentRuleList` JSON. Returns 0 on success.
///
/// On success, `out_json` holds a UTF-8 JSON array string.
/// On failure, `out_error` holds a human-readable message (may be NULL).
int32_t dormouse_compile_content_rules(
    const char *filter_text,
    size_t filter_len,
    DormouseString *out_json,
    DormouseString *out_error
);

/// Compile content-blocker JSON and generic cosmetic CSS in one scan.
/// Returns 0 on success. Prefer this over calling the two compilers separately.
int32_t dormouse_compile_filters(
    const char *filter_text,
    size_t filter_len,
    DormouseString *out_json,
    DormouseString *out_css,
    DormouseString *out_error
);

/// Extract cosmetic element-hiding selectors for document-start CSS injection.
/// Returns 0 on success. `out_css` holds a CSS stylesheet string.
int32_t dormouse_compile_cosmetic_css(
    const char *filter_text,
    size_t filter_len,
    DormouseString *out_css,
    DormouseString *out_error
);

/// Resolve a location-bar bang query (e.g. "!g rust ownership").
/// Returns 0 if a bang matched; `out_url` is the destination URL.
/// Returns 1 if no bang matched (treat input as a normal URL/search).
int32_t dormouse_resolve_bang(
    const char *query,
    size_t query_len,
    DormouseString *out_url
);

/// Free a string allocated by dormouse_core.
void dormouse_string_free(DormouseString *s);

/// Library version string (static; do not free).
const char *dormouse_version(void);

#ifdef __cplusplus
}
#endif

#endif /* DORMOUSE_CORE_H */
