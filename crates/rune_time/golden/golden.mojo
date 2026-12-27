# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-time/src/civil.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_time.civil import CivilDateTime, civil_from_days, days_from_civil


def main() raises:
    var years: List[Int32] = [-2147483648, -400, -1, 0, 1, 1900, 1969, 1970, 2000, 2147483647]
    for year in years:
        var days = days_from_civil(year, 3, 1)
        var date = civil_from_days(days)
        print(days, date[0], date[1], date[2])
    var millis: List[Int] = [-86400001, -1001, -1000, -1, 0, 1, 1000]
    for ms in millis:
        var date = CivilDateTime.from_unix_millis(ms)
        print(date.to_unix_secs(), date.nanosecond)
