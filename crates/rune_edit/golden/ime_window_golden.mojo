# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-edit/src/ime.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Print bounded IME windows for a deterministic Rust parity sweep."""

from rune_edit.ime import ImeText, ime_text_window


def emit(case_id: Int, query: Int, window: Optional[ImeText]):
    if window:
        ref w = window.value()
        var record = String(case_id) + " " + String(query) + " " + String(w.start)
        record += " " + String(w.selection_start) + " " + String(w.selection_end)
        for byte in w.text.as_bytes():
            record += " " + String(Int(byte))
        print(record)
    else:
        print(String(case_id) + " " + String(query) + " none")


def main():
    var docs: List[String] = [
        String("line123456\n") * 1200,
        String("😀aé日\r\n") * 6000,
        String("x") * 9000,
        "head\n" + String("A") * 2400 + "😀" + String("B") * 2600 + "\r\n" + String("C") * 2500 + "tail",
    ]
    var positions: List[Int] = [0, 1, 2, 3, 7, 11, 23, 511, 1024, 2047, 4095, 4096, 5000, 8999, 11999, 71999]
    var budgets: List[Int] = [0, 1, 2, 3, 8, 64, 512, 4096]
    for case_id in range(len(docs)):
        var doc = docs[case_id]
        for budget_id in range(len(budgets)):
            var max_bytes = budgets[budget_id]
            var previous: Optional[Int] = None
            for query in range(len(positions)):
                var anchor = min(positions[(query + budget_id) % len(positions)], doc.byte_length())
                var focus = min(anchor + ((query * 313) % 5000), doc.byte_length())
                var window = ime_text_window(doc, anchor, focus, previous, max_bytes)
                emit(case_id, query, window)
                if window:
                    previous = Optional[Int](window.value().start)
