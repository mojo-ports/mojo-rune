# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-render-core/src/upload/worker/counters.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden-output driver for upload/worker/counters.

Usage: `pixi run mojo run --Werror --fp-mode contract=off -I crates crates/rune_render_core/golden/upload_worker_counters/golden.mojo`
Prints one `name=value` line per observed value. Integers only, so the output compares byte for byte.
"""

from rune_gpu.gpu_flags import Features
from rune_render_core.upload.worker.counters import (
    ImageId,
    ImageUploadThreadCounters,
    UploadCounterState,
)


def _id(seed: UInt8) -> ImageId:
    var v = ImageId(0)
    for i in range(32):
        v[i] = seed + UInt8(i)
    return v


def _print_counters(label: String, c: ImageUploadThreadCounters):
    print(label + ".textures_created=" + String(c.textures_created))
    print(label + ".texture_writes=" + String(c.texture_writes))
    print(label + ".textures_adopted=" + String(c.textures_adopted))
    print(label + ".gpu_copies=" + String(c.gpu_copies))
    print(label + ".upload_pages_visited=" + String(c.upload_pages_visited))
    print(label + ".upload_encoders_submitted=" + String(c.upload_encoders_submitted))
    print(label + ".ring_rotations=" + String(c.ring_rotations))
    print(label + ".ring_catchup_bytes=" + String(c.ring_catchup_bytes))


def main():
    var st = UploadCounterState()

    _print_counters("initial", st.take_image_upload_thread_counters())

    st.note_texture_created()
    st.note_texture_created()
    st.note_texture_write()
    st.note_texture_adopted()
    st.note_gpu_copy()
    st.note_gpu_copy()
    st.note_gpu_copy()
    st.note_upload_page_visited()
    st.note_ring_rotation()
    st.note_ring_catchup_bytes(4096)
    st.note_ring_catchup_bytes(512)
    st.note_upload_encoder_submitted()
    st.note_upload_encoder_submitted()
    _print_counters("first", st.take_image_upload_thread_counters())
    _print_counters("after_take", st.take_image_upload_thread_counters())
    print("encoders_total=" + String(st.upload_encoders_submitted()))

    st.note_upload_encoder_submitted()
    _print_counters("second", st.take_image_upload_thread_counters())
    print("encoders_total=" + String(st.upload_encoders_submitted()))

    var a = _id(1)
    var b = _id(100)
    st.install_half_write_hook(1, a)
    st.install_half_write_hook(1, a)
    st.install_half_write_hook(2, b)
    print("hook_1_a=" + String(st.lookup_half_write_hook(1, a)))
    print("hook_1_b=" + String(st.lookup_half_write_hook(1, b)))
    print("hook_2_b=" + String(st.lookup_half_write_hook(2, b)))
    st.clear_half_write_hook(2, b)
    print("hook_2_b_cleared=" + String(st.lookup_half_write_hook(2, b)))
    print("hook_1_a_kept=" + String(st.lookup_half_write_hook(1, a)))

    st.set_disabled_compression_features(3, Features.TEXTURE_COMPRESSION_BC | Features.TEXTURE_COMPRESSION_ASTC)
    print("disabled_3=" + String(st.worker_disabled_compression_features(3).bits()))
    st.set_disabled_compression_features(4, Features.TIMESTAMP_QUERY)
    print("disabled_4=" + String(st.worker_disabled_compression_features(4).bits()))
    st.set_disabled_compression_features(3, Features.empty())
    print("disabled_3_cleared=" + String(st.worker_disabled_compression_features(3).bits()))
    print("disabled_4_kept=" + String(st.worker_disabled_compression_features(4).bits()))
    print("disabled_5_default=" + String(st.worker_disabled_compression_features(5).bits()))
