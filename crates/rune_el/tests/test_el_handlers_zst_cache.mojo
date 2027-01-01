# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/el/handlers/zst_cache_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Generic-core checks for zst_cache (cap, MRU promotion, overflow, clear), plus the two upstream
# inline tests of zst_cache.rs at the cache-core level:
#   all_cached_handles_and_setters_share_rc_and_drain_on_rest -> test_all_cached_handles_share_identity_and_drain_on_rest
#   drop_zsts_bypass_all_caches_and_drop_promptly            -> test_drop_zsts_bypass_all_caches_and_drop_promptly
# Substitutions (no Rc, no thread-local, no unwinding):
#   Rc::ptr_eq            -> equality of explicit ids minted by `mint` (value identity via get_or_insert)
#   TypeId key            -> explicit Int key per (family, function) pair; slot indices in upstream
#                            CacheSlot order (PressFn, LayoutTxFn, EditFn, InputKeyFn, WindowFocusFn,
#                            DragFn, PointerFn, WheelFn)
#   thread-local rest()   -> ZstCache.clear() (upstream rest/clear_caches drain)
#   TEST_ZST_DROPS (TLS)  -> explicit counter cell passed to every probe
#   size_of == 0 of ZST   -> not ported: Mojo probes carry an Int id, so no zero-size check
# Not ported (blocked on other parts): El setters (on_layout, on_visible, on_submit, chain_*),
# EditLens/SecretEditLens and the other handle types' ptr_eq, the sanity invocations, and the
# capturing-closure bypass checks that need El builders.
from std.memory.alloc import unsafe_alloc
from std.testing import TestSuite, assert_true, assert_false, assert_equal
from rune_el.el.handlers.zst_cache import ZstCache, MAX_CACHE_LEN, MRU_LEN, cached_handler

# Upstream CacheSlot order (the eight slots reported by all_cache_stats).
comptime PRESS = 0
comptime LAYOUT_TX = 1
comptime EDIT = 2
comptime INPUT_KEY = 3
comptime WINDOW_FOCUS = 4
comptime DRAG = 5
comptime POINTER = 6
comptime WHEEL = 7
comptime SLOT_COUNT = 8

# Explicit stand-ins for TypeId keys. Each upstream (family, function) pair gets its own key.
comptime TX_ANY = 1
comptime TX_ERASED = 2
comptime TX_NEW = 3
comptime SUBMIT_NEW = 4
comptime EDIT_NEW = 10
comptime EDIT_OPT = 11
comptime EDIT_ERASED = 12
comptime EDIT_ERASED_OPT = 13
comptime EDIT_OTHER = 14
comptime EDIT_NEW_OTHER_S = 15
comptime SECRET_NEW = 20
comptime SECRET_OPT = 21
comptime SECRET_ERASED = 22
comptime SECRET_ERASED_OPT = 23
comptime SECRET_OTHER = 24
comptime BOOL_NEW = 30
comptime BOOL_ANY = 31
comptime BOOL_ERASED = 32
comptime BOOL_OTHER = 33
comptime KEY_NEW = 40
comptime KEY_ANY = 41
comptime KEY_ERASED = 42
comptime DRAG_NEW = 50
comptime DRAG_ANY = 51
comptime DRAG_ERASED = 52
comptime LAYOUT_NEW = 60
comptime LAYOUT_ANY = 61
comptime LAYOUT_ERASED = 62
comptime POINTER_NEW = 70
comptime POINTER_ANY = 71
comptime POINTER_ERASED = 72
comptime WHEEL_NEW = 80
comptime WHEEL_ANY = 81
comptime WHEEL_ERASED = 82


def mint(mut c: ZstCache[Int], key: Int, slot: Int, mut next_id: Int) raises -> Int:
    """Builds a fresh explicit id, then returns the cached id for `key` or stores this one."""
    next_id += 1
    return c.get_or_insert(key, slot, next_id)


def assert_pairwise_distinct(ids: List[Int]) raises:
    for i in range(len(ids)):
        for j in range(i + 1, len(ids)):
            assert_true(ids[i] != ids[j], "entries aliased")


def assert_slot_counts(c: ZstCache[Int], expect: Int) raises:
    for slot in range(SLOT_COUNT):
        assert_equal(c.count(slot), expect)


