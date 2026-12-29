# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-surface/src/frame/handle.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Deterministic, reference-counted `VideoFrame` handles over CPU (`ByteFrame`) and GPU
(`GpuFrame`) storage. Only the strided plane 0 row lookup is ported here; the handle type itself
is not.

Ported:
- `plane0_row_range` (the body of `StridedByteFrameView::plane0_row`): returns the byte range of
  active plane 0 row `y` in `frame.plane0`, or None. The Rust view struct borrows the frame; Mojo
  1.3 has no borrowed struct fields here, so the view is a function over the frame and its stride.

Not ported (reason in each item):
- `VideoFrame` (`Arc<Frame>`), `WeakVideoFrame` (`Weak<Frame>`), `ref_count`, `weak_count`,
  `is_unique`, `ptr_eq`, `downgrade`, `as_bytes`, `as_strided_bytes`, `stride_bytes`: refcounted
  shared ownership of `Frame` (native_surface/types.rs, not ported: gate 112.4 partial, 112.3 and
  112.9 open). Mojo 1.3 has no `Arc`/`Weak` equivalents without threads.
- `VideoFrame::from_bytes`, `from_gpu`, `builder_from_bytes`, `builder_from_gpu`: need the builder
  (`builder.rs`, see that file), `FrameError` and `DisplayGeometry` (frame/display.rs, gate 112.7),
  and `GpuFrame::into_frame` (native_surface/gpu_frame, gate 112.9).
- `from_arc_frame`, `to_arc_frame`, accessor methods (`id`, `pts`, `display`, `crop`, `memory`, ...):
  all read `Frame` fields. Blocked by `Frame` as above.
- `Debug` impls: not generated.
- `NativeSurface::push_video_frame`, `latest_video_frame`: NativeSurface mailbox (threads and locks).

Gate: plan 112.10 says "After: 112.9", which is still open. The port here is limited to pure
helpers that need only `Format` and `ByteFrame` from native_surface/types.mojo.
"""

from rune_media_surface.native_surface.types import ByteFrame, Format


def plane0_row_range(frame: ByteFrame, stride_bytes: Int, y: UInt32) -> Optional[Tuple[Int, Int]]:
    """Byte range `[start, end)` of the active pixel bytes of plane 0 row `y`, excluding trailing
    stride padding. None when `y >= frame.height`, when the arithmetic overflows, or when the
    range is outside `frame.plane0`.
    """
    if y >= frame.height:
        return None
    var row_bytes = frame.format.plane0_row_bytes(frame.width)
    var start = Int(y) * stride_bytes
    var end = start + row_bytes
    if end > len(frame.plane0):
        return None
    return (start, end)
