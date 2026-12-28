# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-update/src/ed25519_tests.rs
# (6 tests: RFC 8032 section 7.1 vectors, bit flips, S >= L malleability, small-order torsion points,
# non-canonical point encodings, sign and derive). Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Runs against rune_update/ed25519.mojo: verify_strict, public_key_from_secret, sign_message and
# Point.decompress_strict. Upstream's "#[cfg(feature = "ed25519-sign")]" gate has no Mojo equivalent,
# so the sign test is ported unconditionally (ed25519.mojo always includes signing). The upstream
# private helpers (L_U64, bytes_to_u64x4, u64x4_to_bytes) are replaced by the little-endian byte
# form of L, computed in this file.
from std.testing import TestSuite, assert_equal, assert_true

from rune_update.ed25519 import Point, public_key_from_secret, sign_message, verify_strict
from rune_update.model import encode_hex


def _nib(b: UInt8) raises -> Int:
    if b >= 48 and b <= 57:
        return Int(b) - 48
    if b >= 97 and b <= 102:
        return Int(b) - 87
    if b >= 65 and b <= 70:
        return Int(b) - 55
    raise Error("bad hex digit")


def _unhex(s: String) raises -> List[UInt8]:
    var src = s.as_bytes()
    var out = List[UInt8]()
    var i = 0
    while i + 1 < len(src):
        out.append(UInt8(_nib(src[i]) * 16 + _nib(src[i + 1])))
        i += 2
    return out^


def _rfc_pk(i: Int) raises -> List[UInt8]:
    if i == 0:
        return _unhex("d75a980182b10ab7d54bfed3c964073a0ee172f3daa62325af021a68f707511a")
    if i == 1:
        return _unhex("3d4017c3e843895a92b70aa74d1b7ebc9c982ccf2ec4968cc0cd55f12af4660c")
    if i == 2:
        return _unhex("fc51cd8e6218a1a38da47ed00230f0580816ed13ba3303ac5deb911548908025")
    return _unhex("ec172b93ad5e563bf4932c70e1245034c35467ef2efd4d64ebf819683467e2bf")


def _rfc_msg(i: Int) raises -> List[UInt8]:
    if i == 0:
        return List[UInt8]()
    if i == 1:
        return _unhex("72")
    if i == 2:
        return _unhex("af82")
    return _unhex(
        "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a"
        "2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f"
    )


def _rfc_sig(i: Int) raises -> List[UInt8]:
    if i == 0:
        return _unhex(
            "e5564300c360ac729086e2cc806e828a84877f1eb8e5d974d873e06522490155"
            "5fb8821590a33bacc61e39701cf9b46bd25bf5f0595bbe24655141438e7a100b"
        )
    if i == 1:
        return _unhex(
            "92a009a9f0d4cab8720e820b5f642540a2b27b5416503f8fb3762223ebdb69da"
            "085ac1e43e15996e458f3613d0f11d8c387b2eaeb4302aeeb00d291612bb0c00"
        )
    if i == 2:
        return _unhex(
            "6291d657deec24024827e69c3abe01a30ce548a284743a445e3680d7db5ac3ac"
            "18ff9b538d16f290ae67f760984dc6594a7c15e9716ed28dc027beceea1ec40a"
        )
    return _unhex(
        "dc2a4459e7369633a52b1bf277839a00201009a3efbf3ecb69bea2186c26b589"
        "09351fc9ac90b3ecfdfbc7c66431e0303dca179c138ac17ad9bef1177331a704"
    )


def _rfc_sk(i: Int) raises -> List[UInt8]:
    if i == 0:
        return _unhex("9d61b19deffd5a60ba844af492ec2cc44449c5697b326919703bac031cae7f60")
    if i == 1:
        return _unhex("4ccd089b28ff96da9db6c346ec114e0f5b8a319f35aba624da8cf6ed4fb8a6fb")
    if i == 2:
        return _unhex("c5aa8df43f9f837bedb7442f31dcb7b166d38535076f094b85ce3a2e0b4458f7")
    return _unhex("833fe62409237b9d62ec77587520911e9a759cec1d19755b7da901b96dca3d42")


def _rfc_name(i: Int) -> String:
    if i == 0:
        return "RFC 8032 section 7.1 TEST 1"
    if i == 1:
        return "RFC 8032 section 7.1 TEST 2"
    if i == 2:
        return "RFC 8032 section 7.1 TEST 3"
    return "RFC 8032 section 7.1 TEST SHA(abc)"


def _l_le() raises -> List[UInt8]:
    # Group order L = 2^252 + 27742317777372353535851937790883648493, little-endian.
    return _unhex("edd3f55c1a631258d69cf7a2def9de1400000000000000000000000000000010")


def _torsion_hex() -> List[String]:
    return [
        "0000000000000000000000000000000000000000000000000000000000000000",
        "0000000000000000000000000000000000000000000000000000000000000080",
        "0100000000000000000000000000000000000000000000000000000000000000",
        "26e8958fc2b227b045c3f489f2ef98f0d5dfac05d3c63339b13802886d53fc05",
        "26e8958fc2b227b045c3f489f2ef98f0d5dfac05d3c63339b13802886d53fc85",
        "c7176a703d4dd84fba3c0b760d10670f2a2053fa2c39ccc64ec7fd7792ac037a",
        "c7176a703d4dd84fba3c0b760d10670f2a2053fa2c39ccc64ec7fd7792ac03fa",
        "ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f",
    ]


