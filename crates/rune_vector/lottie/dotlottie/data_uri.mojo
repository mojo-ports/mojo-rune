# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/lottie/dotlottie/data_uri.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Inline `data:image/<type>;base64,<payload>` image asset decoding and UTF-8 BOM stripping
shared by dotLottie manifest parsing and Bodymovin JSON lowering.

Ported here (78.8): `strip_utf8_bom`, `decode_data_uri_image`, `DecodedImage`, and the bounded
RFC 4648 base64 decoder (`decode_base64_bounded`).

Deviations: Rust `Result<Option<(String, Arc<[u8]>)>, LottieError>` is `Optional[DecodedImage]`
(`mime`, `bytes` as `List[UInt8]`), with errors raised as `LottieError`. The Rust
`ImageAssetLimitExceeded` variant is built here as `ERR_IMAGE_ASSET_LIMIT_EXCEEDED` with the
upstream Display text, because `limits.mojo` has no constructor for it.
"""

from rune_vector.lottie.limits import ERR_IMAGE_ASSET_LIMIT_EXCEEDED, LottieError

comptime NO_ERROR: Int = -1
"""Sentinel kind for `LottieError` out-params that carry no failure (Rust `Ok`)."""


def no_error() -> LottieError:
    return LottieError(NO_ERROR, "")


def _supported_mimes() -> List[String]:
    var out = List[String]()
    out.append("image/png")
    out.append("image/jpeg")
    out.append("image/jpg")
    out.append("image/webp")
    out.append("image/gif")
    out.append("image/bmp")
    out.append("image/avif")
    out.append("image/jxl")
    out.append("image/svg+xml")
    return out^


@fieldwise_init
struct DecodedImage(Copyable, Movable):
    """A decoded `data:` image: canonical MIME string and its raw payload bytes."""

    var mime: String
    var bytes: List[UInt8]


def strip_utf8_bom(bytes: List[UInt8]) -> List[UInt8]:
    """Drops a leading UTF-8 BOM (`0xEF 0xBB 0xBF`) if present."""
    if len(bytes) >= 3 and bytes[0] == 0xEF and bytes[1] == 0xBB and bytes[2] == 0xBF:
        var out = List[UInt8]()
        for i in range(3, len(bytes)):
            out.append(bytes[i])
        return out^
    return bytes.copy()


def _ascii_lower(s: String) -> String:
    var out = String()
    for b in s.as_bytes():
        if b >= 65 and b <= 90:
            out += String(unsafe_from_utf8=[b + 32])
        else:
            out += String(unsafe_from_utf8=[b])
    return out


def _b64_val(b: UInt8) -> Int:
    """Base64 sextet of an ASCII byte, or -1 when it is not in the standard alphabet."""
    if b >= 65 and b <= 90:
        return Int(b) - 65
    if b >= 97 and b <= 122:
        return Int(b) - 97 + 26
    if b >= 48 and b <= 57:
        return Int(b) - 48 + 52
    if b == 43:
        return 62
    if b == 47:
        return 63
    return -1


def _is_ascii_ws(b: UInt8) -> Bool:
    return b == 32 or b == 9 or b == 10 or b == 12 or b == 13


def decode_base64_bounded(
    input: List[UInt8], max_bytes: Int, mut err: LottieError
) -> Optional[List[UInt8]]:
    """Bounded RFC 4648 standard base64 decoder (ignores ASCII whitespace, rejects invalid chars).

    `None` for malformed input. When the decoded size would exceed `max_bytes`, `None` is
    returned and `err` is set to `ERR_IMAGE_ASSET_LIMIT_EXCEEDED`."""
    var clean = List[UInt8]()
    for b in input:
        if not _is_ascii_ws(b):
            clean.append(b)
    var non_ws = len(clean)
    var out = List[UInt8]()
    if non_ws == 0:
        return Optional[List[UInt8]](out^)
    if non_ws % 4 != 0:
        return None
    var upper_bound = (non_ws // 4) * 3
    if upper_bound > max_bytes + 2:
        err = LottieError(
            ERR_IMAGE_ASSET_LIMIT_EXCEEDED,
            "lottie image asset exceeded limit (" + String(max_bytes) + ")",
        )
        return None

    var seen_pad = False
    var q = 0
    while q < non_ws:
        var c0 = clean[q]
        var c1 = clean[q + 1]
        var c2 = clean[q + 2]
        var c3 = clean[q + 3]
        q += 4
        if seen_pad:
            return None
        var v0 = _b64_val(c0)
        var v1 = _b64_val(c1)
        if v0 < 0 or v1 < 0:
            return None
        var pad2 = c2 == 61
        var pad3 = c3 == 61
        if pad2 and not pad3:
            return None
        var add = 3
        if pad2:
            add = 1
        elif pad3:
            add = 2
        if len(out) + add > max_bytes:
            err = LottieError(
                ERR_IMAGE_ASSET_LIMIT_EXCEEDED,
                "lottie image asset exceeded limit (" + String(max_bytes) + ")",
            )
            return None
        out.append(UInt8((v0 << 2) | (v1 >> 4)))
        if pad2:
            seen_pad = True
            continue
        var v2 = _b64_val(c2)
        if v2 < 0:
            return None
        out.append(UInt8(((v1 << 4) | (v2 >> 2)) & 0xFF))
        if pad3:
            seen_pad = True
            continue
        var v3 = _b64_val(c3)
        if v3 < 0:
            return None
        out.append(UInt8(((v2 << 6) | v3) & 0xFF))
    return Optional[List[UInt8]](out^)


def decode_data_uri_image(
    uri: String, max_bytes: Int, mut err: LottieError
) -> Optional[DecodedImage]:
    """Decodes a `data:image/<type>;base64,<payload>` URI under `max_bytes`.

    Returns:
    - `DecodedImage` for a valid supported image data URI within `max_bytes`
    - `None` for non-`data:` strings or unsupported/non-base64 MIME types
    - `None` with `err.kind == ERR_IMAGE_ASSET_LIMIT_EXCEEDED` when the payload exceeds `max_bytes`
    (`err` is left as passed in otherwise; pass `no_error()`)
    """
    var trimmed = String(uri.strip())
    var tb = trimmed.as_bytes()
    if len(tb) < 5 or _ascii_lower(String(unsafe_from_utf8=tb[0:5])) != "data:":
        return None
    var comma = -1
    for i in range(5, len(tb)):
        if tb[i] == 44:
            comma = i
            break
    if comma < 0:
        return None
    var header = String(unsafe_from_utf8=tb[5:comma])
    var payload = List[UInt8](tb[comma + 1:])

    var parts = header.split(";")
    var raw_mime = String(String(parts[0]).strip())
    var mime = String("")
    for m in _supported_mimes():
        if _ascii_lower(raw_mime) == m:
            mime = m
            break
    if mime == "":
        return None
    var has_base64 = False
    for i in range(1, len(parts)):
        if _ascii_lower(String(String(parts[i]).strip())) == "base64":
            has_base64 = True
            break
    if not has_base64:
        return None
    var decoded = decode_base64_bounded(payload, max_bytes, err)
    if not decoded:
        return None
    return Optional[DecodedImage](DecodedImage(mime, decoded.value().copy()))
