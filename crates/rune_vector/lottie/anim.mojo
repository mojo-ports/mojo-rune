# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/lottie/limits.rs (`LottieAnimation`)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Retained `LottieAnimation` container and its frame, marker, asset and sampling accessors.

Ported here (78.7): `LottieAnimation` (fields, `from_parts`, `size`, `frame_count`, `duration_secs`,
`frame_to_secs`, `secs_to_frame`, `marker`, `image_asset`, `drawable_image_asset_ids`, `sample_shape`,
`sample_frame`, `sample_shape_in`). The upstream `Arc<VectorScene>` is a plain `VectorScene` copy here.

Deferred (one reason each):
- `from_json_str`, `from_json_str_with_limits`, `from_json_slice`, `from_json_slice_with_limits`:
  need `parse_lottie_slice` through the layer stage (`lottie/lower/layers.mojo`, 78.11, which needs
  78.10b). `lower/mod.mojo` stops before the layer stage.
- `from_bytes*`, `from_dotlottie*`, `from_json_with_resolver`: need `DotLottieArchive` and the
  resolver-taking `parse_lottie_slice_with_resolver` (78.9 archive open, 78.8 resolver redesign, 78.11).
- `drawable_image_asset_ids`: upstream returns `&[]` (image layers are skipped); not ported.
"""

from std.math import isfinite

from rune_shape.shape import Shape
from rune_vector.lottie.dotlottie.mod import LottieImageAsset
from rune_vector.lottie.limits import LottieMarker, LottieWarning
from rune_vector.scene import VectorFit, VectorScene

comptime V2 = SIMD[DType.float32, 2]


@fieldwise_init
struct LottieAnimation(Copyable, Movable):
    """A parsed, validated, retained Lottie animation lowered onto a `VectorScene`."""

    var name: Optional[String]
    var frame_rate: Float64
    var in_frame: Float64
    var out_frame: Float64
    var scene: VectorScene
    var markers: List[LottieMarker]
    var warnings: List[LottieWarning]
    var image_assets: List[LottieImageAsset]
    var estimated_bytes: Int

    @staticmethod
    def from_parts(
        var name: Optional[String],
        frame_rate: Float64,
        in_frame: Float64,
        out_frame: Float64,
        var scene: VectorScene,
        var markers: List[LottieMarker],
        var warnings: List[LottieWarning],
        var image_assets: List[LottieImageAsset],
        estimated_bytes: Int,
    ) -> LottieAnimation:
        """Builds the container from already-lowered parts (the upstream `parse_lottie_slice` tail)."""
        return LottieAnimation(
            name^,
            frame_rate,
            in_frame,
            out_frame,
            scene^,
            markers^,
            warnings^,
            image_assets^,
            estimated_bytes,
        )

    def size(self) -> V2:
        """Logical `[width, height]` canvas size of the composition."""
        return self.scene.view_box

    def frame_count(self) -> Float64:
        """Total frame span (`out_frame - in_frame`, `>= 0.0`)."""
        var span = self.out_frame - self.in_frame
        return span if span > 0.0 else Float64(0.0)

    def duration_secs(self) -> Float64:
        """Total duration in seconds (`frame_count() / frame_rate`)."""
        return self.frame_count() / self.frame_rate

    def frame_to_secs(self, frame: Float64) -> Float64:
        """Converts an authored composition frame into clamped scene seconds (`0.0..=duration_secs()`)."""
        if not isfinite(frame):
            return 0.0
        var clamped = min(max(frame, self.in_frame), self.out_frame)
        var secs = (clamped - self.in_frame) / self.frame_rate
        return secs if secs > 0.0 else Float64(0.0)

    def secs_to_frame(self, secs: Float64) -> Float64:
        """Converts scene seconds (`0.0..=duration_secs()`) into authored composition frame units."""
        if not isfinite(secs):
            return self.in_frame
        return self.in_frame + min(max(secs, 0.0), self.duration_secs()) * self.frame_rate

    def marker(self, name: String) -> Optional[LottieMarker]:
        """Looks up a named marker by exact name."""
        for i in range(len(self.markers)):
            if self.markers[i].name == name:
                return self.markers[i].copy()
        return None

    def image_asset(self, id: String) -> Optional[LottieImageAsset]:
        """Looks up a declared raster image asset by exact Bodymovin asset `id`."""
        for i in range(len(self.image_assets)):
            if self.image_assets[i].id == id:
                return self.image_assets[i].copy()
        return None

    def sample_shape(self, time_secs: Float64) -> Shape:
        """Samples the animation at `time_secs` into a freshly allocated `Shape`."""
        return self.scene.sample_shape(time_secs)

    def sample_frame(self, frame: Float64) -> Shape:
        """Samples the animation at authored composition `frame` into a freshly allocated `Shape`."""
        var secs = self.frame_to_secs(frame)
        var hold_end = frame >= self.out_frame and self.duration_secs() > 0.0
        return self.scene.sample_into_at(
            secs, hold_end, Shape.with_capacity(len(self.scene.nodes))
        )

    def sample_shape_in(self, viewport: V2, time_secs: Float64, fit: VectorFit) -> Shape:
        """Samples the animation at `time_secs` fitted into `viewport` according to `fit`."""
        return self.scene.sample_shape_in(viewport, time_secs, fit)
