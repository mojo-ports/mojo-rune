# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-spell/src/linux.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Linux spell checker using installed system Hunspell dictionaries via `hunspell_lib`.

Dictionary discovery follows the Hunspell / freedesktop Linux lookup order (`DICPATH`,
`$XDG_DATA_HOME/hunspell` or `~/.local/share/hunspell`, `$XDG_DATA_DIRS/*/hunspell`,
`/usr/local/share/hunspell`, `/usr/share/hunspell`, `/usr/share/myspell/dicts`, `/usr/share/myspell`),
and preferred languages follow POSIX locale precedence (`LANGUAGE`, `LC_ALL`, `LC_MESSAGES`, `LANG`).

Single-threaded port: upstream's `Arc<RwLock<Dictionary>>` handles, state `Mutex` and the
`OFF_THREAD` worker are gone; dictionaries are owned by the backend. The `dirs`/`preferred`
closures become plain lists plus a `system` flag (read the process environment). `current_generation`
is passed by value instead of as a closure. `ensure_loaded` moves a still-wanted loaded dictionary
into the next set instead of cloning a handle.
"""

from std.os import getenv, listdir
from std.os.path import isfile, join
from std.pathlib import Path

from rune_hunspell.hunspell_lib import Dictionary
from rune_hunspell.hunspell_util import SV
from rune_spell.spell_hunspell import escape_dic_word, misspelled as hs_misspelled, parse, suggest as hs_suggest
from rune_spell.spell_sort import sorted_order
from rune_spell.spell_tags import tags_match
from rune_spell.spell_util import (
    ByteRange,
    contains_str,
    slice_str,
    str_eq_ignore_ascii_case,
    trim_str,
)

comptime UNLOADED = UInt64(0xFFFFFFFFFFFFFFFF)
"""The unloaded generation sentinel."""
comptime OFF_THREAD = False
"""Upstream is `true` (a worker thread); this port checks synchronously."""

comptime MAX_DISCOVERED_DICTS = 256
comptime MAX_DICT_FILE_BYTES = 32 * 1024 * 1024
comptime MAX_LOADED_DICTS = 8
comptime MAX_LOADED_BYTES = 64 * 1024 * 1024
comptime MAX_LEARNED_WORDS = 4096
comptime MAX_LEARNED_WORD_BYTES = 256


def system_dirs() -> List[String]:
    var d = List[String]()
    d.append("/usr/local/share/hunspell")
    d.append("/usr/share/hunspell")
    d.append("/usr/share/myspell/dicts")
    d.append("/usr/share/myspell")
    return d^


@fieldwise_init
struct DictEntry(Copyable, ImplicitlyCopyable):
    """A discovered Hunspell dictionary pair on disk (`tag` is a normalized BCP 47 tag)."""

    var tag: String
    var aff: String
    var dic: String


struct EnvVars(Movable):
    """Environment lookup: the process environment (`real`) or a fixed table (tests)."""

    var real: Bool
    var keys: List[String]
    var vals: List[String]

    def __init__(out self):
        self.real = False
        self.keys = List[String]()
        self.vals = List[String]()

    @staticmethod
    def process() -> EnvVars:
        var e = EnvVars()
        e.real = True
        return e^

    def set(mut self, key: String, val: String):
        self.keys.append(key)
        self.vals.append(val)

    def get(self, name: String) -> String:
        """The variable's value; an unset variable reads as empty (every caller treats the two alike)."""
        if self.real:
            return getenv(name, "")
        for i in range(len(self.keys)):
            if self.keys[i] == name:
                return self.vals[i]
        return String()


