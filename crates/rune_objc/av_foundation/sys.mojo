# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/av_foundation/sys.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `av_foundation/sys.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.runtime.mod import (global_ptr)


def AVMediaTypeVideo() -> Int:
    return global_ptr("AVMediaTypeVideo")


def AVMediaTypeAudio() -> Int:
    return global_ptr("AVMediaTypeAudio")


def AVMediaTypeText() -> Int:
    return global_ptr("AVMediaTypeText")


def AVMediaTypeClosedCaption() -> Int:
    return global_ptr("AVMediaTypeClosedCaption")


def AVMediaTypeSubtitle() -> Int:
    return global_ptr("AVMediaTypeSubtitle")


def AVMediaTypeTimecode() -> Int:
    return global_ptr("AVMediaTypeTimecode")


def AVMediaTypeMetadata() -> Int:
    return global_ptr("AVMediaTypeMetadata")


def AVMediaTypeMuxed() -> Int:
    return global_ptr("AVMediaTypeMuxed")


def AVURLAssetPreferPreciseDurationAndTimingKey() -> Int:
    return global_ptr("AVURLAssetPreferPreciseDurationAndTimingKey")


def AVURLAssetReferenceRestrictionsKey() -> Int:
    return global_ptr("AVURLAssetReferenceRestrictionsKey")


def AVURLAssetShouldSupportAliasDataReferencesKey() -> Int:
    return global_ptr("AVURLAssetShouldSupportAliasDataReferencesKey")


def AVPlayerItemDidPlayToEndTimeNotification() -> Int:
    return global_ptr("AVPlayerItemDidPlayToEndTimeNotification")


def AVPlayerItemFailedToPlayToEndTimeNotification() -> Int:
    return global_ptr("AVPlayerItemFailedToPlayToEndTimeNotification")


def AVPlayerItemPlaybackStalledNotification() -> Int:
    return global_ptr("AVPlayerItemPlaybackStalledNotification")


def AVPlayerItemFailedToPlayToEndTimeErrorKey() -> Int:
    return global_ptr("AVPlayerItemFailedToPlayToEndTimeErrorKey")


def AVLayerVideoGravityResizeAspect() -> Int:
    return global_ptr("AVLayerVideoGravityResizeAspect")


def AVLayerVideoGravityResizeAspectFill() -> Int:
    return global_ptr("AVLayerVideoGravityResizeAspectFill")


def AVLayerVideoGravityResize() -> Int:
    return global_ptr("AVLayerVideoGravityResize")


def AVFormatIDKey() -> Int:
    return global_ptr("AVFormatIDKey")


def AVSampleRateKey() -> Int:
    return global_ptr("AVSampleRateKey")


def AVNumberOfChannelsKey() -> Int:
    return global_ptr("AVNumberOfChannelsKey")


def AVEncoderAudioQualityKey() -> Int:
    return global_ptr("AVEncoderAudioQualityKey")


def AVLinearPCMBitDepthKey() -> Int:
    return global_ptr("AVLinearPCMBitDepthKey")


def AVLinearPCMIsFloatKey() -> Int:
    return global_ptr("AVLinearPCMIsFloatKey")


def AVLinearPCMIsBigEndianKey() -> Int:
    return global_ptr("AVLinearPCMIsBigEndianKey")


def AVLinearPCMIsNonInterleaved() -> Int:
    return global_ptr("AVLinearPCMIsNonInterleaved")


