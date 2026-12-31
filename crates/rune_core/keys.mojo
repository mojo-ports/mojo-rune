# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-core/src/keys.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Key events as the shell hands them to handlers and the focused field.

Rust `char` is a Unicode scalar held as `Int` here. The host platform (`cfg!(target_os)`) is
`KeyPlatform.current()` / `host_is_apple()`; the browser (wasm) branch is not ported.
"""
from std.sys.info import CompilationTarget
from rune_core.strutil import eq_ignore_ascii_case, trim

comptime PRIMARY: UInt8 = 1
comptime CTRL: UInt8 = 2
comptime ALT: UInt8 = 4
comptime SHIFT: UInt8 = 8
comptime SUPER: UInt8 = 16
comptime HYPER: UInt8 = 32


def host_is_apple() -> Bool:
    """`cfg!(any(target_os = "macos", target_os = "ios"))` for this build."""
    return CompilationTarget.is_macos()


enum KeyPlatform(Copyable, ImplicitlyCopyable, Equatable):
    """The platform whose keyboard conventions a chord resolves and draws with."""
    case Mac
    case Windows
    case Linux

    @staticmethod
    def current() -> KeyPlatform:
        if host_is_apple():
            return KeyPlatform.Mac
        return KeyPlatform.Linux  # Windows hosts are not a Mojo 1.3 target

    @staticmethod
    def from_browser_platform(
        user_agent_data_platform: Optional[String], navigator_platform: Optional[String]
    ) -> KeyPlatform:
        """Resolves a browser's `navigator.userAgentData.platform` (preferred) and
        `navigator.platform` (fallback)."""
        var raw = String("")
        var picked = False
        if user_agent_data_platform:
            var t = trim(user_agent_data_platform.value())
            if t.byte_length() > 0 and not eq_ignore_ascii_case(t, "unknown"):
                raw = t
                picked = True
        if not picked and navigator_platform:
            var t = trim(navigator_platform.value())
            if t.byte_length() > 0:
                raw = t
        var prefixes: List[String] = ["mac", "iphone", "ipad", "ipod", "ios"]
        for i in range(len(prefixes)):
            if _prefix_ci(raw, prefixes[i]):
                return KeyPlatform.Mac
        if _prefix_ci(raw, "win"):
            return KeyPlatform.Windows
        return KeyPlatform.Linux

    def mac(self) -> Bool:
        return self == KeyPlatform.Mac


def _prefix_ci(s: String, p: String) -> Bool:
    var sb = s.as_bytes()
    var pb = p.as_bytes()
    if len(sb) < len(pb):
        return False
    for i in range(len(pb)):
        var a = sb[i]
        var b = pb[i]
        if a >= 65 and a <= 90:
            a += 32
        if b >= 65 and b <= 90:
            b += 32
        if a != b:
            return False
    return True


@fieldwise_init
struct Mods(Copyable, ImplicitlyCopyable, Equatable):
    """The modifiers held with a key."""
    var shift: Bool
    var cmd: Bool
    var alt: Bool
    var ctrl: Bool
    var logo: Bool

    def __init__(out self):
        self.shift = False
        self.cmd = False
        self.alt = False
        self.ctrl = False
        self.logo = False

    def __eq__(self, o: Mods) -> Bool:
        return (
            self.shift == o.shift
            and self.cmd == o.cmd
            and self.alt == o.alt
            and self.ctrl == o.ctrl
            and self.logo == o.logo
        )

    def __ne__(self, o: Mods) -> Bool:
        return not (self == o)

    @staticmethod
    def NONE() -> Mods:
        return Mods()

    @staticmethod
    def SHIFT() -> Mods:
        return Mods(True, False, False, False, False)

    @staticmethod
    def CMD() -> Mods:
        return Mods(False, True, False, False, False)

    @staticmethod
    def ALT() -> Mods:
        return Mods(False, False, True, False, False)

    @staticmethod
    def CTRL() -> Mods:
        return Mods(False, False, False, True, False)

    @staticmethod
    def LOGO() -> Mods:
        return Mods(False, False, False, False, True)

    def union(self, other: Mods) -> Mods:
        return Mods(
            self.shift or other.shift,
            self.cmd or other.cmd,
            self.alt or other.alt,
            self.ctrl or other.ctrl,
            self.logo or other.logo,
        )

    def __or__(self, other: Mods) -> Mods:
        return self.union(other)

    def __ior__(mut self, other: Mods):
        self = self.union(other)

    def is_empty(self) -> Bool:
        return not (self.shift or self.cmd or self.alt or self.ctrl or self.logo)

    def primary(self) -> Bool:
        return self.cmd


@fieldwise_init
struct KeyModifierState(Copyable, ImplicitlyCopyable, Equatable):
    """Extended modifier and lock key state (kept apart from `Mods` so locks never disturb chords)."""
    var bits: UInt16

    comptime CAPS_LOCK: UInt16 = 1 << 0
    comptime NUM_LOCK: UInt16 = 1 << 1
    comptime SCROLL_LOCK: UInt16 = 1 << 2
    comptime ALT_GRAPH: UInt16 = 1 << 3
    comptime HYPER: UInt16 = 1 << 4
    comptime XKB_META: UInt16 = 1 << 5

    def __init__(out self):
        self.bits = 0

    def __eq__(self, o: KeyModifierState) -> Bool:
        return self.bits == o.bits

    def __ne__(self, o: KeyModifierState) -> Bool:
        return self.bits != o.bits

    def _set_bit(self, mask: UInt16, active: Bool) -> KeyModifierState:
        if active:
            return KeyModifierState(self.bits | mask)
        return KeyModifierState(self.bits & ~mask)

    def caps_lock(self) -> Bool:
        return (self.bits & Self.CAPS_LOCK) != 0

    def num_lock(self) -> Bool:
        return (self.bits & Self.NUM_LOCK) != 0

    def scroll_lock(self) -> Bool:
        return (self.bits & Self.SCROLL_LOCK) != 0

    def alt_graph(self) -> Bool:
        return (self.bits & Self.ALT_GRAPH) != 0

    def hyper(self) -> Bool:
        return (self.bits & Self.HYPER) != 0

    def xkb_meta(self) -> Bool:
        return (self.bits & Self.XKB_META) != 0

    def with_caps_lock(self, active: Bool) -> KeyModifierState:
        return self._set_bit(Self.CAPS_LOCK, active)

    def with_num_lock(self, active: Bool) -> KeyModifierState:
        return self._set_bit(Self.NUM_LOCK, active)

    def with_scroll_lock(self, active: Bool) -> KeyModifierState:
        return self._set_bit(Self.SCROLL_LOCK, active)

    def with_alt_graph(self, active: Bool) -> KeyModifierState:
        return self._set_bit(Self.ALT_GRAPH, active)

    def with_hyper(self, active: Bool) -> KeyModifierState:
        return self._set_bit(Self.HYPER, active)

    def with_xkb_meta(self, active: Bool) -> KeyModifierState:
        return self._set_bit(Self.XKB_META, active)

    def is_empty(self) -> Bool:
        return self.bits == 0


def fold(bits: UInt8, platform: KeyPlatform) -> UInt8:
    """`bits` with the modifiers that are one key on `platform` merged."""
    var same = SUPER if platform.mac() else CTRL
    if (bits & same) != 0:
        return (bits & ~same) | PRIMARY
    return bits


def held(m: Mods, platform: KeyPlatform) -> UInt8:
    """The keys `m` says are held, as chord bits for `platform` (non-web host)."""
    var bare = m.cmd and not m.ctrl and not m.logo
    var ctrl: Bool
    var logo: Bool
    if bare:
        ctrl = m.ctrl
        logo = m.logo
    elif host_is_apple():
        ctrl = m.ctrl
        logo = m.logo or m.cmd
    else:
        ctrl = m.ctrl or m.cmd
        logo = m.logo
    var ctrl_bit = CTRL if platform.mac() else PRIMARY
    var logo_bit = PRIMARY if platform.mac() else SUPER
    var bits: UInt8 = 0
    if bare:
        bits |= PRIMARY
    if ctrl:
        bits |= ctrl_bit
    if logo:
        bits |= logo_bit
    if m.alt:
        bits |= ALT
    if m.shift:
        bits |= SHIFT
    return bits


def primary_alone_on(m: Mods, platform: KeyPlatform) -> Bool:
    var h = held(m, platform) & ~SHIFT
    return h == 0 or h == PRIMARY


def primary_alone(m: Mods) -> Bool:
    return primary_alone_on(m, KeyPlatform.current())


enum MediaKey(Copyable, ImplicitlyCopyable, Equatable):
    """A hardware media transport key carried by `Key.Media`."""
    case PlayPause
    case Play
    case Pause
    case Next
    case Previous
    case Stop
    case FastForward
    case Rewind


enum KeySide(Copyable, ImplicitlyCopyable, Equatable):
    case Left
    case Right


enum Modifier(Copyable, ImplicitlyCopyable, Equatable):
    """A modifier key, by side."""
    case ShiftLeft
    case ShiftRight
    case ControlLeft
    case ControlRight
    case AltLeft
    case AltRight
    case SuperLeft
    case SuperRight
    case Fn
    case AltGraph
    case HyperLeft
    case HyperRight
    case MetaLeft
    case MetaRight

    def side(self) -> Optional[KeySide]:
        match self:
            case Modifier.ShiftLeft | Modifier.ControlLeft | Modifier.AltLeft | Modifier.SuperLeft | Modifier.HyperLeft | Modifier.MetaLeft:
                return Optional[KeySide](KeySide.Left)
            case Modifier.ShiftRight | Modifier.ControlRight | Modifier.AltRight | Modifier.SuperRight | Modifier.HyperRight | Modifier.MetaRight:
                return Optional[KeySide](KeySide.Right)
            case Modifier.Fn | Modifier.AltGraph:
                return Optional[KeySide]()


union Key(Copyable):
    """A logical key."""
    case Text(String)
    case Enter()
    case Backspace()
    case Delete()
    case Left()
    case Right()
    case Up()
    case Down()
    case Home()
    case End()
    case PageUp()
    case PageDown()
    case Insert()
    case PrintScreen()
    case CapsLock()
    case NumLock()
    case ScrollLock()
    case ModeChange()
    case GroupNext()
    case Pause()
    case Escape()
    case Tab()
    case Command(Int)  # a Unicode scalar
    case Function(UInt8)
    case ContextMenu()
    case Modifier(Modifier, Bool)  # modifier, pressed
    case Media(MediaKey)
    case BrowserBack()
    case BrowserForward()


def ascii_lower(c: Int) -> Int:
    if c >= 65 and c <= 90:
        return c + 32
    return c


def is_control(c: Int) -> Bool:
    return c < 32 or (c >= 127 and c < 160)


def single_char(s: String) -> Optional[Int]:
    """The only code point of `s`, if it has exactly one."""
    var first = Optional[Int]()
    var n = 0
    for cp in s.codepoints():
        n += 1
        if n == 1:
            first = Optional[Int](Int(cp.to_u32()))
    if n == 1:
        return first
    return Optional[Int]()


struct KeyEvent(Copyable):
    var key: Key
    var mods: Mods

    def __init__(out self, var key: Key, mods: Mods):
        self.key = key^
        self.mods = mods

    @staticmethod
    def from_key(var key: Key) -> KeyEvent:
        """The key pressed with no modifiers (`From<Key>`)."""
        return KeyEvent(key^, Mods())

    def is_command(self, c_in: Int) -> Bool:
        var c = ascii_lower(c_in)
        match self.key:
            case Key.Command(k):
                return k == c
            case Key.Text(t):
                return c == 32 and t == " " and self.mods.cmd
            case _:
                return False

    def is_command_chord(self) -> Bool:
        return self.is_command_chord_on(KeyPlatform.current())

    def is_command_chord_on(self, platform: KeyPlatform) -> Bool:
        match self.key:
            case Key.Text(_):
                pass
            case _:
                return False
        var h = held(self.mods, platform)
        if platform.mac():
            return (h & (PRIMARY | CTRL)) != 0
        return ((h & PRIMARY) != 0) != ((h & ALT) != 0)

    def edit_command(self) -> Optional[Int]:
        return self.edit_command_on(KeyPlatform.current())

    def edit_command_on(self, platform: KeyPlatform) -> Optional[Int]:
        match self.key:
            case Key.Command(c):
                if primary_alone_on(self.mods, platform) and (c == 122 or not self.mods.shift):
                    return Optional[Int](c)
                return Optional[Int]()
            case Key.Text(s):
                if (held(self.mods, platform) & ~SHIFT) != PRIMARY:
                    return Optional[Int]()
                var one = single_char(s)
                if not one:
                    return Optional[Int]()
                var c = ascii_lower(one.value())
                if c == 32 or is_control(c):
                    return Optional[Int]()
                if c == 122 or not self.mods.shift:
                    return Optional[Int](c)
                return Optional[Int]()
            case Key.Insert():
                if platform.mac():
                    return Optional[Int]()
                var h = held(self.mods, platform)
                if h == SHIFT:
                    return Optional[Int](118)  # 'v'
                if h == PRIMARY:
                    return Optional[Int](99)  # 'c'
                return Optional[Int]()
            case Key.Delete():
                # Shift+Delete cuts off macOS; no other modifier may be held.
                if not platform.mac() and held(self.mods, platform) == SHIFT:
                    return Optional[Int](120)  # 'x'
                return Optional[Int]()
            case _:
                return Optional[Int]()

    def is_window_menu_chord(self) -> Bool:
        return self.is_window_menu_chord_on(KeyPlatform.current())

    def is_window_menu_chord_on(self, platform: KeyPlatform) -> Bool:
        var m = self.mods
        if platform.mac():
            return False
        match self.key:
            case Key.Text(t):
                return t == " " and m.alt and not m.ctrl and not m.cmd and not m.logo
            case _:
                return False

    def control_binding(self) -> Optional[Int]:
        return self.control_binding_on(KeyPlatform.current())

    def control_binding_on(self, platform: KeyPlatform) -> Optional[Int]:
        if not platform.mac() or (held(self.mods, platform) & ~SHIFT) != CTRL:
            return Optional[Int]()
        var c: Int
        match self.key:
            case Key.Text(s):
                var one = single_char(s)
                if not one:
                    return Optional[Int]()
                c = ascii_lower(one.value())
            case Key.Command(k):
                c = ascii_lower(k)
            case _:
                return Optional[Int]()
        # a b e f p n d h k
        if c == 97 or c == 98 or c == 101 or c == 102 or c == 112 or c == 110 or c == 100 or c == 104 or c == 107:
            return Optional[Int](c)
        return Optional[Int]()
