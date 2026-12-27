# Rust truth table from system_fonts/keyboard.rs::prefers_apple_ui_symbol.

def apple_ui_symbol_cases() -> List[Tuple[UInt32, Bool]]:
    return [
        (UInt32(0x2318), True),  # command
        (UInt32(0x21E7), True),  # shift
        (UInt32(0x2325), True),  # option
        (UInt32(0x2303), True),  # control
        (UInt32(0x23CE), True),  # return
        (UInt32(0x232B), True),  # delete backward
        (UInt32(0x2326), True),  # delete forward
        (UInt32(0x238B), True),  # escape
        (UInt32(0x21EA), True),  # caps lock
        (UInt32(0x2327), True),  # clear
        (UInt32(0x23CF), True),  # eject
        (UInt32(0x21A9), False), # return arrow
        (UInt32(0x21B5), False), # downwards arrow with corner leftwards
        (UInt32(0x21E5), False), # tab right
        (UInt32(0x21E4), False), # tab left
        (UInt32(0x21DE), False), # page up
        (UInt32(0x21DF), False), # page down
        (UInt32(0x0041), False), # Latin letter A
        (UInt32(0x1F600), False), # grinning face
    ]
