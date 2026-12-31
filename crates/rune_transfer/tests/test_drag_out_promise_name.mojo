# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-transfer/src/drag_out/promise_tests.rs
# (sanitize_strips_traversal..., sanitize_truncates..., unique_promise_names_deduplicates...).
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_equal, assert_true
from rune_transfer.drag_out.promise.name import (
    sanitize_promise_name,
    unique_sanitized_names,
)


def test_sanitize_traversal_and_separators() raises:
    assert_equal(sanitize_promise_name("report.pdf"), "report.pdf")
    assert_equal(sanitize_promise_name("../../etc/passwd"), "passwd")
    assert_equal(sanitize_promise_name("..\\..\\Windows\\win.ini"), "win.ini")
    assert_equal(
        sanitize_promise_name("C:\\Users\\alice\\notes.txt"), "notes.txt"
    )
    assert_equal(sanitize_promise_name("dir/sub/report.pdf/"), "report.pdf")
    assert_equal(sanitize_promise_name(".."), "file")
    assert_equal(sanitize_promise_name("."), "file")
    assert_equal(sanitize_promise_name("..."), "file")
    assert_equal(sanitize_promise_name("a/b/.."), "file")
    assert_equal(sanitize_promise_name("/"), "file")
    assert_equal(sanitize_promise_name("\\"), "file")
    assert_equal(sanitize_promise_name(""), "file")
    assert_equal(sanitize_promise_name("   \t\r\n  "), "file")


def test_sanitize_control_and_bidi() raises:
    assert_equal(sanitize_promise_name("foo\0bar.txt"), "foobar.txt")
    assert_equal(sanitize_promise_name(".\0."), "file")
    assert_equal(sanitize_promise_name("a/\x01b\x1f.log\x7f"), "b.log")
    assert_equal(
        sanitize_promise_name("invoice\u202efdp.exe"), "invoicefdp.exe"
    )


def test_sanitize_illegal_chars_and_trim() raises:
    assert_equal(
        sanitize_promise_name('a<b>c:d"e|f?g*h.txt'), "a_b_c_d_e_f_g_h.txt"
    )
    assert_equal(sanitize_promise_name("  draft.txt. . "), "draft.txt")
    assert_equal(sanitize_promise_name(".gitignore"), ".gitignore")


def test_sanitize_reserved_device_names() raises:
    assert_equal(sanitize_promise_name("CON"), "_CON")
    assert_equal(sanitize_promise_name("con.pdf"), "_con.pdf")
    assert_equal(sanitize_promise_name("NUL.tar.gz"), "_NUL.tar.gz")
    assert_equal(sanitize_promise_name("prn .txt"), "_prn .txt")
    assert_equal(sanitize_promise_name("COM1"), "_COM1")
    assert_equal(sanitize_promise_name("lpt9.log"), "_lpt9.log")
    assert_equal(sanitize_promise_name("AUX"), "_AUX")
    assert_equal(sanitize_promise_name("console.log"), "console.log")


def test_sanitize_truncates_preserving_extension() raises:
    var long_ascii = String("")
    for _ in range(300):
        long_ascii += "a"
    var clean = sanitize_promise_name(long_ascii + ".pdf")
    assert_equal(clean.byte_length(), 255)
    assert_true(clean.endswith(".pdf"))

    var long_emoji = String("")
    for _ in range(200):
        long_emoji += "\U0001F600"
    var clean_emoji = sanitize_promise_name(long_emoji + ".png")
    assert_true(clean_emoji.byte_length() <= 255)
    assert_true(clean_emoji.endswith(".png"))


def test_unique_names_case_insensitive() raises:
    var items = List[String]()
    items.append("report.pdf")
    items.append("report.pdf")
    items.append("REPORT.PDF")
    items.append("README")
    items.append("README")
    items.append(".env")
    items.append(".env")
    var names = unique_sanitized_names(items)
    assert_equal(names[0], "report.pdf")
    assert_equal(names[1], "report (2).pdf")
    assert_equal(names[2], "REPORT (3).PDF")
    assert_equal(names[3], "README")
    assert_equal(names[4], "README (2)")
    assert_equal(names[5], ".env")
    assert_equal(names[6], ".env (2)")


def test_unique_names_case_folds_unicode() raises:
    var items = List[String]()
    items.append("Ä.txt")
    items.append("ä.txt")
    var names = unique_sanitized_names(items)
    assert_equal(names[0], "Ä.txt")
    assert_equal(names[1], "ä (2).txt")


def test_reserved_names_handle_unicode_spaces_superscripts_and_truncation() raises:
    assert_equal(sanitize_promise_name("con\u00a0.txt"), "_con\u00a0.txt")
    assert_equal(sanitize_promise_name("PRN\u3000.pdf"), "_PRN\u3000.pdf")
    assert_equal(sanitize_promise_name("COM\u00b9"), "_COM\u00b9")
    assert_equal(sanitize_promise_name("lpt\u00b3.log"), "_lpt\u00b3.log")

    var long_reserved = String("CON")
    for _ in range(252):
        long_reserved += " "
    long_reserved += "a"
    assert_equal(sanitize_promise_name(long_reserved), "_CON")


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