def test_insert_then_get_hits_same_value() raises:
    var c = ZstCache[Int](2)
    assert_true(c.insert(10, 0, 100))
    assert_equal(c.get(10).value(), 100)
    assert_equal(c.count(0), 1)


def test_duplicate_key_is_not_stored_twice() raises:
    var c = ZstCache[Int](1)
    assert_true(c.insert(1, 0, 5))
    assert_false(c.insert(1, 0, 6))
    assert_equal(c.count(0), 1)
    assert_equal(c.get(1).value(), 5)


def test_slot_cap_rejects_new_keys_without_evicting() raises:
    var c = ZstCache[Int](2)
    for k in range(MAX_CACHE_LEN):
        assert_true(c.insert(k, 0, k))
    assert_equal(c.count(0), MAX_CACHE_LEN)
    assert_false(c.insert(MAX_CACHE_LEN + 1, 0, -1))
    assert_equal(c.count(0), MAX_CACHE_LEN)
    # A different slot is not starved by the full one.
    assert_true(c.insert(MAX_CACHE_LEN + 2, 1, 7))
    assert_equal(c.count(1), 1)
    # Every original key still hits.
    for k in range(MAX_CACHE_LEN):
        assert_equal(c.get(k).value(), k)


def test_overflow_entries_are_promoted_on_get() raises:
    var c = ZstCache[Int](1)
    for k in range(MRU_LEN + 2):
        assert_true(c.insert(k, 0, k * 10))
    # Keys 0 and 1 were evicted to overflow; a get brings them back.
    assert_equal(c.get(0).value(), 0)
    assert_equal(c.get(1).value(), 10)
    for k in range(MRU_LEN + 2):
        assert_equal(c.get(k).value(), k * 10)


def test_miss_returns_none() raises:
    var c = ZstCache[Int](1)
    assert_false(Bool(c.get(42)))


def test_clear_drops_entries_and_counts() raises:
    var c = ZstCache[Int](1)
    for k in range(MRU_LEN + 3):
        assert_true(c.insert(k, 0, k))
    c.clear()
    assert_equal(c.count(0), 0)
    for k in range(MRU_LEN + 3):
        assert_false(Bool(c.get(k)))
    assert_true(c.insert(0, 0, 9))
    assert_equal(c.get(0).value(), 9)


