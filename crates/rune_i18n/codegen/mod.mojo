# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/codegen.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Build-time generation of a `Catalog` from JSON.

The folder holds `locales.json` and one subfolder per layer (see upstream for the format).
`<layer>/<id>.json` is a flat object of key to message; a later layer's message replaces an earlier
one's. The first locale is the source: its keys are the catalog's keys.

Port notes: `io::Result` is `raises Error`; the text of an error is upstream's (a missing
`locales.json` is `<path>: <os message>` only by its prefix). The `cargo:rerun-if-changed` lines upstream
prints are not printed (no cargo). `BTreeMap`/`BTreeSet` are `Dict`s whose keys are sorted on demand
(`_sorted_keys`); `resolve_rtl_fallback` takes data instead of closures (see catalog/mod.mojo). `Options`
is a struct: `later` is an `Optional[Bool]`, `pseudo` an `Optional[Pseudo]`. `Pseudo.is_active` reads
`PROFILE` and `CARGO_CFG_DEBUG_ASSERTIONS` here. Rust `{:?}` on a `&str` is `rust_debug_str`
(escapes `"` `\\` control characters and the invisible or combining code points Rust does not print).
The generated file is still Rust source text (`i18n.rs`), byte-identical to upstream's.
"""

from std.os import getenv, makedirs
from std.pathlib import Path
from rune_i18n.catalog.mod import FallbackChain, fallback_parents, resolve_rtl_fallback
from rune_i18n.catalog.spans import blob
from rune_i18n.codegen.pseudo import Pseudo, derive_ar_xb, derive_en_xa
from rune_i18n.codegen.sha256 import sha256_16
from rune_i18n.format.mod import plural_all, plural_name
from rune_i18n.icu.mod import validate_icu
from rune_i18n.packed_keys import encode, find_sorted
from rune_json.cursor import node_to_value
from rune_json.parser import ParseOptions, parse_with
from rune_json.value import Value
from rune_json.writer import JsonWriter, to_string


struct Options(Copyable, ImplicitlyCopyable):
    var later: Optional[Bool]
    var icu: Bool
    var pseudo: Optional[Pseudo]

    def __init__(out self):
        self.later = None
        self.icu = False
        self.pseudo = None

    @staticmethod
    def new() -> Options:
        return Options()

    def with_later(self, later: Bool) -> Options:
        var o = self
        o.later = Optional[Bool](later)
        return o

    def with_icu(self, icu: Bool) -> Options:
        var o = self
        o.icu = icu
        return o

    def with_pseudo(self, pseudo: Pseudo) -> Options:
        var o = self
        o.pseudo = Optional[Pseudo](pseudo)
        return o


@fieldwise_init
struct Locale(Copyable):
    var id: String
    var tag: String
    var label: String
    var rtl: Bool


@fieldwise_init
struct LocaleAssets(Copyable):
    var txt_file: String
    var txt_asset: String
    var txt_hash: String
    var spans_file: String
    var spans_asset: String
    var spans_hash: String


@fieldwise_init
struct EmbeddedOffsets(Copyable):
    var text: List[Int]
    var spans: List[Int]


def generate(dir: String, out_dir: String) raises:
    """Reads the catalogs in `dir` and writes `i18n.rs` to `out_dir` (blobs and `manifest.json` in
    `out_dir/i18n/`)."""
    generate_with(dir, out_dir, Options())


def is_browser_target(arch: Optional[String], os: Optional[String]) -> Bool:
    """True only for browser WebAssembly (`wasm32-unknown-unknown`)."""
    if not arch or not os:
        return False
    return arch.value() == "wasm32" and os.value() == "unknown"


def generate_later(dir: String, out_dir: String) raises:
    generate_with(dir, out_dir, Options().with_later(True))


def _env_opt(name: String) -> Optional[String]:
    var v = getenv(name)
    if v.byte_length() == 0:
        return None
    return Optional[String](v)


def generate_with(dir: String, out_dir: String, options: Options) raises:
    var later: Bool
    if options.later:
        later = options.later.value()
    else:
        later = is_browser_target(_env_opt("CARGO_CFG_TARGET_ARCH"), _env_opt("CARGO_CFG_TARGET_OS"))
    _write(dir, out_dir, later, options)


def _invalid(message: String) -> Error:
    return Error(message)


def _read_bytes(path: String) raises -> List[UInt8]:
    with open(path, "r") as f:
        return f.read_bytes()


def _read_json(path: String) raises -> Value:
    if not Path(path).exists():
        raise Error(path + ": No such file or directory (os error 2)")
    var bytes: List[UInt8]
    try:
        bytes = _read_bytes(path)
    except e:
        raise Error(path + ": " + String(e))
    try:
        var tape = parse_with(bytes, ParseOptions())
        return node_to_value(tape, 0)
    except e:
        raise Error(path + ": " + String(e))


def _write_if_changed(path: String, bytes: List[UInt8]) raises:
    if Path(path).exists():
        var cur = _read_bytes(path)
        if len(cur) == len(bytes):
            var same = True
            for i in range(len(bytes)):
                if cur[i] != bytes[i]:
                    same = False
                    break
            if same:
                return
    with open(path, "w") as f:
        f.write_bytes(bytes)


def _bytes_of(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _sorted_keys(d: Dict[String, String]) -> List[String]:
    var keys = List[String]()
    for item in d.items():
        keys.append(item.key)
    sort(keys)
    return keys^


def _ends_with(s: String, suffix: String) -> Bool:
    return s.endswith(suffix)


def _is_id_char(c: UInt8) -> Bool:
    return (c >= 48 and c <= 57) or (c >= 65 and c <= 90) or (c >= 97 and c <= 122) or c == 45 or c == 95


def _rfind_dot(s: String) -> Int:
    var bs = s.as_bytes()
    var i = len(bs) - 1
    while i >= 0:
        if bs[i] == 46:
            return i
        i -= 1
    return -1


def _locales(manifest: Value) raises -> List[Locale]:
    var list_opt = manifest.get("locales")
    if not list_opt or not list_opt.value().is_array() or list_opt.value().len() == 0:
        raise _invalid("locales.json lists no locales")
    var out = List[Locale]()
    var items = list_opt.value().items.copy()
    for entry in items:
        var id_opt = Optional[String](None)
        var idv = entry.get("id")
        if idv:
            id_opt = idv.value().as_str()
        var ok = False
        if id_opt:
            ok = True
            for c in id_opt.value().as_bytes():
                if not _is_id_char(c):
                    ok = False
                    break
        if not ok:
            var shown = String("?")
            try:
                shown = to_string(entry)
            except:
                pass
            raise _invalid("locale entry " + shown + " needs an id of letters, digits, - or _")
        var id = id_opt.value()
        var tag = id
        var tv = entry.get("tag")
        if tv and tv.value().as_str():
            tag = tv.value().as_str().value()
        var label = id
        var lv = entry.get("label")
        if lv and lv.value().as_str():
            label = lv.value().as_str().value()
        var rtl = False
        var rv = entry.get("rtl")
        if rv and rv.value().as_bool():
            rtl = rv.value().as_bool().value()
        out.append(Locale(id, tag, label, rtl))
    return out^


def _write(dir: String, out_dir: String, later: Bool, options: Options) raises:
    var manifest_path = dir + "/locales.json"
    var manifest = _read_json(manifest_path)
    var layers = List[String]()
    var lv = manifest.get("layers")
    if lv and lv.value().is_array():
        for it in lv.value().items:
            var s = it.as_str()
            if s:
                layers.append(s.value())
    var locales = _locales(manifest)

    var messages = List[Dict[String, String]]()
    for locale in locales:
        var merged = Dict[String, String]()
        for layer in layers:
            var path = dir + "/" + layer + "/" + locale.id + ".json"
            if not Path(path).exists():
                continue
            var value = _read_json(path)
            if not value.is_object():
                raise _invalid(path + " is not a JSON object")
            # Last duplicate key within a file wins (including non-string overrides); a non-string
            # value in a later layer leaves an earlier layer's message intact.
            var file_map = Dict[String, Optional[String]]()
            for i in range(len(value.keys)):
                file_map[value.keys[i]] = value.items[i].as_str()
            for item in file_map.items():
                if item.value:
                    merged[item.key] = item.value.value()
        messages.append(merged^)

    if options.icu:
        for li in range(len(locales)):
            var map = messages[li].copy()
            for key in _sorted_keys(map):
                try:
                    validate_icu(map[key])
                except e:
                    raise _invalid(locales[li].id + "." + key + ": " + String(e))

    var plurals = List[String]()
    var source = messages[0].copy()
    for key in _sorted_keys(source):
        if key.endswith(".other"):
            var base = String(key[byte = 0 : key.byte_length() - 6])
            if (base + ".one") in source:
                plurals.append(base)
    sort(plurals)

    if options.pseudo:
        var pseudo = options.pseudo.value()
        if pseudo.is_active(_env_opt("PROFILE"), getenv("CARGO_CFG_DEBUG_ASSERTIONS").byte_length() > 0):
            if pseudo.en_xa and not _has_locale(locales, "en-xa"):
                var derived = derive_en_xa(messages[0])
                locales.append(Locale("en-XA", "en-XA", "Pseudo (en-XA)", False))
                messages.append(derived^)
            if pseudo.ar_xb and not _has_locale(locales, "ar-xb"):
                var derived = derive_ar_xb(messages[0], plurals)
                locales.append(Locale("ar-XB", "ar-XB", "Pseudo RTL (ar-XB)", True))
                messages.append(derived^)

    var key_set = Dict[String, Bool]()
    for k in messages[0].items():
        key_set[k.key] = True
    for li in range(len(messages)):
        for item in messages[li].items():
            var key = item.key
            var at = _rfind_dot(key)
            if at >= 0:
                var base = String(key[byte=0:at])
                var category = String(key[byte = at + 1 : key.byte_length()])
                if find_sorted(plurals, base):
                    for c in plural_all():
                        if plural_name(c) == category:
                            key_set[key] = True
                            break
    var keys = List[String]()
    for item in key_set.items():
        keys.append(item.key)
    sort(keys)

    var tags = List[String]()
    for l in locales:
        tags.append(l.tag)
    var parents = fallback_parents(tags)
    var blobs = out_dir + "/i18n"
    makedirs(blobs, exist_ok=True)

    var rtl_flags = List[Bool]()
    for l in locales:
        rtl_flags.append(l.rtl)

    var all_text = List[UInt8]()
    var all_spans = List[UInt8]()
    var text_offs = List[Int]()
    var spans_offs = List[Int]()
    if not later:
        text_offs.append(0)
        spans_offs.append(0)

    var assets = List[LocaleAssets]()
    for index in range(len(locales)):
        var locale = locales[index].copy()
        var own = messages[index].copy()
        var isolate = Dict[String, String]()
        if locale.rtl:
            var chain = FallbackChain(parents, index)
            var all_chain = chain.to_list()
            var ancestors = List[Int]()
            for i in range(1, len(all_chain)):
                ancestors.append(all_chain[i])
            for key in keys:
                if key in own:
                    continue
                var r = resolve_rtl_fallback(key, plurals, own, ancestors, rtl_flags, messages)
                if r:
                    isolate[key] = r.value()
        var built = blob(keys, own, isolate)
        var text = built[0].copy()
        var spans = built[1].copy()
        var text_bytes = _bytes_of(text)
        var txt_file = locale.id + ".txt"
        var spans_file = locale.id + ".spans"
        var txt_hash = sha256_16(text_bytes)
        var spans_hash = sha256_16(spans)
        _write_if_changed(blobs + "/" + txt_file, text_bytes)
        _write_if_changed(blobs + "/" + spans_file, spans)
        if not later:
            all_text.extend(text_bytes.copy())
            all_spans.extend(spans.copy())
            text_offs.append(_u32_len(len(all_text), "embedded i18n text"))
            spans_offs.append(_u32_len(len(all_spans), "embedded i18n spans"))
        assets.append(
            LocaleAssets(
                txt_file,
                "i18n/" + locale.id + "." + txt_hash + ".txt",
                txt_hash,
                spans_file,
                "i18n/" + locale.id + "." + spans_hash + ".spans",
                spans_hash,
            )
        )

    var embedded = Optional[EmbeddedOffsets](None)
    if not later:
        _write_if_changed(out_dir + "/i18n-all.txt", all_text)
        _write_if_changed(out_dir + "/i18n-all.spans", all_spans)
        embedded = Optional[EmbeddedOffsets](EmbeddedOffsets(text_offs.copy(), spans_offs.copy()))

    _write_manifest(blobs + "/manifest.json", locales, assets, later)
    var generated = _source_file(keys, plurals, locales, assets, embedded)
    _write_if_changed(out_dir + "/i18n.rs", _bytes_of(generated))


def _has_locale(locales: List[Locale], lower: String) -> Bool:
    for l in locales:
        if l.id.lower() == lower or l.tag.lower() == lower:
            return True
    return False


def _u32_len(length: Int, label: String) raises -> Int:
    if length > 0xFFFFFFFF:
        raise _invalid(label + " exceeds u32::MAX bytes")
    return length


def _write_asset_entry(mut writer: JsonWriter, key: String, asset: String, file: String, sha: String) raises:
    writer.key(key)
    writer.begin_object()
    writer.field_str("asset", asset)
    writer.field_str("file", file)
    writer.field_str("sha256_16", sha)
    writer.end_object()


def _write_manifest(path: String, locales: List[Locale], assets: List[LocaleAssets], later: Bool) raises:
    var rendered: String
    try:
        var writer = JsonWriter.pretty_printer()
        writer.begin_object()
        writer.field_bool("later", later)
        writer.key("locales")
        writer.begin_array()
        for i in range(len(locales)):
            writer.begin_object()
            writer.field_bool("embedded", not (later and i > 0))
            writer.field_str("id", locales[i].id)
            _write_asset_entry(writer, "spans", assets[i].spans_asset, assets[i].spans_file, assets[i].spans_hash)
            writer.field_str("tag", locales[i].tag)
            _write_asset_entry(writer, "txt", assets[i].txt_asset, assets[i].txt_file, assets[i].txt_hash)
            writer.end_object()
        writer.end_array()
        writer.field_i64("version", 1)
        writer.end_object()
        rendered = writer.finish()
    except e:
        raise _invalid(String(e))
    rendered += "\n"
    _write_if_changed(path, _bytes_of(rendered))


def _hex(v: Int) -> String:
    var digits = "0123456789abcdef".as_bytes()
    if v == 0:
        return "0"
    var out = List[UInt8]()
    var x = v
    while x > 0:
        out.append(digits[x & 15])
        x = x >> 4
    out.reverse()
    return String(unsafe_from_utf8=out)


def _not_printable(v: Int) -> Bool:
    """Code points Rust's `str` Debug escapes (non-printable, or grapheme-extending)."""
    if v < 0x20 or v == 0x7F:
        return True
    if v >= 0x80 and v <= 0xA0:
        return True
    if v == 0xAD or v == 0x061C or v == 0x180E or v == 0x1680:
        return True
    if v >= 0x0300 and v <= 0x036F:
        return True
    if v >= 0x2000 and v <= 0x200F:
        return True
    if v >= 0x2028 and v <= 0x202F:
        return True
    if v >= 0x205F and v <= 0x206F:
        return True
    if v == 0x3000 or v == 0xFEFF or v == 0xFFFE or v == 0xFFFF:
        return True
    if v >= 0xFFF9 and v <= 0xFFFB:
        return True
    if v >= 0xD800 and v <= 0xF8FF:
        return True
    if v >= 0xFE00 and v <= 0xFE0F:
        return True
    if v >= 0xE0000:
        return True
    return False


