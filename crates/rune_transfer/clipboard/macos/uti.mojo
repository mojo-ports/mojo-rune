# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-transfer/src/clipboard/macos/uti.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""macOS UTI <-> MIME mapping for custom clipboard formats: the pure validation steps.

Ported: `is_valid_apple_uti`, `is_rfc6838_name`, `is_valid_mime_media_type`,
`is_non_utf8_text_plain`, and the normalisation step of `custom_format_to_uti`
(`custom_format_key`), which turns a format name into either a UTI passed through verbatim or a
lowercased MIME media type.

The UniformTypeIdentifiers (`UTType`) lookups go through `rune_objc` message sends
(`msg`, `ns_string`, `ns_string_value`); the CoreServices fallbacks
(`UTTypeCreatePreferredIdentifierForTag`, `UTTypeCopyPreferredTagWithClass`) are called with
`cfn` and read their `kUT*` globals with `global_ptr`. Both frameworks are `dlopen`ed at call
time, so no `-framework` link flags are needed. Results are `Optional[String]` (the UTI or MIME
text) instead of an `NSPasteboardType` object.
"""

from rune_objc.cf.mod import CfRef
from rune_objc.cf.string import CFString, cf_string_to_string
from rune_objc.runtime.mod import (
    Class, Id, NIL, cfn, get_class, global_ptr, keep_alive, load_framework, msg, ns_string,
    ns_string_value, pool_pop, pool_push,
)
from rune_transfer.clipboard.mime import MIME_TEXT_PLAIN, apple_uti_to_mime, charset, media_type

comptime TAG_MIME = 0
"""Tag kind for a MIME type (`kUTTagClassMIMEType`)."""
comptime TAG_EXTENSION = 1
"""Tag kind for a filename extension (`kUTTagClassFilenameExtension`)."""
comptime _CORE_SERVICES = "/System/Library/Frameworks/CoreServices.framework/CoreServices"
comptime _UTI_FRAMEWORK = "/System/Library/Frameworks/UniformTypeIdentifiers.framework/UniformTypeIdentifiers"
comptime _PUBLIC_DATA = "public.data"


def _is_ascii_ws(b: UInt8) -> Bool:
    return b == 32 or b == 9 or b == 10 or b == 12 or b == 13


def trim_ascii(s: String) -> String:
    """Trims ASCII whitespace from both ends (Rust `str::trim_ascii`)."""
    var bytes = s.as_bytes()
    var lo = 0
    var hi = len(bytes)
    while lo < hi and _is_ascii_ws(bytes[lo]):
        lo += 1
    while hi > lo and _is_ascii_ws(bytes[hi - 1]):
        hi -= 1
    return String(StringSpan(unsafe_from_utf8=bytes[lo:hi]))


def _ascii_lower(s: String) -> String:
    var out = List[UInt8]()
    for b in s.as_bytes():
        if b >= 65 and b <= 90:
            out.append(b + 32)
        else:
            out.append(b)
    return String(StringSpan(unsafe_from_utf8=out))


def _is_alnum(b: UInt8) -> Bool:
    return (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122)


def is_valid_apple_uti(s: String) -> Bool:
    """Reverse-DNS Apple UTI: at least one `.`, and every `.`-separated segment is non-empty
    and made of `A-Z`, `a-z`, `0-9`, `-`."""
    var seg_len = 0
    var has_dot = False
    for b in s.as_bytes():
        if b == 46:  # '.'
            if seg_len == 0:
                return False
            has_dot = True
            seg_len = 0
        elif _is_alnum(b) or b == 45:
            seg_len += 1
        else:
            return False
    return has_dot and seg_len > 0


def is_rfc6838_name(s: String) -> Bool:
    """RFC 6838 section 4.2 restricted name: 1..=127 bytes, starting alphanumeric, then
    alphanumeric or one of `! # $ & - ^ _ . +`."""
    var bytes = s.as_bytes()
    if len(bytes) == 0 or len(bytes) > 127 or not _is_alnum(bytes[0]):
        return False
    for i in range(1, len(bytes)):
        var b = bytes[i]
        if _is_alnum(b):
            continue
        if b == 33 or b == 35 or b == 36 or b == 38 or b == 45 or b == 94 or b == 95 or b == 46 or b == 43:
            continue
        return False
    return True


def is_valid_mime_media_type(s: String) -> Bool:
    """RFC 6838 `type/subtype` without `;` parameters."""
    var bytes = s.as_bytes()
    var slash = -1
    for i in range(len(bytes)):
        if bytes[i] == 47:
            if slash >= 0:
                return False
            slash = i
    if slash < 0:
        return False
    var ty = String(StringSpan(unsafe_from_utf8=bytes[:slash]))
    var sub = String(StringSpan(unsafe_from_utf8=bytes[slash + 1 :]))
    return is_rfc6838_name(ty) and is_rfc6838_name(sub)


def is_non_utf8_text_plain(format: String) -> Bool:
    """`text/plain` advertising a charset other than UTF-8. Such bytes must not alias onto
    UTF-8 `public.plain-text`."""
    if _ascii_lower(media_type(format)) != MIME_TEXT_PLAIN:
        return False
    var cs = charset(format)
    return Bool(cs) and _ascii_lower(cs.value()) != "utf-8"


def custom_format_key(format: String) -> Optional[String]:
    """First step of `custom_format_to_uti`.

    Returns the trimmed name when it is a valid reverse-DNS Apple UTI (no `/`). Otherwise
    returns the lowercased media type, after rejecting an invalid RFC 6838 type and a non-UTF-8
    `text/plain`. Returns None for anything neither. The caller still has to resolve the key to
    a UTI through UniformTypeIdentifiers or CoreServices, which is not ported.
    """
    var trimmed = trim_ascii(format)
    if len(trimmed.as_bytes()) == 0:
        return None
    if "/" not in trimmed:
        if is_valid_apple_uti(trimmed):
            return trimmed
        return None
    var base = media_type(trimmed)
    if not is_valid_mime_media_type(base) or is_non_utf8_text_plain(trimmed):
        return None
    return _ascii_lower(base)


def _nonempty(v: Optional[String]) -> Optional[String]:
    if v and len(v.value().as_bytes()) > 0:
        return v
    return None


def _load_uti_frameworks():
    load_framework(_CORE_SERVICES)
    load_framework(_UTI_FRAMEWORK)


def _adopt_cf_string(raw: Int) -> Optional[String]:
    """Takes ownership of a +1 `CFStringRef` (NULL gives None) and returns its non-empty text."""
    var owned = CfRef[CFString].from_create_rule(raw)
    if not owned:
        return None
    var text = cf_string_to_string(owned.value().as_ptr())
    if len(text.as_bytes()) == 0:
        return None
    return text


def _tag_to_uti_uttype(kind: Int, value: String) -> Optional[String]:
    """`[UTType typeWithMIMEType:|typeWithFilenameExtension: conformingToType: public.data]`,
    then `identifier`. Returns None when the class is missing or the result is nil."""
    var cls = get_class("UTType")
    if cls == NIL:
        return None
    var pool = pool_push()
    var out: Optional[String] = None
    var data_type = msg(cls, "typeWithIdentifier:", ns_string(_PUBLIC_DATA))
    var ut: Id
    if kind == TAG_MIME:
        ut = msg(cls, "typeWithMIMEType:conformingToType:", ns_string(value), data_type)
    else:
        ut = msg(cls, "typeWithFilenameExtension:conformingToType:", ns_string(value), data_type)
    if ut != NIL:
        out = _nonempty(ns_string_value(msg(ut, "identifier")))
    pool_pop(pool)
    return out


def _tag_to_uti_core_services(kind: Int, value: String) -> Optional[String]:
    """`UTTypeCreatePreferredIdentifierForTag(tag class, tag, kUTTypeData)` (Create Rule)."""
    var tag_class = global_ptr("kUTTagClassMIMEType") if kind == TAG_MIME else global_ptr("kUTTagClassFilenameExtension")
    var data = global_ptr("kUTTypeData")
    if tag_class == 0 or data == 0:
        return None
    var tag = CFString.from_str(value)
    var raw = cfn[def(Int, Int, Int) thin abi("C") -> Int]("UTTypeCreatePreferredIdentifierForTag")(
        tag_class, tag.as_ptr(), data
    )
    keep_alive(tag)
    return _adopt_cf_string(raw)


def tag_to_uti(kind: Int, value: String) -> Optional[String]:
    """A dynamic or registered UTI conforming to `public.data` for a MIME type (`TAG_MIME`) or a
    filename extension (`TAG_EXTENSION`): `UTType` first, then the CoreServices fallback."""
    if len(value.as_bytes()) == 0:
        return None
    _load_uti_frameworks()
    var via_uttype = _tag_to_uti_uttype(kind, value)
    if via_uttype:
        return via_uttype
    return _tag_to_uti_core_services(kind, value)


def custom_format_to_uti(format: String) -> Optional[String]:
    """`custom_format_to_uti`: a reverse-DNS UTI passes through verbatim; a MIME type (already
    validated and lowercased by `custom_format_key`) maps to its `dyn.*` or registered UTI."""
    var key = custom_format_key(format)
    if not key:
        return None
    var k = key.value()
    if "/" not in k:
        return k
    return tag_to_uti(TAG_MIME, k)


def uti_preferred_mime(uti: String) -> Optional[String]:
    """The lowercased MIME tag of `uti` (`UTType.preferredMIMEType`, then CoreServices
    `UTTypeCopyPreferredTagWithClass`), without the synthetic `apple_uti_to_mime` aliases."""
    if len(uti.as_bytes()) == 0:
        return None
    _load_uti_frameworks()
    var cls = get_class("UTType")
    if cls != NIL:
        var pool = pool_push()
        var ut = msg(cls, "typeWithIdentifier:", ns_string(uti))
        var out: Optional[String] = None
        if ut != NIL:
            out = _nonempty(ns_string_value(msg(ut, "preferredMIMEType")))
        pool_pop(pool)
        if out:
            return out.value().lower()
    var tag_class = global_ptr("kUTTagClassMIMEType")
    if tag_class == 0:
        return None
    var cf_uti = CFString.from_str(uti)
    var raw = cfn[def(Int, Int) thin abi("C") -> Int]("UTTypeCopyPreferredTagWithClass")(
        cf_uti.as_ptr(), tag_class
    )
    keep_alive(cf_uti)
    var mime = _adopt_cf_string(raw)
    if mime:
        return mime.value().lower()
    return None


def uti_to_mime(uti: String) -> String:
    """`uti_to_mime`: the synthetic `apple_uti_to_mime` alias when one applies, otherwise the
    preferred MIME type of `uti`, otherwise `uti` unchanged."""
    if len(uti.as_bytes()) == 0:
        return String("")
    var mapped = apple_uti_to_mime(uti)
    if mapped != uti:
        return mapped
    var preferred = uti_preferred_mime(uti)
    if preferred:
        return preferred.value()
    return mapped
