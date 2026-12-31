# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-update/src/model.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Core pure data types shared across feeds, state machines, archives, and binary delta patches.

Deviations:
- Rust enums without payload are Mojo `enum`s; enums with payload are `union`s (positional payloads).
- `Checksum` digests are `List[UInt8]` (fixed `[u8; N]` arrays are not usable in Mojo 1.3 here).
  Length is checked on parse (32 for sha256, 64 for sha512), as upstream does.
- `UpdateError` is `raise Error(msg)` with the same message text as upstream's Display impl. The
  Rust `UpdateErrorKind` classification is not kept (no caller in this file needs it); kind-specific
  constructors (`downgrade`, `equivocation`) return the formatted message.
- `Option<T>` is `Optional[T]`. `Option<&DeltaPatch>` returns a copy of the patch.
- `PatchFormat::magic` returns the 8 magic bytes as a `String` (ASCII), not `&[u8; 8]`.
- `Payload.select_delta` takes `Optional[String]` for `installed_sha256`, as upstream takes `Option<&str>`.
"""


def _ascii_lower(s: String) -> String:
    var out = String()
    for b in s.as_bytes():
        if b >= 65 and b <= 90:
            out += chr(Int(b) + 32)
        else:
            out += chr(Int(b))
    return out


def _hex_nibble(b: UInt8) -> Int:
    """Value of one hex digit, or -1 when the byte is not a hex digit."""
    if b >= 48 and b <= 57:
        return Int(b) - 48
    if b >= 97 and b <= 102:
        return Int(b) - 97 + 10
    if b >= 65 and b <= 70:
        return Int(b) - 65 + 10
    return -1


def encode_hex(bytes: List[UInt8]) -> String:
    """Lowercase hexadecimal of `bytes` (two characters per byte)."""
    comptime HEX = "0123456789abcdef"
    var hex = HEX.as_bytes()
    var out = String()
    for b in bytes:
        out += chr(Int(hex[Int(b) >> 4]))
        out += chr(Int(hex[Int(b) & 0x0F]))
    return out


def _decode_hex(hex: String, n_bytes: Int, label: String) raises -> List[UInt8]:
    var src = hex.as_bytes()
    if len(src) != n_bytes * 2:
        raise Error(
            label
            + " digest must be "
            + String(n_bytes * 2)
            + " hex characters, got "
            + String(len(src))
        )
    var out = List[UInt8]()
    for i in range(n_bytes):
        var hi = _hex_nibble(src[2 * i])
        var lo = _hex_nibble(src[2 * i + 1])
        if hi < 0 or lo < 0:
            raise Error(label + " digest contains non-hex character")
        out.append(UInt8(hi * 16 + lo))
    return out^


enum TargetOs(Copyable, ImplicitlyCopyable, Equatable):
    """Desktop operating system targeted by an update payload."""

    case Linux
    case Macos
    case Windows

    @staticmethod
    def current() -> Optional[TargetOs]:
        """Compile-time desktop OS. This port targets macOS arm64, so it is Macos."""
        return TargetOs.Macos

    def as_str(self) -> String:
        if self == TargetOs.Linux:
            return "linux"
        if self == TargetOs.Macos:
            return "darwin"
        return "windows"


enum TargetArch(Copyable, ImplicitlyCopyable, Equatable):
    """CPU architecture targeted by an update payload."""

    case X86_64
    case Aarch64

    @staticmethod
    def current() -> Optional[TargetArch]:
        """Compile-time architecture. This port targets macOS arm64, so it is Aarch64."""
        return TargetArch.Aarch64

    def as_str(self) -> String:
        if self == TargetArch.X86_64:
            return "x86_64"
        return "aarch64"


enum LinuxPkgKind(Copyable, ImplicitlyCopyable, Equatable):
    """Linux packaging flavor governing whether in-app atomic self-update or external download applies."""

    case AppImage
    case Unpacked
    case Deb
    case Rpm
    case Flatpak
    case Unknown


union InstallKind(Copyable, ImplicitlyCopyable):
    """Detected installation layout of the running application."""

    case MacosApp()
    case WindowsBundle()
    case WindowsThinBundle()
    case Linux(LinuxPkgKind)


@fieldwise_init
struct TargetPlatform(Copyable, ImplicitlyCopyable):
    """Full target descriptor combining OS, CPU architecture, and installation layout."""

    var os: TargetOs
    var arch: TargetArch
    var install: InstallKind

    def target_key(self) -> String:
        """Canonical feed target key (e.g. "darwin-aarch64", "windows-x86_64", "linux-x86_64")."""
        if self.os == TargetOs.Macos:
            if self.arch == TargetArch.Aarch64:
                return "darwin-aarch64"
            return "darwin-x86_64"
        if self.os == TargetOs.Windows:
            if self.arch == TargetArch.X86_64:
                return "windows-x86_64"
            return "windows-aarch64"
        if self.arch == TargetArch.X86_64:
            return "linux-x86_64"
        return "linux-aarch64"


@fieldwise_init
struct Checksum(Copyable, ImplicitlyCopyable):
    """Cryptographic digest carried on release payloads and binary delta patches.

    Deviation: a struct (algorithm code plus canonical lowercase hex) instead of a union, because
    `List[UInt8]` payloads of a union are not ImplicitlyCopyable in Mojo 1.3.
    """

    var algorithm: String
    var hex: String


def checksum_from_hex_sha256(hex: String) raises -> Checksum:
    """Parses a 64-character hexadecimal SHA-256 digest (either case)."""
    var raw = _decode_hex(hex, 32, "sha256")
    return Checksum("sha256", encode_hex(raw))


def checksum_from_hex_sha512(hex: String) raises -> Checksum:
    """Parses a 128-character hexadecimal SHA-512 digest (either case)."""
    var raw = _decode_hex(hex, 64, "sha512")
    return Checksum("sha512", encode_hex(raw))


def checksum_parse_tagged(s: String) raises -> Checksum:
    """Parses a tagged digest ("sha256:<hex>" or "sha512:<hex>")."""
    var parts = s.split(":", 1)
    if len(parts) != 2:
        raise Error("checksum must use '<alg>:<hex>' format")
    var alg = String(parts[0])
    var hex = String(parts[1])
    if alg == "sha256":
        return checksum_from_hex_sha256(hex)
    if alg == "sha512":
        return checksum_from_hex_sha512(hex)
    raise Error("unsupported checksum algorithm: " + alg)


def checksum_bytes(c: Checksum) raises -> List[UInt8]:
    """Raw digest bytes (decoded from the canonical hex)."""
    return _decode_hex(c.hex, len(c.hex) // 2, c.algorithm)


def checksum_algorithm(c: Checksum) -> String:
    """Returns "sha256" or "sha512"."""
    return c.algorithm


def checksum_to_hex(c: Checksum) -> String:
    """Lowercase hexadecimal digest without an algorithm prefix."""
    return c.hex


def checksum_to_tagged_string(c: Checksum) -> String:
    """Returns "<alg>:<lowercase-hex>"."""
    return c.algorithm + ":" + c.hex


enum PayloadFormat(Copyable, ImplicitlyCopyable, Equatable):
    """Container format of a full update payload."""

    case TarZst
    case Zip
    case AppImage
    case Installer
    case RawBinary


enum PatchFormat(Copyable, ImplicitlyCopyable, Equatable):
    """Wire format of a bundle-level binary delta patch.

    Both `rnpatch-v1` (`RNPATCH1`) and legacy `ocpatch-v1` (`OCPTCH01`) share the exact wire
    framing, differing only in their 8-byte magic and manifest `format` tag (which must match).
    """

    case RunePatchV1
    case OcPatchV1

    @staticmethod
    def default() -> PatchFormat:
        return PatchFormat.RunePatchV1

    def as_str(self) -> String:
        if self == PatchFormat.RunePatchV1:
            return "rnpatch-v1"
        return "ocpatch-v1"

    def magic(self) -> String:
        if self == PatchFormat.RunePatchV1:
            return "RNPATCH1"
        return "OCPTCH01"

    @staticmethod
    def from_magic(magic: String) -> Optional[PatchFormat]:
        if magic == "RNPATCH1":
            return PatchFormat.RunePatchV1
        if magic == "OCPTCH01":
            return PatchFormat.OcPatchV1
        return None

    @staticmethod
    def from_format_name(name: String) -> Optional[PatchFormat]:
        if name == "rnpatch-v1":
            return PatchFormat.RunePatchV1
        if name == "ocpatch-v1":
            return PatchFormat.OcPatchV1
        return None


@fieldwise_init
struct DeltaPatch(Copyable, ImplicitlyCopyable):
    """Metadata describing an available binary delta patch from an installed build to a target release."""

    var format: PatchFormat
    var url: String
    var size: UInt64
    var checksum: Checksum
    var from_sha256: String
    var to_sha256: String
    var from_version: Optional[String]
    var signature: Optional[String]


@fieldwise_init
struct Payload(Copyable):
    """Downloadable release payload plus any optional binary delta patches targeting it."""

    var format: PayloadFormat
    var url: String
    var size: UInt64
    var checksum: Checksum
    var signature: Optional[String]
    var deltas: List[DeltaPatch]

    def select_delta(
        self, installed_sha256: Optional[String], running_version: String
    ) -> Optional[DeltaPatch]:
        """Selects the best applicable delta patch for the installed or staged build.

        Ignores zero-byte patches and patches not strictly smaller than the full archive. Prefers an
        ASCII case-insensitive `from_sha256` match when `installed_sha256` is known and non-empty,
        then falls back to `from_version == running_version` when running_version is non-empty.
        """
        if installed_sha256:
            var sha = _ascii_lower(installed_sha256.value())
            if sha != "":
                for p in self.deltas:
                    if p.size > 0 and p.size < self.size and _ascii_lower(p.from_sha256) == sha:
                        return p.copy()
        if running_version != "":
            for p in self.deltas:
                if p.size > 0 and p.size < self.size and p.from_version:
                    if p.from_version.value() == running_version:
                        return p.copy()
        return None


union DeliveryMode(Copyable, ImplicitlyCopyable):
    """How an offered update will be delivered to the user."""

    # InAppRestart: download and stage in place, then restart into the new bundle.
    case InAppRestart()
    # ExternalDownload: open an external browser download URL for manual installation.
    case ExternalDownload(String)
    # AlreadyInstalled: already published at the install location; this process still runs the old image.
    case AlreadyInstalled()


enum BuildChannel(Copyable, ImplicitlyCopyable, Equatable):
    """Build release channel governing background ready-refresh cooldowns and feed routing.

    Only `Dev` uses the 6-hour background ready-refresh cooldown; `Beta`, `Stable`, `Local`, and
    `Other` keep the 1-hour refresh cadence.
    """

    case Dev
    case Beta
    case Stable
    case Local
    case Other

    @staticmethod
    def parse(channel: String) -> BuildChannel:
        if channel == "dev":
            return BuildChannel.Dev
        if channel == "beta":
            return BuildChannel.Beta
        if channel == "stable":
            return BuildChannel.Stable
        if channel == "local":
            return BuildChannel.Local
        return BuildChannel.Other

    def as_str(self) -> String:
        if self == BuildChannel.Dev:
            return "dev"
        if self == BuildChannel.Beta:
            return "beta"
        if self == BuildChannel.Stable:
            return "stable"
        if self == BuildChannel.Local:
            return "local"
        return "other"

    def default_feed_channel(self) -> String:
        """Maps the build channel onto its default feed channel (`stable` stays `stable`; others track `dev`)."""
        if self == BuildChannel.Stable:
            return "stable"
        return "dev"


@fieldwise_init
struct UpdateOffer(Copyable):
    """A parsed, candidate update release returned by a feed adapter."""

    var version: String
    var channel: BuildChannel
    var sequence: Optional[UInt64]
    var notes: Optional[String]
    var delivery: DeliveryMode
    var payload: Optional[Payload]


union StagePhase(Copyable, ImplicitlyCopyable):
    """Fine-grained staging progress reported off the UI thread."""

    case Idle()
    case Downloading(UInt64, Optional[UInt64])
    case Verifying()
    case ApplyingDelta(UInt64, UInt64)
    case Unpacking(UInt64, Optional[UInt64])
    case Warming()
    case Ready()


def downgrade_message(current: UInt64, offered: UInt64) -> String:
    """Message text of the release rollback rejection."""
    return (
        "release sequence rollback rejected ("
        + String(offered)
        + " < "
        + String(current)
        + ")"
    )


def equivocation_message(sequence: UInt64) -> String:
    """Message text of the release equivocation rejection."""
    return "release equivocation rejected for sequence " + String(sequence)
