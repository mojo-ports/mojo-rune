# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-cli/src/guard/regression_tests.rs (8 tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.

from std.testing import TestSuite, assert_equal

from rune_cli.`guard`.mod import (
    OUTCOME_COMPATIBLE,
    OUTCOME_RESTART_NEEDED,
    OUTCOME_SYNTAX_ERROR,
    check_edit,
    check_edit_in_crate,
    contract,
)


def test_braced_const_generic_return_and_impl_headers_are_preserved() raises:
    var base = "fn f() -> Buf<{4}> { todo!() }"
    var changed_sig = "fn f() -> Buf<{8}> { todo!() }"
    var changed_body = "fn f() -> Buf<{4}> { panic!() }"
    assert_equal(check_edit(base, changed_body).kind, OUTCOME_COMPATIBLE)
    assert_equal(check_edit(base, changed_sig).kind, OUTCOME_RESTART_NEEDED)

    var where_base = "fn f<T>() -> fn() -> Buf<{4}> where Foo<{2}>: Bar<T> { todo!() }"
    var where_body = "fn f<T>() -> fn() -> Buf<{4}> where Foo<{2}>: Bar<T> { unreachable!() }"
    var where_sig = "fn f<T>() -> fn() -> Buf<{4}> where Foo<{9}>: Bar<T> { todo!() }"
    assert_equal(check_edit(where_base, where_body).kind, OUTCOME_COMPATIBLE)
    assert_equal(check_edit(where_base, where_sig).kind, OUTCOME_RESTART_NEEDED)

    var impl_base = "impl Buf<{4}> { fn get(&self) -> u32 { 1 } }"
    var impl_body = "impl Buf<{4}> { fn get(&self) -> u32 { 2 } }"
    var impl_sig = "impl Buf<{8}> { fn get(&self) -> u32 { 1 } }"
    assert_equal(check_edit(impl_base, impl_body).kind, OUTCOME_COMPATIBLE)
    assert_equal(check_edit(impl_base, impl_sig).kind, OUTCOME_RESTART_NEEDED)

    # Braced const generic in a `const` item with an associated-type `=` stays balanced.
    assert_equal(
        check_edit(
            "const X: &dyn Iterator<Item = u8> = &[];",
            "const X: &dyn Iterator<Item = u16> = &[];",
        ).kind,
        OUTCOME_RESTART_NEEDED,
    )


def test_inner_and_outer_attributes_preserve_statement_start_for_nested_items() raises:
    var base = "fn f() { #![allow(dead_code)] static X: u32 = 1; }"
    var edited = "fn f() { #![allow(dead_code)] static X: u32 = 2; }"
    assert_equal(check_edit(base, edited).kind, OUTCOME_RESTART_NEEDED)

    var with_outer = "fn f() { #![allow(dead_code)] #[allow(unused)] static X: u32 = 1; }"
    var with_outer_edited = "fn f() { #![allow(dead_code)] #[allow(unused)] static X: u32 = 2; }"
    assert_equal(check_edit(with_outer, with_outer_edited).kind, OUTCOME_RESTART_NEEDED)

    var pinned_base = "const A: u32 = 1; fn f() { #![allow(dead_code)] static X: u32 = A; }"
    var pinned_edited = "const A: u32 = 2; fn f() { #![allow(dead_code)] static X: u32 = A; }"
    assert_equal(check_edit(pinned_base, pinned_edited).kind, OUTCOME_RESTART_NEEDED)


def test_multibyte_utf8_in_block_comments_and_malformed_escapes_never_panics() raises:
    var base = "/* café 🦀 /* nested naïve */ */ fn view() -> u32 { /* résumé */ 1 }"
    var edited = "/* café 🦀 /* nested naïve */ */ fn view() -> u32 { /* über */ 2 }"
    assert_equal(check_edit(base, edited).kind, OUTCOME_COMPATIBLE)

    var bad: List[String] = [
        "fn view() { let _ = '\\xé'; }",
        "fn view() { let _ = '\\x1é'; }",
        "fn view() { let _ = '\\u{café}'; }",
        "fn view() { let _ = '\\u{é'; }",
        "/* unterminated café",
    ]
    # Must return Ok or Err cleanly without panicking on UTF-8 char boundaries.
    for b in bad:
        try:
            _ = contract(b)
        except:
            pass
    assert_equal(check_edit("fn view() {}", "fn view() { let _ = '\\x1é'; }").kind, OUTCOME_SYNTAX_ERROR)


