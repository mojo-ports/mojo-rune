# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/foundation/system.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`NSProcessInfo`, `NSUserDefaults`, `NSBundle`, `NSLocale`, `NSDate`, `NSThread`."""

from rune_objc.cf.string import NSString
from rune_objc.foundation.collections import NSArray, NSDictionary
from rune_objc.foundation.types import NSOperatingSystemVersion, NSProcessInfoThermalState, NSTimeInterval
from rune_objc.foundation.url import NSURL
from rune_objc.macros import alloc, borrowed, maybe_borrowed, maybe_ns_str, ns_str, opt_ns_str, responds_to
from rune_objc.retained import Retained
from rune_objc.runtime.dispatch import send, send_v
from rune_objc.runtime.mod import AnyObject, ObjcObject
from rune_objc.sel import require_class


@fieldwise_init
struct NSProcessInfo(ObjcObject):
    """Upstream `NSProcessInfo` (derefs to `NSObject`: `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def process_info() -> Retained[NSProcessInfo]:
        return borrowed[NSProcessInfo](send[Int](require_class("NSProcessInfo"), "processInfo"), "+[NSProcessInfo processInfo]")

    def process_name(self) -> NSString:
        return ns_str(send[Int](self.ptr, "processName"), "NSProcessInfo.processName")

    def process_identifier(self) -> Int32:
        return send[Int32](self.ptr, "processIdentifier")

    def operating_system_version_string(self) -> NSString:
        return ns_str(send[Int](self.ptr, "operatingSystemVersionString"), "NSProcessInfo.operatingSystemVersionString")

    def operating_system_version(self) -> NSOperatingSystemVersion:
        return send[NSOperatingSystemVersion](self.ptr, "operatingSystemVersion")

    def system_uptime(self) -> NSTimeInterval:
        return send[Float64](self.ptr, "systemUptime")

    def thermal_state(self) -> NSProcessInfoThermalState:
        if not responds_to(self.ptr, "thermalState"):
            return NSProcessInfoThermalState.Nominal
        return NSProcessInfoThermalState(send[Int](self.ptr, "thermalState"))

    def is_low_power_mode_enabled(self) -> Bool:
        if not responds_to(self.ptr, "isLowPowerModeEnabled"):
            return False
        return send[Bool](self.ptr, "isLowPowerModeEnabled")

    def environment(self) -> Retained[NSDictionary]:
        return borrowed[NSDictionary](send[Int](self.ptr, "environment"), "NSProcessInfo.environment")

    def arguments(self) -> Retained[NSArray]:
        return borrowed[NSArray](send[Int](self.ptr, "arguments"), "NSProcessInfo.arguments")

    def processor_count(self) -> UInt:
        return send[UInt](self.ptr, "processorCount")

    def active_processor_count(self) -> UInt:
        return send[UInt](self.ptr, "activeProcessorCount")

    def physical_memory(self) -> UInt64:
        return send[UInt64](self.ptr, "physicalMemory")

    def host_name(self) -> NSString:
        return ns_str(send[Int](self.ptr, "hostName"), "NSProcessInfo.hostName")


@fieldwise_init
struct NSUserDefaults(ObjcObject):
    """Upstream `NSUserDefaults` (derefs to `NSObject`: `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def standard_user_defaults() -> Retained[NSUserDefaults]:
        return borrowed[NSUserDefaults](send[Int](require_class("NSUserDefaults"), "standardUserDefaults"), "+[NSUserDefaults standardUserDefaults]")

    @staticmethod
    def with_suite_name(suite_name: Optional[NSString]) -> Optional[Retained[NSUserDefaults]]:
        return Retained[NSUserDefaults].from_retained(send[Int](alloc("NSUserDefaults"), "initWithSuiteName:", opt_ns_str(suite_name)))

    def object_for_key(self, key: NSString) -> Optional[Retained[AnyObject]]:
        return maybe_borrowed[AnyObject](send[Int](self.ptr, "objectForKey:", key.as_objc_ptr()))

    def string_for_key(self, key: NSString) -> Optional[NSString]:
        return maybe_ns_str(send[Int](self.ptr, "stringForKey:", key.as_objc_ptr()))

    def bool_for_key(self, key: NSString) -> Bool:
        return send[Bool](self.ptr, "boolForKey:", key.as_objc_ptr())

    def integer_for_key(self, key: NSString) -> Int:
        return send[Int](self.ptr, "integerForKey:", key.as_objc_ptr())

    def double_for_key(self, key: NSString) -> Float64:
        return send[Float64](self.ptr, "doubleForKey:", key.as_objc_ptr())

    def array_for_key(self, key: NSString) -> Optional[Retained[NSArray]]:
        return maybe_borrowed[NSArray](send[Int](self.ptr, "arrayForKey:", key.as_objc_ptr()))

    def dictionary_for_key(self, key: NSString) -> Optional[Retained[NSDictionary]]:
        return maybe_borrowed[NSDictionary](send[Int](self.ptr, "dictionaryForKey:", key.as_objc_ptr()))

    def set_object_for_key(self, value: Int, key: NSString):
        send_v(self.ptr, "setObject:forKey:", value, key.as_objc_ptr())

    def set_bool_for_key(self, value: Bool, key: NSString):
        send_v(self.ptr, "setBool:forKey:", value, key.as_objc_ptr())

    def set_integer_for_key(self, value: Int, key: NSString):
        send_v(self.ptr, "setInteger:forKey:", value, key.as_objc_ptr())

    def set_double_for_key(self, value: Float64, key: NSString):
        send_v(self.ptr, "setDouble:forKey:", value, key.as_objc_ptr())

    def remove_object_for_key(self, key: NSString):
        send_v(self.ptr, "removeObjectForKey:", key.as_objc_ptr())

    def register_defaults(self, registration_dictionary: NSDictionary):
        send_v(self.ptr, "registerDefaults:", registration_dictionary.ptr)


@fieldwise_init
struct NSBundle(ObjcObject):
    """Upstream `NSBundle` (derefs to `NSObject`: `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def main_bundle() -> Retained[NSBundle]:
        return borrowed[NSBundle](send[Int](require_class("NSBundle"), "mainBundle"), "+[NSBundle mainBundle]")

    def bundle_identifier(self) -> Optional[NSString]:
        return maybe_ns_str(send[Int](self.ptr, "bundleIdentifier"))

    def bundle_path(self) -> NSString:
        return ns_str(send[Int](self.ptr, "bundlePath"), "NSBundle.bundlePath")

    def resource_path(self) -> Optional[NSString]:
        return maybe_ns_str(send[Int](self.ptr, "resourcePath"))

    def bundle_url(self) -> Retained[NSURL]:
        return borrowed[NSURL](send[Int](self.ptr, "bundleURL"), "NSBundle.bundleURL")

    def resource_url(self) -> Optional[Retained[NSURL]]:
        return maybe_borrowed[NSURL](send[Int](self.ptr, "resourceURL"))

    def info_dictionary(self) -> Optional[Retained[NSDictionary]]:
        return maybe_borrowed[NSDictionary](send[Int](self.ptr, "infoDictionary"))

    def object_for_info_dictionary_key(self, key: NSString) -> Optional[Retained[AnyObject]]:
        return maybe_borrowed[AnyObject](send[Int](self.ptr, "objectForInfoDictionaryKey:", key.as_objc_ptr()))


@fieldwise_init
struct NSLocale(ObjcObject):
    """Upstream `NSLocale` (derefs to `NSObject`: `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def preferred_languages() -> Retained[NSArray]:
        return borrowed[NSArray](send[Int](require_class("NSLocale"), "preferredLanguages"), "+[NSLocale preferredLanguages]")

    @staticmethod
    def current_locale() -> Retained[NSLocale]:
        return borrowed[NSLocale](send[Int](require_class("NSLocale"), "currentLocale"), "+[NSLocale currentLocale]")

    @staticmethod
    def autoupdating_current_locale() -> Retained[NSLocale]:
        return borrowed[NSLocale](send[Int](require_class("NSLocale"), "autoupdatingCurrentLocale"), "+[NSLocale autoupdatingCurrentLocale]")

    def locale_identifier(self) -> NSString:
        return ns_str(send[Int](self.ptr, "localeIdentifier"), "NSLocale.localeIdentifier")


@fieldwise_init
struct NSDate(ObjcObject):
    """Upstream `NSDate` (derefs to `NSObject`: `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def now() -> Retained[NSDate]:
        return borrowed[NSDate](send[Int](require_class("NSDate"), "date"), "+[NSDate date]")

    @staticmethod
    def with_time_interval_since_now(seconds: NSTimeInterval) -> Retained[NSDate]:
        return borrowed[NSDate](send[Int](require_class("NSDate"), "dateWithTimeIntervalSinceNow:", seconds), "+[NSDate dateWithTimeIntervalSinceNow:]")

    @staticmethod
    def with_time_interval_since_1970(seconds: NSTimeInterval) -> Retained[NSDate]:
        return borrowed[NSDate](send[Int](require_class("NSDate"), "dateWithTimeIntervalSince1970:", seconds), "+[NSDate dateWithTimeIntervalSince1970:]")

    @staticmethod
    def distant_future() -> Retained[NSDate]:
        return borrowed[NSDate](send[Int](require_class("NSDate"), "distantFuture"), "+[NSDate distantFuture]")

    @staticmethod
    def distant_past() -> Retained[NSDate]:
        return borrowed[NSDate](send[Int](require_class("NSDate"), "distantPast"), "+[NSDate distantPast]")

    def time_interval_since_1970(self) -> NSTimeInterval:
        return send[Float64](self.ptr, "timeIntervalSince1970")

    def time_interval_since_now(self) -> NSTimeInterval:
        return send[Float64](self.ptr, "timeIntervalSinceNow")

    def time_interval_since_reference_date(self) -> NSTimeInterval:
        return send[Float64](self.ptr, "timeIntervalSinceReferenceDate")


@fieldwise_init
struct NSThread(ObjcObject):
    """Upstream `NSThread` (derefs to `NSObject`: `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def is_main_thread() -> Bool:
        return send[Bool](require_class("NSThread"), "isMainThread")

    @staticmethod
    def main_thread() -> Retained[NSThread]:
        return borrowed[NSThread](send[Int](require_class("NSThread"), "mainThread"), "+[NSThread mainThread]")

    @staticmethod
    def current_thread() -> Retained[NSThread]:
        return borrowed[NSThread](send[Int](require_class("NSThread"), "currentThread"), "+[NSThread currentThread]")
