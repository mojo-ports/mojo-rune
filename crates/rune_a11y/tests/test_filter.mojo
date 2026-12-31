# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-a11y/src/filter_tests.rs.
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Tests for filter.mojo (part 84.3, A2).

Ported (3 of 4 upstream tests in filter_tests.rs):
- common_filter_keeps_distant_clipped_rows_only_inside_document_subtrees
- common_filter_excludes_distant_terminal_directly_inside_document
- common_filter_clips_inner_scroll_views_inside_root_web_area_unless_in_document_or_feed

Not ported: hit_test_ignores_clipped_offscreen_document_rows_overlapping_earlier_sibling. It needs
`node_at_point` and transforms in hit testing, which are not ported yet.
"""
from std.testing import TestSuite, assert_true

from rune_a11y.filter import FilterResult, common_filter, is_clipped_by_scroll_parent
from rune_a11y.geometry import Point, Rect
from rune_a11y.model.mod import Node, NodeId, TreeId, TreeInfo, TreeUpdate, UpdateKind
from rune_a11y.model.props import (
    new_node,
    set_bounds,
    set_children,
    set_clips_children,
    set_hidden,
)
from rune_a11y.roles import Role
from rune_a11y.tree.node_ref import NodeRef, node_by_id
from rune_a11y.tree.store import A11yTree


def bounded(role: Role, y0: Float64, y1: Float64) -> Node:
    var n = new_node(role)
    set_bounds(n, Rect.from_points(Point(0.0, y0), Point(100.0, y1)))
    return n^


def ids_list(base: UInt64, count: Int) -> List[NodeId]:
    var out = List[NodeId]()
    for i in range(count):
        out.append(NodeId(base + UInt64(i)))
    return out^


def kids(ids: List[NodeId]) -> List[NodeId]:
    return ids.copy()


def add_five_rows(mut nodes: List[Tuple[NodeId, Node]], base: UInt64, role: Role) -> List[NodeId]:
    """Five rows at y = -40..-20, -20..0, 0..20, 20..40, 40..60, with ids base..base+4."""
    var ys = List[Tuple[Float64, Float64]]()
    ys.append((-40.0, -20.0))
    ys.append((-20.0, 0.0))
    ys.append((0.0, 20.0))
    ys.append((20.0, 40.0))
    ys.append((40.0, 60.0))
    var ids = ids_list(base, 5)
    for i in range(5):
        nodes.append((ids[i], bounded(role, ys[i][0], ys[i][1])))
    return ids^


def make_tree(root: NodeId, var nodes: List[Tuple[NodeId, Node]]) raises -> A11yTree:
    return A11yTree.new(
        TreeUpdate(
            nodes^,
            Optional[TreeInfo](TreeInfo.new(root)),
            TreeId.root(),
            root,
            UpdateKind.Full,
        ),
        False,
    )


def filt(mut tree: A11yTree, id: UInt64) raises -> FilterResult:
    return common_filter(node_by_id(tree, NodeId(id)).value())


def _always_include(node: NodeRef) -> FilterResult:
    return FilterResult.Include


def check_all(mut tree: A11yTree, ids: List[NodeId], want: FilterResult, label: String) raises:
    for i in range(len(ids)):
        assert_true(filt(tree, ids[i].value) == want, label + " " + String(ids[i].value))


def check_buf(mut tree: A11yTree, ids: List[NodeId], label: String) raises:
    """Scroll buffer: one item before and one after the viewport stay; the two ends are culled."""
    var want = [
        FilterResult.ExcludeSubtree,
        FilterResult.Include,
        FilterResult.Include,
        FilterResult.Include,
        FilterResult.ExcludeSubtree,
    ]
    for i in range(len(ids)):
        assert_true(filt(tree, ids[i].value) == want[i], label + " " + String(ids[i].value))


def test_common_filter_keeps_distant_clipped_rows_only_inside_document_subtrees() raises:
    var nodes = List[Tuple[NodeId, Node]]()

    # 1. Direct clipping Role::Document keeps all five rows.
    var doc_ids = add_five_rows(nodes, 10, Role.Paragraph)
    var doc = bounded(Role.Document, 0.0, 20.0)
    set_clips_children(doc)
    set_children(doc, kids(doc_ids))
    nodes.append((NodeId(1), doc^))

    # 2. Role::Document wrapping a clipping Role::ScrollView keeps all five rows.
    var nested_ids = add_five_rows(nodes, 20, Role.Paragraph)
    var nested_scroll = bounded(Role.ScrollView, 0.0, 20.0)
    set_clips_children(nested_scroll)
    set_children(nested_scroll, kids(nested_ids))
    var outer_doc = bounded(Role.Document, 0.0, 20.0)
    var outer_kids: List[NodeId] = [NodeId(3)]
    set_children(outer_doc, outer_kids)
    nodes.append((NodeId(2), outer_doc^))
    nodes.append((NodeId(3), nested_scroll^))

    # 3. Clipping Role::RootWebArea keeps all five rows.
    var web_ids = add_five_rows(nodes, 30, Role.Paragraph)
    var web = bounded(Role.RootWebArea, 0.0, 20.0)
    set_clips_children(web)
    set_children(web, kids(web_ids))
    nodes.append((NodeId(4), web^))

    # 4. Role::Document -> Role::Terminal -> clipping ScrollView keeps the 1-item buffer.
    var term_ids = add_five_rows(nodes, 40, Role.Paragraph)
    var term_scroll = bounded(Role.ScrollView, 0.0, 20.0)
    set_clips_children(term_scroll)
    set_children(term_scroll, kids(term_ids))
    var term = bounded(Role.Terminal, 0.0, 20.0)
    var term_kids: List[NodeId] = [NodeId(7)]
    set_children(term, term_kids)
    var term_doc = bounded(Role.Document, 0.0, 20.0)
    var term_doc_kids: List[NodeId] = [NodeId(6)]
    set_children(term_doc, term_doc_kids)
    nodes.append((NodeId(5), term_doc^))
    nodes.append((NodeId(6), term^))
    nodes.append((NodeId(7), term_scroll^))

    # 5. Plain clipping ScrollView containing Role::Document cards keeps the 1-item buffer.
    var card_ids = add_five_rows(nodes, 50, Role.Document)
    var plain_scroll = bounded(Role.ScrollView, 0.0, 20.0)
    set_clips_children(plain_scroll)
    set_children(plain_scroll, kids(card_ids))
    nodes.append((NodeId(8), plain_scroll^))

    # 6. Hidden rows and rows inside hidden wrappers stay excluded inside Role::Document.
    var hidden_row = bounded(Role.Paragraph, -80.0, -60.0)
    set_hidden(hidden_row)
    var hidden_wrap = new_node(Role.GenericContainer)
    set_hidden(hidden_wrap)
    var hw_kids: List[NodeId] = [NodeId(62)]
    set_children(hidden_wrap, hw_kids)
    var hidden_child = bounded(Role.Paragraph, 80.0, 100.0)
    var wrap_vis = new_node(Role.GenericContainer)
    var wv_kids: List[NodeId] = [NodeId(63)]
    set_children(wrap_vis, wv_kids)
    var wrapped_offscreen = bounded(Role.Paragraph, 120.0, 140.0)
    var doc_hidden = bounded(Role.Document, 0.0, 20.0)
    set_clips_children(doc_hidden)
    var dh_kids: List[NodeId] = [NodeId(60), NodeId(61), NodeId(64)]
    set_children(doc_hidden, dh_kids)
    nodes.append((NodeId(9), doc_hidden^))
    nodes.append((NodeId(60), hidden_row^))
    nodes.append((NodeId(61), hidden_wrap^))
    nodes.append((NodeId(62), hidden_child^))
    nodes.append((NodeId(63), wrapped_offscreen^))
    nodes.append((NodeId(64), wrap_vis^))

    var root = new_node(Role.Window)
    var root_kids: List[NodeId] = [
        NodeId(1), NodeId(2), NodeId(4), NodeId(5), NodeId(8), NodeId(9)
    ]
    set_children(root, root_kids)
    nodes.append((NodeId(0), root^))

    var tree = make_tree(NodeId(0), nodes^)
    for i in range(len(doc_ids)):
        assert_true(filt(tree, doc_ids[i].value) == FilterResult.Include, "doc row")
    for i in range(len(nested_ids)):
        assert_true(filt(tree, nested_ids[i].value) == FilterResult.Include, "nested row")
    for i in range(len(web_ids)):
        assert_true(filt(tree, web_ids[i].value) == FilterResult.Include, "web row")

    # is_clipped_by_scroll_parent itself is unchanged (used directly by Android).
    assert_true(
        is_clipped_by_scroll_parent(node_by_id(tree, NodeId(10)).value(), _always_include),
        "row 10 clipped",
    )
    assert_true(
        is_clipped_by_scroll_parent(node_by_id(tree, NodeId(14)).value(), _always_include),
        "row 14 clipped",
    )

    check_buf(tree, term_ids, "term")
    check_buf(tree, card_ids, "card")
    assert_true(filt(tree, 60) == FilterResult.ExcludeSubtree, "hidden row 60")
    assert_true(filt(tree, 62) == FilterResult.ExcludeSubtree, "hidden child 62")
    assert_true(filt(tree, 63) == FilterResult.Include, "wrapped offscreen 63")
    _ = tree.node_count()


def test_common_filter_excludes_distant_terminal_directly_inside_document() raises:
    var nodes = List[Tuple[NodeId, Node]]()
    var root = new_node(Role.Window)
    var root_kids: List[NodeId] = [NodeId(100), NodeId(200)]
    set_children(root, root_kids)
    nodes.append((NodeId(0), root^))

    for pass_no in range(2):
        var base: UInt64 = 100 if pass_no == 0 else 200
        var role = Role.Document if pass_no == 0 else Role.RootWebArea
        var t_top = bounded(Role.Terminal, -40.0, -20.0)
        var t_top_kids: List[NodeId] = [NodeId(base + 10)]
        set_children(t_top, t_top_kids)
        var t_top_child = bounded(Role.Label, -40.0, -20.0)
        var t_prev = bounded(Role.Terminal, -20.0, 0.0)
        var visible = bounded(Role.Paragraph, 0.0, 20.0)
        var t_next = bounded(Role.Terminal, 20.0, 40.0)
        var t_bot = bounded(Role.Terminal, 40.0, 60.0)
        var t_bot_kids: List[NodeId] = [NodeId(base + 11)]
        set_children(t_bot, t_bot_kids)
        var t_bot_child = bounded(Role.Label, 40.0, 60.0)
        var wrap = new_node(Role.GenericContainer)
        var wrap_kids: List[NodeId] = [NodeId(base + 12)]
        set_children(wrap, wrap_kids)
        var t_wrapped = bounded(Role.Terminal, 80.0, 100.0)

        var doc = bounded(role, 0.0, 20.0)
        set_clips_children(doc)
        var doc_kids: List[NodeId] = [
            NodeId(base + 1),
            NodeId(base + 2),
            NodeId(base + 3),
            NodeId(base + 4),
            NodeId(base + 5),
            NodeId(base + 6),
        ]
        set_children(doc, doc_kids)
        nodes.append((NodeId(base), doc^))
        nodes.append((NodeId(base + 1), t_top^))
        nodes.append((NodeId(base + 2), t_prev^))
        nodes.append((NodeId(base + 3), visible^))
        nodes.append((NodeId(base + 4), t_next^))
        nodes.append((NodeId(base + 5), t_bot^))
        nodes.append((NodeId(base + 6), wrap^))
        nodes.append((NodeId(base + 10), t_top_child^))
        nodes.append((NodeId(base + 11), t_bot_child^))
        nodes.append((NodeId(base + 12), t_wrapped^))

    var tree = make_tree(NodeId(0), nodes^)
    for pass_no in range(2):
        var base: UInt64 = 100 if pass_no == 0 else 200
        for off in [1, 5, 10, 11, 12]:
            assert_true(
                filt(tree, base + UInt64(off)) == FilterResult.ExcludeSubtree,
                "node must be culled",
            )
        for off in [2, 3, 4]:
            assert_true(
                filt(tree, base + UInt64(off)) == FilterResult.Include,
                "node must stay included",
            )
    _ = tree.node_count()


def test_common_filter_clips_inner_scroll_views_inside_root_web_area_unless_in_document_or_feed() raises:
    var nodes = List[Tuple[NodeId, Node]]()

    # Inner clipping ScrollView directly inside RootWebArea keeps the 1-item buffer.
    var sv_ids = add_five_rows(nodes, 10, Role.Paragraph)
    var sv = bounded(Role.ScrollView, 0.0, 20.0)
    set_clips_children(sv)
    set_children(sv, kids(sv_ids))
    nodes.append((NodeId(2), sv^))

    # Document -> clipping ScrollView inside RootWebArea keeps all five rows.
    var doc_ids = add_five_rows(nodes, 20, Role.Paragraph)
    var doc_sv = bounded(Role.ScrollView, 0.0, 20.0)
    set_clips_children(doc_sv)
    set_children(doc_sv, kids(doc_ids))
    var doc = bounded(Role.Document, 0.0, 20.0)
    var doc_kids: List[NodeId] = [NodeId(4)]
    set_children(doc, doc_kids)
    nodes.append((NodeId(3), doc^))
    nodes.append((NodeId(4), doc_sv^))

    # Feed -> clipping ScrollView inside RootWebArea keeps all five rows.
    var feed_sv_ids = add_five_rows(nodes, 30, Role.Article)
    var feed_sv = bounded(Role.ScrollView, 0.0, 20.0)
    set_clips_children(feed_sv)
    set_children(feed_sv, kids(feed_sv_ids))
    var feed = bounded(Role.Feed, 0.0, 20.0)
    var feed_kids: List[NodeId] = [NodeId(6)]
    set_children(feed, feed_kids)
    nodes.append((NodeId(5), feed^))
    nodes.append((NodeId(6), feed_sv^))

    # Direct clipping Feed inside RootWebArea keeps all five rows.
    var feed_ids = add_five_rows(nodes, 40, Role.Article)
    var direct_feed = bounded(Role.Feed, 0.0, 20.0)
    set_clips_children(direct_feed)
    set_children(direct_feed, kids(feed_ids))
    nodes.append((NodeId(7), direct_feed^))

    # Feed -> Terminal -> clipping ScrollView still keeps the 1-item buffer.
    var term_ids = add_five_rows(nodes, 50, Role.Paragraph)
    var term_sv = bounded(Role.ScrollView, 0.0, 20.0)
    set_clips_children(term_sv)
    set_children(term_sv, kids(term_ids))
    var term = bounded(Role.Terminal, 0.0, 20.0)
    var term_kids: List[NodeId] = [NodeId(100)]
    set_children(term, term_kids)
    var term_feed = bounded(Role.Feed, 0.0, 20.0)
    var term_feed_kids: List[NodeId] = [NodeId(9)]
    set_children(term_feed, term_feed_kids)
    nodes.append((NodeId(8), term_feed^))
    nodes.append((NodeId(9), term^))
    nodes.append((NodeId(100), term_sv^))

    var web = bounded(Role.RootWebArea, 0.0, 200.0)
    var web_kids: List[NodeId] = [NodeId(2), NodeId(3), NodeId(5), NodeId(7), NodeId(8)]
    set_children(web, web_kids)
    nodes.append((NodeId(1), web^))

    # Direct clipping RootWebArea through GenericContainer keeps off-screen row included.
    var wrap = new_node(Role.GenericContainer)
    var wrap_kids: List[NodeId] = [NodeId(202)]
    set_children(wrap, wrap_kids)
    var clip_web = bounded(Role.RootWebArea, 0.0, 20.0)
    set_clips_children(clip_web)
    var clip_web_kids: List[NodeId] = [NodeId(201)]
    set_children(clip_web, clip_web_kids)
    nodes.append((NodeId(200), clip_web^))
    nodes.append((NodeId(201), wrap^))
    nodes.append((NodeId(202), bounded(Role.Paragraph, 120.0, 140.0)))

    var root = new_node(Role.Window)
    var root_kids: List[NodeId] = [NodeId(1), NodeId(200)]
    set_children(root, root_kids)
    nodes.append((NodeId(0), root^))

    var tree = make_tree(NodeId(0), nodes^)
    check_buf(tree, sv_ids, "sv")
    check_buf(tree, term_ids, "term")
    check_all(tree, doc_ids, FilterResult.Include, "doc")
    check_all(tree, feed_sv_ids, FilterResult.Include, "feed_sv")
    check_all(tree, feed_ids, FilterResult.Include, "feed")
    assert_true(filt(tree, 202) == FilterResult.Include, "off-screen 202")
    _ = tree.node_count()


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
