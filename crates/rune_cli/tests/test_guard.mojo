# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/guard_tests.rs (11 tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal, assert_raises, assert_true

from rune_cli.`guard`.mod import (
    OUTCOME_COMPATIBLE,
    OUTCOME_RESTART_NEEDED,
    check_edit_in_crate,
    contract,
)


def _assert_same(before: String, after: String) raises:
    assert_equal(contract(before), contract(after))


def _assert_differs(before: String, after: String) raises:
    assert_true(contract(before) != contract(after))


def test_compatible_bodies_but_not_state_or_boundary_changes() raises:
    var base = "struct S { a: u32, b: u32 } fn view(s: &S) -> u32 { s.a + 1 } fn main() { let s = S { a: 1, b: 2 }; }"
    _assert_same(base, base.replace("s.a + 1", "s.b + 20"))
    var edits: List[String] = [
        base.replace("a: u32, b: u32", "b: u32, a: u32"),
        base.replace("s: &S", "s: &mut S"),
        base.replace("a: 1", "a: 9"),
        base.replace("s.a + 1", "static X: u32 = 3; s.a + X"),
        base.replace("s.a + 1", "mystery!(s)"),
    ]
    for edit in edits:
        _assert_differs(base, edit)


def test_nested_types_and_impls_cannot_change() raises:
    var base = "fn view() { struct S { x: u32 } } impl T for S { fn init() -> u32 { 1 } }"
    _assert_differs(base, base.replace("x: u32", "x: f32"))
    _assert_differs(base, base.replace("{ 1 }", "{ 2 }"))
    with assert_raises():
        _ = contract("fn view( {")


def test_inherent_method_bodies_patch_but_headers_and_signatures_do_not() raises:
    var base = "struct S; impl S { const N: usize = 1; fn title(&self) -> &'static str { \"Home\" } } struct Buf([u8; S::N]);"
    _assert_same(base, base.replace("\"Home\"", "\"Start\""))
    var edits: List[String] = [
        base.replace("&self", "&mut self"),
        base.replace("impl S", "impl<X> S"),
        base.replace("N: usize = 1", "N: usize = 2"),
        base.replace("\"Home\"", "{ static X: &str = \"Start\"; X }"),
    ]
    for edit in edits:
        _assert_differs(base, edit)
    var kept: List[String] = [
        "impl S { const fn n() -> usize { 1 } }",
        "impl S { #[persistent] fn n() -> usize { 1 } }",
        "#[persistent] impl S { fn n() -> usize { 1 } }",
        "impl T for S { fn n() -> usize { 1 } }",
        "impl T for S { const PAD: f32 = 12.0; }",
    ]
    for k in kept:
        _assert_differs(k, k.replace("{ 1 }", "{ 2 }").replace("12.0", "16.0"))


def test_inherent_method_named_main_patches_while_free_main_does_not() raises:
    var base = "struct Layout; impl Layout { fn main(&self) -> &'static str { \"Home\" } } struct App; impl App { fn main() -> u32 { 1 } } fn main() { let x = 1; }"
    _assert_same(base, base.replace("\"Home\"", "\"Start\""))
    _assert_same(base, base.replace("{ 1 }", "{ 2 }"))
    _assert_differs(base, base.replace("let x = 1;", "let x = 2;"))
    _assert_differs(base, base.replace("\"Home\"", "{ static X: &str = \"Start\"; X }"))
    var kept: List[String] = [
        "impl Layout { const fn main() -> usize { 1 } }",
        "impl Layout { #[persistent] fn main(&self) -> usize { 1 } }",
        "#[persistent] impl Layout { fn main(&self) -> usize { 1 } }",
        "impl T for Layout { fn main(&self) -> usize { 1 } }",
    ]
    for k in kept:
        _assert_differs(k, k.replace("{ 1 }", "{ 2 }"))


def test_const_function_bodies_are_layout_contracts() raises:
    var layouts: List[String] = [
        "struct S { buf: [u8; cap()] }",
        "const N: usize = cap(); struct S { buf: [u8; N] }",
    ]
    for layout in layouts:
        var base = "const fn cap() -> usize { 8 } " + layout + " fn view() {}"
        _assert_differs(base, base.replace("{ 8 }", "{ 16 }"))


def test_unknown_attributes_keep_bodies_but_inert_attributes_allow_edits() raises:
    var attributes: List[String] = [
        "#[persistent]",
        "#[some::macro_attr]",
        "#[cfg_attr(feature = \"x\", persistent)]",
    ]
    for attribute in attributes:
        var base = attribute + " fn view() { let n = 1; }"
        _assert_differs(base, base.replace("n = 1", "n = 2"))
    var base = "#[doc = \"view\"] #[inline(never)] #[cold] #[allow(unused)] fn view() { let n = 1; }"
    _assert_same(base, base.replace("n = 1", "n = 2"))
    _assert_differs(base, base.replace("inline(never)", "inline(always)"))


