# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-spell/src/macos.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""The macOS async spell-check path (upstream `request_misspelled` / `drain_async`), moved from
step 83 to step 101 because it needs an Objective-C block.

`request_misspelled` sends `-[NSSpellChecker requestCheckingOfString:range:types:options:
inSpellDocumentWithTag:completionHandler:]` with an `RcBlock` completion. AppKit runs the block
on its XPC reply queue (another thread); the block converts the UTF-16 ranges to byte ranges and
pushes `(generation, key, ranges)` onto a reply list guarded by an `os_unfair_lock`. The main
thread takes the list with `drain_async`.

Deviations (Mojo has no closures, `Arc`, `Mutex`, `thread_local!` or `rune_core::live::Wake`):
- the shared statics (`ASYNC_DONE`, `ASYNC_HAS_DONE`, `LATEST_REQUEST`) live in one `malloc`ed
  `SpellReplyQueue` the caller owns; the thread-local `MacAsyncState` is `SpellAsyncState`;
- the closure's captures are block capture words (queue, generation, key, request id, text
  length, a `malloc`ed UTF-16-to-byte map or 0 for ASCII, previous-had-marks); the map is freed
  by the block's dispose function;
- the `Weak<Wake>` is an optional C callback `wake(ctx)` stored in the queue, and
  `note_async_arrival` is the queue's arrival counter;
- `drain_async` returns the `(key, ranges)` replies of the current generation instead of
  inserting them into `rune_spell`'s `CheckedCache` (rune_objc sits below rune_spell), so the
  caller does `checked.clear_overflow()`, the inserts and `sync_gauge()`;
- `utf16_to_byte_map`, `common_prefix_len` and `preserved_prefix_ranges` are repeated here for
  the same layering reason (rune_spell/spell_macos.mojo has the step 83 copies).
"""

from std.collections import Set

from rune_objc.app_kit.spell import NSSpellChecker
from rune_objc.block import RcBlock, block_capture
from rune_objc.cf.string import NSString
from rune_objc.foundation.strings import NSTextCheckingType
from rune_objc.foundation.system import NSThread
from rune_objc.runtime.dispatch import send, send_v
from rune_objc.runtime.mod import NSRange, as_fn, calloc, cfn, fn_addr, free, malloc, peek, poke
from rune_objc.sel import require_class

comptime NOT_FOUND = 0x7FFFFFFFFFFFFFFF
"""`NSNotFound`, the location of a range that found nothing."""
comptime OFF_THREAD = False
"""AppKit's `NSSpellChecker` must be initialized on the main thread; async XPC checking is
handled natively, not on a background thread."""

# SpellReplyQueue layout (bytes): 0 os_unfair_lock | 8 has_done | 16 head reply | 24 tail reply
# | 32 latest request | 40 wake fn | 48 wake ctx | 56 arrivals.
comptime _LOCK = 0
comptime _HAS_DONE = 8
comptime _HEAD = 16
comptime _TAIL = 24
comptime _LATEST = 32
comptime _WAKE = 40
comptime _WAKE_CTX = 48
comptime _ARRIVALS = 56
comptime _QUEUE_SIZE = 64
# Reply node: 0 next | 8 generation | 16 key | 24 count | 32 (start, end) pairs.
comptime _NODE_PAIRS = 32


@fieldwise_init
struct SpellRange(Copyable, Equatable, ImplicitlyCopyable, Movable, Writable):
    """A misspelled byte range `start..end` of the checked text."""

    var start: Int
    var end: Int

    def write_to(self, mut writer: Some[Writer]):
        writer.write(self.start, "..", self.end)


@fieldwise_init
struct SpellReply(Copyable, Movable):
    """One completed check of the current generation: the text key and its ranges."""

    var key: UInt64
    var ranges: List[SpellRange]


def _lock(q: Int):
    cfn[def(Int) thin abi("C") -> None]("os_unfair_lock_lock")(q + _LOCK)


def _unlock(q: Int):
    cfn[def(Int) thin abi("C") -> None]("os_unfair_lock_unlock")(q + _LOCK)


struct SpellReplyQueue(Movable):
    """The reply hand-off between AppKit's reply queue and the main thread (upstream statics)."""

    var ptr: Int

    def __init__(out self, wake: Int = 0, wake_ctx: Int = 0):
        """`wake`, if not 0, is a `def(Int) abi("C")` called with `wake_ctx` on the reply queue
        when the newest request's reply arrives and changes the marks (upstream `Wake::notify`)."""
        self.ptr = calloc(1, _QUEUE_SIZE)
        poke[Int](self.ptr + _WAKE, wake)
        poke[Int](self.ptr + _WAKE_CTX, wake_ctx)

    def __deinit__(deinit self):
        # Requests still in flight keep their block and would write into freed memory: owners
        # keep the queue for the program's life, as upstream's statics are.
        var node = peek[Int](self.ptr + _HEAD)
        while node != 0:
            var next = peek[Int](node)
            free(node)
            node = next
        free(self.ptr)

    def arrivals(self) -> Int:
        """How many newest-request replies changed the marks (upstream `note_async_arrival`)."""
        _lock(self.ptr)
        var n = peek[Int](self.ptr + _ARRIVALS)
        _unlock(self.ptr)
        return n

    def has_done(self) -> Bool:
        _lock(self.ptr)
        var d = peek[Int](self.ptr + _HAS_DONE) != 0
        _unlock(self.ptr)
        return d

    def _next_request(self) -> Int:
        _lock(self.ptr)
        var id = peek[Int](self.ptr + _LATEST) + 1
        poke[Int](self.ptr + _LATEST, id)
        _unlock(self.ptr)
        return id

    def _take(self) -> Int:
        """Swap `has_done` to false and take the reply list (0 if nothing arrived)."""
        _lock(self.ptr)
        var head = 0
        if peek[Int](self.ptr + _HAS_DONE) != 0:
            head = peek[Int](self.ptr + _HEAD)
            poke[Int](self.ptr + _HEAD, 0)
            poke[Int](self.ptr + _TAIL, 0)
            poke[Int](self.ptr + _HAS_DONE, 0)
        _unlock(self.ptr)
        return head


