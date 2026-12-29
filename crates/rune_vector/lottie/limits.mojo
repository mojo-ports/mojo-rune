# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/lottie/limits.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Bounded parse limits, error and warning diagnostics, and markers for Bodymovin / Lottie.

Ported here (78.7): `LottieLimits` with its defaults, `LottieError` (kind codes plus message),
`LottieWarningKind` codes, `LottieWarning`, `LottieMarker` with `end_frame`.

Deferred inside 78.7 (not ported): `LottieAnimation` (the retained animation container and its
sampling methods) moved to `lottie/anim.mojo`. It needs `VectorScene` and `VectorFit` from scene.rs
(78.4), and `LottieImageAsset` from dotlottie.rs, so `limits.mojo` no longer imports dotlottie and
the limits/dotlottie file cycle is broken.

Deviations: Rust `LottieError` is an enum with payloads. Here it is a struct of a `kind` code
(`ERR_*` comptime) and a `message` that already holds the formatted Display text; constructors
build the message, so `Display` is the `message` field itself. Rust `Option<&str>` name is `String`.
"""

comptime DEFAULT_MAX_BYTES: Int = 4 * 1024 * 1024
comptime DEFAULT_MAX_JSON_DEPTH: Int = 64
comptime DEFAULT_MAX_JSON_VALUES: Int = 250_000
comptime DEFAULT_MAX_DIMENSION: Float32 = 16_384.0
comptime DEFAULT_MAX_LAYERS: Int = 2_048
comptime DEFAULT_MAX_SHAPES: Int = 4_096
comptime DEFAULT_MAX_KEYFRAMES: Int = 4_096
comptime DEFAULT_MAX_TOTAL_KEYFRAMES: Int = 65_536
comptime DEFAULT_MAX_VERTICES: Int = 8_192
comptime DEFAULT_MAX_TOTAL_VERTICES: Int = 131_072
comptime DEFAULT_MAX_PRECOMP_DEPTH: Int = 16
comptime DEFAULT_MAX_REPEATER_COPIES: Int = 64
comptime DEFAULT_MAX_MARKERS: Int = 512


@fieldwise_init
struct LottieLimits(Copyable, ImplicitlyCopyable, Movable):
    """Strict resource limits enforced while parsing and lowering a Lottie document."""

    var max_bytes: Int
    var max_json_depth: Int
    var max_json_values: Int
    var max_dimension: Float32
    var max_layers: Int
    var max_shapes: Int
    var max_keyframes: Int
    var max_total_keyframes: Int
    var max_vertices: Int
    var max_total_vertices: Int
    var max_precomp_depth: Int
    var max_repeater_copies: Int
    var max_markers: Int

    @staticmethod
    def default() -> LottieLimits:
        return LottieLimits(
            DEFAULT_MAX_BYTES,
            DEFAULT_MAX_JSON_DEPTH,
            DEFAULT_MAX_JSON_VALUES,
            DEFAULT_MAX_DIMENSION,
            DEFAULT_MAX_LAYERS,
            DEFAULT_MAX_SHAPES,
            DEFAULT_MAX_KEYFRAMES,
            DEFAULT_MAX_TOTAL_KEYFRAMES,
            DEFAULT_MAX_VERTICES,
            DEFAULT_MAX_TOTAL_VERTICES,
            DEFAULT_MAX_PRECOMP_DEPTH,
            DEFAULT_MAX_REPEATER_COPIES,
            DEFAULT_MAX_MARKERS,
        )


# LottieError kind codes, in the order of the Rust enum variants.
comptime ERR_INPUT_TOO_LARGE: Int = 0
comptime ERR_JSON_DEPTH_EXCEEDED: Int = 1
comptime ERR_JSON_NODE_LIMIT_EXCEEDED: Int = 2
comptime ERR_INVALID_JSON: Int = 3
comptime ERR_INVALID_DOCUMENT: Int = 4
comptime ERR_DIMENSION_OUT_OF_BOUNDS: Int = 5
comptime ERR_INVALID_FRAME_RATE: Int = 6
comptime ERR_INVALID_FRAME_RANGE: Int = 7
comptime ERR_LAYER_LIMIT_EXCEEDED: Int = 8
comptime ERR_SHAPE_LIMIT_EXCEEDED: Int = 9
comptime ERR_KEYFRAME_LIMIT_EXCEEDED: Int = 10
comptime ERR_VERTEX_LIMIT_EXCEEDED: Int = 11
comptime ERR_PRECOMP_DEPTH_EXCEEDED: Int = 12
comptime ERR_INVALID_ARCHIVE: Int = 13
comptime ERR_ARCHIVE_PATH_TRAVERSAL: Int = 14
comptime ERR_ARCHIVE_ENTRY_LIMIT_EXCEEDED: Int = 15
comptime ERR_ARCHIVE_SIZE_LIMIT_EXCEEDED: Int = 16
comptime ERR_ARCHIVE_COMPRESSION_RATIO_EXCEEDED: Int = 17
comptime ERR_INVALID_MANIFEST: Int = 18
comptime ERR_ANIMATION_NOT_FOUND: Int = 19
comptime ERR_IMAGE_ASSET_LIMIT_EXCEEDED: Int = 20
comptime ERR_IO: Int = 21
comptime ERR_URL_REJECTED: Int = 22
comptime ERR_CANCELLED: Int = 23


@fieldwise_init
struct LottieError(Copyable, ImplicitlyCopyable, Movable):
    """Failure while parsing or lowering a Bodymovin / Lottie JSON document."""

    var kind: Int
    var message: String

    @staticmethod
    def input_too_large(bytes: Int, max: Int) -> LottieError:
        return LottieError(
            ERR_INPUT_TOO_LARGE,
            "lottie input too large (" + String(bytes) + " bytes > max " + String(max) + ")",
        )

    @staticmethod
    def json_depth_exceeded(max: Int) -> LottieError:
        return LottieError(
            ERR_JSON_DEPTH_EXCEEDED,
            "lottie JSON nesting depth exceeded limit (" + String(max) + ")",
        )

    @staticmethod
    def json_node_limit_exceeded(max: Int) -> LottieError:
        return LottieError(
            ERR_JSON_NODE_LIMIT_EXCEEDED,
            "lottie JSON value count exceeded limit (" + String(max) + ")",
        )

    @staticmethod
    def invalid_json(msg: String) -> LottieError:
        return LottieError(ERR_INVALID_JSON, "invalid lottie JSON: " + msg)

    @staticmethod
    def invalid_document(msg: String) -> LottieError:
        return LottieError(ERR_INVALID_DOCUMENT, "invalid lottie document: " + msg)

    @staticmethod
    def layer_limit_exceeded(max: Int) -> LottieError:
        return LottieError(
            ERR_LAYER_LIMIT_EXCEEDED,
            "lottie layer count exceeded limit (" + String(max) + ")",
        )

    @staticmethod
    def shape_limit_exceeded(max: Int) -> LottieError:
        return LottieError(
            ERR_SHAPE_LIMIT_EXCEEDED,
            "lottie shape count exceeded limit (" + String(max) + ")",
        )

    @staticmethod
    def keyframe_limit_exceeded(max: Int) -> LottieError:
        return LottieError(
            ERR_KEYFRAME_LIMIT_EXCEEDED,
            "lottie keyframe count exceeded limit (" + String(max) + ")",
        )

    @staticmethod
    def vertex_limit_exceeded(max: Int) -> LottieError:
        return LottieError(
            ERR_VERTEX_LIMIT_EXCEEDED,
            "lottie path vertex count exceeded limit (" + String(max) + ")",
        )

    @staticmethod
    def precomp_depth_exceeded(max: Int) -> LottieError:
        return LottieError(
            ERR_PRECOMP_DEPTH_EXCEEDED,
            "lottie precomp nesting exceeded limit (" + String(max) + ") or cycled",
        )

    @staticmethod
    def invalid_manifest(msg: String) -> LottieError:
        return LottieError(ERR_INVALID_MANIFEST, "invalid .lottie manifest: " + msg)

    @staticmethod
    def animation_not_found(id: String) -> LottieError:
        return LottieError(
            ERR_ANIMATION_NOT_FOUND,
            "animation `" + id + "` not found in .lottie archive",
        )

    @staticmethod
    def cancelled() -> LottieError:
        return LottieError(ERR_CANCELLED, "lottie load cancelled")


# LottieWarningKind codes, in the order of the Rust enum variants.
comptime WARN_TEXT_LAYER_SKIPPED: Int = 0
comptime WARN_IMAGE_LAYER_SKIPPED: Int = 1
comptime WARN_UNSUPPORTED_LAYER_TYPE: Int = 2
comptime WARN_UNSUPPORTED_BLEND_MODE: Int = 3
comptime WARN_UNSUPPORTED_MASK_MODE: Int = 4
comptime WARN_UNSUPPORTED_MATTE_MODE: Int = 5
comptime WARN_UNSUPPORTED_EFFECT: Int = 6
comptime WARN_EXPRESSION_IGNORED: Int = 7
comptime WARN_THREE_D_LAYER_FLATTENED: Int = 8
comptime WARN_MERGE_PATHS_DEGRADED: Int = 9
comptime WARN_PARENT_CYCLE_BROKEN: Int = 10
comptime WARN_MISSING_PRECOMP_ASSET: Int = 11


@fieldwise_init
struct LottieWarning(Copyable, ImplicitlyCopyable, Movable):
    """Deduplicated diagnostic recorded once per unsupported feature kind during lowering."""

    var kind: Int
    var count: Int
    var detail: String


@fieldwise_init
struct LottieMarker(Copyable, ImplicitlyCopyable, Movable):
    """Named timeline marker authored in a Lottie composition (`markers`)."""

    var name: String
    var frame: Float64
    var duration_frames: Float64

    def end_frame(self) -> Float64:
        """End frame (`frame + duration_frames`), with a negative duration treated as zero."""
        return self.frame + max(self.duration_frames, 0.0)
