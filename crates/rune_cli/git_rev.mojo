# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/git_rev.rs (pure URL, SHA and revision-resolution helpers)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Git revision and upstream repository helpers shared by `build.rs` and `rune new`.

Ported so far: SHA validation, remote URL canonicalization, `ls-remote` parsing, `resolve_git_rev`,
git config parsing (`parse_git_config` and its helpers), `[url]` rewrite detection, git layout probing
(`open_git_layout`) and ref resolution (`resolve_ref`, without watch paths).

Deviations from Rust:
- `Option<T>` results are `Optional[T]`; `&str` arguments are `String`.
- `resolve_git_rev` and `resolve_git_rev_with_local` take the lookup results as `Optional[String]`
  instead of closures (Mojo 1.3 has no closures). Callers must compute a lookup only when the Rust
  precedence would reach it, so the network call stays lazy.
- ASCII whitespace is trimmed (Rust `str::trim` is Unicode-aware); the inputs are ASCII in practice.
"""

from std.ffi import external_call
from std.memory import Pointer
from std.os import getenv
from std.os.path import exists, isdir, isfile, realpath
from std.pathlib import Path
from rune_unix.err import IS_MACOS
from rune_unix.fd import read as fd_read


struct RepoParts(Copyable, Equatable, ImplicitlyCopyable, Movable):
    """Rust `(host, path)` tuple from `parse_git_repo_parts`."""

    var host: String
    var path: String

    def __init__(out self, var host: String, var path: String):
        self.host = host^
        self.path = path^

    def __eq__(self, other: Self) -> Bool:
        return self.host == other.host and self.path == other.path


def _is_ascii_space(b: UInt8) -> Bool:
    return b == 32 or b == 9 or b == 10 or b == 13 or b == 11 or b == 12


def _trim(s: String) -> String:
    """ASCII whitespace trim of both ends."""
    var bytes = s.as_bytes()
    var start = 0
    var end = len(bytes)
    while start < end and _is_ascii_space(bytes[start]):
        start += 1
    while end > start and _is_ascii_space(bytes[end - 1]):
        end -= 1
    return String(s[byte=start:end])


def _trim_char(s: String, ch: UInt8) -> String:
    """Strips `ch` from both ends (Rust `trim_matches(char)`)."""
    var bytes = s.as_bytes()
    var start = 0
    var end = len(bytes)
    while start < end and bytes[start] == ch:
        start += 1
    while end > start and bytes[end - 1] == ch:
        end -= 1
    return String(s[byte=start:end])


def _ascii_lower(s: String) -> String:
    return String(s.lower())


def _is_hex(b: UInt8) -> Bool:
    return (b >= 48 and b <= 57) or (b >= 65 and b <= 70) or (b >= 97 and b <= 102)


def is_valid_git_sha(sha: String) -> Bool:
    """Rust `is_valid_git_sha`: 7 to 40 hex characters."""
    var n = len(sha.as_bytes())
    if n < 7 or n > 40:
        return False
    for b in sha.as_bytes():
        if not _is_hex(b):
            return False
    return True


def _is_git_oid(sha: String) -> Bool:
    """Full 40 or 64 character hex object ID."""
    var n = len(sha.as_bytes())
    if n != 40 and n != 64:
        return False
    for b in sha.as_bytes():
        if not _is_hex(b):
            return False
    return True


def is_git_rev_sha(sha: String) -> Bool:
    """Rust `is_git_rev_sha`: a short SHA or a full object ID."""
    return is_valid_git_sha(sha) or _is_git_oid(sha)


def strip_repo_path(path: String) -> String:
    """Rust `strip_repo_path`: trims, drops slashes at both ends and a trailing `.git` (any case)."""
    var s = _trim_char(_trim(path), 47)
    var bytes = s.as_bytes()
    var n = len(bytes)
    if n >= 4 and _ascii_lower(String(s[byte=n - 4 : n])) == ".git":
        var head = String(s[byte=0 : n - 4])
        s = head^
    return _trim_char(s, 47)


def _is_scheme_byte(b: UInt8) -> Bool:
    return (
        (b >= 48 and b <= 57)
        or (b >= 65 and b <= 90)
        or (b >= 97 and b <= 122)
        or b == 43
        or b == 45
        or b == 46
    )


def _find_sub(s: String, sub: String) -> Int:
    """Byte index of the first `sub` in `s`, or -1."""
    var found = s.find(sub)
    if found:
        return found.value()
    return -1


def _rsplit_at_last(s: String, ch: UInt8) -> Optional[Int]:
    var bytes = s.as_bytes()
    var i = len(bytes) - 1
    while i >= 0:
        if bytes[i] == ch:
            return i
        i -= 1
    return None


def parse_git_repo_parts(url: String) -> Optional[RepoParts]:
    """Rust `parse_git_repo_parts`: `(host, path)` of an https, ssh or SCP-style remote.

    Returns None for empty input, `file://` URLs and local paths.
    """
    var trimmed = _trim(url)
    if len(trimmed.as_bytes()) == 0:
        return None

    var sep = _find_sub(trimmed, "://")
    if sep >= 0:
        var scheme = String(trimmed[byte=0:sep])
        var rest = String(trimmed[byte=sep + 3 :])
        if len(scheme.as_bytes()) == 0:
            return None
        for b in scheme.as_bytes():
            if not _is_scheme_byte(b):
                return None
        if _ascii_lower(scheme) == "file":
            return None
        var slash = _find_sub(rest, "/")
        if slash < 0:
            return None
        var authority = String(rest[byte=0:slash])
        var path = String(rest[byte=slash + 1 :])
        var host_port = authority
        var at = _rsplit_at_last(authority, 64)
        if at:
            host_port = String(authority[byte=at.value() + 1 :])
        var colon = _find_sub(host_port, ":")
        var host = _trim(host_port if colon < 0 else String(host_port[byte=0:colon]))
        var norm_path = strip_repo_path(path)
        if len(host.as_bytes()) == 0 or len(norm_path.as_bytes()) == 0:
            return None
        return RepoParts(host, norm_path)

    # SCP-like syntax: `[user@]host:owner/repo[.git]`; single-letter drive prefixes are skipped.
    var colon = _find_sub(trimmed, ":")
    if colon < 0:
        return None
    var host_part = String(trimmed[byte=0:colon])
    var path = String(trimmed[byte=colon + 1 :])
    if len(host_part.as_bytes()) <= 1:
        return None
    for b in host_part.as_bytes():
        if b == 47 or b == 92:
            return None
    var host_raw = host_part
    var at = _rsplit_at_last(host_part, 64)
    if at:
        host_raw = String(host_part[byte=at.value() + 1 :])
    var host = _trim(host_raw)
    var norm_path = strip_repo_path(path)
    if len(host.as_bytes()) == 0 or len(norm_path.as_bytes()) == 0:
        return None
    return RepoParts(host, norm_path)


def canonical_git_repo(url: String) -> Optional[RepoParts]:
    """Rust `canonical_git_repo`: lowercase `(host, path)`, or None when not a remote URL."""
    var parts = parse_git_repo_parts(url)
    if not parts:
        return None
    var p = parts.value().copy()
    return RepoParts(_ascii_lower(p.host), _ascii_lower(p.path))


def is_upstream_rune_url(url: String) -> Bool:
    """Rust `is_upstream_rune_url`: true for github.com/anomalyco/rune in any accepted spelling."""
    var parts = parse_git_repo_parts(url)
    if not parts:
        return False
    var p = parts.value().copy()
    return _ascii_lower(p.host) == "github.com" and _ascii_lower(p.path) == "anomalyco/rune"


def same_repo_url(a: String, b: String) -> Bool:
    """Rust `same_repo_url`: same host and path ignoring case, else same stripped text."""
    var pa = parse_git_repo_parts(a)
    var pb = parse_git_repo_parts(b)
    if pa and pb:
        var x = pa.value().copy()
        var y = pb.value().copy()
        return _ascii_lower(x.host) == _ascii_lower(y.host) and _ascii_lower(x.path) == _ascii_lower(y.path)
    return _ascii_lower(strip_repo_path(a)) == _ascii_lower(strip_repo_path(b))


def parse_ls_remote_rev(stdout: String, branch: String) -> Optional[String]:
    """Rust `parse_ls_remote_rev`: the SHA of `refs/heads/<branch>` in `git ls-remote` output."""
    for raw_line in stdout.split("\n"):
        var fields = List[String]()
        for field in String(raw_line).split():
            fields.append(String(field))
        if len(fields) < 2:
            continue
        var sha = fields[0]
        var ref_name = fields[1]
        var prefix = "refs/heads/"
        if len(ref_name.as_bytes()) > prefix.byte_length() and ref_name.startswith(prefix):
            if String(ref_name[byte=prefix.byte_length() :]) == branch and is_valid_git_sha(sha):
                return sha^
    return None


def resolve_git_rev(
    explicit_rev: Optional[String],
    target_url: String,
    default_repo_url: String,
    default_rev: String,
    remote_dev: Optional[String],
) -> Optional[String]:
    """Rust `resolve_git_rev`: `resolve_git_rev_with_local` with no local upstream checkout."""
    return resolve_git_rev_with_local(
        explicit_rev, target_url, default_repo_url, default_rev, None, remote_dev
    )


def resolve_git_rev_with_local(
    explicit_rev: Optional[String],
    target_url: String,
    default_repo_url: String,
    default_rev: String,
    local_upstream: Optional[String],
    remote_dev: Optional[String],
) -> Optional[String]:
    """Rust `resolve_git_rev_with_local`: precedence explicit, default rev, local upstream, remote dev.

    Callers pass `local_upstream` and `remote_dev` only when the Rust closures would run; the
    values are used as given (an empty or blank one is ignored, as in Rust).
    """
    if explicit_rev:
        var rev = _trim(explicit_rev.value())
        if len(rev.as_bytes()) > 0:
            return rev
    if same_repo_url(target_url, default_repo_url):
        if len(default_rev.as_bytes()) > 0:
            return default_rev
        if local_upstream:
            var local = _trim(local_upstream.value())
            if len(local.as_bytes()) > 0:
                return local
    return remote_dev


def _find_byte(s: String, ch: UInt8, start: Int) -> Int:
    """Index of the first `ch` at or after `start`, or -1."""
    var bytes = s.as_bytes()
    var i = start
    while i < len(bytes):
        if bytes[i] == ch:
            return i
        i += 1
    return -1


def _find_first_of2(s: String, a: UInt8, b: UInt8) -> Int:
    """Index of the first `a` or `b`, or -1."""
    var bytes = s.as_bytes()
    var i = 0
    while i < len(bytes):
        if bytes[i] == a or bytes[i] == b:
            return i
        i += 1
    return -1


def _ltrim_sp(s: String) -> String:
    """Rust `trim_start_matches([' ', '\\t'])`."""
    var bytes = s.as_bytes()
    var start = 0
    while start < len(bytes) and (bytes[start] == 32 or bytes[start] == 9):
        start += 1
    return String(s[byte=start:])


def _bytes_to_string(bytes: List[UInt8]) -> String:
    return String(unsafe_from_utf8=Span(bytes))


def _is_alnum_byte(b: UInt8) -> Bool:
    return (b >= 48 and b <= 57) or (b >= 65 and b <= 90) or (b >= 97 and b <= 122)


def _is_config_name(s: String) -> Bool:
    """Every byte is ASCII alphanumeric or '-'."""
    for b in s.as_bytes():
        if not (_is_alnum_byte(b) or b == 45):
            return False
    return True


def _read_opt(path: String) -> Optional[String]:
    """Rust `fs::read_to_string(path).ok()`: None when the path is missing or unreadable."""
    if not exists(path):
        return None
    try:
        return Path(path).read_text()
    except:
        return None


def _strip_cr(s: String) -> String:
    """Drops one trailing `\\r` (Rust `str::lines` line endings)."""
    var n = len(s.as_bytes())
    if n > 0 and s.as_bytes()[n - 1] == 13:
        return String(s[byte=0 : n - 1])
    return s


def _strip_bom(text: String) -> String:
    if text.startswith("\ufeff"):
        return String(text[byte=3:])
    return text


def _is_git_bool_true(v: String) -> Bool:
    """Rust `is_git_bool_true`: non-empty and not false/no/off/0 (ASCII case-insensitive)."""
    if len(v.as_bytes()) == 0:
        return False
    var lower = _ascii_lower(v)
    return lower != "false" and lower != "no" and lower != "off" and lower != "0"


struct GitLayout(Copyable, ImplicitlyCopyable, Movable):
    """Rust `GitLayout`: the per-worktree `git_dir` and the shared `common_dir`."""

    var git_dir: String
    var common_dir: String

    def __init__(out self, var git_dir: String, var common_dir: String):
        self.git_dir = git_dir^
        self.common_dir = common_dir^


comptime PROBE_FOUND = 0
comptime PROBE_NOT_REPO = 1
comptime PROBE_FALLBACK = 2


struct GitLayoutProbe(Copyable, ImplicitlyCopyable, Movable):
    """Rust `GitLayoutProbe`: `kind` is PROBE_FOUND (with `layout`), PROBE_NOT_REPO or PROBE_FALLBACK."""

    var kind: Int
    var layout: GitLayout

    def __init__(out self, kind: Int, var layout: GitLayout):
        self.kind = kind
        self.layout = layout^


struct ParsedGitConfig(Copyable, Movable):
    """Rust `ParsedGitConfig`: the keys the helpers above care about."""

    var remote_names: List[String]
    var remote_urls: List[String]
    var worktree_config: Bool
    var has_non_files_ref_storage: Bool
    var saw_extensions: Bool
    var is_bare: Bool

    def __init__(out self):
        self.remote_names = List[String]()
        self.remote_urls = List[String]()
        self.worktree_config = False
        self.has_non_files_ref_storage = False
        self.saw_extensions = False
        self.is_bare = False


comptime SECTION_OTHER = 0
comptime SECTION_CORE = 1
comptime SECTION_REMOTE = 2
comptime SECTION_EXTENSIONS = 3


struct ConfigSection(Copyable, ImplicitlyCopyable, Movable):
    """Rust `ConfigSection`: `kind` is one of the SECTION_* constants; `remote` holds the remote name."""

    var kind: Int
    var remote: String

    def __init__(out self, kind: Int, var remote: String):
        self.kind = kind
        self.remote = remote^


def resolve_gitdir_file(ancestor: String, dot_git: String) -> Optional[String]:
    """Rust `resolve_gitdir_file`: a `.git` file's `gitdir:` target when it is an existing directory."""
    var raw_opt = _read_opt(dot_git)
    if not raw_opt:
        return None
    var trimmed = _trim(raw_opt.value())
    if not trimmed.startswith("gitdir:"):
        return None
    var rel = _trim(String(trimmed[byte=7:]))
    if len(rel.as_bytes()) == 0:
        return None
    var resolved = rel
    if not rel.startswith("/"):
        resolved = ancestor + "/" + rel
    if isdir(resolved):
        return resolved
    return None