def test_rfc8032_section_7_1_verify_vectors() raises:
    for i in range(4):
        var pk = _rfc_pk(i)
        var msg = _rfc_msg(i)
        var sig = _rfc_sig(i)
        assert_true(verify_strict(pk, msg, sig), _rfc_name(i) + " must verify")
        # Wrong message must fail.
        var bad_msg = msg.copy()
        bad_msg.append(UInt8(0))
        assert_true(not verify_strict(pk, bad_msg, sig), _rfc_name(i) + " wrong message must fail")


def test_rejects_flipped_bits_in_key_and_signature() raises:
    var pk = _rfc_pk(2)
    var msg = _rfc_msg(2)
    var sig = _rfc_sig(2)
    var idxs = List[Int]()
    for v in [0, 1, 15, 31, 32, 47, 63]:
        idxs.append(v)
    var masks = List[UInt8]()
    masks.append(UInt8(0x01))
    masks.append(UInt8(0x80))
    for byte_idx in idxs:
        for mask in masks:
            var bad_sig = sig.copy()
            bad_sig[byte_idx] = bad_sig[byte_idx] ^ mask
            assert_true(not verify_strict(pk, msg, bad_sig), "sig flip must fail")
    for byte_idx in [0, 15, 31]:
        var bad_pk = pk.copy()
        bad_pk[byte_idx] = bad_pk[byte_idx] ^ UInt8(0x01)
        assert_true(not verify_strict(bad_pk, msg, sig), "pk flip must fail")


def test_rejects_non_canonical_scalars_and_s_plus_l_malleability() raises:
    var pk = _rfc_pk(0)
    var msg = _rfc_msg(0)
    var sig = _rfc_sig(0)
    var l_bytes = _l_le()

    # S = S + L (classic Ed25519 signature malleability), byte-wise little-endian add with carry.
    var malleable = sig.copy()
    var carry = 0
    for i in range(32):
        var v = Int(sig[32 + i]) + Int(l_bytes[i]) + carry
        malleable[32 + i] = UInt8(v & 0xFF)
        carry = v >> 8
    assert_equal(carry, 0)
    assert_true(not verify_strict(pk, msg, malleable), "S + L must fail")

    # S == L, S == L + 1, and S == 2^256 - 1.
    var s_eq_l = sig.copy()
    for i in range(32):
        s_eq_l[32 + i] = l_bytes[i]
    assert_true(not verify_strict(pk, msg, s_eq_l), "S == L must fail")

    var s_gt_l = sig.copy()
    for i in range(32):
        s_gt_l[32 + i] = l_bytes[i]
    s_gt_l[32] = s_gt_l[32] + UInt8(1)
    assert_true(not verify_strict(pk, msg, s_gt_l), "S == L + 1 must fail")

    var s_max = sig.copy()
    for i in range(32):
        s_max[32 + i] = UInt8(0xFF)
    assert_true(not verify_strict(pk, msg, s_max), "S == MAX must fail")


def test_rejects_all_small_order_torsion_points_for_a_and_r() raises:
    var valid_pk = _rfc_pk(0)
    var zero_s = List[UInt8](length=32, fill=UInt8(0))
    var zero_sig = List[UInt8](length=64, fill=UInt8(0))
    var anything = _unhex("616e797468696e67")  # "anything"
    for t_hex in _torsion_hex():
        var t = _unhex(t_hex)
        var sig = List[UInt8](length=64, fill=UInt8(0))
        for i in range(32):
            sig[i] = t[i]
            sig[32 + i] = zero_s[i]
        # Under cofactored verification, [8]([0]B) == [8](T + [k]T) == O would pass.
        assert_true(not verify_strict(t, anything, sig), "torsion key+R must fail")
        assert_true(not verify_strict(t, anything, zero_sig), "torsion key must fail")
        assert_true(not verify_strict(valid_pk, anything, sig), "torsion R must fail")

    # Identity A = (0, 1), R = (0, 1), S = 0: strict mode must reject small-order A and R.
    var id_sig = List[UInt8](length=64, fill=UInt8(0))
    id_sig[0] = UInt8(1)
    var id_pk = List[UInt8](length=32, fill=UInt8(0))
    id_pk[0] = UInt8(1)
    assert_true(not verify_strict(id_pk, List[UInt8](), id_sig))


def test_rejects_non_canonical_point_encodings() raises:
    var valid_pk = _rfc_pk(0)
    var valid_sig = _rfc_sig(0)
    # y == p, y == p + 1, y == 2^255 - 1, and x == 0 with sign bit 1.
    var bad_points = List[String]()
    bad_points.append("edffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f")
    bad_points.append("eeffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f")
    bad_points.append("ffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff7f")
    bad_points.append("0100000000000000000000000000000000000000000000000000000000000080")
    bad_points.append("ecffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffff")
    for hex in bad_points:
        var pt = _unhex(hex)
        assert_true(not Point.decompress_strict(pt), "non-canonical point must fail decompression")
        assert_true(not verify_strict(pt, List[UInt8](), valid_sig))
        var bad_sig = valid_sig.copy()
        for i in range(32):
            bad_sig[i] = pt[i]
        assert_true(not verify_strict(valid_pk, List[UInt8](), bad_sig))


def test_rfc8032_section_7_1_sign_and_derive_vectors() raises:
    for i in range(4):
        var sk = _rfc_sk(i)
        var pk = public_key_from_secret(sk)
        assert_equal(encode_hex(pk), encode_hex(_rfc_pk(i)), _rfc_name(i) + " public key mismatch")
        var sig = sign_message(sk, _rfc_msg(i))
        assert_equal(encode_hex(sig), encode_hex(_rfc_sig(i)), _rfc_name(i) + " signature mismatch")
        assert_true(verify_strict(pk, _rfc_msg(i), sig), _rfc_name(i) + " roundtrip failed")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
