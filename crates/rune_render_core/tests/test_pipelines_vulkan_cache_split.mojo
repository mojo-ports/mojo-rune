# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-render-core/src/pipelines/vulkan_cache/split_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Ports all 5 split-cache tests. The fingerprint test uses `uber_wgsl` (CLASSIC_BLAKE3, WINDFOIL_BLAKE3,
# vulkan_shader_fingerprint, vulkan_uber_shader_fingerprint) from the partial part 107.3 port.
# Rust-only asserts (`payload.capacity()`, `drain` pointer identity) have no Mojo equivalent and are skipped.
from std.ffi import external_call
from std.os import listdir
from std.os.path import exists
from std.sys import CompilationTarget
from std.testing import assert_true, assert_false, assert_equal, TestSuite

from rune_core.blake3.mod import Hasher, hash
from rune_render_core.uber_wgsl import (
    CLASSIC_BLAKE3,
    WINDFOIL_BLAKE3,
    vulkan_shader_fingerprint,
    vulkan_uber_shader_fingerprint,
)
from rune_render_core.pipelines.vulkan_cache.mod import (
    CacheKeyInput,
    HEADER_LEN,
    MAGIC,
    VULKAN_FILE_PREFIX,
    VULKAN_UBER_FILE_PREFIX,
    VulkanCacheTier,
    cache_file_path_in_dir_with_prefix,
    cache_filename_with_prefix,
    compute_cache_key,
)
from rune_render_core.pipelines.vulkan_cache.storage import (
    PrunePolicy,
    read_cache_file,
    write_cache_file_atomic_in_dir_with_prefix,
)

comptime _O_WRONLY: Int32 = 1
comptime _O_CREAT: Int32 = 0x200 if CompilationTarget.is_macos() else 0x40
comptime _O_TRUNC: Int32 = 0x400 if CompilationTarget.is_macos() else 0x200
comptime _BASE = "/tmp"
comptime _SEQ_LABEL = "rune-vk-split-test"


def _cstr(s: String) -> List[UInt8]:
    var b = List[UInt8]()
    for c in s.as_bytes():
        b.append(c)
    b.append(0)
    return b^


def _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _eq(a: List[UInt8], b: List[UInt8]) -> Bool:
    if len(a) != len(b):
        return False
    for i in range(len(a)):
        if a[i] != b[i]:
            return False
    return True


def _pid() -> Int:
    return Int(external_call["getpid", Int32]())


def _write_bytes(path: String, data: List[UInt8]) raises:
    """Creates or truncates `path` and writes `data` (libc, as in storage.mojo)."""
    var cp = _cstr(path)
    var fd = external_call["open", Int32, Int, Int32, Int32, num_fixed_args=2](
        Int(cp.unsafe_ptr()), _O_WRONLY | _O_CREAT | _O_TRUNC, 0o644
    )
    _ = cp^
    if fd < 0:
        raise Error("test: open failed: " + path)
    var off = 0
    var n = len(data)
    while off < n:
        var w = external_call["pwrite", Int, Int32, Int, Int, Int](
            fd, Int(data.unsafe_ptr()) + off, n - off, off
        )
        if w <= 0:
            _ = external_call["close", Int32, Int32](fd)
            raise Error("test: write failed: " + path)
        off += w
    _ = external_call["close", Int32, Int32](fd)


def _unlink(path: String):
    var cp = _cstr(path)
    _ = external_call["unlink", Int32, Int](Int(cp.unsafe_ptr()))
    _ = cp^


struct _TempDir(Movable):
    """Scratch directory under `/tmp`, emptied and removed on drop (no `Drop` hook is needed:
    callers call `cleanup()` at the end of each test)."""

    var path: String

    def __init__(out self, label: String, seq: Int) raises:
        self.path = _BASE + "/" + _SEQ_LABEL + "-" + label + "-" + String(_pid()) + "-" + String(seq)
        self.cleanup()
        var cp = _cstr(self.path)
        _ = external_call["mkdir", Int32, Int, Int32](Int(cp.unsafe_ptr()), 0o755)
        _ = cp^

    def cleanup(self):
        try:
            for name in listdir(self.path):
                _unlink(self.path + "/" + name)
        except:
            pass
        var cp = _cstr(self.path)
        _ = external_call["rmdir", Int32, Int](Int(cp.unsafe_ptr()))
        _ = cp^


