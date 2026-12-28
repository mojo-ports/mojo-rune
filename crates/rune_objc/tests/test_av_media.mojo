# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/tests/av_media.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""CoreMedia and AVFoundation binding tests (all four upstream tests).

Deviations: `align_of::<CMTime>()` is 8 in Mojo (upstream `repr(C, packed(4))` gives 4; size and
by-value C ABI are the same because the struct is passed in memory); the `Hash` check of
`CMTime` is not ported (Mojo `CMTime` is `Equatable`, not `Hashable`); `Option<&T>` arguments are
raw pointers; `Result<.., ..>` values are `CfStatusResult` / `FoundationResult` /
`CfFoundationResult`; the empty completion block is a Mojo `abi("C")` function in an `RcBlock`.
"""

from std.ffi import external_call
from std.sys.info import align_of, size_of
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_objc.av_foundation.mod import *
from rune_objc.block import RcBlock
from rune_objc.cf.mod import CfRef
from rune_objc.cf.string import CFString, NSString
from rune_objc.cf.values import CFDictionary
from rune_objc.core_media.mod import (
    CMBlockBuffer, CMFormatDescription, CMSampleBuffer, CMSampleTimingInfo, CMTime, CMTimeFlags,
    CMTimeRange, CMTimeRoundingMethod, CMVideoDimensions, kCMBlockBufferNoErr,
    kCMFormatDescriptionColorPrimaries_DCI_P3, kCMFormatDescriptionColorPrimaries_ITU_R_2020,
    kCMFormatDescriptionColorPrimaries_P3_D65, kCMFormatDescriptionExtension_ColorPrimaries,
    kCMFormatDescriptionExtension_TransferFunction, kCMFormatDescriptionExtension_YCbCrMatrix,
    kCMMediaType_Audio, kCMMediaType_Video, kCMTimeIndefinite, kCMTimeInvalid,
    kCMTimeNegativeInfinity, kCMTimePositiveInfinity, kCMTimeRangeInvalid, kCMTimeRangeZero,
    kCMTimeZero,
)
from rune_objc.core_video.mod import CVPixelBuffer, kCVPixelFormatType_32BGRA
from rune_objc.foundation.collections import NSDictionary
from rune_objc.foundation.url import NSURL
from rune_objc.foundation.value import NSNumber
from rune_objc.quartz_core.layer import CALayer
from rune_objc.retained import AutoreleasePool, Retained
from rune_objc.runtime.mod import CGSize, RefType, addr_of, expect, fn_addr


def assert_ref_type[T: RefType]():
    pass


def is_main_thread() -> Bool:
    return external_call["pthread_main_np", Int32]() != 0


def test_core_media_abi_time_and_format_description() raises:
    assert_ref_type[CMFormatDescription]()
    assert_ref_type[CMSampleBuffer]()
    assert_ref_type[CMBlockBuffer]()

    assert_equal(size_of[CMTime](), 24)
    assert_true(align_of[CMTime]() <= 8)
    assert_equal(size_of[CMTimeRange](), 48)
    assert_equal(size_of[CMSampleTimingInfo](), 72)
    assert_equal(size_of[CMVideoDimensions](), 8)
    assert_equal(kCMBlockBufferNoErr, 0)
    assert_equal(kCMMediaType_Video, 0x76696465)  # b"vide"
    assert_equal(kCMMediaType_Audio, 0x736F756E)  # b"soun"

    assert_true(CMTime.ZERO.is_valid())
    assert_true(CMTime.ZERO.is_numeric())
    assert_true(CMTime.INVALID.is_invalid())
    assert_false(CMTime.INVALID.is_numeric())
    assert_true(CMTime.INDEFINITE.is_indefinite())
    assert_false(CMTime.INDEFINITE.is_numeric())
    assert_true(CMTime.POSITIVE_INFINITY.is_positive_infinity())
    assert_true(CMTime.NEGATIVE_INFINITY.is_negative_infinity())

    var implied = CMTimeFlags.Valid | CMTimeFlags.Indefinite
    assert_true(implied.contains(CMTimeFlags.Valid))
    assert_true(implied.intersects(CMTimeFlags.ImpliedValueFlagsMask))
    assert_false(CMTimeFlags.Valid.intersects(CMTimeFlags.ImpliedValueFlagsMask))

    assert_equal(CMTime.ZERO.compare(kCMTimeZero()), 0)
    assert_true(kCMTimeInvalid().is_invalid())
    assert_true(kCMTimeIndefinite().is_indefinite())
    assert_true(kCMTimePositiveInfinity().is_positive_infinity())
    assert_true(kCMTimeNegativeInfinity().is_negative_infinity())
    assert_true(kCMTimeRangeZero().is_valid())
    assert_true(kCMTimeRangeInvalid().is_invalid())

    var half_a = CMTime.make(1, 2)
    var half_b = CMTime.make(30, 60)
    assert_equal(half_a.compare(half_b), 0)
    assert_true(abs(half_a.seconds() - 0.5) < 1e-12)
    var scaled = half_a.convert_scale(600, CMTimeRoundingMethod.Default)
    assert_equal(scaled.value, 300)
    assert_equal(scaled.timescale, 600)

    var ep = CMTime.with_epoch(10, 10, 2)
    assert_equal(ep.epoch, 2)
    var from_sec = CMTime.with_seconds(1.25, 600000)
    assert_true(abs(from_sec.seconds() - 1.25) < 1e-6)

    assert_true(half_a == CMTime.make(1, 2))
    assert_true(half_a != half_b)
    assert_true("CMTime" in String(half_a))

    var range = CMTimeRange.new(CMTime.make(1, 1), CMTime.make(2, 1))
    assert_true(range.is_valid())
    assert_equal(range.end().compare(CMTime.make(3, 1)), 0)
    assert_true(range.contains_time(CMTime.make(2, 1)))
    assert_false(range.contains_time(CMTime.make(3, 1)))
    var range2 = CMTimeRange.from_time_to_time(CMTime.make(1, 1), CMTime.make(3, 1))
    assert_true(range.equal(range2))

    var fmt_id = CMFormatDescription.cf_type_id()
    var sample_id = CMSampleBuffer.cf_type_id()
    var block_id = CMBlockBuffer.cf_type_id()
    assert_true(fmt_id != 0 and sample_id != 0 and block_id != 0)
    assert_true(fmt_id != sample_id and fmt_id != block_id and sample_id != block_id)

    with AutoreleasePool():
        var key_prim = kCMFormatDescriptionExtension_ColorPrimaries()
        var p3_d65 = kCMFormatDescriptionColorPrimaries_P3_D65()
        assert_true(key_prim != 0)
        assert_true(p3_d65 != 0)
        assert_true(kCMFormatDescriptionColorPrimaries_DCI_P3() != 0)
        assert_true(kCMFormatDescriptionColorPrimaries_ITU_R_2020() != 0)
        assert_true(kCMFormatDescriptionExtension_TransferFunction() != 0)
        assert_true(kCMFormatDescriptionExtension_YCbCrMatrix() != 0)

        var exts = CFDictionary.from_pairs([key_prim], [p3_d65])
        var lpcm: UInt32 = 0x6C70636D  # b"lpcm"
        var created = CMFormatDescription.create(kCMMediaType_Audio, lpcm, exts.as_ptr())
        var desc = expect(created.ok.copy(), "CMFormatDescription::create")
        assert_equal(desc[].media_type(), kCMMediaType_Audio)
        assert_equal(desc[].media_sub_type(), lpcm)
        assert_false(Bool(desc[].video_dimensions()))
        assert_true(Bool(desc[].extensions()))

        var key_cf = expect(CfRef[CFString].from_get_rule(key_prim), "retain key_prim")
        var p3_cf = expect(CfRef[CFString].from_get_rule(p3_d65), "retain p3_d65")
        var got = expect(desc[].extension(key_cf[]), "ColorPrimaries extension")
        assert_true(got.cf_equal(p3_cf))

        assert_true(Bool(CMFormatDescription.retain_if_type(desc.as_type_ref())))
        var not_desc = CFString.from_str("nope")
        assert_false(Bool(CMFormatDescription.retain_if_type(not_desc.as_type_ref())))
        assert_false(Bool(CMSampleBuffer.retain_if_type(not_desc.as_type_ref())))
        assert_false(Bool(CMBlockBuffer.retain_if_type(not_desc.as_type_ref())))
        _ = exts^
        _ = desc^
        _ = not_desc^
        _ = p3_cf^


def test_core_media_core_video_sample_buffer_roundtrip() raises:
    with AutoreleasePool():
        var timing = CMSampleTimingInfo(
            duration=CMTime.make(1, 30), presentationTimeStamp=CMTime.make(2, 30),
            decodeTimeStamp=CMTime.INVALID,
        )

        var pb1 = expect(CVPixelBuffer.create(4, 2, kCVPixelFormatType_32BGRA, 0).ok.copy(), "CVPixelBuffer::create")
        var fmt1 = expect(
            CMFormatDescription.create_for_image_buffer(pb1[].as_image_buffer()).ok.copy(),
            "CMFormatDescription::create_for_image_buffer",
        )
        assert_equal(fmt1[].media_type(), kCMMediaType_Video)
        assert_equal(fmt1[].media_sub_type(), kCVPixelFormatType_32BGRA)
        assert_true(expect(fmt1[].video_dimensions(), "dims") == CMVideoDimensions.new(4, 2))
        var sample1 = expect(
            CMSampleBuffer.create_ready_with_image_buffer(pb1[].as_image_buffer(), fmt1[], timing).ok.copy(),
            "CMSampleBuffer::create_ready_with_image_buffer",
        )
        _ = pb1^
        _ = fmt1^
        assert_true(sample1[].is_valid())
        assert_true(sample1[].data_is_ready())
        assert_equal(sample1[].num_samples(), 1)
        assert_equal(sample1[].presentation_time_stamp().compare(CMTime.make(2, 30)), 0)
        assert_equal(sample1[].duration().compare(CMTime.make(1, 30)), 0)
        assert_true(sample1[].decode_time_stamp().is_invalid())
        assert_true(Bool(sample1[].format_description()))
        assert_false(Bool(sample1[].data_buffer()))

        var img = expect(sample1[].image_buffer(), "image_buffer")
        var img_dup = expect(sample1[].image_buffer(), "image_buffer dup")
        assert_true(img.cf_equal(img_dup))
        _ = img_dup^
        _ = sample1^
        assert_equal(img.type_id(), CVPixelBuffer.cf_type_id())
        assert_true(img[].encoded_size() == CGSize(4.0, 2.0))
        _ = img^

        var pb2 = expect(CVPixelBuffer.create(4, 2, kCVPixelFormatType_32BGRA, 0).ok.copy(), "CVPixelBuffer::create")
        var fmt2 = expect(
            CMFormatDescription.create_for_image_buffer(pb2[].as_image_buffer()).ok.copy(),
            "CMFormatDescription::create_for_image_buffer",
        )
        var sample2 = expect(
            CMSampleBuffer.create_ready_with_image_buffer(pb2[].as_image_buffer(), fmt2[], timing).ok.copy(),
            "CMSampleBuffer::create_ready_with_image_buffer",
        )
        _ = pb2^
        _ = fmt2^
        var pixel = expect(sample2[].pixel_buffer(), "pixel_buffer")
        _ = sample2^
        assert_equal(pixel[].width(), 4)
        assert_equal(pixel[].height(), 2)
        assert_equal(pixel[].pixel_format_type(), kCVPixelFormatType_32BGRA)
        _ = pixel^


def _seek_done(block: Int, finished: Bool) abi("C"):
    pass


def test_av_foundation_abi_and_live_objects() raises:
    assert_ref_type[AVAsset]()
    assert_ref_type[AVURLAsset]()
    assert_ref_type[AVAssetTrack]()
    assert_ref_type[AVAssetImageGenerator]()
    assert_ref_type[AVAssetReader]()
    assert_ref_type[AVAssetReaderOutput]()
    assert_ref_type[AVAssetReaderTrackOutput]()
    assert_ref_type[AVAssetResourceLoader]()
    assert_ref_type[AVAssetResourceLoadingRequest]()
    assert_ref_type[AVAssetResourceLoadingContentInformationRequest]()
    assert_ref_type[AVAssetResourceLoadingDataRequest]()
    assert_ref_type[AVPlayer]()
    assert_ref_type[AVPlayerItem]()
    assert_ref_type[AVPlayerItemOutput]()
    assert_ref_type[AVPlayerItemVideoOutput]()
    assert_ref_type[AVPlayerLayer]()
    assert_ref_type[AVCaptureDevice]()
    assert_ref_type[AVAudioRecorder]()

    assert_equal(AVAssetReferenceRestrictions.ForbidNone.bits(), 0)
    assert_equal(AVAssetReferenceRestrictions.ForbidAll.bits(), 0xFFFF)
    assert_true(AVAssetReferenceRestrictions.ForbidAll.intersects(AVAssetReferenceRestrictions.ForbidLocalReferenceToLocal))
    assert_equal(AVAssetReaderStatus.Failed.value, 3)
    assert_equal(AVPlayerStatus.ReadyToPlay.value, 1)
    assert_equal(AVPlayerTimeControlStatus.WaitingToPlayAtSpecifiedRate.value, 1)
    assert_equal(AVPlayerTimeControlStatus.Playing.value, 2)
    assert_equal(AVPlayerActionAtItemEnd.Pause.value, 1)
    assert_equal(AVPlayerItemStatus.Failed.value, 2)
    assert_equal(AVAuthorizationStatus.Authorized.value, 3)
    assert_equal(AVAudioQuality.High.value, 0x60)
    assert_equal(AVAudioSessionSetActiveOptions.NotifyOthersOnDeactivation.bits(), 1)
    assert_equal(AVAudioSessionCategoryOptions.AllowBluetooth.bits(), 0x4)
    assert_equal(AVAudioSessionCategoryOptions.DefaultToSpeaker.bits(), 0x8)
    assert_equal(AVAudioSessionInterruptionType.Ended.value, 0)
    assert_equal(AVAudioSessionInterruptionType.Began.value, 1)
    assert_equal(AVAudioSessionInterruptionOptions.ShouldResume.bits(), 1)
    assert_equal(AVAudioSessionRouteChangeReason.RouteConfigurationChange.value, 8)

    var syms: List[Int] = [
        AVMediaTypeVideo(),
        AVMediaTypeAudio(),
        AVMediaTypeText(),
        AVMediaTypeSubtitle(),
        AVMediaTypeMetadata(),
        AVMediaTypeMuxed(),
        AVURLAssetPreferPreciseDurationAndTimingKey(),
        AVURLAssetReferenceRestrictionsKey(),
        AVPlayerItemDidPlayToEndTimeNotification(),
        AVPlayerItemFailedToPlayToEndTimeNotification(),
        AVPlayerItemFailedToPlayToEndTimeErrorKey(),
        AVLayerVideoGravityResize(),
        AVLayerVideoGravityResizeAspect(),
        AVLayerVideoGravityResizeAspectFill(),
        AVFormatIDKey(),
        AVSampleRateKey(),
        AVNumberOfChannelsKey(),
        AVEncoderAudioQualityKey(),
        AVLinearPCMBitDepthKey(),
        AVLinearPCMIsFloatKey(),
        AVLinearPCMIsBigEndianKey(),
        AVLinearPCMIsNonInterleaved(),
    ]
    for s in syms:
        assert_true(s != 0)
    assert_true(AVURLAssetShouldSupportAliasDataReferencesKey() != 0)

    var _f1: def() thin -> Retained[AVPlayer] = AVPlayer.new
    var _f2: def(Int) thin -> Retained[AVPlayer] = AVPlayer.with_player_item
    var _f3: def(AVPlayer) thin -> Optional[Retained[AVPlayerItem]] = AVPlayer.current_item
    var _f4: def(AVAssetResourceLoadingRequest) thin -> None = AVAssetResourceLoadingRequest.finish_loading
    var _f5: def(Int) thin -> Retained[AVPlayerLayer] = AVPlayerLayer.with_player
    var _f6: def(AVPlayerLayer) thin -> Optional[Retained[AVPlayer]] = AVPlayerLayer.player

    with AutoreleasePool():
        var audio = expect(NSString.retain_ptr(AVMediaTypeAudio()), "AVMediaTypeAudio")
        var auth = AVCaptureDevice.authorization_status(audio)
        assert_true(auth.value >= 0 and auth.value <= 3)

        if is_main_thread():
            var player = AVPlayer.new()
            assert_true(player[].status() == AVPlayerStatus.Unknown)
            assert_true(player[].time_control_status() == AVPlayerTimeControlStatus.Paused)
            assert_false(Bool(player[].current_item()))
            player[].set_muted(True)
            assert_true(player[].is_muted())
            player[].set_volume(0.5)
            assert_true(abs(player[].volume() - 0.5) < 1e-3)
            player[].set_automatically_waits_to_minimize_stalling(False)
            assert_false(player[].automatically_waits_to_minimize_stalling())
            player[].set_action_at_item_end(AVPlayerActionAtItemEnd.Pause)
            assert_true(player[].action_at_item_end() == AVPlayerActionAtItemEnd.Pause)
            player[].pause()
            player[].cancel_pending_prerolls()

            var layer = AVPlayerLayer.with_player(player.as_ptr())
            assert_true(Bool(layer[].player()))
            assert_true(layer[].video_gravity().to_string_utf8().byte_length() > 0)
            var ca_layer: CALayer = layer[].view[CALayer]()
            assert_true(ca_layer.as_ptr() != 0)
            layer[].set_player(0)
            assert_false(Bool(layer[].player()))

            var _cur = player[].current_time()
            var f: def(Int, Bool) thin abi("C") -> None = _seek_done
            var block = RcBlock.new(fn_addr(f))
            player[].seek_to_time_with_tolerance_completion_handler(CMTime.ZERO, CMTime.ZERO, CMTime.ZERO, block.as_ptr())
            _ = block^
            _ = layer^
            _ = player^
        _ = audio^


def test_av_foundation_cross_feature_bridges() raises:
    var _f1: def(NSURL) thin -> Retained[AVPlayer] = AVPlayer.with_url
    var _f2: def(AVAsset) thin -> Retained[AVPlayerItem] = AVPlayerItem.with_asset
    var _f3: def(NSURL) thin -> Retained[AVPlayerItem] = AVPlayerItem.with_url

    with AutoreleasePool():
        var url = NSURL.file_url_with_path(NSString.from_str("/nonexistent/rune-objc-av-media-test.mp4"))
        var restrict = NSNumber.new_usize(AVAssetReferenceRestrictions.ForbidAll.bits())
        var opts = NSDictionary.from_pairs([AVURLAssetReferenceRestrictionsKey()], [restrict.as_ptr()])
        var asset = AVURLAsset.with_url_options(url[], opts.as_ptr())
        assert_true(asset[].url()[].is_file_url())
        assert_true(asset[].reference_restrictions() == AVAssetReferenceRestrictions.ForbidAll)
        var loader = asset[].resource_loader()
        assert_false(Bool(loader[].delegate()))

        var base = asset[].view[AVAsset]()
        var generator = AVAssetImageGenerator.with_asset(base)
        generator[].set_applies_preferred_track_transform(True)
        assert_true(generator[].applies_preferred_track_transform())
        generator[].set_maximum_size(CGSize(320.0, 240.0))
        assert_true(generator[].maximum_size() == CGSize(320.0, 240.0))
        generator[].cancel_all_cg_image_generation()

        var output = AVPlayerItemVideoOutput.with_pixel_buffer_attributes(0)
        output[].set_suppresses_player_rendering(True)
        assert_true(output[].suppresses_player_rendering())
        if is_main_thread():
            var item = AVPlayerItem.with_asset(base)
            assert_true(item[].status() == AVPlayerItemStatus.Unknown)
            assert_true(item[].outputs()[].is_empty())
            item[].add_output(output[].view[AVPlayerItemOutput]())
            assert_equal(item[].outputs()[].count(), 1)
            item[].remove_output(output[].view[AVPlayerItemOutput]())
            assert_true(item[].outputs()[].is_empty())
            _ = item^

        var reader = AVAssetReader.with_asset(base)
        if reader.is_ok():
            var r = expect(reader.ok.copy(), "reader")
            _ = r[].status()
            r[].cancel_reading()
        else:
            var err = expect(reader.err.copy(), "AVAssetReader::with_asset returned Err(None)")
            assert_true(err[].localized_description().to_string_utf8().byte_length() > 0)

        generator[].set_requested_time_tolerance_before(CMTime.ZERO)
        assert_equal(generator[].requested_time_tolerance_before().compare(CMTime.ZERO), 0)
        generator[].set_requested_time_tolerance_after(CMTime.POSITIVE_INFINITY)
        assert_true(generator[].requested_time_tolerance_after().is_positive_infinity())
        _ = output[].item_time_for_host_time(0.0)
        assert_false(output[].has_new_pixel_buffer_for_item_time(CMTime.ZERO))

        var display = CMTime.INVALID
        assert_false(Bool(output[].copy_pixel_buffer_for_item_time(CMTime.ZERO, addr_of(display))))

        var actual = CMTime.INVALID
        var img = generator[].copy_cg_image_at_time(CMTime.ZERO, addr_of(actual))
        assert_false(img.is_ok())
        if img.err:
            assert_true(img.err.value()[].localized_description().to_string_utf8().byte_length() > 0)

        asset[].cancel_loading()
        _ = url^
        _ = restrict^
        _ = opts^
        _ = output^
        _ = generator^
        _ = asset^


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