def _env_is_set(name: String) -> Bool:
    """Approximates Rust `env::var_os(k).is_some()`: an empty value counts as unset, since Mojo's
    `getenv` cannot tell the two apart."""
    return len(getenv(name, "").as_bytes()) > 0


def _git_fallback_env_set() -> Bool:
    for k in [
        "GIT_DIR", "GIT_COMMON_DIR", "GIT_WORK_TREE", "GIT_CONFIG_GLOBAL",
        "GIT_CONFIG_SYSTEM", "GIT_CONFIG_PARAMETERS", "GIT_CONFIG_COUNT", "GIT_CONFIG_NOSYSTEM",
    ]:
        if _env_is_set(k):
            return True
    return False


def _parent_dir(path: String) -> String:
    """Parent of an absolute path; "/" for a top-level entry."""
    var bytes = path.as_bytes()
    var i = len(bytes) - 1
    while i > 0 and bytes[i] != 47:
        i -= 1
    if i == 0:
        return "/"
    return String(path[byte=0:i])


def _has_dotdot(path: String) -> Bool:
    for seg in path.split("/"):
        if String(seg) == "..":
            return True
    return False


def open_git_layout(dir: String) -> GitLayoutProbe:
    """Rust `open_git_layout`: finds `.git` (directory or file) upward from `dir`, then reads `commondir`.

    Deviations: a relative `dir` returns PROBE_FALLBACK (Mojo 1.3 std has no cwd helper here, so the
    Rust `current_dir().join` step is not ported); `..` components go through `realpath` (Rust
    `canonicalize`).
    """
    if not isdir(dir):
        return GitLayoutProbe(PROBE_NOT_REPO, GitLayout("", ""))
    if _git_fallback_env_set():
        return GitLayoutProbe(PROBE_FALLBACK, GitLayout("", ""))
    if not dir.startswith("/"):
        return GitLayoutProbe(PROBE_FALLBACK, GitLayout("", ""))
    var start = dir
    if _has_dotdot(dir):
        try:
            start = realpath(dir)
        except:
            return GitLayoutProbe(PROBE_FALLBACK, GitLayout("", ""))

    var found = String("")
    var anc = start
    while True:
        var dot_git = anc + "/.git"
        if isdir(dot_git):
            found = dot_git
            break
        if isfile(dot_git):
            var resolved = resolve_gitdir_file(anc, dot_git)
            if not resolved:
                return GitLayoutProbe(PROBE_FALLBACK, GitLayout("", ""))
            found = resolved.value()
            break
        if isfile(anc + "/HEAD") and isdir(anc + "/objects"):
            return GitLayoutProbe(PROBE_FALLBACK, GitLayout("", ""))
        if anc == "/":
            break
        anc = _parent_dir(anc)
    if len(found.as_bytes()) == 0:
        return GitLayoutProbe(PROBE_NOT_REPO, GitLayout("", ""))

    var git_dir = found
    var common_dir = git_dir
    var commondir_path = git_dir + "/commondir"
    if exists(commondir_path):
        var raw_opt = _read_opt(commondir_path)
        if not raw_opt:
            return GitLayoutProbe(PROBE_FALLBACK, GitLayout("", ""))
        var rel = _trim(raw_opt.value())
        if len(rel.as_bytes()) == 0:
            return GitLayoutProbe(PROBE_FALLBACK, GitLayout("", ""))
        common_dir = rel if rel.startswith("/") else git_dir + "/" + rel

    if (
        not isfile(git_dir + "/HEAD")
        or not isdir(common_dir)
        or isdir(git_dir + "/reftable")
        or isdir(common_dir + "/reftable")
    ):
        return GitLayoutProbe(PROBE_FALLBACK, GitLayout("", ""))
    return GitLayoutProbe(PROBE_FOUND, GitLayout(git_dir, common_dir))


