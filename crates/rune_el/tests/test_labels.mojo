# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/labels.rs (behaviour checks from its doc examples; no upstream tests)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from std.testing import TestSuite, assert_true, assert_false, assert_equal

from rune_el.labels import Label, Labels, english
from rune_text_types.tt_direction import Direction


def german_caption_names(item: Label) -> Optional[String]:
    match item:
        case Label.Maximize():
            return Optional[String]("Maximieren")
        case Label.Restore():
            return Optional[String]("Wiederherstellen")
        case _:
            return None


def german_link_and_image_names(item: Label) -> Optional[String]:
    match item:
        case Label.OpenLink():
            return Optional[String]("Link öffnen")
        case Label.CopyLink():
            return Optional[String]("Link kopieren")
        case Label.SaveImageAs():
            return Optional[String]("Bild speichern unter…")
        case Label.CopyImage():
            return Optional[String]("Bild kopieren")
        case Label.CopyImageAddress():
            return Optional[String]("Bildadresse kopieren")
        case _:
            return None


def test_english_defaults() raises:
    assert_equal(english(Label.Cut()), "Cut")
    assert_equal(english(Label.SelectAll()), "Select All")
    assert_equal(english(Label.About("Rune")), "About Rune")
    assert_equal(english(Label.Hide("Rune")), "Hide Rune")
    assert_equal(english(Label.Quit("Rune")), "Quit Rune")
    assert_equal(english(Label.Language("de-DE")), "de-DE")
    assert_equal(english(Label.Menu("Edit")), "Edit")
    assert_equal(english(Label.Key("Ctrl")), "Ctrl")
    assert_equal(english(Label.Search(Optional[String]())), "Search")
    assert_equal(english(Label.Search(Optional[String](""))), "Search")
    assert_equal(english(Label.Search(Optional[String]("Notes"))), "Search Notes")
    assert_equal(english(Label.MatchCount(2, 5)), "2 of 5")
    assert_equal(english(Label.MatchCount(0, 0)), "0 of 0")
    assert_equal(english(Label.MoreNestedLines(1)), "1 more nested line")
    assert_equal(english(Label.MoreNestedLines(3)), "3 more nested lines")
    assert_equal(english(Label.ExpandFold(7)), "Expand fold at line 7")
    assert_equal(english(Label.CollapseFold(7)), "Collapse fold at line 7")
    assert_equal(english(Label.ResizeColumn("Name")), "Resize Name")
    assert_equal(
        english(Label.ResizeColumnHint()),
        "Drag, or use Left and Right arrow keys; Enter fits or resets",
    )
    assert_equal(english(Label.SaveImageAs()), "Save Image As…")


def test_unnamed_labels_read_english() raises:
    var labels = Labels()
    assert_equal(labels.label(Label.Cut()), "Cut")
    assert_false(Bool(labels.named(Label.Cut())))
    assert_equal(labels.current_epoch(), 0)


def test_namer_names_its_labels_and_keeps_english_for_the_rest() raises:
    var labels = Labels()
    labels.set_labels(german_caption_names)
    assert_equal(labels.label(Label.Maximize()), "Maximieren")
    assert_equal(labels.label(Label.Restore()), "Wiederherstellen")
    assert_equal(labels.label(Label.Minimize()), "Minimize")
    assert_equal(labels.label(Label.Close()), "Close")


def test_namer_names_links_and_images() raises:
    var labels = Labels()
    labels.set_labels(german_link_and_image_names)
    assert_equal(labels.label(Label.OpenLink()), "Link öffnen")
    assert_equal(labels.label(Label.CopyLink()), "Link kopieren")
    assert_equal(labels.label(Label.SaveImageAs()), "Bild speichern unter…")
    assert_equal(labels.label(Label.CopyImage()), "Bild kopieren")
    assert_equal(labels.label(Label.CopyImageAddress()), "Bildadresse kopieren")
    assert_equal(labels.label(Label.Copy()), "Copy")


def test_set_labels_bumps_epoch_each_time() raises:
    var labels = Labels()
    labels.set_labels(german_caption_names)
    assert_equal(labels.current_epoch(), 1)
    labels.set_labels(german_link_and_image_names)
    assert_equal(labels.current_epoch(), 2)
    # The newer namer replaced the older one.
    assert_equal(labels.label(Label.Maximize()), "Maximize")
    assert_equal(labels.label(Label.OpenLink()), "Link öffnen")


def test_locale_is_stored() raises:
    var labels = Labels()
    assert_false(Bool(labels.locale()))
    labels.set_locale("zh-Hant")
    assert_equal(labels.locale().value(), "zh-Hant")


def test_direction_only_rtl_is_right_to_left() raises:
    var labels = Labels()
    assert_false(labels.is_rtl())
    labels.set_direction(Direction.Rtl)
    assert_true(labels.is_rtl())
    labels.set_direction(Direction.Auto)
    assert_false(labels.is_rtl())
    labels.set_direction(Direction.Ltr)
    assert_false(labels.is_rtl())


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
