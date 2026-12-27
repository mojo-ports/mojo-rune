# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-sha/tests/vectors.rs and src/sha256.rs tests
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_equal, assert_true, assert_false, assert_raises, TestSuite
from rune_sha.sha_ct import constant_time_eq, hex_lower, hex_lower_into, hex_lower_32, hex_lower_64
from rune_sha.sha_sha256 import Sha256, sha256
from rune_sha.sha_sha512 import Sha512, sha512
from rune_sha.sha_hmac import *


def bs(s: String) -> List[UInt8]:
    return List[UInt8](s.as_bytes())


def filled(n: Int, v: UInt8) -> List[UInt8]:
    return List[UInt8](length=n, fill=v)


def to_hex(bytes: List[UInt8]) raises -> String:
    var buf = List[UInt8](length=len(bytes) * 2, fill=0)
    return hex_lower_into(bytes, buf)


@fieldwise_init
struct FV(Copyable):
    var input: List[UInt8]
    var want_256: String
    var want_512: String


@fieldwise_init
struct BB(Copyable):
    var length: Int
    var want_256: String
    var want_512: String


@fieldwise_init
struct HV(Copyable):
    var key: List[UInt8]
    var data: List[UInt8]
    var want_256: String
    var want_512: String


def test_sha256_and_sha512_fips_180_4_vectors() raises:
    var msg_448 = "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"
    var msg_896 = "abcdefghbcdefghicdefghijdefghijkefghijklfghijklmghijklmnhijklmnoijklmnopjklmnopqklmnopqrlmnopqrsmnopqrstnopqrstu"
    var cases = List[FV]()
    cases.append(FV(bs(""), "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855", "cf83e1357eefb8bdf1542850d66d8007d620e4050b5715dc83f4a921d36ce9ce47d0d13c5d85f2b0ff8318d2877eec2f63b931bd47417a81a538327af927da3e"))
    cases.append(FV(bs("abc"), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad", "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f"))
    cases.append(FV(bs(msg_448), "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1", "204a8fc6dda82f0a0ced7beb8e08a41657c16ef468b228a8279be331a703c33596fd15c13b1b07f9aa1d3bea57789ca031ad85c7a71dd70354ec631238ca3445"))
    cases.append(FV(bs(msg_896), "cf5b16a778af8380036ce59e7b0492370b249b11e8f07a51afac45037afee9d1", "8e959b75dae313da8cf4f72814fc143f8f7779c6eb9f7fa17299aeadb6889018501d289e4900f7e4331b99dec4b5433ac7d329eeb6dd26545e96e55b874be909"))
    for c in cases:
        assert_equal(to_hex(sha256(c.input)), c.want_256)
        assert_equal(to_hex(Sha256.digest(c.input)), c.want_256)
        assert_equal(to_hex(sha512(c.input)), c.want_512)
        assert_equal(to_hex(Sha512.digest(c.input)), c.want_512)


def test_sha256_and_sha512_million_a() raises:
    var million = filled(1_000_000, UInt8(ord("a")))
    var want_256 = "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0"
    var want_512 = "e718483d0ce769644e2e42c7bc15b4638e1f98b13b2044285632a803afa973ebde0ff244877ea60a4cb0432ce577c31beb009c5c2c49aa2e4eadb217ad8cc09b"
    assert_equal(to_hex(sha256(million)), want_256)
    assert_equal(to_hex(sha512(million)), want_512)
    var h256 = Sha256()
    var h512 = Sha512()
    for i in range(1000):
        h256.update(Span(million)[i * 1000 : (i + 1) * 1000])
        h512.update(Span(million)[i * 1000 : (i + 1) * 1000])
    assert_equal(to_hex(h256^.finalize()), want_256)
    assert_equal(to_hex(h512^.finalize()), want_512)
    # Unaligned streaming (sha256.rs unit test): 17 + rest split at 500_001.
    var h = Sha256()
    h.update(Span(million)[:17])
    h.update(Span(million)[17:500_001])
    h.update(Span(million)[500_001:])
    assert_equal(to_hex(h^.finalize()), want_256)


def test_sha256_and_sha512_block_boundaries() raises:
    var cases = List[BB]()
    cases.append(BB(55, "9f4390f8d30c2dd92ec9f095b65e2b9ae9b0a925a5258e241c9f1e910f734318", "b0220c772cbf6c1822e2cb38a437d0e1d58772417a4bbb21c961364f8b6143e05aa6316dca8d1d7b19e16448419076395f6086cb55101fbd6d5497b148e1745f"))
    cases.append(BB(56, "b35439a4ac6f0948b6d6f9e3c6af0f5f590ce20f1bde7090ef7970686ec6738a", "962b64aae357d2a4fee3ded8b539bdc9d325081822b0bfc55583133aab44f18bafe11d72a7ae16c79ce2ba620ae2242d5144809161945f1367f41b3972e26e04"))
    cases.append(BB(63, "7d3e74a05d7db15bce4ad9ec0658ea98e3f06eeecf16b4c6fff2da457ddc2f34", "c1b0f5c6d3b03dfe4a2602e67242f54e344090b66e01100a469b129f583f016c7e27dddeaa438393dcc7ec54b0b57c9ba7af007f9b56db5f6fb677d972a31362"))
    cases.append(BB(64, "ffe054fe7ae0cb6dc65c3af9b61d5209f439851db43d0ba5997337df154668eb", "01d35c10c6c38c2dcf48f7eebb3235fb5ad74a65ec4cd016e2354c637a8fb49b695ef3c1d6f7ae4cd74d78cc9c9bcac9d4f23a73019998a7f73038a5c9b2dbde"))
    cases.append(BB(111, "6374f73208854473827f6f6a3f43b1f53eaa3b82c21c1a6d69a2110b2a79baad", "fa9121c7b32b9e01733d034cfc78cbf67f926c7ed83e82200ef86818196921760b4beff48404df811b953828274461673c68d04e297b0eb7b2b4d60fc6b566a2"))
    cases.append(BB(112, "f54353008a2553262ecdc4a34749563ba0950e8b0fc8652780b0a614b99683c1", "c01d080efd492776a1c43bd23dd99d0a2e626d481e16782e75d54c2503b5dc32bd05f0f1ba33e568b88fd2d970929b719ecbb152f58f130a407c8830604b70ca"))
    cases.append(BB(127, "c57e9278af78fa3cab38667bef4ce29d783787a2f731d4e12200270f0c32320a", "828613968b501dc00a97e08c73b118aa8876c26b8aac93df128502ab360f91bab50a51e088769a5c1eff4782ace147dce3642554199876374291f5d921629502"))
    cases.append(BB(128, "6836cf13bac400e9105071cd6af47084dfacad4e5e302c94bfed24e013afb73e", "b73d1929aa615934e61a871596b3f3b33359f42b8175602e89f7e06e5f658a243667807ed300314b95cacdd579f3e33abdfbe351909519a846d465c59582f321"))
    for c in cases:
        var input = filled(c.length, UInt8(ord("a")))
        assert_equal(to_hex(sha256(input)), c.want_256)
        assert_equal(to_hex(sha512(input)), c.want_512)


def test_sha_incremental_chunking_clone_and_reset() raises:
    var data = List[UInt8]()
    for i in range(523):
        data.append(UInt8((i * 73 + 19) & 0xFF))
    var expected_256 = sha256(data)
    var expected_512 = sha512(data)
    var reuse_256 = Sha256()
    var reuse_512 = Sha512()
    var steps: List[Int] = [1, 2, 3, 7, 13, 31, 55, 56, 63, 64, 65, 111, 112, 127, 128, 129, 257]
    for step in steps:
        reuse_256.update(List[UInt8]())
        reuse_512.update(List[UInt8]())
        var i = 0
        while i < len(data):
            var e = min(i + step, len(data))
            reuse_256.update(Span(data)[i:e])
            reuse_256.update(List[UInt8]())
            reuse_512.update(Span(data)[i:e])
            reuse_512.update(List[UInt8]())
            i = e
        assert_true(reuse_256.finalize_reset() == expected_256)
        assert_true(reuse_512.finalize_reset() == expected_512)
    reuse_256.update(Span(data)[:100])
    reuse_256.reset()
    reuse_256.update(bs("abc"))
    assert_true(reuse_256^.finalize() == sha256(bs("abc")))
    reuse_512.update(Span(data)[:200])
    reuse_512.reset()
    reuse_512.update(bs("abc"))
    assert_true(reuse_512^.finalize() == sha512(bs("abc")))

    var arr = filled(32, 0x42)
    var base_256 = Sha256().chain_update(arr)
    var cloned_256 = base_256.copy().chain_update(data).finalize()
    var combined = arr.copy()
    combined.extend(data.copy())
    assert_true(cloned_256 == Sha256.digest(combined))
    assert_true(base_256^.finalize() == sha256(arr))
    var base_512 = Sha512().chain_update(arr)
    var cloned_512 = base_512.copy().chain_update(data).finalize()
    assert_true(cloned_512 == Sha512.digest(combined))
    assert_true(base_512^.finalize() == sha512(arr))


def test_matches_across_lengths_and_unaligned_streaming() raises:
    """Port of the sha256.rs unit test; the scalar reference is replaced by chunk-size invariance
    (one-shot vs split vs stepped streaming), since there is a single compress here."""
    var buf = List[UInt8](length=1024 + 17, fill=0)
    for i in range(len(buf)):
        buf[i] = UInt8((i * 73 + 29) & 0xFF)
    for length in range(1025):
        var off = length % 17
        var input = Span(buf)[off : off + length]
        var expected = sha256(input)
        var h = Sha256()
        var split1 = length // 5
        var split2 = split1 + (length - split1) // 3
        h.update(input[:split1])
        h.update(List[UInt8]())
        h.update(input[split1:split2])
        h.update(input[split2:])
        assert_true(h^.finalize() == expected)
    var input = Span(buf)[3:1027]
    var expected = sha256(input)
    var steps: List[Int] = [1, 2, 3, 7, 15, 16, 17, 31, 63, 64, 65, 127, 128, 129, 191, 192, 193, 255, 256, 257, 512, 1024]
    for step in steps:
        var h = Sha256()
        var i = 0
        while i < len(input):
            var e = min(i + step, len(input))
            h.update(input[i:e])
            i = e
        assert_true(h^.finalize() == expected)


def test_hmac_rfc_4231_vectors() raises:
    var k4 = List[UInt8]()
    for i in range(25):
        k4.append(UInt8(i + 1))
    var cases = List[HV]()
    cases.append(HV(filled(20, 0x0B), bs("Hi There"), "b0344c61d8db38535ca8afceaf0bf12b881dc200c9833da726e9376c2e32cff7", "87aa7cdea5ef619d4ff0b4241a1d6cb02379f4e2ce4ec2787ad0b30545e17cdedaa833b7d6b8a702038b274eaea3f4e4be9d914eeb61f1702e696c203a126854"))
    cases.append(HV(bs("Jefe"), bs("what do ya want for nothing?"), "5bdcc146bf60754e6a042426089575c75a003f089d2739839dec58b964ec3843", "164b7a7bfcf819e2e395fbe73b56e0a387bd64222e831fd610270cd7ea2505549758bf75c05a994a6d034f65f8f0e6fdcaeab1a34d4a6b4b636e070a38bce737"))
    cases.append(HV(filled(20, 0xAA), filled(50, 0xDD), "773ea91e36800e46854db8ebd09181a72959098b3ef8c122d9635514ced565fe", "fa73b0089d56a284efb0f0756c890be9b1b5dbdd8ee81a3655f83e33b2279d39bf3e848279a722c806b485a47e67c807b946a337bee8942674278859e13292fb"))
    cases.append(HV(k4.copy(), filled(50, 0xCD), "82558a389a443c0ea4cc819899f2083a85f0faa3e578f8077a2e3ff46729665b", "b0ba465637458c6990e5a8c5f61d4af7e576d97ff94b872de76f8050361ee3dba91ca5c11aa25eb4d679275cc5788063a5f19741120c4f2de2adebeb10a298dd"))
    cases.append(HV(filled(20, 0x0C), bs("Test With Truncation"), "a3b6167473100ee06e0c796c2955552bfa6f7c0a6a8aef8b93f860aab0cd20c5", "415fad6271580a531d4179bc891d87a650188707922a4fbb36663a1eb16da008711c5b50ddd0fc235084eb9d3364a1454fb2ef67cd1d29fe6773068ea266e96b"))
    cases.append(HV(filled(131, 0xAA), bs("Test Using Larger Than Block-Size Key - Hash Key First"), "60e431591ee0b67f0d8a26aacbf5b77f8e0bc6213728c5140546040f0ee37f54", "80b24263c7c1a3ebb71493c1dd7be8b49b46d1f41b4aeec1121b013783f8f3526b56d037e05f2598bd0fd2215d6a1e5295e64f73f63f0aec8b915a985d786598"))
    cases.append(HV(filled(131, 0xAA), bs("This is a test using a larger than block-size key and a larger than block-size data. The key needs to be hashed before being used by the HMAC algorithm."), "9b09ffa71b942fcb27635fbcd5b0e944bfdc63644f0713938a7f51535c3a35e2", "e37b6a775dc87dbaa4dfa9f96e5e3ffddebd71f8867289865df5a32d20cdc944b6022cac3c4982b10d5eeb55c3e4de15134676fb6de0446065c97440fa8c6a58"))
    for c in cases:
        var tag_256 = hmac_sha256(c.key, c.data)
        var tag_512 = hmac_sha512(c.key, c.data)
        assert_equal(to_hex(tag_256), c.want_256)
        assert_true(tag_256 == HmacSha256.mac(c.key, c.data))
        assert_equal(to_hex(tag_512), c.want_512)
        assert_true(tag_512 == HmacSha512.mac(c.key, c.data))

        var s256 = HmacSha256(c.key)
        var i = 0
        while i < len(c.data):
            var e = min(i + 5, len(c.data))
            s256.update(Span(c.data)[i:e])
            i = e
        assert_true(s256.copy().verify(tag_256))
        assert_false(s256.copy().verify(Span(tag_256)[:16]))
        var bad_256 = tag_256.copy()
        bad_256[31] ^= 1
        assert_false(s256^.verify(bad_256))

        var s512 = HmacSha512(c.key)
        i = 0
        while i < len(c.data):
            var e = min(i + 11, len(c.data))
            s512 = s512^.chain_update(Span(c.data)[i:e])
            i = e
        assert_true(s512.copy().verify(tag_512))
        var bad_512 = tag_512.copy()
        bad_512[0] ^= 0x80
        assert_false(s512^.verify(bad_512))

    assert_true(hmac_sha256(List[UInt8](), bs("msg")) == hmac_sha256(filled(64, 0), bs("msg")))
    var k65 = filled(65, 0x5A)
    assert_true(hmac_sha256(k65, bs("msg")) == hmac_sha256(sha256(k65), bs("msg")))
    assert_true(hmac_sha512(List[UInt8](), bs("msg")) == hmac_sha512(filled(128, 0), bs("msg")))
    var k129 = filled(129, 0x5A)
    assert_true(hmac_sha512(k129, bs("msg")) == hmac_sha512(sha512(k129), bs("msg")))


def expand_ok(prk: List[UInt8], info: List[UInt8], n: Int, sha512_: Bool) raises -> List[UInt8]:
    var okm = List[UInt8](length=n, fill=0)
    if sha512_:
        hkdf_expand_sha512(prk, info, okm)
    else:
        hkdf_expand(prk, info, okm)
    return okm^


def expand_fails(prk: List[UInt8], n: Int, sha512_: Bool) -> Bool:
    var okm = List[UInt8](length=n, fill=0)
    try:
        if sha512_:
            hkdf_expand_sha512(prk, bs(""), okm)
        else:
            hkdf_expand(prk, bs(""), okm)
    except e:
        return e == HkdfInvalidLength()
    return False


def seq(n: Int, start: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(n):
        out.append(UInt8(start + i))
    return out^


def test_hkdf_rfc_5869_and_sha512_vectors() raises:
    var ikm1 = filled(22, 0x0B)
    var salt1 = seq(13, 0)
    var info1 = seq(10, 0xF0)
    var prk1 = hkdf_extract(salt1, ikm1)
    assert_equal(to_hex(prk1), "077709362c2e32df0ddc3f0dc47bba6390b6c73bb50f9c3122ec844ad7c2b3e5")
    assert_equal(to_hex(expand_ok(prk1, info1, 42, False)), "3cb25f25faacd57a90434f64d0362f2a2d2d0a90cf1a5a4c5db02d56ecc4c5bf34007208d5b887185865")

    var ikm2 = seq(80, 0)
    var salt2 = seq(80, 0x60)
    var info2 = seq(80, 0xB0)
    var prk2 = hkdf_extract(salt2, ikm2)
    assert_equal(to_hex(prk2), "06a6b88c5853361a06104c9ceb35b45cef760014904671014a193f40c15fc244")
    assert_equal(to_hex(expand_ok(prk2, info2, 82, False)), "b11e398dc80327a1c8e7f78c596a49344f012eda2d4efad8a050cc4c19afa97c59045a99cac7827271cb41c65e590e09da3275600c2f09b8367793a9aca3db71cc30c58179ec3e87c14c01d5c1f3434f1d87")

    var prk3 = hkdf_extract(List[UInt8](), ikm1)
    assert_true(prk3 == hkdf_extract(filled(32, 0), ikm1))
    assert_equal(to_hex(prk3), "19ef24a32c717b167f33a91d6f648bdf96596776afdb6377ac434c1c293ccb04")
    assert_equal(to_hex(expand_ok(prk3, List[UInt8](), 42, False)), "8da4e775a563c18f715f802a063c5a31b8a11f5c5ee1879ec3454e5f3c738d2d9d201395faa4b61a96c8")

    var prk5_1 = hkdf_extract_sha512(salt1, ikm1)
    assert_equal(to_hex(prk5_1), "665799823737ded04a88e47e54a5890bb2c3d247c7a4254a8e61350723590a26c36238127d8661b88cf80ef802d57e2f7cebcf1e00e083848be19929c61b4237")
    assert_equal(to_hex(expand_ok(prk5_1, info1, 42, True)), "832390086cda71fb47625bb5ceb168e4c8e26a1a16ed34d9fc7fe92c1481579338da362cb8d9f925d7cb")
    var prk5_2 = hkdf_extract_sha512(List[UInt8](), ikm1)
    assert_true(prk5_2 == hkdf_extract_sha512(filled(64, 0), ikm1))
    assert_equal(to_hex(prk5_2), "fd200c4987ac491313bd4a2a13287121247239e11c9ef82802044b66ef357e5b194498d0682611382348572a7b1611de54764094286320578a863f36562b0df6")
    assert_equal(to_hex(expand_ok(prk5_2, List[UInt8](), 100, True)), "f5fa02b18298a72a8c23898a8703472c6eb179dc204c03425c970e3b164bf90fff22d04836d0e2343bacc4e7cb6045faaa698e0e3b3eb91331306def1db8319e8a699b5ee45ab993847dc4df75bde023692c8c0710a67a55123f10a8b2d8327f9eb138da")

    assert_true(expand_fails(filled(31, 0), 0, False))
    assert_true(expand_fails(filled(31, 0), 42, False))
    assert_true(expand_fails(filled(63, 0), 0, True))
    assert_true(expand_fails(filled(63, 0), 42, True))

    _ = expand_ok(prk1, bs("info"), 0, False)
    _ = expand_ok(prk5_1, bs("info"), 0, True)
    _ = expand_ok(prk1, bs(""), HKDF_SHA256_MAX_LEN, False)
    assert_true(expand_fails(prk1, HKDF_SHA256_MAX_LEN + 1, False))
    _ = expand_ok(prk5_1, bs(""), HKDF_SHA512_MAX_LEN, True)
    assert_true(expand_fails(prk5_1, HKDF_SHA512_MAX_LEN + 1, True))
    assert_true(String(HkdfInvalidLength()).byte_length() > 0)


def test_constant_time_eq_hex_and_redacted_debug() raises:
    assert_true(constant_time_eq(bs(""), bs("")))
    assert_true(constant_time_eq(bs("digest-value"), bs("digest-value")))
    assert_false(constant_time_eq(bs("aigest-value"), bs("digest-value")))
    assert_false(constant_time_eq(bs("digesx-value"), bs("digest-value")))
    assert_false(constant_time_eq(bs("digest-valuz"), bs("digest-value")))
    assert_false(constant_time_eq(bs("short"), bs("shorter")))
    assert_false(constant_time_eq(bs(""), filled(1, 0)))
    var d256 = sha256(bs("abc"))
    var d512 = sha512(bs("abc"))
    assert_equal(hex_lower_32(d256), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    assert_equal(hex_lower_64(d512), "ddaf35a193617abacc417349ae20413112e6fa4e89a97ea20a9eeee64b55d39a2192992a274fc1a836ba3c23a3feebbd454d4423643ce80e2a9ac94fa54ca49f")
    assert_equal(hex_lower(List[UInt8]()), "")
    var hv: List[UInt8] = [0x00, 0x0A, 0x9F, 0xFF]
    assert_equal(hex_lower(hv), "000a9fff")
    assert_equal(hex_lower(d256), "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad")
    assert_equal(repr(Sha256()), "Sha256 { .. }")
    assert_equal(repr(Sha512()), "Sha512 { .. }")
    assert_equal(repr(HmacSha256(bs("secret"))), "HmacSha256 { .. }")
    assert_equal(repr(HmacSha512(bs("secret"))), "HmacSha512 { .. }")


def test_hex_lower_into_rejects_short_buffer() raises:
    var buf = filled(5, 0)
    var hv: List[UInt8] = [1, 2, 3]
    with assert_raises(contains="hex output buffer too small"):
        _ = hex_lower_into(hv, buf)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