def is_safe_git_ref_name(name: String) -> Bool:
    """Rust `is_safe_git_ref_name`: relative, no `\\`, `:` or NUL, no empty, `.` or `..` segments."""
    var bytes = name.as_bytes()
    if len(bytes) == 0 or bytes[0] == 47:
        return False
    for b in bytes:
        if b == 92 or b == 58 or b == 0:
            return False
    for seg in name.split("/"):
        var s = String(seg)
        if len(s.as_bytes()) == 0 or s == "." or s == "..":
            return False
    return True


def is_per_worktree_ref(r: String) -> Bool:
    """Rust `is_per_worktree_ref`: non-`refs/` names and bisect, worktree and rewritten refs."""
    return (
        not r.startswith("refs/")
        or r.startswith("refs/bisect/")
        or r.startswith("refs/worktree/")
        or r.startswith("refs/rewritten/")
    )


def lookup_packed_ref(packed: String, ref_name: String) -> Optional[String]:
    """Rust `lookup_packed_ref`: the lowercase SHA of `ref_name` in a packed-refs text."""
    for raw_line in packed.split("\n"):
        var line = _trim(String(raw_line))
        if len(line.as_bytes()) == 0 or line.startswith("#") or line.startswith("^"):
            continue
        var sp = _find_byte(line, 32, 0)
        if sp < 0:
            continue
        var sha = String(line[byte=0:sp])
        var name = _trim(String(line[byte=sp + 1 :]))
        if name == ref_name and _is_git_oid(sha):
            return _ascii_lower(sha)
    return None


