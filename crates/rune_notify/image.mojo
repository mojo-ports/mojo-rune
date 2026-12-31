# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/image.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Notification image attachments: validation, header probes, PNG encoding of RGBA pixels,
bounded private temp-file materialization, and expiry TTL clamping helpers.

Differences from the Rust source (all forced by Mojo 1.3 or the thread rule):
- `PathBuf` / `Path` are `String` (validated paths are ASCII in practice).
- `Option<T>` is `Optional[T]`; `(u32, u32)` is `Dims`; `Option<Duration>` is `Optional[Dur]`.
- The Rust process-wide `static` sequence number and tracked-file ring are a `TempFiles`
  value that the caller owns (single-threaded; no atomics or mutex).
- `create_new` is emulated with an exists check before writing (single writer per directory).
- `Duration` is `Dur(secs, nanos)`; clamps are done without 128-bit arithmetic, which is exact for
  `secs` below about 1e15 (the golden driver stays inside that range).
"""

from std.os import getenv, lstat, mkdir, remove
from std.pathlib import Path
from std.ffi import external_call
from std.random import random_ui64
from std.time import perf_counter_ns

comptime MAX_IMAGE_BYTES: Int = 8 * 1024 * 1024
comptime MAX_IMAGE_DIMENSION: UInt32 = 4096
comptime MAX_IMAGE_PATH_LEN: Int = 4096
comptime MAX_TEMP_FILES: Int = 64
comptime EXPIRY_TRACKER_MAX: Int = 512
comptime _I32_MAX: UInt64 = 2147483647
comptime _I64_MAX: UInt64 = 9223372036854775807


# ---- Byte helpers -----------------------------------------------------------------------------


def _bytes_to_string(b: List[UInt8]) -> String:
    return String(unsafe_from_utf8=Span(b))


def _sub(b: List[UInt8], start: Int) -> List[UInt8]:
    var out = List[UInt8]()
    for i in range(start, len(b)):
        out.append(b[i])
    return out^


def _str_bytes(s: String) -> List[UInt8]:
    var out = List[UInt8](capacity=s.byte_length())
    for b in s.as_bytes():
        out.append(b)
    return out^


def _lower(c: UInt8) -> UInt8:
    if c >= 65 and c <= 90:
        return c + 32
    return c


def _eq_ic(a: String, b: String) -> Bool:
    """ASCII case-insensitive equality (Rust `eq_ignore_ascii_case`)."""
    var ab = a.as_bytes()
    var bb = b.as_bytes()
    if len(ab) != len(bb):
        return False
    for i in range(len(ab)):
        if _lower(ab[i]) != _lower(bb[i]):
            return False
    return True


def _be16(b: List[UInt8], i: Int) -> UInt32:
    return (UInt32(b[i]) << 8) | UInt32(b[i + 1])


def _be32(b: List[UInt8], i: Int) -> UInt32:
    return (UInt32(b[i]) << 24) | (UInt32(b[i + 1]) << 16) | (UInt32(b[i + 2]) << 8) | UInt32(b[i + 3])


def _le16(b: List[UInt8], i: Int) -> UInt32:
    return UInt32(b[i]) | (UInt32(b[i + 1]) << 8)


def _le32(b: List[UInt8], i: Int) -> UInt32:
    return (
        UInt32(b[i])
        | (UInt32(b[i + 1]) << 8)
        | (UInt32(b[i + 2]) << 16)
        | (UInt32(b[i + 3]) << 24)
    )


def _png_sig() -> List[UInt8]:
    # Raw bytes: a String literal cannot hold 0x89 (it would be UTF-8 encoded).
    var p = List[UInt8]()
    for c in [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]:
        p.append(UInt8(c))
    return p^


def _slice_eq(b: List[UInt8], start: Int, pat: String) -> Bool:
    var p = List[UInt8]()
    for c in pat.as_bytes():
        p.append(c)
    return _slice_eq_bytes(b, start, p)


def _slice_eq_bytes(b: List[UInt8], start: Int, p: List[UInt8]) -> Bool:
    if start + len(p) > len(b):
        return False
    for i in range(len(p)):
        if b[start + i] != p[i]:
            return False
    return True


# ---- Image enums and attachment type ----------------------------------------------------------


enum ImageFormat(Copyable, ImplicitlyCopyable):
    case Png
    case Jpeg
    case Gif
    case Webp

    def __eq__(self, other: ImageFormat) -> Bool:
        return self.tag() == other.tag()

    def tag(self) -> Int:
        match self:
            case ImageFormat.Png:
                return 0
            case ImageFormat.Jpeg:
                return 1
            case ImageFormat.Gif:
                return 2
            case ImageFormat.Webp:
                return 3

    def extension(self) -> String:
        match self:
            case ImageFormat.Png:
                return "png"
            case ImageFormat.Jpeg:
                return "jpg"
            case ImageFormat.Gif:
                return "gif"
            case ImageFormat.Webp:
                return "webp"

    def mime(self) -> String:
        match self:
            case ImageFormat.Png:
                return "image/png"
            case ImageFormat.Jpeg:
                return "image/jpeg"
            case ImageFormat.Gif:
                return "image/gif"
            case ImageFormat.Webp:
                return "image/webp"


def format_from_mime(mime: String) -> Optional[ImageFormat]:
    var t = String(mime.strip())
    if _eq_ic(t, "image/png"):
        return ImageFormat.Png
    if _eq_ic(t, "image/jpeg") or _eq_ic(t, "image/jpg"):
        return ImageFormat.Jpeg
    if _eq_ic(t, "image/gif"):
        return ImageFormat.Gif
    if _eq_ic(t, "image/webp"):
        return ImageFormat.Webp
    return None


def format_from_extension(ext: String) -> Optional[ImageFormat]:
    if _eq_ic(ext, "png"):
        return ImageFormat.Png
    if _eq_ic(ext, "jpg") or _eq_ic(ext, "jpeg"):
        return ImageFormat.Jpeg
    if _eq_ic(ext, "gif"):
        return ImageFormat.Gif
    if _eq_ic(ext, "webp"):
        return ImageFormat.Webp
    return None


struct Dims(Copyable, ImplicitlyCopyable):
    """Rust `(u32, u32)` pixel dimensions (width, height)."""

    var w: UInt32
    var h: UInt32

    def __init__(out self, w: UInt32, h: UInt32):
        self.w = w
        self.h = h


union NotificationImage(Copyable):
    """Rust `NotificationImage`: Path, Encoded { mime, bytes }, Rgba { width, height, pixels }."""

    case Path(String)
    case Encoded(String, List[UInt8])
    case Rgba(UInt32, UInt32, List[UInt8])


def image_path(path: String) -> NotificationImage:
    return NotificationImage.Path(path)


def image_encoded(mime: String, var bytes: List[UInt8]) -> NotificationImage:
    return NotificationImage.Encoded(mime, bytes^)


def image_png(var bytes: List[UInt8]) -> NotificationImage:
    return NotificationImage.Encoded("image/png", bytes^)


def image_jpeg(var bytes: List[UInt8]) -> NotificationImage:
    return NotificationImage.Encoded("image/jpeg", bytes^)


def image_rgba(width: UInt32, height: UInt32, var pixels: List[UInt8]) -> NotificationImage:
    return NotificationImage.Rgba(width, height, pixels^)


# ---- Path and MIME validation -----------------------------------------------------------------


def _has_control(b: List[UInt8]) -> Bool:
    """C0 controls, DEL, and C1 controls (U+0080..U+009F, UTF-8 `C2 80..C2 9F`)."""
    for i in range(len(b)):
        var c = b[i]
        if c < 0x20 or c == 0x7F:
            return True
        if c == 0xC2 and i + 1 < len(b) and b[i + 1] >= 0x80 and b[i + 1] <= 0x9F:
            return True
    return False


def _is_windows_drive_path(b: List[UInt8]) -> Bool:
    if len(b) < 3:
        return False
    var c0 = _lower(b[0])
    return c0 >= 97 and c0 <= 122 and b[1] == 58 and (b[2] == 92 or b[2] == 47)


def _is_posix_abs_path(s: String, b: List[UInt8]) -> Bool:
    return len(b) > 1 and b[0] == 47 and not (b[1] == 47)


def _contains(s: String, pat: String) -> Bool:
    var a = s.as_bytes()
    var p = pat.as_bytes()
    if len(p) > len(a):
        return False
    for i in range(len(a) - len(p) + 1):
        var ok = True
        for j in range(len(p)):
            if a[i + j] != p[j]:
                ok = False
                break
        if ok:
            return True
    return False


def validate_local_path(path: String) -> Optional[ImageFormat]:
    """Validates a local image path without touching disk (see Rust doc comment)."""
    var b = _str_bytes(path)
    if len(b) == 0 or len(b) > MAX_IMAGE_PATH_LEN:
        return None
    if _has_control(b):
        return None
    if _contains(path, "://") or path.startswith("\\\\") or path.startswith("//"):
        return None
    var is_win = _is_windows_drive_path(b)
    var is_posix = _is_posix_abs_path(path, b)
    if not is_win and not is_posix:
        return None
    var start = 2 if is_win else 0
    # Any colon beyond a Windows drive prefix is rejected.
    for i in range(start, len(b)):
        if b[i] == 58:
            return None
    # Split on '/' or '\\'; reject a `..` segment; take the last segment as the file name.
    var seg_start = start
    var last_seg_start = start
    for i in range(start, len(b)):
        if b[i] == 47 or b[i] == 92:
            if i - seg_start == 2 and b[seg_start] == 46 and b[seg_start + 1] == 46:
                return None
            last_seg_start = i + 1
            seg_start = i + 1
    if len(b) - seg_start == 2 and b[seg_start] == 46 and b[seg_start + 1] == 46:
        return None
    var dot = -1
    for i in range(last_seg_start, len(b)):
        if b[i] == 46:
            dot = i
    if dot < 0:
        return None
    return format_from_extension(_bytes_to_string(_sub(b, dot + 1)))


def validate_encoded(mime: String, bytes: List[UInt8]) -> Optional[ImageFormat]:
    var fmt = format_from_mime(mime)
    if not fmt:
        return None
    if len(bytes) > 0 and len(bytes) <= MAX_IMAGE_BYTES:
        return fmt
    return None


# ---- Header probes ----------------------------------------------------------------------------


def _vp8_sig_match(b: List[UInt8]) -> Bool:
    return b[23] == 0x9D and b[24] == 0x01 and b[25] == 0x2A


def _probe_png(b: List[UInt8]) -> Optional[Dims]:
    if len(b) < 24 or not _slice_eq_bytes(b, 0, _png_sig()):
        return None
    if _be32(b, 8) != 13 or not _slice_eq(b, 12, "IHDR"):
        return None
    return Dims(_be32(b, 16), _be32(b, 20))


def _probe_gif(b: List[UInt8]) -> Optional[Dims]:
    if len(b) < 10:
        return None
    if not _slice_eq(b, 0, "GIF87a") and not _slice_eq(b, 0, "GIF89a"):
        return None
    return Dims(_le16(b, 6), _le16(b, 8))


def _is_sof(m: UInt8) -> Bool:
    return (
        (m >= 0xC0 and m <= 0xC3)
        or (m >= 0xC5 and m <= 0xC7)
        or (m >= 0xC9 and m <= 0xCB)
        or (m >= 0xCD and m <= 0xCF)
    )


def _probe_jpeg(b: List[UInt8]) -> Optional[Dims]:
    var n = len(b)
    if n < 4 or b[0] != 0xFF or b[1] != 0xD8:
        return None
    var i = 2
    while i < n:
        if b[i] != 0xFF:
            return None
        while i < n and b[i] == 0xFF:
            i += 1
        if i >= n:
            return None
        var marker = b[i]
        i += 1
        # Stuffed byte, TEM, RST0..=RST7, or redundant SOI: no length field.
        if marker == 0x00 or marker == 0x01 or (marker >= 0xD0 and marker <= 0xD8):
            continue
        # EOI or SOS before any SOF frame header.
        if marker == 0xD9 or marker == 0xDA:
            return None
        if i + 2 > n:
            return None
        var seg_len = Int(_be16(b, i))
        if seg_len < 2 or i + seg_len > n:
            return None
        if _is_sof(marker):
            if seg_len < 7:
                return None
            var height = _be16(b, i + 3)
            var width = _be16(b, i + 5)
            return Dims(width, height)
        i += seg_len
    return None


def _probe_webp(b: List[UInt8]) -> Optional[Dims]:
    if len(b) < 16 or not _slice_eq(b, 0, "RIFF") or not _slice_eq(b, 8, "WEBP"):
        return None
    if _slice_eq(b, 12, "VP8X"):
        if len(b) < 30:
            return None
        if _le32(b, 16) < 10:
            return None
        var w = (UInt32(b[24]) | (UInt32(b[25]) << 8) | (UInt32(b[26]) << 16)) + 1
        var h = (UInt32(b[27]) | (UInt32(b[28]) << 8) | (UInt32(b[29]) << 16)) + 1
        return Dims(w, h)
    if _slice_eq(b, 12, "VP8L"):
        if len(b) < 25 or b[20] != 0x2F:
            return None
        var bits = _le32(b, 21)
        return Dims((bits & 0x3FFF) + 1, ((bits >> 14) & 0x3FFF) + 1)
    if _slice_eq(b, 12, "VP8 "):
        if len(b) < 30 or (b[20] & 1) != 0 or not _vp8_sig_match(b):
            return None
        return Dims(_le16(b, 26) & 0x3FFF, _le16(b, 28) & 0x3FFF)
    return None


def probe_encoded_dimensions(fmt: ImageFormat, b: List[UInt8]) -> Optional[Dims]:
    """Declared pixel dimensions from a raster header, without decoding pixel data."""
    match fmt:
        case ImageFormat.Png:
            return _probe_png(b)
        case ImageFormat.Jpeg:
            return _probe_jpeg(b)
        case ImageFormat.Gif:
            return _probe_gif(b)
        case ImageFormat.Webp:
            return _probe_webp(b)


def validate_encoded_dimensions(fmt: ImageFormat, b: List[UInt8]) -> Optional[Dims]:
    var d = probe_encoded_dimensions(fmt, b)
    if not d:
        return None
    var dd = d.value()
    if dd.w > 0 and dd.h > 0 and dd.w <= MAX_IMAGE_DIMENSION and dd.h <= MAX_IMAGE_DIMENSION:
        return dd
    return None


def validate_rgba(width: UInt32, height: UInt32, pixels: List[UInt8]) -> Optional[Int]:
    """Returns the expected byte length when the dimensions and pixel count are valid."""
    if width == 0 or height == 0 or width > MAX_IMAGE_DIMENSION or height > MAX_IMAGE_DIMENSION:
        return None
    var expected = Int(width) * Int(height) * 4
    if expected <= MAX_IMAGE_BYTES and len(pixels) == expected:
        return expected
    return None


def path_to_file_uri(path: String) -> Optional[String]:
    """Percent-encoded `file:///...` URI for a validated local path (Windows Toast `<image>`)."""
    if not validate_local_path(path):
        return None
    var raw = _str_bytes(path)
    var hex = "0123456789ABCDEF".as_bytes()
    var out = List[UInt8]()
    var rest_start = 0
    if _is_windows_drive_path(raw):
        for c in "file:///".as_bytes():
            out.append(c)
        out.append(raw[0])
        out.append(58)
        rest_start = 2
    else:
        for c in "file://".as_bytes():
            out.append(c)
    for i in range(rest_start, len(raw)):
        var c = raw[i]
        if c == 92 or c == 47:
            out.append(47)
        elif (
            (c >= 48 and c <= 57)
            or (c >= 65 and c <= 90)
            or (c >= 97 and c <= 122)
            or c == 45
            or c == 95
            or c == 46
            or c == 126
        ):
            out.append(c)
        else:
            out.append(37)
            out.append(hex[Int(c >> 4)])
            out.append(hex[Int(c & 0x0F)])
    return _bytes_to_string(out)


# ---- Checksums and PNG encoding ---------------------------------------------------------------


def crc32(parts: List[List[UInt8]]) -> UInt32:
    """IEEE 802.3 CRC-32 over the concatenation of `parts`."""
    var crc = UInt32(0xFFFF_FFFF)
    for part in parts:
        for byte in part:
            crc = crc ^ UInt32(byte)
            for _ in range(8):
                var mask = UInt32(0xFFFF_FFFF) if (crc & 1) != 0 else UInt32(0)
                crc = (crc >> 1) ^ (UInt32(0xEDB8_8320) & mask)
    return ~crc


def adler32(data: List[UInt8]) -> UInt32:
    comptime MOD: UInt32 = 65521
    var a: UInt32 = 1
    var b: UInt32 = 0
    for byte in data:
        a = (a + UInt32(byte)) % MOD
        b = (b + a) % MOD
    return (b << 16) | a


def _write_png_chunk(mut out: List[UInt8], kind: String, data: List[UInt8]):
    var len = UInt32(len(data))
    out.append(UInt8(len >> 24))
    out.append(UInt8((len >> 16) & 0xFF))
    out.append(UInt8((len >> 8) & 0xFF))
    out.append(UInt8(len & 0xFF))
    var k = kind.as_bytes()
    for c in k:
        out.append(c)
    for c in data:
        out.append(c)
    var crc = crc32([_str_bytes(kind), data.copy()])
    out.append(UInt8(crc >> 24))
    out.append(UInt8((crc >> 16) & 0xFF))
    out.append(UInt8((crc >> 8) & 0xFF))
    out.append(UInt8(crc & 0xFF))


def encode_rgba_as_png(width: UInt32, height: UInt32, pixels: List[UInt8]) -> Optional[List[UInt8]]:
    """Encodes RGBA pixels as an uncompressed (stored-DEFLATE) PNG, or None when invalid or
    when the PNG would exceed MAX_IMAGE_BYTES."""
    if not validate_rgba(width, height, pixels):
        return None
    var row_bytes = Int(width) * 4
    var raw_len = (row_bytes + 1) * Int(height)
    var blocks = (raw_len + 65535 - 1) // 65535
    var zlib_len = 2 + raw_len + blocks * 5 + 4
    # 8 (sig) + 25 (IHDR) + 12 + zlib_len (IDAT) + 12 (IEND)
    var total_len = 57 + zlib_len
    if total_len > MAX_IMAGE_BYTES:
        return None

    var raw = List[UInt8](capacity=raw_len)
    for r in range(Int(height)):
        raw.append(0)
        for c in range(row_bytes):
            raw.append(pixels[r * row_bytes + c])

    var zlib = List[UInt8](capacity=zlib_len)
    # Zlib header: CM=8, CINFO=7, FCHECK so that 0x7801 % 31 == 0.
    zlib.append(0x78)
    zlib.append(0x01)
    for idx in range(blocks):
        var start = idx * 65535
        var end = min(start + 65535, raw_len)
        var n = end - start
        zlib.append(UInt8(1) if idx + 1 == blocks else UInt8(0))
        zlib.append(UInt8(n & 0xFF))
        zlib.append(UInt8(n >> 8))
        var nn = (~n) & 0xFFFF
        zlib.append(UInt8(nn & 0xFF))
        zlib.append(UInt8(nn >> 8))
        for j in range(start, end):
            zlib.append(raw[j])
    var ad = adler32(raw)
    zlib.append(UInt8(ad >> 24))
    zlib.append(UInt8((ad >> 16) & 0xFF))
    zlib.append(UInt8((ad >> 8) & 0xFF))
    zlib.append(UInt8(ad & 0xFF))

    var ihdr = List[UInt8](capacity=13)
    for sh in range(24, -1, -8):
        ihdr.append(UInt8((width >> UInt32(sh)) & 0xFF))
    for sh in range(24, -1, -8):
        ihdr.append(UInt8((height >> UInt32(sh)) & 0xFF))
    ihdr.append(8)  # bit depth
    ihdr.append(6)  # colour type RGBA
    ihdr.append(0)
    ihdr.append(0)
    ihdr.append(0)

    var out = List[UInt8](capacity=total_len)
    for c in _png_sig():
        out.append(c)
    _write_png_chunk(out, "IHDR", ihdr)
    _write_png_chunk(out, "IDAT", zlib)
    _write_png_chunk(out, "IEND", List[UInt8]())
    return out^


struct Resolved(Movable):
    """Rust `(ImageFormat, Vec<u8>)`."""

    var fmt: ImageFormat
    var bytes: List[UInt8]

    def __init__(out self, fmt: ImageFormat, var bytes: List[UInt8]):
        self.fmt = fmt
        self.bytes = bytes^


def resolve_in_memory_encoded(img: NotificationImage) -> Optional[Resolved]:
    """Resolves Encoded or Rgba into (format, bytes) without touching the filesystem."""
    match img:
        case NotificationImage.Path(_):
            return None
        case NotificationImage.Encoded(mime, bytes):
            var fmt = validate_encoded(mime, bytes)
            if not fmt:
                return None
            if not validate_encoded_dimensions(fmt.value(), bytes):
                return None
            return Resolved(fmt.value(), bytes.copy())
        case NotificationImage.Rgba(w, h, pixels):
            var png = encode_rgba_as_png(w, h, pixels)
            if not png:
                return None
            return Resolved(ImageFormat.Png, png.value().copy())


def _is_absolute(path: String) -> Bool:
    return path.startswith("/")


def _file_size(path: String) -> Optional[Int]:
    try:
        return Int(Path(path).stat().st_size)
    except:
        return None


def _read_all(path: String) -> Optional[List[UInt8]]:
    try:
        return Path(path).read_bytes()
    except:
        return None


def read_validated_bytes(img: NotificationImage) -> Optional[Resolved]:
    """Reads and validates image bytes from any variant (local files within MAX_IMAGE_BYTES)."""
    match img:
        case NotificationImage.Path(path):
            var fmt = validate_local_path(path)
            if not fmt:
                return None
            if not _is_absolute(path):
                return None
            var p = Path(path)
            if not p.exists() or not p.is_file():
                return None
            var size = _file_size(path)
            if not size or size.value() == 0 or size.value() > MAX_IMAGE_BYTES:
                return None
            var bytes = _read_all(path)
            if not bytes:
                return None
            var data = bytes.value().copy()
            if len(data) == 0 or len(data) > MAX_IMAGE_BYTES:
                return None
            if not validate_encoded_dimensions(fmt.value(), data):
                return None
            return Resolved(fmt.value(), data^)
        case _:
            return resolve_in_memory_encoded(img)


# ---- Private temp files (single-threaded; the Rust statics live in TempFiles) -----------------


struct TempFiles(Movable):
    """Per-process state: the sequence counter and the ring of tracked temp files."""

    var seq: UInt64
    var tracked: List[String]

    def __init__(out self):
        self.seq = 1
        self.tracked = List[String]()


def _private_temp_dir() -> Optional[String]:
    var tmp = getenv("TMPDIR")
    if tmp.byte_length() == 0:
        tmp = "/tmp"
    if not tmp.endswith("/"):
        tmp += "/"
    var pid = external_call["getpid", Int32]()
    var dir = tmp + "rune-notify-img-" + String(Int(pid))
    if not Path(dir).is_dir():
        try:
            mkdir(dir, 0o700)
        except:
            return None
    if not Path(dir).is_dir():
        return None
    return dir


comptime _S_IFMT: Int = 0o170000
comptime _S_IFDIR: Int = 0o040000
comptime _PRIVATE_DIR_MODE: Int = 0o700
comptime _DIR_ATTEMPTS: Int = 16


struct DirId(Copyable, ImplicitlyCopyable):
    """Rust `(uid, dev, ino)` identity of a directory, as read by `lstat`."""

    var uid: Int
    var dev: Int
    var ino: Int

    def __init__(out self, uid: Int, dev: Int, ino: Int):
        self.uid = uid
        self.dev = dev
        self.ino = ino

    def __eq__(self, other: DirId) -> Bool:
        return self.uid == other.uid and self.dev == other.dev and self.ino == other.ino


def verify_private_dir(path: String, expected: Optional[DirId]) -> Optional[DirId]:
    """Rust `verify_private_dir` (unix). `path` must be a real directory (`lstat`, so a symlink
    is rejected), mode 0700, and, when `expected` is given, have the same identity."""
    try:
        var st = lstat(path)
        var mode = Int(st.st_mode)
        if (mode & _S_IFMT) != _S_IFDIR or (mode & 0o777) != _PRIVATE_DIR_MODE:
            return None
        var id = DirId(Int(st.st_uid), Int(st.st_dev), Int(st.st_ino))
        if expected and not (expected.value() == id):
            return None
        return id
    except:
        return None


def _cstr(s: String) -> List[UInt8]:
    """NUL-terminated byte copy of `s`; the caller keeps the list alive across the C call."""
    var b = s.as_bytes()
    var out = List[UInt8](length=len(b) + 1, fill=0)
    for i in range(len(b)):
        out[i] = b[i]
    return out^


def _hex64(v: UInt64) -> String:
    var digits = "0123456789abcdef".as_bytes()
    var out = List[UInt8](length=16, fill=0)
    var x = v
    for i in range(16):
        out[15 - i] = digits[Int(x & 0xF)]
        x = x >> 4
    return String(unsafe_from_utf8=Span(out))


def _random_u64() -> UInt64:
    """A name suffix. Not cryptographic: `mkdir` refuses existing names and `verify_private_dir`
    rejects symlinks and wrong owners, which is what keeps a pre-planted name harmless."""
    return random_ui64(0, 0xFFFF_FFFF_FFFF_FFFF) ^ UInt64(perf_counter_ns())


def create_private_temp_dir_in(base: String) -> Optional[String]:
    """Rust `create_cached_dir_in`: creates a fresh 0700 directory under `base` with an
    unpredictable name. `mkdir` never reuses an existing name (file, directory or symlink).
    A directory that fails `verify_private_dir` is removed and the attempt is retried."""
    var pid = Int(external_call["getpid", Int32]())
    for attempt in range(_DIR_ATTEMPTS):
        var dir = (
            base
            + "/rune-notify-img-"
            + String(pid)
            + "-"
            + _hex64(_random_u64())
            + _hex64(UInt64(attempt))
        )
        try:
            mkdir(dir, _PRIVATE_DIR_MODE)
        except:
            continue
        if verify_private_dir(dir, None):
            return dir
        var c = _cstr(dir)
        _ = external_call["rmdir", Int32, Int](Int(c.unsafe_ptr()))
        _ = len(c)  # keep the buffer alive across the C call
        return None
    return None


def _track_temp_file(mut st: TempFiles, path: String):
    st.tracked.append(path)
    while len(st.tracked) > MAX_TEMP_FILES:
        var old = st.tracked[0].copy()
        _ = st.tracked.pop(0)
        try:
            remove(old)
        except:
            pass


def materialize_temp_file(img: NotificationImage, mut st: TempFiles) -> Optional[String]:
    """Copies any validated image into a fresh private temp file with a raster extension.
    Local Path inputs are always copied so the caller's file is never moved."""
    var resolved = read_validated_bytes(img)
    if not resolved:
        return None
    var r = resolved.take()
    var dir = _private_temp_dir()
    if not dir:
        return None
    for _ in range(4):
        var seq = st.seq
        st.seq += 1
        var path = dir.value() + "/img-" + String(Int(seq)) + "." + r.fmt.extension()
        if Path(path).exists():
            continue
        try:
            Path(path).write_bytes(r.bytes)
        except:
            try:
                remove(path)
            except:
                pass
            return None
        _track_temp_file(st, path)
        return path
    return None


