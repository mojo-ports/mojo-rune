# Not ported: compress_4_chunks_matches_scalar_across_u32_counter_boundary (blake3_tests.rs) tests the
# SIMD 4-chunk batch kernel, which this port does not have; the scalar chunk path it compares against
# is the one every other test here uses.
# Not ported: Display and Deref checks of official_test_vectors_oneshot_and_streaming; Mojo Hash has
# to_hex() and no Display or Deref, so only the hex value is compared.
# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/blake3_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import assert_true, assert_equal, assert_false, TestSuite
from rune_core.blake3.mod import Hasher, Hash, ChunkState, hash
from rune_core.blake3.parallel import update_batches_parallel, workers, BATCH_LEN, PARALLEL_MIN_BYTES, MAX_PARALLEL_WORKERS

comptime CHUNK_LEN = 1024


def official_input(n: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(n):
        out.append(UInt8(i % 251))
    return out^


def bytes_of(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def sub(data: List[UInt8], start: Int, end: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(start, end):
        out.append(data[i])
    return out^


def empty() -> List[UInt8]:
    return List[UInt8]()


def official_len() -> List[Int]:
    return [0, 1, 3, 63, 64, 65, 1023, 1024, 1025, 2048, 2049, 4096, 102400]


def official_hex() -> List[String]:
    return [
        "af1349b9f5f9a1a6a0404dea36dcc9499bcb25c9adc112b7cc9a93cae41f3262",
        "2d3adedff11b61f14c886e35afa036736dcd87a74d27b5c1510225d0f592e213",
        "e1be4d7a8ab5560aa4199eea339849ba8e293d55ca0a81006726d184519e647f",
        "e9bc37a594daad83be9470df7f7b3798297c3d834ce80ba85d6e207627b7db7b",
        "4eed7141ea4a5cd4b788606bd23f46e212af9cacebacdc7d1f4c6dc7f2511b98",
        "de1e5fa0be70df6d2be8fffd0e99ceaa8eb6e8c93a63f2d8d1c30ecb6b263dee",
        "10108970eeda3eb932baac1428c7a2163b0e924c9a9e25b35bba72b28f70bd11",
        "42214739f095a406f3fc83deb889744ac00df831c10daa55189b5d121c855af7",
        "d00278ae47eb27b34faecf67b4fe263f82d5412916c1ffd97c8cb7fb814b8444",
        "e776b6028c7cd22a4d0ba182a8bf62205d2ef576467e838ed6f2529b85fba24a",
        "5f4d72f40d7a5f82b15ca2b2e44b1de3c2ef86c426c95c1af0b6879522563030",
        "015094013f57a5277b59d8475c0501042c0b642e531b0a1c8f58d2163229e969",
        "bc3e3d41a1146b069abffad3c0d44860cf664390afce4d9661f7902e7943e085",
    ]


def test_official_test_vectors_oneshot_and_streaming() raises:
    var lens = official_len()
    var hexes = official_hex()
    for k in range(len(lens)):
        var n = lens[k]
        var input = official_input(n)
        var oneshot = hash(input)
        assert_equal(oneshot.to_hex(), hexes[k])
        var single = Hasher()
        single.update(input)
        assert_true(single.finalize() == oneshot)


def test_streaming_chunk_splits_match_oneshot_across_4chunk_boundaries() raises:
    var cases = [(0, 0), (65, 5), (1024, 7), (1025, 8), (2049, 10), (4096, 11), (102400, 12)]
    var hexes = official_hex()
    var steps = [1, 7, 63, 64, 65, 513, 1024, 4096, 4097, 8193]
    for c in cases:
        var len_ = c[0]
        var expected = hexes[c[1]]
        var input = official_input(len_)
        for step in steps:
            var hasher = Hasher()
            var pos = 0
            while pos < len_:
                var end = pos + step
                if end > len_:
                    end = len_
                hasher.update(sub(input, pos, end))
                pos = end
            var digest = hasher.finalize()
            assert_equal(digest.to_hex(), expected)
            # finalize must be non-destructive.
            assert_true(hasher.finalize() == digest)


def test_hash_roundtrip_and_reset() raises:
    var input = official_input(5000)
    var expected = hash(input)
    var roundtrip = Hash(expected.as_bytes())
    assert_true(roundtrip == expected)
    assert_equal(sub_str(roundtrip.to_hex(), 16), sub_str(expected.to_hex(), 16))

    var hasher = Hasher()
    hasher.update(sub(input, 0, 1234))
    var mid = hasher.finalize()
    assert_true(mid == hash(sub(input, 0, 1234)))
    hasher.update(sub(input, 1234, 5000))
    assert_true(hasher.finalize() == expected)

    hasher.reset()
    assert_true(hasher.finalize() == hash(empty()))


def sub_str(s: String, n: Int) -> String:
    var out = String()
    var b = s.as_bytes()
    for i in range(n):
        out += chr(Int(b[i]))
    return out


def test_multi_megabyte_oneshot_and_prefixed_match_streaming_and_vectors() raises:
    var one_mib_plus = official_input(1048577)
    var expected_1m = "2f053cd7472cf0cd2f9adaf45c1180255b91b9a865404a63671a0ee5f792ed33"
    assert_equal(hash(one_mib_plus).to_hex(), expected_1m)

    var payload = official_input(1835008)
    var expected_payload = "8d77bd1a07c8be03823a468cc2c147604fcce46b660f2bd5950732999669e5ac"
    var expected_prefixed = "9d6f51c2df502da33c08aebca908e57b8ae1ed79e64eda95bf9c1943164676c3"
    assert_equal(hash(payload).to_hex(), expected_payload)

    # 13-byte domain prefix then the 1.75 MiB payload, as ImageCache::load lays it out.
    var prefixed = Hasher()
    prefixed.update(bytes_of("rune-encoded\0"))
    prefixed.update(payload)
    var digest = prefixed.finalize()
    assert_equal(digest.to_hex(), expected_prefixed)
    assert_true(prefixed.finalize() == digest)

    # 1024-byte streaming updates bypass the batch path; they must agree.
    var streamed = Hasher()
    streamed.update(bytes_of("rune-encoded\0"))
    var pos = 0
    while pos < len(payload):
        var end = pos + CHUNK_LEN
        if end > len(payload):
            end = len(payload)
        streamed.update(sub(payload, pos, end))
        pos = end
    assert_true(digest == streamed.finalize())


def test_parallel_stripe_merging_matches_serial_for_unaligned_bases_and_workers() raises:
    var data = official_input(16 * CHUNK_LEN + 65 * BATCH_LEN + 4096)
    var prefix_list = [0, 1, 2, 3, 7, 15]
    var batch_list = [2, 3, 4, 7, 17]
    var tail_list = [1, 1024, 3085]
    for prefix_chunks in prefix_list:
        for batches in batch_list:
            for tail_len in tail_list:
                var prefix_len = prefix_chunks * CHUNK_LEN
                var batch_bytes = batches * BATCH_LEN
                var slice = sub(data, 0, prefix_len + batch_bytes + tail_len)
                var expected = hash(slice)

                var max_w = batches
                if max_w > MAX_PARALLEL_WORKERS:
                    max_w = MAX_PARALLEL_WORKERS
                for nworkers in range(2, max_w + 1):
                    var h = Hasher()
                    h.update(sub(slice, 0, prefix_len))
                    if prefix_len > 0:
                        # Flush the final full prefix chunk as non-root since tail_len >= 1.
                        var chunk_cv = h.chunk_state.output(False)
                        var total = h.chunk_state.chunk_counter + 1
                        h._add_chunk_cv(chunk_cv^, total)
                        h.chunk_state = ChunkState(total)
                    assert_equal(h.chunk_state.len(), 0)
                    update_batches_parallel(h, sub(slice, prefix_len, prefix_len + batch_bytes), batches, nworkers)
                    h.update(sub(slice, prefix_len + batch_bytes, len(slice)))
                    assert_true(h.finalize() == expected)


def test_parallel_workers_stays_serial_below_one_mib_threshold() raises:
    assert_equal(workers(0), 1)
    assert_equal(workers(1), 1)
    assert_equal(workers(PARALLEL_MIN_BYTES // BATCH_LEN - 1), 1)
    assert_true(workers(PARALLEL_MIN_BYTES // BATCH_LEN) <= MAX_PARALLEL_WORKERS)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
