"""Tests for rune_el a11y/roles (part 86.23). Upstream has no tests for roles.rs; these pin the
mapping rules that the upstream code documents."""
from std.testing import TestSuite, assert_equal, assert_true, assert_false
from rune_a11y.roles import Role
from rune_el.a11y.roles.mod import (
    RoleCtx,
    new_role_ctx,
    index,
    spec,
    intern_role,
    name_at,
    ak_role,
    map_role,
    warn_nameless,
    default_live,
    container_tag,
    container_aria,
    web_control_role,
    takes_pointer,
    named_from_content,
    selectable_item,
    checked_as_selected,
    leaf_control,
    named_by_bridge,
    ordered_set,
    ordered_set_item_in,
    composite_item,
    table_container,
    popup_modal,
    ak_focus_role,
)
from rune_el.a11y.roles.catalog import LiveRegion, roles


def test_catalog_has_90_entries_and_unique_names() raises:
    var table = roles()
    assert_equal(len(table), 90)
    for i in range(len(table)):
        for j in range(i + 1, len(table)):
            assert_false(table[i].name == table[j].name)


def test_index_and_intern_canonical_only() raises:
    assert_true(index("button"))
    assert_equal(intern_role("button").value(), "button")
    assert_equal(intern_role("root_web_area").value(), "root_web_area")
    assert_false(index("Button"))
    assert_false(index(" button"))
    assert_false(index("no-such-role"))
    assert_equal(name_at(0).value(), "group")
    assert_false(name_at(90))


def test_spec_and_mapping_lookup() raises:
    assert_equal(spec("alert").value().name, "alert")
    assert_true(ak_role("text").value().fixed == Role.Label)
    assert_false(ak_role("unknown-role"))


def test_bare_group_and_icon_are_omitted() raises:
    var cx = new_role_ctx()
    assert_false(map_role("group", cx))
    assert_false(map_role("icon", cx))
    assert_false(map_role("none", cx))
    assert_false(map_role("presentation", cx))
    cx.labelled = True
    assert_true(map_role("icon", cx).value() == Role.Image)
    assert_true(map_role("group", cx).value() == Role.Group)


def test_modal_and_scroll_groups() raises:
    var cx = new_role_ctx()
    cx.modal = True
    assert_true(map_role("group", cx).value() == Role.Dialog)
    var scroll = new_role_ctx()
    scroll.scrolls = True
    assert_true(map_role("group", scroll).value() == Role.ScrollView)
    var text = new_role_ctx()
    text.has_text = True
    assert_true(map_role("group", text).value() == Role.Label)


def test_button_promotes_to_default() raises:
    var cx = new_role_ctx()
    assert_true(map_role("button", cx).value() == Role.Button)
    cx.default_button = True
    assert_true(map_role("button", cx).value() == Role.DefaultButton)


def test_input_context_overrides_role() raises:
    var cx = new_role_ctx()
    cx.input = True
    assert_true(map_role("textbox", cx).value() == Role.TextInput)
    assert_true(map_role("searchbox", cx).value() == Role.SearchInput)
    assert_true(map_role("combobox", cx).value() == Role.EditableComboBox)
    cx.multiline = True
    assert_true(map_role("textbox", cx).value() == Role.MultilineTextInput)
    cx.secure = True
    assert_true(map_role("textbox", cx).value() == Role.PasswordInput)


def test_separator_and_fallback() raises:
    var cx = new_role_ctx()
    assert_false(map_role("sidebar-grip", cx))
    cx.focusable = True
    assert_true(map_role("sidebar-grip", cx).value() == Role.Splitter)
    var fb = new_role_ctx()
    fb.pressable = True
    fb.focusable = True
    assert_true(map_role("no-such-role", fb).value() == Role.Button)
    assert_true(map_role("no-such-role", new_role_ctx()).value() == Role.Group)


def test_live_region_defaults_and_container_tags() raises:
    assert_true(default_live("alert").value() == LiveRegion.Assertive)
    assert_true(default_live("status").value() == LiveRegion.Polite)
    assert_false(default_live("button"))
    assert_equal(container_tag("list").value(), "ul")
    assert_equal(container_tag("alert").value(), "div")
    assert_equal(container_aria("listbox").value(), "listbox")
    assert_false(container_aria("list"))
    assert_false(container_tag("button"))


def test_warnings_and_pointer_flags() raises:
    assert_true(warn_nameless("button"))
    assert_false(warn_nameless("group"))
    assert_true(takes_pointer("checkbox"))
    assert_false(takes_pointer("text"))
    assert_equal(web_control_role("tab").value(), "tab")
    assert_false(web_control_role("button"))


def test_trait_flags() raises:
    assert_true(named_from_content(Role.Cell))
    assert_false(named_from_content(Role.Group))
    assert_true(selectable_item(Role.Tab))
    assert_true(checked_as_selected(Role.Tab))
    assert_false(checked_as_selected(Role.Switch))
    assert_true(leaf_control(Role.Button))
    assert_true(named_by_bridge(Role.Link))
    assert_equal(ak_focus_role(Role.Image), "img")
    assert_equal(ak_focus_role(Role.Feed), "feed")


def test_ordered_set_and_tables() raises:
    assert_true(ordered_set(Role.List))
    assert_false(ordered_set(Role.Grid))
    assert_true(ordered_set_item_in(Role.Row, Role.TreeGrid) == ordered_set(Role.TreeGrid))
    assert_false(ordered_set_item_in(Role.Row, Role.Grid))
    assert_true(ordered_set_item_in(Role.TreeItem, Role.Group))
    assert_false(ordered_set_item_in(Role.Heading, Role.Group))
    assert_true(composite_item(Role.GridCell))
    assert_true(table_container(Role.Table))
    assert_true(popup_modal(Role.Menu))
    assert_false(popup_modal(Role.Dialog))


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
