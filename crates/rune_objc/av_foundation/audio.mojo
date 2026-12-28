# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/av_foundation/audio.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `av_foundation/audio.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.av_foundation.types import (AVAuthorizationStatus, AVCaptureDevicePosition)
from rune_objc.cf.string import (NSString)
from rune_objc.foundation.collections import (NSArray, NSDictionary)
from rune_objc.foundation.sys import (FoundationResult, finish_retained_err)
from rune_objc.foundation.url import (NSURL)
from rune_objc.macros import (alloc, maybe_borrowed, maybe_ns_str, opt_ns_str, responds_to)
from rune_objc.retained import (Retained)
from rune_objc.runtime.dispatch import (send, send_v)
from rune_objc.runtime.mod import (ObjcObject, addr_of)
from rune_objc.sel import (require_class)


@fieldwise_init
struct AVCaptureDevice(ObjcObject):
    """Upstream `AVCaptureDevice` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def authorization_status(media_type: NSString) -> AVAuthorizationStatus:
        return send[AVAuthorizationStatus](require_class("AVCaptureDevice"), "authorizationStatusForMediaType:", media_type.as_objc_ptr())

    @staticmethod
    def request_access(media_type: NSString, completion_handler: Int):
        send_v(require_class("AVCaptureDevice"), "requestAccessForMediaType:completionHandler:", media_type.as_objc_ptr(), completion_handler)

    @staticmethod
    def default_device_with_media_type(media_type: NSString) -> Optional[Retained[AVCaptureDevice]]:
        return maybe_borrowed[Self](send[Int](require_class("AVCaptureDevice"), "defaultDeviceWithMediaType:", media_type.as_objc_ptr()))

    def unique_id(self) -> Optional[NSString]:
        return maybe_ns_str(send[Int](self.ptr, "uniqueID"))

    def localized_name(self) -> Optional[NSString]:
        return maybe_ns_str(send[Int](self.ptr, "localizedName"))

    def position(self) -> AVCaptureDevicePosition:
        return send[AVCaptureDevicePosition](self.ptr, "position")

    def device_type(self) -> Optional[NSString]:
        if not responds_to(self.ptr, "deviceType"):
            return None
        return maybe_ns_str(send[Int](self.ptr, "deviceType"))


@fieldwise_init
struct AVCaptureDeviceDiscoverySession(ObjcObject):
    """Upstream `AVCaptureDeviceDiscoverySession` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def with_device_types(device_types: NSArray, media_type: Optional[NSString], position: AVCaptureDevicePosition) -> Optional[Retained[AVCaptureDeviceDiscoverySession]]:
        return maybe_borrowed[Self](send[Int](require_class("AVCaptureDeviceDiscoverySession"), "discoverySessionWithDeviceTypes:mediaType:position:", device_types.as_ptr(), opt_ns_str(media_type), position))

    def devices(self) -> Optional[Retained[NSArray]]:
        return maybe_borrowed[NSArray](send[Int](self.ptr, "devices"))


@fieldwise_init
struct AVAudioRecorder(ObjcObject):
    """Upstream `AVAudioRecorder` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def with_url_settings(url: NSURL, settings: NSDictionary) -> FoundationResult[AVAudioRecorder]:
        var err = 0
        var raw = send[Int](alloc("AVAudioRecorder"), "initWithURL:settings:error:", url.ptr, settings.ptr, addr_of(err))
        return finish_retained_err[AVAudioRecorder](raw, err)

    def prepare_to_record(self) -> Bool:
        return send[Bool](self.ptr, "prepareToRecord")

    def record(self) -> Bool:
        return send[Bool](self.ptr, "record")

    def pause(self):
        send_v(self.ptr, "pause")

    def stop(self):
        send_v(self.ptr, "stop")

    def delete_recording(self) -> Bool:
        return send[Bool](self.ptr, "deleteRecording")

    def is_recording(self) -> Bool:
        return send[Bool](self.ptr, "isRecording")

    def is_metering_enabled(self) -> Bool:
        return send[Bool](self.ptr, "isMeteringEnabled")

    def set_metering_enabled(self, enabled: Bool):
        send_v(self.ptr, "setMeteringEnabled:", enabled)

    def update_meters(self):
        send_v(self.ptr, "updateMeters")

    def peak_power_for_channel(self, channel: UInt) -> Float32:
        return send[Float32](self.ptr, "peakPowerForChannel:", channel)

    def average_power_for_channel(self, channel: UInt) -> Float32:
        return send[Float32](self.ptr, "averagePowerForChannel:", channel)

    def current_time(self) -> Float64:
        return send[Float64](self.ptr, "currentTime")

