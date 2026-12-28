# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-render-core/src/pipelines/vulkan_cache.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Persistent Vulkan pipeline cache storage: constants, cache keys, file names, directory
resolution and the `RUNE_PIPELINE_CACHE` / NVIDIA opt-out decision.

Port notes:
- The Rust `pub mod` / `pub use` lines are dropped: Mojo 1.3 has no `__init__.mojo`, so callers
  import the sibling modules by absolute path (`from rune_render_core.pipelines.vulkan_cache.coordinator.handle import ...`).
- `cfg(target_os = ...)` gates become `CompilationTarget` checks. Only the macOS and default
  (Linux) labels are ported; the Windows DX12 labels are not (no Windows target in this port). Every `cfg(test)` /
  `test-hooks` item is always compiled (this port has no release-only build).
- The Android `OnceLock` cache-dir static is not ported (no Android target, no globals in Mojo 1.3).
- `PathBuf` becomes `String`; paths are joined with `/` (Unix only, matching this macOS port).
- `wgpu::PipelineCache` / `fs` I/O live in the storage and runtime modules, not here.
- A 32-byte BLAKE3 key is a `List[UInt8]` (what `rune_core.blake3.Hash.as_bytes()` returns).
"""

from std.sys import CompilationTarget

from rune_core.blake3.mod import Hasher, hash

comptime NVIDIA_VENDOR_ID: UInt32 = 0x10DE
comptime ANDROID_CACHE_SUBDIR = "rune-pipeline-cache"
comptime LINUX_CACHE_APP_DIR = "rune"
comptime LINUX_CACHE_SUBDIR = "pipeline-cache"
comptime LINUX_MAX_CACHE_FILES = 8
comptime MACOS_CACHE_APP_DIR = "rune"
comptime MACOS_CACHE_SUBDIR = "pipeline-cache"
comptime MACOS_MAX_CACHE_FILES = 8
comptime WINDOWS_CACHE_APP_DIR = "rune"
comptime WINDOWS_CACHE_SUBDIR = "pipeline-cache"
comptime WINDOWS_MAX_CACHE_FILES = 8
comptime VULKAN_FILE_PREFIX = "vk-"
comptime VULKAN_UBER_FILE_PREFIX = "vku-"
comptime METAL_FILE_PREFIX = "mtl-"
comptime DX12_FILE_PREFIX = "dx-"
comptime DX12_UBER_FILE_PREFIX = "dxu-"
comptime TMP_ORPHAN_AGE_SECS: UInt64 = 300
comptime MAGIC = "RUNEVPC1"
comptime HEADER_LEN = 8 + 32 + 8 + 32
comptime MAX_CACHE_BYTES = 16 * 1024 * 1024
comptime KEY_LEN = 32

comptime _HEX = "0123456789abcdef"


enum VulkanCacheTier(Copyable, ImplicitlyCopyable):
    case Uber
    case Auxiliary

    def file_prefix(self) -> String:
        """On-disk filename prefix for this tier (`vku-` vs `vk-`)."""
        if self == VulkanCacheTier.Uber:
            return VULKAN_UBER_FILE_PREFIX
        return VULKAN_FILE_PREFIX

    def cache_label(self) -> String:
        """Diagnostic label passed to `wgpu::PipelineCacheDescriptor`."""
        if CompilationTarget.is_macos():
            return "rune-mtl-pipeline-cache"
        if self == VulkanCacheTier.Uber:
            return "rune-vku-pipeline-cache"
        return "rune-vk-pipeline-cache"

    def save_thread_name(self) -> String:
        """Background save thread name for this tier."""
        if CompilationTarget.is_macos():
            return "rune-mtl-cache-save"
        if self == VulkanCacheTier.Uber:
            return "rune-vku-cache-save"
        return "rune-vk-cache-save"


enum EnvOverride(Copyable, ImplicitlyCopyable):
    case Default
    case ForceOn
    case ForceOff


@fieldwise_init
struct CacheKeyInput(Copyable, Movable):
    """Adapter, driver, ABI and shader identity fields hashed into a 32-byte cache key."""

    var vendor: UInt32
    var device: UInt32
    var name: String
    var driver: String
    var driver_info: String
    var api_version: UInt32
    var driver_version: UInt32
    var pipeline_cache_uuid: SIMD[DType.uint8, 16]
    var ptr_width: UInt8
    var shader_fingerprint: String
    var app_id: Optional[String]  # None on Android's private dir.


def _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _le32(v: UInt32) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(4):
        out.append(UInt8((v >> UInt32(8 * i)) & 0xFF))
    return out^


def _le64(v: UInt64) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(8):
        out.append(UInt8((v >> UInt64(8 * i)) & 0xFF))
    return out^


def _hash_str_field(mut hasher: Hasher, value: String):
    """Length-prefixed string so adjacent fields cannot collide across boundaries."""
    hasher.update(_le64(UInt64(len(value.as_bytes()))))
    hasher.update(_bytes(value))


def _ascii_lower(s: String) -> String:
    """ASCII-only lowercase. Rust `eq_ignore_ascii_case` never folds non-ASCII (e.g. Kelvin sign)."""
    var out = String()
    for b in s.as_bytes():
        var c = b
        if c >= 65 and c <= 90:
            c = c + 32
        out += chr(Int(c))
    return out


def _eq_ignore_ascii_case(a: String, b: String) -> Bool:
    return _ascii_lower(a) == _ascii_lower(b)


def compute_cache_key(input: CacheKeyInput) -> List[UInt8]:
    """Deterministic 32-byte BLAKE3 identity key for a Vulkan adapter and shader build."""
    var hasher = Hasher()
    hasher.update(_bytes(MAGIC))
    hasher.update(_le32(input.vendor))
    hasher.update(_le32(input.device))
    _hash_str_field(hasher, input.name)
    _hash_str_field(hasher, input.driver)
    _hash_str_field(hasher, input.driver_info)
    hasher.update(_le32(input.api_version))
    hasher.update(_le32(input.driver_version))
    var uuid = List[UInt8]()
    for i in range(16):
        uuid.append(input.pipeline_cache_uuid[i])
    hasher.update(uuid)
    hasher.update([input.ptr_width])
    _hash_str_field(hasher, input.shader_fingerprint)
    if input.app_id:
        _hash_str_field(hasher, input.app_id.value())
    return hasher.finalize().as_bytes()


def key_hex_prefix(key: List[UInt8]) -> String:
    """Lowercase 16-char hex of the first 8 key bytes."""
    var out = String()
    for i in range(8):
        var b = Int(key[i])
        out += chr(Int(_HEX.as_bytes()[b >> 4]))
        out += chr(Int(_HEX.as_bytes()[b & 0x0F]))
    return out


def cache_filename_with_prefix(prefix: String, key: List[UInt8]) -> String:
    """Deterministic ASCII filename for `key`: `<prefix><16 hex chars>.bin`."""
    return prefix + key_hex_prefix(key) + ".bin"


def cache_filename(key: List[UInt8]) -> String:
    """Deterministic ASCII filename for `key` (`vk-<16 hex chars>.bin`)."""
    return cache_filename_with_prefix(VULKAN_FILE_PREFIX, key)


def metal_cache_filename(key: List[UInt8]) -> String:
    """Deterministic ASCII filename for a macOS Metal binary archive (`mtl-<16 hex chars>.bin`)."""
    return cache_filename_with_prefix(METAL_FILE_PREFIX, key)


def _join(dir: String, name: String) -> String:
    """`PathBuf::push`: no second separator when `dir` already ends with `/`."""
    var b = dir.as_bytes()
    if len(b) > 0 and b[len(b) - 1] == 47:  # '/'
        return dir + name
    return dir + "/" + name


def cache_file_path_in_dir_with_prefix(cache_dir: String, prefix: String, key: List[UInt8]) -> String:
    """Full cache file path directly inside `cache_dir` using `prefix`."""
    return _join(cache_dir, cache_filename_with_prefix(prefix, key))


def cache_file_path_in_dir(cache_dir: String, key: List[UInt8]) -> String:
    """Full cache file path directly inside `cache_dir`."""
    return cache_file_path_in_dir_with_prefix(cache_dir, VULKAN_FILE_PREFIX, key)


def metal_cache_file_path_in_dir(cache_dir: String, key: List[UInt8]) -> String:
    """Full macOS Metal binary archive path directly inside `cache_dir` (`mtl-<16 hex>.bin`)."""
    return cache_file_path_in_dir_with_prefix(cache_dir, METAL_FILE_PREFIX, key)


def validate_cache_dir(raw: String) -> Optional[String]:
    """Rejects empty strings, embedded NUL bytes and relative paths (XDG requires absolute)."""
    if len(raw.as_bytes()) == 0:
        return None
    for b in raw.as_bytes():
        if b == 0:
            return None
    if raw.as_bytes()[0] != 47:  # '/'
        return None
    return raw


def resolve_linux_cache_dir(xdg_cache_home: Optional[String], home: Optional[String]) -> Optional[String]:
    """XDG resolution: `$XDG_CACHE_HOME/rune/pipeline-cache`, else `$HOME/.cache/rune/pipeline-cache`."""
    if xdg_cache_home:
        var xdg = validate_cache_dir(xdg_cache_home.value())
        if xdg:
            return _join(_join(xdg.value(), LINUX_CACHE_APP_DIR), LINUX_CACHE_SUBDIR)
    if home:
        var h = validate_cache_dir(home.value())
        if h:
            return _join(_join(_join(h.value(), ".cache"), LINUX_CACHE_APP_DIR), LINUX_CACHE_SUBDIR)
    return None


def resolve_macos_cache_dir(home: Optional[String]) -> Optional[String]:
    """`$HOME/Library/Caches/rune/pipeline-cache` when `HOME` is valid and absolute."""
    if home:
        var h = validate_cache_dir(home.value())
        if h:
            return _join(_join(_join(_join(h.value(), "Library"), "Caches"), MACOS_CACHE_APP_DIR), MACOS_CACHE_SUBDIR)
    return None


def resolve_windows_cache_dir(local_app_data: Optional[String]) -> Optional[String]:
    """`%LOCALAPPDATA%\\rune\\pipeline-cache` (ported with `/` separators; unused on this port)."""
    if local_app_data:
        var d = validate_cache_dir(local_app_data.value())
        if d:
            return _join(_join(d.value(), WINDOWS_CACHE_APP_DIR), WINDOWS_CACHE_SUBDIR)
    return None


def parse_env_override(value: Optional[String]) -> EnvOverride:
    """Parses `RUNE_PIPELINE_CACHE`: on/yes/1/true -> ForceOn, off/no/0/false -> ForceOff, else Default."""
    if not value:
        return EnvOverride.Default
    var trimmed = _ascii_lower(String(value.value().strip()))
    if trimmed == "1" or trimmed == "true" or trimmed == "on" or trimmed == "yes":
        return EnvOverride.ForceOn
    if trimmed == "0" or trimmed == "false" or trimmed == "off" or trimmed == "no":
        return EnvOverride.ForceOff
    return EnvOverride.Default


def env_allows_cache(value: Optional[String]) -> Bool:
    """False only when `RUNE_PIPELINE_CACHE` explicitly disables caching."""
    return parse_env_override(value) != EnvOverride.ForceOff


def nvidia_disk_cache_disabled(value: Optional[String]) -> Bool:
    """True when `__GL_SHADER_DISK_CACHE` is `0` or `false`."""
    if not value:
        return False
    var trimmed = String(value.value().strip())
    return trimmed == "0" or _eq_ignore_ascii_case(String(trimmed), "false")


def _contains_ascii_ignore_case(haystack: String, needle: String) -> Bool:
    var h = _ascii_lower(haystack).as_bytes()
    var n = _ascii_lower(needle).as_bytes()
    if len(n) > len(h):
        return False
    for i in range(len(h) - len(n) + 1):
        var ok = True
        for j in range(len(n)):
            if h[i + j] != n[j]:
                ok = False
                break
        if ok:
            return True
    return False


def is_proprietary_nvidia(vendor: UInt32, driver: String, driver_info: String) -> Bool:
    """True for NVIDIA's proprietary Vulkan driver (0x10DE, excluding Mesa/NVK)."""
    if vendor != NVIDIA_VENDOR_ID:
        return False
    return (
        not _contains_ascii_ignore_case(driver, "nvk")
        and not _contains_ascii_ignore_case(driver, "mesa")
        and not _contains_ascii_ignore_case(driver_info, "nvk")
        and not _contains_ascii_ignore_case(driver_info, "mesa")
    )


def should_open_disk_cache(
    env_override: EnvOverride,
    api_enabled: Bool,
    is_linux_desktop: Bool,
    vendor: UInt32,
    driver: String,
    driver_info: String,
    nvidia_gl_cache_env: Optional[String],
) -> Bool:
    """Decides whether `DeviceDiskCache::open` creates a persistent Vulkan `PipelineCache`."""
    if env_override == EnvOverride.ForceOff:
        return False
    if env_override == EnvOverride.ForceOn:
        return True
    if not api_enabled:
        return False
    if is_linux_desktop and is_proprietary_nvidia(vendor, driver, driver_info) and not nvidia_disk_cache_disabled(nvidia_gl_cache_env):
        return False
    return True


def app_identity_from_exe_path(path: String) -> Optional[String]:
    """BLAKE3 hex of the executable path bytes (distinct apps do not share cache files)."""
    if len(path.as_bytes()) == 0:
        return None
    return hash(_bytes(path)).to_hex()
