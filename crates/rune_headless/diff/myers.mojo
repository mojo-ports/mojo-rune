# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-headless/src/diff/myers.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# Myers' O(ND) difference algorithm in linear space (divide and conquer on the middle snake),
# over any sequence of comparable items.

# Past this many edits in one subproblem the search stops and splits it where it got
# furthest: a file rewritten wholesale costs bounded time, and what it shows is no worse.
comptime MAX_D = 1024

# isize::MAX stand-in for the backward search's unreached diagonals.
comptime UNREACHED = 9223372036854775807


@fieldwise_init
struct EqualRun(Copyable, Movable):
    var old: Int
    var new: Int
    var len: Int


@fieldwise_init
struct DeleteRun(Copyable, Movable):
    var old: Int
    var len: Int


@fieldwise_init
struct InsertRun(Copyable, Movable):
    var new: Int
    var len: Int


# One run of an edit script, in order: Equal advances both sides, Delete the old side
# and Insert the new side.
union Op(Copyable, Movable):
    case Equal(EqualRun)
    case Delete(DeleteRun)
    case Insert(InsertRun)


# The furthest-reaching x per diagonal (x - y), forward and backward, indexed from -off.
@fieldwise_init
struct Vs(Movable):
    var f: List[Int]
    var b: List[Int]
    var off: Int

    def idx(self, k: Int) -> Int:
        return k + self.off


# A split point on an optimal path; found is False when the box has no such point.
@fieldwise_init
struct Snake(Copyable, Movable):
    var found: Bool
    var x: Int
    var y: Int


def clamp_int(x: Int, lo: Int, hi: Int) -> Int:
    if x < lo:
        return lo
    if x > hi:
        return hi
    return x


# A point is a valid split only if it is neither corner of the box.
def split_ok(x: Int, y: Int, xoff: Int, xlim: Int, yoff: Int, ylim: Int) -> Bool:
    var at_end = x == xlim and y == ylim
    var at_start = x == xoff and y == yoff
    return not at_end and not at_start


def prefix[T: Equatable & Copyable](
    a: List[T], a0: Int, a1: Int, b: List[T], b0: Int, b1: Int
) -> Int:
    var n = 0
    while a0 + n < a1 and b0 + n < b1 and a[a0 + n] == b[b0 + n]:
        n += 1
    return n


def suffix[T: Equatable & Copyable](
    a: List[T], a0: Int, a1: Int, b: List[T], b0: Int, b1: Int
) -> Int:
    var n = 0
    while a1 - 1 - n >= a0 and b1 - 1 - n >= b0 and a[a1 - 1 - n] == b[b1 - 1 - n]:
        n += 1
    return n


def middle_snake[T: Equatable & Copyable](
    a: List[T], ra0: Int, ra1: Int, b: List[T], rb0: Int, rb1: Int, mut v: Vs
) -> Snake:
    # Diagonals are x - y in absolute indices; each search widens by one diagonal a step until
    # it meets the box's edge, and a neighbour outside the band reads as never reached.
    var xoff = ra0
    var xlim = ra1
    var yoff = rb0
    var ylim = rb1
    var dmin = xoff - ylim
    var dmax = xlim - yoff
    var fmid = xoff - yoff
    var bmid = xlim - ylim
    var fmin = fmid
    var fmax = fmid
    var bmin = bmid
    var bmax = bmid
    var odd = ((fmid - bmid) & 1) != 0
    v.f[fmid + v.off] = xoff
    v.b[bmid + v.off] = xlim
    for _ in range(1, MAX_D + 1):
        if fmin > dmin:
            fmin -= 1
            v.f[v.idx(fmin - 1)] = -1
        else:
            fmin += 1
        if fmax < dmax:
            fmax += 1
            v.f[v.idx(fmax + 1)] = -1
        else:
            fmax -= 1
        var d = fmax
        while d >= fmin:
            var lo = v.f[v.idx(d - 1)]
            var hi = v.f[v.idx(d + 1)]
            var x = lo + 1 if lo >= hi else hi
            var y = x - d
            while x < xlim and y < ylim and a[x] == b[y]:
                x += 1
                y += 1
            var i = v.idx(d)
            v.f[i] = x
            if odd and bmin <= d and d <= bmax and v.b[i] <= x:
                var cx = clamp_int(x, xoff, xlim)
                var cy = clamp_int(y, yoff, ylim)
                var ok = split_ok(cx, cy, xoff, xlim, yoff, ylim)
                return Snake(ok, cx, cy)
            d -= 2
        if bmin > dmin:
            bmin -= 1
            v.b[v.idx(bmin - 1)] = UNREACHED
        else:
            bmin += 1
        if bmax < dmax:
            bmax += 1
            v.b[v.idx(bmax + 1)] = UNREACHED
        else:
            bmax -= 1
        d = bmax
        while d >= bmin:
            var lo = v.b[v.idx(d - 1)]
            var hi = v.b[v.idx(d + 1)]
            var x = lo if lo < hi else hi - 1
            var y = x - d
            while xoff < x and yoff < y and a[x - 1] == b[y - 1]:
                x -= 1
                y -= 1
            var i = v.idx(d)
            v.b[i] = x
            if not odd and fmin <= d and d <= fmax and x <= v.f[i]:
                var cx = clamp_int(x, xoff, xlim)
                var cy = clamp_int(y, yoff, ylim)
                var ok = split_ok(cx, cy, xoff, xlim, yoff, ylim)
                return Snake(ok, cx, cy)
            d -= 2
    # Too costly to finish: split where the forward search got furthest, as xdiff does, so a
    # long file with many scattered edits still diffs line by line in bounded time.
    # max_by_key keeps the last maximum, hence >= below.
    if fmin > fmax:
        return Snake(False, 0, 0)
    var found = False
    var best_x = 0
    var best_d = 0
    var best_key = 0
    var d = fmin
    while d <= fmax:
        var x = v.f[v.idx(d)]
        var key = 2 * x - d
        if not found or key >= best_key:
            found = True
            best_x = x
            best_d = d
            best_key = key
        d += 2
    var cx = clamp_int(best_x, xoff, xlim)
    var cy = clamp_int(best_x - best_d, yoff, ylim)
    var ok = found and split_ok(cx, cy, xoff, xlim, yoff, ylim)
    return Snake(ok, cx, cy)


