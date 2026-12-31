# Port test for the AudioRenderCallback alias (Rust `Arc<dyn Fn(&mut [f32], AudioRenderInfo) -> usize>`).
from std.testing import TestSuite, assert_equal, assert_true

from rune_media_av.audio.render import AudioRenderCallback, AudioRenderInfo
from rune_port_rt.dyn_fn import RcDynFn1Mut1


def fill_ramp(info: AudioRenderInfo, mut samples: List[Float32]) -> Int:
    var frames = len(samples) // 2
    for i in range(frames * 2):
        samples[i] = Float32(info.frame_index) + Float32(i)
    return frames


def test_render_callback_fills_samples() raises:
    var cb = AudioRenderCallback(fill_ramp)
    var info = AudioRenderInfo(UInt64(10), UInt32(48000), UInt16(2), UInt64(0), 0, False)
    var samples = List[Float32](length=8, fill=Float32(0.0))
    var rendered = cb(info, samples)
    assert_equal(rendered, 4)
    assert_equal(samples[0], Float32(10.0))
    assert_equal(samples[7], Float32(17.0))


def test_render_callback_shared_handle() raises:
    var shared = RcDynFn1Mut1[AudioRenderInfo, List[Float32], Int](AudioRenderCallback(fill_ramp))
    var other = shared.copy()
    var info = AudioRenderInfo(UInt64(0), UInt32(48000), UInt16(2), UInt64(0), 0, False)
    var samples = List[Float32](length=4, fill=Float32(0.0))
    assert_equal(other(info, samples), 2)
    assert_equal(shared(info, samples), 2)
    assert_true(samples[3] == Float32(3.0))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
