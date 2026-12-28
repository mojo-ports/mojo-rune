# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-update/src/ed25519.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Strict RFC 8032 Ed25519 verification, and signing (the upstream ed25519-sign feature, always on here).

Field arithmetic is radix-2^51 over GF(2^255 - 19). Points are complete twisted Edwards extended
coordinates. The SHA-512 hash comes from rune_sha.

verify_strict rejects: S >= L, non-canonical point encodings, off-curve points, and small-order
A or R (all 8 torsion points), and it checks the strict equation [S]B == R + [k]A.

Not ported: upstream wraps secret intermediates in Zeroizing (crate zeroize, owned by step 148.2 and
not on disk yet), so the secret scalar and hash buffers here are not wiped on drop. Scalar
multiplication and reduction keep the upstream constant-time selection (no secret-indexed branches).
"""
from rune_sha.sha_sha512 import sha512

comptime MASK51: UInt64 = (UInt64(1) << 51) - 1
comptime MASK64: UInt128 = UInt128(0xFFFFFFFFFFFFFFFF)


def _l_limbs() -> List[UInt64]:
    # Prime-order subgroup order L = 2^252 + 27742317777372353535851937790883648493.
    return [UInt64(0x5812631A5CF5D3ED), UInt64(0x14DEF9DEA2F79CD6), UInt64(0), UInt64(0x1000000000000000)]


def _p_limbs() -> List[UInt64]:
    # Field prime p = 2^255 - 19.
    return [
        UInt64(0xFFFFFFFFFFFFFFED),
        UInt64(0xFFFFFFFFFFFFFFFF),
        UInt64(0xFFFFFFFFFFFFFFFF),
        UInt64(0x7FFFFFFFFFFFFFFF),
    ]


def _two_p() -> List[UInt64]:
    return [(MASK51 - 18) * 2, MASK51 * 2, MASK51 * 2, MASK51 * 2, MASK51 * 2]


struct Fe(Copyable, Movable):
    """Element of GF(2^255 - 19) in five 51-bit limbs (each limb kept below 2^52)."""

    var v: List[UInt64]

    def __init__(out self, var v: List[UInt64]):
        self.v = v^


def fe_zero() -> Fe:
    return Fe([UInt64(0), UInt64(0), UInt64(0), UInt64(0), UInt64(0)])


def fe_one() -> Fe:
    return Fe([UInt64(1), UInt64(0), UInt64(0), UInt64(0), UInt64(0)])


def fe_d() -> Fe:
    # d = -121665 / 121666 mod p.
    return Fe([
        UInt64(0x34DCA135978A3),
        UInt64(0x1A8283B156EBD),
        UInt64(0x5E7A26001C029),
        UInt64(0x739C663A03CBB),
        UInt64(0x52036CEE2B6FF),
    ])


def fe_two_d() -> Fe:
    return Fe([
        UInt64(0x69B9426B2F159),
        UInt64(0x35050762ADD7A),
        UInt64(0x3CF44C0038052),
        UInt64(0x6738CC7407977),
        UInt64(0x2406D9DC56DFF),
    ])


def fe_sqrt_m1() -> Fe:
    # Principal square root of -1 mod p: 2^((p - 1) / 4) mod p.
    return Fe([
        UInt64(0x61B274A0EA0B0),
        UInt64(0x0D5A5FC8F189D),
        UInt64(0x7EF5E9CBD0C60),
        UInt64(0x78595A6804C9E),
        UInt64(0x2B8324804FC1D),
    ])


def _load_le64(b: List[UInt8], offset: Int) -> UInt64:
    var v: UInt64 = 0
    for i in range(8):
        v = v | (UInt64(b[offset + i]) << UInt64(8 * i))
    return v


def _bytes_to_u64x4(b: List[UInt8]) -> List[UInt64]:
    return [_load_le64(b, 0), _load_le64(b, 8), _load_le64(b, 16), _load_le64(b, 24)]


def _u64x4_to_bytes(limbs: List[UInt64]) -> List[UInt8]:
    var out = List[UInt8](length=32, fill=UInt8(0))
    for i in range(4):
        for j in range(8):
            out[i * 8 + j] = UInt8((limbs[i] >> UInt64(8 * j)) & 0xFF)
    return out^


def _zeros(n: Int) -> List[UInt8]:
    return List[UInt8](length=n, fill=UInt8(0))


def _cat(a: List[UInt8], b: List[UInt8], c: List[UInt8]) -> List[UInt8]:
    var out = List[UInt8](capacity=len(a) + len(b) + len(c))
    for x in a:
        out.append(x)
    for x in b:
        out.append(x)
    for x in c:
        out.append(x)
    return out^


def _slice(src: List[UInt8], start: Int, end: Int) -> List[UInt8]:
    var out = List[UInt8](capacity=end - start)
    for i in range(start, end):
        out.append(src[i])
    return out^


def _ct_eq(a: List[UInt8], b: List[UInt8]) -> Bool:
    if len(a) != len(b):
        return False
    var diff: UInt8 = 0
    for i in range(len(a)):
        diff = diff | (a[i] ^ b[i])
    return diff == 0


def _borrow_out(x: UInt64, y: UInt64, d: UInt64) -> UInt64:
    # Borrow out of bit 63 for d = x - y (Hacker's Delight form, branch-free).
    return (((~x) & y) | ((~(x ^ y)) & d)) >> 63


def _sub_with_borrow(a: List[UInt64], b: List[UInt64]) -> Tuple[List[UInt64], UInt64]:
    var out = List[UInt64](length=4, fill=UInt64(0))
    var borrow: UInt64 = 0
    for i in range(4):
        var d1 = a[i] - b[i]
        var b1 = _borrow_out(a[i], b[i], d1)
        var d2 = d1 - borrow
        var b2 = _borrow_out(d1, borrow, d2)
        out[i] = d2
        borrow = b1 | b2
    return (out^, borrow)


def _ct_sub_l_if_ge(a: List[UInt64]) -> List[UInt64]:
    var res = _sub_with_borrow(a, _l_limbs())
    var diff = res[0].copy()
    var borrow = res[1]
    # keep_diff is all ones when a >= L (no borrow), else zero.
    var keep = UInt64(0) - (borrow ^ 1)
    var out = List[UInt64](length=4, fill=UInt64(0))
    for i in range(4):
        out[i] = (a[i] & ~keep) | (diff[i] & keep)
    return out^


def _reduce_512_mod_l(bytes: List[UInt8]) -> List[UInt8]:
    # Constant-time reduction of a 512-bit little-endian integer modulo L.
    var acc = List[UInt64](length=4, fill=UInt64(0))
    var i = len(bytes) - 1
    while i >= 0:
        var byte = bytes[i]
        var bit = 7
        while bit >= 0:
            var b = UInt64((byte >> UInt8(bit)) & 1)
            # acc < L < 2^253, so doubling plus one stays below 2^254.
            var c0 = acc[0] >> 63
            var c1 = acc[1] >> 63
            var c2 = acc[2] >> 63
            acc[0] = (acc[0] << 1) | b
            acc[1] = (acc[1] << 1) | c0
            acc[2] = (acc[2] << 1) | c1
            acc[3] = (acc[3] << 1) | c2
            acc = _ct_sub_l_if_ge(acc)
            bit -= 1
        i -= 1
    return _u64x4_to_bytes(acc)


def _fe_reduce(var h: List[UInt64]) -> Fe:
    for i in range(4):
        var c = h[i] >> 51
        h[i] = h[i] & MASK51
        h[i + 1] = h[i + 1] + c
    var c4 = h[4] >> 51
    h[4] = h[4] & MASK51
    h[0] = h[0] + c4 * 19
    var c0 = h[0] >> 51
    h[0] = h[0] & MASK51
    h[1] = h[1] + c0
    return Fe(h^)


def fe_from_bytes(b: List[UInt8]) -> Fe:
    var h0 = _load_le64(b, 0) & MASK51
    var h1 = (_load_le64(b, 6) >> 3) & MASK51
    var h2 = (_load_le64(b, 12) >> 6) & MASK51
    var h3 = (_load_le64(b, 19) >> 1) & MASK51
    var h4 = (_load_le64(b, 24) >> 12) & MASK51
    return Fe([h0, h1, h2, h3, h4])


def fe_to_bytes(f: Fe) -> List[UInt8]:
    var h = _fe_reduce(_fe_reduce(f.v.copy()).v.copy()).v.copy()
    # q = 1 iff h >= p = 2^255 - 19.
    var q = (h[0] + 19) >> 51
    q = (h[1] + q) >> 51
    q = (h[2] + q) >> 51
    q = (h[3] + q) >> 51
    q = (h[4] + q) >> 51
    h[0] = h[0] + 19 * q
    for i in range(4):
        var c = h[i] >> 51
        h[i] = h[i] & MASK51
        h[i + 1] = h[i + 1] + c
    h[4] = h[4] & MASK51
    var s0 = h[0] | (h[1] << 51)
    var s1 = (h[1] >> 13) | (h[2] << 38)
    var s2 = (h[2] >> 26) | (h[3] << 25)
    var s3 = (h[3] >> 39) | (h[4] << 12)
    return _u64x4_to_bytes([s0, s1, s2, s3])


def fe_add(a: Fe, b: Fe) -> Fe:
    return _fe_reduce([
        a.v[0] + b.v[0],
        a.v[1] + b.v[1],
        a.v[2] + b.v[2],
        a.v[3] + b.v[3],
        a.v[4] + b.v[4],
    ])


def fe_sub(a: Fe, b: Fe) -> Fe:
    var two_p = _two_p()
    return _fe_reduce([
        a.v[0] + two_p[0] - b.v[0],
        a.v[1] + two_p[1] - b.v[1],
        a.v[2] + two_p[2] - b.v[2],
        a.v[3] + two_p[3] - b.v[3],
        a.v[4] + two_p[4] - b.v[4],
    ])


def fe_negate(a: Fe) -> Fe:
    return fe_sub(fe_zero(), a)


def fe_mul(a: Fe, b: Fe) -> Fe:
    var a0 = UInt128(a.v[0])
    var a1 = UInt128(a.v[1])
    var a2 = UInt128(a.v[2])
    var a3 = UInt128(a.v[3])
    var a4 = UInt128(a.v[4])
    var b0 = UInt128(b.v[0])
    var b1 = UInt128(b.v[1])
    var b2 = UInt128(b.v[2])
    var b3 = UInt128(b.v[3])
    var b4 = UInt128(b.v[4])
    var b1_19 = b1 * 19
    var b2_19 = b2 * 19
    var b3_19 = b3 * 19
    var b4_19 = b4 * 19

    var t0 = a0 * b0 + a1 * b4_19 + a2 * b3_19 + a3 * b2_19 + a4 * b1_19
    var t1 = a0 * b1 + a1 * b0 + a2 * b4_19 + a3 * b3_19 + a4 * b2_19
    var t2 = a0 * b2 + a1 * b1 + a2 * b0 + a3 * b4_19 + a4 * b3_19
    var t3 = a0 * b3 + a1 * b2 + a2 * b1 + a3 * b0 + a4 * b4_19
    var t4 = a0 * b4 + a1 * b3 + a2 * b2 + a3 * b1 + a4 * b0

    var mask = UInt128(MASK51)
    t1 = t1 + (t0 >> 51)
    t0 = t0 & mask
    t2 = t2 + (t1 >> 51)
    t1 = t1 & mask
    t3 = t3 + (t2 >> 51)
    t2 = t2 & mask
    t4 = t4 + (t3 >> 51)
    t3 = t3 & mask
    t0 = t0 + (t4 >> 51) * 19
    t4 = t4 & mask
    t1 = t1 + (t0 >> 51)
    t0 = t0 & mask

    return Fe([UInt64(t0), UInt64(t1), UInt64(t2), UInt64(t3), UInt64(t4)])


def fe_square(a: Fe) -> Fe:
    return fe_mul(a, a)


def fe_pow2k(var a: Fe, k: Int) -> Fe:
    for _ in range(k):
        a = fe_square(a)
    return a^


def _fe_pow22501(a: Fe) -> Tuple[Fe, Fe]:
    # Returns (a^(2^250 - 1), a^11).
    var t0 = fe_square(a)
    var t1 = fe_pow2k(t0.copy(), 2)
    var t2 = fe_mul(a, t1)
    var t3 = fe_mul(t0, t2)
    var t5 = fe_mul(t2, fe_square(t3))
    var t6 = fe_mul(fe_pow2k(t5.copy(), 5), t5)
    var t7 = fe_mul(fe_pow2k(t6.copy(), 10), t6)
    var t8 = fe_mul(fe_pow2k(t7.copy(), 20), t7)
    var t9 = fe_mul(fe_pow2k(t8.copy(), 10), t6)
    var t10 = fe_mul(fe_pow2k(t9.copy(), 50), t9)
    var t11 = fe_mul(fe_pow2k(t10.copy(), 100), t10)
    var t12 = fe_mul(fe_pow2k(t11.copy(), 50), t9)
    return (t12^, t3^)


def fe_invert(a: Fe) -> Fe:
    # a^(p - 2) = a^(2^255 - 21).
    var r = _fe_pow22501(a.copy())
    return fe_mul(fe_pow2k(r[0].copy(), 5), r[1].copy())


def fe_pow_p58(a: Fe) -> Fe:
    # a^((p - 5) / 8) = a^(2^252 - 3).
    var r = _fe_pow22501(a.copy())
    return fe_mul(fe_pow2k(r[0].copy(), 2), a)


def fe_ct_select(a: Fe, b: Fe, mask: UInt64) -> Fe:
    var out = List[UInt64](length=5, fill=UInt64(0))
    for i in range(5):
        out[i] = (a.v[i] & ~mask) | (b.v[i] & mask)
    return Fe(out^)


struct Point(Copyable, Movable):
    """Extended twisted Edwards point (X : Y : Z : T) with x = X/Z, y = Y/Z, x*y = T/Z."""

    var x: Fe
    var y: Fe
    var z: Fe
    var t: Fe

    def __init__(out self, var x: Fe, var y: Fe, var z: Fe, var t: Fe):
        self.x = x^
        self.y = y^
        self.z = z^
        self.t = t^

    @staticmethod
    def decompress_strict(pt: List[UInt8]) -> Bool:
        """True iff pt is a canonical, on-curve encoding of a point (RFC 8032 section 5.1.3)."""
        var out = point_identity()
        return point_decompress(pt, out)


def point_identity() -> Point:
    return Point(fe_zero(), fe_one(), fe_one(), fe_zero())


def point_base() -> Point:
    # RFC 8032 section 5.1 base point B (y = 4/5 mod p, even x).
    var bx = Fe([
        UInt64(0x62D608F25D51A),
        UInt64(0x412A4B4F6592A),
        UInt64(0x75B7171A4B31D),
        UInt64(0x1FF60527118FE),
        UInt64(0x216936D3CD6E5),
    ])
    var by = Fe([
        UInt64(0x6666666666658),
        UInt64(0x4CCCCCCCCCCCC),
        UInt64(0x1999999999999),
        UInt64(0x3333333333333),
        UInt64(0x6666666666666),
    ])
    var bt = Fe([
        UInt64(0x68AB3A5B7DDA3),
        UInt64(0x00EEA2A5EADBB),
        UInt64(0x2AF8DF483C27E),
        UInt64(0x332B375274732),
        UInt64(0x67875F0FD78B7),
    ])
    return Point(bx^, by^, fe_one(), bt^)


def point_add(p: Point, q: Point) -> Point:
    # Complete unified addition (add-2008-hwcd-3), valid for all pairs including doubling.
    var a = fe_mul(fe_sub(p.y, p.x), fe_sub(q.y, q.x))
    var b = fe_mul(fe_add(p.y, p.x), fe_add(q.y, q.x))
    var c = fe_mul(fe_mul(p.t, fe_two_d()), q.t)
    var z1z2 = fe_mul(p.z, q.z)
    var d = fe_add(z1z2, z1z2)
    var e = fe_sub(b, a)
    var f = fe_sub(d, c)
    var g = fe_add(d, c)
    var h = fe_add(b, a)
    return Point(fe_mul(e, f), fe_mul(g, h), fe_mul(f, g), fe_mul(e, h))


def point_negate(p: Point) -> Point:
    return Point(fe_negate(p.x), p.y.copy(), p.z.copy(), fe_negate(p.t))


def point_ct_select(a: Point, b: Point, mask: UInt64) -> Point:
    return Point(
        fe_ct_select(a.x, b.x, mask),
        fe_ct_select(a.y, b.y, mask),
        fe_ct_select(a.z, b.z, mask),
        fe_ct_select(a.t, b.t, mask),
    )


def point_scalar_mul(p: Point, scalar_le: List[UInt8]) -> Point:
    # Constant-time 256-bit scalar multiplication [scalar_le]p.
    var acc = point_identity()
    var addend = p.copy()
    for byte in scalar_le:
        for bit in range(8):
            var mask = UInt64(0) - UInt64((byte >> UInt8(bit)) & 1)
            var total = point_add(acc, addend)
            acc = point_ct_select(acc, total, mask)
            addend = point_add(addend, addend)
    return acc^


def point_compress(p: Point) -> List[UInt8]:
    var z_inv = fe_invert(p.z)
    var x = fe_to_bytes(fe_mul(p.x, z_inv))
    var y = fe_to_bytes(fe_mul(p.y, z_inv))
    y[31] = y[31] | ((x[0] & 1) << 7)
    return y^


def point_decompress(bytes: List[UInt8], mut out: Point) -> Bool:
    """Strict RFC 8032 section 5.1.3 decompression: rejects y >= p, non-canonical -0, off-curve."""
    if len(bytes) != 32:
        return False
    var y_limbs = _bytes_to_u64x4(bytes)
    y_limbs[3] = y_limbs[3] & UInt64(0x7FFFFFFFFFFFFFFF)
    var p_check = _sub_with_borrow(y_limbs, _p_limbs())
    if p_check[1] == 0:
        return False
    var sign = bytes[31] >> 7
    var y = fe_from_bytes(bytes)
    var y2 = fe_square(y.copy())
    var u = fe_sub(y2.copy(), fe_one())
    var v = fe_add(fe_mul(y2, fe_d()), fe_one())
    var v3 = fe_mul(fe_square(v.copy()), v.copy())
    var v7 = fe_mul(fe_square(v3.copy()), v.copy())
    var x = fe_mul(fe_mul(u.copy(), v3), fe_pow_p58(fe_mul(u.copy(), v7)))

    var vx2 = fe_to_bytes(fe_mul(v, fe_square(x.copy())))
    if not _ct_eq(vx2, fe_to_bytes(u.copy())):
        if _ct_eq(vx2, fe_to_bytes(fe_negate(u))):
            x = fe_mul(x, fe_sqrt_m1())
        else:
            return False
    var x_bytes = fe_to_bytes(x.copy())
    if _ct_eq(x_bytes, _zeros(32)) and sign == 1:
        return False
    if (x_bytes[0] & 1) != sign:
        x = fe_negate(x)
    var t = fe_mul(x.copy(), y.copy())
    out = Point(x^, y^, fe_one(), t^)
    return True


def point_is_small_order(p: Point) -> Bool:
    # True iff [8]p == O, i.e. p is one of the 8 torsion points.
    var p2 = point_add(p.copy(), p.copy())
    var p4 = point_add(p2.copy(), p2.copy())
    var p8 = point_add(p4.copy(), p4.copy())
    return _ct_eq(fe_to_bytes(p8.x.copy()), _zeros(32)) and _ct_eq(
        fe_to_bytes(p8.y.copy()), fe_to_bytes(p8.z.copy())
    )


def _scalar_mul_add_mod_l(r: List[UInt8], k: List[UInt8], a: List[UInt8]) -> List[UInt8]:
    # (r + k * a) mod L, returned as 32 little-endian bytes.
    var r_limbs = _bytes_to_u64x4(r)
    var k_limbs = _bytes_to_u64x4(k)
    var a_limbs = _bytes_to_u64x4(a)
    var wide = List[UInt64](length=8, fill=UInt64(0))
    for i in range(4):
        wide[i] = r_limbs[i]
    for i in range(4):
        var carry = UInt128(0)
        for j in range(4):
            var prod = UInt128(k_limbs[i]) * UInt128(a_limbs[j]) + UInt128(wide[i + j]) + carry
            wide[i + j] = UInt64(prod & MASK64)
            carry = prod >> 64
        wide[i + 4] = UInt64((UInt128(wide[i + 4]) + carry) & MASK64)
    var wide_bytes = List[UInt8](length=64, fill=UInt8(0))
    for i in range(8):
        for j in range(8):
            wide_bytes[i * 8 + j] = UInt8((wide[i] >> UInt64(8 * j)) & 0xFF)
    return _reduce_512_mod_l(wide_bytes)


def _sha512_of(data: List[UInt8]) -> List[UInt8]:
    return sha512(Span(data))


def verify_strict(public_key: List[UInt8], message: List[UInt8], signature: List[UInt8]) -> Bool:
    """Strictly verifies a 64-byte Ed25519 signature over message against public_key."""
    if len(public_key) != 32 or len(signature) != 64:
        return False
    var r_bytes = _slice(signature, 0, 32)
    var s_bytes = _slice(signature, 32, 64)

    var s_check = _sub_with_borrow(_bytes_to_u64x4(s_bytes), _l_limbs())
    if s_check[1] == 0:
        return False

    var a_point = point_identity()
    if not point_decompress(public_key, a_point):
        return False
    var r_point = point_identity()
    if not point_decompress(r_bytes, r_point):
        return False
    if point_is_small_order(a_point) or point_is_small_order(r_point):
        return False

    var k_hash = _sha512_of(_cat(r_bytes, public_key, message))
    var k_bytes = _reduce_512_mod_l(k_hash)

    var lhs = point_scalar_mul(point_base(), s_bytes)
    var rhs = point_scalar_mul(point_negate(a_point), k_bytes)
    var expected_r = point_compress(point_add(lhs, rhs))
    return _ct_eq(expected_r, r_bytes)


def _expand_secret(secret_key: List[UInt8]) -> Tuple[List[UInt8], List[UInt8]]:
    # Returns (clamped scalar a, hash suffix h[32:64]) from the 32-byte RFC 8032 seed.
    var h = _sha512_of(secret_key.copy())
    var a = _slice(h, 0, 32)
    a[0] = a[0] & 248
    a[31] = (a[31] & 63) | 64
    return (a^, _slice(h, 32, 64))


def public_key_from_secret(secret_key: List[UInt8]) -> List[UInt8]:
    """Derives the 32-byte Ed25519 public key from a 32-byte RFC 8032 secret seed."""
    var expanded = _expand_secret(secret_key)
    return point_compress(point_scalar_mul(point_base(), expanded[0]))


def sign_message(secret_key: List[UInt8], message: List[UInt8]) -> List[UInt8]:
    """Produces a deterministic 64-byte RFC 8032 Ed25519 signature over message."""
    var expanded = _expand_secret(secret_key)
    var a = expanded[0].copy()
    var suffix = expanded[1].copy()
    var public_key = point_compress(point_scalar_mul(point_base(), a))

    var r_digest = _sha512_of(_cat(suffix, message, List[UInt8]()))
    var r = _reduce_512_mod_l(r_digest)
    var r_enc = point_compress(point_scalar_mul(point_base(), r))

    var k_digest = _sha512_of(_cat(r_enc, public_key, message))
    var k = _reduce_512_mod_l(k_digest)

    var s = _scalar_mul_add_mod_l(r, k, a)
    return _cat(r_enc, s, List[UInt8]())
