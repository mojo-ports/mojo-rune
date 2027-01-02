# Golden driver for tz/mod.mojo and tz/tzif.mojo. Prints the same lines as rust/src/main.rs.
# Diff (from the repo root): pixi run mojo run --Werror -I crates crates/rune_i18n/golden/tz_tzif/driver.mojo > mojo.txt
from rune_i18n.tz.mod import Disambiguation, IanaTimeZone, MAP_AMBIGUOUS, MAP_GAP, MAP_SINGLE
from rune_i18n.tz.types import (
    TZE_AMBIGUOUS,
    TZE_INVALID_DATE_TIME,
    TZE_INVALID_NAME,
    TZE_NON_EXISTENT,
    TZE_OUT_OF_RANGE,
    TZE_UNAVAILABLE,
    TimeZoneError,
)
from rune_time.civil import CivilDateTime


def _err(e: TimeZoneError) -> String:
    if e.kind == TZE_INVALID_NAME:
        return "InvalidName"
    if e.kind == TZE_UNAVAILABLE:
        return "Unavailable"
    if e.kind == TZE_INVALID_DATE_TIME:
        return String("InvalidDateTime(") + e.civil + ")"
    if e.kind == TZE_AMBIGUOUS:
        return "Ambiguous"
    if e.kind == TZE_NON_EXISTENT:
        return "NonExistent"
    return "OutOfRange"


def _pad(v: Int, width: Int) -> String:
    var s = String(v)
    while s.byte_length() < width:
        s = String("0") + s.copy()
    return s


def _signed(v: Int) -> String:
    if v >= 0:
        return String("+") + String(v)
    return String(v)


def _civ(d: CivilDateTime) -> String:
    return (
        _pad(Int(d.year), 4) + "-" + _pad(Int(d.month), 2) + "-" + _pad(Int(d.day), 2) + "T"
        + _pad(Int(d.hour), 2) + ":" + _pad(Int(d.minute), 2) + ":" + _pad(Int(d.second), 2) + "."
        + _pad(Int(d.nanosecond), 9) + _signed(Int(d.offset_secs))
    )


def _res_int(tz: IanaTimeZone, secs: Int, ms: Bool) -> String:
    try:
        if ms:
            return String("Ok(") + String(tz.offset_secs_at_ms(secs)) + ")"
        return String("Ok(") + String(tz.offset_secs_at(secs)) + ")"
    except e:
        return String('Err("') + _err(e) + '")'