def normalize_tag(raw_in: String) -> Optional[String]:
    """Normalizes a Hunspell filename stem or POSIX locale tag into a canonical BCP 47 tag
    (`en_US` -> `en-US`, `zh_hans` -> `zh-Hans`, `de_at` -> `de-AT`). `None` for empty, non-ASCII, or
    malformed tags."""
    var raw = trim_str(raw_in)
    if raw.byte_length() == 0:
        return None
    var b = raw.as_bytes()
    var outb = List[UInt8](capacity=len(b))
    var idx = 0
    var part_start = 0
    var n = len(b)
    var i = 0
    while i <= n:
        if i == n or b[i] == 45 or b[i] == 95:
            var plen = i - part_start
            if plen == 0:
                return None
            var all_alnum = True
            var all_alpha = True
            for k in range(part_start, i):
                var c = b[k]
                var is_alpha = (c >= 65 and c <= 90) or (c >= 97 and c <= 122)
                var is_dig = c >= 48 and c <= 57
                if not (is_alpha or is_dig):
                    all_alnum = False
                if not is_alpha:
                    all_alpha = False
            if not all_alnum:
                return None
            if idx == 0:
                if plen < 2 or plen > 8 or not all_alpha:
                    return None
                for k in range(part_start, i):
                    var c = b[k]
                    if c >= 65 and c <= 90:
                        c += 32
                    outb.append(c)
            else:
                outb.append(45)
                if idx == 1 and plen == 4 and all_alpha:
                    for k in range(part_start, i):
                        var c = b[k]
                        if k == part_start:
                            if c >= 97 and c <= 122:
                                c -= 32
                        elif c >= 65 and c <= 90:
                            c += 32
                        outb.append(c)
                elif (idx == 1 or idx == 2) and plen == 2 and all_alpha:
                    for k in range(part_start, i):
                        var c = b[k]
                        if c >= 97 and c <= 122:
                            c -= 32
                        outb.append(c)
                else:
                    for k in range(part_start, i):
                        outb.append(b[k])
            idx += 1
            part_start = i + 1
        i += 1
    return String(unsafe_from_utf8=Span(outb))


def _split_paths(s: String) -> List[String]:
    """`std::env::split_paths` on Unix (`:`), empty segments kept."""
    var out_l = List[String]()
    var b = s.as_bytes()
    var start = 0
    for i in range(len(b) + 1):
        if i == len(b) or b[i] == 58:
            out_l.append(String(unsafe_from_utf8=b[start:i]))
            start = i + 1
    return out_l^


def _components(p: String) -> List[String]:
    var comps = List[String]()
    var b = p.as_bytes()
    var start = 0
    for i in range(len(b) + 1):
        if i == len(b) or b[i] == 47:
            if i > start:
                var seg = String(unsafe_from_utf8=b[start:i])
                if seg != "." or start == 0:
                    comps.append(seg)
            start = i + 1
    return comps^


def path_eq(a: String, b: String) -> Bool:
    """`Path` equality: same root-ness and components (repeated and trailing `/` and inner `.` ignored)."""
    var a_abs = a.byte_length() > 0 and a.as_bytes()[0] == 47
    var b_abs = b.byte_length() > 0 and b.as_bytes()[0] == 47
    if a_abs != b_abs:
        return False
    var ca = _components(a)
    var cb = _components(b)
    if len(ca) != len(cb):
        return False
    for i in range(len(ca)):
        if ca[i] != cb[i]:
            return False
    return True


def path_push(base: String, seg: String) -> String:
    """`PathBuf::push` of a relative segment."""
    if base.byte_length() == 0:
        return seg
    if base.as_bytes()[base.byte_length() - 1] == 47:
        return base + seg
    return base + "/" + seg


def _path_contains(list: List[String], p: String) -> Bool:
    for i in range(len(list)):
        if path_eq(list[i], p):
            return True
    return False


def _is_xdg_absolute(p: String) -> Bool:
    return p.byte_length() > 0 and p.as_bytes()[0] == 47


def search_dirs_from(env: EnvVars) -> List[String]:
    """Resolves the Linux Hunspell search directories in priority order from environment lookup."""
    var dirs = List[String]()

    var dicpath = env.get("DICPATH")
    if dicpath.byte_length() > 0:
        var parts = _split_paths(dicpath)
        for i in range(len(parts)):
            if parts[i].byte_length() > 0 and not _path_contains(dirs, parts[i]):
                dirs.append(parts[i])

    var xdg_home = env.get("XDG_DATA_HOME")
    var home = env.get("HOME")
    if xdg_home.byte_length() > 0 and _is_xdg_absolute(xdg_home):
        var p = path_push(xdg_home, "hunspell")
        if not _path_contains(dirs, p):
            dirs.append(p)
    elif home.byte_length() > 0:
        var p = path_push(path_push(path_push(home, ".local"), "share"), "hunspell")
        if not _path_contains(dirs, p):
            dirs.append(p)

    var data_dirs = env.get("XDG_DATA_DIRS")
    if data_dirs.byte_length() > 0:
        var parts = _split_paths(data_dirs)
        for i in range(len(parts)):
            if _is_xdg_absolute(parts[i]):
                var p = path_push(parts[i], "hunspell")
                if not _path_contains(dirs, p):
                    dirs.append(p)

    var sys = system_dirs()
    for i in range(len(sys)):
        if not _path_contains(dirs, sys[i]):
            dirs.append(sys[i])
    return dirs^


