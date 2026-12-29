# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-surface/src/frame/handle/builder.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Validation helpers used when wrapping a CPU `ByteFrame` as a `VideoFrame`.

Ported:
- `validate_biplanar` (`validate_biplanar` in builder.rs): 4:2:0 biplanar (NV12, P010) frames need
  even width and height.
- `check_byte_plane_lengths` (the two plane-length checks of `VideoFrame::builder_from_bytes`):
  plane 0 and plane 1 must have exactly the packed sizes for the format.

Deviations:
- Rust returns `FrameError::OddBiplanarDimensions` and `FrameError::PlaneLengthMismatch`. `FrameError`
  is in frame/mod.rs (gate 112.7, not ported yet), so these functions raise `Error` with a message
  that names the same condition. Callers that match on the error variant need a follow-up once
  `FrameError` is ported.
- `builder_from_bytes` runs `validate_coded_size` (frame/display.rs, gate 112.7) before these
  checks. That call is not ported, so the order of error reporting is not reproduced yet.

Not ported (reason in each item):
- `VideoFrameBuilder` struct (wraps `Frame`): needs `Frame` (native_surface/types.rs, not ported).
- `display_geometry`, `crop`, `crop_insets`, `sample_aspect`, `orient`, `rotation`,
  `rotation_and_flip`, `display_transform`: need `DisplayGeometry`, `CropRect`, `SampleAspect`,
  `Rotation`, `Flip` (frame/display.rs, gate 112.7).
- `hdr_peak_nits`: calls `sanitize_peak_nits` (native_surface/hdr.rs, not ported).
- `on_release`: one-shot `FnOnce() + Send` callback run on any thread, guarded by unwinding. Not
  portable: no closures and no threads in Mojo 1.3.
- `build`: wraps `Frame` in `Arc`. Blocked as for `VideoFrame` (see frame/handle/mod.mojo).
- `resident_memory`, `stream_id`, `frame_index`, `pts`, `duration`: set `FrameMeta` fields
  (frame/handle/meta.rs, gate 112.3).
- `NativeSurface` impl and `Frame::from_source`: `NativeSurface` mailbox (threads, locks) and
  `FrameMeta::for_source` (meta.rs).
"""

from rune_media_surface.native_surface.types import ByteFrame, Format


def validate_biplanar(format: Format, width: UInt32, height: UInt32) raises:
    """Rejects odd dimensions for 4:2:0 biplanar formats (NV12, P010)."""
    if format.biplanar_bpc():
        if width % 2 != 0 or height % 2 != 0:
            raise Error("biplanar 4:2:0 frames need even width and height")


def check_byte_plane_lengths(frame: ByteFrame) raises:
    """Checks that plane 0 and plane 1 of `frame` have exactly the packed sizes for its format."""
    var expected = frame.format.plane_byte_sizes(Int(frame.width), Int(frame.height))
    if len(frame.plane0) != expected[0]:
        raise Error("plane 0 length does not match the frame dimensions")
    if len(frame.plane1) != expected[1]:
        raise Error("plane 1 length does not match the frame dimensions")