def test_all_cached_handles_share_identity_and_drain_on_rest() raises:
    # Upstream: all_cached_handles_and_setters_share_rc_and_drain_on_rest (cache-core form).
    var c = ZstCache[Int](SLOT_COUNT)
    var next_id = 0
    assert_slot_counts(c, 0)

    # TxHandler::any, from_erased, new
    var tx_a1 = mint(c, TX_ANY, PRESS, next_id)
    var tx_a2 = mint(c, TX_ANY, PRESS, next_id)
    var tx_e1 = mint(c, TX_ERASED, PRESS, next_id)
    var tx_e2 = mint(c, TX_ERASED, PRESS, next_id)
    var tx_n1 = mint(c, TX_NEW, PRESS, next_id)
    assert_equal(tx_a1, tx_a2)
    assert_equal(tx_e1, tx_e2)
    assert_pairwise_distinct([tx_a1, tx_e1, tx_n1])

    # EditLens (new, new_opt, from_erased, from_erased_opt, other) and SecretEditLens (EditFn)
    var e_n1 = mint(c, EDIT_NEW, EDIT, next_id)
    assert_equal(e_n1, mint(c, EDIT_NEW, EDIT, next_id))
    var e_o1 = mint(c, EDIT_OPT, EDIT, next_id)
    assert_equal(e_o1, mint(c, EDIT_OPT, EDIT, next_id))
    var e_e1 = mint(c, EDIT_ERASED, EDIT, next_id)
    assert_equal(e_e1, mint(c, EDIT_ERASED, EDIT, next_id))
    var e_eo1 = mint(c, EDIT_ERASED_OPT, EDIT, next_id)
    assert_equal(e_eo1, mint(c, EDIT_ERASED_OPT, EDIT, next_id))
    var e_other = mint(c, EDIT_OTHER, EDIT, next_id)
    assert_pairwise_distinct([e_n1, e_o1, e_e1, e_eo1, e_other])

    var s_n1 = mint(c, SECRET_NEW, EDIT, next_id)
    assert_equal(s_n1, mint(c, SECRET_NEW, EDIT, next_id))
    var s_o1 = mint(c, SECRET_OPT, EDIT, next_id)
    assert_equal(s_o1, mint(c, SECRET_OPT, EDIT, next_id))
    var s_e1 = mint(c, SECRET_ERASED, EDIT, next_id)
    assert_equal(s_e1, mint(c, SECRET_ERASED, EDIT, next_id))
    var s_eo1 = mint(c, SECRET_ERASED_OPT, EDIT, next_id)
    assert_equal(s_eo1, mint(c, SECRET_ERASED_OPT, EDIT, next_id))
    var s_other = mint(c, SECRET_OTHER, EDIT, next_id)
    assert_pairwise_distinct([s_n1, s_o1, s_e1, s_eo1, s_other, e_n1, e_o1])

    # Submit (PressFn) is distinct from TxHandler::new, same as upstream
    var submit = mint(c, SUBMIT_NEW, PRESS, next_id)
    assert_equal(submit, mint(c, SUBMIT_NEW, PRESS, next_id))
    assert_pairwise_distinct([tx_n1, submit])

    # BoolHandler, KeyHandler, DragHandler, LayoutHandler, PointerHandler, WheelHandler
    var b_n1 = mint(c, BOOL_NEW, WINDOW_FOCUS, next_id)
    assert_equal(b_n1, mint(c, BOOL_NEW, WINDOW_FOCUS, next_id))
    var b_a1 = mint(c, BOOL_ANY, WINDOW_FOCUS, next_id)
    assert_equal(b_a1, mint(c, BOOL_ANY, WINDOW_FOCUS, next_id))
    var b_e1 = mint(c, BOOL_ERASED, WINDOW_FOCUS, next_id)
    assert_equal(b_e1, mint(c, BOOL_ERASED, WINDOW_FOCUS, next_id))
    var b_o = mint(c, BOOL_OTHER, WINDOW_FOCUS, next_id)
    assert_pairwise_distinct([b_n1, b_a1, b_e1, b_o])

    var k_n1 = mint(c, KEY_NEW, INPUT_KEY, next_id)
    assert_equal(k_n1, mint(c, KEY_NEW, INPUT_KEY, next_id))
    var k_a1 = mint(c, KEY_ANY, INPUT_KEY, next_id)
    assert_equal(k_a1, mint(c, KEY_ANY, INPUT_KEY, next_id))
    var k_e1 = mint(c, KEY_ERASED, INPUT_KEY, next_id)
    assert_equal(k_e1, mint(c, KEY_ERASED, INPUT_KEY, next_id))
    assert_pairwise_distinct([k_n1, k_a1, k_e1])

    var d_n1 = mint(c, DRAG_NEW, DRAG, next_id)
    assert_equal(d_n1, mint(c, DRAG_NEW, DRAG, next_id))
    var d_a1 = mint(c, DRAG_ANY, DRAG, next_id)
    assert_equal(d_a1, mint(c, DRAG_ANY, DRAG, next_id))
    var d_e1 = mint(c, DRAG_ERASED, DRAG, next_id)
    assert_equal(d_e1, mint(c, DRAG_ERASED, DRAG, next_id))
    assert_pairwise_distinct([d_n1, d_a1, d_e1])

    var l_n1 = mint(c, LAYOUT_NEW, LAYOUT_TX, next_id)
    assert_equal(l_n1, mint(c, LAYOUT_NEW, LAYOUT_TX, next_id))
    var l_a1 = mint(c, LAYOUT_ANY, LAYOUT_TX, next_id)
    assert_equal(l_a1, mint(c, LAYOUT_ANY, LAYOUT_TX, next_id))
    var l_e1 = mint(c, LAYOUT_ERASED, LAYOUT_TX, next_id)
    assert_equal(l_e1, mint(c, LAYOUT_ERASED, LAYOUT_TX, next_id))
    assert_pairwise_distinct([l_n1, l_a1, l_e1])

    var p_n1 = mint(c, POINTER_NEW, POINTER, next_id)
    assert_equal(p_n1, mint(c, POINTER_NEW, POINTER, next_id))
    var p_a1 = mint(c, POINTER_ANY, POINTER, next_id)
    assert_equal(p_a1, mint(c, POINTER_ANY, POINTER, next_id))
    var p_e1 = mint(c, POINTER_ERASED, POINTER, next_id)
    assert_equal(p_e1, mint(c, POINTER_ERASED, POINTER, next_id))
    assert_pairwise_distinct([p_n1, p_a1, p_e1])

    var w_n1 = mint(c, WHEEL_NEW, WHEEL, next_id)
    assert_equal(w_n1, mint(c, WHEEL_NEW, WHEEL, next_id))
    var w_a1 = mint(c, WHEEL_ANY, WHEEL, next_id)
    assert_equal(w_a1, mint(c, WHEEL_ANY, WHEEL, next_id))
    var w_e1 = mint(c, WHEEL_ERASED, WHEEL, next_id)
    assert_equal(w_e1, mint(c, WHEEL_ERASED, WHEEL, next_id))
    assert_pairwise_distinct([w_n1, w_a1, w_e1])

    # Same (Tag, F) with a different S stays distinct
    var same_tf_other_s = mint(c, EDIT_NEW_OTHER_S, EDIT, next_id)
    assert_pairwise_distinct([same_tf_other_s, e_n1])

    # All 8 caches are populated, then rest() (clear) drains every slot to 0
    for slot in range(SLOT_COUNT):
        assert_true(c.count(slot) > 0)
    c.clear()
    assert_slot_counts(c, 0)

    # Re-populating after rest() yields fresh ids, shared again per key, one entry per slot
    var e_after_1 = mint(c, EDIT_NEW, EDIT, next_id)
    var e_after_2 = mint(c, EDIT_NEW, EDIT, next_id)
    assert_true(e_n1 != e_after_1)
    assert_equal(e_after_1, e_after_2)
    _ = mint(c, TX_ANY, PRESS, next_id)
    _ = mint(c, LAYOUT_ANY, LAYOUT_TX, next_id)
    _ = mint(c, KEY_ANY, INPUT_KEY, next_id)
    _ = mint(c, BOOL_ANY, WINDOW_FOCUS, next_id)
    _ = mint(c, DRAG_ANY, DRAG, next_id)
    _ = mint(c, POINTER_ANY, POINTER, next_id)
    _ = mint(c, WHEEL_ANY, WHEEL, next_id)
    assert_slot_counts(c, 1)
    c.clear()
    assert_slot_counts(c, 0)


