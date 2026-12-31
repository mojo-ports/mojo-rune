# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-headless/src/diff/myers_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Four of the five upstream tests. The fifth (word_changes_cover_changed_words_and_join_across_spaces)
# needs word_diff from diff/words.mojo, which step 132.11 has not ported yet, so it is left out here.
from std.testing import assert_true, assert_equal, TestSuite
from rune_headless.diff.myers import diff, Op


# Replays an edit script over a and b, checking each Equal run, and returns what it rebuilt from the
# new side together with the number of equal items.
def apply[T: Equatable & Copyable & Deinitable](a: List[T], b: List[T], ops: List[Op]) raises -> Tuple[List[T], Int]:
    var out = List[T]()
    var same = 0
    for op in ops:
        match op:
            case Op.Equal(e):
                for k in range(e.len):
                    assert_true(a[e.old + k] == b[e.new + k])
                    out.append(a[e.old + k].copy())
                same += e.len
            case Op.Delete(_):
                pass
            case Op.Insert(i):
                for k in range(i.len):
                    out.append(b[i.new + k].copy())
    return (out^, same)


# A compact text form of a script, one run per entry, for exact comparisons.
def show(ops: List[Op]) -> String:
    var parts = List[String]()
    for op in ops:
        match op:
            case Op.Equal(e):
                parts.append("E " + String(e.old) + " " + String(e.new) + " " + String(e.len))
            case Op.Delete(d):
                parts.append("D " + String(d.old) + " " + String(d.len))
            case Op.Insert(i):
                parts.append("I " + String(i.new) + " " + String(i.len))
    var s = String("")
    for k in range(len(parts)):
        if k > 0:
            s += " | "
        s += parts[k]
    return s


# Longest common subsequence length, the reference the script's equal count must hit.
def lcs[T: Equatable](a: List[T], b: List[T]) -> Int:
    var w = len(b) + 1
    var dp = List[Int](length=(len(a) + 1) * w, fill=0)
    for i in range(len(a) - 1, -1, -1):
        for j in range(len(b) - 1, -1, -1):
            if a[i] == b[j]:
                dp[i * w + j] = dp[(i + 1) * w + j + 1] + 1
            else:
                dp[i * w + j] = max(dp[(i + 1) * w + j], dp[i * w + j + 1])
    return dp[0]


struct Xorshift(Movable):
    var seed: UInt64

    def __init__(out self, seed: UInt64):
        self.seed = seed

    def next(mut self, n: UInt64) -> UInt64:
        self.seed ^= self.seed << 13
        self.seed ^= self.seed >> 7
        self.seed ^= self.seed << 17
        return self.seed % n


def test_scripts_are_minimal_and_rebuild_the_new_side() raises:
    var rng = Xorshift(0x2545_F491)
    for round in range(1200):
        var length: UInt64
        var alphabet: UInt64
        if round % 3 == 0:
            length = 40
            alphabet = 3
        else:
            length = 14
            alphabet = 4
        var la = Int(rng.next(length))
        var lb = Int(rng.next(length))
        var a = List[Int]()
        for _ in range(la):
            a.append(Int(rng.next(alphabet)))
        var b = List[Int]()
        for _ in range(lb):
            b.append(Int(rng.next(alphabet)))
        var ops = diff(a, b)
        var res = apply(a, b, ops)
        assert_true(res[0] == b)
        assert_equal(res[1], lcs(a, b))


def test_many_scattered_edits_still_diff_line_by_line() raises:
    # Far past MAX_D edits: every seventh line changed across 30,000.
    var a = List[Int]()
    var b = List[Int]()
    for i in range(30000):
        a.append(i)
        if i % 7 == 3:
            b.append(i + 1000000)
        else:
            b.append(i)
    var ops = diff(a, b)
    var res = apply(a, b, ops)
    assert_true(res[0] == b)
    assert_equal(res[1], 30000 - 4286)  # only the changed lines differ


def test_adversarial_inputs_stay_within_bounds_and_rebuild_the_new_side() raises:
    # All equal.
    var eq = List[Int]()
    for i in range(2500):
        eq.append(i)
    assert_equal(show(diff(eq, eq)), "E 0 0 2500")

    # All different, both below and past MAX_D.
    for n in [50, 2000]:
        var a = List[Int]()
        var b = List[Int]()
        for i in range(n):
            a.append(i)
            b.append(n + i)
        var res = apply(a, b, diff(a, b))
        assert_true(res[0] == b)
        assert_equal(res[1], 0)

    # Short side matching inside a much longer side (both within and past MAX_D).
    var short = List[Int]()
    for i in range(1, 6):
        short.append(i)
    for length in [20, 2500]:
        var long = List[Int]()
        for i in range(length):
            long.append(i)
        var res = apply(short, long, diff(short, long))
        assert_true(res[0] == long)
        assert_equal(res[1], 5)

        var rev = apply(long, short, diff(long, short))
        assert_true(rev[0] == short)
        assert_equal(rev[1], 5)

    # Repeated identical blocks (classic Myers pathology).
    var a = List[Int]()
    for _ in range(400):
        a.extend([1, 2, 3, 4])
    var b = a.copy()
    # a.splice(800..804, [9, 9])
    var a2 = List[Int]()
    for i in range(800):
        a2.append(a[i])
    a2.append(9)
    a2.append(9)
    for i in range(804, len(a)):
        a2.append(a[i])
    # b.splice(400..400, [1, 2, 3, 4, 8, 8])
    var b2 = List[Int]()
    for i in range(400):
        b2.append(b[i])
    b2.extend([1, 2, 3, 4, 8, 8])
    for i in range(400, len(b)):
        b2.append(b[i])
    var res = apply(a2, b2, diff(a2, b2))
    assert_true(res[0] == b2)
    assert_true(res[1] >= 1596)


def test_runs_coalesce_with_deletions_first() raises:
    var a = List[String]()
    for s in ["a", "b", "c", "d"]:
        a.append(String(s))
    var b = List[String]()
    for s in ["a", "x", "y", "d", "e"]:
        b.append(String(s))
    assert_equal(
        show(diff(a, b)),
        "E 0 0 1 | D 1 2 | I 1 2 | E 3 3 1 | I 4 1",
    )
    var empty = List[UInt8]()
    assert_equal(show(diff(empty, empty)), "")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