def test_macro_arguments_cannot_hide_persistent_contracts() raises:
    var bodies: List[String] = [
        "vec![{ static X: u32 = 1; X }]",
        "format!(\"{}\", { struct S { x: u32 } 1 })",
        "vec![unknown!(1)]",
    ]
    for body in bodies:
        var base = "fn view() { " + body + "; }"
        _assert_differs(base, base.replace("u32", "f32").replace("unknown!(1)", "unknown!(2)"))
    _assert_same("fn view() { vec![1, 2]; }", "fn view() { vec![3; 4]; }")


def test_value_only_const_edits_patch_for_primitives_strings_arrays_tuples_and_constructors() raises:
    _assert_same("pub const PAD: f32 = 12.0;", "pub const PAD: f32 = 16.0;")
    _assert_same("pub const OFFSET: f32 = 12.0;", "pub const OFFSET: f32 = -8.5;")
    _assert_same("pub const ACCENT: &str = \"#1264A3\";", "pub const ACCENT: &str = \"#E04F5F\";")
    _assert_same("pub const TITLE: &'static str = \"Inbox\";", "pub const TITLE: &'static str = \"Home\";")
    _assert_same("pub const BG: [f32; 4] = [0.1, 0.2, 0.3, 1.0];", "pub const BG: [f32; 4] = [0.9, 0.8, 0.7, 1.0];")
    _assert_same("pub const RGBA: [u8; 4] = [18, 100, 163, 255];", "pub const RGBA: [u8; 4] = [255, 0, 128, 255];")
    _assert_same("pub const TABS: [&str; 3] = [\"A\", \"B\", \"C\"];", "pub const TABS: [&str; 3] = [\"X\", \"Y\", \"Z\"];")
    _assert_same("pub const TAGS: &[&str] = &[\"a\", \"b\"];", "pub const TAGS: &[&str] = &[\"a\", \"b\", \"c\"];")
    _assert_same("pub const SIZE: (f32, f32) = (800.0, 600.0);", "pub const SIZE: (f32, f32) = (1024.0, 720.0);")
    _assert_same("const COLS: usize = 3; fn view() -> usize { COLS }", "const COLS: usize = 4; fn view() -> usize { COLS }")
    _assert_same("const LIMIT: u32 = 10; fn view() -> u32 { LIMIT }", "const LIMIT: u32 = 25; fn view() -> u32 { LIMIT }")
    _assert_same("const ENABLED: bool = true; fn view() -> bool { ENABLED }", "const ENABLED: bool = false; fn view() -> bool { ENABLED }")
    _assert_same("pub const ACCENT: Color = Color::hex(0x1264A3);", "pub const ACCENT: Color = Color::hex(0xFF5500);")
    _assert_same(
        "pub const RED: Color = Color { r: 0.92, g: 0.34, b: 0.34, a: 1.0 };",
        "pub const RED: Color = Color { r: 0.20, g: 0.80, b: 0.40, a: 1.0 };",
    )
    _assert_same(
        "const STYLE: TextStyle = TextStyle::new(15.0, 640.0).lh(22.0);",
        "const STYLE: TextStyle = TextStyle::new(18.0, 700.0).lh(26.0);",
    )
    _assert_same(
        "struct Theme; impl Theme { pub const ACCENT: &str = \"#1264A3\"; pub const PAD: f32 = 8.0; }",
        "struct Theme; impl Theme { pub const ACCENT: &str = \"#00AA88\"; pub const PAD: f32 = 12.0; }",
    )
    _assert_same("fn view() -> f32 { const PAD: f32 = 8.0; PAD }", "fn view() -> f32 { const PAD: f32 = 16.0; PAD }")
    _assert_same(
        "#[doc = \"spacing\"] #[allow(dead_code)] pub const GAP: f32 = 4.0;",
        "#[doc = \"spacing\"] #[allow(dead_code)] pub const GAP: f32 = 8.0;",
    )


