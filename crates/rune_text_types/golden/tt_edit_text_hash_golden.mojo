# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-text-types/src/edit/hints.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
from rune_text_types.tt_edit_text_hash import edit_text_hash


def main():
    for text in ["", "a", "abc", "abcd", "1234567", "12345678", "a" * 15, "a" * 16,
                 "a" * 31, "a" * 32, "a" * 33, "a" * 63, "a" * 64, "a" * 65,
                 "préedit 🙂 text", "a fairly long edit hint body with a second block"]:
        print(text.byte_length(), edit_text_hash(text))
