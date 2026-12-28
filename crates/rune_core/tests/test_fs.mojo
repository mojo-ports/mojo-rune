# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/fs_tests.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
# Ports the three tests of fs_tests.rs. The upstream writer-callback test uses `fail_writer`.
# Uses libc directly, not std.pathlib: pathlib declares `open` with another signature, and Mojo
# rejects two signatures for one C symbol in the same compile unit. Paths go through `_cstr`.
from std.ffi import external_call
from std.memory import Pointer
from std.sys import CompilationTarget
from std.testing import assert_true, assert_equal, assert_false, TestSuite
from rune_core.fs import write_atomic, write_atomic_nosync, write_atomic_with

comptime _O_RDONLY: Int32 = 0
comptime _O_WRONLY: Int32 = 1
comptime _O_CREAT: Int32 = 0x200 if CompilationTarget.is_macos() else 0x40
comptime _O_TRUNC: Int32 = 0x400 if CompilationTarget.is_macos() else 0x200
comptime _NAME_OFF = 21 if CompilationTarget.is_macos() else 19
comptime _BASE = "/tmp"


def _cstr(s: String) -> List[UInt8]:
    var b = List[UInt8]()
    for c in s.as_bytes():
        b.append(c)
    b.append(0)
    return b^


def _bytes(s: String) -> List[UInt8]:
    var out = List[UInt8]()
    for b in s.as_bytes():
        out.append(b)
    return out^


def _pid() -> String:
    return String(Int(external_call["getpid", Int32]()))


def _write_file(path: String, data: List[UInt8]) raises:
    var cp = _cstr(path)
    var fd = external_call["open", Int32, Int, Int32, Int32, num_fixed_args=2](
        Int(cp.unsafe_ptr()), _O_WRONLY | _O_CREAT | _O_TRUNC, 0o666
    )
    _ = cp^
    if fd < 0:
        raise Error("open for write failed: " + path)
    _ = external_call["pwrite", Int, Int32, Int, Int, Int](fd, Int(data.unsafe_ptr()), len(data), 0)
    _ = external_call["close", Int32, Int32](fd)


def _read_file(path: String) raises -> String:
    var cp = _cstr(path)
    var fd = external_call["open", Int32, Int, Int32, Int32, num_fixed_args=2](
        Int(cp.unsafe_ptr()), _O_RDONLY, 0
    )
    _ = cp^
    if fd < 0:
        raise Error("open for read failed: " + path)
    var out = String()
    var buf = List[UInt8]()
    for _ in range(4096):
        buf.append(0)
    var off = 0
    while True:
        var n = external_call["pread", Int, Int32, Int, Int, Int](fd, Int(buf.unsafe_ptr()), 4096, off)
        if n <= 0:
            break
        off += n
        for i in range(n):
            out += chr(Int(buf[i]))
    _ = external_call["close", Int32, Int32](fd)
    return out


def _exists(path: String) -> Bool:
    var cp = _cstr(path)
    var fd = external_call["open", Int32, Int, Int32, Int32, num_fixed_args=2](
        Int(cp.unsafe_ptr()), _O_RDONLY, 0
    )
    _ = cp^
    if fd < 0:
        return False
    _ = external_call["close", Int32, Int32](fd)
    return True


def _is_dir(path: String) -> Bool:
    var cp = _cstr(path)
    var dirp = external_call["opendir", Int, Int](Int(cp.unsafe_ptr()))
    _ = cp^
    if dirp == 0:
        return False
    _ = external_call["closedir", Int32, Int](dirp)
    return True


def _names(dir: String) -> List[String]:
    """Entry names in `dir`, without . and .."""
    var out = List[String]()
    var cp = _cstr(dir)
    var dirp = external_call["opendir", Int, Int](Int(cp.unsafe_ptr()))
    _ = cp^
    if dirp == 0:
        return out^
    while True:
        var ent = external_call["readdir", Int, Int](dirp)
        if ent == 0:
            break
        var name = String()
        var p = ent + _NAME_OFF
        var k = 0
        while True:
            var c = Pointer[UInt8, MutUntrackedOrigin](unsafe_from_address=p + k)[]
            if c == 0:
                break
            name += chr(Int(c))
            k += 1
        if name != "." and name != "..":
            out.append(name^)
    _ = external_call["closedir", Int32, Int](dirp)
    return out^


