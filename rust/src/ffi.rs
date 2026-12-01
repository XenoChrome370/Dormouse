//! C ABI bridge for Swift (`dormouse_core.h`).

use std::ffi::{c_char, CStr, CString};
use std::os::raw::c_int;
use std::ptr;
use std::slice;

use crate::bang::resolve_bang;
use crate::filter::{compile_content_rules, compile_cosmetic_css, compile_filters};

#[repr(C)]
pub struct DormouseString {
    pub ptr: *mut c_char,
    pub len: usize,
}

impl DormouseString {
    fn empty() -> Self {
        Self {
            ptr: ptr::null_mut(),
            len: 0,
        }
    }

    fn from_str(s: &str) -> Self {
        Self::from_owned(s.to_owned())
    }

    /// Moves `value` into a C string without a second copy of the bytes.
    fn from_owned(value: String) -> Self {
        let mut bytes = value.into_bytes();
        if bytes.iter().any(|&b| b == 0) {
            bytes.retain(|&b| b != 0);
        }
        bytes.push(0);
        let len = bytes.len() - 1;
        // Safety: buffer is nul-terminated and contains no interior nul.
        let c = unsafe { CString::from_vec_unchecked(bytes) };
        Self {
            ptr: c.into_raw(),
            len,
        }
    }
}

unsafe fn read_input(ptr: *const c_char, len: usize) -> Option<&'static str> {
    if ptr.is_null() {
        return None;
    }
    let bytes = slice::from_raw_parts(ptr as *const u8, len);
    std::str::from_utf8(bytes).ok()
}

fn write_out(out: *mut DormouseString, value: &str) {
    if out.is_null() {
        return;
    }
    unsafe {
        *out = DormouseString::from_str(value);
    }
}

fn write_owned(out: *mut DormouseString, value: String) {
    if out.is_null() {
        return;
    }
    unsafe {
        *out = DormouseString::from_owned(value);
    }
}

fn write_err(out: *mut DormouseString, msg: &str) {
    write_out(out, msg);
}

#[no_mangle]
pub unsafe extern "C" fn dormouse_compile_content_rules(
    filter_text: *const c_char,
    filter_len: usize,
    out_json: *mut DormouseString,
    out_error: *mut DormouseString,
) -> c_int {
    if !out_json.is_null() {
        *out_json = DormouseString::empty();
    }
    if !out_error.is_null() {
        *out_error = DormouseString::empty();
    }

    let Some(text) = read_input(filter_text, filter_len) else {
        write_err(out_error, "null or invalid UTF-8 filter text");
        return 1;
    };

    match compile_content_rules(text) {
        Ok(json) => {
            write_owned(out_json, json);
            0
        }
        Err(e) => {
            write_err(out_error, &e);
            1
        }
    }
}

/// Compile WKContentRuleList JSON and generic cosmetic CSS in one pass.
/// Returns 0 on success.
#[no_mangle]
pub unsafe extern "C" fn dormouse_compile_filters(
    filter_text: *const c_char,
    filter_len: usize,
    out_json: *mut DormouseString,
    out_css: *mut DormouseString,
    out_error: *mut DormouseString,
) -> c_int {
    if !out_json.is_null() {
        *out_json = DormouseString::empty();
    }
    if !out_css.is_null() {
        *out_css = DormouseString::empty();
    }
    if !out_error.is_null() {
        *out_error = DormouseString::empty();
    }

    let Some(text) = read_input(filter_text, filter_len) else {
        write_err(out_error, "null or invalid UTF-8 filter text");
        return 1;
    };

    match compile_filters(text) {
        Ok(compiled) => {
            write_owned(out_json, compiled.json);
            write_owned(out_css, compiled.css);
            0
        }
        Err(e) => {
            write_err(out_error, &e);
            1
        }
    }
}

#[no_mangle]
pub unsafe extern "C" fn dormouse_compile_cosmetic_css(
    filter_text: *const c_char,
    filter_len: usize,
    out_css: *mut DormouseString,
    out_error: *mut DormouseString,
) -> c_int {
    if !out_css.is_null() {
        *out_css = DormouseString::empty();
    }
    if !out_error.is_null() {
        *out_error = DormouseString::empty();
    }

    let Some(text) = read_input(filter_text, filter_len) else {
        write_err(out_error, "null or invalid UTF-8 filter text");
        return 1;
    };

    match compile_cosmetic_css(text) {
        Ok(css) => {
            write_owned(out_css, css);
            0
        }
        Err(e) => {
            write_err(out_error, &e);
            1
        }
    }
}

#[no_mangle]
pub unsafe extern "C" fn dormouse_resolve_bang(
    query: *const c_char,
    query_len: usize,
    out_url: *mut DormouseString,
) -> c_int {
    if !out_url.is_null() {
        *out_url = DormouseString::empty();
    }

    let Some(q) = read_input(query, query_len) else {
        return 1;
    };

    match resolve_bang(q) {
        Ok(url) => {
            write_out(out_url, &url);
            0
        }
        Err(()) => 1,
    }
}

#[no_mangle]
pub unsafe extern "C" fn dormouse_string_free(s: *mut DormouseString) {
    if s.is_null() {
        return;
    }
    let s = &mut *s;
    if !s.ptr.is_null() {
        drop(CString::from_raw(s.ptr));
        s.ptr = ptr::null_mut();
        s.len = 0;
    }
}

#[no_mangle]
pub extern "C" fn dormouse_version() -> *const c_char {
    static VERSION: &str = concat!(env!("CARGO_PKG_VERSION"), "\0");
    VERSION.as_ptr() as *const c_char
}

// Silence unused import in non-test builds when CStr is only used conceptually.
#[allow(dead_code)]
fn _keep_cstr(_: &CStr) {}
