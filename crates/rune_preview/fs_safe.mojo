# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-preview/src/fs_safe.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Symlink-rejecting filesystem helpers with a running bundle byte budget.

Uses lstat (never follows links) for checks. Reads are size-capped after a stat; Mojo 1.3
has no O_NOFOLLOW open, so the TOCTOU window of the upstream open path is not closed here.
Errors are raised as Error(message) instead of Result<_, String>."""

from std.os import lstat, mkdir

comptime S_IFMT = 0o170000
comptime S_IFREG = 0o100000
comptime S_IFDIR = 0o040000
comptime S_IFLNK = 0o120000


struct ByteBudget(Copyable, Movable):
    var limit: UInt64
    var remaining: UInt64

    def __init__(out self, limit: UInt64):
        self.limit = limit
        self.remaining = limit

    def consume(mut self, bytes: UInt64) raises:
        if bytes > self.remaining:
            raise Error(
                "total bundle read exceeded byte budget of " + String(self.limit) + " bytes")
        self.remaining -= bytes


def mode_of(path: String) raises -> Int:
    """lstat mode bits; raises if the path cannot be stat'ed."""
    return Int(lstat(path).st_mode)


def exists(path: String) -> Bool:
    try:
        _ = lstat(path)
        return True
    except:
        return False


def is_symlink(mode: Int) -> Bool:
    return (mode & S_IFMT) == S_IFLNK


def is_dir_mode(mode: Int) -> Bool:
    return (mode & S_IFMT) == S_IFDIR


def is_regular_mode(mode: Int) -> Bool:
    return (mode & S_IFMT) == S_IFREG


def check_no_symlink_dir(path: String) raises:
    """Verifies `path` is a real non-symlink directory."""
    var mode = mode_of(path)
    if is_symlink(mode) or not is_dir_mode(mode):
        raise Error(path + " must be a real directory (symlinks are rejected)")


def check_no_symlink_within(root: String, rel_posix: String) raises -> String:
    """Checks every segment of root/rel is a real directory (leaf: regular file, no symlinks)."""
    check_no_symlink_dir(root)
    var segments = List[String]()
    for seg in rel_posix.split("/"):
        if seg.byte_length() > 0:
            segments.append(String(seg))
    if len(segments) == 0:
        raise Error("relative path must not be empty")
    var cur = root
    for i in range(len(segments)):
        cur = cur + "/" + segments[i]
        var mode = mode_of(cur)
        if is_symlink(mode):
            raise Error(cur + " must not be a symlink")
        if i == len(segments) - 1:
            if not is_regular_mode(mode):
                raise Error(cur + " must be a regular file")
        elif not is_dir_mode(mode):
            raise Error(cur + " must be a directory")
    return cur


def read_file_bounded(path: String, limit: UInt64) raises -> List[UInt8]:
    """Reads a regular non-symlink file of at most `limit` bytes."""
    var mode = mode_of(path)
    if is_symlink(mode) or not is_regular_mode(mode):
        raise Error(path + " must be a regular file (symlinks are rejected)")
    var size = UInt64(lstat(path).st_size)
    if size > limit:
        raise Error(path + " size " + String(size) + " bytes exceeds limit " + String(limit))
    var data: List[UInt8]
    with open(path, "r") as f:
        data = f.read_bytes()
    if UInt64(len(data)) > limit:
        raise Error(path + " exceeded read limit of " + String(limit) + " bytes")
    return data^


def read_file_with_budget(path: String, single_limit: UInt64, mut budget: ByteBudget) raises -> List[UInt8]:
    """Reads a regular non-symlink file capped by both `single_limit` and the remaining budget."""
    var cap = min(single_limit, budget.remaining)
    var data = read_file_bounded(path, cap)
    budget.consume(UInt64(len(data)))
    return data^


def write_file_no_symlink(path: String, bytes: List[UInt8]) raises:
    """Writes `bytes`, refusing to overwrite an existing symlink or non-regular file."""
    if exists(path):
        var mode = mode_of(path)
        if is_symlink(mode) or not is_regular_mode(mode):
            raise Error("refusing to overwrite symlink or non-file " + path)
    with open(path, "w") as f:
        f.write_bytes(Span(bytes))


def ensure_dir_no_symlink(root: String, rel_dir_posix: String) raises -> String:
    """Creates missing subdirectories under `root`, rejecting symlinks and non-directories."""
    if not exists(root):
        mkdir(root)
    check_no_symlink_dir(root)
    var cur = root
    for seg in rel_dir_posix.split("/"):
        if seg.byte_length() == 0:
            continue
        cur = cur + "/" + String(seg)
        if not exists(cur):
            mkdir(cur)
        var mode = mode_of(cur)
        if is_symlink(mode) or not is_dir_mode(mode):
            raise Error("refusing to traverse non-directory or symlink " + cur)
    return cur