def _key_for_fingerprint(shader_fingerprint: String) raises -> List[UInt8]:
    return compute_cache_key(
        CacheKeyInput(
            0x5143,
            0x0704_0001,
            "Adreno (TM) 740",
            "Qualcomm Technologies Inc. Adreno Vulkan Driver",
            "0512.0",
            (1 << 22) | (3 << 12),
            0x0512_0000,
            SIMD[DType.uint8, 16](7),
            8,
            shader_fingerprint,
            None,
        )
    )


def _key_fill(value: UInt8) -> List[UInt8]:
    var k = List[UInt8]()
    for _ in range(32):
        k.append(value)
    return k^


def test_uber_and_auxiliary_shader_fingerprints_are_valid_independent_digests() raises:
    var uber_fp = vulkan_uber_shader_fingerprint()
    var aux_fp = vulkan_shader_fingerprint()

    assert_equal(uber_fp.byte_length(), 64, "uber fingerprint must be 64-char BLAKE3 hex")
    assert_equal(aux_fp.byte_length(), 64, "auxiliary fingerprint must be 64-char BLAKE3 hex")
    for b in uber_fp.as_bytes():
        assert_true((b >= 0x30 and b <= 0x39) or (b >= 0x61 and b <= 0x66), "uber hex digit")
    for b in aux_fp.as_bytes():
        assert_true((b >= 0x30 and b <= 0x39) or (b >= 0x61 and b <= 0x66), "aux hex digit")
    assert_true(uber_fp != aux_fp, "uber fingerprint (Classic + Windfoil) and auxiliary fingerprint (14 shaders) must differ")

    # vulkan_uber_shader_fingerprint hashes strictly [CLASSIC_BLAKE3, WINDFOIL_BLAKE3] with 8-byte
    # little-endian length prefixes so auxiliary shader edits never invalidate `vku-`.
    var expected = Hasher()
    for part in [CLASSIC_BLAKE3, WINDFOIL_BLAKE3]:
        var n = UInt64(part.byte_length())
        var prefix = List[UInt8]()
        for i in range(8):
            prefix.append(UInt8((n >> UInt64(8 * i)) & UInt64(0xFF)))
        expected.update(prefix)
        var body = List[UInt8]()
        for c in part.as_bytes():
            body.append(c)
        expected.update(body)
    assert_equal(uber_fp, expected.finalize().to_hex())

    # Distinct tier fingerprints produce distinct cache keys even on the exact same adapter.
    assert_false(_eq(_key_for_fingerprint(uber_fp), _key_for_fingerprint(aux_fp)))


def test_uber_and_auxiliary_file_prefixes_are_strictly_prefix_disjoint() raises:
    assert_equal(VULKAN_UBER_FILE_PREFIX, "vku-")
    assert_equal(VULKAN_FILE_PREFIX, "vk-")
    assert_equal(VulkanCacheTier.Uber.file_prefix(), VULKAN_UBER_FILE_PREFIX)
    assert_equal(VulkanCacheTier.Auxiliary.file_prefix(), VULKAN_FILE_PREFIX)
    assert_false(VULKAN_UBER_FILE_PREFIX.startswith(VULKAN_FILE_PREFIX))
    assert_false(VULKAN_FILE_PREFIX.startswith(VULKAN_UBER_FILE_PREFIX))

    var k = _key_fill(0xAB)
    var uber_name = cache_filename_with_prefix(VulkanCacheTier.Uber.file_prefix(), k)
    var aux_name = cache_filename_with_prefix(VulkanCacheTier.Auxiliary.file_prefix(), k)
    assert_true(uber_name.startswith("vku-") and uber_name.endswith(".bin"))
    assert_true(aux_name.startswith("vk-") and aux_name.endswith(".bin"))
    assert_false(uber_name.startswith("vk-"))
    assert_false(aux_name.startswith("vku-"))