struct PackedRefsCache(Copyable, ImplicitlyCopyable, Movable):
    """Rust `packed: &mut Option<Option<String>>`: packed-refs is read at most once per resolution."""

    var loaded: Bool
    var text: String

    def __init__(out self):
        self.loaded = False
        self.text = ""


def resolve_ref(layout: GitLayout, start_ref: String, mut packed: PackedRefsCache) -> Optional[String]:
    """Rust `resolve_ref` without the watch-path bookkeeping: follows `ref:` symrefs up to 8 levels."""
    if not is_safe_git_ref_name(start_ref):
        return None
    var current = start_ref
    for _ in range(8):
        var per_worktree = is_per_worktree_ref(current)
        var base = layout.git_dir if per_worktree else layout.common_dir
        var raw_opt = _read_opt(base + "/" + current)
        if raw_opt:
            var trimmed = _trim(raw_opt.value())
            if _is_git_oid(trimmed):
                return _ascii_lower(trimmed)
            if not trimmed.startswith("ref:"):
                return None
            var next = _trim(String(trimmed[byte=4:]))
            if not next.startswith("refs/") or not is_safe_git_ref_name(next):
                return None
            current = next
            continue
        if not per_worktree:
            if not packed.loaded:
                packed.loaded = True
                var text_opt = _read_opt(layout.common_dir + "/packed-refs")
                packed.text = text_opt.value() if text_opt else String("")
            return lookup_packed_ref(packed.text, current)
        return None
    return None


