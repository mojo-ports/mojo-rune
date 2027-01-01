# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-media-av/src/recorder/format.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Recording formats, container extensions, MIME types, and validated `RecorderConfig`.

Deviations: Rust `Path`/`PathBuf` become `String` paths (the extension is the text after the last
`.` in the final `/`-separated component, and a leading dot or empty stem has no extension).
Rust `Duration` becomes whole nanoseconds in `UInt64`. `Option<Duration>` and `Option<String>`
become `Optional[...]`. `validate()` returns `Error` through `raises` instead of `Result<(), String>`.
`web_mime_candidates` returns a `List[String]`. The `#[non_exhaustive]` attribute has no
equivalent here. Recorder types are not yet ported (see step 154.12), so the doc-links to them are
not carried over.
"""

from std.collections import Optional


comptime MIN_RECORD_SAMPLE_RATE: UInt32 = 8000
"""Minimum supported recording sample rate in Hz."""
comptime MAX_RECORD_SAMPLE_RATE: UInt32 = 192000
"""Maximum supported recording sample rate in Hz."""
comptime DEFAULT_RECORD_SAMPLE_RATE: UInt32 = 44100
"""Default recording sample rate in Hz."""
comptime DEFAULT_RECORD_CHANNELS: UInt16 = 1
"""Default recording channel count (mono)."""
comptime MAX_RECORD_CHANNELS: UInt16 = 2
"""Maximum supported recording channel count (stereo)."""

comptime NANOS_PER_SEC: UInt64 = 1_000_000_000

comptime FORMAT_AAC: Int = 0
comptime FORMAT_WAV: Int = 1
comptime FORMAT_OPUS_WEBM: Int = 2


def _lower_ascii(s: String) -> String:
    return String(s.lower())


def _path_extension(path: String) -> Optional[String]:
    """Rust `Path::extension`: text after the last dot of the final component, if any.

    A component with no dot, a leading-dot-only name (`.bashrc`), or a trailing dot has none."""
    var name_start = 0
    var bytes = path.as_bytes()
    for i in range(len(bytes)):
        if bytes[i] == 47:  # '/'
            name_start = i + 1
    var dot = -1
    for i in range(name_start, len(bytes)):
        if bytes[i] == 46:  # '.'
            dot = i
    if dot <= name_start or dot == len(bytes) - 1:
        return Optional[String]()
    return Optional[String](String(StringSpan(unsafe_from_utf8=bytes[dot + 1 :])))


def _strip_extension(path: String) -> String:
    """`path` without its final extension (Rust `with_extension` replaces the extension)."""
    var ext = _path_extension(path)
    if not ext:
        return path
    var cut = path.byte_length() - ext.value().byte_length() - 1
    return String(StringSpan(unsafe_from_utf8=path.as_bytes()[:cut]))


def _ext_in(ext: String, options: List[String]) -> Bool:
    for o in options:
        if ext == o:
            return True
    return False


@fieldwise_init
struct RecordFormat(Copyable, ImplicitlyCopyable, Equatable):
    """The file format a recorder writes. Rust `RecordFormat`."""

    var tag: Int

    @staticmethod
    def aac() -> RecordFormat:
        """AAC in an MPEG-4 container (`.m4a`), high quality: about 1 MB a minute, mono."""
        return RecordFormat(FORMAT_AAC)

    @staticmethod
    def wav() -> RecordFormat:
        """16-bit PCM WAV: about 5 MB a minute at 44.1 kHz mono."""
        return RecordFormat(FORMAT_WAV)

    @staticmethod
    def opus_webm() -> RecordFormat:
        """Opus audio in a WebM/Matroska container (`.webm`)."""
        return RecordFormat(FORMAT_OPUS_WEBM)

    def __eq__(self, other: RecordFormat) -> Bool:
        return self.tag == other.tag

    def extension(self) -> String:
        """Default lowercase file extension (without leading dot) for this format."""
        if self.tag == FORMAT_AAC:
            return "m4a"
        if self.tag == FORMAT_WAV:
            return "wav"
        return "webm"

    def mime_type(self) -> String:
        """Primary MIME type for this format."""
        if self.tag == FORMAT_AAC:
            return "audio/mp4"
        if self.tag == FORMAT_WAV:
            return "audio/wav"
        return "audio/webm;codecs=opus"

    def web_mime_candidates(self) -> List[String]:
        """Ordered browser `MediaRecorder` MIME candidates, most specific first."""
        if self.tag == FORMAT_OPUS_WEBM:
            return ["audio/webm;codecs=opus", "audio/webm", "audio/mp4"]
        if self.tag == FORMAT_AAC:
            return [
                "audio/mp4;codecs=mp4a.40.2",
                "audio/mp4",
                "audio/webm;codecs=opus",
                "audio/webm",
            ]
        return ["audio/wav", "audio/webm;codecs=opus", "audio/webm", "audio/mp4"]

    @staticmethod
    def from_path(path: String) -> RecordFormat:
        """Infers a format from the extension: `.wav` is WAV, `.webm`/`.weba` is Opus/WebM,
        and everything else (including no extension) is AAC."""
        var ext = _path_extension(path)
        if not ext:
            return RecordFormat.aac()
        var e = _lower_ascii(ext.value())
        if e == "wav":
            return RecordFormat.wav()
        if e == "webm" or e == "weba":
            return RecordFormat.opus_webm()
        return RecordFormat.aac()

    def with_extension(self, path: String) -> String:
        """Returns `path` with an extension compatible with `self`. A compatible extension keeps
        its casing; otherwise the extension is replaced with `extension()`."""
        var ext = _path_extension(path)
        var keep = List[String]()
        var want: String
        if self.tag == FORMAT_AAC:
            keep.append("m4a")
            keep.append("mp4")
            want = "m4a"
        elif self.tag == FORMAT_WAV:
            keep.append("wav")
            want = "wav"
        else:
            keep.append("webm")
            keep.append("weba")
            want = "webm"
        if ext and _ext_in(_lower_ascii(ext.value()), keep):
            return path
        return _strip_extension(path) + "." + want


def max_frames_for(secs: UInt64, nanos: UInt32, sample_rate: UInt32) -> UInt64:
    """Exact whole-frame cap for a duration at `sample_rate` Hz (`floor(duration * rate)`).

    Deviation: the Rust version widens to `u128`; here the product is split into whole seconds
    (saturating) plus a fraction whose operands fit in `UInt64`."""
    if sample_rate == 0:
        return 0
    var rate = UInt64(sample_rate)
    var whole: UInt64
    if secs > UInt64.max // rate:
        whole = UInt64.max
    else:
        whole = secs * rate
    var frac = UInt64(nanos) * rate // NANOS_PER_SEC
    if whole > UInt64.max - frac:
        return UInt64.max
    return whole + frac


def clean_device_id(raw: String) -> Optional[String]:
    """Strips NUL bytes and surrounding whitespace from an input device ID, or `None` when
    empty."""
    var kept = String()
    for c in raw.codepoint_slices():
        if String(c) != "\0":
            kept += String(c)
    var trimmed = String(kept.strip())
    if trimmed.byte_length() == 0:
        return Optional[String]()
    return Optional[String](trimmed)


@fieldwise_init
struct RecorderConfig(Copyable, ImplicitlyCopyable):
    """Output format, sample rate, channel count, optional input device ID, and production
    controls. Rust `RecorderConfig`; the builder methods become `with_*` methods that take and
    return the config by value."""

    var format: RecordFormat
    var sample_rate: UInt32
    var channels: UInt16
    var device_id: Optional[String]
    var require_device: Bool
    var private_file: Bool
    var max_duration_secs: UInt64
    var max_duration_nanos: UInt32
    var has_max_duration: Bool

    @staticmethod
    def new(format: RecordFormat) -> RecorderConfig:
        """44.1 kHz mono on the system default input."""
        return RecorderConfig(
            format,
            DEFAULT_RECORD_SAMPLE_RATE,
            DEFAULT_RECORD_CHANNELS,
            Optional[String](),
            False,
            False,
            0,
            0,
            False,
        )

    @staticmethod
    def default() -> RecorderConfig:
        return RecorderConfig.new(RecordFormat.aac())

    def with_format(self, format: RecordFormat) -> RecorderConfig:
        var c = self.copy()
        c.format = format
        return c^

    def with_sample_rate(self, hz: UInt32) -> RecorderConfig:
        var c = self.copy()
        c.sample_rate = hz
        return c^

    def with_channels(self, channels: UInt16) -> RecorderConfig:
        var c = self.copy()
        c.channels = channels
        return c^

    def with_device_id(self, id: String) -> RecorderConfig:
        """Empty or whitespace-only IDs reset to the default input."""
        var c = self.copy()
        c.device_id = clean_device_id(id)
        return c^

    def with_require_device(self, require: Bool) -> RecorderConfig:
        var c = self.copy()
        c.require_device = require
        return c^

    def with_private_file(self, private: Bool) -> RecorderConfig:
        var c = self.copy()
        c.private_file = private
        return c^

    def with_max_duration(self, secs: UInt64, nanos: UInt32) -> RecorderConfig:
        var c = self.copy()
        c.max_duration_secs = secs
        c.max_duration_nanos = nanos
        c.has_max_duration = True
        return c^

    def validate(self) raises:
        """Checks `sample_rate`, `channels`, `device_id`, and `max_duration`."""
        if self.sample_rate < MIN_RECORD_SAMPLE_RATE or self.sample_rate > MAX_RECORD_SAMPLE_RATE:
            raise Error(
                "invalid sample rate "
                + String(self.sample_rate)
                + " Hz (expected "
                + String(MIN_RECORD_SAMPLE_RATE)
                + "..="
                + String(MAX_RECORD_SAMPLE_RATE)
                + ")"
            )
        if self.channels < 1 or self.channels > MAX_RECORD_CHANNELS:
            raise Error(
                "invalid channel count "
                + String(self.channels)
                + " (expected 1..="
                + String(MAX_RECORD_CHANNELS)
                + ")"
            )
        if self.device_id:
            var id = self.device_id.value()
            for b in id.as_bytes():
                if b == 0:
                    raise Error("device_id must not contain NUL bytes")
            if id.strip().byte_length() == 0:
                raise Error("device_id must not be empty or whitespace")
        if self.has_max_duration and self.max_duration_secs == 0 and self.max_duration_nanos == 0:
            raise Error("max_duration must be greater than zero")