def test_rejects_malformed_let_statements_and_item_headers() raises:
    var bad: List[String] = [
        "fn f() { let = ; }",
        "fn f() { let x = ; }",
        "fn f() { let x: = 1; }",
        "fn f() { let mut = 1; }",
        "fn f() { let ; }",
        "fn f() { = 1; }",
        "fn f() { const X: = 1; }",
        "fn main() { let = ; }",
        "fn f {}",
        "fn f() -> {}",
        "fn let() {}",
        "use ;",
        "struct ;",
        "static X = 1;",
    ]
    for b in bad:
        assert_equal(check_edit("fn ok() {}", b).kind, OUTCOME_SYNTAX_ERROR)

    # Valid let-else, if-let, while-let, and typed destructuring still pass and scrub.
    var valid = "fn f(o: Option<u32>) -> u32 { #[allow(unused)] let (a, b): (u32, u32) = (1, 2); let Some(v) = o else { return 0; }; if let Some(x) = Some(v) { x + a + b } else { 0 } }"
    assert_equal(check_edit(valid, valid.replace("x + a + b", "x + 9")).kind, OUTCOME_COMPATIBLE)


def test_safe_macro_args_fall_back_to_opaque_when_not_parseable_as_expressions() raises:
    # Guarded `matches!` patterns cannot be parsed as plain expressions; retain as opaque contract.
    var guarded_a = "fn f(x: Option<i32>) -> bool { matches!(x, Some(v) if v > 0) }"
    var guarded_b = "fn f(x: Option<i32>) -> bool { matches!(x, Some(v) if v > 1) }"
    assert_equal(check_edit(guarded_a, guarded_b).kind, OUTCOME_RESTART_NEEDED)

    # `ref` binding and trailing `..` struct patterns are also pattern-only.
    assert_equal(
        check_edit(
            "fn f(x: Option<i32>) -> bool { matches!(x, Some(ref v)) }",
            "fn f(x: Option<i32>) -> bool { matches!(x, Some(ref w)) }",
        ).kind,
        OUTCOME_RESTART_NEEDED,
    )
    assert_equal(
        check_edit(
            "fn f(x: S) -> bool { matches!(x, S { a, .. }) }",
            "fn f(x: S) -> bool { matches!(x, S { b, .. }) }",
        ).kind,
        OUTCOME_RESTART_NEEDED,
    )

    # Plain expression arguments inside `matches!`, `format!`, and `vec!` remain scrubbable.
    assert_equal(
        check_edit(
            "fn f(x: u32) -> bool { matches!(x, 1 | 2) }",
            "fn f(x: u32) -> bool { matches!(x, 3 | 4) }",
        ).kind,
        OUTCOME_COMPATIBLE,
    )
    assert_equal(
        check_edit(
            "fn f(a: u32) -> String { format!(\"{:?}\", a..) }",
            "fn f(a: u32) -> String { format!(\"{:?}\", 1..a) }",
        ).kind,
        OUTCOME_COMPATIBLE,
    )


