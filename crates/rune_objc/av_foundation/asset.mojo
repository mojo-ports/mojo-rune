# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/av_foundation/asset.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `av_foundation/asset.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.av_foundation.loader import (AVAssetResourceLoader)
from rune_objc.av_foundation.types import (AVAssetReferenceRestrictions)
from rune_objc.cf.string import (NSString)
from rune_objc.core_graphics.wrappers import (CGImage)
from rune_objc.core_media.types import (CMPersistentTrackID, CMTime, CMTimeRange)
from rune_objc.foundation.collections import (NSArray)
from rune_objc.foundation.sys import (CfFoundationResult, finish_cf_create_err)
from rune_objc.foundation.url import (NSURL)
from rune_objc.macros import (alloc, borrowed, ns_str, owned)
from rune_objc.retained import (Retained)
from rune_objc.runtime.dispatch import (send, send_v)
from rune_objc.runtime.mod import (CGAffineTransform, CGSize, ObjcObject, addr_of)


@fieldwise_init
struct AVAsset(ObjcObject):
    """Upstream `AVAsset` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def duration(self) -> CMTime:
        return send[CMTime](self.ptr, "duration")

    def tracks_with_media_type(self, media_type: NSString) -> Retained[NSArray]:
        return borrowed[NSArray](send[Int](self.ptr, "tracksWithMediaType:", media_type.as_objc_ptr()), "AVAsset.tracksWithMediaType: returned NULL")

    def is_playable(self) -> Bool:
        return send[Bool](self.ptr, "isPlayable")

    def reference_restrictions(self) -> AVAssetReferenceRestrictions:
        return send[AVAssetReferenceRestrictions](self.ptr, "referenceRestrictions")

    def cancel_loading(self):
        send_v(self.ptr, "cancelLoading")


@fieldwise_init
struct AVURLAsset(ObjcObject):
    """Upstream `AVURLAsset` (derefs to `AVAsset`: use `x.view[AVAsset]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def with_url_options(url: NSURL, options: Int) -> Retained[AVURLAsset]:
        return owned[Self](send[Int](alloc("AVURLAsset"), "initWithURL:options:", url.as_ptr(), options), "AVURLAsset.initWithURL:options: failed")

    def url(self) -> Retained[NSURL]:
        return borrowed[NSURL](send[Int](self.ptr, "URL"), "AVURLAsset.URL returned NULL")

    def resource_loader(self) -> Retained[AVAssetResourceLoader]:
        return borrowed[AVAssetResourceLoader](send[Int](self.ptr, "resourceLoader"), "AVURLAsset.resourceLoader returned NULL")

    def duration(self) -> CMTime:
        """Forwarded to `AVAsset` (upstream `Deref`)."""
        return self.view[AVAsset]().duration()

    def tracks_with_media_type(self, media_type: NSString) -> Retained[NSArray]:
        """Forwarded to `AVAsset` (upstream `Deref`)."""
        return self.view[AVAsset]().tracks_with_media_type(media_type)

    def is_playable(self) -> Bool:
        """Forwarded to `AVAsset` (upstream `Deref`)."""
        return self.view[AVAsset]().is_playable()

    def reference_restrictions(self) -> AVAssetReferenceRestrictions:
        """Forwarded to `AVAsset` (upstream `Deref`)."""
        return self.view[AVAsset]().reference_restrictions()

    def cancel_loading(self):
        """Forwarded to `AVAsset` (upstream `Deref`)."""
        self.view[AVAsset]().cancel_loading()


@fieldwise_init
struct AVAssetTrack(ObjcObject):
    """Upstream `AVAssetTrack` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def track_id(self) -> CMPersistentTrackID:
        return send[CMPersistentTrackID](self.ptr, "trackID")

    def media_type(self) -> NSString:
        return ns_str(send[Int](self.ptr, "mediaType"), "AVAssetTrack.mediaType returned NULL")

    def format_descriptions(self) -> Retained[NSArray]:
        return borrowed[NSArray](send[Int](self.ptr, "formatDescriptions"), "AVAssetTrack.formatDescriptions returned NULL")

    def is_playable(self) -> Bool:
        return send[Bool](self.ptr, "isPlayable")

    def time_range(self) -> CMTimeRange:
        return send[CMTimeRange](self.ptr, "timeRange")

    def natural_size(self) -> CGSize:
        return send[CGSize](self.ptr, "naturalSize")

    def preferred_transform(self) -> CGAffineTransform:
        return send[CGAffineTransform](self.ptr, "preferredTransform")

    def nominal_frame_rate(self) -> Float32:
        return send[Float32](self.ptr, "nominalFrameRate")

    def min_frame_duration(self) -> CMTime:
        return send[CMTime](self.ptr, "minFrameDuration")


@fieldwise_init
struct AVAssetImageGenerator(ObjcObject):
    """Upstream `AVAssetImageGenerator` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def with_asset(asset: AVAsset) -> Retained[AVAssetImageGenerator]:
        return owned[Self](send[Int](alloc("AVAssetImageGenerator"), "initWithAsset:", asset.as_ptr()), "AVAssetImageGenerator.initWithAsset: failed")

    def applies_preferred_track_transform(self) -> Bool:
        return send[Bool](self.ptr, "appliesPreferredTrackTransform")

    def set_applies_preferred_track_transform(self, applies: Bool):
        send_v(self.ptr, "setAppliesPreferredTrackTransform:", applies)

    def maximum_size(self) -> CGSize:
        return send[CGSize](self.ptr, "maximumSize")

    def set_maximum_size(self, size: CGSize):
        send_v(self.ptr, "setMaximumSize:", size)

    def requested_time_tolerance_before(self) -> CMTime:
        return send[CMTime](self.ptr, "requestedTimeToleranceBefore")

    def set_requested_time_tolerance_before(self, tolerance: CMTime):
        send_v(self.ptr, "setRequestedTimeToleranceBefore:", tolerance)

    def requested_time_tolerance_after(self) -> CMTime:
        return send[CMTime](self.ptr, "requestedTimeToleranceAfter")

    def set_requested_time_tolerance_after(self, tolerance: CMTime):
        send_v(self.ptr, "setRequestedTimeToleranceAfter:", tolerance)

    def copy_cg_image_at_time(self, requested_time: CMTime, actual_time: Int = 0) -> CfFoundationResult[CGImage]:
        """`actual_time` is a `CMTime*` or 0 (upstream `Option<&mut CMTime>`)."""
        var err = 0
        var raw = send[Int](self.ptr, "copyCGImageAtTime:actualTime:error:", requested_time, actual_time, addr_of(err))
        return finish_cf_create_err[CGImage](raw, err)

    def cancel_all_cg_image_generation(self):
        send_v(self.ptr, "cancelAllCGImageGeneration")