def test_private_prune_policy_preserves_other_tier_bins_and_foreign_tmps() raises:
    var dir = _TempDir("private-isolation", 0)
    var uber_old = _key_for_fingerprint("uber-v1")
    var uber_new = _key_for_fingerprint("uber-v2")
    var aux_old = _key_for_fingerprint("aux-v1")
    var aux_new = _key_for_fingerprint("aux-v2")

    var uber_old_path = write_cache_file_atomic_in_dir_with_prefix(
        dir.path, VULKAN_UBER_FILE_PREFIX, uber_old, _bytes("uber-payload-v1"), PrunePolicy.Private()
    )
    var aux_old_path = write_cache_file_atomic_in_dir_with_prefix(
        dir.path, VULKAN_FILE_PREFIX, aux_old, _bytes("aux-payload-v1"), PrunePolicy.Private()
    )

    # Foreign-PID temp files for both tiers: tmp pruning must also be prefix-scoped.
    var foreign_pid = _pid() + 1
    var uber_tmp = dir.path + "/vku-0123456789abcdef-" + String(foreign_pid) + "-0.tmp"
    var aux_tmp = dir.path + "/vk-0123456789abcdef-" + String(foreign_pid) + "-0.tmp"
    _write_bytes(uber_tmp, _bytes("partial-uber"))
    _write_bytes(aux_tmp, _bytes("partial-aux"))

    var aux_new_path = write_cache_file_atomic_in_dir_with_prefix(
        dir.path, VULKAN_FILE_PREFIX, aux_new, _bytes("aux-payload-v2"), PrunePolicy.Private()
    )
    assert_false(exists(aux_old_path), "stale vk-*.bin must be pruned")
    assert_false(exists(aux_tmp), "foreign vk-*.tmp must be pruned")
    assert_true(exists(aux_new_path), "new vk-*.bin must exist")
    assert_true(exists(uber_old_path), "vku-*.bin must survive vk-*.bin private prune")
    assert_true(exists(uber_tmp), "vku-*.tmp must survive vk-*.bin private prune")
    assert_true(_eq(read_cache_file(uber_old_path, uber_old).value().payload, _bytes("uber-payload-v1")))

    var uber_new_path = write_cache_file_atomic_in_dir_with_prefix(
        dir.path, VULKAN_UBER_FILE_PREFIX, uber_new, _bytes("uber-payload-v2"), PrunePolicy.Private()
    )
    assert_false(exists(uber_old_path), "stale vku-*.bin must be pruned")
    assert_false(exists(uber_tmp), "foreign vku-*.tmp must be pruned")
    assert_true(exists(uber_new_path), "new vku-*.bin must exist")
    assert_true(exists(aux_new_path), "vk-*.bin must survive vku-*.bin private prune")
    assert_true(_eq(read_cache_file(aux_new_path, aux_new).value().payload, _bytes("aux-payload-v2")))
    dir.cleanup()


def test_shared_prune_policy_keeps_uber_and_aux_quotas_independent() raises:
    var dir = _TempDir("shared-isolation", 1)
    var uber_key = _key_for_fingerprint("shared-uber")
    var aux_a = _key_for_fingerprint("shared-aux-a")
    var aux_b = _key_for_fingerprint("shared-aux-b")

    var uber_path = write_cache_file_atomic_in_dir_with_prefix(
        dir.path, VULKAN_UBER_FILE_PREFIX, uber_key, _bytes("uber-shared"), PrunePolicy.Shared(1)
    )
    var aux_a_path = write_cache_file_atomic_in_dir_with_prefix(
        dir.path, VULKAN_FILE_PREFIX, aux_a, _bytes("aux-shared-a"), PrunePolicy.Shared(1)
    )
    var aux_b_path = write_cache_file_atomic_in_dir_with_prefix(
        dir.path, VULKAN_FILE_PREFIX, aux_b, _bytes("aux-shared-b"), PrunePolicy.Shared(1)
    )

    assert_false(exists(aux_a_path), "max_bins=1 must evict older sibling vk-*.bin")
    assert_true(exists(aux_b_path), "latest vk-*.bin must remain")
    assert_equal(
        uber_path,
        cache_file_path_in_dir_with_prefix(dir.path, VULKAN_UBER_FILE_PREFIX, uber_key),
    )
    assert_true(exists(uber_path), "vk-*.bin shared quota must never evict vku-*.bin")
    dir.cleanup()


