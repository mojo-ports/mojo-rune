# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/push.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Web Push subscription helpers: base64url, VAPID P-256 public key validation, endpoint
validation, subscription JSON serialization, and JS error classification.

Differences from the Rust source (forced by Mojo 1.3 or the thread rule):
- The browser entry points (`push_supported`, `subscribe_push`, `current_push_subscription`,
  `unsubscribe_push`) are ported in their non-web form only (the port has no wasm32 target):
  `push_supported` is False and each callback runs synchronously with Unsupported. The
  callback is a generic `def(PushResult[T]) raises -> None` (Rust `impl FnOnce(Result<T, _>)`);
  `PushResult[T]` stands for `Result<T, PushError>`. A Rust panic in the callback is a Mojo
  raise: it is caught, "rune-notify: <what> panicked" goes to stderr (Rust `caught`).
- `Result<T, PushError>` is `raises PushError`; `Option<T>` is `Optional[T]` for strings.
- `&[u8]` is `List[UInt8]`. For `build_subscription`, an empty list stands for `None`, which the
  Rust code treats the same as `Some(&[])`. `keys_match` takes an explicit `has_existing` flag.
- `[u64; 4]` field elements are `SIMD[DType.uint64, 4]` (little-endian limbs, limb 0 lowest).
- `Permission` is an `Int` code (permission.mojo's PERMISSION_*), so `classify_permission_for_push`
  takes that code.
- `web_format::is_available` is inlined into `is_push_supported` (it is a one-line predicate).
- `validate_endpoint` works on bytes. Control and whitespace checks cover ASCII only; the Rust
  check also rejects Unicode whitespace and C1 controls.
"""

from std.sys import stderr
from rune_notify.permission import (
    PERMISSION_ALLOWED,
    PERMISSION_DENIED,
    PERMISSION_NOT_DETERMINED,
    PERMISSION_PROVISIONAL,
)

# ---- Constants and error type -----------------------------------------------------------------

comptime VAPID_PUBLIC_KEY_LEN: Int = 65
comptime PUSH_DENIED: Int = 0
comptime PUSH_DISMISSED: Int = 1
comptime PUSH_UNSUPPORTED: Int = 2
comptime PUSH_FAILED: Int = 3


struct PushError(Copyable, ImplicitlyCopyable, Writable):
    """Rust `PushError`. `kind` is one of PUSH_DENIED, PUSH_DISMISSED, PUSH_UNSUPPORTED,
    PUSH_FAILED. `detail` is used by the Unsupported and Failed kinds only."""

    var kind: Int
    var detail: String

    def __init__(out self, kind: Int, detail: String):
        self.kind = kind
        self.detail = detail

    def __eq__(self, other: Self) -> Bool:
        return self.kind == other.kind and self.detail == other.detail

    def is_unsupported(self) -> Bool:
        return self.kind == PUSH_UNSUPPORTED

    def display(self) -> String:
        if self.kind == PUSH_DENIED:
            return "Web Push permission denied"
        if self.kind == PUSH_DISMISSED:
            return "Web Push permission prompt dismissed"
        if self.kind == PUSH_UNSUPPORTED:
            return "Web Push unsupported: " + self.detail
        return "Web Push failed: " + self.detail

    def write_to[W: Writer](self, mut writer: W):
        writer.write(self.display())


def _fail(msg: String) -> PushError:
    return PushError(PUSH_FAILED, msg)


struct PushSubscription(Copyable, ImplicitlyCopyable):
    """Rust `PushSubscription`. `p256dh` and `auth` are unpadded base64url."""

    var endpoint: String
    var p256dh: String
    var auth: String

    def __init__(out self, endpoint: String, p256dh: String, auth: String):
        self.endpoint = endpoint
        self.p256dh = p256dh
        self.auth = auth

    def __eq__(self, other: Self) -> Bool:
        return (
            self.endpoint == other.endpoint
            and self.p256dh == other.p256dh
            and self.auth == other.auth
        )

    def to_json(self) -> String:
        """`{"endpoint":"...","keys":{"p256dh":"...","auth":"..."}}` with RFC 8259 escaping."""
        var out = List[UInt8]()
        _append_str(out, "{\"endpoint\":\"")
        _json_escape_into(out, self.endpoint)
        _append_str(out, "\",\"keys\":{\"p256dh\":\"")
        _json_escape_into(out, self.p256dh)
        _append_str(out, "\",\"auth\":\"")
        _json_escape_into(out, self.auth)
        _append_str(out, "\"}}")
        return _bytes_to_string(out)


# ---- Byte helpers -----------------------------------------------------------------------------


def _str_bytes(s: String) -> List[UInt8]:
    var out = List[UInt8](capacity=s.byte_length())
    for b in s.as_bytes():
        out.append(b)
    return out^


def _bytes_to_string(b: List[UInt8]) -> String:
    return String(unsafe_from_utf8=Span(b))


def _append_str(mut out: List[UInt8], s: String):
    for b in s.as_bytes():
        out.append(b)


def _slice(b: List[UInt8], start: Int, end: Int) -> List[UInt8]:
    var out = List[UInt8](capacity=end - start)
    for i in range(start, end):
        out.append(b[i])
    return out^


def _find(b: List[UInt8], target: UInt8, start: Int) -> Int:
    for i in range(start, len(b)):
        if b[i] == target:
            return i
    return -1


def _rfind(b: List[UInt8], target: UInt8) -> Int:
    var i = len(b) - 1
    while i >= 0:
        if b[i] == target:
            return i
        i -= 1
    return -1


def _lower(c: UInt8) -> UInt8:
    if c >= 65 and c <= 90:
        return c + 32
    return c


def _is_ws(c: UInt8) -> Bool:
    return c == 32 or (c >= 9 and c <= 13)


def _trim(s: String) -> String:
    var b = _str_bytes(s)
    var start = 0
    var end = len(b)
    while start < end and _is_ws(b[start]):
        start += 1
    while end > start and _is_ws(b[end - 1]):
        end -= 1
    return _bytes_to_string(_slice(b, start, end))


def _opt_nonempty_trimmed(o: Optional[String]) -> Optional[String]:
    if not o:
        return None
    var t = _trim(o.value())
    if len(_str_bytes(t)) == 0:
        return None
    return t


def _opt_eq(o: Optional[String], s: String) -> Bool:
    if not o:
        return False
    return o.value() == s


# ---- base64url --------------------------------------------------------------------------------


def _b64_char(v: UInt8) -> UInt8:
    if v < 26:
        return v + 65
    if v < 52:
        return v - 26 + 97
    if v < 62:
        return v - 52 + 48
    if v == 62:
        return 45  # '-'
    return 95  # '_'


def _b64_value(c: UInt8) -> Int:
    """Value of one base64url character, or -1 when the byte is not in the alphabet."""
    if c >= 65 and c <= 90:
        return Int(c) - 65
    if c >= 97 and c <= 122:
        return Int(c) - 97 + 26
    if c >= 48 and c <= 57:
        return Int(c) - 48 + 52
    if c == 45:
        return 62
    if c == 95:
        return 63
    return -1


def encode_base64url(b: List[UInt8]) -> String:
    """Unpadded RFC 4648 section 5 encoding."""
    var out = List[UInt8](capacity=(len(b) + 2) // 3 * 4)
    var n = len(b)
    var i = 0
    while i + 3 <= n:
        var a = b[i]
        var bb = b[i + 1]
        var c = b[i + 2]
        out.append(_b64_char(a >> 2))
        out.append(_b64_char(((a & 3) << 4) | (bb >> 4)))
        out.append(_b64_char(((bb & 0x0F) << 2) | (c >> 6)))
        out.append(_b64_char(c & 0x3F))
        i += 3
    var rem = n - i
    if rem == 1:
        var a = b[i]
        out.append(_b64_char(a >> 2))
        out.append(_b64_char((a & 3) << 4))
    elif rem == 2:
        var a = b[i]
        var bb = b[i + 1]
        out.append(_b64_char(a >> 2))
        out.append(_b64_char(((a & 3) << 4) | (bb >> 4)))
        out.append(_b64_char((bb & 0x0F) << 2))
    return _bytes_to_string(out)


def decode_base64url(input: String) raises PushError -> List[UInt8]:
    """Decodes unpadded or canonically padded base64url. Rejects non-canonical trailing bits."""
    var raw = _str_bytes(input)
    var pad = 0
    var k = len(raw)
    while k > 0 and raw[k - 1] == 61:
        pad += 1
        k -= 1
    if pad > 0 and (pad > 2 or len(raw) % 4 != 0 or k == 0):
        raise _fail("invalid base64url padding")
    var out = List[UInt8]()
    if k == 0:
        return out^
    if k % 4 == 1:
        raise _fail("invalid base64url length")
    var i = 0
    while i + 4 <= k:
        var v0 = _b64_value(raw[i])
        var v1 = _b64_value(raw[i + 1])
        var v2 = _b64_value(raw[i + 2])
        var v3 = _b64_value(raw[i + 3])
        if v0 < 0 or v1 < 0 or v2 < 0 or v3 < 0:
            raise _fail("invalid base64url character")
        out.append(UInt8(((v0 << 2) | (v1 >> 4)) & 0xFF))
        out.append(UInt8(((v1 << 4) | (v2 >> 2)) & 0xFF))
        out.append(UInt8(((v2 << 6) | v3) & 0xFF))
        i += 4
    var rem = k - i
    if rem == 2:
        var v0 = _b64_value(raw[i])
        var v1 = _b64_value(raw[i + 1])
        if v0 < 0 or v1 < 0:
            raise _fail("invalid base64url character")
        if (v1 & 0x0F) != 0:
            raise _fail("non-canonical base64url trailing bits")
        out.append(UInt8(((v0 << 2) | (v1 >> 4)) & 0xFF))
    elif rem == 3:
        var v0 = _b64_value(raw[i])
        var v1 = _b64_value(raw[i + 1])
        var v2 = _b64_value(raw[i + 2])
        if v0 < 0 or v1 < 0 or v2 < 0:
            raise _fail("invalid base64url character")
        if (v2 & 0x03) != 0:
            raise _fail("non-canonical base64url trailing bits")
        out.append(UInt8(((v0 << 2) | (v1 >> 4)) & 0xFF))
        out.append(UInt8(((v1 << 4) | (v2 >> 2)) & 0xFF))
    return out^


def normalize_subscription_key(raw: String) raises PushError -> String:
    """Decodes and re-encodes a subscription key. Errors on empty or undecodable input."""
    if len(_str_bytes(raw)) == 0:
        raise _fail("key is empty")
    var decoded = decode_base64url(raw)
    if len(decoded) == 0:
        raise _fail("key is empty")
    return encode_base64url(decoded)


# ---- P-256 point validation -------------------------------------------------------------------
# Field elements are SIMD[UInt64, 4] with little-endian limbs (limb 0 is the least significant).
# Multiplication uses shift-and-add, as the Rust source does, so no 128-bit integers are needed.

comptime _Limbs = SIMD[DType.uint64, 4]


def _p256_p() -> _Limbs:
    return _Limbs(0xFFFFFFFFFFFFFFFF, 0x00000000FFFFFFFF, 0, 0xFFFFFFFF00000001)


def _p256_b() -> _Limbs:
    return _Limbs(0x3BCE3C3E27D2604B, 0x651D06B0CC53B0F6, 0xB3EBBD55769886BC, 0x5AC635D8AA3A93E7)


def _limbs_eq(a: _Limbs, b: _Limbs) -> Bool:
    for i in range(4):
        if a[i] != b[i]:
            return False
    return True


def _limbs_from_be(b: List[UInt8], off: Int) -> _Limbs:
    var out = _Limbs(0)
    for k in range(4):
        var start = off + 24 - 8 * k
        var v: UInt64 = 0
        for j in range(8):
            v = (v << 8) | UInt64(b[start + j])
        out[k] = v
    return out


def _limbs_lt(a: _Limbs, b: _Limbs) -> Bool:
    var i = 3
    while i >= 0:
        if a[i] != b[i]:
            return a[i] < b[i]
        i -= 1
    return False


def _add_raw(a: _Limbs, b: _Limbs) -> Tuple[_Limbs, Bool]:
    var out = _Limbs(0)
    var carry: UInt64 = 0
    for i in range(4):
        var s = a[i] + b[i]
        var c1: UInt64 = 1 if s < a[i] else 0
        var s2 = s + carry
        var c2: UInt64 = 1 if s2 < s else 0
        out[i] = s2
        carry = c1 + c2
    return (out, carry != 0)


def _sub_raw(a: _Limbs, b: _Limbs) -> Tuple[_Limbs, Bool]:
    var out = _Limbs(0)
    var borrow: UInt64 = 0
    for i in range(4):
        var d = a[i] - b[i]
        var b1: UInt64 = 1 if a[i] < b[i] else 0
        var d2 = d - borrow
        var b2: UInt64 = 1 if d < borrow else 0
        out[i] = d2
        borrow = b1 + b2
    return (out, borrow != 0)


def _fe_add(a: _Limbs, b: _Limbs) -> _Limbs:
    var res = _add_raw(a, b)
    if res[1] or not _limbs_lt(res[0], _p256_p()):
        return _sub_raw(res[0], _p256_p())[0]
    return res[0]


def _fe_sub(a: _Limbs, b: _Limbs) -> _Limbs:
    var res = _sub_raw(a, b)
    if res[1]:
        return _add_raw(res[0], _p256_p())[0]
    return res[0]


def _fe_mul(a: _Limbs, b: _Limbs) -> _Limbs:
    var acc = _Limbs(0)
    var li = 3
    while li >= 0:
        var limb = b[li]
        var bit = 63
        while bit >= 0:
            acc = _fe_add(acc, acc)
            if ((limb >> UInt64(bit)) & 1) != 0:
                acc = _fe_add(acc, a)
            bit -= 1
        li -= 1
    return acc


def _is_valid_p256_point(b: List[UInt8]) -> Bool:
    """`0 <= x, y < p` and `y^2 == x^3 - 3x + b (mod p)`. `b` is 65 bytes, `0x04 || x || y`."""
    var x = _limbs_from_be(b, 1)
    var y = _limbs_from_be(b, 33)
    if not _limbs_lt(x, _p256_p()) or not _limbs_lt(y, _p256_p()):
        return False
    var lhs = _fe_mul(y, y)
    var x2 = _fe_mul(x, x)
    var x3 = _fe_mul(x2, x)
    var three_x = _fe_add(_fe_add(x, x), x)
    var rhs = _fe_add(_fe_sub(x3, three_x), _p256_b())
    return _limbs_eq(lhs, rhs)


def decode_vapid_public_key(vapid_key: String) raises PushError -> List[UInt8]:
    """Decodes a base64url VAPID key that must be an uncompressed P-256 point (65 bytes)."""
    if len(_str_bytes(vapid_key)) == 0:
        raise _fail("VAPID public key must not be empty")
    var decoded: List[UInt8]
    try:
        decoded = decode_base64url(vapid_key)
    except e:
        raise _fail("invalid VAPID public key: " + e.detail)
    if len(decoded) != VAPID_PUBLIC_KEY_LEN:
        raise _fail(
            "invalid VAPID public key length: expected "
            + String(VAPID_PUBLIC_KEY_LEN)
            + " bytes, got "
            + String(len(decoded))
        )
    if decoded[0] != 0x04:
        raise _fail(
            "invalid VAPID public key: expected uncompressed P-256 point (0x04 prefix)"
        )
    if not _is_valid_p256_point(decoded):
        raise _fail("invalid VAPID public key: point is not on the P-256 curve")
    return decoded^


# ---- Endpoint validation ----------------------------------------------------------------------


def _ipv4_ok(g: List[UInt8]) -> Bool:
    var parts = List[List[UInt8]]()
    var start = 0
    for i in range(len(g) + 1):
        if i == len(g) or g[i] == 46:  # '.'
            parts.append(_slice(g, start, i))
            start = i + 1
    if len(parts) != 4:
        return False
    for p in parts:
        if len(p) == 0 or len(p) > 3:
            return False
        if len(p) > 1 and p[0] == 48:  # no leading zeros
            return False
        var v = 0
        for c in p:
            if c < 48 or c > 57:
                return False
            v = v * 10 + Int(c) - 48
        if v > 255:
            return False
    return True


def _is_hex(c: UInt8) -> Bool:
    return (c >= 48 and c <= 57) or (c >= 65 and c <= 70) or (c >= 97 and c <= 102)


def _split_colon(b: List[UInt8]) -> List[List[UInt8]]:
    var groups = List[List[UInt8]]()
    var start = 0
    for i in range(len(b) + 1):
        if i == len(b) or b[i] == 58:  # ':'
            groups.append(_slice(b, start, i))
            start = i + 1
    return groups^


def _group_units(groups: List[List[UInt8]], last_may_be_v4: Bool) -> Int:
    """Number of 16-bit units in `groups`, or -1 if any group is malformed. An IPv4 tail counts
    as two units."""
    var units = 0
    for idx in range(len(groups)):
        var g = groups[idx].copy()
        if last_may_be_v4 and idx == len(groups) - 1 and _find(g, 46, 0) >= 0:
            if not _ipv4_ok(g):
                return -1
            units += 2
            continue
        if len(g) < 1 or len(g) > 4:
            return -1
        for c in g:
            if not _is_hex(c):
                return -1
        units += 1
    return units


def _ipv6_ok(s: List[UInt8]) -> Bool:
    """Textual IPv6 address check (RFC 4291 with an optional trailing dotted IPv4)."""
    if len(s) == 0:
        return False
    var dc = -1
    for i in range(len(s) - 1):
        if s[i] == 58 and s[i + 1] == 58:
            dc = i
            break
    if dc < 0:
        var groups = _split_colon(s)
        return _group_units(groups, True) == 8
    var right = _slice(s, dc + 2, len(s))
    for i in range(len(right) - 1):
        if right[i] == 58 and right[i + 1] == 58:
            return False
    var left = _slice(s, 0, dc)
    var lu = 0
    var ru = 0
    if len(left) > 0:
        lu = _group_units(_split_colon(left), False)
        if lu < 0:
            return False
    if len(right) > 0:
        ru = _group_units(_split_colon(right), True)
        if ru < 0:
            return False
    return lu + ru <= 7


def validate_endpoint(endpoint: String) raises PushError -> String:
    """Checks a Web Push endpoint: https scheme, host (name, IPv4, or bracketed IPv6), and an
    optional port in 1..=65535. No userinfo, no whitespace or control characters."""
    var b = _str_bytes(endpoint)
    if len(b) == 0:
        raise _fail("PushSubscription endpoint is empty or contains invalid characters")
    for c in b:
        if c < 0x21 or c == 0x7F:
            raise _fail(
                "PushSubscription endpoint is empty or contains invalid characters"
            )
    var scheme = List[UInt8]()
    if len(b) >= 8:
        for i in range(8):
            scheme.append(_lower(b[i]))
    if scheme != _str_bytes("https://"):
        raise _fail("PushSubscription endpoint must use the https:// scheme")
    var end = len(b)
    for i in range(8, len(b)):
        var c = b[i]
        if c == 47 or c == 63 or c == 35:  # '/', '?', '#'
            end = i
            break
    var authority = _slice(b, 8, end)
    if len(authority) == 0 or _find(authority, 64, 0) >= 0:  # '@'
        raise _fail("PushSubscription endpoint has an invalid or missing host")
    var host: List[UInt8]
    var has_port = False
    var port = List[UInt8]()
    if authority[0] == 91:  # '['
        var close = _find(authority, 93, 1)  # ']'
        if close < 0:
            raise _fail("PushSubscription endpoint has an unterminated IPv6 host")
        host = _slice(authority, 1, close)
        if not _ipv6_ok(host):
            raise _fail("PushSubscription endpoint has an invalid IPv6 host")
        if close + 1 < len(authority):
            if authority[close + 1] != 58:
                raise _fail("PushSubscription endpoint has an invalid host/port")
            has_port = True
            port = _slice(authority, close + 2, len(authority))
    else:
        var lastc = _rfind(authority, 58)
        if lastc >= 0:
            host = _slice(authority, 0, lastc)
            if _find(host, 58, 0) >= 0:
                raise _fail("PushSubscription endpoint IPv6 host must be bracketed")
            has_port = True
            port = _slice(authority, lastc + 1, len(authority))
        else:
            host = authority.copy()
    if len(host) == 0:
        raise _fail("PushSubscription endpoint is missing a host")
    if has_port:
        var valid = len(port) > 0
        var value = 0
        for c in port:
            if c < 48 or c > 57:
                valid = False
                break
            value = value * 10 + Int(c) - 48
            if value > 65535:
                valid = False
                break
        if valid and value < 1:
            valid = False
        if not valid:
            raise _fail("PushSubscription endpoint has an invalid port")
    return endpoint


# ---- Subscription construction ----------------------------------------------------------------


def build_subscription(
    endpoint: Optional[String],
    p256dh_json: Optional[String],
    auth_json: Optional[String],
    p256dh_bytes: List[UInt8],
    auth_bytes: List[UInt8],
) raises PushError -> PushSubscription:
    """Builds a subscription. A JSON key is used when it normalizes; otherwise the raw bytes are
    base64url-encoded. An empty byte list stands for `None`."""
    if not endpoint:
        raise _fail("PushSubscription is missing endpoint")
    var ep = validate_endpoint(endpoint.value())
    var p256dh = _resolve_key("p256dh", p256dh_json, p256dh_bytes)
    var auth = _resolve_key("auth", auth_json, auth_bytes)
    return PushSubscription(ep, p256dh, auth)


def _resolve_key(name: String, json: Optional[String], raw: List[UInt8]) raises PushError -> String:
    if json:
        try:
            return normalize_subscription_key(json.value())
        except:
            pass
    if len(raw) > 0:
        return encode_base64url(raw)
    raise _fail("PushSubscription is missing valid " + name + " key")


# ---- Error classification ---------------------------------------------------------------------


def format_js_error(name: Optional[String], message: Optional[String]) -> String:
    var n = _opt_nonempty_trimmed(name)
    var m = _opt_nonempty_trimmed(message)
    if n and m:
        return n.value() + ": " + m.value()
    if n:
        return n.value()
    if m:
        return m.value()
    return "unknown browser error"


def classify_js_subscribe_error(name: Optional[String], message: Optional[String]) -> PushError:
    if _opt_eq(name, "NotAllowedError"):
        return PushError(PUSH_DENIED, "")
    if _opt_eq(name, "NotSupportedError"):
        return PushError(PUSH_UNSUPPORTED, format_js_error(name, message))
    return PushError(PUSH_FAILED, format_js_error(name, message))


def classify_permission_for_push(permission: Int) raises PushError:
    """Rust `classify_permission_for_push`: Ok for Allowed and Provisional, Denied for Denied,
    Dismissed for NotDetermined, Unsupported otherwise (Unavailable)."""
    if permission == PERMISSION_ALLOWED or permission == PERMISSION_PROVISIONAL:
        return
    if permission == PERMISSION_DENIED:
        raise PushError(PUSH_DENIED, "")
    if permission == PERMISSION_NOT_DETERMINED:
        raise PushError(PUSH_DISMISSED, "")
    raise PushError(PUSH_UNSUPPORTED, "notifications are unavailable in this context")


def keys_match(
    has_existing: Bool, existing: List[UInt8], requested: List[UInt8]
) -> Bool:
    """True when an existing `applicationServerKey` equals the requested VAPID key."""
    if not has_existing:
        return False
    if len(existing) != len(requested):
        return False
    for i in range(len(existing)):
        if existing[i] != requested[i]:
            return False
    return True


# ---- Non-web entry points ---------------------------------------------------------------------


struct PushResult[T: Copyable & Deinitable](Copyable):
    """Rust `Result<T, PushError>`: exactly one of `value` and `error` is set."""

    var value: Optional[Self.T]
    var error: Optional[PushError]

    def __init__(out self, *, var ok: Self.T):
        self.value = Optional[Self.T](ok^)
        self.error = None

    def __init__(out self, *, err: PushError):
        self.value = None
        self.error = Optional[PushError](err)

    def is_err(self) -> Bool:
        return Bool(self.error)

    def unwrap_err(self) raises -> PushError:
        if not self.error:
            raise Error("called `Result::unwrap_err()` on an `Ok` value")
        return self.error.value()


def unsupported_non_web() -> PushError:
    return PushError(
        PUSH_UNSUPPORTED,
        "Web Push is only supported in web browsers (wasm32-unknown-unknown)",
    )


def push_supported() -> Bool:
    """False: the port has no wasm32 target, so Web Push is never available."""
    return False


def _report_callback_panic(what: String):
    print("rune-notify:", what, "panicked", file=stderr)


def subscribe_push[
    F: def(PushResult[PushSubscription]) raises -> None
](vapid_key: String, cb: F):
    """Non-web `subscribe_push`: calls `cb` synchronously with Unsupported. A raise from `cb`
    is caught and logged."""
    _ = vapid_key
    try:
        cb(PushResult[PushSubscription](err=unsupported_non_web()))
    except:
        _report_callback_panic("a Web Push subscribe callback")


def current_push_subscription[
    F: def(PushResult[Optional[PushSubscription]]) raises -> None
](cb: F):
    """Non-web `current_push_subscription`: calls `cb` synchronously with Unsupported."""
    try:
        cb(PushResult[Optional[PushSubscription]](err=unsupported_non_web()))
    except:
        _report_callback_panic("a Web Push subscription callback")


def unsubscribe_push[F: def(PushResult[Bool]) raises -> None](cb: F):
    """Non-web `unsubscribe_push`: calls `cb` synchronously with Unsupported."""
    try:
        cb(PushResult[Bool](err=unsupported_non_web()))
    except:
        _report_callback_panic("a Web Push unsubscribe callback")


# ---- Support check and JSON escaping ----------------------------------------------------------


def is_push_supported(
    has_window: Bool,
    is_secure_context: Optional[Bool],
    has_notification_ctor: Bool,
    has_service_worker: Bool,
    has_push_manager: Bool,
) -> Bool:
    var secure = False
    if is_secure_context:
        secure = is_secure_context.value()
    return (
        has_window
        and secure
        and has_notification_ctor
        and has_service_worker
        and has_push_manager
    )


def _hex_digit(v: UInt8) -> UInt8:
    if v < 10:
        return 48 + v
    return 97 + v - 10


def _json_escape_into(mut out: List[UInt8], s: String):
    for c in s.as_bytes():
        if c == 34:
            _append_str(out, "\\\"")
        elif c == 92:
            _append_str(out, "\\\\")
        elif c == 8:
            _append_str(out, "\\b")
        elif c == 12:
            _append_str(out, "\\f")
        elif c == 10:
            _append_str(out, "\\n")
        elif c == 13:
            _append_str(out, "\\r")
        elif c == 9:
            _append_str(out, "\\t")
        elif c < 0x20:
            _append_str(out, "\\u00")
            out.append(_hex_digit(c >> 4))
            out.append(_hex_digit(c & 0x0F))
        else:
            out.append(c)
