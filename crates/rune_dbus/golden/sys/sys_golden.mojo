# Golden driver: prints the same lines as golden/sys/main.rs for the deterministic sys.rs results.
from rune_time.clock import Instant
from rune_dbus.sys import (
    MAX_MSG_FDS, POLLIN, POLLOUT, POLLERR, POLLHUP, geteuid, remaining_poll_ms, connect_unix_path,
    is_timed_out,
)
from rune_dbus.error import Error


def cat_err(e: Error) -> String:
    if is_timed_out(e):
        return "timed_out"
    var s = String(e)
    if Bool(s.find("invalid unix socket path")) or Bool(s.find("too long")):
        return "protocol"
    return "io"


def poll_str(deadline: Optional[Instant]) -> String:
    try:
        return String(remaining_poll_ms(deadline))
    except e:
        return cat_err(e)


def poll_far() -> String:
    var deadline = Optional[Instant](Instant.now().checked_add(60_000_000_000).value())
    try:
        var v = Int(remaining_poll_ms(deadline))
        if v > 59_000 and v <= 60_000:
            return "in_range"
        return "bad " + String(v)
    except e:
        return cat_err(e)


def conn(path: String, deadline: Optional[Instant]) -> String:
    try:
        _ = connect_unix_path(path, deadline)
        return "ok"
    except e:
        return cat_err(e)


def main() raises:
    print("consts", MAX_MSG_FDS, POLLIN, POLLOUT, POLLERR, POLLHUP)
    print("euid", geteuid())
    print("poll_none", poll_str(Optional[Instant]()))
    print("poll_past", poll_str(Optional[Instant](Instant.now())))
    print("poll_far", poll_far())
    print("connect_empty", conn("", Optional[Instant]()))
    print("connect_nul", conn(String("a") + chr(0) + "b", Optional[Instant]()))
    print("connect_long", conn(String("x") * 200, Optional[Instant]()))
    print("connect_missing", conn("/nonexistent-rune-dbus-golden/bus.sock", Optional[Instant]()))
    print(
        "connect_missing_deadline",
        conn(
            "/nonexistent-rune-dbus-golden/bus.sock",
            Optional[Instant](Instant.now().checked_add(5_000_000_000).value()),
        ),
    )
