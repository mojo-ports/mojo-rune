# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shell/src/login_item.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Launch-at-login registration: status enum, options builder, validation, and the headless
in-memory backend.

Deviations (step 121.2): the process-wide `OnceLock<Mutex<BTreeMap>>` becomes an explicit
`LoginItemMemory` value that the caller passes in (Mojo 1.3 has no globals to hold it, and the code
is single-threaded). `headless()` is the `headless: Bool` parameter, and `crate::app::app_id()` is
the `ambient_app_id: Optional[String]` parameter. The macOS `SMAppService` backend is ported
(`_macos_*` below, primitives in login_item/macos.mojo); its `SmBackend` trait seam is replaced by
direct calls. Not ported (platform backends, not in the tree): the Windows registry backend, the
Linux XDG autostart and Background-portal backend, and `resolve_app_id` / `resolve_display_name`
(Windows and Linux only). Their calls fall to the non-desktop branch, which reports `Unsupported`.
Errors are raised as `Error` whose text is the Rust Display text.
"""

from std.collections import Dict
from std.sys import CompilationTarget

from rune_objc.retained import AutoreleasePool
from rune_objc.runtime.mod import NIL
from rune_shell.login_item.macos import (
    SmCall,
    agent_plist_path,
    main_bundle_path,
    open_service,
    open_settings as macos_open_settings,
    plist_exists,
    register,
    service_status,
    supports_open_settings,
    supports_target,
    unregister,
)


comptime MEMORY_ENV = "RUNE_LOGIN_ITEM"
comptime DEFAULT_MEMORY_KEY = "default"
comptime MACOS_AGENT_KEY_TAG = "macos-agent:"
comptime PLIST_SUFFIX = ".plist"


def _nul() -> String:
    var out = String()
    out.append(Codepoint(unsafe_unchecked_codepoint=UInt32(0)))
    return out


def _invalid(why: String) -> Error:
    return Error("invalid login item options: " + why)


def _unsupported(why: String) -> Error:
    return Error("login item unsupported: " + why)


enum LoginItemStatus(Copyable, ImplicitlyCopyable):
    case Enabled
    case Disabled
    case RequiresApproval
    case NotFound
    case Unsupported


def status_name(s: LoginItemStatus) -> String:
    match s:
        case LoginItemStatus.Enabled:
            return "Enabled"
        case LoginItemStatus.Disabled:
            return "Disabled"
        case LoginItemStatus.RequiresApproval:
            return "RequiresApproval"
        case LoginItemStatus.NotFound:
            return "NotFound"
        case LoginItemStatus.Unsupported:
            return "Unsupported"


def status_is_enabled(s: LoginItemStatus) -> Bool:
    match s:
        case LoginItemStatus.Enabled:
            return True
        case LoginItemStatus.Disabled:
            return False
        case LoginItemStatus.RequiresApproval:
            return False
        case LoginItemStatus.NotFound:
            return False
        case LoginItemStatus.Unsupported:
            return False


def status_is_supported(s: LoginItemStatus) -> Bool:
    match s:
        case LoginItemStatus.Unsupported:
            return False
        case LoginItemStatus.Enabled:
            return True
        case LoginItemStatus.Disabled:
            return True
        case LoginItemStatus.RequiresApproval:
            return True
        case LoginItemStatus.NotFound:
            return True


struct LoginItemOptions(Copyable, Movable):
    """Optional identity and launch arguments for a login item (LoginItemOptions)."""

    var app_id: Optional[String]
    var display_name: Optional[String]
    var args: List[String]
    var macos_agent_plist: Optional[String]

    def __init__(out self):
        self.app_id = None
        self.display_name = None
        self.args = List[String]()
        self.macos_agent_plist = None

    def app_id_set(var self, id: String) -> LoginItemOptions:
        self.app_id = Optional[String](id)
        return self^

    def display_name_set(var self, name: String) -> LoginItemOptions:
        self.display_name = Optional[String](name)
        return self^

    def arg(var self, arg: String) -> LoginItemOptions:
        self.args.append(arg)
        return self^

    def macos_agent_plist_set(var self, plist_name: String) -> LoginItemOptions:
        self.macos_agent_plist = Optional[String](plist_name)
        return self^


struct LoginItemMemory(Movable):
    """Headless backend: the per-key status map that `RUNE_LOGIN_ITEM=memory` selects."""

    var entries: Dict[String, LoginItemStatus]

    def __init__(out self):
        self.entries = Dict[String, LoginItemStatus]()


def _is_control(cp: UInt32) -> Bool:
    return cp < 0x20 or (cp >= 0x7F and cp <= 0x9F)


def _has_control(s: String) -> Bool:
    for ch in s.codepoints():
        if _is_control(ch.to_u32()):
            return True
    return False


def validate_app_id(id: String) raises -> String:
    var trimmed = String(id.strip())
    if trimmed.byte_length() == 0 or trimmed != id:
        raise _invalid("app id must be non-empty without leading or trailing whitespace")
    if id.startswith(".") or ".." in id or "/" in id or "\\" in id:
        raise _invalid("app id must not contain path separators or leading dots")
    if _has_control(id):
        raise _invalid("app id must not contain NUL or control characters")
    return String(id)


def validate_display_name(name: String) raises -> String:
    var trimmed = String(name.strip())
    if trimmed.byte_length() == 0:
        raise _invalid("display name must not be empty")
    if _has_control(name):
        raise _invalid("display name must not contain NUL or control characters")
    return String(name)


def validate_arg(arg: String) raises -> String:
    for ch in arg.codepoints():
        var v = ch.to_u32()
        if v == 0 or v == 10 or v == 13:
            raise _invalid("launch arguments must not contain NUL or newlines")
    return String(arg)


def validate_macos_agent_plist(name: String) raises -> String:
    var trimmed = String(name.strip())
    if trimmed.byte_length() == 0 or trimmed != name:
        raise _invalid(
            "macOS agent plist name must be non-empty without leading or trailing whitespace"
        )
    if name.startswith(".") or ".." in name or "/" in name or "\\" in name or ":" in name:
        raise _invalid(
            "macOS agent plist name must be a file name without path separators or leading dots"
        )
    if _has_control(name):
        raise _invalid("macOS agent plist name must not contain NUL or control characters")
    if not name.endswith(PLIST_SUFFIX) or name.byte_length() == PLIST_SUFFIX.byte_length():
        raise _invalid(
            'macOS agent plist name must end with ".plist" (for example "com.example.job.plist")'
        )
    return String(name)


def validate_explicit(options: LoginItemOptions) raises:
    if options.app_id:
        _ = validate_app_id(options.app_id.value())
    if options.display_name:
        _ = validate_display_name(options.display_name.value())
    if options.macos_agent_plist:
        _ = validate_macos_agent_plist(options.macos_agent_plist.value())
    for arg in options.args:
        _ = validate_arg(arg)


def memory_key(options: LoginItemOptions, ambient_app_id: Optional[String]) -> String:
    var base = String(DEFAULT_MEMORY_KEY)
    if options.app_id:
        base = options.app_id.value()
    elif ambient_app_id:
        base = ambient_app_id.value()
    if options.macos_agent_plist:
        return base + _nul() + MACOS_AGENT_KEY_TAG + options.macos_agent_plist.value()
    return base


# SMAppServiceStatus raw values (ServiceManagement.framework).
comptime SM_STATUS_NOT_REGISTERED = 0
comptime SM_STATUS_ENABLED = 1
comptime SM_STATUS_REQUIRES_APPROVAL = 2
comptime SM_STATUS_NOT_FOUND = 3
comptime SM_ERROR_OPERATION_NOT_PERMITTED = 1
"""`EPERM` / `kSMErrorLaunchDeniedByUser`: the code `SMAppService` reports when the person denies."""


def map_sm_status(raw: Int) -> LoginItemStatus:
    if raw == SM_STATUS_NOT_REGISTERED:
        return LoginItemStatus.Disabled
    if raw == SM_STATUS_ENABLED:
        return LoginItemStatus.Enabled
    if raw == SM_STATUS_REQUIRES_APPROVAL:
        return LoginItemStatus.RequiresApproval
    if raw == SM_STATUS_NOT_FOUND:
        return LoginItemStatus.NotFound
    return LoginItemStatus.Unsupported


def _same_status(a: LoginItemStatus, b: LoginItemStatus) -> Bool:
    return status_name(a) == status_name(b)


def classify_register_error(
    status_after: LoginItemStatus, code: Int, description: String
) raises -> LoginItemStatus:
    """A failed register: RequiresApproval counts as success (the person turned the item off in
    System Settings); an EPERM code is Denied; anything else is Failed."""
    if _same_status(status_after, LoginItemStatus.RequiresApproval):
        return LoginItemStatus.RequiresApproval
    if code == SM_ERROR_OPERATION_NOT_PERMITTED:
        raise Error("login item denied: " + description)
    raise Error("login item failed: " + description)


def classify_unregister_error(
    status_after: LoginItemStatus, description: String
) raises -> LoginItemStatus:
    """A failed unregister is success when the item is already Disabled (idempotent)."""
    if _same_status(status_after, LoginItemStatus.Disabled):
        return LoginItemStatus.Disabled
    raise Error("login item failed: " + description)


def _missing_plist(plist_name: String) -> Error:
    return Error(
        'login item failed: bundled macOS LaunchAgent plist "'
        + plist_name
        + '" was not found at Contents/Library/LaunchAgents/'
        + plist_name
    )


def _nil_service(plist_name: Optional[String]) -> Error:
    if plist_name:
        return Error(
            'login item failed: SMAppService.agentServiceWithPlistName: returned nil for "'
            + plist_name.value()
            + '"'
        )
    return Error("login item failed: SMAppService.mainAppService returned nil")


def _macos_status(plist_name: Optional[String]) -> LoginItemStatus:
    if not supports_target(plist_name):
        return LoginItemStatus.Unsupported
    var bundle = main_bundle_path()
    if not bundle:
        return LoginItemStatus.NotFound
    if plist_name and not plist_exists(agent_plist_path(bundle.value(), plist_name.value())):
        return LoginItemStatus.NotFound
    var result = LoginItemStatus.NotFound
    with AutoreleasePool():
        var service = open_service(plist_name)
        if service != NIL:
            result = map_sm_status(service_status(service))
    return result


def _macos_enable(plist_name: Optional[String]) raises -> LoginItemStatus:
    if not supports_target(plist_name):
        raise _unsupported("login items require macOS 13 or later")
    var bundle = main_bundle_path()
    if not bundle:
        raise _unsupported("the app isn't running from an .app bundle with a bundle identifier")
    if plist_name and not plist_exists(agent_plist_path(bundle.value(), plist_name.value())):
        raise _missing_plist(plist_name.value())
    var result = LoginItemStatus.Unsupported
    with AutoreleasePool():
        var service = open_service(plist_name)
        if service == NIL:
            raise _nil_service(plist_name)
        var res: SmCall = register(service)
        var after = map_sm_status(service_status(service))
        if res.ok:
            result = after
        else:
            result = classify_register_error(after, res.code, res.description)
    return result


def _macos_disable(plist_name: Optional[String]) raises -> LoginItemStatus:
    if not supports_target(plist_name):
        raise _unsupported("login items require macOS 13 or later")
    var bundle = main_bundle_path()
    if not bundle:
        raise _unsupported("the app isn't running from an .app bundle with a bundle identifier")
    if plist_name and not plist_exists(agent_plist_path(bundle.value(), plist_name.value())):
        raise _missing_plist(plist_name.value())
    var result = LoginItemStatus.Unsupported
    with AutoreleasePool():
        var service = open_service(plist_name)
        if service == NIL:
            raise _nil_service(plist_name)
        var res: SmCall = unregister(service)
        var after = map_sm_status(service_status(service))
        if res.ok:
            result = after
        else:
            result = classify_unregister_error(after, res.description)
    return result


def status_with(
    options: LoginItemOptions,
    headless: Bool,
    mut memory: LoginItemMemory,
    ambient_app_id: Optional[String],
) -> LoginItemStatus:
    try:
        validate_explicit(options)
    except:
        return LoginItemStatus.Disabled
    if headless:
        var key = memory_key(options, ambient_app_id)
        return memory.entries.get(key, LoginItemStatus.Disabled)
    comptime if CompilationTarget.is_macos():
        return _macos_status(options.macos_agent_plist)
    else:
        # Windows and Linux backends are not in the tree.
        return LoginItemStatus.Unsupported


def enable_with(
    options: LoginItemOptions,
    headless: Bool,
    mut memory: LoginItemMemory,
    ambient_app_id: Optional[String],
) raises -> LoginItemStatus:
    validate_explicit(options)
    if headless:
        memory.entries[memory_key(options, ambient_app_id)] = LoginItemStatus.Enabled
        return LoginItemStatus.Enabled
    comptime if CompilationTarget.is_macos():
        return _macos_enable(options.macos_agent_plist)
    else:
        raise _unsupported("this platform does not support login items")


def disable_with(
    options: LoginItemOptions,
    headless: Bool,
    mut memory: LoginItemMemory,
    ambient_app_id: Optional[String],
) raises -> LoginItemStatus:
    validate_explicit(options)
    if headless:
        memory.entries[memory_key(options, ambient_app_id)] = LoginItemStatus.Disabled
        return LoginItemStatus.Disabled
    comptime if CompilationTarget.is_macos():
        return _macos_disable(options.macos_agent_plist)
    else:
        raise _unsupported("this platform does not support login items")


def set_enabled_with(
    enabled: Bool,
    options: LoginItemOptions,
    headless: Bool,
    mut memory: LoginItemMemory,
    ambient_app_id: Optional[String],
) raises -> LoginItemStatus:
    if enabled:
        return enable_with(options, headless, memory, ambient_app_id)
    return disable_with(options, headless, memory, ambient_app_id)


def open_settings(headless: Bool) raises:
    if headless:
        return
    comptime if CompilationTarget.is_macos():
        if not supports_open_settings():
            raise _unsupported("opening login item settings requires macOS 13 or later")
        with AutoreleasePool():
            macos_open_settings()
    else:
        raise _unsupported("this platform does not support opening login item settings")