def parse_config_section(line: String) -> Optional[ConfigSection]:
    """Rust `parse_config_section` for one line that starts with `[`."""
    var bytes = line.as_bytes()
    var n = len(bytes)
    if n == 0 or bytes[0] != 91:
        return None
    var name_end = 1
    while name_end < n and (_is_alnum_byte(bytes[name_end]) or bytes[name_end] == 45):
        name_end += 1
    if name_end == 1 or name_end >= n:
        return None
    var name = String(line[byte=1:name_end])
    var sub_ok = False
    var subsection = String("")
    var tail_start: Int
    var first = bytes[name_end]
    if first == 93:
        tail_start = name_end + 1
    elif first == 46:
        var close = _find_byte(line, 93, name_end + 1)
        if close < 0:
            return None
        var sub = String(line[byte=name_end + 1 : close])
        if len(sub.as_bytes()) == 0 or _find_byte(sub, 34, 0) >= 0 or _find_byte(sub, 92, 0) >= 0:
            return None
        subsection = _ascii_lower(sub)
        sub_ok = True
        tail_start = close + 1
    elif first == 32 or first == 9:
        var j = name_end
        while j < n and (bytes[j] == 32 or bytes[j] == 9):
            j += 1
        if j >= n or bytes[j] != 34:
            return None
        j += 1
        var sub_bytes = List[UInt8]()
        var escaped = False
        var close = -1
        while j < n:
            var b = bytes[j]
            if escaped:
                sub_bytes.append(b)
                escaped = False
            elif b == 92:
                escaped = True
            elif b == 34:
                close = j
                break
            else:
                sub_bytes.append(b)
            j += 1
        if close < 0 or close + 1 >= n or bytes[close + 1] != 93:
            return None
        subsection = _bytes_to_string(sub_bytes)
        sub_ok = True
        tail_start = close + 2
    else:
        return None

    var tail_i = tail_start
    while tail_i < n and (bytes[tail_i] == 32 or bytes[tail_i] == 9):
        tail_i += 1
    if tail_i < n and bytes[tail_i] != 35 and bytes[tail_i] != 59:
        return None

    var lname = _ascii_lower(name)
    if lname == "include" or lname == "includeif" or lname == "url":
        return None
    if lname == "core" and not sub_ok:
        return ConfigSection(SECTION_CORE, "")
    if lname == "extensions" and not sub_ok:
        return ConfigSection(SECTION_EXTENSIONS, "")
    if lname == "remote" and sub_ok and len(subsection.as_bytes()) > 0:
        return ConfigSection(SECTION_REMOTE, subsection)
    return ConfigSection(SECTION_OTHER, "")


def parse_config_value(raw: String) -> Optional[String]:
    """Rust `parse_config_value`: quotes, `\\` escapes (`\\`, `"`, n, t, b), `#`/`;` comments, trailing trim."""
    var bytes = raw.as_bytes()
    var n = len(bytes)
    var out = List[UInt8]()
    var in_quotes = False
    var escaped = False
    var last_non_ws = 0
    var i = 0
    while i < n and (bytes[i] == 32 or bytes[i] == 9):
        i += 1
    while i < n:
        var ch = bytes[i]
        i += 1
        if escaped:
            var dec: UInt8
            if ch == 92 or ch == 34:
                dec = ch
            elif ch == 110:
                dec = 10
            elif ch == 116:
                dec = 9
            elif ch == 98:
                dec = 8
            else:
                return None
            out.append(dec)
            last_non_ws = len(out)
            escaped = False
        elif ch == 92:
            escaped = True
        elif ch == 34:
            in_quotes = not in_quotes
        elif not in_quotes and (ch == 35 or ch == 59):
            break
        else:
            out.append(ch)
            var ws = ch == 32 or ch == 9 or ch == 10 or ch == 12 or ch == 13
            if in_quotes or not ws:
                last_non_ws = len(out)
    if escaped or in_quotes:
        return None
    while len(out) > last_non_ws:
        _ = out.pop()
    return _bytes_to_string(out)


def parse_git_config(text: String) -> Optional[ParsedGitConfig]:
    """Rust `parse_git_config`: `[core] bare`, `[remote "x"] url`, `[extensions]` keys; None on a syntax error."""
    var out = ParsedGitConfig()
    var section = ConfigSection(SECTION_OTHER, "")
    for raw_line in _strip_bom(text).split("\n"):
        var line = _ltrim_sp(_strip_cr(String(raw_line)))
        if len(line.as_bytes()) == 0 or line.startswith("#") or line.startswith(";"):
            continue
        if line.startswith("["):
            var parsed = parse_config_section(line)
            if not parsed:
                return None
            section = parsed.value()
            if section.kind == SECTION_EXTENSIONS:
                out.saw_extensions = True
            continue
        var key: String
        var value: String
        var eq = _find_byte(line, 61, 0)
        if eq >= 0:
            key = _trim(String(line[byte=0:eq]))
            var v = parse_config_value(String(line[byte=eq + 1 :]))
            if not v:
                return None
            value = v.value()
        else:
            var cut = _find_first_of2(line, 35, 59)
            var head = line if cut < 0 else String(line[byte=0:cut])
            key = _trim(head)
            value = "true"
        if len(key.as_bytes()) == 0 or not _is_config_name(key):
            return None
        var lkey = _ascii_lower(key)
        if section.kind == SECTION_CORE and lkey == "bare":
            out.is_bare = _is_git_bool_true(value)
        elif section.kind == SECTION_REMOTE and lkey == "url":
            var seen = False
            for existing in out.remote_names:
                if existing == section.remote:
                    seen = True
            if not seen:
                out.remote_names.append(section.remote)
                out.remote_urls.append(value)
        elif section.kind == SECTION_EXTENSIONS and lkey == "refstorage":
            out.has_non_files_ref_storage = _ascii_lower(value) != "files"
        elif section.kind == SECTION_EXTENSIONS and lkey == "worktreeconfig":
            out.worktree_config = _is_git_bool_true(value)
    return out^


