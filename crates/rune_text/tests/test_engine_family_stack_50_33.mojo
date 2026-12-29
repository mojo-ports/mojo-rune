# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text/src/engine/mod.rs (FamilyStack)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.collections import List
from std.testing import TestSuite, assert_equal, assert_true
from rune_text.engine.family_stack import FamilyStack
from rune_text_fonts.collection import FamilyId


def test_family_stack_preserves_explicit_prefix_across_append_and_copy() raises:
    var ids = List[FamilyId]()
    for i in range(10):
        ids.append(FamilyId(UInt32(i + 1)))
    var stack = FamilyStack.from_slice(ids)
    assert_equal(stack.len(), 10)
    assert_equal(stack.explicit_len(), 10)

    stack.set_explicit_len(4)
    stack.push(FamilyId(11))
    assert_equal(stack.len(), 11)
    assert_equal(stack.explicit_len(), 4)

    var copied = stack.copy()
    copied.push(FamilyId(12))
    assert_equal(copied.len(), 12)
    assert_equal(copied.explicit_len(), 4)
    assert_equal(stack.len(), 11)
    assert_equal(stack.as_slice()[10].raw, 11)
    assert_equal(copied.as_slice()[11].raw, 12)


def test_family_stack_clamps_explicit_prefix_and_tracks_appends() raises:
    var stack = FamilyStack()
    stack.push(FamilyId(1))
    stack.push(FamilyId(2))
    assert_equal(stack.explicit_len(), 2)
    stack.set_explicit_len(1)
    stack.push(FamilyId(3))
    assert_equal(stack.explicit_len(), 1)
    stack.set_explicit_len(99)
    assert_equal(stack.explicit_len(), 3)
    assert_true(stack.as_slice()[0].raw == 1)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
