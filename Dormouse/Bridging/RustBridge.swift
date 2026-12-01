import Foundation

/// Thin Swift wrapper around the `dormouse_core` Rust static library.
enum RustBridge {
    static var version: String {
        guard let c = dormouse_version() else { return "unknown" }
        return String(cString: c)
    }

    /// Compile Adblock/uBlock filter text into WKContentRuleList JSON.
    static func compileContentRules(_ filterText: String) throws -> String {
        try withDormouseString(filterText) { ptr, len in
            var out = DormouseString()
            var err = DormouseString()
            let rc = dormouse_compile_content_rules(ptr, len, &out, &err)
            defer {
                dormouse_string_free(&out)
                dormouse_string_free(&err)
            }
            if rc != 0 {
                let message = string(from: err) ?? "content rule compile failed"
                throw RustBridgeError.compileFailed(message)
            }
            return string(from: out) ?? "[]"
        }
    }

    /// Compile generic cosmetic element-hiding CSS for document-start injection.
    static func compileCosmeticCSS(_ filterText: String) throws -> String {
        try withDormouseString(filterText) { ptr, len in
            var out = DormouseString()
            var err = DormouseString()
            let rc = dormouse_compile_cosmetic_css(ptr, len, &out, &err)
            defer {
                dormouse_string_free(&out)
                dormouse_string_free(&err)
            }
            if rc != 0 {
                let message = string(from: err) ?? "cosmetic css compile failed"
                throw RustBridgeError.compileFailed(message)
            }
            return string(from: out) ?? ""
        }
    }

    /// Resolve `!bang` shortcuts. Returns `nil` when the query is not a bang.
    static func resolveBang(_ query: String) -> String? {
        withDormouseString(query) { ptr, len in
            var out = DormouseString()
            let rc = dormouse_resolve_bang(ptr, len, &out)
            defer { dormouse_string_free(&out) }
            guard rc == 0 else { return nil }
            return string(from: out)
        }
    }

    // MARK: - Helpers

    private static func string(from s: DormouseString) -> String? {
        guard let ptr = s.ptr else { return nil }
        if s.len == 0 { return "" }
        return String(cString: ptr)
    }

    private static func withDormouseString<T>(
        _ text: String,
        _ body: (UnsafePointer<CChar>, Int) throws -> T
    ) rethrows -> T {
        try text.withCString { ptr in
            try body(ptr, text.utf8.count)
        }
    }
}

enum RustBridgeError: LocalizedError {
    case compileFailed(String)

    var errorDescription: String? {
        switch self {
        case .compileFailed(let message):
            return message
        }
    }
}
