# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-base64/tests/rfc4648.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: same deterministic 50k inputs and per-case result hashes as the scratch Rust crate."""
from rune_base64.codec import Engine, STANDARD, STANDARD_NO_PAD, URL_SAFE, URL_SAFE_NO_PAD


struct Rng(Movable):
    var state: UInt64

    def __init__(out self, seed: UInt64):
        self.state = seed

    def next(mut self) -> UInt64:
        self.state = self.state * 6364136223846793005 + 1442695040888963407
        return self.state >> 33


def _hex(b: List[UInt8]) -> String:
    var digits = "0123456789abcdef".as_bytes()
    var s = String()
    for i in range(len(b)):
        s.append(Codepoint(unsafe_unchecked_codepoint=UInt32(digits[Int(b[i] >> 4)])))
        s.append(Codepoint(unsafe_unchecked_codepoint=UInt32(digits[Int(b[i] & 15)])))
    return s


def _hex_span[o: ImmOrigin](b: Span[UInt8, o]) -> String:
    var digits = "0123456789abcdef".as_bytes()
    var s = String()
    for i in range(len(b)):
        s.append(Codepoint(unsafe_unchecked_codepoint=UInt32(digits[Int(b[i] >> 4)])))
        s.append(Codepoint(unsafe_unchecked_codepoint=UInt32(digits[Int(b[i] & 15)])))
    return s


def _fnv(s: List[UInt8]) -> UInt64:
    var h = UInt64(0xcbf29ce484222325)
    for i in range(len(s)):
        h = h ^ UInt64(s[i])
        h = h * UInt64(0x100000001b3)
    return h


def _hex64(v: UInt64) -> String:
    var digits = "0123456789abcdef".as_bytes()
    var s = String()
    for k in range(16):
        var shift = UInt64(60 - 4 * k)
        s.append(Codepoint(unsafe_unchecked_codepoint=UInt32(digits[Int((v >> shift) & 15)])))
    return s


def _add(mut r: List[UInt8], text: String):
    for b in text.as_bytes():
        r.append(b)


def _err_text_or(e_msg: String) -> String:
    return e_msg


def main() raises:
    comptime N = 50000
    var table = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789+/-_=!".as_bytes()
    var engines = [STANDARD, STANDARD_NO_PAD, URL_SAFE, URL_SAFE_NO_PAD]
    var rng = Rng(0x5EED_1234_ABCD_0055)
    for i in range(N):
        var kind = rng.next() % 4
        var raw = List[UInt8]()
        if kind == 0:
            var n = Int(rng.next() % 41)
            for _ in range(n):
                raw.append(UInt8(rng.next() & 0xFF))
        elif kind == 1:
            var n = Int(rng.next() % 41)
            for _ in range(n):
                raw.append(table[Int(rng.next() % UInt64(len(table)))])
        elif kind == 2:
            var n = Int(rng.next() % 301)
            for _ in range(n):
                raw.append(UInt8(rng.next() & 0xFF))
        else:
            var n = Int(rng.next() % 64)
            var src = List[UInt8]()
            for _ in range(n):
                src.append(UInt8(rng.next() & 0xFF))
            var enc = STANDARD.encode(Span(src)).as_bytes()
            for b in enc:
                raw.append(b)
            if len(raw) > 0:
                var pos = Int(rng.next()) % len(raw)
                raw[pos] = UInt8(rng.next() & 0xFF)

        for ei in range(4):
            var eng = engines[ei]
            var r = List[UInt8]()
            # encode
            _add(r, eng.encode(Span(raw)))
            _add(r, "|")
            # encode_string with prefix
            var es = String("p:")
            eng.encode_string(Span(raw), es)
            _add(r, es)
            _add(r, "|")
            # encode_slice with cap = exact + (rng%3) - 1
            var el = eng.encoded_len(len(raw)).value()
            var cap = max(0, el + Int(rng.next() % 3) - 1)
            var buf = List[UInt8](length=cap, fill=0xAA)
            try:
                var written = eng.encode_slice(Span(raw), buf)
                _add(r, String("ok:", written, ":"))
                _add(r, _hex(buf))
            except err:
                _add(r, String(err))
            _add(r, "|")
            # decode (raw bytes as encoded text)
            try:
                var v = eng.decode(Span(raw))
                _add(r, "ok:")
                _add(r, _hex(v))
            except err:
                _add(r, String(err))
            _add(r, "|")
            # decode_vec with prefix
            var dv: List[UInt8] = [1, 2, 3]
            try:
                eng.decode_vec(Span(raw), dv)
                _add(r, "ok:")
                _add(r, _hex(dv))
            except err:
                _add(r, String(err))
                _add(r, String("len", len(dv)))
            _add(r, "|")
            # decode_slice with cap = estimate - (rng%2)
            var est = eng.decoded_len_estimate(len(raw))
            var dcap = max(0, est - Int(rng.next() % 2))
            var ds = List[UInt8](length=dcap, fill=0x5A)
            try:
                var n = eng.decode_slice(Span(raw), ds)
                _add(r, String("ok:", n, ":"))
                _add(r, _hex_span(ds[0:n]))
            except err:
                _add(r, String(err))
            _add(r, "|")
            print(i, ei, _hex64(_fnv(r)), len(r))
            if i < 30:
                var text = String("  ")
                for c in r:
                    text.append(Codepoint(unsafe_unchecked_codepoint=UInt32(c)))
                print(text)
