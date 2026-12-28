# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/app_kit/app.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `app_kit/app.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.app_kit.enums import (NSApplicationActivationPolicy, NSRequestUserAttentionType)
from rune_objc.app_kit.event import (NSAppearance, NSEvent)
from rune_objc.app_kit.flags import (NSApplicationPresentationOptions, NSEventMask)
from rune_objc.app_kit.image import (NSImage)
from rune_objc.app_kit.menu import (NSMenu)
from rune_objc.app_kit.view import (NSResponder)
from rune_objc.app_kit.window import (NSWindow)
from rune_objc.cf.string import (NSString)
from rune_objc.foundation.collections import (NSArray, NSDictionary)
from rune_objc.macros import (borrowed, maybe_borrowed, maybe_ns_str, opt_ns_str)
from rune_objc.retained import (Retained)
from rune_objc.runtime.dispatch import (send, send_v)
from rune_objc.runtime.mod import (AnyObject, ObjcObject)
from rune_objc.sel import (require_class)


@fieldwise_init
struct NSApplication(ObjcObject):
    """Upstream `NSApplication` (derefs to `NSResponder`: use `x.view[NSResponder]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def shared_application() -> Retained[NSApplication]:
        return borrowed[Self](send[Int](require_class("NSApplication"), "sharedApplication"), "+[NSApplication sharedApplication] returned NULL")

    def activation_policy(self) -> NSApplicationActivationPolicy:
        return send[NSApplicationActivationPolicy](self.ptr, "activationPolicy")

    def set_activation_policy(self, policy: NSApplicationActivationPolicy) -> Bool:
        return send[Bool](self.ptr, "setActivationPolicy:", policy)

    def presentation_options(self) -> NSApplicationPresentationOptions:
        return send[NSApplicationPresentationOptions](self.ptr, "presentationOptions")

    def set_presentation_options(self, options: NSApplicationPresentationOptions):
        send_v(self.ptr, "setPresentationOptions:", options)

    def is_active(self) -> Bool:
        return send[Bool](self.ptr, "isActive")

    def is_hidden(self) -> Bool:
        return send[Bool](self.ptr, "isHidden")

    def activate_ignoring_other_apps(self, ignore_other_apps: Bool):
        send_v(self.ptr, "activateIgnoringOtherApps:", ignore_other_apps)

    def hide(self, sender: Int):
        send_v(self.ptr, "hide:", sender)

    def hide_other_applications(self, sender: Int):
        send_v(self.ptr, "hideOtherApplications:", sender)

    def unhide(self, sender: Int):
        send_v(self.ptr, "unhide:", sender)

    def finish_launching(self):
        send_v(self.ptr, "finishLaunching")

    def run(self):
        send_v(self.ptr, "run")

    def stop(self, sender: Int):
        send_v(self.ptr, "stop:", sender)

    def terminate(self, sender: Int):
        send_v(self.ptr, "terminate:", sender)

    def reply_to_application_should_terminate(self, should_terminate: Bool):
        send_v(self.ptr, "replyToApplicationShouldTerminate:", should_terminate)

    def key_window(self) -> Optional[Retained[NSWindow]]:
        return maybe_borrowed[NSWindow](send[Int](self.ptr, "keyWindow"))

    def main_window(self) -> Optional[Retained[NSWindow]]:
        return maybe_borrowed[NSWindow](send[Int](self.ptr, "mainWindow"))

    def windows(self) -> Retained[NSArray]:
        return borrowed[NSArray](send[Int](self.ptr, "windows"), "NSApplication.windows returned NULL")

    def current_event(self) -> Optional[Retained[NSEvent]]:
        return maybe_borrowed[NSEvent](send[Int](self.ptr, "currentEvent"))

    def post_event(self, event: NSEvent, at_start: Bool):
        send_v(self.ptr, "postEvent:atStart:", event.as_ptr(), at_start)

    def next_event_matching_mask(self, mask: NSEventMask, expiration: Int, mode: NSString, dequeue: Bool) -> Optional[Retained[NSEvent]]:
        return maybe_borrowed[NSEvent](send[Int](self.ptr, "nextEventMatchingMask:untilDate:inMode:dequeue:", mask, expiration, mode.as_objc_ptr(), dequeue))

    def send_event(self, event: NSEvent):
        send_v(self.ptr, "sendEvent:", event.as_ptr())

    def update_windows(self):
        send_v(self.ptr, "updateWindows")

    def main_menu(self) -> Optional[Retained[NSMenu]]:
        return maybe_borrowed[NSMenu](send[Int](self.ptr, "mainMenu"))

    def set_main_menu(self, menu: Int):
        send_v(self.ptr, "setMainMenu:", menu)

    def set_services_menu(self, menu: Int):
        send_v(self.ptr, "setServicesMenu:", menu)

    def set_windows_menu(self, menu: Int):
        send_v(self.ptr, "setWindowsMenu:", menu)

    def set_help_menu(self, menu: Int):
        send_v(self.ptr, "setHelpMenu:", menu)

    def dock_tile(self) -> Retained[NSDockTile]:
        return borrowed[NSDockTile](send[Int](self.ptr, "dockTile"), "NSApplication.dockTile returned NULL")

    def delegate(self) -> Optional[Retained[AnyObject]]:
        return maybe_borrowed[AnyObject](send[Int](self.ptr, "delegate"))

    def set_delegate(self, delegate: Int):
        send_v(self.ptr, "setDelegate:", delegate)

    def appearance(self) -> Optional[Retained[NSAppearance]]:
        return maybe_borrowed[NSAppearance](send[Int](self.ptr, "appearance"))

    def set_appearance(self, appearance: Int):
        send_v(self.ptr, "setAppearance:", appearance)

    def effective_appearance(self) -> Retained[NSAppearance]:
        return borrowed[NSAppearance](send[Int](self.ptr, "effectiveAppearance"), "NSApplication.effectiveAppearance returned NULL")

    def request_user_attention(self, request_type: NSRequestUserAttentionType) -> Int:
        return send[Int](self.ptr, "requestUserAttention:", request_type)

    def cancel_user_attention_request(self, request: Int):
        send_v(self.ptr, "cancelUserAttentionRequest:", request)

    def order_front_standard_about_panel_with_options(self, options: NSDictionary):
        send_v(self.ptr, "orderFrontStandardAboutPanelWithOptions:", options.as_ptr())

    def application_icon_image(self) -> Optional[Retained[NSImage]]:
        return maybe_borrowed[NSImage](send[Int](self.ptr, "applicationIconImage"))

    def set_application_icon_image(self, image: Int):
        send_v(self.ptr, "setApplicationIconImage:", image)

    def next_responder(self) -> Optional[Retained[NSResponder]]:
        """Forwarded to `NSResponder` (upstream `Deref`)."""
        return self.view[NSResponder]().next_responder()

    def accepts_first_responder(self) -> Bool:
        """Forwarded to `NSResponder` (upstream `Deref`)."""
        return self.view[NSResponder]().accepts_first_responder()


@fieldwise_init
struct NSDockTile(ObjcObject):
    """Upstream `NSDockTile` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    def badge_label(self) -> Optional[NSString]:
        return maybe_ns_str(send[Int](self.ptr, "badgeLabel"))

    def set_badge_label(self, label: Optional[NSString]):
        send_v(self.ptr, "setBadgeLabel:", opt_ns_str(label))

    def display(self):
        send_v(self.ptr, "display")

