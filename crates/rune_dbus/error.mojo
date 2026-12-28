# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-dbus/src/error.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Unified D-Bus error names, FDO constants, and the server-side MethodError record.

Deviations from Rust:
- Rust `enum Error { Io, TimedOut, Cancelled, Protocol, MethodError }` becomes raised Mojo `Error`
  values carrying the Rust Display text. Only the Protocol form is produced by the wire codec.
  The Io, TimedOut and Cancelled variants belong to the socket transport (connection, auth,
  server), which is ported separately in this crate's transport files.
- Rust `Cow<'static, str>` names become `String`.
- Rust `Error::MethodError { name, message }` becomes `MethodErrorInfo` (returned by
  `Message.into_method_error`)."""

comptime REQUEST_NAME_ALLOW_REPLACEMENT: UInt32 = 1 << 0
comptime REQUEST_NAME_REPLACE_EXISTING: UInt32 = 1 << 1
comptime REQUEST_NAME_DO_NOT_QUEUE: UInt32 = 1 << 2

comptime REQUEST_NAME_REPLY_PRIMARY_OWNER: UInt32 = 1
comptime REQUEST_NAME_REPLY_IN_QUEUE: UInt32 = 2
comptime REQUEST_NAME_REPLY_EXISTS: UInt32 = 3
comptime REQUEST_NAME_REPLY_ALREADY_OWNER: UInt32 = 4

comptime RELEASE_NAME_REPLY_RELEASED: UInt32 = 1
comptime RELEASE_NAME_REPLY_NON_EXISTENT: UInt32 = 2
comptime RELEASE_NAME_REPLY_NOT_OWNER: UInt32 = 3

comptime ERR_FAILED = "org.freedesktop.DBus.Error.Failed"
comptime ERR_INVALID_ARGS = "org.freedesktop.DBus.Error.InvalidArgs"
comptime ERR_UNKNOWN_OBJECT = "org.freedesktop.DBus.Error.UnknownObject"
comptime ERR_UNKNOWN_INTERFACE = "org.freedesktop.DBus.Error.UnknownInterface"
comptime ERR_UNKNOWN_METHOD = "org.freedesktop.DBus.Error.UnknownMethod"
comptime ERR_UNKNOWN_PROPERTY = "org.freedesktop.DBus.Error.UnknownProperty"
comptime ERR_PROPERTY_READ_ONLY = "org.freedesktop.DBus.Error.PropertyReadOnly"
comptime ERR_NOT_SUPPORTED = "org.freedesktop.DBus.Error.NotSupported"
comptime ERR_SERVICE_UNKNOWN = "org.freedesktop.DBus.Error.ServiceUnknown"
comptime ERR_NAME_HAS_NO_OWNER = "org.freedesktop.DBus.Error.NameHasNoOwner"
comptime ERR_ACCESS_DENIED = "org.freedesktop.DBus.Error.AccessDenied"
comptime ERR_LIMITS_EXCEEDED = "org.freedesktop.DBus.Error.LimitsExceeded"


def is_unavailable_error_name(name: String) -> Bool:
    """True for standard D-Bus and XDG portal names meaning a service, object, interface,
    method, or property is unavailable."""
    return (
        name == "org.freedesktop.DBus.Error.ServiceUnknown"
        or name == "org.freedesktop.DBus.Error.NameHasNoOwner"
        or name == "org.freedesktop.DBus.Error.UnknownObject"
        or name == "org.freedesktop.DBus.Error.UnknownInterface"
        or name == "org.freedesktop.DBus.Error.UnknownMethod"
        or name == "org.freedesktop.DBus.Error.UnknownProperty"
        or name == "org.freedesktop.DBus.Error.NotSupported"
        or name == "org.freedesktop.DBus.Error.Spawn.ServiceNotFound"
        or name == "org.freedesktop.DBus.Error.Spawn.ExecFailed"
        or name == "org.freedesktop.DBus.Error.AccessDenied"
        or name == "org.freedesktop.portal.Error.NotFound"
    )


struct MethodErrorInfo(Copyable):
    """A D-Bus ERROR reply: wire error name plus optional first string argument."""

    var name: String
    var message: String
    var has_message: Bool

    def __init__(out self, name: String, message: String, has_message: Bool):
        self.name = name
        self.message = message
        self.has_message = has_message

    def error_name(self) -> String:
        return self.name.copy()

    def is_service_unavailable(self) -> Bool:
        return is_unavailable_error_name(self.name)

    def display(self) -> String:
        if self.has_message and len(self.message) > 0:
            return self.name + ": " + self.message
        return self.name.copy()


struct MethodError(Copyable):
    """Error returned by object-server handlers to emit an ERROR reply (Rust `MethodError`)."""

    var name: String
    var message: String

    def __init__(out self, name: String, message: String):
        self.name = name
        self.message = message

    @staticmethod
    def failed(msg: String) -> MethodError:
        return MethodError(ERR_FAILED, msg)

    @staticmethod
    def invalid_args(msg: String) -> MethodError:
        return MethodError(ERR_INVALID_ARGS, msg)

    @staticmethod
    def unknown_object(msg: String) -> MethodError:
        return MethodError(ERR_UNKNOWN_OBJECT, msg)

    @staticmethod
    def unknown_interface(msg: String) -> MethodError:
        return MethodError(ERR_UNKNOWN_INTERFACE, msg)

    @staticmethod
    def unknown_method(msg: String) -> MethodError:
        return MethodError(ERR_UNKNOWN_METHOD, msg)

    @staticmethod
    def unknown_property(msg: String) -> MethodError:
        return MethodError(ERR_UNKNOWN_PROPERTY, msg)

    @staticmethod
    def property_read_only(msg: String) -> MethodError:
        return MethodError(ERR_PROPERTY_READ_ONLY, msg)

    @staticmethod
    def not_supported(msg: String) -> MethodError:
        return MethodError(ERR_NOT_SUPPORTED, msg)

    @staticmethod
    def limits_exceeded(msg: String) -> MethodError:
        return MethodError(ERR_LIMITS_EXCEEDED, msg)

    def display(self) -> String:
        if len(self.message) == 0:
            return self.name.copy()
        return self.name + ": " + self.message
