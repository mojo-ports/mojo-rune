from rune_core.handoff import ReadyReceipt, split_whitespace, write_json_str
from rune_core.task.mod import Tidy


def optional_u64(value: Optional[UInt64]) -> String:
    if value:
        return String(value.value())
    return "none"


def lower(value: Bool) -> String:
    return "true" if value else "false"


def main():
    var tidy = Tidy()
    print("idle", optional_u64(tidy.due(True)))
    tidy.on_work_with(0, 10, 100)
    print("first", tidy.due(True).value(), tidy.wait(0, True).value(), tidy.wait(10, True).value())
    _ = tidy.take_due(10, True)
    tidy.on_work_with(11, 10, 100)
    tidy.on_work_with(80, 10, 100)
    print("burst", tidy.due(True).value(), tidy.wait(100, True).value())
    print("take_due", lower(tidy.take_due(110, True)))
    tidy.on_work_with(200, 10, 100)
    print("before_exit", tidy.due(True).value())
    print("take_exit", lower(tidy.take_on_exit(True)))
    tidy.on_work_with(220, 10, 100)
    print("after_exit", tidy.due(True).value())

    var receipt = ReadyReceipt(43, String("café/雪\\台"), 124, String("0.1.0"))
    print("file", receipt.file_name())
    print("json", receipt.to_json(None))
    print("json_source", receipt.to_json(Optional[String](String("presented"))))
    print("escaped", write_json_str(String("café 雪\n\u0001")))
    var parts = split_whitespace(String("  café　雪   "))
    print("split", parts[0], parts[1])