struct SpellAsyncState(Movable):
    """Upstream `MacAsyncState`: main-thread bookkeeping of in-flight keys and the last text."""

    var generation: UInt64
    var in_flight: Set[UInt64]
    var last_text: String
    var last_ranges: List[SpellRange]
    var last_had_marks: Bool

    def __init__(out self):
        self.generation = 0
        self.in_flight = Set[UInt64]()
        self.last_text = String()
        self.last_ranges = List[SpellRange]()
        self.last_had_marks = False

    def _reset_if_new(mut self, generation: UInt64):
        if self.generation != generation:
            self.generation = generation
            self.in_flight = Set[UInt64]()
            self.last_text = String()
            self.last_ranges = List[SpellRange]()
            self.last_had_marks = False


def utf16_to_byte_map(text: String) -> List[Int]:
    """For each UTF-16 unit of `text`, the byte offset of its char; then `text`'s length."""
    var bytes = text.as_bytes()
    var n = len(bytes)
    var out = List[Int](capacity=n + 1)
    var i = 0
    while i < n:
        var w = _char_width(Int(bytes[i]))
        out.append(i)
        if w == 4:
            out.append(i)  # a surrogate pair
        i += w
    out.append(n)
    return out^


def _char_width(b: Int) -> Int:
    if b >= 0xF0:
        return 4
    if b >= 0xE0:
        return 3
    if b >= 0xC0:
        return 2
    return 1


def common_prefix_len(a: String, b: String) -> Int:
    """Bytes of the longest common prefix of whole chars."""
    var x = a.as_bytes()
    var y = b.as_bytes()
    var i = 0
    while i < len(x) and i < len(y):
        var w = _char_width(Int(x[i]))
        if _char_width(Int(y[i])) != w or i + w > len(x) or i + w > len(y):
            break
        var same = True
        for k in range(w):
            if x[i + k] != y[i + k]:
                same = False
                break
        if not same:
            break
        i += w
    return i


def _is_ascii_alnum(c: UInt8) -> Bool:
    return (c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122)


def preserved_prefix_ranges(last_text: String, last_ranges: List[SpellRange], text: String) -> List[SpellRange]:
    """The last ranges that end inside the unchanged prefix at a word end."""
    var out = List[SpellRange]()
    if len(last_ranges) == 0 or last_text.byte_length() == 0:
        return out^
    var prefix = common_prefix_len(last_text, text)
    if prefix == 0:
        return out^
    var bytes = text.as_bytes()
    for r in last_ranges:
        if r.end <= prefix and r.start < r.end and (r.end >= len(bytes) or not _is_ascii_alnum(bytes[r.end])):
            out.append(r)
    return out^


