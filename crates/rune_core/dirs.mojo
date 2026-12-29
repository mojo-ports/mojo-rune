# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/dirs.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Where an app keeps its files: config, data, cache, state and logs folders, plus the user's home
and Downloads folders. Native macOS branch only (the target is macOS arm64); the Windows, Android,
XDG and wasm branches of upstream are not compiled here.

Differences from upstream (see the part's State):
- The environment is a `Dict[String, String]` passed in, not a closure (Mojo 1.3 has no closures).
  `AppDirs.new` fills the dict from the process environment for the keys it reads.
- Paths are `String`s; `Path` accessors return `String`, `Option<&Path>` returns `Optional[String]`.
- The Android directory store is a caller-owned `AndroidDirs` value because Mojo 1.3 does not
  expose this module's process-wide mutable singleton. It keeps independent path setters, an atomic
  three-path setter, clear, and upstream set-if-unset behavior.
- `sanitize` lives here (upstream: `prefs::sanitize`) so that `prefs` can import `dirs` without a cycle.
"""

from std.collections import Optional
from rune_core.env import var_

comptime ROOT_ENV = "RUNE_DIRS_ROOT"


def _nonempty(env: Dict[String, String], key: String) -> Optional[String]:
    """The value of `key` in `env` if it is set and non-empty."""
    var v = env.get(key, String(""))
    if v == "":
        return None
    return Optional[String](v)


def _join(base: String, leaf: String) -> String:
    if base.endswith("/"):
        return base + leaf
    return base + "/" + leaf


def _is_control(cp: Int) -> Bool:
    """Rust `char::is_control`: C0, DEL and C1 controls."""
    return cp < 0x20 or (cp >= 0x7F and cp <= 0x9F)


def _is_trim_space(cp: Int) -> Bool:
    """ASCII whitespace plus the common Unicode spaces (approximation of Rust `char::is_whitespace`)."""
    return cp == 0x20 or (cp >= 0x09 and cp <= 0x0D) or cp == 0x85 or cp == 0xA0 or cp == 0x3000


def sanitize(app_id: String) -> String:
    """The folder name for an app id: trimmed, with characters a folder can't hold turned into `_`,
    trailing spaces and dots dropped, and `app` when nothing is left."""
    var cps = List[Int]()
    var raw = List[Int]()
    for c in app_id.codepoints():
        raw.append(Int(c.to_u32()))
    var start = 0
    var end = len(raw)
    # Trim whitespace at both ends.
    while start < len(raw) and _is_trim_space(raw[start]):
        start += 1
    while end > start and _is_trim_space(raw[end - 1]):
        end -= 1
    for i in range(start, end):
        var cp = raw[i]
        if _is_control(cp) or cp == 0x2F or cp == 0x5C or cp == 0x3A or cp == 0x2A or cp == 0x3F or cp == 0x22 or cp == 0x3C or cp == 0x3E or cp == 0x7C:
            cps.append(0x5F)  # '_'
        else:
            cps.append(cp)
    # Trim trailing whitespace and dots.
    var n = len(cps)
    while n > 0 and (_is_trim_space(cps[n - 1]) or cps[n - 1] == 0x2E):
        n -= 1
    if n == 0:
        return String("app")
    var out = String("")
    for i in range(n):
        out += String(Codepoint(unsafe_unchecked_codepoint=UInt32(cps[i])))
    return out


def validate_android_dir(path: String) -> Optional[String]:
    """A raw directory path for Android storage: non-empty, free of NUL bytes, absolute (unix)."""
    if path == "":
        return None
    for b in path.as_bytes():
        if b == 0:
            return None
    if not path.startswith("/"):
        return None
    return Optional[String](path)


struct AndroidDirs(Copyable, ImplicitlyCopyable):
    """Caller-owned value form of upstream's Android directory store.

    Independent setters replace a single slot; set_dirs validates the whole update before changing
    any slot. set_if_unset fills missing slots independently and returns only a newly stored cache
    path, matching the native host bootstrap behavior. No process-global state is used.
    """

    var files_: Optional[String]
    var cache_: Optional[String]
    var home_: Optional[String]

    def __init__(out self):
        self.files_ = None
        self.cache_ = None
        self.home_ = None

    def is_set(self) -> Bool:
        return Bool(self.files_) or Bool(self.cache_) or Bool(self.home_)

    def set_files(mut self, value: Optional[String]) -> Bool:
        if value:
            var valid = validate_android_dir(value.value())
            if not valid:
                return False
            self.files_ = valid
        else:
            self.files_ = None
        return True

    def set_cache(mut self, value: Optional[String]) -> Bool:
        if value:
            var valid = validate_android_dir(value.value())
            if not valid:
                return False
            self.cache_ = valid
        else:
            self.cache_ = None
        return True

    def set_home(mut self, value: Optional[String]) -> Bool:
        if value:
            var valid = validate_android_dir(value.value())
            if not valid:
                return False
            self.home_ = valid
        else:
            self.home_ = None
        return True

    def set_dirs(
        mut self,
        files: Optional[String],
        cache: Optional[String],
        home: Optional[String],
    ) -> Bool:
        var next_files: Optional[String] = None
        var next_cache: Optional[String] = None
        var next_home: Optional[String] = None
        if files:
            next_files = validate_android_dir(files.value())
            if not next_files:
                return False
        if cache:
            next_cache = validate_android_dir(cache.value())
            if not next_cache:
                return False
        if home:
            next_home = validate_android_dir(home.value())
            if not next_home:
                return False
        self.files_ = next_files
        self.cache_ = next_cache
        self.home_ = next_home
        return True

    def set_if_unset(
        mut self,
        files: Optional[String],
        cache: Optional[String],
        home: Optional[String],
    ) -> Optional[String]:
        if files and not self.files_:
            _ = self.set_files(files)
        var installed_cache: Optional[String] = None
        if cache and not self.cache_:
            var valid_cache = validate_android_dir(cache.value())
            if valid_cache:
                self.cache_ = valid_cache
                installed_cache = valid_cache
        if home:
            if not self.home_:
                _ = self.set_home(home)
        return installed_cache

    def clear(mut self):
        self.files_ = None
        self.cache_ = None
        self.home_ = None

    def files(self) -> Optional[String]:
        return self.files_.copy()

    def cache(self) -> Optional[String]:
        return self.cache_.copy()

    def home(self) -> Optional[String]:
        return self.home_.copy()

    def bases(self) -> Optional[Bases]:
        if not self.files_ or not self.cache_:
            return None
        return Bases.android(self.files_, self.cache_, self.home_)

    def app(self, app_id: String) -> Optional[AppDirs]:
        var resolved = self.bases()
        if not resolved:
            return None
        return Optional[AppDirs](resolved.value().app(app_id))


struct Place(Copyable, ImplicitlyCopyable, Movable):
    """One kind of folder: `<base>/<id>`, then `tail` when the platform nests it (empty: no tail)."""

    var base: String
    var tail: String

    def __init__(out self, base: String, tail: String = ""):
        self.base = base
        self.tail = tail

    def path(self, id: String) -> String:
        var dir = _join(self.base, id)
        if self.tail == "":
            return dir
        return _join(dir, self.tail)


struct Bases(Copyable, ImplicitlyCopyable, Movable):
    """The folder roots of one environment. Upstream's `Bases`."""

    var config: Place
    var data: Place
    var cache: Place
    var state: Place
    var logs: Place
    var home: Optional[String]
    var downloads: Optional[String]
    var rooted: Bool

    def __init__(
        out self,
        var config: Place,
        var data: Place,
        var cache: Place,
        var state: Place,
        var logs: Place,
        var home: Optional[String],
        var downloads: Optional[String],
        rooted: Bool,
    ):
        self.config = config^
        self.data = data^
        self.cache = cache^
        self.state = state^
        self.logs = logs^
        self.home = home^
        self.downloads = downloads^
        self.rooted = rooted

    def app(self, app_id: String) -> AppDirs:
        var id = sanitize(app_id)
        return AppDirs(
            self.clone(),
            id,
            self.config.path(id),
            self.data.path(id),
            self.cache.path(id),
            self.state.path(id),
            self.logs.path(id),
        )

    @staticmethod
    def rooted_at(root: String, home: Optional[String]) -> Bases:
        return Bases(
            Place(_join(root, "config")),
            Place(_join(root, "data")),
            Place(_join(root, "cache")),
            Place(_join(root, "state")),
            Place(_join(root, "logs")),
            home,
            Optional[String](_join(root, "downloads")),
            True,
        )

    @staticmethod
    def android(
        files: Optional[String], cache: Optional[String], home: Optional[String]
    ) -> Optional[Bases]:
        if not files or not cache:
            return None
        var f = files.value()
        return Bases(
            Place(_join(f, "config")),
            Place(_join(f, "data")),
            Place(cache.value()),
            Place(_join(f, "state")),
            Place(_join(f, "logs")),
            home,
            None,
            False,
        )

    def clone(self) -> Bases:
        return Bases(
            self.config.copy(),
            self.data.copy(),
            self.cache.copy(),
            self.state.copy(),
            self.logs.copy(),
            self.home.copy(),
            self.downloads.copy(),
            self.rooted,
        )


def home_from(env: Dict[String, String]) -> Optional[String]:
    """The user's home folder: `HOME` (macOS and other unix)."""
    return _nonempty(env, "HOME")


def _platform_bases(home: Optional[String]) -> Optional[Bases]:
    """The native macOS layout."""
    if not home:
        return None
    var h = home.value()
    var library = _join(h, "Library")
    var support = _join(library, "Application Support")
    return Bases(
        Place(support),
        Place(support),
        Place(_join(library, "Caches")),
        Place(support),
        Place(_join(library, "Logs")),
        home,
        Optional[String](_join(h, "Downloads")),
        False,
    )


def _resolve(env: Dict[String, String]) -> Optional[Bases]:
    var home = home_from(env)
    var root = _nonempty(env, ROOT_ENV)
    if root:
        return Optional[Bases](Bases.rooted_at(root.value(), home))
    return _platform_bases(home)


struct AppDirs(Copyable, ImplicitlyCopyable, Movable):
    """An app's folders. Resolve once at startup and pass the value to the code that writes."""

    var bases: Bases
    var _id: String
    var _config: String
    var _data: String
    var _cache: String
    var _state: String
    var _logs: String

    def __init__(
        out self,
        var bases: Bases,
        var id: String,
        var config: String,
        var data: String,
        var cache: String,
        var state: String,
        var logs: String,
    ):
        self.bases = bases^
        self._id = id^
        self._config = config^
        self._data = data^
        self._cache = cache^
        self._state = state^
        self._logs = logs^

    @staticmethod
    def from_env(app_id: String, env: Dict[String, String]) -> Optional[AppDirs]:
        """The folders of `app_id` resolved from `env`. None when no home folder (and no
        `RUNE_DIRS_ROOT`) is found."""
        var bases = _resolve(env)
        if not bases:
            return None
        return Optional[AppDirs](bases.value().app(app_id))

    @staticmethod
    def new(app_id: String) -> Optional[AppDirs]:
        """The folders of `app_id` from the process environment (the keys this module reads)."""
        var env = Dict[String, String]()
        for key in [ROOT_ENV, "HOME"]:
            var v = var_(String(key))
            if v:
                env[String(key)] = v.value()
        return AppDirs.from_env(app_id, env)

    @staticmethod
    def rooted(root: String, app_id: String) -> AppDirs:
        """Every folder under `root` (the `RUNE_DIRS_ROOT` layout), with the real home."""
        var env = Dict[String, String]()
        var v = var_(String("HOME"))
        if v:
            env[String("HOME")] = v.value()
        return Bases.rooted_at(root, home_from(env)).app(app_id)

    def sibling(self, app_id: String) -> AppDirs:
        """The folders of another app id resolved from the same environment."""
        return self.bases.app(app_id)

    def id(self) -> String:
        return self._id

    def config(self) -> String:
        return self._config

    def data(self) -> String:
        return self._data

    def cache(self) -> String:
        return self._cache

    def state(self) -> String:
        return self._state

    def logs(self) -> String:
        return self._logs

    def home(self) -> Optional[String]:
        return self.bases.home.copy()

    def downloads(self) -> Optional[String]:
        return self.bases.downloads.copy()

    def is_rooted(self) -> Bool:
        return self.bases.rooted


def xdg_config_home(env: Dict[String, String]) -> Optional[String]:
    """An absolute `XDG_CONFIG_HOME` from `env`; empty or relative values are ignored (XDG spec)."""
    var v = env.get("XDG_CONFIG_HOME", String(""))
    if v == "" or not v.startswith("/"):
        return None
    return Optional[String](v)


def config_base(env: Dict[String, String]) -> Optional[String]:
    """The base a `Prefs` app folder goes in, without the id (macOS: the Application Support folder)."""
    var b = _resolve(env)
    if not b:
        return None
    return Optional[String](b.value().config.base)
