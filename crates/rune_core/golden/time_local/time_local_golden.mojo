from rune_core.time.local import LocalTime


def emit(label: String, epoch_ms: Int, offset: Int):
    var t = LocalTime.at_offset(epoch_ms, offset)
    print(label, t.year, t.month, t.day, t.hour, t.minute, t.second, t.offset)


def main():
    emit("epoch", 0, 0)
    emit("leap_rollover", 1709249445000, 7200)
    emit("pre_epoch", -1000, 0)
    emit("far_negative", -62167219201000, -18000)
    emit("far_positive", 253402300799999, 32400)
