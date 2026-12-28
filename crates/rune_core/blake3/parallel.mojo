# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/blake3/parallel.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Stripe-based BLAKE3 batch hashing, single-threaded.

Upstream hashes non-root 4-chunk stripes on scoped threads and folds the frontiers into the
hasher's chaining-value stack. This port keeps the stripe split, the subtree frontier and the
left-to-right merge, but runs every stripe inline on the caller's thread (no threads in Mojo 1.3
here, see PORTING.md). The digest is the same because the merge is order-based, not timing-based.

Not ported: the SIMD `compress_4_chunks` batch kernel (chunks are hashed one by one through
`_hash_chunk`) and `available_parallelism` (the worker count is a pure function of the batch
count, with the core count fixed at MAX_PARALLEL_WORKERS).
"""

from rune_core.blake3.mod import Hasher, ChunkState, _hash_chunk, _parent_cv, _CHUNK_LEN

comptime BATCH_LEN = 4 * _CHUNK_LEN
"""One 4-chunk batch (`4 KiB`)."""
comptime PARALLEL_MIN_BYTES = 1024 * 1024
"""Minimum full-batch byte length before upstream would spawn helpers."""
comptime MIN_BATCHES_PER_WORKER = 96
"""Minimum 4-chunk batches per participating stripe."""
comptime MAX_PARALLEL_WORKERS = 4
"""Maximum stripes (including the caller's) for one update."""
comptime MAX_SUBTREE_NODES = 108
"""Worst-case partial subtree frontier length for any chunk range below 2^54."""


def workers(total_batches: Int) -> Int:
    """Number of stripes for `total_batches` 4-chunk batches; 1 means no split."""
    if total_batches < PARALLEL_MIN_BYTES // BATCH_LEN:
        return 1
    var w = total_batches // MIN_BATCHES_PER_WORKER
    if w > MAX_PARALLEL_WORKERS:
        w = MAX_PARALLEL_WORKERS
    if w < 1:
        w = 1
    return w


struct SubtreeStack(Copyable, Movable):
    """Partial subtree frontier for a contiguous run of non-root full chunks."""

    var cvs: List[UInt32]  # MAX_SUBTREE_NODES entries of 8 words, flattened
    var heights: List[Int]
    var len: Int

    def __init__(out self):
        self.cvs = List[UInt32]()
        for _ in range(MAX_SUBTREE_NODES * 8):
            self.cvs.append(0)
        self.heights = List[Int]()
        for _ in range(MAX_SUBTREE_NODES):
            self.heights.append(0)
        self.len = 0

    def push_chunk(mut self, cv: List[UInt32], total_chunks: UInt64):
        var cur = cv.copy()
        var tc = total_chunks
        var height = 0
        while (tc & 1) == 0 and self.len > 0:
            var top = self.len - 1
            if self.heights[top] != height:
                break
            self.len -= 1
            var left = List[UInt32]()
            for i in range(8):
                left.append(self.cvs[top * 8 + i])
            cur = _parent_cv(left, cur, False)
            height += 1
            tc >>= 1
        var idx = self.len
        for i in range(8):
            self.cvs[idx * 8 + i] = cur[i]
        self.heights[idx] = height
        self.len += 1


def _slice(data: List[UInt8], start: Int, count: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(count):
        out.append(data[start + i])
    return out^


def hash_batch_stripe(data: List[UInt8], start_counter: UInt64) -> SubtreeStack:
    """Frontier for the full chunks in `data` (a multiple of BATCH_LEN) from `start_counter`."""
    var stack = SubtreeStack()
    var counter = start_counter
    var nchunks = len(data) // _CHUNK_LEN
    for c in range(nchunks):
        var cv = _hash_chunk(data, c * _CHUNK_LEN, _CHUNK_LEN, counter, False)
        stack.push_chunk(cv, counter + 1)
        counter += 1
    return stack^


def merge_subtree_stack(mut h: Hasher, stack: SubtreeStack):
    """Folds a stripe frontier into `h`, left to right, and advances its chunk counter."""
    var total_chunks = h.chunk_state.chunk_counter
    for s in range(stack.len):
        var cur = List[UInt32]()
        for i in range(8):
            cur.append(stack.cvs[s * 8 + i])
        var hh = stack.heights[s]
        total_chunks += UInt64(1) << UInt64(hh)
        while ((total_chunks >> UInt64(hh)) & 1) == 0:
            var left = h._pop()
            cur = _parent_cv(left, cur, False)
            hh += 1
        h._push(cur)
    h.chunk_state.chunk_counter = total_chunks


def update_batches_parallel(mut h: Hasher, data: List[UInt8], total_batches: Int, nworkers: Int):
    """Hashes `total_batches` batches from `data` as `nworkers` stripes, in order."""
    var per = total_batches // nworkers
    var rem = total_batches % nworkers
    var cursor = h.chunk_state.chunk_counter
    var pos = 0
    var stacks = List[SubtreeStack]()
    for i in range(nworkers):
        var count = per
        if i < rem:
            count += 1
        var stripe = _slice(data, pos, count * BATCH_LEN)
        stacks.append(hash_batch_stripe(stripe, cursor))
        pos += count * BATCH_LEN
        cursor += UInt64(count) * 4
    for i in range(nworkers):
        merge_subtree_stack(h, stacks[i])