def rust_debug_str(s: String) -> String:
    """`format!("{s:?}")` for a `&str`."""
    var out = String('"')
    for c in s.codepoints():
        var v = Int(c.to_u32())
        if v == 34:
            out += '\\"'
        elif v == 92:
            out += "\\\\"
        elif v == 10:
            out += "\\n"
        elif v == 13:
            out += "\\r"
        elif v == 9:
            out += "\\t"
        elif v == 0:
            out += "\\0"
        elif _not_printable(v):
            out += "\\u{" + _hex(v) + "}"
        else:
            out += String(c)
    out += '"'
    return out


def _write_u32_array(mut out: String, values: List[Int]):
    if len(values) == 0:
        out += "[]"
        return
    out += "[\n"
    var i = 0
    while i < len(values):
        out += "        "
        var end = i + 16
        if end > len(values):
            end = len(values)
        for k in range(i, end):
            if k > i:
                out += " "
            out += String(values[k]) + ","
        out += "\n"
        i = end
    out += "    ]"


def _write_static_u32_array(mut out: String, name: String, values: List[Int]):
    out += "static " + name + ": [u32; " + String(len(values)) + "] = "
    _write_u32_array(out, values)
    out += ";\n"


def _write_str_pool(
    mut out: String, pool_name: String, offs_name: String, items: List[String], label: String
) raises:
    var offs = List[Int]()
    offs.append(0)
    var cursor = 0
    var empty = True
    for item in items:
        if empty:
            out += "const " + pool_name + ": &str = concat!(\n"
            empty = False
        out += "    " + rust_debug_str(item) + ",\n"
        cursor += item.byte_length()
        offs.append(_u32_len(cursor, label))
    if empty:
        out += "const " + pool_name + ': &str = "";\n'
    else:
        out += ");\n"
    out += "\n"
    _write_static_u32_array(out, offs_name, offs)