def test_cap_overflow_falls_back_without_evicting() raises:
    # Upstream: once a handler slot holds MAX_CACHE_LEN entries, a new key falls back to an
    # unstored fresh value, and existing entries are not evicted.
    var c = ZstCache[Int](1)
    var next_id = 0
    for k in range(MAX_CACHE_LEN):
        assert_equal(mint(c, k, 0, next_id), next_id)
    var fallback_a = mint(c, MAX_CACHE_LEN, 0, next_id)
    var fallback_b = mint(c, MAX_CACHE_LEN, 0, next_id)
    assert_true(fallback_a != fallback_b)
    assert_equal(c.count(0), MAX_CACHE_LEN)
    assert_false(c.contains(MAX_CACHE_LEN))
    for k in range(MAX_CACHE_LEN):
        assert_equal(c.get(k).value(), k + 1)


struct DropProbe(Movable):
    """Stateful stand-in for upstream DropZst: its drop bumps an explicit counter cell."""

    var counter: Pointer[Int, MutUntrackedOrigin]
    var id: Int

    def __init__(out self, counter: Pointer[Int, MutUntrackedOrigin], id: Int):
        self.counter = counter
        self.id = id

    def __deinit__(deinit self):
        self.counter[] += 1


def drop_probe_round(mut c: ZstCache[Int], counter: Pointer[Int, MutUntrackedOrigin], mut next_id: Int) raises:
    # Eight families (two probes each) plus the submit pair: 18 probes, none may enter a cache.
    for _ in range(9):
        next_id += 1
        var a = cached_handler(DropProbe(counter, next_id))
        next_id += 1
        var b = cached_handler(DropProbe(counter, next_id))
        assert_true(a.id != b.id)
    assert_slot_counts(c, 0)


def test_drop_zsts_bypass_all_caches_and_drop_promptly() raises:
    # Upstream: drop_zsts_bypass_all_caches_and_drop_promptly. The counter is explicit (no TLS).
    var c = ZstCache[Int](SLOT_COUNT)
    var counter = unsafe_alloc[Int](1)
    counter[] = 0
    var next_id = 0
    drop_probe_round(c, counter, next_id)
    assert_equal(counter[], 18)
    assert_slot_counts(c, 0)
    counter.unsafe_free()


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