def test_const_type_visibility_signature_and_layout_changes_still_restart() raises:
    # Type, visibility, name, or array-length changes
    _assert_differs("const PAD: f32 = 12.0;", "const PAD: f64 = 12.0;")
    _assert_differs("const PAD: f32 = 12.0;", "pub const PAD: f32 = 12.0;")
    _assert_differs("const PAD: f32 = 12.0;", "const GAP: f32 = 12.0;")
    _assert_differs("pub const BG: [f32; 4] = [0.0; 4];", "pub const BG: [f32; 3] = [0.0; 3];")
    # Array length and const-generic uses in types
    _assert_differs("const N: usize = 8; struct S { buf: [u8; N] }", "const N: usize = 16; struct S { buf: [u8; N] }")
    _assert_differs(
        "const N: usize = 8; struct S { items: ArrayVec<u8, N> }",
        "const N: usize = 16; struct S { items: ArrayVec<u8, N> }",
    )
    _assert_differs(
        "const N: usize = 8; fn make() -> [u8; N] { [0; N] }",
        "const N: usize = 16; fn make() -> [u8; N] { [0; N] }",
    )
    # Transitive const chain into a layout
    _assert_differs(
        "const A: usize = 4; const B: usize = A * 2; struct S { buf: [u8; B] }",
        "const A: usize = 8; const B: usize = A * 2; struct S { buf: [u8; B] }",
    )
    # Enum discriminants and #[repr]
    _assert_differs(
        "const TAG: u8 = 1; #[repr(u8)] enum E { A = TAG, B = 2 }",
        "const TAG: u8 = 3; #[repr(u8)] enum E { A = TAG, B = 2 }",
    )
    _assert_differs("#[repr(align(8))] struct S { x: u32 }", "#[repr(align(16))] struct S { x: u32 }")
    # Used in const fn, static, or main()
    _assert_differs(
        "const N: usize = 8; const fn cap() -> usize { N }",
        "const N: usize = 16; const fn cap() -> usize { N }",
    )
    _assert_differs(
        "const PAD: f32 = 12.0; static DEFAULT: f32 = PAD;",
        "const PAD: f32 = 16.0; static DEFAULT: f32 = PAD;",
    )
    _assert_differs("const W: f32 = 800.0; fn main() { let _ = W; }", "const W: f32 = 900.0; fn main() { let _ = W; }")
    # Local const used in local struct layout inside fn body
    _assert_differs(
        "fn view() { const N: usize = 4; struct Local { buf: [u8; N] } }",
        "fn view() { const N: usize = 8; struct Local { buf: [u8; N] } }",
    )
    # Non-pure initializer or unknown attribute or unnamed const
    _assert_differs("const PAD: f32 = 12.0;", "const PAD: f32 = { static X: u32 = 1; 12.0 };")
    _assert_differs(
        "#[cfg(feature = \"a\")] const PAD: f32 = 12.0;",
        "#[cfg(feature = \"a\")] const PAD: f32 = 16.0;",
    )
    _assert_differs("const _: usize = 1;", "const _: usize = 2;")
    # Constructor call changed (not just literal leaf) or repeat length changed
    _assert_differs(
        "pub const ACCENT: Color = Color::hex(0x1264A3);",
        "pub const ACCENT: Color = Color::rgb(1.0, 0.0, 0.0);",
    )
    _assert_differs(
        "pub const S: Holder = Holder { buf: [0u8; 4] };",
        "pub const S: Holder = Holder { buf: [0u8; 8] };",
    )
    # Visible const-generic scalar in single-file mode (could be used in [T; N] in another file)
    _assert_differs("pub const MAX_ITEMS: usize = 8;", "pub const MAX_ITEMS: usize = 16;")
    _assert_differs("pub const TAG: u8 = 1;", "pub const TAG: u8 = 2;")
    _assert_differs("mod child; const MAX_ITEMS: usize = 8;", "mod child; const MAX_ITEMS: usize = 16;")
    # Static edits always restart
    _assert_differs("static PAD: f32 = 12.0;", "static PAD: f32 = 16.0;")


def test_setup_fn_body_edits_patch_while_main_edits_restart() raises:
    var base = "const ACCENT: &str = \"#1264A3\"; fn setup(s: &mut State, _wake: Waker) { s.accent = ACCENT; s.font_size = 14.0; } fn main() { let mut spec = AppSpec::new(\"App\", (800.0, 600.0), State::default, view); spec.setup = Some(setup); }"
    # setup() body edit should hot-patch
    _assert_same(base, base.replace("14.0", "16.0"))
    # const used only by setup() should hot-patch
    _assert_same(base, base.replace("#1264A3", "#E04F5F"))
    # main() startup edit must still restart
    _assert_differs(base, base.replace("800.0", "900.0"))


def test_check_edit_in_crate_allows_safe_pub_integer_consts_and_blocks_cross_file_layouts() raises:
    var before = "pub const ACCENT_HEX: u32 = 0x1264A3; pub const MAX_ITEMS: usize = 8;"
    var edit_accent = before.replace("0x1264A3", "0xFF5500")
    var edit_max = before.replace("= 8;", "= 16;")
    var view_rs = "fn view() -> u32 { crate::theme::ACCENT_HEX }"
    var state_rs = "pub struct State { pub buf: [u8; crate::theme::MAX_ITEMS] }"
    var siblings: List[String] = [view_rs, state_rs]
    assert_equal(check_edit_in_crate(before, edit_accent, siblings).kind, OUTCOME_COMPATIBLE)
    assert_equal(check_edit_in_crate(before, edit_max, siblings).kind, OUTCOME_RESTART_NEEDED)

    # Transitive cross-file const chain into another file's layout must restart.
    var a_before = "pub const BASE: usize = 4;"
    var a_after = "pub const BASE: usize = 8;"
    var b_rs = "pub const DOUBLE: usize = crate::a::BASE * 2;"
    var c_rs = "pub struct Buf { data: [u8; crate::b::DOUBLE] }"
    var chain: List[String] = [b_rs, c_rs]
    assert_equal(check_edit_in_crate(a_before, a_after, chain).kind, OUTCOME_RESTART_NEEDED)

    # Renamed import in another file conservatively pins the imported const.
    var renamed = "use crate::theme::ACCENT_HEX as COLOR; pub enum E { A = COLOR as isize }"
    var renamed_siblings: List[String] = [renamed]
    assert_equal(check_edit_in_crate(before, edit_accent, renamed_siblings).kind, OUTCOME_RESTART_NEEDED)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
