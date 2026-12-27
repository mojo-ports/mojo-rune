# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-log/tests/log.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver: same parse strings and logger sequences as the scratch Rust crate (logv)."""
from rune_log.level import Level, LevelFilter
from rune_log.logger import Logger


struct Rng(Movable):
    var state: UInt64

    def __init__(out self, seed: UInt64):
        self.state = seed

    def next(mut self) -> UInt64:
        self.state = self.state * 6364136223846793005 + 1442695040888963407
        return self.state >> 33


def _parse_case(mut rng: Rng) -> String:
    var words: List[String] = ["error", "WARN", "Info", "debug", "TRACE", "off", "OFF", "x", "", "warnx", "tracer", "ERRO"]
    var w = words[Int(rng.next() % 12)]
    var bytes = List[UInt8]()
    for b in w.as_bytes():
        bytes.append(b)
    for i in range(len(bytes)):
        var flip = rng.next() % 2 == 0
        var b = bytes[i]
        var alpha = (b >= 65 and b <= 90) or (b >= 97 and b <= 122)
        if flip and alpha:
            bytes[i] = b ^ 0x20
    var mode = rng.next() % 4
    if mode == 1:
        bytes.append(UInt8(120))
    elif mode == 2:
        if len(bytes) > 0:
            _ = bytes.pop()
    elif mode == 3:
        bytes.insert(0, UInt8(32))
    var s = String()
    for b in bytes:
        s.append(Codepoint(unsafe_unchecked_codepoint=UInt32(b)))
    return s


def _opt_str(v: Optional[String]) -> String:
    if v:
        return "Some(\"" + v.value() + "\")"
    return "None"


def _level_or_err(s: String) -> String:
    try:
        return "ok:" + Level.from_str(s).as_str()
    except:
        return "err"


def _filter_or_err(s: String) -> String:
    try:
        return "ok:" + LevelFilter.from_str(s).as_str()
    except:
        return "err"


def main() raises:
    var levels: List[Level] = [Level.Error, Level.Warn, Level.Info, Level.Debug, Level.Trace]
    var filters: List[LevelFilter] = [LevelFilter.Off, LevelFilter.Error, LevelFilter.Warn, LevelFilter.Info, LevelFilter.Debug, LevelFilter.Trace]
    var targets: List[String] = ["", "a", "muted", "x::y"]
    var msgs: List[String] = ["plain", "a b", "v=7", "", "x=-3", "ünï"]

    var rng = Rng(0xA11C_E000_0055_0001)
    for i in range(20000):
        var s = _parse_case(rng)
        print("P", i, "[" + s + "] level=" + _level_or_err(s) + " filter=" + _filter_or_err(s))
    for l in levels:
        print("T", l.as_str(), "->", l.to_level_filter().as_str(), l.to_level_filter().as_str())
    for f in filters:
        var tl = f.to_level()
        var shown = "None"
        if tl:
            shown = "Some(\"" + tl.value().as_str() + "\")"
        print("U", f.as_str(), "->", shown)

    var rng2 = Rng(0x5EED_0055_BEEF_0002)
    for ci in range(3000):
        var logger = Logger()
        logger.set_logger_capture()
        var nops = Int(rng2.next() % 20) + 1
        for _ in range(nops):
            var k = rng2.next() % 5
            if k == 0:
                var f = Int(rng2.next() % 6)
                logger.set_max_level(filters[f])
                print("M", logger.get_max_level().as_str())
            elif k == 1:
                var l = Int(rng2.next() % 5)
                var t = Int(rng2.next() % 4)
                var m = Int(rng2.next() % 6)
                logger.log(levels[l], targets[t], msgs[m], "golden", "g.rs", 1)
            elif k == 2:
                var l = Int(rng2.next() % 5)
                var t = Int(rng2.next() % 4)
                var en = logger.enabled(levels[l], targets[t])
                print("Q", levels[l].as_str(), "[" + targets[t] + "]", "true" if en else "false")
            elif k == 3:
                var b = Int(rng2.next() % 5)
                if b == 4:
                    logger.block_target(None)
                    print("B None")
                else:
                    logger.block_target(Optional(targets[b]))
                    print("B", _opt_str(Optional(targets[b])))
            else:
                logger.flush()
                print("F")
            for r in logger.take_captured():
                print("E", r.level().as_str() + "|" + r.target() + "|" + r.args)
        print("C", ci, "flushes=" + String(logger.flushes))
