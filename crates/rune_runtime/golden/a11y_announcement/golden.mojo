# Golden driver: prints the same lines as the Rust printer in src/main.rs (run.sh diffs them).
from rune_runtime.a11y.announcement import Announcement, LiveRegion


struct Rng(Movable):
    var s: Int

    def __init__(out self, seed: Int):
        self.s = seed

    def next(mut self) -> Int:
        self.s = (self.s * 1103515245 + 12345) % 2147483648
        return self.s >> 16


def bs(b: Bool) -> String:
    if b:
        return "true"
    return "false"


def how_str(h: LiveRegion) -> String:
    if h == LiveRegion.Off:
        return "Off"
    if h == LiveRegion.Polite:
        return "Polite"
    return "Assertive"


def how_of(r: Int) -> LiveRegion:
    var m = r % 3
    if m == 0:
        return LiveRegion.Off
    if m == 1:
        return LiveRegion.Polite
    return LiveRegion.Assertive


def text_at(i: Int) -> String:
    if i == 0:
        return ""
    if i == 1:
        return " "
    if i == 2:
        return "a"
    if i == 3:
        return "saved"
    if i == 4:
        return "hello world"
    return "x"


def words_str(a: Announcement) -> String:
    var w = a.words()
    if not Bool(w):
        return "None"
    var pair = w.value()
    return "Some(" + pair[0] + "|" + how_str(pair[1]) + ")"


def state_line(a: Announcement) -> String:
    return (
        "S said="
        + String(a.said)
        + " queued="
        + bs(a.has_queued())
        + " words="
        + words_str(a)
        + " settled="
        + String(len(a.settled_regions))
    )


def main() raises:
    var rng = Rng(12345)
    var clock: Int = 0
    var a = Announcement()
    for op in range(4000):
        clock += rng.next() % 700
        var now = Float64(clock)
        var kind = rng.next() % 10
        var line: String
        if kind == 0 or kind == 1:
            var text = text_at(rng.next() % 6)
            var how = how_of(rng.next())
            var consumer = rng.next() % 2 == 0
            a.say(text, how, consumer, now)
            line = "say \"" + text + "\" " + how_str(how) + " " + bs(consumer)
        elif kind == 2:
            a.mark_delivered()
            line = "delivered"
        elif kind == 3:
            a.seal_frame()
            line = "seal"
        elif kind == 4:
            var adv = a.advance_if_delivered(now)
            line = "advance " + bs(adv)
        elif kind == 5:
            var items = String()
            var first = True
            for item in a.take_all():
                if not first:
                    items += ", "
                first = False
                items += item[0] + "|" + how_str(item[1])
            line = "take [" + items + "]"
        elif kind == 6:
            line = "recent " + bs(a.recent(now))
        elif kind == 7:
            var id = UInt64(rng.next() % 300)
            var attempt = UInt64(rng.next() % 3)
            var text = text_at(rng.next() % 6)
            var how = how_of(rng.next())
            var initial = rng.next() % 4 == 0
            var consumer = rng.next() % 2 == 0
            a.begin_region_settle_pass()
            a.note_region_settle(id, attempt, text, how, initial, consumer, now)
            line = (
                "settle "
                + String(id)
                + " "
                + String(attempt)
                + " \""
                + text
                + "\" "
                + how_str(how)
                + " "
                + bs(initial)
                + " "
                + bs(consumer)
            )
        elif kind == 8:
            var id = UInt64(rng.next() % 300)
            a.begin_region_settle_pass()
            a.touch_settled_region(id)
            line = "touch " + String(id)
        else:
            a.prune_settled_regions()
            line = "prune"
        print(String(op) + " " + line)
        print(state_line(a))
