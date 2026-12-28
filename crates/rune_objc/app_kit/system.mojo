# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/app_kit/system.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `app_kit/system.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.app_kit.enums import (NSApplicationActivationPolicy, NSHapticFeedbackPattern, NSHapticFeedbackPerformanceTime)
from rune_objc.cf.string import (NSString)
from rune_objc.foundation.collections import (NSArray)
from rune_objc.foundation.notifications import (NSNotificationCenter)
from rune_objc.foundation.url import (NSURL)
from rune_objc.macros import (borrowed, maybe_borrowed, maybe_ns_str)
from rune_objc.retained import (Retained)
from rune_objc.runtime.dispatch import (send, send_v)
from rune_objc.runtime.mod import (AnyObject, ObjcObject)
from rune_objc.sel import (require_class)


@fieldwise_init
struct NSRunningApplication(ObjcObject):
    """Upstream `NSRunningApplication` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def current_application() -> Retained[NSRunningApplication]:
        return borrowed[Self](send[Int](require_class("NSRunningApplication"), "currentApplication"), "+[NSRunningApplication currentApplication] returned NULL")

    @staticmethod
    def with_process_identifier(pid: Int32) -> Optional[Retained[NSRunningApplication]]:
        return maybe_borrowed[Self](send[Int](require_class("NSRunningApplication"), "runningApplicationWithProcessIdentifier:", pid))

    @staticmethod
    def with_bundle_identifier(bundle_identifier: NSString) -> Retained[NSArray]:
        var raw = send[Int](require_class("NSRunningApplication"), "runningApplicationsWithBundleIdentifier:", bundle_identifier.as_objc_ptr())
        return borrowed[NSArray](raw, "+[NSRunningApplication runningApplicationsWithBundleIdentifier:] returned NULL")

    def is_active(self) -> Bool:
        return send[Bool](self.ptr, "isActive")

    def is_terminated(self) -> Bool:
        return send[Bool](self.ptr, "isTerminated")

    def process_identifier(self) -> Int32:
        return send[Int32](self.ptr, "processIdentifier")

    def bundle_identifier(self) -> Optional[NSString]:
        return maybe_ns_str(send[Int](self.ptr, "bundleIdentifier"))

    def bundle_url(self) -> Optional[Retained[NSURL]]:
        return maybe_borrowed[NSURL](send[Int](self.ptr, "bundleURL"))

    def activation_policy(self) -> NSApplicationActivationPolicy:
        return send[NSApplicationActivationPolicy](self.ptr, "activationPolicy")


@fieldwise_init
struct NSWorkspace(ObjcObject):
    """Upstream `NSWorkspace` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def shared_workspace() -> Retained[NSWorkspace]:
        return borrowed[Self](send[Int](require_class("NSWorkspace"), "sharedWorkspace"), "+[NSWorkspace sharedWorkspace] returned NULL")

    def open_url(self, url: NSURL) -> Bool:
        return send[Bool](self.ptr, "openURL:", url.as_ptr())

    def open_url_with_configuration(self, url: NSURL, configuration: NSWorkspaceOpenConfiguration, completion_handler: Int):
        send_v(self.ptr, "openURL:configuration:completionHandler:", url.as_ptr(), configuration.as_ptr(), completion_handler)

    def open_urls_with_application(self, urls: NSArray, application_url: NSURL, configuration: NSWorkspaceOpenConfiguration, completion_handler: Int):
        send_v(self.ptr, "openURLs:withApplicationAtURL:configuration:completionHandler:", urls.as_ptr(), application_url.as_ptr(), configuration.as_ptr(), completion_handler)

    def open_application_at_url(self, application_url: NSURL, configuration: NSWorkspaceOpenConfiguration, completion_handler: Int):
        send_v(self.ptr, "openApplicationAtURL:configuration:completionHandler:", application_url.as_ptr(), configuration.as_ptr(), completion_handler)

    def activate_file_viewer_selecting_urls(self, urls: NSArray):
        send_v(self.ptr, "activateFileViewerSelectingURLs:", urls.as_ptr())

    def notification_center(self) -> Retained[NSNotificationCenter]:
        return borrowed[NSNotificationCenter](send[Int](self.ptr, "notificationCenter"), "NSWorkspace.notificationCenter returned NULL")

    def accessibility_display_should_increase_contrast(self) -> Bool:
        return send[Bool](self.ptr, "accessibilityDisplayShouldIncreaseContrast")

    def accessibility_display_should_reduce_motion(self) -> Bool:
        return send[Bool](self.ptr, "accessibilityDisplayShouldReduceMotion")

    def accessibility_display_should_reduce_transparency(self) -> Bool:
        return send[Bool](self.ptr, "accessibilityDisplayShouldReduceTransparency")


@fieldwise_init
struct NSWorkspaceOpenConfiguration(ObjcObject):
    """Upstream `NSWorkspaceOpenConfiguration` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def configuration() -> Retained[NSWorkspaceOpenConfiguration]:
        return borrowed[Self](send[Int](require_class("NSWorkspaceOpenConfiguration"), "configuration"), "+[NSWorkspaceOpenConfiguration configuration] returned NULL")

    def set_activates(self, activates: Bool):
        send_v(self.ptr, "setActivates:", activates)

    def set_creates_new_application_instance(self, creates_new: Bool):
        send_v(self.ptr, "setCreatesNewApplicationInstance:", creates_new)

    def set_arguments(self, arguments: NSArray):
        send_v(self.ptr, "setArguments:", arguments.as_ptr())


@fieldwise_init
struct NSHapticFeedbackManager(ObjcObject):
    """Upstream `NSHapticFeedbackManager` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def default_performer() -> Retained[AnyObject]:
        return borrowed[AnyObject](send[Int](require_class("NSHapticFeedbackManager"), "defaultPerformer"), "+[NSHapticFeedbackManager defaultPerformer] returned NULL")

    @staticmethod
    def perform(pattern: NSHapticFeedbackPattern, performance_time: NSHapticFeedbackPerformanceTime):
        var performer = NSHapticFeedbackManager.default_performer()
        send_v(performer.as_ptr(), "performFeedbackPattern:performanceTime:", pattern, performance_time)