def preferred_from(env: EnvVars) -> List[String]:
    """Parses POSIX preferred languages from `LANGUAGE`, `LC_ALL`, `LC_MESSAGES`, and `LANG`. Strips
    `.codeset` and `@modifier`, skips `C` and `POSIX`, normalizes tags, and deduplicates."""
    var outs = List[String]()
    var raws = _split_colon(env.get("LANGUAGE"))
    raws.append(env.get("LC_ALL"))
    raws.append(env.get("LC_MESSAGES"))
    raws.append(env.get("LANG"))
    for i in range(len(raws)):
        var raw = raws[i]
        var rb = raw.as_bytes()
        var cut = len(rb)
        for k in range(len(rb)):
            if rb[k] == 46 or rb[k] == 64:
                cut = k
                break
        var base = trim_str(String(unsafe_from_utf8=rb[:cut]))
        if base.byte_length() == 0 or str_eq_ignore_ascii_case(base, "C") or str_eq_ignore_ascii_case(base, "POSIX"):
            continue
        var tag = normalize_tag(base)
        if not tag:
            continue
        var t = tag.value()
        var dup = False
        for k in range(len(outs)):
            if tags_match(outs[k], t):
                dup = True
                break
        if not dup:
            outs.append(t)
    return outs^


def _split_colon(s: String) -> List[String]:
    var out_l = List[String]()
    var b = s.as_bytes()
    var start = 0
    for i in range(len(b) + 1):
        if i == len(b) or b[i] == 58:
            out_l.append(String(unsafe_from_utf8=b[start:i]))
            start = i + 1
    return out_l^


def discover_in(dirs: List[String]) -> List[DictEntry]:
    """Scans `dirs` in priority order for `<stem>.aff` + `<stem>.dic` pairs. Earlier directories win on
    duplicate language tags. Follows symlinks (`isfile` does)."""
    var found = List[DictEntry]()
    for di in range(len(dirs)):
        if len(found) >= MAX_DISCOVERED_DICTS:
            break
        var names: List[String]
        try:
            names = listdir(dirs[di])
        except:
            continue
        var stems = List[String]()
        var affs = List[String]()
        var dics = List[String]()
        for ni in range(len(names)):
            var name = names[ni]
            var nb = name.as_bytes()
            var dot = -1
            for k in range(len(nb) - 1, 0, -1):
                if nb[k] == 46:
                    dot = k
                    break
            if dot <= 0:
                continue
            var ext = String(unsafe_from_utf8=nb[dot + 1 :])
            var is_aff = str_eq_ignore_ascii_case(ext, "aff")
            var is_dic = str_eq_ignore_ascii_case(ext, "dic")
            if not is_aff and not is_dic:
                continue
            var stem = String(unsafe_from_utf8=nb[:dot])
            var path = join(dirs[di], name)
            if not isfile(path):
                continue
            var slot = -1
            for k in range(len(stems)):
                if stems[k] == stem:
                    slot = k
                    break
            if slot < 0:
                slot = len(stems)
                stems.append(stem)
                affs.append(String())
                dics.append(String())
            if is_aff:
                affs[slot] = path
            else:
                dics[slot] = path
        var order = sorted_order(stems)
        for oi in range(len(order)):
            var k = order[oi]
            if len(found) >= MAX_DISCOVERED_DICTS:
                break
            if affs[k].byte_length() == 0 or dics[k].byte_length() == 0:
                continue
            var tag = normalize_tag(stems[k])
            if not tag:
                continue
            var t = tag.value()
            var dup = False
            for f in range(len(found)):
                if tags_match(found[f].tag, t):
                    dup = True
                    break
            if dup:
                continue
            found.append(DictEntry(t, affs[k], dics[k]))
    return found^