def test_raw_ident_const_pinning_and_keyword_fn_names() raises:
    var cases: List[String] = [
        "const r#N: usize = 4; struct S([u8; N]);",
        "const N: usize = 4; struct S([u8; r#N]);",
        "const r#type: usize = 4; struct S([u8; r#type]);",
        "const r#TITLE: &str = \"a\"; fn main() { let _ = TITLE; }",
        "const TITLE: &str = \"a\"; fn r#main() { let _ = TITLE; }",
        "fn r#main() { let _ = 1; }",
        "fn view() { const r#N: usize = 4; struct L([u8; N]); }",
        "fn view() { const N: usize = 4; struct L([u8; r#N]); }",
        "const fn r#match() -> u32 { 1 }",
    ]
    var afters: List[String] = [
        "const r#N: usize = 8; struct S([u8; N]);",
        "const N: usize = 8; struct S([u8; r#N]);",
        "const r#type: usize = 8; struct S([u8; r#type]);",
        "const r#TITLE: &str = \"b\"; fn main() { let _ = TITLE; }",
        "const TITLE: &str = \"b\"; fn r#main() { let _ = TITLE; }",
        "fn r#main() { let _ = 2; }",
        "fn view() { const r#N: usize = 8; struct L([u8; N]); }",
        "fn view() { const N: usize = 8; struct L([u8; r#N]); }",
        "const fn r#match() -> u32 { 2 }",
    ]
    for i in range(len(cases)):
        assert_equal(check_edit(cases[i], afters[i]).kind, OUTCOME_RESTART_NEEDED)
    assert_equal(
        check_edit(
            "const r#TITLE: &str = \"a\"; fn view() -> &'static str { TITLE }",
            "const r#TITLE: &str = \"b\"; fn view() -> &'static str { TITLE }",
        ).kind,
        OUTCOME_COMPATIBLE,
    )
    assert_equal(check_edit("fn r#match() -> u32 { 1 }", "fn r#match() -> u32 { 2 }").kind, OUTCOME_COMPATIBLE)
    var sib_a: List[String] = ["use crate::HEX as C; enum E { A = C as isize }"]
    assert_equal(
        check_edit_in_crate("pub const r#HEX: u32 = 1;", "pub const r#HEX: u32 = 2;", sib_a).kind,
        OUTCOME_RESTART_NEEDED,
    )
    var sib_b: List[String] = ["use crate::r#HEX as C; enum E { A = C as isize }"]
    assert_equal(
        check_edit_in_crate("pub const HEX: u32 = 1;", "pub const HEX: u32 = 2;", sib_b).kind,
        OUTCOME_RESTART_NEEDED,
    )


def test_format_string_placeholders_pin_consts_only_in_pinned_contexts() raises:
    var pinned_befores: List[String] = [
        "const TITLE: &str = \"a\"; fn main() { println!(\"{TITLE}\"); }",
        "const TITLE: &str = \"a\"; fn main() { println!(\"{r#TITLE}\"); }",
        "const TITLE: &str = \"a\"; fn main() { println!(\"{TITLE }\"); }",
        "const TITLE: &str = \"a\"; fn main() { println!(\"{ r#TITLE }\"); }",
        "const TITLE: &str = \"a\"; fn main() { println!(r#\"{TITLE}\"#); }",
        "const TITLE: &str = \"a\"; fn main() { println!(\"{{{TITLE}}}\"); }",
        "const WIDTH: usize = 4; fn main() { println!(\"{:WIDTH$}\", 1); }",
        "const WIDTH: usize = 4; fn main() { println!(\"{:0WIDTH$}\", 1); }",
        "const PREC: usize = 2; fn main() { println!(\"{:>4.PREC$}\", 1.5); }",
        "const WIDTH: usize = 6; const PREC: usize = 2; fn main() { println!(\"{:WIDTH$.PREC$}\", 1.5); }",
        "const TITLE: &str = \"a\"; fn view() { log_macro!(\"{TITLE}\"); }",
    ]
    var pinned_afters: List[String] = [
        "const TITLE: &str = \"b\"; fn main() { println!(\"{TITLE}\"); }",
        "const TITLE: &str = \"b\"; fn main() { println!(\"{r#TITLE}\"); }",
        "const TITLE: &str = \"b\"; fn main() { println!(\"{TITLE }\"); }",
        "const TITLE: &str = \"b\"; fn main() { println!(\"{ r#TITLE }\"); }",
        "const TITLE: &str = \"b\"; fn main() { println!(r#\"{TITLE}\"#); }",
        "const TITLE: &str = \"b\"; fn main() { println!(\"{{{TITLE}}}\"); }",
        "const WIDTH: usize = 8; fn main() { println!(\"{:WIDTH$}\", 1); }",
        "const WIDTH: usize = 8; fn main() { println!(\"{:0WIDTH$}\", 1); }",
        "const PREC: usize = 3; fn main() { println!(\"{:>4.PREC$}\", 1.5); }",
        "const WIDTH: usize = 6; const PREC: usize = 3; fn main() { println!(\"{:WIDTH$.PREC$}\", 1.5); }",
        "const TITLE: &str = \"b\"; fn view() { log_macro!(\"{TITLE}\"); }",
    ]
    for i in range(len(pinned_befores)):
        assert_equal(check_edit(pinned_befores[i], pinned_afters[i]).kind, OUTCOME_RESTART_NEEDED)

    var free_befores: List[String] = [
        "const TITLE: &str = \"a\"; fn view() -> String { format!(\"{TITLE}\") }",
        "const TITLE: &str = \"a\"; fn main() { println!(\"{{TITLE}}\"); }",
        "const A: &str = \"x\"; fn main() { println!(\"\\u{A}\"); }",
        "const X: &str = \"a\"; fn main() { println!(\"{0:1$}\", 1, 2); }",
    ]
    var free_afters: List[String] = [
        "const TITLE: &str = \"b\"; fn view() -> String { format!(\"{TITLE}\") }",
        "const TITLE: &str = \"b\"; fn main() { println!(\"{{TITLE}}\"); }",
        "const A: &str = \"y\"; fn main() { println!(\"\\u{A}\"); }",
        "const X: &str = \"b\"; fn main() { println!(\"{0:1$}\", 1, 2); }",
    ]
    for i in range(len(free_befores)):
        assert_equal(check_edit(free_befores[i], free_afters[i]).kind, OUTCOME_COMPATIBLE)


