# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-x11/src/tests.rs (live server part)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Live X11 round trips against a running X server (run in the Linux container with Xvfb).
Skips (passes with a message) when no server is reachable, so the macOS run stays green."""

from std.testing import TestSuite, assert_equal, assert_true

from rune_x11.conn import XcbConn
from rune_x11.props import intern_atoms
from rune_x11.xproto.graphics import get_input_focus
from rune_x11.xproto.mod import get_atom_name, intern_atom
from rune_x11.xproto.replies import parse_get_input_focus, parse_get_atom_name, parse_intern_atom
from rune_x11.extensions.randr import randr_query_version, parse_query_version


def _connect_or_none() -> Optional[XcbConn]:
    try:
        var conn, _ = XcbConn.connect(False, "")
        return Optional[XcbConn](conn^)
    except:
        return None


def test_connect_setup_and_round_trip() raises:
    var maybe = _connect_or_none()
    if not maybe:
        print("skip: no X server")
        return
    var conn = maybe.take()
    assert_true(len(conn.setup.roots) > 0)
    var id = conn.generate_id()
    assert_true(id != 0)
    var focus = get_input_focus(conn)
    _ = parse_get_input_focus(focus.reply(conn))
    conn.close()


def test_intern_atoms_pipelined() raises:
    var maybe = _connect_or_none()
    if not maybe:
        print("skip: no X server")
        return
    var conn = maybe.take()
    var names = List[String]()
    names.append("WM_NAME")
    names.append("WM_CLASS")
    var ids = intern_atoms(conn, names, False)
    assert_equal(ids[0], 39)
    assert_equal(ids[1], 67)
    var nm = get_atom_name(conn, ids[0])
    var r = parse_get_atom_name(nm.reply(conn))
    assert_equal(len(r.name), 7)
    conn.close()


def test_randr_query_version_if_present() raises:
    var maybe = _connect_or_none()
    if not maybe:
        print("skip: no X server")
        return
    var conn = maybe.take()
    var info = conn.extension_information("RANDR")
    if info:
        var cookie = randr_query_version(conn, 1, 5)
        var v = parse_query_version(cookie.reply(conn))
        assert_true(v.major_version >= 1)
    conn.close()


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
