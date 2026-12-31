# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Crate root re-exports for retained vector scenes and Lottie playback."""

from rune_vector.item.mod import VectorGeometry, VectorShape
from rune_vector.lottie.mod import (
    DotLottieAnimationInfo,
    DotLottieLimits,
    DotLottieManifest,
    DotLottieVersion,
    LottieAnimation,
    LottieControl,
    LottieError,
    LottieImageAsset,
    LottieLimits,
    LottieMarker,
    LottiePlayer,
    LottieStep,
    LottieWarning,
    LottieWarningKind,
    is_dotlottie_bytes,
)
from rune_vector.morph.mod import (
    MorphPath,
    circle_path,
    ellipse_path,
    morph_paths,
    regular_polygon_path,
    rounded_rect_path,
    star_path,
    transform_path,
    trim_path,
)
from rune_vector.player import VectorPlayer, VectorStep
from rune_vector.scene import (
    MAX_GROUP_DEPTH,
    VectorClip,
    VectorFit,
    VectorGroup,
    VectorMatte,
    VectorNode,
    VectorScene,
)
from rune_vector.sink.mod import ResolvedPaint, VectorMatteMode, VectorSink
from rune_vector.sink.shape_sink import ShapeSink
from rune_vector.style import VectorFill, VectorPaint, VectorStroke
from rune_vector.track import Track, TrackActivity, TrackEasing, TrackKey
from rune_vector.transform import Affine2, Transform2D, transform2d_from_motion
