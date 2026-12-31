# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shell/src/login_item/macos.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""macOS login-item primitives over `SMAppService` (ServiceManagement.framework, macOS 13+), via
rune_objc. Only the live Objective-C calls and the pure bundle-path helpers are here. The
status mapping, error classification and the dispatch that calls these are in login_item/mod.mojo,
which imports this file (this file must not import mod.mojo).

Deviations (step 121.2): the Rust `Option<PathBuf>` results are `Optional[String]`. The Rust
`NSError` is read as its `code` and `localizedDescription` (a `SmCall` value), since the port keeps no
`Retained` handles. The service object is autoreleased, so the caller runs these inside an
`AutoreleasePool`.
"""

from std.os.path import isfile

from rune_objc.cf.string import NSString
from rune_objc.runtime.dispatch import send, send_v
from rune_objc.runtime.mod import (
    NIL,
    addr_of,
    get_class,
    load_framework,
    ns_string_value,
    responds_to_selector,
)


comptime SERVICE_MANAGEMENT_PATH = "/System/Library/Frameworks/ServiceManagement.framework/ServiceManagement"
comptime LAUNCH_AGENTS_REL_DIR = "Contents/Library/LaunchAgents"


@fieldwise_init
struct SmCall(Copyable, Movable):
    """Outcome of `registerAndReturnError:` / `unregisterAndReturnError:`."""

    var ok: Bool
    var code: Int
    var description: String


def app_bundle_path(bundle_id: Optional[String], bundle_path: Optional[String]) -> Optional[String]:
    """The running `.app` bundle path when the bundle has an identifier and ends in `.app`."""
    if not bundle_id or not bundle_path:
        return None
    var id = bundle_id.value()
    var path = bundle_path.value()
    if id.byte_length() == 0 or not path.endswith(".app"):
        return None
    return Optional[String](path)


def agent_plist_path(bundle_path: String, plist_name: String) -> String:
    """`<bundle>/Contents/Library/LaunchAgents/<plist_name>`."""
    return bundle_path + "/" + LAUNCH_AGENTS_REL_DIR + "/" + plist_name


def plist_exists(path: String) -> Bool:
    return isfile(path)


def _sm_class() -> Int:
    # ServiceManagement is loaded on demand so SMAppService is registered before the lookup.
    load_framework(SERVICE_MANAGEMENT_PATH)
    return get_class("SMAppService")


def supports_target(plist_name: Optional[String]) -> Bool:
    """Whether `SMAppService` answers the selector for the requested target."""
    var cls = _sm_class()
    if cls == NIL:
        return False
    if plist_name:
        return responds_to_selector(cls, "agentServiceWithPlistName:")
    return responds_to_selector(cls, "mainAppService")


def supports_open_settings() -> Bool:
    var cls = _sm_class()
    if cls == NIL:
        return False
    return responds_to_selector(cls, "openSystemSettingsLoginItems")


def main_bundle_path() -> Optional[String]:
    """`NSBundle.mainBundle`'s `.app` path, when it has a bundle identifier."""
    var cls = get_class("NSBundle")
    if cls == NIL:
        return None
    var bundle = send[Int](cls, "mainBundle")
    if bundle == NIL:
        return None
    var bundle_id = ns_string_value(send[Int](bundle, "bundleIdentifier"))
    var path = ns_string_value(send[Int](bundle, "bundlePath"))
    return app_bundle_path(bundle_id, path)


def open_service(plist_name: Optional[String]) -> Int:
    """The autoreleased `SMAppService` for the target, or `NIL`."""
    var cls = _sm_class()
    if cls == NIL:
        return NIL
    if plist_name:
        var ns_name = NSString.from_str(plist_name.value())
        return send[Int](cls, "agentServiceWithPlistName:", ns_name.as_objc_ptr())
    return send[Int](cls, "mainAppService")


def service_status(service: Int) -> Int:
    """The raw `SMAppServiceStatus` (`NSInteger`)."""
    return send[Int](service, "status")


def _sm_call(ok: Bool, err: Int) -> SmCall:
    if ok:
        return SmCall(True, 0, String())
    if err == NIL:
        return SmCall(False, -1, String("unknown ServiceManagement error"))
    var code = send[Int](err, "code")
    var text = ns_string_value(send[Int](err, "localizedDescription"))
    var description = String("unknown ServiceManagement error")
    if text:
        description = text.value()
    return SmCall(False, code, description)


def register(service: Int) -> SmCall:
    var err = Int(0)
    var ok = send[Bool](service, "registerAndReturnError:", addr_of(err))
    return _sm_call(ok, err)


def unregister(service: Int) -> SmCall:
    var err = Int(0)
    var ok = send[Bool](service, "unregisterAndReturnError:", addr_of(err))
    return _sm_call(ok, err)


def open_settings():
    """`+[SMAppService openSystemSettingsLoginItems]`."""
    var cls = _sm_class()
    if cls != NIL:
        send_v(cls, "openSystemSettingsLoginItems")
