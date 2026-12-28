# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/av_foundation/player.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `av_foundation/player.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.av_foundation.item import (AVPlayerItem)
from rune_objc.av_foundation.types import (AVPlayerActionAtItemEnd, AVPlayerStatus, AVPlayerTimeControlStatus)
from rune_objc.cf.string import (NSString)
from rune_objc.core_media.types import (CMTime)
from rune_objc.foundation.errors import (NSError)
from rune_objc.foundation.url import (NSURL)
from rune_objc.macros import (alloc, borrowed, maybe_borrowed, maybe_ns_str, ns_str, opt_ns_str, owned)
from rune_objc.retained import (Retained)
from rune_objc.runtime.dispatch import (send, send_v)
from rune_objc.runtime.mod import (ObjcObject)
from rune_objc.sel import (require_class)


@fieldwise_init
struct AVPlayer(ObjcObject):
    """Upstream `AVPlayer` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def new() -> Retained[AVPlayer]:
        return owned[Self](send[Int](require_class("AVPlayer"), "new"), "+[AVPlayer new] returned NULL")

    @staticmethod
    def with_player_item(item: Int) -> Retained[AVPlayer]:
        return owned[Self](send[Int](alloc("AVPlayer"), "initWithPlayerItem:", item), "AVPlayer.initWithPlayerItem: failed")

    @staticmethod
    def with_url(url: NSURL) -> Retained[AVPlayer]:
        return owned[Self](send[Int](alloc("AVPlayer"), "initWithURL:", url.as_ptr()), "AVPlayer.initWithURL: failed")

    def status(self) -> AVPlayerStatus:
        return send[AVPlayerStatus](self.ptr, "status")

    def error(self) -> Optional[Retained[NSError]]:
        return maybe_borrowed[NSError](send[Int](self.ptr, "error"))

    def current_item(self) -> Optional[Retained[AVPlayerItem]]:
        return maybe_borrowed[AVPlayerItem](send[Int](self.ptr, "currentItem"))

    def replace_current_item(self, item: Int):
        send_v(self.ptr, "replaceCurrentItemWithPlayerItem:", item)

    def rate(self) -> Float32:
        return send[Float32](self.ptr, "rate")

    def set_rate(self, rate: Float32):
        send_v(self.ptr, "setRate:", rate)

    def play(self):
        send_v(self.ptr, "play")

    def pause(self):
        send_v(self.ptr, "pause")

    def time_control_status(self) -> AVPlayerTimeControlStatus:
        return send[AVPlayerTimeControlStatus](self.ptr, "timeControlStatus")

    def play_immediately_at_rate(self, rate: Float32):
        send_v(self.ptr, "playImmediatelyAtRate:", rate)

    def automatically_waits_to_minimize_stalling(self) -> Bool:
        return send[Bool](self.ptr, "automaticallyWaitsToMinimizeStalling")

    def set_automatically_waits_to_minimize_stalling(self, waits: Bool):
        send_v(self.ptr, "setAutomaticallyWaitsToMinimizeStalling:", waits)

    def action_at_item_end(self) -> AVPlayerActionAtItemEnd:
        return send[AVPlayerActionAtItemEnd](self.ptr, "actionAtItemEnd")

    def set_action_at_item_end(self, action: AVPlayerActionAtItemEnd):
        send_v(self.ptr, "setActionAtItemEnd:", action)

    def volume(self) -> Float32:
        return send[Float32](self.ptr, "volume")

    def set_volume(self, volume: Float32):
        send_v(self.ptr, "setVolume:", volume)

    def is_muted(self) -> Bool:
        return send[Bool](self.ptr, "isMuted")

    def set_muted(self, muted: Bool):
        send_v(self.ptr, "setMuted:", muted)

    def audio_output_device_unique_id(self) -> Optional[NSString]:
        return maybe_ns_str(send[Int](self.ptr, "audioOutputDeviceUniqueID"))

    def set_audio_output_device_unique_id(self, uid: Optional[NSString]):
        send_v(self.ptr, "setAudioOutputDeviceUniqueID:", opt_ns_str(uid))

    def current_time(self) -> CMTime:
        return send[CMTime](self.ptr, "currentTime")

    def seek_to_time(self, time: CMTime):
        send_v(self.ptr, "seekToTime:", time)

    def seek_to_time_with_tolerance(self, time: CMTime, tolerance_before: CMTime, tolerance_after: CMTime):
        send_v(self.ptr, "seekToTime:toleranceBefore:toleranceAfter:", time, tolerance_before, tolerance_after)

    def seek_to_time_completion_handler(self, time: CMTime, completion_handler: Int):
        send_v(self.ptr, "seekToTime:completionHandler:", time, completion_handler)

    def seek_to_time_with_tolerance_completion_handler(self, time: CMTime, tolerance_before: CMTime, tolerance_after: CMTime, completion_handler: Int):
        send_v(self.ptr, "seekToTime:toleranceBefore:toleranceAfter:completionHandler:", time, tolerance_before, tolerance_after, completion_handler)

    def cancel_pending_prerolls(self):
        send_v(self.ptr, "cancelPendingPrerolls")


@fieldwise_init
struct AVPlayerLayer(ObjcObject):
    """Upstream `AVPlayerLayer` (derefs to `CALayer`: use `x.view[CALayer]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def with_player(player: Int) -> Retained[AVPlayerLayer]:
        return borrowed[Self](send[Int](require_class("AVPlayerLayer"), "playerLayerWithPlayer:", player), "+[AVPlayerLayer playerLayerWithPlayer:] returned NULL")

    def player(self) -> Optional[Retained[AVPlayer]]:
        return maybe_borrowed[AVPlayer](send[Int](self.ptr, "player"))

    def set_player(self, player: Int):
        send_v(self.ptr, "setPlayer:", player)

    def video_gravity(self) -> NSString:
        return ns_str(send[Int](self.ptr, "videoGravity"), "AVPlayerLayer.videoGravity returned NULL")

    def set_video_gravity(self, video_gravity: NSString):
        send_v(self.ptr, "setVideoGravity:", video_gravity.as_objc_ptr())

