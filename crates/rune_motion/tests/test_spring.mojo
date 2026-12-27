from std.testing import assert_true, assert_almost_equal, TestSuite
from rune_motion.spring import Spring


def test_converges_to_target() raises:
    for b in [Float32(-0.5), 0.0, 0.3, 0.9]:  # over, critical, under
        var s = Spring(0.5, b)
        var r = s.sample(0.0, 0.0, 1.0, 10.0)
        assert_almost_equal(r[0], 1.0, atol=1e-4)
        assert_almost_equal(r[1], 0.0, atol=1e-3)


def test_starts_at_x0() raises:
    for b in [Float32(-0.5), 0.0, 0.3]:
        var r = Spring(0.5, b).sample(2.0, 1.5, 5.0, 0.0)
        assert_almost_equal(r[0], 2.0, atol=1e-5)
        assert_almost_equal(r[1], 1.5, atol=1e-4)


def test_zeta_omega_roundtrip() raises:
    var s = Spring.from_stiffness_damping(100.0, 10.0, 1.0)
    assert_almost_equal(s.stiffness(), 100.0, rtol=1e-3)
    assert_almost_equal(s.damping(), 10.0, rtol=1e-3)


def test_settling_duration() raises:
    var s = Spring(0.5, 0.3)
    var d = s.settling_duration(0.002)
    assert_true(d > 0.0 and d < 120.0)
    var r = s.sample(0.0, 0.0, 1.0, d + 0.01)
    assert_almost_equal(r[0], 1.0, atol=0.003)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
