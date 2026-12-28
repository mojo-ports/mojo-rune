# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shell/src/spotlight.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver for rune_shell spotlight: prints the same fixed cases and record format as
golden/spotlight/rust/main.rs (the Rust spotlight.rs, non-macOS branch). Diff the two outputs. Run it with pixi run mojo run --Werror --fp-mode contract=off -I crates.
"""
from rune_shell.spotlight.mod import (
    SpotlightItem,
    is_valid_png_header,
    is_valid_thumbnail_url,
    normalize_optional,
    normalize_text,
    replace_domain_validate,
    spotlight_available,
    spotlight_delete,
    spotlight_delete_all,
    spotlight_delete_domain,
    spotlight_index,
    system_time_to_unix_secs,
    validate_domain,
    validate_id,
)


def _nul_for(s: String) -> String:
    # '|' in the case table stands for a NUL byte.
    var out = String()
    for ch in s.codepoints():
        if ch == Codepoint("|"):
            out.append(Codepoint(unsafe_unchecked_codepoint=UInt32(0)))
        else:
            out.append(ch)
    return out


def _esc(s: String) -> String:
    var out = String()
    for ch in s.codepoints():
        if ch.to_u32() == 0:
            out += "\\0"
        else:
            out.append(ch)
    return out


def _opt(o: Optional[String]) -> String:
    if o:
        return _esc(o.value())
    return "<none>"


def _err_text(msg: String) -> String:
    if msg.startswith("Unsupported:"):
        return "Err(Unsupported)"
    if msg.startswith("Invalid: "):
        return "Err(Invalid:" + _esc(String(msg[byte=9:])) + ")"
    return "Err(?:" + _esc(msg) + ")"


def _strings() -> List[String]:
    return [
        "", " ", "  abc  ", "a|b", "|", " |a| ", "\tx\n", "doc:42", "é unicode", " a b ", "|  |",
    ]


def _png(mode: Int) -> List[UInt8]:
    var out = List[UInt8]()
    if mode == 1:
        for b in [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 1, 2, 3]:
            out.append(UInt8(b))
    elif mode == 2:
        for b in [0x89, 0x50, 0x4E]:
            out.append(UInt8(b))
    elif mode == 3:
        for b in [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1B, 0x0A, 1]:
            out.append(UInt8(b))
    return out^


def _item_case(
    id: String, title: String, domain: String, desc: String, kws: List[String],
    ctype: String, url: String, png_mode: Int, exp: Optional[Int64],
) -> SpotlightItem:
    var it = SpotlightItem(_nul_for(id), _nul_for(title))
    it = it^.domain_set(_nul_for(domain))
    it = it^.description_set(_nul_for(desc))
    for k in kws:
        it = it^.keyword(_nul_for(k))
    it = it^.content_type_set(_nul_for(ctype))
    it = it^.thumbnail_url_set(_nul_for(url))
    if png_mode == 4:
        it = it^.thumbnail_png_set(List[UInt8]())
    elif png_mode != 0:
        it = it^.thumbnail_png_set(_png(png_mode))
    if exp:
        it = it^.expiration_set(exp.value())
    return it^


def _print_item(idx: Int, it: SpotlightItem):
    var kws = String()
    for i in range(len(it.keywords)):
        if i > 0:
            kws += ","
        kws += _esc(it.keywords[i])
    var png = -1
    if it.thumbnail_png:
        png = len(it.thumbnail_png.value())
    var exp = String("<none>")
    if it.expiration_unix_secs:
        exp = String(it.expiration_unix_secs.value())
    print("ITEM", idx, "id=" + _esc(it.id), "title=" + _esc(it.title), "domain=" + _opt(it.domain),
          "desc=" + _opt(it.description), "kws=[" + kws + "]", "ctype=" + _esc(it.content_type),
          "png=" + String(png), "url=" + _opt(it.thumbnail_url), "exp=" + exp)


def main() raises:
    var strs = _strings()
    for i in range(len(strs)):
        var s = _nul_for(strs[i])
        print("NORM", i, _esc(normalize_text(s)), _opt(normalize_optional(s)))
        try:
            print("VID", i, "Ok:" + _esc(validate_id(s)))
        except e:
            print("VID", i, _err_text(String(e)))
        try:
            print("VDOM", i, "Ok:" + _esc(validate_domain(s)))
        except e:
            print("VDOM", i, _err_text(String(e)))

    var urls = ["file://", "file:///", "file://localhost/", "/", "//", "/a", "a/b",
                "file://host/a", "file://localhostx/a", "file://localhost", "|", "/|x", "/tmp/a.png", "file:///tmp/a.png"]
    for i in range(len(urls)):
        print("URL", i, is_valid_thumbnail_url(_nul_for(urls[i])))

    var pngs = List[List[UInt8]]()
    pngs.append(_png(1))
    pngs.append(_png(2))
    pngs.append(_png(3))
    pngs.append(List[UInt8]())
    for i in range(len(pngs)):
        print("PNG", i, is_valid_png_header(pngs[i]))

    var no_kw = List[String]()
    var kw_dup = List[String](["a", "a", " ", "b", "|"])
    var items = List[SpotlightItem]()
    items.append(_item_case("doc:1", "T", "", "", no_kw.copy(), "", "", 0, None))
    items.append(_item_case("", "x", "", "", no_kw.copy(), "", "", 0, None))
    items.append(_item_case("a", "  ", "", "", no_kw.copy(), "", "", 0, None))
    items.append(_item_case("a", "b", "", "", no_kw.copy(), "public text", "", 0, None))
    items.append(_item_case("a", "b", "com.example", "Q4 | road", kw_dup.copy(), "public.image", "file:///tmp/a.png", 1, Optional[Int64](1800000000)))
    items.append(_item_case("a", "b", "", "", no_kw.copy(), "", "file://localhost/x", 0, Optional[Int64](-5)))
    items.append(_item_case("a", "b", "", "", no_kw.copy(), "", "relative/path", 0, None))
    items.append(_item_case("a", "b", "", "", no_kw.copy(), "", "/abs", 0, None))
    items.append(_item_case("a", "b", "", "", no_kw.copy(), "", "/", 0, None))
    items.append(_item_case("a", "b", "", "", no_kw.copy(), "", "", 2, None))
    items.append(_item_case("a", "b", "", "", no_kw.copy(), "", "", 3, None))
    items.append(_item_case("a", "b", "", "", no_kw.copy(), "", "", 4, Optional[Int64](0)))
    items.append(_item_case("a", "b", "|", "|", no_kw.copy(), "|", "|", 0, None))
    items.append(_item_case("a", "b", "", "", no_kw.copy(), "", "", 1, None))
    for i in range(len(items)):
        _print_item(i, items[i])
        try:
            items[i].validate()
            print("IVAL", i, "Ok")
        except e:
            print("IVAL", i, _err_text(String(e)))

    var after_flags: List[Bool] = [True, True, True, False, False, False]
    var secs_list: List[UInt64] = [0, 1800000000, 9223372036854775807, 5, 0, 9223372036854775807]
    for i in range(len(secs_list)):
        print("TIME", i, system_time_to_unix_secs(after_flags[i], secs_list[i]))

    var sel = List[SpotlightItem]()
    sel.append(items[0].copy())
    try:
        spotlight_index(sel, False)
        print("INDEX Ok")
    except e:
        print("INDEX", _err_text(String(e)))
    try:
        spotlight_index(List[SpotlightItem]([items[1].copy()]), False)
        print("INDEX2 Ok")
    except e:
        print("INDEX2", _err_text(String(e)))
    try:
        spotlight_delete(List[String](["a", " "]), False)
        print("DEL Ok")
    except e:
        print("DEL", _err_text(String(e)))
    try:
        spotlight_delete(List[String](["a"]), False)
        print("DEL2 Ok")
    except e:
        print("DEL2", _err_text(String(e)))
    try:
        spotlight_delete_domain(_nul_for("|"), False)
        print("DDOM Ok")
    except e:
        print("DDOM", _err_text(String(e)))
    try:
        spotlight_delete_domain("d", False)
        print("DDOM2 Ok")
    except e:
        print("DDOM2", _err_text(String(e)))
    try:
        spotlight_delete_all(False)
        print("DALL Ok")
    except e:
        print("DALL", _err_text(String(e)))
    print("AVAIL", spotlight_available(False))
    try:
        _ = replace_domain_validate("d", items.copy(), True)
        print("REPL Ok")
    except e:
        print("REPL", _err_text(String(e)))
    try:
        _ = replace_domain_validate("", items.copy(), True)
        print("REPL2 Ok")
    except e:
        print("REPL2", _err_text(String(e)))
    try:
        _ = replace_domain_validate("d", List[SpotlightItem]([items[2].copy()]), True)
        print("REPL3 Ok")
    except e:
        print("REPL3", _err_text(String(e)))
    try:
        _ = replace_domain_validate("d", List[SpotlightItem]([items[0].copy()]), False)
        print("REPL4 Ok")
    except e:
        print("REPL4", _err_text(String(e)))
