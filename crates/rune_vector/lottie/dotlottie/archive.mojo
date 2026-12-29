# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-vector/src/lottie/dotlottie.rs (`DotLottieArchive`)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""`DotLottieArchive`: an unpacked, validated `.lottie` (dotLottie v1/v2) ZIP archive.

Ported here (78.9, so `dotlottie.rs` can import it without a back edge): `open`, `open_with_limits`,
`manifest`, `version`, `animation_ids`, `default_animation_id`, `total_decompressed_bytes`,
`entry_names`, `animation_json`, `image_paths`, `image_bytes`.

Deferred (one reason each):
- `load_default*`, `load_animation*`, `load_animation_with_resolver`: need `parse_lottie_slice_with_resolver`
  (lower/ layer stage, 78.11) and the `dyn FnMut` resolver, which Mojo 1.3 cannot express yet.

Error convention: functions that can reject input take `mut err: LottieError` and return `Optional`.
`image_bytes` returns `None` both for a missing entry (with `err` untouched) and for a rejected path
(with `err` set); check `err.kind` to tell them apart.
"""

from rune_vector.lottie.deflate import archive_size
from rune_vector.lottie.dotlottie.manifest import parse_manifest, validate_animation_id
from rune_vector.lottie.dotlottie.mod import (
    DOTLOTTIE_V2,
    DotLottieLimits,
    DotLottieManifest,
    DotLottieVersion,
)
from rune_vector.lottie.limits import ERR_ANIMATION_NOT_FOUND, ERR_INVALID_MANIFEST, LottieError
from rune_vector.lottie.zip import ZipEntries, read_zip_archive, validate_relative_path


@fieldwise_init
struct DotLottieArchive(Copyable, Movable):
    """An unpacked, validated `.lottie` archive: manifest, inflated entries and the limits in force."""

    var manifest: DotLottieManifest
    var entries: ZipEntries
    var limits: DotLottieLimits

    @staticmethod
    def open(bytes: List[UInt8], mut err: LottieError) -> Optional[DotLottieArchive]:
        """Opens and validates a `.lottie` archive with default `DotLottieLimits`."""
        return DotLottieArchive.open_with_limits(bytes, DotLottieLimits.default(), err)

    @staticmethod
    def open_with_limits(
        bytes: List[UInt8], limits: DotLottieLimits, mut err: LottieError
    ) -> Optional[DotLottieArchive]:
        """Opens and validates a `.lottie` archive with explicit `DotLottieLimits`."""
        var entries_opt = read_zip_archive(bytes, limits, err)
        if not entries_opt:
            return None
        var entries = entries_opt.value().copy()
        var manifest_opt_bytes = entries.files.get("manifest.json")
        if not manifest_opt_bytes:
            err = LottieError(ERR_INVALID_MANIFEST, "missing manifest.json in .lottie archive")
            return None
        var manifest_bytes = manifest_opt_bytes.value().copy()
        if len(manifest_bytes) > limits.max_manifest_bytes:
            err = archive_size(len(manifest_bytes), limits.max_manifest_bytes)
            return None
        var manifest_opt = parse_manifest(manifest_bytes, entries, limits, err)
        if not manifest_opt:
            return None
        return DotLottieArchive(manifest_opt.value().copy(), entries^, limits)

    def version(self) -> DotLottieVersion:
        """Detected dotLottie specification version (`V1` or `V2`)."""
        return self.manifest.version

    def animation_ids(self) -> List[String]:
        """Animation identifiers declared in `manifest.json`, in manifest order."""
        var out = List[String]()
        for i in range(len(self.manifest.animations)):
            out.append(self.manifest.animations[i].id)
        return out^

    def default_animation_id(self) -> Optional[String]:
        """`initial.animation` (v2, when it names an entry), else the first animation id."""
        return self.manifest.default_animation_id()

    def total_decompressed_bytes(self) -> Int:
        """Total decompressed bytes retained by this unpacked archive."""
        return self.entries.total_decompressed_bytes

    def entry_names(self) -> List[String]:
        """Normalized relative paths of all file entries, in central-directory order."""
        return self.entries.order.copy()

    def animation_json(self, id: String, mut err: LottieError) -> Optional[List[UInt8]]:
        """Raw UTF-8 JSON bytes for animation `id`; `None` with `err` set when the id is unsafe
        or no matching entry exists."""
        var clean_opt = validate_animation_id(id, err)
        if not clean_opt:
            return None
        var clean = clean_opt.value()
        var dirs = List[String]()
        if self.manifest.version.code == DOTLOTTIE_V2:
            dirs.append("a/")
            dirs.append("animations/")
        else:
            dirs.append("animations/")
            dirs.append("a/")
        for d in dirs:
            var found = self.entries.files.get(d + clean + ".json")
            if found:
                return found.value().copy()
        err = LottieError.animation_not_found(clean)
        return None

    def image_paths(self) -> List[String]:
        """Normalized paths of embedded image entries (`i/` or `images/`)."""
        var out = List[String]()
        for p in self.entries.order:
            if p.startswith("i/") or p.startswith("images/"):
                out.append(p)
        return out^

    def image_bytes(self, path: String, mut err: LottieError) -> Optional[List[UInt8]]:
        """Raw bytes of an embedded image, looked up by relative path, then by file name under
        the version's image directory. `None` when absent, or with `err` set when `path` is unsafe."""
        var clean_opt = validate_relative_path(path, err)
        if not clean_opt:
            return None
        var clean = clean_opt.value()
        var direct = self.entries.files.get(clean)
        if direct:
            return direct.value().copy()
        var parts = clean.split("/")
        var file_name = String(parts[len(parts) - 1])
        var prefixes = List[String]()
        if self.manifest.version.code == DOTLOTTIE_V2:
            prefixes.append("i/")
            prefixes.append("images/")
        else:
            prefixes.append("images/")
            prefixes.append("i/")
        for p in prefixes:
            var hit = self.entries.files.get(p + file_name)
            if hit:
                return hit.value().copy()
        return None