def test_read_cache_file_strips_header_and_rejects_empty_or_mismatched_lengths() raises:
    var dir = _TempDir("inplace", 2)
    var empty_key = _key_fill(0x55)

    # Empty file and header-only RUNEVPC1 envelope are both rejected.
    var empty_file = dir.path + "/vk-empty-file.bin"
    _write_bytes(empty_file, List[UInt8]())
    assert_false(Bool(read_cache_file(empty_file, empty_key)))

    var empty_env = List[UInt8]()
    for b in _bytes(MAGIC):
        empty_env.append(b)
    for b in empty_key:
        empty_env.append(b)
    for _ in range(8):
        empty_env.append(0)  # declared length 0
    for b in hash(List[UInt8]()).as_bytes():
        empty_env.append(b)
    assert_equal(len(empty_env), HEADER_LEN)
    var empty_payload_file = dir.path + "/vk-empty-payload.bin"
    _write_bytes(empty_payload_file, empty_env)
    assert_false(Bool(read_cache_file(empty_payload_file, empty_key)))

    # Payloads shorter than, equal to, and longer than HEADER_LEN (overlapping shift).
    var lengths = List[Int]()
    lengths.append(1)
    lengths.append(17)
    lengths.append(HEADER_LEN)
    lengths.append(4096 + 13)
    for idx in range(len(lengths)):
        var n = lengths[idx]
        var key = _key_fill(UInt8(0x55 + idx))
        var expected = List[UInt8]()
        for i in range(n):
            expected.append(UInt8((i * 31 + idx * 17) & 0xFF))
        var path = write_cache_file_atomic_in_dir_with_prefix(
            dir.path, VULKAN_FILE_PREFIX, key, expected, PrunePolicy.Shared(4)
        )
        var got = read_cache_file(path, key).value().copy()
        assert_true(_eq(got.payload, expected), "payload mismatch for len=" + String(n))
        assert_true(_eq(got.hash, hash(expected).as_bytes()))

        # Raw envelope with one trailing byte must be rejected (length mismatch).
        var raw = _read_raw(path)
        raw.append(0)
        var trailing_path = dir.path + "/vk-trailing-" + String(n) + ".bin"
        _write_bytes(trailing_path, raw)
        assert_false(Bool(read_cache_file(trailing_path, key)))

        # Truncated by one byte must be rejected.
        var trunc = _read_raw(path)
        var trunc_bytes = List[UInt8]()
        for i in range(HEADER_LEN + n - 1):
            trunc_bytes.append(trunc[i])
        var trunc_path = dir.path + "/vk-trunc-" + String(n) + ".bin"
        _write_bytes(trunc_path, trunc_bytes)
        assert_false(Bool(read_cache_file(trunc_path, key)))
    dir.cleanup()


def _read_raw(path: String) raises -> List[UInt8]:
    """Whole file bytes (test helper): size from lseek, then pread."""
    var cp = _cstr(path)
    var fd = external_call["open", Int32, Int, Int32, Int32, num_fixed_args=2](
        Int(cp.unsafe_ptr()), 0, 0
    )
    _ = cp^
    if fd < 0:
        raise Error("test: cannot open " + path)
    var size = Int(external_call["lseek", Int, Int32, Int, Int32](fd, 0, 2))
    _ = external_call["lseek", Int, Int32, Int, Int32](fd, 0, 0)
    var out = List[UInt8]()
    for _ in range(size):
        out.append(0)
    var off = 0
    while off < size:
        var r = external_call["pread", Int, Int32, Int, Int, Int](
            fd, Int(out.unsafe_ptr()) + off, size - off, off
        )
        if r <= 0:
            break
        off += r
    _ = external_call["close", Int32, Int32](fd)
    return out^


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
