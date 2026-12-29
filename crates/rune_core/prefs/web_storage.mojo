# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/prefs/web_storage.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Pure classifiers for web `Storage` failures (the string half of upstream web_storage.rs).

Ported: `StorageErrorKind`, `classify_js_storage_kind` (JS `DOMException` name, legacy numeric code,
then detail text), `classify_storage_message_kind` (detail text only) and the blocked-hint match.
Not ported: `WebStorageError`, the `localStorage`/`sessionStorage` accessors and
`inspect_js_storage_error` (they need `wasm_bindgen`/`js_sys`, wasm32 browsers only).
The blocked-hint match lower-cases ASCII bytes only, as Rust's `to_ascii_lowercase` does.
"""

from std.collections import Optional


enum StorageErrorKind(Copyable, ImplicitlyCopyable, Equatable):
    """Coarse classification of a failed web storage operation."""

    case Blocked
    case QuotaExceeded
    case Other


def _ascii_lower(s: String) -> String:
    var out = String()
    for b in s.as_bytes():
        if b >= 65 and b <= 90:
            out += chr(Int(b) + 32)
        else:
            out += chr(Int(b))
    return out


def _contains_blocked_hint(detail: String) -> Bool:
    var lower = _ascii_lower(detail)
    return (
        "storage disabled" in lower
        or "storage is disabled" in lower
        or "storage blocked" in lower
        or "storage is blocked" in lower
        or "access is denied" in lower
        or "private browsing" in lower
        or "operation is insecure" in lower
    )


def classify_storage_message_kind(detail: String) -> StorageErrorKind:
    """Classifies a string-only storage failure (thrown values without JS `name`/`code` fields)."""
    if "QuotaExceededError" in detail or "NS_ERROR_DOM_QUOTA_REACHED" in detail:
        return StorageErrorKind.QuotaExceeded
    if (
        "SecurityError" in detail
        or detail == "no window"
        or detail == "no localStorage"
        or detail == "no sessionStorage"
        or _contains_blocked_hint(detail)
    ):
        return StorageErrorKind.Blocked
    return StorageErrorKind.Other


def classify_js_storage_kind(
    name: Optional[String], code: Optional[UInt32], detail: String
) -> StorageErrorKind:
    """Classifies a web `Storage` failure by its JS `DOMException` `name`, legacy numeric `code`,
    then its message/detail text. A blank `name` is ignored."""
    if name:
        var n = String(name.value().strip())
        if n != "":
            if n == "QuotaExceededError" or n == "NS_ERROR_DOM_QUOTA_REACHED":
                return StorageErrorKind.QuotaExceeded
            if n == "SecurityError":
                return StorageErrorKind.Blocked
    if code:
        var c = code.value()
        # DOMException QUOTA_EXCEEDED_ERR (22) and legacy Firefox NS_ERROR_DOM_QUOTA_REACHED (1014).
        if c == 22 or c == 1014:
            return StorageErrorKind.QuotaExceeded
        # DOMException SECURITY_ERR (18).
        if c == 18:
            return StorageErrorKind.Blocked
    return classify_storage_message_kind(detail)