def config_has_url_section(path: String) -> Bool:
    """Rust `config_has_url_section`: any `[url ...]`, `[url.` or `[url<TAB>` header. Read errors other
    than a missing file count as true (conservative)."""
    if not exists(path):
        return False
    var raw_opt = _read_opt(path)
    if not raw_opt:
        return True
    for raw_line in _strip_bom(raw_opt.value()).split("\n"):
        var l = _ltrim_sp(String(raw_line))
        var lb = l.as_bytes()
        if len(lb) >= 5 and _ascii_lower(String(l[byte=0:4])) == "[url":
            if lb[4] == 32 or lb[4] == 9 or lb[4] == 46:
                return True
    return False


def has_global_url_rewrite() -> Bool:
    """Rust `has_global_url_rewrite`: a `[url]` section in the system, XDG or home git config."""
    if config_has_url_section("/etc/gitconfig"):
        return True
    var xdg = getenv("XDG_CONFIG_HOME", "")
    var xdg_set = len(xdg.as_bytes()) > 0
    if xdg_set and config_has_url_section(xdg + "/git/config"):
        return True
    for k in ["HOME", "USERPROFILE"]:
        var home = getenv(k, "")
        if len(home.as_bytes()) == 0:
            continue
        if config_has_url_section(home + "/.gitconfig"):
            return True
        if not xdg_set and config_has_url_section(home + "/.config/git/config"):
            return True
    return False


def _basename(path: String) -> String:
    """Rust `Path::file_name` for a plain `/`-separated path ("" for a root-only path)."""
    var bytes = path.as_bytes()
    var end = len(bytes)
    while end > 1 and bytes[end - 1] == 47:
        end -= 1
    var i = end - 1
    while i >= 0 and bytes[i] != 47:
        i -= 1
    return String(path[byte=i + 1 : end])


def cargo_git_checkout_rev(dir: String) -> Optional[String]:
    """Rust `cargo_git_checkout_rev`: `.../git/checkouts/<repo-hash>/<rev>/` with `.cargo-ok` within 4 levels."""
    var cur = dir
    for _ in range(4):
        if len(cur.as_bytes()) == 0:
            return None
        var candidate = cur
        if isfile(candidate + "/.cargo-ok"):
            var rev = _basename(candidate)
            var in_checkouts = _basename(_parent_dir(_parent_dir(candidate))) == "checkouts"
            if in_checkouts and is_valid_git_sha(rev):
                return _ascii_lower(rev)
        if candidate == "/":
            return None
        cur = _parent_dir(candidate)
    return None


# ---- subprocess capture (posix_spawnp + pipes, poll-drained) ----

comptime _POSIX_SPAWN_FILE_ACTIONS_BYTES: Int = 256
comptime _POLLIN: Int32 = 1
comptime _O_RDONLY: Int32 = 0
comptime _O_WRONLY: Int32 = 1


struct CommandOutput(Copyable, Movable):
    """Captured result of a child process: exit code (-1 when not exited normally), stdout and stderr."""

    var status: Int32
    var stdout: String
    var stderr: String

    def __init__(out self, status: Int32, var stdout: String, var stderr: String):
        self.status = status
        self.stdout = stdout^
        self.stderr = stderr^


def _cbytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    out.append(0)
    return out^


def _environ_base() -> Int:
    """Address of the parent's `char **environ` value (the array pointer itself)."""
    comptime if IS_MACOS:
        var pp = Int(external_call["_NSGetEnviron", Int]())
        return Int(Pointer[Int, MutAnyOrigin](unsafe_from_address=pp)[])
    else:
        var name = _cbytes("environ")
        var sym = Int(external_call["dlsym", Int, Int, Int](0, Int(name.unsafe_ptr())))
        return Int(Pointer[Int, MutAnyOrigin](unsafe_from_address=sym)[])


def _drain_two(fd_out: Int32, fd_err: Int32) -> Tuple[String, String]:
    """Reads both pipes to EOF with poll(2), so neither child stream can block the other."""
    # pollfd is {int fd; short events; short revents} = two Int32 words: fd, then events (low) and revents (high).
    var pfd = List[Int32](length=4, fill=0)
    pfd[0] = fd_out
    pfd[1] = _POLLIN
    pfd[2] = fd_err
    pfd[3] = _POLLIN
    var bout = List[UInt8]()
    var berr = List[UInt8]()
    var chunk = List[UInt8](length=4096, fill=0)
    while pfd[0] >= 0 or pfd[2] >= 0:
        var r = external_call["poll", Int32, Int, Int, Int32](Int(pfd.unsafe_ptr()), 2, -1)
        if r < 0:
            break
        for k in range(2):
            var fd = pfd[2 * k]
            var revents = (pfd[2 * k + 1] >> 16) & 0xFFFF
            if fd < 0 or revents == 0:
                continue
            var n: Int
            try:
                n = fd_read(fd, chunk)
            except:
                n = 0
            if n <= 0:
                pfd[2 * k] = -1
                continue
            for i in range(n):
                if k == 0:
                    bout.append(chunk[i])
                else:
                    berr.append(chunk[i])
    var so = String(unsafe_from_utf8=Span(bout))
    var se = String(unsafe_from_utf8=Span(berr))
    return (so^, se^)