def _write_escaped_bytes(mut out: String, bytes: List[UInt8]):
    var col = 0
    for byte in bytes:
        if col >= 96:
            out += "\\\n        "
            col = 0
        if byte == 92:
            out += "\\\\"
            col += 2
        elif byte == 34:
            out += '\\"'
            col += 2
        elif byte > 32 and byte < 127:
            out += chr(Int(byte))
            col += 1
        else:
            var h = _hex(Int(byte))
            if h.byte_length() < 2:
                h = String("0") + h.copy()
            out += "\\x" + h
            col += 4


def _source_file(
    keys: List[String],
    plurals: List[String],
    locales: List[Locale],
    assets: List[LocaleAssets],
    embedded: Optional[EmbeddedOffsets],
) raises -> String:
    if len(keys) > 0xFFFFFFFF:
        raise _invalid("catalog contains more than u32::MAX keys")
    var key_count = len(keys)
    var enc = encode(keys)
    if not enc:
        raise _invalid("packed i18n keys exceed u32::MAX bytes")
    var checkpoints = enc.value()[0].copy()
    var packed_data = enc.value()[1].copy()
    var out = String("// Generated by rune_i18n::codegen. Do not edit.\n\npub const KEYS: &[&str] = &[\n")
    for key in keys:
        out += "    " + rust_debug_str(key) + ",\n"
    out += "];\n\npub const PLURALS: &[&str] = &[\n"
    for base in plurals:
        out += "    " + rust_debug_str(base) + ",\n"
    out += "];\n\n"
    _write_str_pool(out, "PLURAL_POOL", "PLURAL_OFFS", plurals, "packed i18n plurals")
    out += "\nstatic PLURAL_FORMS: [[u32; 6]; " + String(len(plurals)) + "] = [\n"
    for base in plurals:
        var forms = String("[")
        var first = True
        for c in plural_all():
            var idx = find_sorted(keys, base + "." + plural_name(c))
            if not first:
                forms += ", "
            first = False
            if idx:
                forms += String(idx.value())
            else:
                forms += "4294967295"
        forms += "]"
        out += "    " + forms + ",\n"
    out += "];\n\nstatic LOCALES: [::rune_i18n::LocaleInfo; " + String(len(locales)) + "] = [\n"
    for locale in locales:
        var id_len = _u32_len(locale.id.byte_length(), "locale id")
        var tag_len = _u32_len(locale.tag.byte_length(), "locale tag")
        var rtl = String("false")
        if locale.rtl:
            rtl = "true"
        out += (
            "    ::rune_i18n::LocaleInfo::from_packed(concat!("
            + rust_debug_str(locale.id)
            + ", "
            + rust_debug_str(locale.tag)
            + ", "
            + rust_debug_str(locale.label)
            + "), "
            + String(id_len)
            + ", "
            + String(tag_len)
            + ", "
            + rtl
            + "),\n"
        )
    out += "];\n\n"
    if embedded:
        var offsets = embedded.value().copy()
        var n = String(len(locales))
        out += (
            "static MESSAGES: [::rune_i18n::Messages; "
            + n
            + "] = [const { ::rune_i18n::Messages::later() }; "
            + n
            + "];\n\n"
        )
        _write_static_u32_array(out, "MESSAGE_TEXT_OFFS", offsets.text)
        out += "\n"
        _write_static_u32_array(out, "MESSAGE_SPANS_OFFS", offsets.spans)
    else:
        out += (
            "static SOURCE_MESSAGES: ::rune_i18n::Messages = ::rune_i18n::Messages::new("
            + 'include_str!(concat!(env!("OUT_DIR"), "/i18n/'
            + locales[0].id
            + '.txt")), '
            + 'include_bytes!(concat!(env!("OUT_DIR"), "/i18n/'
            + locales[0].id
            + '.spans")));\n\n'
        )
        var rest_len = String(len(locales) - 1)
        out += (
            "static LATER_MESSAGES: [::rune_i18n::Messages; "
            + rest_len
            + "] = [const { ::rune_i18n::Messages::later() }; "
            + rest_len
            + "];\n\n"
        )
        var web_items = List[String]()
        for i in range(1, len(assets)):
            web_items.append(assets[i].txt_asset)
            web_items.append(assets[i].spans_asset)
        _write_str_pool(out, "WEB_ASSET_POOL", "WEB_ASSET_OFFS", web_items, "packed i18n web assets")
    out += "\nstatic PACKED_KEYS: ::rune_i18n::PackedKeys = ::rune_i18n::PackedKeys::new(\n    "
    out += "&"
    _write_u32_array(out, checkpoints)
    out += ",\n    b\""
    _write_escaped_bytes(out, packed_data)
    out += '",\n    ' + String(key_count) + ",\n);\n"
    if embedded:
        out += (
            "\npub static CATALOG: ::rune_i18n::Catalog = "
            + "::rune_i18n::Catalog::new_packed(PACKED_KEYS, &[], &PLURAL_FORMS, &LOCALES, &[])"
            + ".with_packed_plurals(PLURAL_POOL, &PLURAL_OFFS)"
            + ".with_embedded_messages("
            + 'include_str!(concat!(env!("OUT_DIR"), "/i18n-all.txt")), '
            + "&MESSAGE_TEXT_OFFS, "
            + 'include_bytes!(concat!(env!("OUT_DIR"), "/i18n-all.spans")), '
            + "&MESSAGE_SPANS_OFFS, "
            + "&MESSAGES);\n"
        )
    else:
        out += (
            "\npub static CATALOG: ::rune_i18n::Catalog = "
            + "::rune_i18n::Catalog::new_packed(PACKED_KEYS, &[], &PLURAL_FORMS, &LOCALES, &[])"
            + ".with_packed_plurals(PLURAL_POOL, &PLURAL_OFFS)"
            + ".with_split_messages(&SOURCE_MESSAGES, &LATER_MESSAGES, WEB_ASSET_POOL, &WEB_ASSET_OFFS);\n"
        )
    return out^
