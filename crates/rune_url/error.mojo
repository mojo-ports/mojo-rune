# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-url/src/error.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""URL parse and mutation errors.

Deviation: Rust returns `Err(ParseError::X)` values. Mojo raises `Error(name)` where the message
is the Rust variant name (`"InvalidPort"`), so callers can compare text. `ParseError` is kept as
an enum for the names and the Display text; `parse_error(e)` builds the raised value.
"""


enum ParseError(Copyable, ImplicitlyCopyable):
    case EmptyHost
    case IdnaError
    case InvalidPort
    case InvalidIpv4Address
    case InvalidIpv6Address
    case InvalidDomainCharacter
    case RelativeUrlWithoutBase
    case RelativeUrlWithCannotBeABaseBase
    case SetHostOnCannotBeABaseUrl
    case Overflow


def parse_error_name(e: ParseError) -> String:
    match e:
        case ParseError.EmptyHost:
            return "EmptyHost"
        case ParseError.IdnaError:
            return "IdnaError"
        case ParseError.InvalidPort:
            return "InvalidPort"
        case ParseError.InvalidIpv4Address:
            return "InvalidIpv4Address"
        case ParseError.InvalidIpv6Address:
            return "InvalidIpv6Address"
        case ParseError.InvalidDomainCharacter:
            return "InvalidDomainCharacter"
        case ParseError.RelativeUrlWithoutBase:
            return "RelativeUrlWithoutBase"
        case ParseError.RelativeUrlWithCannotBeABaseBase:
            return "RelativeUrlWithCannotBeABaseBase"
        case ParseError.SetHostOnCannotBeABaseUrl:
            return "SetHostOnCannotBeABaseUrl"
        case ParseError.Overflow:
            return "Overflow"


def parse_error_display(e: ParseError) -> String:
    """Rust `Display for ParseError`."""
    match e:
        case ParseError.EmptyHost:
            return "empty host"
        case ParseError.IdnaError:
            return "invalid international domain name"
        case ParseError.InvalidPort:
            return "invalid port number"
        case ParseError.InvalidIpv4Address:
            return "invalid IPv4 address"
        case ParseError.InvalidIpv6Address:
            return "invalid IPv6 address"
        case ParseError.InvalidDomainCharacter:
            return "invalid domain character"
        case ParseError.RelativeUrlWithoutBase:
            return "relative URL without a base"
        case ParseError.RelativeUrlWithCannotBeABaseBase:
            return "relative URL with a cannot-be-a-base base"
        case ParseError.SetHostOnCannotBeABaseUrl:
            return "a cannot-be-a-base URL doesn't have a host to set"
        case ParseError.Overflow:
            return "URL cannot overflow u32::MAX"


def parse_error(e: ParseError) -> Error:
    return Error(parse_error_name(e))
