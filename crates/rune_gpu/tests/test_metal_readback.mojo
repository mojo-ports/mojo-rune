# Metal device readback path (macOS): shared-storage upload, GPU blit copy, CPU readback.
# Native to this port (no upstream test); see metal/readback.mojo for the scope.
from std.testing import assert_equal, assert_true, TestSuite

from rune_gpu.metal.readback import (
    metal_device_name,
    metal_map_async_read,
    metal_readback_roundtrip,
)


def _pattern(count: Int) -> List[UInt8]:
    var out = List[UInt8](capacity=count)
    for i in range(count):
        out.append(UInt8((i * 31 + 7) & 0xFF))
    return out^


def test_device_name_is_nonempty() raises:
    assert_true(metal_device_name().byte_length() > 0)


def test_empty_payload_returns_empty() raises:
    var out = metal_readback_roundtrip(List[UInt8]())
    assert_equal(len(out), 0)


def test_single_byte_roundtrip() raises:
    var payload = List[UInt8]()
    payload.append(UInt8(0xA5))
    var out = metal_readback_roundtrip(payload)
    assert_equal(len(out), 1)
    assert_equal(Int(out[0]), 0xA5)


def test_pattern_roundtrip_is_byte_exact() raises:
    var payload = _pattern(4096 + 3)
    var out = metal_readback_roundtrip(payload)
    assert_equal(len(out), len(payload))
    for i in range(len(payload)):
        assert_equal(Int(out[i]), Int(payload[i]))


def test_zero_payload_is_not_left_stale() raises:
    # A zeroed source must read back as zeros, not the previous round trip's bytes.
    var first = metal_readback_roundtrip(_pattern(64))
    assert_equal(len(first), 64)
    var zeros = List[UInt8](length=64, fill=UInt8(0))
    var out = metal_readback_roundtrip(zeros)
    for i in range(len(out)):
        assert_equal(Int(out[i]), 0)


def test_map_async_reports_token_and_bytes() raises:
    var payload = _pattern(257)
    var res = metal_map_async_read(payload, 42)
    assert_true(res.ok)
    assert_equal(res.token, 42)
    assert_equal(res.error.byte_length(), 0)
    assert_equal(len(res.bytes), len(payload))
    for i in range(len(payload)):
        assert_equal(Int(res.bytes[i]), Int(payload[i]))


def test_map_async_empty_payload_keeps_token() raises:
    var res = metal_map_async_read(List[UInt8](), 9)
    assert_true(res.ok)
    assert_equal(res.token, 9)
    assert_equal(len(res.bytes), 0)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
