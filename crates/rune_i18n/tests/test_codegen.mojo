# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-i18n/src/codegen_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Upstream codegen tests (all 8), ported as-is.

Port notes: each test writes its fixture under `$TMPDIR` (or `/tmp`) in a directory of its own and
removes it at the end. `static` catalogs are local values, generated blobs are loaded with
`Catalog.load_blob` and read through `I18n`. `is_browser_target` takes `Optional[String]`. The `{:?}` of
the asset paths in the expected pool text is `rust_debug_str`. `PluralCategory::One` is `PLURAL_ONE`.
"""

from std.os import getenv, listdir, makedirs, remove, rmdir
from std.pathlib import Path
from std.testing import assert_equal, assert_false, assert_true, TestSuite
from rune_core.tracked.mod import TrackedState
from rune_i18n.catalog.mod import Catalog, Key, LocaleInfo, PluralKey
from rune_i18n.catalog.spans import Messages
from rune_i18n.codegen.mod import Options, generate, generate_later, generate_with, is_browser_target, rust_debug_str
from rune_i18n.codegen.pseudo import Pseudo, is_debug_build, transform_ar_xb, transform_en_xa
from rune_i18n.codegen.sha256 import sha256_16
from rune_i18n.format.mod import PLURAL_FEW, PLURAL_ONE, PLURAL_OTHER
from rune_i18n.i18n import I18n
from rune_i18n.icu.mod import validate_icu
from rune_json.cursor import node_to_value
from rune_json.parser import ParseOptions, parse_with

comptime U32_MAX = 4294967295
comptime LRI = "\u2066"
comptime PDI = "\u2069"


def _bytes(s: String) -> List[UInt8]:
    return List[UInt8](s.as_bytes())


def _write_text(path: String, text: String) raises:
    with open(path, "w") as f:
        f.write_bytes(_bytes(text))


def _read_bytes(path: String) raises -> List[UInt8]:
    with open(path, "r") as f:
        return f.read_bytes()


def _read_text(path: String) raises -> String:
    return String(unsafe_from_utf8=_read_bytes(path))


def _rm_tree(path: String) raises:
    if Path(path).is_dir():
        for name in listdir(path):
            _rm_tree(path + "/" + name)
        rmdir(path)
    else:
        remove(path)


struct Fixture(Movable):
    var root: String
    var src_dir: String
    var layer_dir: String
    var out_dir: String

    def __init__(out self, name: String) raises:
        var tmp = getenv("TMPDIR")
        if tmp.byte_length() == 0:
            tmp = "/tmp"
        self.root = tmp + "/rune-i18n-codegen-test-" + name
        if Path(self.root).exists():
            _rm_tree(self.root)
        self.src_dir = self.root + "/src"
        self.layer_dir = self.src_dir + "/app"
        self.out_dir = self.root + "/out"
        makedirs(self.layer_dir, exist_ok=True)
        makedirs(self.out_dir, exist_ok=True)

    def write(self, rel: String, text: String) raises:
        _write_text(self.layer_dir + "/" + rel, text)

    def cleanup(self) raises:
        _rm_tree(self.root)


def _is_ok(text: String) -> Bool:
    try:
        validate_icu(text)
        return True
    except:
        return False


def _fails(fx: Fixture, options: Options) -> Bool:
    try:
        generate_with(fx.src_dir, fx.out_dir, options)
        return False
    except:
        return True


def test_browser_target_matches_only_wasm32_unknown() raises:
    assert_true(is_browser_target(Optional[String]("wasm32"), Optional[String]("unknown")))
    assert_false(is_browser_target(Optional[String]("wasm32"), Optional[String]("wasi")))
    assert_false(is_browser_target(Optional[String]("wasm32"), Optional[String]("emscripten")))
    assert_false(is_browser_target(Optional[String]("wasm32"), None))
    assert_false(is_browser_target(Optional[String]("x86_64"), Optional[String]("linux")))
    assert_false(is_browser_target(Optional[String]("aarch64"), Optional[String]("macos")))
    assert_false(is_browser_target(None, None))


def test_codegen_bcp47_parent_blobs_inherit_rtl_parents_and_isolate_ltr_fallbacks() raises:
    var fx = Fixture("bcp47")
    _write_text(
        fx.src_dir + "/locales.json",
        """{
            "layers": ["app"],
            "locales": [
                { "id": "en", "tag": "en", "label": "English" },
                { "id": "fr", "tag": "fr", "label": "Fran\u00e7ais" },
                { "id": "fr_ca", "tag": "fr-CA", "label": "Fran\u00e7ais (Canada)" },
                { "id": "zh", "tag": "zh", "label": "\u4e2d\u6587" },
                { "id": "zh_hant", "tag": "zh-Hant", "label": "\u7e41\u9ad4\u4e2d\u6587" },
                { "id": "zh_hant_hk", "tag": "zh-Hant-HK", "label": "\u7e41\u9ad4\u4e2d\u6587\uff08\u9999\u6e2f\uff09" },
                { "id": "ar", "tag": "ar", "label": "\u0627\u0644\u0639\u0631\u0628\u064a\u0629", "rtl": true },
                { "id": "ar_eg", "tag": "ar-EG", "label": "\u0627\u0644\u0639\u0631\u0628\u064a\u0629 (\u0645\u0635\u0631)", "rtl": true },
                { "id": "pa", "tag": "pa", "label": "\u0a2a\u0a70\u0a1c\u0a3e\u0a2c\u0a40" },
                { "id": "pa_arab", "tag": "pa-Arab", "label": "\u067e\u0646\u062c\u0627\u0628\u06cc", "rtl": true }
            ]
        }""",
    )
    fx.write(
        "en.json",
        """{
            "greeting": "Hello",
            "farewell": "Goodbye",
            "script_only": "Script",
            "local": "Local",
            "files.one": "1 file",
            "files.other": "{{count}} files",
            "docs.one": "1 doc",
            "docs.other": "{{count}} docs",
            "notes.one": "1 note",
            "notes.other": "{{count}} notes"
        }""",
    )
    fx.write("fr.json", '{ "greeting": "Bonjour", "files.one": "1 fichier", "files.other": "{{count}} fichiers" }')
    fx.write("fr_ca.json", '{ "local": "Local CA" }')
    fx.write("zh.json", '{ "greeting": "\u4f60\u597d" }')
    fx.write("zh_hant.json", '{ "script_only": "\u7e41\u9ad4" }')
    fx.write("zh_hant_hk.json", '{ "local": "\u9999\u6e2f" }')
    # ar defines greeting, files.other (omits files.one), docs.one (omits docs.other);
    # omits farewell and notes.* completely.
    fx.write(
        "ar.json",
        '{ "greeting": "\u0645\u0631\u062d\u0628\u0627", "files.other": "\u0645\u0644\u0641\u0627\u062a", "docs.one": "\u0645\u0633\u062a\u0646\u062f \u0648\u0627\u062d\u062f" }',
    )
    # ar-EG overrides local only; inherits greeting/files/docs from ar and farewell/notes from en.
    fx.write("ar_eg.json", '{ "local": "\u0645\u0635\u0631\u064a" }')
    # pa (LTR) defines greeting and files.other; pa-Arab (RTL) overrides local only.
    fx.write("pa.json", '{ "greeting": "pa-hi", "files.other": "pa-files" }')
    fx.write("pa_arab.json", '{ "local": "pa-arab-local" }')

    generate(fx.src_dir, fx.out_dir)

    var blobs = fx.out_dir + "/i18n"
    var ar_eg_txt = _read_text(blobs + "/ar_eg.txt")
    # ar-EG must NOT bake LRI/PDI English for keys covered by RTL parent ar.
    assert_false(String(LRI) + "Hello" + String(PDI) in ar_eg_txt)
    assert_false(String(LRI) + "1 file" + String(PDI) in ar_eg_txt)
    assert_false(String(LRI) + "{{count}} files" + String(PDI) in ar_eg_txt)
    assert_false(String(LRI) + "{{count}} docs" + String(PDI) in ar_eg_txt)
    # Keys missing from BOTH ar-EG and ar MUST isolate LTR English source.
    assert_true(String(LRI) + "Goodbye" + String(PDI) in ar_eg_txt)
    assert_true(String(LRI) + "1 note" + String(PDI) in ar_eg_txt)
    assert_true(String(LRI) + "{{count}} notes" + String(PDI) in ar_eg_txt)

    # Verify runtime resolution by loading every generated blob into a Catalog + I18n.
    var keys = List[String]()
    for k in [
        "docs.one", "docs.other", "farewell", "files.one", "files.other",
        "greeting", "local", "notes.one", "notes.other", "script_only",
    ]:
        keys.append(k)
    var plurals = List[String]()
    for p in ["docs", "files", "notes"]:
        plurals.append(p)
    var forms = List[List[Int]]()
    for first in [0, 3, 7]:
        var row = List[Int]()
        row.append(U32_MAX)
        row.append(first)
        row.append(U32_MAX)
        row.append(U32_MAX)
        row.append(U32_MAX)
        row.append(first + 1)
        forms.append(row^)
    var locales = List[LocaleInfo]()
    locales.append(LocaleInfo.new("en", "en", "English", False))
    locales.append(LocaleInfo.new("fr", "fr", "Fran\u00e7ais", False))
    locales.append(LocaleInfo.new("fr_ca", "fr-CA", "Fran\u00e7ais (Canada)", False))
    locales.append(LocaleInfo.new("zh", "zh", "\u4e2d\u6587", False))
    locales.append(LocaleInfo.new("zh_hant", "zh-Hant", "\u7e41\u9ad4\u4e2d\u6587", False))
    locales.append(LocaleInfo.new("zh_hant_hk", "zh-Hant-HK", "\u7e41\u9ad4\u4e2d\u6587\uff08\u9999\u6e2f\uff09", False))
    locales.append(LocaleInfo.new("ar", "ar", "\u0627\u0644\u0639\u0631\u0628\u064a\u0629", True))
    locales.append(LocaleInfo.new("ar_eg", "ar-EG", "\u0627\u0644\u0639\u0631\u0628\u064a\u0629 (\u0645\u0635\u0631)", True))
    locales.append(LocaleInfo.new("pa", "pa", "\u0a2a\u0a70\u0a1c\u0a3e\u0a2c\u0a40", False))
    locales.append(LocaleInfo.new("pa_arab", "pa-Arab", "\u067e\u0646\u062c\u0627\u0628\u06cc", True))
    var ids = List[String]()
    for l in locales:
        ids.append(l.id())
    var messages = List[Messages]()
    for _ in range(10):
        messages.append(Messages.later())
    var catalog = Catalog.new(keys.copy(), plurals.copy(), forms^, locales^, messages^)
    var st = TrackedState()
    for idx in range(len(ids)):
        var txt = _read_text(blobs + "/" + ids[idx] + ".txt")
        var spans = _read_bytes(blobs + "/" + ids[idx] + ".spans")
        catalog.load_blob(idx, txt, spans, st)

    var i18n = I18n(catalog^)
    var greeting = Key.named(keys, "greeting")
    var farewell = Key.named(keys, "farewell")
    var script_only = Key.named(keys, "script_only")
    var local = Key.named(keys, "local")
    var docs = PluralKey.named(plurals, "docs")
    var files = PluralKey.named(plurals, "files")
    var notes = PluralKey.named(plurals, "notes")

    # fr-CA -> fr -> en
    assert_true(i18n.set_locale(2, st))
    assert_equal(i18n.text(local, st), "Local CA")
    assert_equal(i18n.text(greeting, st), "Bonjour")
    assert_equal(i18n.text(farewell, st), "Goodbye")
    assert_equal(i18n.plural_form(files, PLURAL_ONE, st), "1 fichier")
    assert_equal(i18n.plural_form(files, PLURAL_OTHER, st), "{{count}} fichiers")

    # zh-Hant-HK -> zh-Hant -> zh -> en
    assert_true(i18n.set_locale(5, st))
    assert_equal(i18n.text(local, st), "\u9999\u6e2f")
    assert_equal(i18n.text(script_only, st), "\u7e41\u9ad4")
    assert_equal(i18n.text(greeting, st), "\u4f60\u597d")
    assert_equal(i18n.text(farewell, st), "Goodbye")

    # ar-EG (RTL) -> ar (RTL) -> en (LTR)
    assert_true(i18n.set_locale(7, st))
    assert_equal(i18n.text(local, st), "\u0645\u0635\u0631\u064a")
    assert_equal(i18n.text(greeting, st), "\u0645\u0631\u062d\u0628\u0627")
    assert_equal(i18n.text(farewell, st), String(LRI) + "Goodbye" + String(PDI))
    assert_equal(i18n.plural_form(files, PLURAL_ONE, st), "\u0645\u0644\u0641\u0627\u062a")
    assert_equal(i18n.plural_form(files, PLURAL_OTHER, st), "\u0645\u0644\u0641\u0627\u062a")
    assert_equal(i18n.plural_form(docs, PLURAL_ONE, st), "\u0645\u0633\u062a\u0646\u062f \u0648\u0627\u062d\u062f")
    assert_equal(i18n.plural_form(docs, PLURAL_OTHER, st), String(LRI) + "{{count}} docs" + String(PDI))
    assert_equal(i18n.plural_form(notes, PLURAL_ONE, st), String(LRI) + "1 note" + String(PDI))
    assert_equal(i18n.plural_form(notes, PLURAL_FEW, st), String(LRI) + "{{count}} notes" + String(PDI))
    assert_equal(i18n.plural_form(notes, PLURAL_OTHER, st), String(LRI) + "{{count}} notes" + String(PDI))

    # pa-Arab (RTL) -> pa (LTR) -> en (LTR)
    assert_true(i18n.set_locale(9, st))
    assert_equal(i18n.text(local, st), "pa-arab-local")
    assert_equal(i18n.text(greeting, st), String(LRI) + "pa-hi" + String(PDI))
    assert_equal(i18n.plural_form(files, PLURAL_ONE, st), String(LRI) + "pa-files" + String(PDI))
    assert_equal(i18n.text(farewell, st), String(LRI) + "Goodbye" + String(PDI))

    fx.cleanup()


def test_sha256_matches_fips_180_4_vectors() raises:
    assert_equal(sha256_16(_bytes("")), "e3b0c44298fc1c14")
    assert_equal(sha256_16(_bytes("abc")), "ba7816bf8f01cfea")
    var msg56 = "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq"
    assert_equal(sha256_16(_bytes(msg56)), "248d6a61d20638b8")


def test_generate_later_emits_manifest_and_hashed_later_web_paths() raises:
    var fx = Fixture("manifest")
    _write_text(
        fx.src_dir + "/locales.json",
        """{
            "layers": ["app"],
            "locales": [
                { "id": "en", "tag": "en", "label": "English" },
                { "id": "fr", "tag": "fr", "label": "Fran\u00e7ais" }
            ]
        }""",
    )
    fx.write("en.json", '{ "hello": "Hello" }')
    fx.write("fr.json", '{ "hello": "Bonjour" }')

    generate_later(fx.src_dir, fx.out_dir)

    var manifest_raw = _read_text(fx.out_dir + "/i18n/manifest.json")
    var tape = parse_with(_bytes(manifest_raw), ParseOptions())
    var manifest = node_to_value(tape, 0)
    assert_equal(manifest.get("version").value().as_i64().value(), 1)
    assert_true(manifest.get("later").value().as_bool().value())
    var locales = manifest.get("locales").value().copy()
    assert_true(locales.is_array())
    assert_equal(len(locales.items), 2)
    assert_true(locales.items[0].get("embedded").value().as_bool().value())
    assert_false(locales.items[1].get("embedded").value().as_bool().value())

    var fr_txt_asset = locales.items[1].get("txt").value().get("asset").value().as_str().value()
    var fr_spans_asset = locales.items[1].get("spans").value().get("asset").value().as_str().value()
    var fr_txt_bytes = _read_bytes(fx.out_dir + "/i18n/fr.txt")
    var fr_spans_bytes = _read_bytes(fx.out_dir + "/i18n/fr.spans")
    assert_equal(fr_txt_asset, "i18n/fr." + sha256_16(fr_txt_bytes) + ".txt")
    assert_equal(fr_spans_asset, "i18n/fr." + sha256_16(fr_spans_bytes) + ".spans")

    var generated_rs = _read_text(fx.out_dir + "/i18n.rs")
    var expected_pool = (
        "const WEB_ASSET_POOL: &str = concat!(\n    "
        + rust_debug_str(fr_txt_asset)
        + ",\n    "
        + rust_debug_str(fr_spans_asset)
        + ",\n);"
    )
    var expected_offs = (
        "0, "
        + String(fr_txt_asset.byte_length())
        + ", "
        + String(fr_txt_asset.byte_length() + fr_spans_asset.byte_length())
        + ","
    )
    assert_true(expected_pool in generated_rs)
    assert_true(expected_offs in generated_rs)
    assert_true(
        "static LATER_MESSAGES: [::rune_i18n::Messages; 1] = [const { ::rune_i18n::Messages::later() }; 1];"
        in generated_rs
    )
    assert_true(
        ".with_split_messages(&SOURCE_MESSAGES, &LATER_MESSAGES, WEB_ASSET_POOL, &WEB_ASSET_OFFS);" in generated_rs
    )
    fx.cleanup()


def test_generate_with_icu_validation_accepts_valid_and_rejects_missing_other() raises:
    var fx = Fixture("icu")
    _write_text(
        fx.src_dir + "/locales.json",
        '{ "layers": ["app"], "locales": [{ "id": "en", "tag": "en", "label": "English" }] }',
    )
    fx.write(
        "en.json",
        """{
            "files": "{files, plural, one {# file} other {# files}} in {folders, plural, one {# folder} other {# folders}}",
            "profile": "{name} updated {gender, select, female {her} male {his} other {their}} profile",
            "rank": "{n, selectordinal, one {#st} two {#nd} few {#rd} other {#th}}"
        }""",
    )
    var opts = Options.new().with_icu(True)
    generate_with(fx.src_dir, fx.out_dir, opts)

    fx.write("en.json", '{ "broken": "{n, plural, one {# item}}" }')
    var message = String()
    try:
        generate_with(fx.src_dir, fx.out_dir, opts)
        assert_true(False, "missing other must fail")
    except e:
        message = String(e)
    assert_true("other" in message)
    fx.cleanup()


def test_generate_with_pseudo_locales_en_xa_and_ar_xb() raises:
    var fx = Fixture("pseudo")
    _write_text(
        fx.src_dir + "/locales.json",
        '{ "layers": ["app"], "locales": [{ "id": "en", "tag": "en", "label": "English" }] }',
    )
    fx.write(
        "en.json",
        """{
            "greet": "Hello {{name}}",
            "icu": "{n, plural, one {# file} other {# files}}",
            "files.one": "1 file",
            "files.other": "{{count}} files"
        }""",
    )
    # Default `PseudoMode::DebugOnly` omits pseudo-locales outside debug profiles.
    var profile = getenv("PROFILE")
    var profile_opt = Optional[String](None)
    if profile.byte_length() > 0:
        profile_opt = Optional[String](profile)
    if not Pseudo.new().is_active(profile_opt, getenv("CARGO_CFG_DEBUG_ASSERTIONS").byte_length() > 0):
        generate_with(fx.src_dir, fx.out_dir, Options.new().with_pseudo(Pseudo.new()))
        var rs0 = _read_text(fx.out_dir + "/i18n.rs")
        assert_false('"en-XA"' in rs0)
        assert_false('"ar-XB"' in rs0)

    generate_with(fx.src_dir, fx.out_dir, Options.new().with_icu(True).with_pseudo(Pseudo.new().always()))

    var rs = _read_text(fx.out_dir + "/i18n.rs")
    assert_true('LocaleInfo::from_packed(concat!("en-XA", "en-XA", "Pseudo (en-XA)"), 5, 5, false)' in rs)
    assert_true('LocaleInfo::from_packed(concat!("ar-XB", "ar-XB", "Pseudo RTL (ar-XB)"), 5, 5, true)' in rs)

    var sample_xa = transform_en_xa("Hello {{name}}")
    assert_true(sample_xa.startswith("[") and sample_xa.endswith("]"))
    assert_true("{{name}}" in sample_xa)
    assert_true(sample_xa.count_codepoints() > String("Hello {{name}}").count_codepoints())

    var en_xa_txt = _read_text(fx.out_dir + "/i18n/en-XA.txt")
    assert_true("{{name}}" in en_xa_txt)
    assert_true("[" in en_xa_txt and "]" in en_xa_txt)
    assert_true(en_xa_txt.count_codepoints() > String("Hello {{name}}").count_codepoints() * 2)
    assert_true("{n, plural, one {# " in en_xa_txt)

    var ar_xb_txt = _read_text(fx.out_dir + "/i18n/ar-XB.txt")
    assert_true("\u202eHello \u202c{{name}}" in ar_xb_txt)
    assert_true("{n, plural, one {#\u202e file\u202c} other {#\u202e files\u202c}}" in ar_xb_txt)
    # `files.other` is populated in `ar-XB` so Arabic plural categories resolve to RLO/PDF text.
    assert_true("{{count}}\u202e files\u202c" in ar_xb_txt)
    fx.cleanup()


def test_pseudo_debug_only_profile_gating() raises:
    assert_true(is_debug_build(Optional[String]("debug"), False))
    assert_true(is_debug_build(Optional[String]("debug"), True))
    assert_false(is_debug_build(Optional[String]("release"), False))
    assert_true(is_debug_build(Optional[String]("release"), True))
    assert_false(is_debug_build(None, False))
    assert_true(is_debug_build(None, True))


def test_codegen_icu_and_pseudo_preserve_quoted_plural_hash_and_u64_selectors() raises:
    var fx = Fixture("icu-q")
    _write_text(
        fx.src_dir + "/locales.json",
        '{ "layers": ["app"], "locales": [{ "id": "en", "tag": "en", "label": "English" }] }',
    )
    fx.write(
        "en.json",
        """{
            "nested": "{g, select, a {{n, plural, one {'#}'} other {#}} '#} other {hi}}",
            "ord": "{g, select, other {{n, selectordinal, one {'#}' ok} other {#th}}}}",
            "exact": "{n, plural, =-9223372036854775808 {min} =18446744073709551615 {max} other {#}}"
        }""",
    )
    var opts = Options.new().with_icu(True).with_pseudo(Pseudo.new().always())
    generate_with(fx.src_dir, fx.out_dir, opts)

    var top = "{n, plural, one {'#}' ok} other {#}}"
    assert_equal(transform_ar_xb(top), "{n, plural, one {'#}'\u202e ok\u202c} other {#}}")
    var nested = "{g, select, a {{n, plural, one {'#}'} other {#}} '#} other {hi}}"
    assert_equal(
        transform_ar_xb(nested),
        "{g, select, a {{n, plural, one {'#}'} other {#}}\u202e '#\u202c} other {\u202ehi\u202c}}",
    )
    var xa = transform_en_xa(nested)
    assert_true("'#}'" in xa)
    assert_true(_is_ok(xa))

    var fake_plural = "{g, select, other {n, plural, '#}}"
    assert_equal(transform_ar_xb(fake_plural), "{g, select, other {\u202en, plural, '#\u202c}}")
    assert_true(_is_ok(transform_en_xa(fake_plural)))
    var fake_plural_braces = "{g, select, other {n, plural, '{}}'}}"
    assert_equal(transform_ar_xb(fake_plural_braces), "{g, select, other {\u202en, plural, \u202c'{}}'}}")
    var fake_select = "{n, plural, other {x, select, a {'#}}}"
    assert_equal(transform_ar_xb(fake_select), "{n, plural, other {\u202ex, select, a \u202c{'#}}}")
    assert_true(_is_ok(transform_en_xa(fake_select)))

    var invalids = List[String]()
    invalids.append('{ "overflow": "{n, plural, =18446744073709551616 {x} other {#}}" }')
    invalids.append('{ "unclosed": "{g, select, other {{n, plural, one {\'#}}}}" }')
    for invalid in invalids:
        fx.write("en.json", invalid)
        assert_true(_fails(fx, opts))
    fx.cleanup()


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
