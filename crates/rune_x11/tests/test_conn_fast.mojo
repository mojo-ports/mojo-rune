# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-x11/src/conn_fast_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Extension cache tests: packing sentinels and boundaries, every byte value per field, the slot
index bijection over the nine known extensions, cache get/insert/snapshot, and batch inserts.

Deviation from Rust: the port is single-threaded (see ext_cache.mojo), so the two thread tests
(`concurrent_reads_and_writes_never_tear`, `snapshot_never_observes_partial_batch`) run their
operations in the same order on one thread. A reader can only observe a state between two
writes, so each check runs after every write and asserts the full expected state."""

from std.testing import TestSuite, assert_equal, assert_true, assert_false

from rune_x11.ext_cache import (
    EXT_ABSENT, EXT_PRESENT_TAG, EXT_UNQUERIED, KNOWN_EXT_COUNT, ExtensionCache, ExtensionInformation,
    ExtensionSet, ext_slot_index, pack_ext, unpack_ext,
)


def _opt_eq(a: Optional[ExtensionInformation], b: Optional[ExtensionInformation]) -> Bool:
    if not a:
        return not b
    if not b:
        return False
    var x = a.value()
    var y = b.value()
    return x.major_opcode == y.major_opcode and x.first_event == y.first_event and x.first_error == y.first_error


def _snap_eq(a: ExtensionSet, b: ExtensionSet) -> Bool:
    return (
        _opt_eq(a.randr, b.randr) and _opt_eq(a.xinput, b.xinput) and _opt_eq(a.xfixes, b.xfixes)
        and _opt_eq(a.sync, b.sync) and _opt_eq(a.shape, b.shape) and _opt_eq(a.shm, b.shm)
        and _opt_eq(a.render, b.render) and _opt_eq(a.xkb, b.xkb) and _opt_eq(a.dri3, b.dri3)
    )


def _snap_default() -> ExtensionSet:
    return ExtensionSet()


def _info(major: UInt8, ev: UInt8, err: UInt8) -> ExtensionInformation:
    return ExtensionInformation(major, ev, err)


def _some(i: ExtensionInformation) -> Optional[ExtensionInformation]:
    return Optional[ExtensionInformation](i)


def _known_names() -> List[String]:
    var names = List[String]()
    names.append("RANDR")
    names.append("XInputExtension")
    names.append("XFIXES")
    names.append("SYNC")
    names.append("SHAPE")
    names.append("MIT-SHM")
    names.append("RENDER")
    names.append("XKEYBOARD")
    names.append("DRI3")
    return names^


def _assert_roundtrip(major: UInt8, ev: UInt8, err: UInt8) raises:
    var info = _info(major, ev, err)
    var packed = pack_ext(_some(info))
    assert_true(packed != EXT_UNQUERIED)
    assert_true(packed != EXT_ABSENT)
    assert_equal(packed & 0xFF, EXT_PRESENT_TAG)
    var back = unpack_ext(packed)
    assert_true(Bool(back))
    assert_true(_opt_eq(back, _some(info)))


def test_pack_unpack_sentinels_and_boundaries() raises:
    assert_equal(EXT_UNQUERIED, UInt32(0))
    assert_equal(EXT_ABSENT, UInt32(1))
    assert_equal(EXT_PRESENT_TAG, UInt32(2))
    assert_false(Bool(unpack_ext(EXT_UNQUERIED)))
    assert_equal(pack_ext(None), EXT_ABSENT)
    assert_false(Bool(unpack_ext(EXT_ABSENT)))

    var boundaries = List[Tuple[UInt8, UInt8, UInt8]]()
    boundaries.append((UInt8(0), UInt8(0), UInt8(0)))
    boundaries.append((UInt8(255), UInt8(255), UInt8(255)))
    boundaries.append((UInt8(1), UInt8(0), UInt8(0)))
    boundaries.append((UInt8(0), UInt8(255), UInt8(0)))
    boundaries.append((UInt8(0), UInt8(0), UInt8(255)))
    boundaries.append((UInt8(255), UInt8(0), UInt8(0)))
    boundaries.append((UInt8(0), UInt8(1), UInt8(0)))
    boundaries.append((UInt8(0), UInt8(0), UInt8(1)))
    boundaries.append((UInt8(128), UInt8(64), UInt8(32)))
    boundaries.append((UInt8(255), UInt8(255), UInt8(0)))
    boundaries.append((UInt8(0), UInt8(255), UInt8(255)))
    boundaries.append((UInt8(255), UInt8(0), UInt8(255)))
    for b in boundaries:
        _assert_roundtrip(b[0], b[1], b[2])


def test_pack_unpack_all_byte_values_per_field() raises:
    for vi in range(256):
        var v = UInt8(vi)
        _assert_roundtrip(v, 0, 0)
        _assert_roundtrip(v, 255, 255)
        _assert_roundtrip(0, v, 0)
        _assert_roundtrip(255, v, 255)
        _assert_roundtrip(0, 0, v)
        _assert_roundtrip(255, 255, v)
        # Rust wrapping_mul(37) / wrapping_mul(73) ^ 0xa5, computed in UInt32 and masked to a byte.
        var second = UInt8((UInt32(vi) * 37) & 0xFF)
        var third = UInt8(((UInt32(vi) * 73) & 0xFF) ^ 0xA5)
        _assert_roundtrip(v, second, third)


def test_ext_slot_index_is_bijection_over_nine_known_extensions() raises:
    var names = _known_names()
    var seen = List[Bool](length=KNOWN_EXT_COUNT, fill=False)
    for expected in range(len(names)):
        var idx = ext_slot_index(names[expected])
        assert_equal(idx, expected)
        assert_false(seen[idx])
        seen[idx] = True
    for s in seen:
        assert_true(s)

    var unknown = List[String]()
    unknown.append("")
    unknown.append("randr")
    unknown.append("RANDR ")
    unknown.append(" RANDR")
    unknown.append("BIG-REQUESTS")
    unknown.append("GLX")
    unknown.append("MIT-SCREEN-SAVER")
    unknown.append("XC-MISC")
    unknown.append("XVideo")
    unknown.append("xinputextension")
    for name in unknown:
        assert_equal(ext_slot_index(name), -1)


def test_extension_cache_known_and_overflow_entries_and_snapshot() raises:
    var names = _known_names()
    var cache = ExtensionCache()
    assert_true(_snap_eq(cache.snapshot(), _snap_default()))
    for name in names:
        var got = cache.get(name)
        assert_false(got[0])
    var big = cache.get("BIG-REQUESTS")
    assert_false(big[0])

    # Zero payload stays distinct from both unqueried and absent.
    var zero_info = _info(0, 0, 0)
    cache.insert("RANDR", _some(zero_info))
    var g_zero = cache.get("RANDR")
    assert_true(g_zero[0])
    assert_true(_opt_eq(g_zero[1], _some(zero_info)))
    assert_true(_opt_eq(cache.snapshot().randr, _some(zero_info)))

    cache.insert("DRI3", None)
    var g_dri3 = cache.get("DRI3")
    assert_true(g_dri3[0])
    assert_false(Bool(g_dri3[1]))
    assert_false(Bool(cache.snapshot().dri3))

    var xinput_info = _info(131, 0, 129)
    var xfixes_info = _info(138, 87, 140)
    var sync_info = _info(134, 83, 134)
    var shape_info = _info(129, 64, 0)
    var shm_info = _info(130, 65, 128)
    var render_info = _info(139, 0, 142)
    var xkb_info = _info(135, 85, 137)
    var dri3_info = _info(149, 0, 0)

    cache.insert("XInputExtension", _some(xinput_info))
    cache.insert("XFIXES", _some(xfixes_info))
    cache.insert("SYNC", _some(sync_info))
    cache.insert("SHAPE", _some(shape_info))
    cache.insert("MIT-SHM", _some(shm_info))
    cache.insert("RENDER", _some(render_info))
    cache.insert("XKEYBOARD", _some(xkb_info))
    cache.insert("DRI3", _some(dri3_info))

    var expected = ExtensionSet()
    expected.randr = _some(zero_info)
    expected.xinput = _some(xinput_info)
    expected.xfixes = _some(xfixes_info)
    expected.sync = _some(sync_info)
    expected.shape = _some(shape_info)
    expected.shm = _some(shm_info)
    expected.render = _some(render_info)
    expected.xkb = _some(xkb_info)
    expected.dri3 = _some(dri3_info)
    assert_true(_snap_eq(cache.snapshot(), expected))

    # Overflow entries outside the nine known slots preserve insert, overwrite, and absence.
    var glx_info = _info(152, 96, 160)
    cache.insert("GLX", _some(glx_info))
    var g_glx = cache.get("GLX")
    assert_true(g_glx[0])
    assert_true(_opt_eq(g_glx[1], _some(glx_info)))
    cache.insert("GLX", None)
    var g_glx2 = cache.get("GLX")
    assert_true(g_glx2[0])
    assert_false(Bool(g_glx2[1]))
    assert_true(_snap_eq(cache.snapshot(), expected))

    # Empty and mixed batch inserts update known and overflow entries together.
    var batch_cache = ExtensionCache()
    batch_cache.insert_batch(List[String](), List[Optional[ExtensionInformation]]())
    assert_true(_snap_eq(batch_cache.snapshot(), _snap_default()))

    var bn = List[String]()
    bn.append("RANDR")
    bn.append("DRI3")
    bn.append("GLX")
    var bi = List[Optional[ExtensionInformation]]()
    bi.append(_some(zero_info))
    bi.append(None)
    bi.append(_some(glx_info))
    batch_cache.insert_batch(bn, bi)
    var b_randr = batch_cache.get("RANDR")
    assert_true(_opt_eq(b_randr[1], _some(zero_info)))
    var b_dri3 = batch_cache.get("DRI3")
    assert_true(b_dri3[0])
    assert_false(Bool(b_dri3[1]))
    var b_glx = batch_cache.get("GLX")
    assert_true(_opt_eq(b_glx[1], _some(glx_info)))
    assert_true(_opt_eq(batch_cache.snapshot().randr, _some(zero_info)))
    assert_false(Bool(batch_cache.snapshot().dri3))


def test_extension_cache_concurrent_reads_and_writes_never_tear() raises:
    # Sequential form of the 8-thread test: even "threads" write, odd "threads" read, in the
    # same round-robin order. Every read that observes a value must see the expected one.
    var names = _known_names()
    var expected = List[Optional[ExtensionInformation]]()
    expected.append(_some(_info(140, 89, 147)))
    expected.append(_some(_info(131, 0, 129)))
    expected.append(None)
    expected.append(_some(_info(134, 83, 134)))
    expected.append(_some(_info(0, 255, 0)))
    expected.append(None)
    expected.append(_some(_info(255, 128, 64)))
    expected.append(_some(_info(135, 85, 137)))
    expected.append(_some(_info(149, 1, 254)))
    var overflow_info = _some(_info(133, 0, 0))

    var cache = ExtensionCache()
    var threads = 8
    for rnd in range(256):
        for tid in range(threads):
            var idx = (tid + rnd) % KNOWN_EXT_COUNT
            if tid % 2 == 0:
                cache.insert(names[idx], expected[idx])
                if idx == 0:
                    cache.insert("BIG-REQUESTS", overflow_info)
                if idx == 1:
                    cache.insert("NO-SUCH-EXT", None)
            else:
                var got = cache.get(names[idx])
                if got[0]:
                    assert_true(_opt_eq(got[1], expected[idx]))
                var got_big = cache.get("BIG-REQUESTS")
                if got_big[0]:
                    assert_true(_opt_eq(got_big[1], overflow_info))
                var got_none = cache.get("NO-SUCH-EXT")
                if got_none[0]:
                    assert_false(Bool(got_none[1]))

    for idx in range(len(names)):
        var got = cache.get(names[idx])
        assert_true(got[0])
        assert_true(_opt_eq(got[1], expected[idx]))
    var got_big = cache.get("BIG-REQUESTS")
    assert_true(_opt_eq(got_big[1], overflow_info))
    var got_none = cache.get("NO-SUCH-EXT")
    assert_true(got_none[0])
    assert_false(Bool(got_none[1]))
    var snap = cache.snapshot()
    assert_true(_opt_eq(snap.randr, expected[0]))
    assert_true(_opt_eq(snap.xinput, expected[1]))
    assert_true(_opt_eq(snap.xfixes, expected[2]))
    assert_true(_opt_eq(snap.sync, expected[3]))
    assert_true(_opt_eq(snap.shape, expected[4]))
    assert_true(_opt_eq(snap.shm, expected[5]))
    assert_true(_opt_eq(snap.render, expected[6]))
    assert_true(_opt_eq(snap.xkb, expected[7]))
    assert_true(_opt_eq(snap.dri3, expected[8]))


def _make_batch(base: UInt8) -> Tuple[List[String], List[Optional[ExtensionInformation]], ExtensionSet]:
    var b = UInt32(base)
    var infos = List[ExtensionInformation]()
    for off in range(1, 6):
        var o = UInt32(off)
        infos.append(
            _info(
                UInt8((b + o) & 0xFF),
                UInt8((b + o * 3) & 0xFF),
                UInt8((b + o * 7) & 0xFF),
            )
        )
    var names = List[String]()
    names.append("RANDR")
    names.append("XInputExtension")
    names.append("XFIXES")
    names.append("SYNC")
    names.append("SHAPE")
    var opts = List[Optional[ExtensionInformation]]()
    for i in range(5):
        opts.append(_some(infos[i]))
    var expected = ExtensionSet()
    expected.randr = _some(infos[0])
    expected.xinput = _some(infos[1])
    expected.xfixes = _some(infos[2])
    expected.sync = _some(infos[3])
    expected.shape = _some(infos[4])
    return (names^, opts^, expected^)


def test_extension_cache_snapshot_never_observes_partial_batch() raises:
    # Sequential form of the reader/writer test: after every full batch the snapshot must equal
    # that batch exactly, because no reader can run in the middle of an insert_batch.
    var cache = ExtensionCache()
    assert_true(_snap_eq(cache.snapshot(), _snap_default()))
    for rnd in range(1, 2001):
        var batch = _make_batch(UInt8(rnd & 0xFF))
        cache.insert_batch(batch[0], batch[1])
        assert_true(_snap_eq(cache.snapshot(), batch[2]))
    var last = _make_batch(UInt8(2000 & 0xFF))
    assert_true(_snap_eq(cache.snapshot(), last[2]))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
