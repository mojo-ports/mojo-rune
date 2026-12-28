# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/tests/foundation_coretext.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`cf_extra_types_and_affine_transform` and `foundation_abi_and_core_objects`.
The CoreVideo and CoreText tests of the same upstream file are in `test_coretext_video.mojo`.

Deviation: the notification block counts hits in a heap cell passed as a capture (upstream
`Arc<AtomicUsize>`); `autoreleasepool(|| ..)` is `with AutoreleasePool():`.
"""

from std.sys.info import size_of
from std.testing import TestSuite, assert_equal, assert_false, assert_true

from rune_objc.block import RcBlock, block_capture
from rune_objc.cf.objects import CFAttributedString, CFError, CFSet, CFURL
from rune_objc.cf.string import CFString, NSString
from rune_objc.cf.sys import CFURLPathStyle
from rune_objc.cf.values import CFDictionary, CFNumber
from rune_objc.foundation.archive import NSCoder, NSJSONSerialization, NSKeyedArchiver, NSKeyedUnarchiver
from rune_objc.foundation.collections import (
    NSArray, NSDictionary, NSMutableArray, NSMutableDictionary, NSMutableSet, NSSet,
)
from rune_objc.foundation.errors import NSError
from rune_objc.foundation.items import NSItemProvider
from rune_objc.foundation.notifications import NSNotification, NSNotificationCenter, NSOperationQueue
from rune_objc.foundation.object import NSNull, NSObject
from rune_objc.foundation.strings import NSAttributedString, NSData, NSMutableAttributedString
from rune_objc.foundation.sys import NSKeyValueChangeNewKey, NSLocalizedDescriptionKey
from rune_objc.foundation.system import NSBundle, NSDate, NSLocale, NSProcessInfo, NSThread, NSUserDefaults
from rune_objc.foundation.types import (
    NSDecodingFailurePolicy, NSEdgeInsets, NSItemProviderFileOptions,
    NSItemProviderRepresentationVisibility, NSJSONWritingOptions, NSKeyValueObservingOptions,
    NSNotFound, NSOperatingSystemVersion, NSProcessInfoThermalState, NSRectEdge, NSUTF8StringEncoding,
)
from rune_objc.foundation.url import NSURL, NSURLComponents
from rune_objc.foundation.value import NSNumber, NSValue
from rune_objc.retained import AutoreleasePool
from rune_objc.runtime.mod import (
    CGAffineTransform, CGFloat, NSInteger, NSPoint, NSRange, NSRect, NSSize, RefType, calloc, expect,
    fn_addr, free, peek, poke,
)
from rune_objc.sel import require_class


def assert_ref_type[T: RefType]():
    pass


def test_cf_extra_types_and_affine_transform() raises:
    assert_equal(size_of[CGAffineTransform](), 6 * size_of[CGFloat]())
    assert_equal(CGAffineTransform.IDENTITY.a, 1.0)
    assert_equal(CGAffineTransform.IDENTITY.d, 1.0)
    assert_equal(CGAffineTransform.IDENTITY.tx, 0.0)

    assert_true(CFURL.cf_type_id() != 0)
    assert_true(CFAttributedString.cf_type_id() != 0)
    assert_true(CFSet.cf_type_id() != 0)
    assert_true(CFError.cf_type_id() != 0)

    var path = CFString.from_str("/tmp/rune-objc-test")
    var url = expect(CFURL.with_file_system_path(path[], CFURLPathStyle.CFURLPOSIXPathStyle, False))
    var fs = expect(url[].copy_file_system_path(CFURLPathStyle.CFURLPOSIXPathStyle))
    assert_equal(fs[].to_string_utf8(), "/tmp/rune-objc-test")

    var key = CFString.from_str("k")
    var num = CFNumber.from_cgfloat(14.5)
    assert_equal(num[].to_cgfloat().value(), 14.5)
    var f32_num = CFNumber.from_f32(2.25)
    assert_equal(f32_num[].to_f32().value(), 2.25)

    var attrs = CFDictionary.from_pairs([key.as_type_ref()], [num.as_type_ref()])
    var text = CFString.from_str("hello")
    var attr_str = expect(CFAttributedString.create(text[], attrs.as_ptr()))
    assert_equal(attr_str[].len(), 5)
    assert_equal(expect(attr_str[].string())[].to_string_utf8(), "hello")

    var set = CFSet.from_ptrs([key.as_type_ref()])
    assert_equal(set[].len(), 1)
    assert_true(set[].contains(key.as_type_ref()))
    # Mojo destroys a value after its last use; raw `as_type_ref()` pointers are not uses.
    _ = key^
    _ = num^
    _ = attrs^
    _ = text^


def note_hit(block: Int, note: Int) abi("C"):
    var cell = block_capture(block, 0)
    poke[Int](cell, peek[Int](cell) + 1)


def test_foundation_abi_and_core_objects() raises:
    assert_ref_type[NSObject]()
    assert_ref_type[NSNull]()
    assert_ref_type[NSValue]()
    assert_ref_type[NSNumber]()
    assert_ref_type[NSData]()
    assert_ref_type[NSDate]()
    assert_ref_type[NSError]()
    assert_ref_type[NSArray]()
    assert_ref_type[NSMutableArray]()
    assert_ref_type[NSDictionary]()
    assert_ref_type[NSMutableDictionary]()
    assert_ref_type[NSSet]()
    assert_ref_type[NSMutableSet]()
    assert_ref_type[NSAttributedString]()
    assert_ref_type[NSMutableAttributedString]()
    assert_ref_type[NSURL]()
    assert_ref_type[NSURLComponents]()
    assert_ref_type[NSNotification]()
    assert_ref_type[NSNotificationCenter]()
    assert_ref_type[NSOperationQueue]()
    assert_ref_type[NSProcessInfo]()
    assert_ref_type[NSUserDefaults]()
    assert_ref_type[NSBundle]()
    assert_ref_type[NSLocale]()
    assert_ref_type[NSThread]()
    assert_ref_type[NSCoder]()
    assert_ref_type[NSKeyedArchiver]()
    assert_ref_type[NSKeyedUnarchiver]()
    assert_ref_type[NSItemProvider]()

    assert_equal(NSNotFound, Int.max)
    assert_equal(NSUTF8StringEncoding, 4)
    assert_equal(size_of[NSEdgeInsets](), 4 * size_of[CGFloat]())
    assert_equal(size_of[NSOperatingSystemVersion](), 3 * size_of[NSInteger]())
    assert_equal(NSRectEdge.MinY.value, 1)
    assert_equal(NSKeyValueObservingOptions.New.bits(), 1)
    assert_equal(NSKeyValueObservingOptions.Initial.bits(), 4)
    assert_equal(NSProcessInfoThermalState.Critical.value, 3)
    assert_equal(NSJSONWritingOptions.SortedKeys.bits(), 2)
    assert_equal(NSDecodingFailurePolicy.SetErrorAndReturn.value, 1)
    assert_equal(NSItemProviderRepresentationVisibility.All.value, 0)
    assert_equal(NSItemProviderFileOptions.OpenInPlace.bits(), 1)

    with AutoreleasePool():
        assert_true(NSKeyValueChangeNewKey() != 0)
        assert_true(NSLocalizedDescriptionKey() != 0)

        var obj = NSObject.new()
        assert_true(obj[].is_kind_of_class(require_class("NSObject")))
        assert_true(obj[].is_equal(obj.as_ptr()))
        _ = NSNull.null()

        var s = NSString.from_str("hello")
        assert_equal(s.length(), 5)
        var appended = s.string_by_appending(NSString.from_str(" world"))
        assert_equal(appended.to_string_utf8(), "hello world")
        assert_equal(expect(appended.substring_to_index(5)).to_string_utf8(), "hello")
        assert_false(Bool(appended.substring_to_index(99)))

        var n = NSNumber.new_u64(42)
        assert_equal(n[].unsigned_long_long_value(), 42)
        assert_true(NSNumber.new_bool(True)[].bool_value())
        assert_equal(NSNumber.new_f64(3.5)[].cgfloat_value(), 3.5)

        var r = NSRange(2, 7)
        var rv = NSValue.with_range(r)
        assert_true(rv[].get_range().value() == r)
        assert_false(Bool(rv[].get_rect()))

        var rect = NSRect(NSPoint(1.0, 2.0), NSSize(3.0, 4.0))
        var val = NSValue.with_rect(rect)
        assert_true(val[].get_rect().value() == rect)

        var data = NSData.with_bytes(List[UInt8]("rune".as_bytes()))
        assert_equal(data[].len(), 4)
        assert_true(data[].to_vec() == List[UInt8]("rune".as_bytes()))
        assert_true(NSData.with_bytes([])[].is_empty())

        var mut_arr = NSMutableArray.with_capacity(2)
        mut_arr[].add_object(n.as_ptr())
        assert_equal(mut_arr[].count(), 1)
        assert_true(Bool(mut_arr[].object_at_index(0)))
        assert_false(Bool(mut_arr[].object_at_index(1)))

        var key = NSString.from_str("answer")
        var dict = NSDictionary.from_pairs([key.as_objc_ptr()], [n.as_ptr()])
        assert_equal(dict[].count(), 1)
        assert_true(Bool(dict[].object_for_str_key(key)))

        assert_true(NSJSONSerialization.is_valid_json_object(dict.as_ptr()))
        var json = NSJSONSerialization.data_with_json_object(dict.as_ptr(), NSJSONWritingOptions.empty())
        assert_true(json.is_ok())
        assert_equal(String(unsafe_from_utf8=Span(json.ok.value()[].to_vec())), '{"answer":42}')

        var set = NSMutableSet.with_capacity(1)
        set[].add_object(n.as_ptr())
        assert_equal(set[].count(), 1)
        assert_true(set[].contains_object(n.as_ptr()))

        var attr = NSAttributedString.from_nsstring(s)
        assert_equal(attr[].length(), 5)
        assert_equal(attr[].string().to_string_utf8(), "hello")
        var mattr = NSMutableAttributedString.from_attributed_string(attr[])
        assert_equal(mattr[].length(), 5)

        var user_info = NSDictionary.from_pairs([NSLocalizedDescriptionKey()], [s.as_objc_ptr()])
        var err = NSError.with_domain_code_user_info(NSString.from_str("RuneTest"), -7, user_info.as_ptr())
        assert_equal(err[].code(), -7)
        assert_equal(err[].domain().to_string_utf8(), "RuneTest")
        assert_equal(err[].localized_description().to_string_utf8(), "hello")

        var url = expect(NSURL.with_string(NSString.from_str("https://example.com:8443/a/b.txt")))
        assert_false(url[].is_file_url())
        assert_equal(expect(url[].scheme()).to_string_utf8(), "https")
        assert_equal(expect(url[].host()).to_string_utf8(), "example.com")
        assert_equal(expect(url[].port())[].int_value(), 8443)
        assert_equal(expect(url[].path()).to_string_utf8(), "/a/b.txt")
        var comps = expect(NSURLComponents.with_string(NSString.from_str("https://example.com/")))
        var curl = expect(comps[].url())
        assert_equal(expect(curl[].host()).to_string_utf8(), "example.com")

        var file_url = NSURL.file_url_with_path_is_directory(NSString.from_str("/tmp"), True)
        assert_true(file_url[].is_file_url())

        var center = NSNotificationCenter.new()
        var note_name = NSString.from_str("RuneObjcTestNote")
        var hits = calloc(1, 8)
        var f: def(Int, Int) thin abi("C") -> None = note_hit
        var block = RcBlock.new(fn_addr(f), [hits])
        var token = center[].add_observer_for_name(note_name.copy(), 0, 0, block)
        center[].post_notification_name(note_name, 0, 0)
        assert_equal(peek[Int](hits), 1)
        center[].remove_observer(token.as_ptr())
        _ = block^
        free(hits)

        var info = NSProcessInfo.process_info()
        assert_false(info[].process_name().is_empty())
        assert_true(info[].system_uptime() >= 0.0)
        _ = info[].thermal_state()
        _ = info[].is_low_power_mode_enabled()
        _ = info[].operating_system_version()

        _ = NSUserDefaults.standard_user_defaults()
        _ = NSBundle.main_bundle()[].bundle_path()
        assert_false(NSLocale.preferred_languages()[].is_empty())
        assert_true(NSDate.now()[].time_interval_since_1970() > 0.0)
        _ = NSThread.is_main_thread()
        _ = NSOperationQueue.main_queue()

        var archiver = NSKeyedArchiver.new_requiring_secure_coding(True)
        assert_true(archiver[].requires_secure_coding())
        archiver[].finish_encoding()
        var archived = archiver[].encoded_data()
        assert_false(archived[].is_empty())
        var unarch = NSKeyedUnarchiver.for_reading_from_data(archived[])
        assert_true(unarch.is_ok())
        ref unarchiver = unarch.ok.value()
        unarchiver[].set_decoding_failure_policy(NSDecodingFailurePolicy.SetErrorAndReturn)
        assert_true(unarchiver[].decoding_failure_policy() == NSDecodingFailurePolicy.SetErrorAndReturn)
        unarchiver[].finish_decoding()

        var provider = NSItemProvider.new()
        provider[].set_suggested_name(NSString.from_str("demo.txt"))
        assert_equal(expect(provider[].suggested_name()).to_string_utf8(), "demo.txt")
        # Keep the owners of raw pointers used above alive to here (Mojo ASAP destruction).
        _ = n^
        _ = key^
        _ = dict^
        _ = s^
        _ = user_info^
        _ = center^
        _ = obj^


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
