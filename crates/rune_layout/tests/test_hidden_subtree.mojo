# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-layout/tests/hidden_subtree.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Hidden-subtree invalidation tests.

Step 60.5 (upstream hidden_subtree.rs, 5 tests). Ported: 0 of 5.
Not ported (reason: every test asserts the box-written and cache-state invariants of the store
(`clear_box_written`, `is_box_written`, `has_any_box_written`, `has_cached_layout`, `clear_slot_cache`,
`set_style_and_mark_ancestors` with ancestors, `compute_subtree_layout`, `restore_prev_boxes`, `reuse_slot`,
`begin_partial_commit`, `abort_partial_commit`, `finish_partial_commit`, `rekey_and_reuse_batch`,
`splice_parked_subtree`, `snapshot_parked_slot`, `stage_park_slots`, `commit_staged_park_slots`, `release_parked_slots`,
`is_slot_parked`, `end_commit` with a root callback). The Mojo store has none of these yet; they are the commit/dirty
API that step 60.11 and 60.12 add. Ported with those steps.)
"""
from std.testing import TestSuite


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
