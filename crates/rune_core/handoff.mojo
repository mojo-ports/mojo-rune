# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/handoff.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Portable update-handoff helpers and native POSIX atomic readiness receipts.

Ported: env_key, parse_handoff_fd, without_relaunch_drops, strip_pca_compat_layers,
is_inside_install_dir (POSIX paths only), ReadyReceipt JSON, file name and atomic file writes.
Startup environment scrubbing and the descriptor handshake remain outside this value-level port;
browser and Windows filesystem receipt paths are not implemented here.
"""
from std.ffi import external_call
from std.os import getenv
from rune_core.fs import write_atomic_nosync
from rune_core.strutil import split_any, to_ascii_lower


def ready_dir_env() -> String:
    """`RUNE_READY_DIR`: the readiness receipt directory variable."""
    return String("RUNE_READY_DIR")


def canonical_env_prefix() -> String:
    """`RUNE_UPDATE`: canonical prefix for update-handoff variables."""
    return String("RUNE_UPDATE")


def relaunch_drops() -> List[String]:
    """Flags an app started again never carries over, each with its value."""
    var out = List[String]()
    out.append(String("--window-script"))
    out.append(String("--inspect-socket"))
    return out^


def _is_whitespace(cp: Int) -> Bool:
    return (
        cp == 0x20
        or (cp >= 0x09 and cp <= 0x0D)
        or cp == 0x85
        or cp == 0xA0
        or cp == 0x1680
        or (cp >= 0x2000 and cp <= 0x200A)
        or cp == 0x2028
        or cp == 0x2029
        or cp == 0x202F
        or cp == 0x205F
        or cp == 0x3000
    )


def _utf8_width(cp: Int) -> Int:
    if cp <= 0x7F:
        return 1
    if cp <= 0x7FF:
        return 2
    if cp <= 0xFFFF:
        return 3
    return 4


def split_whitespace(s: String) -> List[String]:
    """Rust `split_whitespace`, preserving each original UTF-8 byte sequence."""
    var out = List[String]()
    var start = 0
    var offset = 0
    for c in s.codepoints():
        var cp = Int(c.to_u32())
        var width = _utf8_width(cp)
        if _is_whitespace(cp):
            if offset > start:
                out.append(String(s[byte=start:offset]))
            start = offset + width
        offset += width
    if offset > start:
        out.append(String(s[byte=start:offset]))
    return out^


def _trim_end_underscores(s: String) -> String:
    var bs = s.as_bytes()
    var hi = len(bs)
    while hi > 0 and bs[hi - 1] == 95:
        hi -= 1
    return String(s[byte=0:hi])


def env_key(prefix: String, suffix: String) -> String:
    """`<prefix>_<suffix>` with trailing underscores on the prefix collapsed to one."""
    return _trim_end_underscores(prefix) + "_" + suffix


def parse_handoff_fd(raw: Optional[String]) -> Optional[Int]:
    """Parses a handoff fd (Rust `i32` parse, then keeps only fd >= 3)."""
    if not raw:
        return None
    var s = raw.value()
    var bs = s.as_bytes()
    var i = 0
    var neg = False
    if len(bs) > 0 and (bs[0] == 43 or bs[0] == 45):
        neg = bs[0] == 45
        i = 1
    if i >= len(bs) or len(bs) - i > 10:
        return None
    var value = 0
    while i < len(bs):
        var b = bs[i]
        if b < 48 or b > 57:
            return None
        value = value * 10 + Int(b - 48)
        i += 1
    if neg:
        value = -value
    if value < -2147483648 or value > 2147483647:
        return None
    if value < 3:
        return None
    return Optional[Int](value)


def _starts_with(s: String, prefix: String) -> Bool:
    var sb = s.as_bytes()
    var pb = prefix.as_bytes()
    if len(pb) > len(sb):
        return False
    for i in range(len(pb)):
        if sb[i] != pb[i]:
            return False
    return True


def without_relaunch_drops(args: List[String]) -> List[String]:
    """`args` without each relaunch-drop flag and its value (`--flag VALUE` or `--flag=VALUE`)."""
    var drops = relaunch_drops()
    var out = List[String]()
    var i = 0
    while i < len(args):
        var a = args[i]
        var is_flag = False
        var is_eq = False
        for f in drops:
            if a == f:
                is_flag = True
            if _starts_with(a, f + "=") and len(a.as_bytes()) > len(f.as_bytes()):
                is_eq = True
        if is_flag:
            i += 2
            continue
        if a == "--inspect-background" or is_eq:
            i += 1
            continue
        out.append(a)
        i += 1
    return out^


def strip_pca_compat_layers(layers: String) -> Optional[String]:
    """Drops `DetectorsAppHealth` and `Installer` from a `__COMPAT_LAYER` value.

    None when neither was present; Some("") when only those were present; else the kept layers.
    """
    var parts = split_whitespace(layers)
    var total = len(parts)
    var kept = List[String]()
    for p in parts:
        if p != "DetectorsAppHealth" and p != "Installer":
            kept.append(p)
    if len(kept) == total:
        return None
    var joined = String("")
    for i in range(len(kept)):
        if i > 0:
            joined += " "
        joined += kept[i]
    return Optional[String](joined)


struct NormComp(Copyable, Movable):
    """A normalized POSIX path component: kind 0 = root, 1 = parent (`..`), 2 = normal name."""
    var kind: Int
    var text: String

    def __init__(out self, kind: Int, text: String):
        self.kind = kind
        self.text = text


def _normalize_components(path: String) -> List[NormComp]:
    """Component list of a POSIX path with `.` dropped and `..` folded where possible."""
    var out = List[NormComp]()
    var pb = path.as_bytes()
    if len(pb) > 0 and pb[0] == 47:
        out.append(NormComp(0, String("")))
    for seg in split_any(path, "/"):
        if seg == "" or seg == ".":
            continue
        if seg == "..":
            if len(out) > 0 and out[len(out) - 1].kind == 2:
                _ = out.pop()
            elif len(out) > 0 and out[len(out) - 1].kind == 0:
                pass
            else:
                out.append(NormComp(1, String("")))
            continue
        out.append(NormComp(2, to_ascii_lower(seg)))
    return out^


def is_inside_install_dir(candidate: String, install_dir: String) -> Bool:
    """True when `candidate` is `install_dir` or a component-wise descendant (case-insensitive).

    POSIX form only; the Windows prefix and `\\\\?\\` cases of the Rust original are not ported.
    """
    var base = _normalize_components(install_dir)
    if len(base) == 0:
        return False
    var target = _normalize_components(candidate)
    if len(target) < len(base):
        return False
    for i in range(len(base)):
        if target[i].kind != base[i].kind or target[i].text != base[i].text:
            return False
    return True


def _hex4(b: UInt8) -> String:
    var digits = "0123456789abcdef"
    var out = String("\\u00")
    out += chr(Int(digits.as_bytes()[Int(b >> 4)]))
    out += chr(Int(digits.as_bytes()[Int(b & 15)]))
    return out


def write_json_str(s: String) -> String:
    """`s` as an RFC 8259 JSON string literal, preserving all unescaped UTF-8 bytes."""
    var out = String("\"")
    var bs = s.as_bytes()
    var start = 0
    for i in range(len(bs)):
        var b = bs[i]
        var escaped = String("")
        if b == 34:
            escaped = "\\\""
        elif b == 92:
            escaped = "\\\\"
        elif b == 8:
            escaped = "\\b"
        elif b == 12:
            escaped = "\\f"
        elif b == 10:
            escaped = "\\n"
        elif b == 13:
            escaped = "\\r"
        elif b == 9:
            escaped = "\\t"
        elif b < 32:
            escaped = _hex4(b)
        if escaped != "":
            if start < i:
                out += String(s[byte=start:i])
            out += escaped
            start = i + 1
    if start < len(bs):
        out += String(s[byte=start:len(bs)])
    out += "\""
    return out


struct ReadyReceipt(Copyable, Movable):
    """One-line JSON readiness receipt written into `$RUNE_READY_DIR/<bundle_id>.<pid>`."""
    var pid: Int
    var bundle_id: String
    var ready_ms: Int
    var rune_version: String

    def __init__(out self, pid: Int, bundle_id: String, ready_ms: Int, rune_version: String):
        self.pid = pid
        self.bundle_id = bundle_id
        self.ready_ms = ready_ms
        self.rune_version = rune_version

    def to_json(self, source: Optional[String]) -> String:
        """Single-line JSON object without trailing newline; adds `source` when given."""
        var out = String('{"pid":') + String(self.pid) + ',"bundle_id":'
        out += write_json_str(self.bundle_id)
        out += ',"ready_ms":' + String(self.ready_ms) + ',"rune":'
        out += write_json_str(self.rune_version)
        if source:
            out += ',"source":' + write_json_str(source.value())
        out += "}"
        return out

    def file_name(self) -> String:
        """`<bundle_id>.<pid>` with `/` and `\\` in the bundle id replaced by `_`."""
        var safe = String("")
        var bs = self.bundle_id.as_bytes()
        var start = 0
        for i in range(len(bs)):
            var b = bs[i]
            if b == 47 or b == 92:
                if start < i:
                    safe += String(self.bundle_id[byte=start:i])
                safe += "_"
                start = i + 1
        if start < len(bs):
            safe += String(self.bundle_id[byte=start:len(bs)])
        return safe + "." + String(self.pid)

    def write_in(self, dir: Optional[String]) raises -> Optional[String]:
        """Atomically writes this receipt to `<dir>/<bundle_id>.<pid>`, or None for no directory."""
        return self.write_in_with_source(dir, None)

    def write_in_with_source(self, dir: Optional[String], source: Optional[String]) raises -> Optional[String]:
        """Like `write_in`, adding the optional source field to the JSON object."""
        if not dir or dir.value() == "":
            return None
        var root = dir.value()
        for b in root.as_bytes():
            if b == 0:
                raise Error("readiness directory contains NUL")
        _create_ready_dir_all(root)
        var path = root
        if not path.endswith("/"):
            path += "/"
        path += self.file_name()
        for b in path.as_bytes():
            if b == 0:
                raise Error("readiness path contains NUL")
        var json = self.to_json(source) + "\n"
        var bytes = List[UInt8]()
        for b in json.as_bytes():
            bytes.append(b)
        write_atomic_nosync(path, bytes)
        return Optional[String](path)

    def write_from_env(self) raises -> Optional[String]:
        """Writes under `RUNE_READY_DIR` read at call time; None if it is unset or empty."""
        var dir = getenv(ready_dir_env(), "")
        if dir == "":
            return None
        return self.write_in(Optional[String](dir))


def _create_ready_dir_all(path: String):
    """Creates missing receipt directories with the upstream 0700 mode."""
    var bs = path.as_bytes()
    var prefix = String("")
    var start = 0
    if len(bs) > 0 and bs[0] == 47:
        prefix = "/"
        start = 1
    var i = start
    while i <= len(bs):
        if i == len(bs) or bs[i] == 47:
            if i > start:
                var component = String(path[byte=start:i])
                if prefix == "" or prefix.endswith("/"):
                    prefix += component
                else:
                    prefix += "/" + component
                var c_path = prefix + String("\0")
                _ = external_call["mkdir", Int32, Int, Int32](
                    Int(c_path.unsafe_ptr()), Int32(0o700)
                )
                _ = c_path.byte_length()
            start = i + 1
        i += 1


# Deferred (needs process globals, libc fds, atomics and env scrubbing): enter_main,
# enter_if_not_yet(_with_legacy), signal_ready, is_update_warmed, take/peek_prev_pid,
# ready_dir_cached/resolve_ready_dir, secure_handoff_fds, read_go_token, write_ready_byte,
# Windows image-base warm.