def resolve_local_file_path(img: NotificationImage, mut st: TempFiles) -> Optional[String]:
    """Resolves an image to a validated, existing local file: Path is checked in place,
    Encoded and Rgba are materialized into a private temp file."""
    match img:
        case NotificationImage.Path(path):
            var fmt = validate_local_path(path)
            if not fmt:
                return None
            if not _is_absolute(path):
                return None
            var p = Path(path)
            if not p.exists() or not p.is_file():
                return None
            var size = _file_size(path)
            if not size or size.value() == 0 or size.value() > MAX_IMAGE_BYTES:
                return None
            # PNG (24), GIF (10) and WebP (30) store dimensions in a fixed prefix; JPEG scans.
            var cap = MAX_IMAGE_BYTES if fmt.value() == ImageFormat.Jpeg else 30
            var full = _read_all(path)
            if not full:
                return None
            var header = List[UInt8]()
            for i in range(min(len(full.value()), cap)):
                header.append(full.value()[i])
            if not validate_encoded_dimensions(fmt.value(), header):
                return None
            return path
        case _:
            return materialize_temp_file(img, st)


# ---- Expiry TTL clamping ----------------------------------------------------------------------


struct Dur(Copyable, ImplicitlyCopyable):
    """Rust `Duration` as (whole seconds, sub-second nanoseconds)."""

    var secs: UInt64
    var nanos: UInt32

    def __init__(out self, secs: UInt64, nanos: UInt32):
        self.secs = secs
        self.nanos = nanos

    def is_zero(self) -> Bool:
        return self.secs == 0 and self.nanos == 0


