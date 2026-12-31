# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/push.rs (golden driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: prints the same lines as golden/push/rust_printer.rs over the same inputs.
The two outputs must be identical (diff is empty). Inputs come from the same 31-bit LCG
(seed 1), step for step.

Run: pixi run mojo run --Werror --fp-mode contract=off --target-accelerator=none -I crates -I port \
  crates/rune_notify/golden/push/golden.mojo > mojo.txt
"""

from rune_notify.permission import (
    PERMISSION_ALLOWED,
    PERMISSION_DENIED,
    PERMISSION_NOT_DETERMINED,
    PERMISSION_PROVISIONAL,
    PERMISSION_UNAVAILABLE,
)
from rune_notify.push import (
    PushSubscription,
    build_subscription,
    classify_js_subscribe_error,
    classify_permission_for_push,
    decode_base64url,
    decode_vapid_public_key,
    encode_base64url,
    format_js_error,
    is_push_supported,
    keys_match,
    normalize_subscription_key,
    validate_endpoint,
)

comptime N: Int = 1000


# ---- Output helpers ---------------------------------------------------------------------------


def _str_bytes(s: String) -> List[UInt8]:
    var out = List[UInt8](capacity=s.byte_length())
    for b in s.as_bytes():
        out.append(b)
    return out^


def _from_bytes(b: List[UInt8]) -> String:
    return String(unsafe_from_utf8=Span(b))


def _append_str(mut out: List[UInt8], s: String):
    for b in s.as_bytes():
        out.append(b)


def _hex_nib(v: UInt8) -> UInt8:
    if v < 10:
        return 48 + v
    return 87 + v


def _hex(b: List[UInt8]) -> String:
    var out = List[UInt8](capacity=2 * len(b))
    for x in b:
        out.append(_hex_nib(x >> 4))
        out.append(_hex_nib(x & 15))
    return _from_bytes(out)


def _hs(s: String) -> String:
    return _hex(_str_bytes(s))


def _b(v: Bool) -> String:
    return "true" if v else "false"


# ---- LCG, matching Rng in rust_printer.rs -----------------------------------------------------


struct Rng:
    var s: UInt64

    def __init__(out self, seed: UInt64):
        self.s = seed

    def next(mut self) -> UInt64:
        self.s = (self.s * 1103515245 + 12345) % 2147483648
        return self.s

    def below(mut self, n: Int) -> Int:
        return Int(self.next() % UInt64(n))


# ---- Generators, matching rust_printer.rs -----------------------------------------------------


def _gen_b64(mut rng: Rng) -> String:
    var full = rng.below(2) == 0
    var pool: List[UInt8]
    if full:
        pool = _str_bytes("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_=+/ ")
    else:
        pool = _str_bytes("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-_")
    var n = rng.below(13)
    var v = List[UInt8]()
    for _ in range(n):
        var idx = rng.below(len(pool))
        v.append(pool[idx])
    return _from_bytes(v)


def _gen_opt_b64(mut rng: Rng) -> Optional[String]:
    var k = rng.below(3)
    if k == 0:
        return None
    if k == 1:
        return Optional[String](_gen_b64(rng))
    return Optional[String]("")


def _gen_opt_bytes(mut rng: Rng) -> List[UInt8]:
    """None is an empty list (the Rust code treats Some(&[]) and None the same way here)."""
    var k = rng.below(3)
    var v = List[UInt8]()
    if k == 0:
        return v^
    var n = rng.below(9)
    for _ in range(n):
        v.append(UInt8(rng.below(256)))
    return v^


def _schemes() -> List[String]:
    var out = List[String]()
    out.append("https://")
    out.append("HTTPS://")
    out.append("Https://")
    out.append("http://")
    out.append("https:/")
    out.append("https:")
    out.append("")
    out.append("ftp://")
    out.append("https://https://")
    return out^


def _hosts() -> List[String]:
    var out = List[String]()
    out.append("example.com")
    out.append("push.example.org:443")
    out.append("[::1]")
    out.append("[::1]:8080")
    out.append("[2001:db8::1]")
    out.append("[::ffff:1.2.3.4]")
    out.append("[1::2::3]")
    out.append("[1:2:3:4:5:6:7:8]")
    out.append("[1:2:3:4:5:6:7:8:9]")
    out.append("[1:2:3:4:5:6:7::]")
    out.append("[::]")
    out.append("[1:2:3:4:5:6:1.2.3.4]")
    out.append("[1:2:3:4:5:6:1.2.3.256]")
    out.append("[::1")
    out.append("[::1]x")
    out.append("[::1]:")
    out.append("[::1]:0")
    out.append("[::1]:65535")
    out.append("[::1]:65536")
    out.append("[g::1]")
    out.append("1.2.3.4")
    out.append("01.2.3.4")
    out.append("1.2.3")
    out.append("1.2.3.4.5")
    out.append("256.1.1.1")
    out.append("a@b.com")
    out.append("@host")
    out.append("")
    out.append("host:")
    out.append(":443")
    out.append("host:0")
    out.append("host:65535")
    out.append("host:65536")
    out.append("host:12a")
    out.append("host:+1")
    out.append("a:b:c")
    out.append("h_st.example")
    out.append("bad host")
    out.append("x.example:8443")
    out.append("[::1]:99999")
    return out^


def _paths() -> List[String]:
    var out = List[String]()
    out.append("")
    out.append("/")
    out.append("/a?b#c")
    out.append("?q")
    out.append("#f")
    out.append("/p q")
    out.append("@x")
    out.append("/%20")
    return out^


def _gen_endpoint(mut rng: Rng) -> String:
    if rng.below(2) == 0:
        var schemes = _schemes()
        var hosts = _hosts()
        var paths = _paths()
        var s = schemes[rng.below(len(schemes))]
        var h = hosts[rng.below(len(hosts))]
        var p = paths[rng.below(len(paths))]
        return s + h + p
    var v = List[UInt8]()
    if rng.below(2) == 0:
        _append_str(v, "https://")
    var n = rng.below(25)
    for _ in range(n):
        v.append(UInt8(9 + rng.below(119)))
    return _from_bytes(v)


def _gen_json_str(mut rng: Rng) -> String:
    var pool = _str_bytes("\"\\\n\r\t aZ09/~_-{}:,[]!")
    var n = rng.below(12)
    var v = List[UInt8]()
    for _ in range(n):
        var k = rng.below(4)
        if k == 0:
            var idx = rng.below(len(pool))
            v.append(pool[idx])
        elif k == 1:
            v.append(UInt8(rng.below(32)))
        elif k == 2:
            if rng.below(2) == 0:
                _append_str(v, "é")
            else:
                _append_str(v, "中")
        else:
            v.append(UInt8(97 + rng.below(26)))
    return _from_bytes(v)


def _name_opt(k: Int) -> Optional[String]:
    """NAMES in rust_printer.rs: index 0 is None."""
    if k == 0:
        return None
    var names = List[String]()
    names.append("")
    names.append(" ")
    names.append("NotAllowedError")
    names.append(" NotAllowedError")
    names.append("NotSupportedError")
    names.append("TypeError")
    names.append("NotAllowedError ")
    names.append("Abort\t")
    names.append("a b")
    return Optional[String](names[k - 1])


def _message_opt(k: Int) -> Optional[String]:
    """MESSAGES in rust_printer.rs: index 0 is None."""
    if k == 0:
        return None
    var msgs = List[String]()
    msgs.append("")
    msgs.append("  ")
    msgs.append("boom")
    msgs.append(" msg with spaces ")
    msgs.append("a\nb")
    msgs.append("\t")
    msgs.append("Error: x")
    return Optional[String](msgs[k - 1])


# ---- Result lines -----------------------------------------------------------------------------


def _perm_line(name: String, code: Int) -> String:
    try:
        classify_permission_for_push(code)
        return "perm " + name + " Ok"
    except e:
        return "perm " + name + " Err " + e.display()


def _decode_line(s: String) -> String:
    try:
        return "Ok " + _hex(decode_base64url(s))
    except e:
        return "Err " + e.detail


def _norm_line(s: String) -> String:
    try:
        return "Ok " + _hs(normalize_subscription_key(s))
    except e:
        return "Err " + e.detail


def _vapid_line(key: String) -> String:
    try:
        return "Ok " + _hex(decode_vapid_public_key(key))
    except e:
        return "Err " + e.display()


def _ep_line(ep: String) -> String:
    try:
        return "Ok " + _hs(validate_endpoint(ep))
    except e:
        return "Err " + e.display()


def _build_line(ep: Optional[String], pj: Optional[String], aj: Optional[String], pb: List[UInt8], ab: List[UInt8]) -> String:
    try:
        var sub = build_subscription(ep, pj, aj, pb, ab)
        return "build Ok " + _hs(sub.endpoint) + " " + _hs(sub.p256dh) + " " + _hs(sub.auth)
    except e:
        return "build Err " + e.display()


def _p256_key(label: String, key: String) -> String:
    return "vapid " + label + " " + key + " " + _vapid_line(key)


def main() raises:
    # Permission codes for classify_permission_for_push.
    print(_perm_line("Allowed", PERMISSION_ALLOWED))
    print(_perm_line("Provisional", PERMISSION_PROVISIONAL))
    print(_perm_line("NotDetermined", PERMISSION_NOT_DETERMINED))
    print(_perm_line("Denied", PERMISSION_DENIED))
    print(_perm_line("Unavailable", PERMISSION_UNAVAILABLE))

    # is_push_supported over all 96 combinations (secure: 0 = None, 1 = Some(false), 2 = Some(true)).
    var idx = 0
    for w in range(2):
        for s in range(3):
            for n in range(2):
                for sw in range(2):
                    for pm in range(2):
                        var sec: Optional[Bool] = None
                        if s == 1:
                            sec = Optional[Bool](False)
                        elif s == 2:
                            sec = Optional[Bool](True)
                        var ok = is_push_supported(w == 1, sec, n == 1, sw == 1, pm == 1)
                        print("supported " + String(idx) + " " + _b(ok))
                        idx += 1

    # Fixed VAPID keys: G, 2G, -G, and G with y + 1 (off the curve).
    print(_p256_key("G", "BGsX0fLhLEJH-Lzm5WOkQPJ3A32BLeszoPShOUXYmMKWT-NC4v4af5uO5-tKfA-eFivOM1drMV7Oy7ZAaDe_UfU"))
    print(_p256_key("2G", "BHzyexiNA09-ilI4AwS1GsPAiWnid_IbNaYLSPxHZpl4B3dVENuO0EApPZrGn3Qw27p9reY86YIpngS3nSJ4c9E"))
    print(_p256_key("-G", "BGsX0fLhLEJH-Lzm5WOkQPJ3A32BLeszoPShOUXYmMKWsBy9HAHlgGVxGBS1g_Bh6dQxzKmUzqExNEm_l8hArgo"))
    print(_p256_key("G1", "BGsX0fLhLEJH-Lzm5WOkQPJ3A32BLeszoPShOUXYmMKWT-NC4v4af5uO5-tKfA-eFivOM1drMV7Oy7ZAaDe_UfY"))

    var rng = Rng(UInt64(1))
    for _ in range(N):
        # Base64url encode, then decode of the encoding.
        var raw_len = rng.below(41)
        var raw = List[UInt8]()
        for _ in range(raw_len):
            raw.append(UInt8(rng.below(256)))
        var enc = encode_base64url(raw)
        print("enc " + _hex(raw) + " " + enc)
        print("encdec " + _decode_line(enc))

        # Decode and normalize of generated text.
        var s = _gen_b64(rng)
        print("dec " + _hs(s) + " " + _decode_line(s))
        print("norm " + _hs(s) + " " + _norm_line(s))

        # VAPID key from random bytes, sometimes padded.
        var klen = 65
        if rng.below(3) != 0:
            klen = rng.below(71)
        var kb = List[UInt8]()
        for _ in range(klen):
            kb.append(UInt8(rng.below(256)))
        if klen > 0:
            if rng.below(2) == 0:
                kb[0] = 4
        var key = encode_base64url(kb)
        if rng.below(4) == 0:
            var pad = (4 - key.byte_length() % 4) % 4
            for _ in range(pad):
                key += "="
        print("vapid " + key + " " + _vapid_line(key))

        # Endpoint validation.
        var ep = _gen_endpoint(rng)
        print("ep " + _hs(ep) + " " + _ep_line(ep))

        # JSON serialization with escapes.
        var e1 = _gen_json_str(rng)
        var p1 = _gen_json_str(rng)
        var a1 = _gen_json_str(rng)
        var sub = PushSubscription(e1, p1, a1)
        print("json " + _hs(sub.to_json()))

        # JS error formatting and classification.
        var ni = rng.below(10)
        var mi = rng.below(8)
        var name = _name_opt(ni)
        var message = _message_opt(mi)
        print("fmt " + _hs(format_js_error(name, message)))
        print("cls " + _hs(classify_js_subscribe_error(name, message).display()))

        # Key match against an existing applicationServerKey.
        var req = List[UInt8]()
        for _ in range(65):
            req.append(UInt8(rng.below(256)))
        var kind = rng.below(4)
        var has_existing = False
        var existing = List[UInt8]()
        if kind == 1:
            has_existing = True
            existing = req.copy()
        elif kind == 2:
            has_existing = True
            var l = 64 + rng.below(3)
            for _ in range(l):
                existing.append(UInt8(rng.below(256)))
        elif kind == 3:
            has_existing = True
            existing = req.copy()
            existing[64] = existing[64] ^ 1
        print("keys " + _b(keys_match(has_existing, existing, req)))

        # Subscription build from endpoint, JSON keys and raw key bytes.
        var ep_opt: Optional[String] = None
        if rng.below(8) != 0:
            ep_opt = Optional[String](_gen_endpoint(rng))
        var pj = _gen_opt_b64(rng)
        var aj = _gen_opt_b64(rng)
        var pb = _gen_opt_bytes(rng)
        var ab = _gen_opt_bytes(rng)
        print(_build_line(ep_opt, pj, aj, pb, ab))