def main() raises:
    var zones = List[String]()
    zones.append("UTC")
    zones.append("Etc/UTC")
    zones.append("America/New_York")
    zones.append("America/Chicago")
    zones.append("America/Denver")
    zones.append("America/Los_Angeles")
    zones.append("America/Sao_Paulo")
    zones.append("America/St_Johns")
    zones.append("America/Santiago")
    zones.append("America/Caracas")
    zones.append("Europe/London")
    zones.append("Europe/Lisbon")
    zones.append("Europe/Berlin")
    zones.append("Europe/Moscow")
    zones.append("Europe/Istanbul")
    zones.append("Europe/Dublin")
    zones.append("Africa/Cairo")
    zones.append("Africa/Casablanca")
    zones.append("Africa/Lagos")
    zones.append("Asia/Tokyo")
    zones.append("Asia/Kolkata")
    zones.append("Asia/Kathmandu")
    zones.append("Asia/Tehran")
    zones.append("Asia/Shanghai")
    zones.append("Asia/Dhaka")
    zones.append("Asia/Gaza")
    zones.append("Australia/Sydney")
    zones.append("Australia/Lord_Howe")
    zones.append("Australia/Adelaide")
    zones.append("Pacific/Auckland")
    zones.append("Pacific/Chatham")
    zones.append("Pacific/Apia")
    zones.append("Pacific/Kiritimati")
    zones.append("Pacific/Honolulu")
    zones.append("Antarctica/Troll")
    zones.append("Etc/GMT+5")
    zones.append("Etc/GMT-14")
    zones.append("EST5EDT")
    zones.append("Mars/Olympus")
    zones.append("../UTC")
    zones.append("America//New_York")
    zones.append("America/New York")
    zones.append("Europe/Nowhere")
    var instants = List[Int]()
    instants.append(-9000000000)
    instants.append(-2208988800)
    instants.append(-1)
    instants.append(0)
    instants.append(86400)
    instants.append(1000000000)
    instants.append(1584000000)
    instants.append(1709251199)
    instants.append(1772953199)
    instants.append(1772953200)
    instants.append(1768478400)
    instants.append(1784116800)
    instants.append(1793511000)
    instants.append(1793514600)
    instants.append(1793516400)
    instants.append(2000000000)
    instants.append(2500000000)
    instants.append(4102444800)
    instants.append(7000000000)
    instants.append(32503680000)
    instants.append(253402300799)
    var locals = List[List[Int]]()
    locals.append([2026, 3, 8, 2, 30, 0])
    locals.append([2026, 3, 8, 3, 0, 0])
    locals.append([2026, 3, 8, 1, 59, 59])
    locals.append([2026, 11, 1, 1, 30, 0])
    locals.append([2026, 11, 1, 1, 0, 0])
    locals.append([2026, 11, 1, 2, 0, 0])
    locals.append([2026, 4, 5, 2, 30, 0])
    locals.append([2026, 10, 4, 2, 30, 0])
    locals.append([2026, 1, 15, 12, 0, 0])
    locals.append([2026, 7, 15, 12, 0, 0])
    locals.append([1969, 12, 31, 23, 59, 59])
    locals.append([2100, 6, 1, 0, 0, 0])
    locals.append([2011, 12, 30, 12, 0, 0])
    locals.append([2026, 9, 27, 2, 30, 0])
    var dises = List[Disambiguation]()
    dises.append(Disambiguation.Compatible)
    dises.append(Disambiguation.Earlier)
    dises.append(Disambiguation.Later)
    dises.append(Disambiguation.Reject)
    var dnames = List[String]()
    dnames.append("Compatible")
    dnames.append("Earlier")
    dnames.append("Later")
    dnames.append("Reject")
    for id in zones:
        var tz: IanaTimeZone
        try:
            tz = IanaTimeZone.parse(id)
        except e:
            print(String("zone ") + id + ": parse error " + _err(e))
            continue
        print(String("zone ") + id + ": ok")
        for t in instants:
            var loc: String
            try:
                loc = String('Ok("') + _civ(tz.to_local(t, 123456789)) + '")'
            except e:
                loc = String('Err("') + _err(e) + '")'
            print(String("  at ") + String(t) + ": off=" + _res_int(tz, t, False) + " local=" + loc)
        print(String("  ms: ") + _res_int(tz, -1001, True) + " " + _res_int(tz, 1768478400999, True))
        var tza: String
        try:
            var z = tz.to_time_zone_at(1768478400000)
            if z.kind == 1:
                tza = "Ok(Utc)"
            else:
                tza = String("Ok(FixedOffset(") + String(z.offset) + "))"
        except e:
            tza = String("Err(") + _err(e) + ")"
        print(String("  tz_at: ") + tza)
        for l in locals:
            var label = String(l[0]) + "-" + String(l[1]) + "-" + String(l[2]) + " " + String(l[3]) + ":" + String(l[4]) + ":" + String(l[5])
            var local = CivilDateTime.new(Int32(l[0]), UInt8(l[1]), UInt8(l[2]), UInt8(l[3]), UInt8(l[4]), UInt8(l[5]))
            try:
                var m = tz.map_local(local)
                if m.kind == MAP_SINGLE:
                    print(String("  map ") + label + ": Single " + _civ(m.earlier))
                elif m.kind == MAP_AMBIGUOUS:
                    print(String("  map ") + label + ": Ambiguous " + _civ(m.earlier) + " | " + _civ(m.later))
                else:
                    print(
                        String("  map ") + label + ": Gap " + _civ(m.earlier) + " | " + _civ(m.later)
                        + " (" + String(m.before_offset_secs) + " -> " + String(m.after_offset_secs) + ")"
                    )
            except e:
                print(String("  map ") + label + ": error " + _err(e))
            for k in range(4):
                var r: String
                try:
                    r = String('Ok("') + _civ(tz.to_utc_with(local, dises[k])) + '")'
                except e:
                    r = String('Err("') + _err(e) + '")'
                var ms: String
                try:
                    ms = String("Ok(") + String(tz.to_epoch_ms(local, dises[k])) + ")"
                except e:
                    ms = String('Err("') + _err(e) + '")'
                print(String("    ") + dnames[k] + ": utc=" + r + " ms=" + ms)
    var bad = CivilDateTime(2026, 2, 30, 0, 0, 0, 0, 0)
    try:
        _ = IanaTimeZone.UTC().map_local(bad)
        print("bad: Ok")
    except e:
        print(String('bad: Err("') + e.message() + '")')
    var tz = IanaTimeZone.parse("Asia/Kolkata")
    var same = tz == IanaTimeZone.parse("Asia/Kolkata")
    print(String("display: ") + tz.as_str() + String(' IanaTimeZone("') + tz.as_str() + String('") eq=') + String("true" if same else "false"))
    var lt = tz.to_local_time(1768478400000)
    print(
        String("local_time: ") + String(lt.year) + " " + String(lt.month) + " " + String(lt.day) + " "
        + String(lt.hour) + " " + String(lt.minute) + " " + String(lt.second) + " " + String(lt.offset)
    )