def conquer[T: Equatable & Copyable](
    a: List[T],
    ra0: Int,
    ra1: Int,
    b: List[T],
    rb0: Int,
    rb1: Int,
    mut v: Vs,
    mut ca: List[Bool],
    mut cb: List[Bool],
):
    var p = prefix(a, ra0, ra1, b, rb0, rb1)
    var s0 = ra0 + p
    var t0 = rb0 + p
    var q = suffix(a, s0, ra1, b, t0, rb1)
    var s1 = ra1 - q
    var t1 = rb1 - q
    if s0 >= s1:
        for j in range(t0, t1):
            cb[j] = True
    elif t0 >= t1:
        for i in range(s0, s1):
            ca[i] = True
    else:
        var sn = middle_snake(a, s0, s1, b, t0, t1, v)
        if sn.found:
            conquer(a, s0, sn.x, b, t0, sn.y, v, ca, cb)
            conquer(a, sn.x, s1, b, sn.y, t1, v, ca, cb)
        else:
            for i in range(s0, s1):
                ca[i] = True
            for j in range(t0, t1):
                cb[j] = True


# The runs of an edit script from each side's changed flags. Deletions come before the
# insertions they pair with.
def script(pre: Int, suf: Int, ca: List[Bool], cb: List[Bool]) -> List[Op]:
    var out = List[Op]()
    if pre > 0:
        out.append(Op.Equal(EqualRun(0, 0, pre)))
    var i = 0
    var j = 0
    while i < len(ca) or j < len(cb):
        var si = i
        var sj = j
        while i < len(ca) and j < len(cb) and not ca[i] and not cb[j]:
            i += 1
            j += 1
        if i > si:
            out.append(Op.Equal(EqualRun(pre + si, pre + sj, i - si)))
        var di = i
        while i < len(ca) and ca[i]:
            i += 1
        if i > di:
            out.append(Op.Delete(DeleteRun(pre + di, i - di)))
        var dj = j
        while j < len(cb) and cb[j]:
            j += 1
        if j > dj:
            out.append(Op.Insert(InsertRun(pre + dj, j - dj)))
        if i == si and j == sj:
            # Unchanged items left on one side only can't happen in a valid script; stop safely.
            break
    if suf > 0:
        out.append(Op.Equal(EqualRun(pre + len(ca), pre + len(cb), suf)))
    return out^


# The edit script turning a into b, with each run of equal items, deletions and
# insertions coalesced.
def diff[T: Equatable & Copyable & Deinitable](a: List[T], b: List[T]) -> List[Op]:
    var pre = prefix(a, 0, len(a), b, 0, len(b))
    var suf = suffix(a, pre, len(a), b, pre, len(b))
    var amid_n = len(a) - pre - suf
    var bmid_n = len(b) - pre - suf
    var out = List[Op]()
    if amid_n == 0 and bmid_n == 0:
        var n = pre + suf
        if n > 0:
            out.append(Op.Equal(EqualRun(0, 0, n)))
        return out^
    if amid_n == 0 or bmid_n == 0:
        if pre > 0:
            out.append(Op.Equal(EqualRun(0, 0, pre)))
        if amid_n == 0:
            out.append(Op.Insert(InsertRun(pre, bmid_n)))
        else:
            out.append(Op.Delete(DeleteRun(pre, amid_n)))
        if suf > 0:
            out.append(Op.Equal(EqualRun(len(a) - suf, len(b) - suf, suf)))
        return out^
    var a_mid = List[T]()
    for i in range(pre, pre + amid_n):
        a_mid.append(a[i].copy())
    var b_mid = List[T]()
    for j in range(pre, pre + bmid_n):
        b_mid.append(b[j].copy())
    var changed_a = List[Bool](length=amid_n, fill=False)
    var changed_b = List[Bool](length=bmid_n, fill=False)
    var size = amid_n + bmid_n + 3
    var v = Vs(List[Int](length=size, fill=0), List[Int](length=size, fill=0), bmid_n + 1)
    conquer(a_mid, 0, amid_n, b_mid, 0, bmid_n, v, changed_a, changed_b)
    var result = script(pre, suf, changed_a, changed_b)
    return result^