def read_bounded(path: String) -> Optional[List[UInt8]]:
    try:
        if not isfile(path):
            return None
        var size = Path(path).stat().st_size
        if size > MAX_DICT_FILE_BYTES:
            return None
        return Path(path).read_bytes()
    except:
        return None


def _take_dicts(mut src: List[Dictionary]) -> List[Dictionary]:
    var t = List[Dictionary]()
    swap(t, src)
    return t^


struct LinuxBackend(Movable):
    """Process-shared Linux Hunspell backend state (a struct so tests can use synthetic directories)."""

    var system_env: Bool
    var dirs: List[String]
    var preferred_tags: List[String]
    var catalog_ready: Bool
    var catalog_entries: List[DictEntry]
    # LoadedState
    var generation: UInt64
    var rest_epoch: UInt64
    var dicts: List[Dictionary]
    var tags: List[String]
    var bytes: List[Int]
    var learned: List[String]
    # dictionaries of a load whose generation moved on meanwhile (used once, not kept)
    var transient: List[Dictionary]

    def __init__(out self):
        self.system_env = False
        self.dirs = List[String]()
        self.preferred_tags = List[String]()
        self.catalog_ready = False
        self.catalog_entries = List[DictEntry]()
        self.generation = UNLOADED
        self.rest_epoch = 0
        self.dicts = List[Dictionary]()
        self.tags = List[String]()
        self.bytes = List[Int]()
        self.learned = List[String]()
        self.transient = List[Dictionary]()

    @staticmethod
    def system() -> LinuxBackend:
        var b = LinuxBackend()
        b.system_env = True
        return b^

    @staticmethod
    def with_dirs(var dirs: List[String], var preferred: List[String]) -> LinuxBackend:
        var b = LinuxBackend()
        b.dirs = dirs^
        b.preferred_tags = preferred^
        return b^

    def _ensure_catalog(mut self):
        if not self.catalog_ready:
            var d: List[String]
            if self.system_env:
                d = search_dirs_from(EnvVars.process())
            else:
                d = self.dirs.copy()
            self.catalog_entries = discover_in(d)
            self.catalog_ready = True

    def catalog(mut self) -> List[DictEntry]:
        self._ensure_catalog()
        return self.catalog_entries.copy()

    def available(mut self) -> List[String]:
        self._ensure_catalog()
        var outs = List[String]()
        for i in range(len(self.catalog_entries)):
            outs.append(self.catalog_entries[i].tag)
        return outs^

    def preferred(self) -> List[String]:
        if self.system_env:
            return preferred_from(EnvVars.process())
        return self.preferred_tags.copy()

    def loaded_tags(self) -> List[String]:
        return self.tags.copy()

    def rest_clear(mut self):
        """Drops cached Hunspell dictionaries while preserving `learned` words, resetting `generation`
        to the unloaded `UNLOADED` sentinel and bumping `rest_epoch`."""
        self.generation = UNLOADED
        self.rest_epoch += 1
        self.dicts = List[Dictionary]()
        self.tags = List[String]()
        self.bytes = List[Int]()

    def ensure_loaded(mut self, generation: UInt64, active: List[String], current_generation: UInt64) -> Bool:
        """Loads the dictionaries for `generation` and `active` (reading and parsing newly active
        `.aff`/`.dic` pairs and dropping deselected ones). Returns true when they are in `transient`
        (the generation moved on while loading) rather than kept in `dicts`."""
        if self.generation == generation:
            return False
        var catalog = self.catalog()  # one copy per (re)load, not per query
        var ex_dicts = _take_dicts(self.dicts)
        var ex_tags = self.tags.copy()
        var ex_bytes = self.bytes.copy()
        self.tags = List[String]()
        self.bytes = List[Int]()
        var learned = self.learned.copy()

        var next_dicts = List[Dictionary]()
        var next_tags = List[String]()
        var next_bytes = List[Int]()
        var total_bytes = 0
        var limit = min(len(active), MAX_LOADED_DICTS)
        for ai in range(limit):
            var wanted = active[ai]
            var have = False
            for k in range(len(next_tags)):
                if tags_match(next_tags[k], wanted):
                    have = True
                    break
            if have:
                continue
            var ex_idx = -1
            for k in range(len(ex_tags)):
                if tags_match(ex_tags[k], wanted):
                    ex_idx = k
                    break
            if ex_idx >= 0:
                var b = ex_bytes[ex_idx]
                if len(next_tags) > 0 and total_bytes + b > MAX_LOADED_BYTES:
                    continue
                total_bytes += b
                next_dicts.append(ex_dicts.pop(ex_idx))
                next_tags.append(ex_tags.pop(ex_idx))
                next_bytes.append(ex_bytes.pop(ex_idx))
                continue
            var entry_idx = -1
            for k in range(len(catalog)):
                if tags_match(catalog[k].tag, wanted):
                    entry_idx = k
                    break
            if entry_idx < 0:
                continue
            var aff = read_bounded(catalog[entry_idx].aff)
            if not aff:
                continue
            var dic = read_bounded(catalog[entry_idx].dic)
            if not dic:
                continue
            var aff_b = aff.take()
            var dic_b = dic.take()
            var file_bytes = len(aff_b) + len(dic_b)
            if len(next_tags) > 0 and total_bytes + file_bytes > MAX_LOADED_BYTES:
                continue
            var parsed = parse(aff_b, dic_b)
            if not parsed:
                continue
            var d = parsed.take()
            for li in range(len(learned)):
                var escaped = escape_dic_word(learned[li])
                try:
                    d.add(SV.of(escaped))
                except:
                    pass
                _ = escaped.byte_length()
            total_bytes += file_bytes
            next_dicts.append(d^)
            next_tags.append(catalog[entry_idx].tag)
            next_bytes.append(file_bytes)

        # Keep what was not reused (a dictionary still loaded but not wanted is dropped, as upstream).
        self.dicts = ex_dicts^
        self.tags = ex_tags^
        self.bytes = ex_bytes^
        if current_generation == generation:
            self.generation = generation
            self.dicts = next_dicts^
            self.tags = next_tags^
            self.bytes = next_bytes^
            return False
        self.transient = next_dicts^
        return True

    def misspelled(
        mut self, generation: UInt64, active: List[String], text: String, current_generation: UInt64
    ) -> List[ByteRange]:
        var use_transient = self.ensure_loaded(generation, active, current_generation)
        var dicts: List[Dictionary]
        if use_transient:
            dicts = _take_dicts(self.transient)
        else:
            dicts = _take_dicts(self.dicts)
        if len(dicts) == 0:
            self._put_back(dicts^, use_transient)
            return List[ByteRange]()
        var r = hs_misspelled(dicts^, text)
        var back = List[Dictionary]()
        swap(back, r.dicts)
        self._put_back(back^, use_transient)
        return r.found.copy()

    def _put_back(mut self, var dicts: List[Dictionary], use_transient: Bool):
        if use_transient:
            self.transient = dicts^
        else:
            self.dicts = dicts^

    def suggest(
        mut self, generation: UInt64, active: List[String], word: String, current_generation: UInt64
    ) -> List[String]:
        var use_transient = self.ensure_loaded(generation, active, current_generation)
        var dicts: List[Dictionary]
        if use_transient:
            dicts = _take_dicts(self.transient)
        else:
            dicts = _take_dicts(self.dicts)
        if len(dicts) == 0:
            self._put_back(dicts^, use_transient)
            return List[String]()
        var outs = hs_suggest(dicts, word)
        self._put_back(dicts^, use_transient)
        return outs^

    def learn(mut self, word_in: String):
        var word = trim_str(word_in)
        if word.byte_length() == 0 or word.byte_length() > MAX_LEARNED_WORD_BYTES:
            return
        if len(self.learned) < MAX_LEARNED_WORDS and not contains_str(self.learned, word):
            self.learned.append(word)
        var escaped = escape_dic_word(word)
        for i in range(len(self.dicts)):
            try:
                self.dicts[i].add(SV.of(escaped))
            except:
                pass
        _ = escaped.byte_length()


def english_name(tag: String) -> String:
    return tag