def _completion(block: Int, seq: Int, results: Int, orthography: Int, word_count: Int) abi("C"):
    """The completion handler, on AppKit's reply queue: `(NSInteger, NSArray<NSTextCheckingResult>,
    NSOrthography, NSInteger)`."""
    var q = block_capture(block, 0)
    var generation = block_capture(block, 1)
    var key = block_capture(block, 2)
    var req_id = block_capture(block, 3)
    var text_len = block_capture(block, 4)
    var map = block_capture(block, 5)  # 0: ASCII text
    var prev_had_marks = block_capture(block, 6) != 0

    var cls = require_class("NSTextCheckingResult")
    var n = send[Int](results, "count")
    var node = malloc(_NODE_PAIRS + 16 * max(n, 1))
    var found = 0
    for idx in range(n):
        var item = send[Int](results, "objectAtIndex:", idx)
        if item == 0 or not send[Bool](item, "isKindOfClass:", cls):
            continue
        var kind = send[UInt64](item, "resultType")
        if kind & NSTextCheckingType.Spelling.bits() == 0:
            continue
        var r = send[NSRange](item, "range")
        if Int(r.location) == NOT_FOUND or r.length == 0:
            continue
        var u0 = Int(r.location)
        var u1 = u0 + Int(r.length)
        var a = u0
        var b = u1
        if map == 0:
            if not (u0 < u1 and u1 <= text_len):
                continue
        else:
            var units = peek[Int](map)
            if u0 >= units or u1 >= units:
                continue
            a = peek[Int](map + 8 * (1 + u0))
            b = peek[Int](map + 8 * (1 + u1))
            if a >= b:
                continue
        poke[Int](node + _NODE_PAIRS + 16 * found, a)
        poke[Int](node + _NODE_PAIRS + 16 * found + 8, b)
        found += 1
    poke[Int](node, 0)
    poke[Int](node + 8, generation)
    poke[Int](node + 16, key)
    poke[Int](node + 24, found)

    _lock(q)
    var tail = peek[Int](q + _TAIL)
    if tail == 0:
        poke[Int](q + _HEAD, node)
    else:
        poke[Int](tail, node)
    poke[Int](q + _TAIL, node)
    poke[Int](q + _HAS_DONE, 1)
    var notify = req_id == peek[Int](q + _LATEST) and (found > 0 or prev_had_marks)
    if notify:
        poke[Int](q + _ARRIVALS, peek[Int](q + _ARRIVALS) + 1)
    var wake = peek[Int](q + _WAKE)
    var wake_ctx = peek[Int](q + _WAKE_CTX)
    _unlock(q)
    if notify and wake != 0:
        cfn_call_wake(wake, wake_ctx)


def cfn_call_wake(wake: Int, ctx: Int):
    as_fn[def(Int) thin abi("C") -> None](wake)(ctx)


def _dispose(block: Int) abi("C"):
    var map = block_capture(block, 5)
    if map != 0:
        free(map)


def _is_ascii(text: String) -> Bool:
    for b in text.as_bytes():
        if b >= 0x80:
            return False
    return True


def request_misspelled(
    queue: SpellReplyQueue, mut state: SpellAsyncState, key: UInt64, generation: UInt64, text: String
) -> List[SpellRange]:
    """Schedules a non-blocking AppKit spell check of `text` and returns the unchanged prefix's
    earlier misspellings at once, so squiggles before the caret do not flicker while typing."""
    if not NSThread.is_main_thread():
        return List[SpellRange]()
    var checker = NSSpellChecker.shared_spell_checker()
    state._reset_if_new(generation)
    var fallback = preserved_prefix_ranges(state.last_text, state.last_ranges, text)
    state.last_text = text
    if len(state.in_flight) > 64:
        state.in_flight = Set[UInt64]()
    var dispatch = key not in state.in_flight
    state.in_flight.add(key)
    var prev_had_marks = state.last_had_marks
    if not dispatch:
        return fallback^

    var req_id = queue._next_request()
    var map = 0
    if not _is_ascii(text):
        var m = utf16_to_byte_map(text)
        map = malloc(8 * (len(m) + 1))
        poke[Int](map, len(m))
        for i in range(len(m)):
            poke[Int](map + 8 * (1 + i), m[i])

    var pool = send[Int](require_class("NSAutoreleasePool"), "new")
    var string = NSString.from_str(text)
    var range = NSRange(0, UInt(string.length()))
    var invoke: def(Int, Int, Int, Int, Int) thin abi("C") -> None = _completion
    var dispose: def(Int) thin abi("C") -> None = _dispose
    var completion = RcBlock.new(
        fn_addr(invoke),
        [queue.ptr, Int(generation), Int(key), req_id, text.byte_length(), map, Int(prev_had_marks)],
        fn_addr(dispose),
    )
    _ = checker[].request_checking_of_string(
        string, range, NSTextCheckingType.Spelling.bits(), 0, 0, completion.as_ptr()
    )
    _ = completion^  # AppKit copied the block
    send_v(pool, "drain")
    return fallback^


def drain_async(queue: SpellReplyQueue, mut state: SpellAsyncState, generation: UInt64) -> List[SpellReply]:
    """Takes the completed replies; returns those of `generation` for the caller's cache."""
    var out = List[SpellReply]()
    var node = queue._take()
    if node == 0:
        return out^
    state._reset_if_new(generation)
    while node != 0:
        var item_gen = UInt64(peek[Int](node + 8))
        var key = UInt64(peek[Int](node + 16))
        var count = peek[Int](node + 24)
        state.in_flight.discard(key)
        if item_gen == generation:
            var ranges = List[SpellRange](capacity=count)
            for i in range(count):
                ranges.append(SpellRange(peek[Int](node + _NODE_PAIRS + 16 * i), peek[Int](node + _NODE_PAIRS + 16 * i + 8)))
            state.last_had_marks = len(ranges) > 0
            state.last_ranges = ranges.copy()
            out.append(SpellReply(key, ranges^))
        var next = peek[Int](node)
        free(node)
        node = next
    return out^
