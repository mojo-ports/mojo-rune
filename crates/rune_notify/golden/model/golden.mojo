# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/model.rs (golden driver)
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: prints the same lines as golden/model/rust_printer.rs over the same inputs.
The two outputs must be identical (diff is empty).

Run: pixi run mojo run --Werror --fp-mode contract=off --target-accelerator=none -I crates -I port \
  crates/rune_notify/golden/model/golden.mojo > mojo.txt
"""

from rune_notify.image import Dur, image_path
from rune_notify.model import (
    Click,
    DeliveredNotification,
    Identity,
    Notification,
    URGENCY_CRITICAL,
    URGENCY_LOW,
    URGENCY_NORMAL,
    URGENCY_TIME_SENSITIVE,
    un_interruption_level,
)


def _hex(s: String) -> String:
    var out = List[UInt8]()
    for b in s.as_bytes():
        for nib in [b >> 4, b & 15]:
            var v = Int(nib)
            out.append(UInt8(48 + v) if v < 10 else UInt8(87 + v))
    return String(unsafe_from_utf8=Span(out))


def _opt(x: Optional[String]) -> String:
    if x:
        return "Some " + _hex(x.value())
    return "None"


def _pairs(info: List[Tuple[String, String]]) -> String:
    var line = String()
    for j in range(len(info)):
        if j > 0:
            line += ";"
        line += _hex(info[j][0]) + "=" + _hex(info[j][1])
    return line


def _fmt_notif(n: Notification) -> String:
    var acts = String()
    for i in range(len(n._actions)):
        if i > 0:
            acts += ";"
        var a = n._actions[i].copy()
        if a.is_reply:
            acts += "r:" + _hex(a.id) + ":" + _hex(a.placeholder) + ":" + _hex(a.label)
        else:
            acts += "b:" + _hex(a.id) + ":" + _hex(a.label)
    var expires = String("None")
    if n._expires_after:
        var d = n._expires_after.value()
        expires = "Some " + String(d.secs) + " " + String(d.nanos)
    var sound = "true" if n._sound else "false"
    var avatar = "set" if n._avatar else "none"
    var image = "set" if n._image else "none"
    return (
        "id=" + _hex(n._id)
        + " title=" + _hex(n._title)
        + " body=" + _hex(n._body)
        + " info=[" + _pairs(n._info) + "]"
        + " actions=[" + acts + "]"
        + " sound=" + sound
        + " group=" + _opt(n._group)
        + " urgency=" + String(n._urgency)
        + " avatar=" + avatar
        + " image=" + image
        + " expires=" + expires
    )


def _fmt_click(c: Click) -> String:
    return (
        "id=" + _hex(c.id)
        + " info=[" + _pairs(c.info) + "]"
        + " action=" + _opt(c.action())
        + " input_ans=" + _opt(c.input("ans"))
        + " input_ans2=" + _opt(c.input("ans2"))
        + " input_empty=" + _opt(c.input(""))
        + " input_dot=" + _opt(c.input("x.y"))
        + " token=" + _opt(c.activation_token())
        + " get_ans=" + _opt(c.get("rune.input.ans"))
    )


def _pairs_of(*items: Tuple[String, String]) -> List[Tuple[String, String]]:
    var out = List[Tuple[String, String]]()
    for it in items:
        out.append(it)
    return out^


def main():
    # un_interruption_level for each urgency.
    print("level Low: " + String(un_interruption_level(URGENCY_LOW)))
    print("level Normal: " + String(un_interruption_level(URGENCY_NORMAL)))
    print("level TimeSensitive: " + String(un_interruption_level(URGENCY_TIME_SENSITIVE)))
    print("level Critical: " + String(un_interruption_level(URGENCY_CRITICAL)))

    # Notification builders.
    print("notif 0: " + _fmt_notif(Notification("n1", "Title")))

    print("notif 1: " + _fmt_notif(
        Notification("n2", "T2").body("hi\nthere").info("k", "v").info("k", "w")
    ))

    print("notif 2: " + _fmt_notif(
        Notification("n3", "T3").action("ok", "OK").reply("ans", "Type here", "Send")
    ))

    print("notif 3: " + _fmt_notif(
        Notification("n4", "T4").sound(True).group("g1").urgency(URGENCY_TIME_SENSITIVE)
    ))

    print("notif 4: " + _fmt_notif(Notification("n5", "T5").group("x").group("")))

    print("notif 5: " + _fmt_notif(Notification("n6", "T6").urgency(URGENCY_LOW).sound(False)))

    print("notif 6: " + _fmt_notif(Notification("n7", "T7").urgency(URGENCY_CRITICAL)))

    print("notif 7: " + _fmt_notif(Notification("n8", "T8").expires_after(Dur(0, 0))))

    print("notif 8: " + _fmt_notif(Notification("n9", "T9").expires_after(Dur(5, 250))))

    print("notif 9: " + _fmt_notif(
        Notification("caf\u00e9", "\u65e5\u672c").body("\U0001F600").info("\u00e9", "")
    ))

    print("notif 10: " + _fmt_notif(
        Notification("n10", "T10").avatar(image_path("a")).image(image_path("b"))
    ))

    print("notif 11: " + _fmt_notif(Notification("n11", "old").body("b1").body("b2")))

    # Click accessors.
    print("click 0: " + _fmt_click(Click("c0", _pairs_of(
        ("rune.action", "ok"),
        ("rune.input.ans", "hello"),
        ("rune.activation_token", "tok"),
    ))))

    print("click 1: " + _fmt_click(Click("c1", _pairs_of(
        ("rune.action", "a"),
        ("rune.action", "b"),
    ))))

    print("click 2: " + _fmt_click(Click("c2", _pairs_of(
        ("rune.input.", "empty"),
        ("rune.input.x.y", "dotted"),
    ))))

    print("click 3: " + _fmt_click(Click("c3", _pairs_of(
        ("rune.input", "nodot"),
        ("rune.inputx.ans", "no"),
    ))))

    print("click 4: " + _fmt_click(Click("", List[Tuple[String, String]]())))

    print("click 5: " + _fmt_click(Click("c5", _pairs_of(
        ("k", "v"),
        ("rune.activation_token", ""),
        ("rune.input.ans", "first"),
        ("rune.input.ans", "second"),
    ))))

    # Identity builders.
    var id0 = Identity("app.id", "App")
    print("identity 0: id=" + _hex(id0._id) + " name=" + _hex(id0._name)
          + " icon=" + _opt(id0._icon) + " icon_name=" + _opt(id0._icon_name)
          + " scheme=" + _opt(id0._scheme))

    var id1 = Identity("app2", "Name2").icon("/a/b.png").icon_name("dialog-info").activation("myapp")
    print("identity 1: id=" + _hex(id1._id) + " name=" + _hex(id1._name)
          + " icon=" + _opt(id1._icon) + " icon_name=" + _opt(id1._icon_name)
          + " scheme=" + _opt(id1._scheme))

    # DeliveredNotification fields.
    var d0 = DeliveredNotification("d0", None, "t0")
    print("delivered 0: id=" + _hex(d0.id) + " group=" + _opt(d0.group) + " title=" + _hex(d0.title))
    var d1 = DeliveredNotification("d1", Optional[String]("g"), "")
    print("delivered 1: id=" + _hex(d1.id) + " group=" + _opt(d1.group) + " title=" + _hex(d1.title))
