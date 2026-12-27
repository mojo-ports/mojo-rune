# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/edit/hints.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_text_types.tt_edit_stream_hash import TextHasher


def main():
    for text in ["", "x", "abc", "a" * 31, "b" * 32, "c" * 33,
                 "a fairly long edit string that crosses multiple blocks", "preedit 猫🙂"]:
        var bytes = text.as_bytes()
        for chunk in [1, 3, 7, 16, 31, 32, 33, 64]:
            var hasher = TextHasher.new()
            var at = 0
            while at < len(bytes):
                var end = min(at + chunk, len(bytes))
                hasher.update(bytes[at:end])
                at = end
            print(text.byte_length(), chunk, hasher.finish())