def run_capture(argv: List[String]) -> Optional[CommandOutput]:
    """Rust `Command::new(argv[0]).args(argv[1..]).output()`: stdin is /dev/null, stdout and stderr are piped.

    None when the child cannot be spawned. Deviations: no working-directory or environment overrides
    (callers use `git -C <dir>` and `/usr/bin/env NAME=VALUE` instead); the parent's environment is used.
    """
    if len(argv) == 0:
        return None
    var fout = List[Int32](length=2, fill=0)
    var ferr = List[Int32](length=2, fill=0)
    if external_call["pipe", Int32, Int](Int(fout.unsafe_ptr())) != 0:
        return None
    if external_call["pipe", Int32, Int](Int(ferr.unsafe_ptr())) != 0:
        _ = external_call["close", Int32, Int32](fout[0])
        _ = external_call["close", Int32, Int32](fout[1])
        return None
    var fa = List[UInt8](length=_POSIX_SPAWN_FILE_ACTIONS_BYTES, fill=0)
    var fa_addr = Int(fa.unsafe_ptr())
    var devnull = _cbytes("/dev/null")
    _ = external_call["posix_spawn_file_actions_init", Int32, Int](fa_addr)
    _ = external_call["posix_spawn_file_actions_addopen", Int32, Int, Int32, Int, Int32, Int32](
        fa_addr, 0, Int(devnull.unsafe_ptr()), _O_RDONLY, 0
    )
    _ = external_call["posix_spawn_file_actions_adddup2", Int32, Int, Int32, Int32](fa_addr, fout[1], 1)
    _ = external_call["posix_spawn_file_actions_adddup2", Int32, Int, Int32, Int32](fa_addr, ferr[1], 2)
    _ = external_call["posix_spawn_file_actions_addclose", Int32, Int, Int32](fa_addr, fout[0])
    _ = external_call["posix_spawn_file_actions_addclose", Int32, Int, Int32](fa_addr, ferr[0])
    # Packed NUL-terminated argv strings and their pointer array; kept alive across the spawn call.
    var arg_flat = List[UInt8]()
    var argv_ptrs = List[Int]()
    var offs = List[Int]()
    for s in argv:
        offs.append(len(arg_flat))
        for b in s.as_bytes():
            arg_flat.append(b)
        arg_flat.append(0)
    var base = Int(arg_flat.unsafe_ptr())
    for off in offs:
        argv_ptrs.append(base + off)
    argv_ptrs.append(0)
    var pid = List[Int32](length=1, fill=0)
    var rc = external_call["posix_spawnp", Int32, Int, Int, Int, Int, Int, Int](
        Int(pid.unsafe_ptr()), argv_ptrs[0], fa_addr, 0, Int(argv_ptrs.unsafe_ptr()), _environ_base()
    )
    _ = external_call["posix_spawn_file_actions_destroy", Int32, Int](fa_addr)
    _ = len(arg_flat) + len(fa) + len(devnull)
    _ = external_call["close", Int32, Int32](fout[1])
    _ = external_call["close", Int32, Int32](ferr[1])
    if rc != 0:
        _ = external_call["close", Int32, Int32](fout[0])
        _ = external_call["close", Int32, Int32](ferr[0])
        return None
    var streams = _drain_two(fout[0], ferr[0])
    _ = external_call["close", Int32, Int32](fout[0])
    _ = external_call["close", Int32, Int32](ferr[0])
    var st = List[Int32](length=1, fill=0)
    _ = external_call["waitpid", Int32, Int32, Int, Int32](pid[0], Int(st.unsafe_ptr()), 0)
    var code: Int32 = -1
    if (st[0] & 0x7F) == 0:
        code = (st[0] >> 8) & 0xFF
    return CommandOutput(code, streams[0], streams[1])


def _git_argv(dir: String, args: List[String]) -> List[String]:
    var argv = List[String]()
    argv.append("git")
    argv.append("-C")
    argv.append(dir)
    for a in args:
        argv.append(a)
    return argv^


def git_stdout(dir: String, args: List[String]) -> Optional[String]:
    """Rust `git_stdout`: trimmed stdout of `git -C <dir> <args>` on success, None when empty or failed."""
    var out = run_capture(_git_argv(dir, args))
    if not out:
        return None
    var o = out.value().copy()
    if o.status != 0:
        return None
    var text = _trim(o.stdout)
    if len(text.as_bytes()) == 0:
        return None
    return text


def git_head_rev(dir: String) -> Optional[String]:
    """Rust `git_head_rev`: HEAD commit of the repository containing `dir` (file reads first, then git)."""
    var probe = open_git_layout(dir)
    if probe.kind == PROBE_NOT_REPO:
        return None
    if probe.kind == PROBE_FOUND:
        var packed = PackedRefsCache()
        var sha = resolve_ref(probe.layout, "HEAD", packed)
        if sha:
            return sha
    var out = git_stdout(dir, ["rev-parse", "HEAD"])
    if out and is_git_rev_sha(out.value()):
        return out
    return None


def resolve_remote_dev_rev(url: String) -> Optional[String]:
    """Rust `resolve_remote_dev_rev`: `dev` tip of `url` via `git ls-remote`, with no credential prompt."""
    var argv = List[String]()
    for a in [
        "/usr/bin/env", "GIT_TERMINAL_PROMPT=0", "git", "-c", "http.lowSpeedLimit=1000",
        "-c", "http.lowSpeedTime=10", "ls-remote", "--heads", url, "dev",
    ]:
        argv.append(String(a))
    var out = run_capture(argv)
    if not out:
        return None
    var o = out.value().copy()
    if o.status != 0:
        return None
    return parse_ls_remote_rev(o.stdout, "dev")


struct _DirectRev(Copyable, Movable):
    """Rust `Option<UpstreamRevLookup>` from `upstream_dev_rev_direct`: `ok` False means fall back to the CLI."""

    var ok: Bool
    var rev: Optional[String]

    def __init__(out self, ok: Bool, var rev: Optional[String]):
        self.ok = ok
        self.rev = rev^


def _remote_rank(name: String) -> Int:
    if name == "upstream":
        return 0
    if name == "origin":
        return 1
    return 2


