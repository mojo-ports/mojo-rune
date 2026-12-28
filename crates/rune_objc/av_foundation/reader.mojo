# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/av_foundation/reader.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `av_foundation/reader.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.av_foundation.asset import (AVAsset, AVAssetTrack)
from rune_objc.av_foundation.types import (AVAssetReaderStatus)
from rune_objc.cf.mod import (CfRef)
from rune_objc.cf.string import (NSString)
from rune_objc.core_media.buffer import (CMSampleBuffer)
from rune_objc.core_media.types import (CMTimeRange)
from rune_objc.foundation.collections import (NSArray, NSDictionary)
from rune_objc.foundation.errors import (NSError)
from rune_objc.foundation.sys import (FoundationResult, finish_retained_err)
from rune_objc.macros import (alloc, borrowed, maybe_borrowed, ns_str, owned)
from rune_objc.retained import (Retained)
from rune_objc.runtime.dispatch import (send, send_v)
from rune_objc.runtime.mod import (ObjcObject, addr_of)


@fieldwise_init
struct AVAssetReader(ObjcObject):
    """Upstream `AVAssetReader` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def with_asset(asset: AVAsset) -> FoundationResult[AVAssetReader]:
        var err = 0
        var raw = send[Int](alloc("AVAssetReader"), "initWithAsset:error:", asset.ptr, addr_of(err))
        return finish_retained_err[AVAssetReader](raw, err)

    def asset(self) -> Retained[AVAsset]:
        return borrowed[AVAsset](send[Int](self.ptr, "asset"), "AVAssetReader.asset returned NULL")

    def status(self) -> AVAssetReaderStatus:
        return send[AVAssetReaderStatus](self.ptr, "status")

    def error(self) -> Optional[Retained[NSError]]:
        return maybe_borrowed[NSError](send[Int](self.ptr, "error"))

    def time_range(self) -> CMTimeRange:
        return send[CMTimeRange](self.ptr, "timeRange")

    def set_time_range(self, time_range: CMTimeRange):
        send_v(self.ptr, "setTimeRange:", time_range)

    def outputs(self) -> Retained[NSArray]:
        return borrowed[NSArray](send[Int](self.ptr, "outputs"), "AVAssetReader.outputs returned NULL")

    def can_add_output(self, output: AVAssetReaderOutput) -> Bool:
        return send[Bool](self.ptr, "canAddOutput:", output.as_ptr())

    def add_output(self, output: AVAssetReaderOutput):
        send_v(self.ptr, "addOutput:", output.as_ptr())

    def start_reading(self) -> Bool:
        return send[Bool](self.ptr, "startReading")

    def cancel_reading(self):
        send_v(self.ptr, "cancelReading")


@fieldwise_init
struct AVAssetReaderOutput(ObjcObject):
    """Upstream `AVAssetReaderOutput` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def media_type(self) -> NSString:
        return ns_str(send[Int](self.ptr, "mediaType"), "AVAssetReaderOutput.mediaType returned NULL")

    def always_copies_sample_data(self) -> Bool:
        return send[Bool](self.ptr, "alwaysCopiesSampleData")

    def set_always_copies_sample_data(self, always_copies: Bool):
        send_v(self.ptr, "setAlwaysCopiesSampleData:", always_copies)

    def copy_next_sample_buffer(self) -> Optional[CfRef[CMSampleBuffer]]:
        return CfRef[CMSampleBuffer].from_create_rule(send[Int](self.ptr, "copyNextSampleBuffer"))


@fieldwise_init
struct AVAssetReaderTrackOutput(ObjcObject):
    """Upstream `AVAssetReaderTrackOutput` (derefs to `AVAssetReaderOutput`: use `x.view[AVAssetReaderOutput]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def with_track_output_settings(track: AVAssetTrack, output_settings: Int) -> Retained[AVAssetReaderTrackOutput]:
        return owned[Self](send[Int](alloc("AVAssetReaderTrackOutput"), "initWithTrack:outputSettings:", track.as_ptr(), output_settings), "AVAssetReaderTrackOutput.initWithTrack:outputSettings: failed")

    def track(self) -> Retained[AVAssetTrack]:
        return borrowed[AVAssetTrack](send[Int](self.ptr, "track"), "AVAssetReaderTrackOutput.track returned NULL")

    def output_settings(self) -> Optional[Retained[NSDictionary]]:
        return maybe_borrowed[NSDictionary](send[Int](self.ptr, "outputSettings"))

    def media_type(self) -> NSString:
        """Forwarded to `AVAssetReaderOutput` (upstream `Deref`)."""
        return self.view[AVAssetReaderOutput]().media_type()

    def always_copies_sample_data(self) -> Bool:
        """Forwarded to `AVAssetReaderOutput` (upstream `Deref`)."""
        return self.view[AVAssetReaderOutput]().always_copies_sample_data()

    def set_always_copies_sample_data(self, always_copies: Bool):
        """Forwarded to `AVAssetReaderOutput` (upstream `Deref`)."""
        self.view[AVAssetReaderOutput]().set_always_copies_sample_data(always_copies)

    def copy_next_sample_buffer(self) -> Optional[CfRef[CMSampleBuffer]]:
        """Forwarded to `AVAssetReaderOutput` (upstream `Deref`)."""
        return self.view[AVAssetReaderOutput]().copy_next_sample_buffer()

