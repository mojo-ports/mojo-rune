# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/lottie/dotlottie.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""dotLottie (`.lottie` ZIP) types, manifest records, format sniffing, and the image asset record,
from dotlottie.rs.

Ported here (78.7): `DotLottieLimits` with its defaults, `DotLottieVersion`, `DotLottieAnimationInfo`,
`DotLottieManifest` with `default_animation_id` and `animation`, `LottieImageAsset` with `is_resolved`,
and `is_dotlottie_bytes`.

Deferred (one reason each):
- `LottieImageAsset.relative_path`: needs `validate_relative_path` from zip.rs (78.9, not ported).
- `validate_animation_id`, `DotLottieArchive` (open, manifest, animation_json, image_bytes, load_*) and
  the `LottieAnimation` constructors `from_bytes*`/`from_dotlottie*`/`from_json_with_resolver`: need zip.rs
  (78.9), manifest.rs (78.9), `parse_lottie_slice_with_resolver` (78.8, a `dyn FnMut` resolver that Mojo 1.3
  cannot express yet), and `LottieAnimation` (anim.rs, which needs `VectorScene`, 78.4).

Deviations: Rust `Option<&str>` fields are `Optional[String]`; `Arc<[u8]>` is `Optional[List[UInt8]]`
(`None` means unresolved); Rust enum `DotLottieVersion` is a struct of `Int` codes (`V1`, `V2`).
"""

from rune_vector.lottie.limits import LottieLimits


@fieldwise_init
struct DotLottieLimits(Copyable, ImplicitlyCopyable, Movable):
    """Strict resource limits enforced when unpacking `.lottie` archives and resolving image assets."""

    var lottie: LottieLimits
    var max_archive_bytes: Int
    var max_entries: Int
    var max_entry_bytes: Int
    var max_total_decompressed_bytes: Int
    var max_compression_ratio: Int
    var max_manifest_bytes: Int
    var max_image_assets: Int
    var max_image_bytes: Int

    @staticmethod
    def default() -> DotLottieLimits:
        return DotLottieLimits(
            LottieLimits.default(),
            16 * 1024 * 1024,
            256,
            8 * 1024 * 1024,
            32 * 1024 * 1024,
            100,
            256 * 1024,
            128,
            8 * 1024 * 1024,
        )


comptime DOTLOTTIE_V1: Int = 1
comptime DOTLOTTIE_V2: Int = 2


@fieldwise_init
struct DotLottieVersion(Copyable, ImplicitlyCopyable, Equatable):
    """dotLottie archive specification version (`V1` or `V2`), as an `Int` code."""

    var code: Int


@fieldwise_init
struct DotLottieAnimationInfo(Copyable, Movable):
    """Per-animation metadata entry from a dotLottie `manifest.json`."""

    var id: String
    var name: Optional[String]
    var speed: Optional[Float64]
    var loop_animation: Optional[Bool]
    var direction: Optional[Int]
    var initial_theme: Optional[String]
    var themes: List[String]


@fieldwise_init
struct DotLottieManifest(Copyable, Movable):
    """Parsed `manifest.json` from a `.lottie` (dotLottie v1 or v2) archive."""

    var version: DotLottieVersion
    var generator: Optional[String]
    var author: Optional[String]
    var initial_animation: Optional[String]
    var initial_state_machine: Optional[String]
    var animations: List[DotLottieAnimationInfo]
    var themes: List[String]
    var state_machines: List[String]

    def default_animation_id(self) -> Optional[String]:
        """`initial.animation` when it names an entry in `animations`, else the first entry's id."""
        if self.initial_animation:
            var init = self.initial_animation.value()
            for i in range(len(self.animations)):
                if self.animations[i].id == init:
                    return init
        if len(self.animations) > 0:
            return self.animations[0].id
        return None

    def animation_index(self, id: String) -> Optional[Int]:
        """Index of the manifest animation entry with exact `id`."""
        for i in range(len(self.animations)):
            if self.animations[i].id == id:
                return i
        return None


@fieldwise_init
struct LottieImageAsset(Copyable, Movable):
    """Raster image asset declared in a composition's `assets[]`, with its resolved bytes when
    embedded (`data:` base64 or `.lottie` archive) or supplied by an external resolver."""

    var id: String
    var width: UInt32
    var height: UInt32
    var dir: String
    var path: String
    var embedded: Bool
    var mime: Optional[String]
    var bytes: Optional[List[UInt8]]

    def is_resolved(self) -> Bool:
        """Whether raw encoded image bytes have been resolved for this asset."""
        return Bool(self.bytes)


def is_dotlottie_bytes(bytes: List[UInt8]) -> Bool:
    """True when `bytes` starts with a ZIP signature (`PK\\x03\\x04` or `PK\\x05\\x06`)."""
    if len(bytes) < 4 or bytes[0] != 0x50 or bytes[1] != 0x4B:
        return False
    return (bytes[2] == 0x03 and bytes[3] == 0x04) or (bytes[2] == 0x05 and bytes[3] == 0x06)