def _entries(dir: String) -> Int:
    return len(_names(dir))


def _mkdir(dir: String):
    var cp = _cstr(dir)
    _ = external_call["mkdir", Int32, Int, Int32](Int(cp.unsafe_ptr()), 0o755)
    _ = cp^


def _rm_tree(dir: String):
    """Removes the files and directories these tests create."""
    for name in _names(dir):
        var p = dir + "/" + name
        if _is_dir(p):
            _rm_tree(p)
        else:
            var cp = _cstr(p)
            _ = external_call["unlink", Int32, Int](Int(cp.unsafe_ptr()))
            _ = cp^
    var cd = _cstr(dir)
    _ = external_call["rmdir", Int32, Int](Int(cd.unsafe_ptr()))
    _ = cd^


def test_write_atomic_creates_parents_replaces_and_leaves_no_tmp() raises:
    var dir = _BASE + "/rune-core-fs-test-" + _pid()
    _rm_tree(dir)
    var path = dir + "/nested/state.bin"
    write_atomic(path, _bytes("first"))
    assert_equal(_read_file(path), "first")

    write_atomic_nosync(path, _bytes("second-payload"))
    assert_equal(_read_file(path), "second-payload")

    assert_equal(_entries(dir + "/nested"), 1)
    _rm_tree(dir)


def test_write_atomic_with_cleans_up_temp_file_on_writer_error() raises:
    var dir = _BASE + "/rune-core-fs-err-test-" + _pid()
    _rm_tree(dir)
    _mkdir(dir)
    var path = dir + "/fail.bin"
    var failed = False
    try:
        write_atomic_with(path, False, _bytes("x"), True)
    except:
        failed = True
    assert_true(failed)
    assert_false(_exists(path))
    assert_equal(_entries(dir), 0)
    _rm_tree(dir)


def test_write_atomic_skips_preexisting_sibling_temp_files_without_clobbering_them() raises:
    var dir = _BASE + "/rune-core-fs-excl-test-" + _pid()
    _rm_tree(dir)
    _mkdir(dir)
    var path = dir + "/target.bin"
    var pid = _pid()

    # Pre-populate sibling temp names so the writer must skip them via O_EXCL.
    var preseeded = List[String]()
    for seq in range(16):
        var p = path + "." + pid + "." + String(seq) + ".tmp"
        _write_file(p, _bytes("do-not-touch"))
        preseeded.append(p)

    write_atomic_nosync(path, _bytes("fresh-data"))
    assert_equal(_read_file(path), "fresh-data")
    for existing in preseeded:
        assert_equal(_read_file(existing), "do-not-touch")

    # Symlinks at colliding temp slots are never followed or removed.
    var victim = dir + "/victim.txt"
    _write_file(victim, _bytes("untouched"))
    var links = List[String]()
    for seq in range(16, 32):
        var link = path + "." + pid + "." + String(seq) + ".tmp"
        var cv = _cstr(victim)
        var cl = _cstr(link)
        _ = external_call["symlink", Int32, Int, Int](Int(cv.unsafe_ptr()), Int(cl.unsafe_ptr()))
        _ = cv^
        _ = cl^
        links.append(link)

    write_atomic_nosync(path, _bytes("after-symlink"))
    assert_equal(_read_file(path), "after-symlink")
    assert_equal(_read_file(victim), "untouched")
    var buf = List[UInt8]()
    for _ in range(4096):
        buf.append(0)
    for link in links:
        var cl = _cstr(link)
        var n = external_call["readlink", Int, Int, Int, Int](
            Int(cl.unsafe_ptr()), Int(buf.unsafe_ptr()), 4096
        )
        _ = cl^
        assert_true(n > 0)
    _rm_tree(dir)


def main() raises:
    TestSuite.discover_tests[__functions_in_module()]().run()
