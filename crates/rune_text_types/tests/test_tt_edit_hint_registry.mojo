from std.testing import TestSuite, assert_equal, assert_false, assert_true
from rune_text_types.tt_edit_hint_registry import EditHintRegistry


def test_note_preedit_lookup_and_certification() raises:
    var registry = EditHintRegistry()
    registry.note_preedit(100, 5, 7, 11, 0xAA, (UInt64(0xBB), UInt32(1), UInt32(2), UInt32(3)))
    var found = registry.lookup(100, 5)
    assert_true(Bool(found))
    assert_equal(found.value().content_hash(), UInt64(0xBB))
    registry.certify_shape(100, 5, 0xBB, 0xCC)
    assert_equal(registry.lookup(100, 5).value().certified_shape_key.value(), UInt64(0xCC))
    registry.note_previous_edit(100, 5, 7, 11, None)
    assert_false(Bool(registry.lookup(100, 5).value().certified_shape_key))


def test_replacement_model_eviction_and_clear() raises:
    var registry = EditHintRegistry()
    registry.note_edit(100, 5, 1, 1, 0xA0)
    registry.note_edit(100, 7, 2, 2, 0xB0)
    assert_false(Bool(registry.lookup(100, 5)))
    assert_equal(registry.hint_content_hash(100, 7).value(), UInt64(0xB0))
    registry.note_edit(200, 1, 2, 3, 0xC0)
    registry.evict_model(2)
    assert_false(Bool(registry.lookup(100, 7)))
    assert_false(Bool(registry.lookup(200, 1)))
    registry.note_edit(300, 2, 3, 4, 0xD0)
    registry.clear()
    assert_false(Bool(registry.lookup(300, 2)))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