def test_destructuring_and_deref_control_flow_assignments_allow_eq_while_bare_eq_rejects() raises:
    var befores: List[String] = [
        "fn f(next: Point, other: Point) { let (mut x, mut y); Point { x, y } = next; }",
        "fn f(cond: bool, a: &mut i32, b: &mut i32) { *if cond { a } else { b } = 1; }",
        "fn f(c1: bool, c2: bool, a: &mut i32, b: &mut i32, c: &mut i32) { *if c1 { a } else if c2 { b } else { c } = 1; }",
        "fn f(x: u32, a: &mut i32, b: &mut i32) { *match x { 0 => a, _ => b } = 1; }",
    ]
    var afters: List[String] = [
        "fn f(next: Point, other: Point) { let (mut x, mut y); Point { x, y } = other; }",
        "fn f(cond: bool, a: &mut i32, b: &mut i32) { *if cond { a } else { b } = 2; }",
        "fn f(c1: bool, c2: bool, a: &mut i32, b: &mut i32, c: &mut i32) { *if c1 { a } else if c2 { b } else { c } = 2; }",
        "fn f(x: u32, a: &mut i32, b: &mut i32) { *match x { 0 => a, _ => b } = 2; }",
    ]
    for i in range(len(befores)):
        assert_equal(check_edit(befores[i], afters[i]).kind, OUTCOME_COMPATIBLE)

    var bad: List[String] = [
        "fn f() { = 1; }",
        "fn f() { foo(); = 1; }",
        "fn f() { if c {} = 1; }",
        "fn f() { if c {} else {} = 1; }",
        "fn f() { if c {} else if d {} = 1; }",
        "fn f() { match x {} = 1; }",
        "fn f() { loop {} = 1; }",
        "fn f() { while c {} = 1; }",
        "fn f() { for x in xs {} = 1; }",
        "fn f() { 'a: loop {} = 1; }",
        "fn f() { { let _ = 1; } = 1; }",
        "fn f() { unsafe { let _ = 1; } = 1; }",
        "fn f() { async { let _ = 1; } = 1; }",
        "fn f() { const { 1 } = 1; }",
    ]
    for b in bad:
        assert_equal(check_edit("fn ok() {}", b).kind, OUTCOME_SYNTAX_ERROR)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
