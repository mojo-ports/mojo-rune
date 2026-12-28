# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/codegen/sha256.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Zero-dependency FIPS 180-4 SHA-256 for build-time content-hashed i18n web asset filenames
(`i18n/<id>.<hash16>.txt` / `.spans`), matching `scripts/web-build.sh`'s `file_sha256_16`.

Port notes: the Rust `wrapping_add` calls become plain `+` on UInt32 (LLVM adds wrap; the golden
driver checks this against Rust on inputs that overflow). Rust `[u8; 32]` becomes `List[UInt8]`.
"""


def sha_h0() -> List[UInt32]:
    var out: List[UInt32] = [
        0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A, 0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19,
    ]
    return out^


def sha_k() -> List[UInt32]:
    var out: List[UInt32] = [
        0x428A2F98, 0x71374491, 0xB5C0FBCF, 0xE9B5DBA5, 0x3956C25B, 0x59F111F1, 0x923F82A4, 0xAB1C5ED5,
        0xD807AA98, 0x12835B01, 0x243185BE, 0x550C7DC3, 0x72BE5D74, 0x80DEB1FE, 0x9BDC06A7, 0xC19BF174,
        0xE49B69C1, 0xEFBE4786, 0x0FC19DC6, 0x240CA1CC, 0x2DE92C6F, 0x4A7484AA, 0x5CB0A9DC, 0x76F988DA,
        0x983E5152, 0xA831C66D, 0xB00327C8, 0xBF597FC7, 0xC6E00BF3, 0xD5A79147, 0x06CA6351, 0x14292967,
        0x27B70A85, 0x2E1B2138, 0x4D2C6DFC, 0x53380D13, 0x650A7354, 0x766A0ABB, 0x81C2C92E, 0x92722C85,
        0xA2BFE8A1, 0xA81A664B, 0xC24B8B70, 0xC76C51A3, 0xD192E819, 0xD6990624, 0xF40E3585, 0x106AA070,
        0x19A4C116, 0x1E376C08, 0x2748774C, 0x34B0BCB5, 0x391C0CB3, 0x4ED8AA4A, 0x5B9CCA4F, 0x682E6FF3,
        0x748F82EE, 0x78A5636F, 0x84C87814, 0x8CC70208, 0x90BEFFFA, 0xA4506CEB, 0xBEF9A3F7, 0xC67178F2,
    ]
    return out^


def rotr(x: UInt32, n: UInt32) -> UInt32:
    return (x >> n) | (x << (UInt32(32) - n))


def compress(mut state: List[UInt32], data: List[UInt8], off: Int, k: List[UInt32]):
    """One 64-byte block of `data` starting at `off`, folded into `state`."""
    var w = List[UInt32](length=64, fill=UInt32(0))
    for i in range(16):
        var p = off + 4 * i
        w[i] = (
            (UInt32(data[p]) << UInt32(24))
            | (UInt32(data[p + 1]) << UInt32(16))
            | (UInt32(data[p + 2]) << UInt32(8))
            | UInt32(data[p + 3])
        )
    for i in range(16, 64):
        var x = w[i - 15]
        var s0 = rotr(x, UInt32(7)) ^ rotr(x, UInt32(18)) ^ (x >> UInt32(3))
        var y = w[i - 2]
        var s1 = rotr(y, UInt32(17)) ^ rotr(y, UInt32(19)) ^ (y >> UInt32(10))
        w[i] = w[i - 16] + s0 + w[i - 7] + s1

    var a = state[0]
    var b = state[1]
    var c = state[2]
    var d = state[3]
    var e = state[4]
    var f = state[5]
    var g = state[6]
    var h = state[7]
    for i in range(64):
        var s1 = rotr(e, UInt32(6)) ^ rotr(e, UInt32(11)) ^ rotr(e, UInt32(25))
        var ch = (e & f) ^ (~e & g)
        var temp1 = h + s1 + ch + k[i] + w[i]
        var s0 = rotr(a, UInt32(2)) ^ rotr(a, UInt32(13)) ^ rotr(a, UInt32(22))
        var maj = (a & b) ^ (a & c) ^ (b & c)
        var temp2 = s0 + maj
        h = g
        g = f
        f = e
        e = d + temp1
        d = c
        c = b
        b = a
        a = temp1 + temp2

    state[0] += a
    state[1] += b
    state[2] += c
    state[3] += d
    state[4] += e
    state[5] += f
    state[6] += g
    state[7] += h


def sha256(data: List[UInt8]) -> List[UInt8]:
    """Computes the 32-byte FIPS 180-4 SHA-256 digest of `data`."""
    var k = sha_k()
    var state = sha_h0()
    var n = len(data)
    var full = n - n % 64
    var off = 0
    while off < full:
        compress(state, data, off, k)
        off += 64

    # Tail: remaining bytes, 0x80, zero pad to 56 mod 64, then the 64-bit big-endian bit length.
    var tail = List[UInt8](capacity=128)
    for i in range(full, n):
        tail.append(data[i])
    tail.append(UInt8(0x80))
    while len(tail) % 64 != 56:
        tail.append(UInt8(0))
    var bit_len = UInt64(n) * UInt64(8)
    for j in range(8):
        var shift = UInt64(56 - 8 * j)
        tail.append(UInt8((bit_len >> shift) & UInt64(0xFF)))
    var t = 0
    while t < len(tail):
        compress(state, tail, t, k)
        t += 64

    var out = List[UInt8](capacity=32)
    for word in state:
        out.append(UInt8((word >> UInt32(24)) & UInt32(0xFF)))
        out.append(UInt8((word >> UInt32(16)) & UInt32(0xFF)))
        out.append(UInt8((word >> UInt32(8)) & UInt32(0xFF)))
        out.append(UInt8(word & UInt32(0xFF)))
    return out^


def sha256_16(data: List[UInt8]) -> String:
    """First 16 lowercase hex characters of `sha256(data)`, matching `file_sha256_16`."""
    var digest = sha256(data)
    var hex_chars = "0123456789abcdef".as_bytes()
    var out = List[UInt8](capacity=16)
    for i in range(8):
        var byte = digest[i]
        out.append(hex_chars[Int(byte >> UInt8(4))])
        out.append(hex_chars[Int(byte & UInt8(0x0F))])
    return String(unsafe_from_utf8=out)
