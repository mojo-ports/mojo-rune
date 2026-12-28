# Golden driver for catalog/spans.mojo and catalog/storage.mojo. Prints the same lines as
# golden/catalog_spans/rust/src/driver.rs (upstream spans.rs and storage.rs, compiled as Rust).
# Diff: pixi run mojo run ... driver.mojo > mojo.txt; diff rust.txt mojo.txt
from rune_i18n.catalog.spans import (
    BlobBuilder,
    Messages,
    WebAssets,
    blob,
    validate_spans,
    push_u32_le,
)
from rune_i18n.catalog.storage import MessageStore, StrTable


def hex_byte(v: Int) -> String:
    var digits = "0123456789abcdef"
    return String(digits[byte = v // 16 : v // 16 + 1]) + String(digits[byte = v % 16 : v % 16 + 1])


def hex_str(s: String) -> String:
    var out = String()
    for b in s.as_bytes():
        out += hex_byte(Int(b))
    return out


def hex_list(b: List[UInt8]) -> String:
    var out = String()
    for x in b:
        out += hex_byte(Int(x))
    return out


def enc(o: Optional[String]) -> String:
    if o:
        return "s:" + hex_str(o.value())
    return "-"


def enc_pair(o: Optional[WebAssets]) -> String:
    if o:
        var w = o.value().copy()
        return "w:" + hex_str(w.text_path) + ":" + hex_str(w.spans_path)
    return "-"


def b2s(v: Bool) -> String:
    if v:
        return "true"
    return "false"


def samples() -> List[String]:
    var s = List[String]()
    s.append("hi")
    s.append("")
    s.append("caf\u00e9")
    s.append("\u65e5\u672c\u8a9e")
    s.append("\u0645\u0631\u062d\u0628\u0627")
    s.append("\U0001F680\U0001F30D")
    s.append("\u2066LTR\u2069")
    return s^


def items(count: Int) -> List[Optional[String]]:
    var s = samples()
    var out = List[Optional[String]]()
    for i in range(count):
        if i % 5 == 2:
            out.append(None)
        else:
            out.append(Optional[String](s[i % len(s)]))
    return out^


def case_items(name: String, cases: List[Optional[String]]) raises:
    var builder = BlobBuilder.new()
    for item in cases:
        if item:
            builder.push(item.value())
        else:
            builder.push_missing()
    var built = builder.finish()
    print("blob " + name + " text=" + hex_str(built[0]) + " spans=" + hex_list(built[1]))
    var ok = True
    try:
        validate_spans(built[0], built[1], len(cases))
    except:
        ok = False
    print("validate " + name + " " + ("ok" if ok else "err"))
    var m = Messages.new(built[0].copy(), built[1].copy())
    for i in range(len(cases) + 2):
        print("get " + name + " " + String(i) + " " + enc(m.get(i)))
        print("iso " + name + " " + String(i) + " " + enc(m.get_isolated(i)))


def case_raw(name: String, text: String, spans: List[UInt8], keys: Int) raises:
    var ok = True
    try:
        validate_spans(text, spans, keys)
    except:
        ok = False
    print("validate " + name + " " + ("ok" if ok else "err"))
    var m = Messages.new(text.copy(), spans.copy())
    for i in range(keys + 2):
        print("get " + name + " " + String(i) + " " + enc(m.get(i)))
        print("iso " + name + " " + String(i) + " " + enc(m.get_isolated(i)))


def blob_b1() -> Tuple[String, List[UInt8]]:
    var b = BlobBuilder.new()
    b.push("hi")
    b.push_missing()
    b.push("")
    return b.finish()


def blob_b2() -> Tuple[String, List[UInt8]]:
    var b = BlobBuilder.new()
    b.push("\u00e9")
    b.push("z")
    return b.finish()


def store_lines(tag: String, store: MessageStore, locales: Int, keys: Int):
    for loc in range(locales):
        print(tag + " present " + String(loc) + " " + b2s(store.present(loc)))
        print(tag + " web " + String(loc) + " " + enc_pair(store.web_assets(loc)))
        for k in range(keys):
            print(tag + " get " + String(loc) + " " + String(k) + " " + enc(store.get_message(loc, k)))
            print(tag + " iso " + String(loc) + " " + String(k) + " " + enc(store.get_message_isolated(loc, k)))


def repeat_char(c: String, n: Int) -> String:
    return c * n


def main() raises:
    var counts = List[Int]()
    counts.append(0)
    counts.append(1)
    counts.append(2)
    counts.append(3)
    counts.append(31)
    counts.append(32)
    counts.append(33)
    counts.append(64)
    counts.append(65)
    counts.append(100)
    counts.append(4294)
    for c in counts:
        case_items("n" + String(c), items(c))

    var thr16 = List[Optional[String]]()
    thr16.append(Optional[String](repeat_char("a", 65534)))
    thr16.append(None)
    thr16.append(Optional[String](""))
    thr16.append(Optional[String]("end"))
    case_items("thr16", thr16)

    var min32 = repeat_char("b", 65535)
    var thr32 = List[Optional[String]]()
    thr32.append(Optional[String](min32))
    thr32.append(None)
    thr32.append(Optional[String](""))
    thr32.append(Optional[String]("end"))
    case_items("thr32", thr32)

    var thr32s = List[Optional[String]]()
    thr32s.append(Optional[String](min32))
    thr32s.append(None)
    thr32s.append(Optional[String]("z"))
    case_items("thr32_small", thr32s)

    var legacy = List[UInt8]()
    push_u32_le(legacy, 0xFFFFFFFF)
    push_u32_le(legacy, 0)
    push_u32_le(legacy, 0)
    push_u32_le(legacy, 5)
    push_u32_le(legacy, 5)
    push_u32_le(legacy, 0)
    push_u32_le(legacy, 5)
    push_u32_le(legacy, 6)
    case_raw("legacy", "hello\u65e5\u672c", legacy, 4)

    var sl = StrTable.Slice(["a", "", "bc"])
    for i in range(4):
        print("str slice " + String(i) + " " + enc(sl.get(i)))
    var pk = StrTable.Packed("abc", [0, 1, 1, 3])
    for i in range(4):
        print("str packed " + String(i) + " " + enc(pk.get(i)))
    var bad = StrTable.Packed("\u00e9", [0, 1, 2])
    for i in range(2):
        print("str bad " + String(i) + " " + enc(bad.get(i)))

    var b1 = blob_b1()
    var slice_msgs = List[Messages]()
    slice_msgs.append(Messages.new(b1[0].copy(), b1[1].copy()))
    slice_msgs.append(Messages.later())
    slice_msgs.append(Messages.later_web("t1", "s1"))
    store_lines("slice", MessageStore.Slice(slice_msgs^), 4, 3)

    var web = List[String]()
    web.append("x1")
    web.append("y1")
    web.append("x2")
    web.append("y2")
    var rest = List[Messages]()
    rest.append(Messages.later_web("x/1", "y/1"))
    rest.append(Messages.later())
    store_lines(
        "split",
        MessageStore.Split(Messages.new(b1[0].copy(), b1[1].copy()), rest^, StrTable.Slice(web^)),
        4,
        3,
    )

    var b2 = blob_b2()
    var text = b1[0] + b2[0]
    var spans_all = List[UInt8]()
    for x in b1[1]:
        spans_all.append(x)
    for x in b2[1]:
        spans_all.append(x)
    var text_offs = List[Int]()
    text_offs.append(0)
    text_offs.append(len(b1[0].as_bytes()))
    text_offs.append(len(b1[0].as_bytes()) + len(b2[0].as_bytes()))
    var spans_offs = List[Int]()
    spans_offs.append(0)
    spans_offs.append(len(b1[1]))
    spans_offs.append(len(b1[1]) + len(b2[1]))
    var slots = List[Messages]()
    slots.append(Messages.later())
    slots.append(Messages.later())
    store_lines(
        "packed",
        MessageStore.PackedEmbedded(text, text_offs^, spans_all^, spans_offs^, slots^),
        3,
        3,
    )