def _remote_order(names: List[String]) -> List[String]:
    """Rust `matching.sort_by_key((rank, name))`: upstream, then origin, then others, each sorted by name."""
    var out = List[String]()
    for rank in range(3):
        var group = List[String]()
        for n in names:
            if _remote_rank(n) == rank:
                group.append(n)
        for i in range(1, len(group)):
            var j = i
            while j > 0 and group[j] < group[j - 1]:
                var tmp = group[j]
                group[j] = group[j - 1]
                group[j - 1] = tmp
                j -= 1
        for g in group:
            out.append(g)
    return out^


def _resolve_any_ref(
    dir: String, has_layout: Bool, layout: GitLayout, mut packed: PackedRefsCache, ref_name: String
) -> Optional[String]:
    """A remote-tracking ref's SHA: from the git files when a layout is known, else `git rev-parse --verify`."""
    if has_layout:
        return resolve_ref(layout, ref_name, packed)
    var sha = git_stdout(dir, ["rev-parse", "--verify", "--quiet", ref_name])
    if not sha or not is_git_rev_sha(sha.value()):
        return None
    return _ascii_lower(sha.value())


def _first_upstream_rev(
    dir: String,
    head_sha: Optional[String],
    matching: List[String],
    has_layout: Bool,
    layout: GitLayout,
    mut packed: PackedRefsCache,
) -> Optional[String]:
    """Rust `first_upstream_rev` without watch-path bookkeeping."""
    for remote in _remote_order(matching):
        for suffix in ["dev", "HEAD"]:
            var ref_name = "refs/remotes/" + remote + "/" + suffix
            var ref_sha = _resolve_any_ref(dir, has_layout, layout, packed, ref_name)
            if not ref_sha:
                continue
            var sha = ref_sha.value()
            if head_sha and head_sha.value() == sha:
                return sha
            var base = git_stdout(dir, ["merge-base", "HEAD", ref_name])
            if base and is_git_rev_sha(base.value()):
                return _ascii_lower(base.value())
            return sha
    return None


def _upstream_dev_rev_direct(dir: String, layout: GitLayout) -> _DirectRev:
    """Rust `upstream_dev_rev_direct` (rev only): reads the git config files; `ok` False on any unsupported state."""
    var config_text = _read_opt(layout.common_dir + "/config")
    if not config_text:
        return _DirectRev(False, None)
    var parsed = parse_git_config(config_text.value())
    if not parsed:
        return _DirectRev(False, None)
    var cfg = parsed.value().copy()
    if cfg.has_non_files_ref_storage or cfg.is_bare:
        return _DirectRev(False, None)
    if len(cfg.remote_names) > 0 and has_global_url_rewrite():
        return _DirectRev(False, None)
    var packed = PackedRefsCache()
    var head_sha = resolve_ref(layout, "HEAD", packed)
    if cfg.worktree_config:
        var wt_path = layout.git_dir + "/config.worktree"
        if exists(wt_path):
            var wt_text = _read_opt(wt_path)
            if not wt_text:
                return _DirectRev(False, None)
            var wt_opt = parse_git_config(wt_text.value())
            if not wt_opt:
                return _DirectRev(False, None)
            var wt = wt_opt.value().copy()
            if wt.is_bare or wt.saw_extensions or len(wt.remote_names) > 0:
                return _DirectRev(False, None)
    var matching = List[String]()
    for i in range(len(cfg.remote_names)):
        if is_upstream_rune_url(cfg.remote_urls[i]):
            matching.append(cfg.remote_names[i])
    var rev = _first_upstream_rev(dir, head_sha, matching, True, layout, packed)
    return _DirectRev(True, rev)


def _upstream_dev_rev_cli(dir: String) -> Optional[String]:
    """Rust `upstream_dev_rev_cli` (rev only): remotes and refs via `git`."""
    var remotes_raw = git_stdout(dir, ["remote"])
    if not remotes_raw:
        return None
    var matching = List[String]()
    for raw in remotes_raw.value().split("\n"):
        var name = _trim(String(raw))
        if len(name.as_bytes()) == 0:
            continue
        var url = git_stdout(dir, ["remote", "get-url", name])
        if url and is_upstream_rune_url(url.value()):
            matching.append(name)
    var packed = PackedRefsCache()
    return _first_upstream_rev(dir, None, matching, False, GitLayout("", ""), packed)


def upstream_dev_rev(dir: String) -> Optional[String]:
    """Rust `upstream_dev_rev` (rev only, watch paths not ported): upstream `anomalyco/rune` base commit, or None."""
    var probe = open_git_layout(dir)
    if probe.kind == PROBE_NOT_REPO:
        return None
    if probe.kind == PROBE_FOUND:
        var direct = _upstream_dev_rev_direct(dir, probe.layout)
        if direct.ok:
            return direct.rev
    return _upstream_dev_rev_cli(dir)


def resolve_local_upstream_dev_rev(candidates: List[String]) -> Optional[String]:
    """Rust `resolve_local_upstream_dev_rev`: first existing candidate directory with an upstream rev."""
    for dir in candidates:
        if len(dir.as_bytes()) == 0 or not isdir(dir):
            continue
        var rev = upstream_dev_rev(dir)
        if rev:
            return rev
    return None


# Deferred (one-line markers):
# - resolve_ref and upstream_dev_rev watch-path bookkeeping (Rust `watch: Option<&mut Vec<PathBuf>>`, the
#   `UpstreamRevLookup.watch_paths` list read by build.rs) is not ported: needs the build.rs port.
# - Tests: upstream git_rev.rs has no #[cfg(test)] module, so no upstream test maps to this file.
