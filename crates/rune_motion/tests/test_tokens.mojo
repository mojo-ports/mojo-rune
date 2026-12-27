from std.testing import assert_true, assert_equal, assert_almost_equal, TestSuite
from rune_motion.spring import Spring
from rune_motion.curve import Curve
import rune_motion.tokens as tokens
def test_exit_not_longer_than_enter() raises:
    var names = tokens.all_names()
    var pairs = tokens.all_pairs()
    assert_equal(len(names), 8)
    for i in range(len(pairs)):
        assert_true(pairs[i].exit.duration <= pairs[i].enter.duration)
        assert_true(Spring.valid(pairs[i].enter.duration, pairs[i].enter.bounce))
        assert_true(Spring.valid(pairs[i].exit.duration, pairs[i].exit.bounce))


def test_aliases_and_css() raises:
    assert_true(tokens.SNAPPY() == tokens.SNAP())
    assert_true(tokens.DEFAULT() == tokens.SETTLE())
    assert_true(tokens.SLOW() == tokens.DRIFT())
    assert_equal(tokens.REDUCED_FADE().logical_duration(), 0.18)
    assert_almost_equal(tokens.CSS_ENTER().logical_duration(), 0.15)
    assert_almost_equal(tokens.CSS_EXIT().logical_duration(), 0.11)


def test_follow_springs() raises:
    assert_almost_equal(tokens.follow_lead().omega(), 34.0, rtol=1e-4)
    assert_almost_equal(tokens.follow_lead().zeta(), 0.86, rtol=1e-4)
    assert_almost_equal(tokens.follow_trail().zeta(), 1.0, rtol=1e-4)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
