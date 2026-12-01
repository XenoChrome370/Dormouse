import Foundation

/// Thin Swift wrapper around the `dormouse_core` Rust static library.
enum RustBridge {
    static var version: String {
        guard let c = dormouse_version() else { return "unknown" }
        return String(cString: c)
    }

    /// Compile blocking JSON and generic cosmetic CSS in one pass.
    static func compileFilters(_ filterText: String) throws -> CompiledFilters {
        if filterText.isEmpty {
            return CompiledFilters(json: "[]", css: "")
        }
        // `withUTF8` is mutating on the current SDK, so the parameter can't be used directly.
        var text = filterText
        return try text.withUTF8 { buffer in
            guard let base = buffer.baseAddress else {
                return CompiledFilters(json: "[]", css: "")
            }
            let ptr = UnsafePointer<CChar>(OpaquePointer(base))
            var json = DormouseString()
            var css = DormouseString()
            var err = DormouseString()
            let rc = dormouse_compile_filters(ptr, buffer.count, &json, &css, &err)
            defer {
                dormouse_string_free(&json)
                dormouse_string_free(&css)
                dormouse_string_free(&err)
            }
            if rc != 0 {
                let message = string(from: err) ?? "content rule compile failed"
                throw RustBridgeError.compileFailed(message)
            }
            return CompiledFilters(
                json: string(from: json) ?? "[]",
                css: string(from: css) ?? ""
            )
        }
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
        let bytes = UnsafeBufferPointer(
            start: UnsafeRawPointer(ptr).assumingMemoryBound(to: UInt8.self),
            count: s.len
        )
        return String(decoding: bytes, as: UTF8.self)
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

struct CompiledFilters: Sendable {
    var json: String
    var css: String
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
