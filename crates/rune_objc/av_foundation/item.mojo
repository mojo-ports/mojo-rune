# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/av_foundation/item.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `av_foundation/item.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.av_foundation.asset import (AVAsset)
from rune_objc.av_foundation.types import (AVPlayerItemStatus)
from rune_objc.cf.mod import (CfRef)
from rune_objc.core_media.types import (CMTime)
from rune_objc.core_video.buffer import (CVPixelBuffer)
from rune_objc.foundation.collections import (NSArray)
from rune_objc.foundation.errors import (NSError)
from rune_objc.foundation.url import (NSURL)
from rune_objc.macros import (alloc, borrowed, maybe_borrowed, owned)
from rune_objc.retained import (Retained)
from rune_objc.runtime.dispatch import (send, send_v)
from rune_objc.runtime.mod import (CGSize, ObjcObject)


@fieldwise_init
struct AVPlayerItem(ObjcObject):
    """Upstream `AVPlayerItem` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def with_asset(asset: AVAsset) -> Retained[AVPlayerItem]:
        return owned[Self](send[Int](alloc("AVPlayerItem"), "initWithAsset:", asset.as_ptr()), "AVPlayerItem.initWithAsset: failed")

    @staticmethod
    def with_url(url: NSURL) -> Retained[AVPlayerItem]:
        return owned[Self](send[Int](alloc("AVPlayerItem"), "initWithURL:", url.as_ptr()), "AVPlayerItem.initWithURL: failed")

    def status(self) -> AVPlayerItemStatus:
        return send[AVPlayerItemStatus](self.ptr, "status")

    def error(self) -> Optional[Retained[NSError]]:
        return maybe_borrowed[NSError](send[Int](self.ptr, "error"))

    def asset(self) -> Retained[AVAsset]:
        return borrowed[AVAsset](send[Int](self.ptr, "asset"), "AVPlayerItem.asset returned NULL")

    def duration(self) -> CMTime:
        return send[CMTime](self.ptr, "duration")

    def current_time(self) -> CMTime:
        return send[CMTime](self.ptr, "currentTime")

    def presentation_size(self) -> CGSize:
        return send[CGSize](self.ptr, "presentationSize")

    def can_step_forward(self) -> Bool:
        return send[Bool](self.ptr, "canStepForward")

    def can_step_backward(self) -> Bool:
        return send[Bool](self.ptr, "canStepBackward")

    def step_by_count(self, step_count: Int):
        send_v(self.ptr, "stepByCount:", step_count)

    def cancel_pending_seeks(self):
        send_v(self.ptr, "cancelPendingSeeks")

    def add_output(self, output: AVPlayerItemOutput):
        send_v(self.ptr, "addOutput:", output.as_ptr())

    def remove_output(self, output: AVPlayerItemOutput):
        send_v(self.ptr, "removeOutput:", output.as_ptr())

    def outputs(self) -> Retained[NSArray]:
        return borrowed[NSArray](send[Int](self.ptr, "outputs"), "AVPlayerItem.outputs returned NULL")


@fieldwise_init
struct AVPlayerItemOutput(ObjcObject):
    """Upstream `AVPlayerItemOutput` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def item_time_for_host_time(self, host_time_in_seconds: Float64) -> CMTime:
        return send[CMTime](self.ptr, "itemTimeForHostTime:", host_time_in_seconds)

    def item_time_for_mach_absolute_time(self, mach_absolute_time: Int64) -> CMTime:
        return send[CMTime](self.ptr, "itemTimeForMachAbsoluteTime:", mach_absolute_time)

    def suppresses_player_rendering(self) -> Bool:
        return send[Bool](self.ptr, "suppressesPlayerRendering")

    def set_suppresses_player_rendering(self, suppresses: Bool):
        send_v(self.ptr, "setSuppressesPlayerRendering:", suppresses)


@fieldwise_init
struct AVPlayerItemVideoOutput(ObjcObject):
    """Upstream `AVPlayerItemVideoOutput` (derefs to `AVPlayerItemOutput`: use `x.view[AVPlayerItemOutput]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def with_pixel_buffer_attributes(pixel_buffer_attributes: Int) -> Retained[AVPlayerItemVideoOutput]:
        return owned[Self](send[Int](alloc("AVPlayerItemVideoOutput"), "initWithPixelBufferAttributes:", pixel_buffer_attributes), "AVPlayerItemVideoOutput.initWithPixelBufferAttributes: failed")

    def has_new_pixel_buffer_for_item_time(self, item_time: CMTime) -> Bool:
        return send[Bool](self.ptr, "hasNewPixelBufferForItemTime:", item_time)

    def copy_pixel_buffer_for_item_time(self, item_time: CMTime, out_item_time_for_display: Int = 0) -> Optional[CfRef[CVPixelBuffer]]:
        """`out_item_time_for_display` is a `CMTime*` or 0."""
        return CfRef[CVPixelBuffer].from_create_rule(send[Int](self.ptr, "copyPixelBufferForItemTime:itemTimeForDisplay:", item_time, out_item_time_for_display))

    def item_time_for_host_time(self, host_time_in_seconds: Float64) -> CMTime:
        """Forwarded to `AVPlayerItemOutput` (upstream `Deref`)."""
        return self.view[AVPlayerItemOutput]().item_time_for_host_time(host_time_in_seconds)

    def item_time_for_mach_absolute_time(self, mach_absolute_time: Int64) -> CMTime:
        """Forwarded to `AVPlayerItemOutput` (upstream `Deref`)."""
        return self.view[AVPlayerItemOutput]().item_time_for_mach_absolute_time(mach_absolute_time)

    def suppresses_player_rendering(self) -> Bool:
        """Forwarded to `AVPlayerItemOutput` (upstream `Deref`)."""
        return self.view[AVPlayerItemOutput]().suppresses_player_rendering()

    def set_suppresses_player_rendering(self, suppresses: Bool):
        """Forwarded to `AVPlayerItemOutput` (upstream `Deref`)."""
        self.view[AVPlayerItemOutput]().set_suppresses_player_rendering(suppresses)