def _nonzero(ttl: Optional[Dur]) -> Optional[Dur]:
    if ttl and not ttl.value().is_zero():
        return ttl.value()
    return None


def _clamp_u64(v: UInt64, lo: UInt64, hi: UInt64) -> UInt64:
    if v < lo:
        return lo
    if v > hi:
        return hi
    return v


def _millis_clamped(d: Dur, hi: UInt64) -> UInt64:
    """`as_millis().clamp(1, hi)` for a non-zero duration."""
    if d.secs > hi // 1000:
        return _clamp_u64(hi, 1, hi)
    return _clamp_u64(d.secs * 1000 + UInt64(d.nanos) // 1000000, 1, hi)


def expiry_millis_i32(ttl: Optional[Dur]) -> Optional[Int32]:
    var d = _nonzero(ttl)
    if not d:
        return None
    return Int32(_millis_clamped(d.value(), _I32_MAX))


def expiry_millis_i64(ttl: Optional[Dur]) -> Optional[Int64]:
    var d = _nonzero(ttl)
    if not d:
        return None
    return Int64(_millis_clamped(d.value(), _I64_MAX))


def expiry_millis_u32(ttl: Optional[Dur]) -> Optional[UInt32]:
    var ms = expiry_millis_i32(ttl)
    if not ms:
        return None
    return UInt32(ms.value())


def expiry_nanos_i64(ttl: Optional[Dur]) -> Optional[Int64]:
    var d = _nonzero(ttl)
    if not d:
        return None
    var v = d.value()
    if v.secs > _I64_MAX // 1000000000:
        return Int64(_I64_MAX)
    var ns = v.secs * 1000000000 + UInt64(v.nanos)
    return Int64(_clamp_u64(ns, 1, _I64_MAX))


def expiration_universal_time(now_filetime_100ns: Int64, ttl: Optional[Dur]) -> Optional[Int64]:
    """Windows UniversalTime ticks (100 ns) = now + ceil(ttl / 100 ns), saturating."""
    var d = _nonzero(ttl)
    if not d:
        return None
    var v = d.value()
    var ticks: UInt64
    if v.secs > _I64_MAX // 10000000:
        ticks = _I64_MAX
    else:
        ticks = _clamp_u64(
            v.secs * 10000000 + (UInt64(v.nanos) + 99) // 100, 1, _I64_MAX
        )
    var now = Int64(now_filetime_100ns)
    var t = Int64(ticks)
    if now > 0 and t > Int64(_I64_MAX) - now:
        return Int64(_I64_MAX)
    return now + t


# ---- Expiry tracker ---------------------------------------------------------------------------


struct ExpiryEntry(Copyable, ImplicitlyCopyable):
    var seq: UInt64
    var expires_at_ms: Optional[UInt64]

    def __init__(out self, seq: UInt64, expires_at_ms: Optional[UInt64]):
        self.seq = seq
        self.expires_at_ms = expires_at_ms


struct DeadlineKey(Copyable, ImplicitlyCopyable):
    """One row of the BTreeMap<(deadline, seq), id> in Rust, kept sorted by (deadline, seq)."""

    var deadline: UInt64
    var seq: UInt64
    var id: String

    def __init__(out self, deadline: UInt64, seq: UInt64, id: String):
        self.deadline = deadline
        self.seq = seq
        self.id = id


struct ArmResult(Movable):
    var seq: UInt64
    var expired: List[String]

    def __init__(out self, seq: UInt64, var expired: List[String]):
        self.seq = seq
        self.expired = expired^


def _millis_u64(d: Dur) -> Optional[UInt64]:
    """`as_millis()` as u64, None when it does not fit."""
    if d.secs > _I64_MAX // 1000:
        return None
    return d.secs * 1000 + UInt64(d.nanos) // 1000000


struct ExpiryTracker(Movable):
    """Per-id generation tracker that cancels stale expiry timers (see Rust doc comment)."""

    var sweep_threshold: Int
    var next_seq: UInt64
    var by_id: Dict[String, ExpiryEntry]
    var by_deadline: List[DeadlineKey]

    def __init__(out self, sweep_threshold: Int = EXPIRY_TRACKER_MAX):
        self.sweep_threshold = sweep_threshold
        self.next_seq = 1
        self.by_id = Dict[String, ExpiryEntry]()
        self.by_deadline = List[DeadlineKey]()

    def _alloc_seq(mut self) -> UInt64:
        var seq = self.next_seq
        if self.next_seq == 0xFFFF_FFFF_FFFF_FFFF:
            self.next_seq = 1
        else:
            self.next_seq += 1
        return seq

    def _insert_deadline(mut self, key: DeadlineKey):
        var pos = len(self.by_deadline)
        for i in range(len(self.by_deadline)):
            var k = self.by_deadline[i]
            if k.deadline > key.deadline or (k.deadline == key.deadline and k.seq > key.seq):
                pos = i
                break
        self.by_deadline.insert(pos, key)

    def _remove_deadline(mut self, deadline: UInt64, seq: UInt64):
        for i in range(len(self.by_deadline)):
            var k = self.by_deadline[i]
            if k.deadline == deadline and k.seq == seq:
                _ = self.by_deadline.pop(i)
                return

    def _sweep_expired_at(mut self, now_ms: UInt64, keep_seq: UInt64) -> List[String]:
        var expired = List[String]()
        while len(self.by_deadline) > 0:
            var first = self.by_deadline[0].copy()
            if first.deadline > now_ms or first.seq == keep_seq:
                break
            _ = self.by_deadline.pop(0)
            var live = False
            if first.id in self.by_id:
                live = self.by_id.get(first.id, ExpiryEntry(0, None)).seq == first.seq
            if live:
                _ = self.by_id.pop(first.id, ExpiryEntry(0, None))
                expired.append(first.id)
        return expired^

    def arm_at(mut self, id: String, now_ms: UInt64, ttl: Dur) -> ArmResult:
        """Arms a fresh generation for `id` expiring `ttl` after `now_ms`, superseding any
        previous timer for `id`; sweeps expired entries once the count exceeds the threshold."""
        var seq = self._alloc_seq()
        var ttl_ms: Optional[UInt64]
        if ttl.is_zero():
            ttl_ms = UInt64(0)
        else:
            var m = _millis_u64(ttl)
            ttl_ms = None if not m else _clamp_u64(m.value(), 1, 0xFFFF_FFFF_FFFF_FFFF)
        var expires_at: Optional[UInt64] = None
        if ttl_ms:
            var sum = now_ms + ttl_ms.value()
            if sum >= now_ms:
                expires_at = sum
        if id in self.by_id:
            var old = self.by_id.get(id, ExpiryEntry(0, None))
            if old.expires_at_ms:
                self._remove_deadline(old.expires_at_ms.value(), old.seq)
        self.by_id[id] = ExpiryEntry(seq, expires_at)
        if expires_at:
            self._insert_deadline(DeadlineKey(expires_at.value(), seq, id))
        var expired = List[String]()
        if len(self.by_id) > self.sweep_threshold:
            expired = self._sweep_expired_at(now_ms, seq)
        return ArmResult(seq, expired^)

    def cancel(mut self, id: String):
        if id in self.by_id:
            var old = self.by_id.pop(id, ExpiryEntry(0, None))
            if old.expires_at_ms:
                self._remove_deadline(old.expires_at_ms.value(), old.seq)

    def complete(mut self, id: String, seq: UInt64) -> Bool:
        """Consumes (id, seq) if it is still the active generation."""
        if id not in self.by_id:
            return False
        var entry = self.by_id.get(id, ExpiryEntry(0, None))
        if seq == 0 or entry.seq != seq:
            return False
        _ = self.by_id.pop(id, ExpiryEntry(0, None))
        if entry.expires_at_ms:
            self._remove_deadline(entry.expires_at_ms.value(), seq)
        return True

    def len(self) -> Int:
        return len(self.by_id)
