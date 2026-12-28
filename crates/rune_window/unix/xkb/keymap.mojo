# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-window/src/unix/xkb/keymap.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""XKB keymap wrapper (buffer and Wayland fd compile) and keysym-to-key mapping.

Slice 2 of part 127.6 (2026-12-28). Deviations from Rust:
- `XkbKeymap` holds its libxkbcommon handle in an ArcPointer. `Clone` is an explicit `clone()`.
- `key_get_syms_by_level` returns an owned `List[Keysym]`, not a borrowed slice.
- The integer `keymap.as_ptr()` is `keymap` (an `Int` address); `as_raw_ptr()` returns it.
- `from_fd` reads with `pread` only and closes the fd (Rust `File::from(fd)`). The upstream
  `mmap(PROT_READ, MAP_PRIVATE)` fallback for non-readable fds (ESPIPE, EINVAL, ...) is deferred:
  it needs the mmap and errno FFI, and the first Wayland compositors send regular files.
- `from_x11_keymap` and `core_keyboard_id` are deferred to the x11 slice (feature `x11`).
- Upstream `KeymapLoadError` is folded into `Optional` returns.
"""

from std.ffi import external_call
from std.memory import ArcPointer
from rune_window.keyboard import Key, KeyLocation, NativeKey
from rune_window.named_key import NamedKey
from rune_unix.err import EINTR, EINVAL, EPERM, IS_MACOS, errno
from rune_window.unix.xkb.mod import Keycode, Keysym, XkbContext
from rune_xkb import keysyms as ks
from rune_xkb.ffi import XkbCommon
from rune_xkb.types import (
    XKB_KEYMAP_COMPILE_NO_FLAGS,
    XKB_KEYMAP_FORMAT_TEXT_V1,
    XKB_LED_INVALID,
    XKB_MOD_INVALID,
)

comptime MAX_KEYMAP_BYTES: Int = 16 * 1024 * 1024


def c_string(text: String) -> List[UInt8]:
    """NUL-terminated copy of `text` (the Rust `CString` argument)."""
    var out = List[UInt8]()
    for b in text.as_bytes():
        out.append(b)
    out.append(0)
    return out^


def _has_nul(text: String) -> Bool:
    for b in text.as_bytes():
        if b == 0:
            return True
    return False


struct XkbKeymap(Movable):
    """Owned `xkb_keymap` handle. libxkbcommon refcounts are non-atomic: use it on one thread."""

    var core: ArcPointer[XkbCommon]
    var keymap: Int

    def __init__(out self, var core: ArcPointer[XkbCommon], keymap: Int):
        self.core = core^
        self.keymap = keymap

    @staticmethod
    def new_from_str(context: XkbContext, text: String) -> Optional[XkbKeymap]:
        """Compiles an XKB keymap from UTF-8 text (`XKB_KEYMAP_FORMAT_TEXT_V1`), cut at the first NUL."""
        var n = len(text.as_bytes())
        for i in range(n):
            if text.as_bytes()[i] == 0:
                n = i
                break
        var raw = context.core[].keymap_new_from_buffer(
            context.context,
            Int(text.unsafe_ptr()),
            n,
            XKB_KEYMAP_FORMAT_TEXT_V1,
            XKB_KEYMAP_COMPILE_NO_FLAGS,
        )
        if raw == 0:
            return None
        return XkbKeymap(context.core.copy(), raw)

    @staticmethod
    def new_default(context: XkbContext) -> Optional[XkbKeymap]:
        """Compiles the default RMLVO keymap (`names = NULL`), honouring the `XKB_DEFAULT_*` env vars."""
        var raw = context.core[].keymap_new_from_names(
            context.context, 0, XKB_KEYMAP_COMPILE_NO_FLAGS
        )
        if raw == 0:
            return None
        return XkbKeymap(context.core.copy(), raw)

    @staticmethod
    def from_fd(context: XkbContext, fd: Int32, size: Int) -> Optional[XkbKeymap]:
        """Reads `size` bytes of a Wayland `wl_keyboard.keymap` fd at offset 0 with `pread`, then
        compiles them. Takes ownership of `fd` and closes it."""
        if size == 0 or size > MAX_KEYMAP_BYTES:
            _ = external_call["close", Int32](fd)
            return None
        var buf = List[UInt8](length=size, fill=0)
        var done = 0
        while done < size:
            var got = external_call["pread", Int](
                fd, Int(buf.unsafe_ptr()) + done, size - done, Int64(done)
            )
            if got <= 0:
                break
            done += got
        _ = external_call["close", Int32](fd)
        if done != size:
            return None
        var n = size
        for i in range(size):
            if buf[i] == 0:
                n = i
                break
        var raw = context.core[].keymap_new_from_buffer(
            context.context,
            Int(buf.unsafe_ptr()),
            n,
            XKB_KEYMAP_FORMAT_TEXT_V1,
            XKB_KEYMAP_COMPILE_NO_FLAGS,
        )
        if raw == 0:
            return None
        return XkbKeymap(context.core.copy(), raw)

    def mod_get_index(self, name: String) -> UInt32:
        """Returns the modifier index for `name`, or XKB_MOD_INVALID when absent or invalid."""
        if _has_nul(name):
            return XKB_MOD_INVALID
        var cname = c_string(name)
        return self.core[].keymap_mod_get_index(self.keymap, Int(cname.unsafe_ptr()))

    def led_get_index(self, name: String) -> UInt32:
        """Returns the LED index for `name`, or XKB_LED_INVALID when absent."""
        if _has_nul(name):
            return XKB_LED_INVALID
        var cname = c_string(name)
        return self.core[].keymap_led_get_index(self.keymap, Int(cname.unsafe_ptr()))

    def key_get_syms_by_level(self, key: Keycode, layout: UInt32, level: UInt32) -> List[Keysym]:
        """Returns the keysyms bound to (key, layout, level). libxkbcommon writes a pointer to a
        keymap-owned array; the values are copied out."""
        var slot = List[Int](length=1, fill=0)
        var count = self.core[].lib.call["xkb_keymap_key_get_syms_by_level", Int32](
            self.keymap, key.raw(), layout, level, Int(slot.unsafe_ptr())
        )
        var out = List[Keysym]()
        if count <= 0 or slot[0] == 0:
            return out^
        var base = Pointer[UInt32, MutAnyOrigin](unsafe_from_address=slot[0])
        for i in range(Int(count)):
            out.append(Keysym((base + i)[]))
        return out^

    def num_layouts(self) -> UInt32:
        """Returns the number of layouts (groups) defined in this keymap."""
        return self.core[].keymap_num_layouts(self.keymap)

    def key_repeats(self, key: Keycode) -> Bool:
        """Returns whether `key` should repeat when held."""
        return self.core[].keymap_key_repeats(self.keymap, key.raw()) != 0

    def as_raw_ptr(self) -> Int:
        """Returns the underlying `xkb_keymap` address."""
        return self.keymap

    def first_keysym_by_level(self, layout: UInt32, keycode: UInt32) -> UInt32:
        var syms = self.key_get_syms_by_level(Keycode(keycode), layout, 0)
        if len(syms) == 0:
            return 0
        return syms[0].raw()

    def clone(self) -> XkbKeymap:
        """Returns another handle to the same keymap (`xkb_keymap_ref`)."""
        var raw = self.core[].keymap_ref(self.keymap)
        return XkbKeymap(self.core.copy(), raw)

    def __deinit__(deinit self):
        self.core[].keymap_unref(self.keymap)


comptime ESPIPE: Int32 = 29
comptime EACCES: Int32 = 13
comptime ENOMEM: Int32 = 12
comptime ENOSYS: Int32 = 78 if IS_MACOS else 38
comptime EOPNOTSUPP: Int32 = 102 if IS_MACOS else 95
comptime KEYMAP_EOF: Int32 = -1  # short read (io::ErrorKind::UnexpectedEof)


def should_fallback_to_mmap(errno_value: Int32) -> Bool:
    """True for the errnos where upstream retries with mmap (`should_fallback_to_mmap`).

    The Rust function takes an `io::Error`; here a plain errno is passed, and 0 stands for an
    error without an OS code (such as UnexpectedEof), which never falls back.
    """
    return (
        errno_value == ESPIPE
        or errno_value == EINVAL
        or errno_value == EOPNOTSUPP
        or errno_value == ENOSYS
        or errno_value == EACCES
        or errno_value == EPERM
    )


def read_keymap_fd_at(fd: Int32, mut buf: List[UInt8], offset: Int) -> Int32:
    """Reads `len(buf)` bytes of a keymap fd at `offset` with `pread` (the fd offset is not moved).

    Returns 0 on success, `KEYMAP_EOF` on a short read, or the errno of the failed `pread`.
    The upstream mmap fallback is deferred (see the module docstring).
    """
    var done = 0
    var total = len(buf)
    while done < total:
        var got = external_call["pread", Int](
            fd, Int(buf.unsafe_ptr()) + done, total - done, Int64(offset + done)
        )
        if got < 0:
            var e = errno()
            if e == EINTR:
                continue
            return e
        if got == 0:
            return KEYMAP_EOF
        done += got
    return 0


def keysym_to_key(keysym: UInt32) -> Key:
    """Maps an XKB keysym to a logical `Key`, including `Meta_L`/`Meta_R -> NamedKey.Meta`."""
    match keysym:
        case ks.BackSpace:
            return Key.Named(NamedKey.Backspace)
        case ks.Tab | ks.KP_Tab | ks.ISO_Left_Tab:
            return Key.Named(NamedKey.Tab)
        case ks.Clear:
            return Key.Named(NamedKey.Clear)
        case ks.Return | ks.KP_Enter | ks.ISO_Enter | ks._3270_Enter:
            return Key.Named(NamedKey.Enter)
        case ks.Pause | ks.Break:
            return Key.Named(NamedKey.Pause)
        case ks.Scroll_Lock:
            return Key.Named(NamedKey.ScrollLock)
        case ks.Sys_Req | ks.Print | ks._3270_PrintScreen:
            return Key.Named(NamedKey.PrintScreen)
        case ks.Escape:
            return Key.Named(NamedKey.Escape)
        case ks.Delete | ks.KP_Delete:
            return Key.Named(NamedKey.Delete)
        case ks.Multi_key:
            return Key.Named(NamedKey.Compose)
        case ks.Codeinput:
            return Key.Named(NamedKey.CodeInput)
        case ks.SingleCandidate:
            return Key.Named(NamedKey.SingleCandidate)
        case ks.MultipleCandidate:
            return Key.Named(NamedKey.AllCandidates)
        case ks.PreviousCandidate:
            return Key.Named(NamedKey.PreviousCandidate)
        case ks.Kanji:
            return Key.Named(NamedKey.KanjiMode)
        case ks.Muhenkan:
            return Key.Named(NamedKey.NonConvert)
        case ks.Henkan_Mode:
            return Key.Named(NamedKey.Convert)
        case ks.Romaji:
            return Key.Named(NamedKey.Romaji)
        case ks.Hiragana:
            return Key.Named(NamedKey.Hiragana)
        case ks.Hiragana_Katakana:
            return Key.Named(NamedKey.HiraganaKatakana)
        case ks.Zenkaku:
            return Key.Named(NamedKey.Zenkaku)
        case ks.Hankaku:
            return Key.Named(NamedKey.Hankaku)
        case ks.Zenkaku_Hankaku:
            return Key.Named(NamedKey.ZenkakuHankaku)
        case ks.Kana_Lock | ks.Kana_Shift:
            return Key.Named(NamedKey.KanaMode)
        case ks.Eisu_Shift | ks.Eisu_toggle:
            return Key.Named(NamedKey.Alphanumeric)
        case ks.Home | ks.KP_Home:
            return Key.Named(NamedKey.Home)
        case ks.Left | ks.KP_Left:
            return Key.Named(NamedKey.ArrowLeft)
        case ks.Up | ks.KP_Up:
            return Key.Named(NamedKey.ArrowUp)
        case ks.Right | ks.KP_Right:
            return Key.Named(NamedKey.ArrowRight)
        case ks.Down | ks.KP_Down:
            return Key.Named(NamedKey.ArrowDown)
        case ks.Page_Up | ks.KP_Page_Up:
            return Key.Named(NamedKey.PageUp)
        case ks.Page_Down | ks.KP_Page_Down:
            return Key.Named(NamedKey.PageDown)
        case ks.End | ks.KP_End:
            return Key.Named(NamedKey.End)
        case ks.Select:
            return Key.Named(NamedKey.Select)
        case ks.Execute:
            return Key.Named(NamedKey.Execute)
        case ks.Insert | ks.KP_Insert:
            return Key.Named(NamedKey.Insert)
        case ks.Undo:
            return Key.Named(NamedKey.Undo)
        case ks.Redo:
            return Key.Named(NamedKey.Redo)
        case ks.Menu:
            return Key.Named(NamedKey.ContextMenu)
        case ks.Find:
            return Key.Named(NamedKey.Find)
        case ks.Cancel:
            return Key.Named(NamedKey.Cancel)
        case ks.Help:
            return Key.Named(NamedKey.Help)
        case ks.Mode_switch:
            return Key.Named(NamedKey.ModeChange)
        case ks.Num_Lock:
            return Key.Named(NamedKey.NumLock)
        case ks.F1 | ks.KP_F1:
            return Key.Named(NamedKey.F1)
        case ks.F2 | ks.KP_F2:
            return Key.Named(NamedKey.F2)
        case ks.F3 | ks.KP_F3:
            return Key.Named(NamedKey.F3)
        case ks.F4 | ks.KP_F4:
            return Key.Named(NamedKey.F4)
        case ks.F5:
            return Key.Named(NamedKey.F5)
        case ks.F6:
            return Key.Named(NamedKey.F6)
        case ks.F7:
            return Key.Named(NamedKey.F7)
        case ks.F8:
            return Key.Named(NamedKey.F8)
        case ks.F9:
            return Key.Named(NamedKey.F9)
        case ks.F10:
            return Key.Named(NamedKey.F10)
        case ks.F11:
            return Key.Named(NamedKey.F11)
        case ks.F12:
            return Key.Named(NamedKey.F12)
        case ks.F13:
            return Key.Named(NamedKey.F13)
        case ks.F14:
            return Key.Named(NamedKey.F14)
        case ks.F15:
            return Key.Named(NamedKey.F15)
        case ks.F16:
            return Key.Named(NamedKey.F16)
        case ks.F17:
            return Key.Named(NamedKey.F17)
        case ks.F18:
            return Key.Named(NamedKey.F18)
        case ks.F19:
            return Key.Named(NamedKey.F19)
        case ks.F20:
            return Key.Named(NamedKey.F20)
        case ks.F21:
            return Key.Named(NamedKey.F21)
        case ks.F22:
            return Key.Named(NamedKey.F22)
        case ks.F23:
            return Key.Named(NamedKey.F23)
        case ks.F24:
            return Key.Named(NamedKey.F24)
        case ks.F25:
            return Key.Named(NamedKey.F25)
        case ks.F26:
            return Key.Named(NamedKey.F26)
        case ks.F27:
            return Key.Named(NamedKey.F27)
        case ks.F28:
            return Key.Named(NamedKey.F28)
        case ks.F29:
            return Key.Named(NamedKey.F29)
        case ks.F30:
            return Key.Named(NamedKey.F30)
        case ks.F31:
            return Key.Named(NamedKey.F31)
        case ks.F32:
            return Key.Named(NamedKey.F32)
        case ks.F33:
            return Key.Named(NamedKey.F33)
        case ks.F34:
            return Key.Named(NamedKey.F34)
        case ks.F35:
            return Key.Named(NamedKey.F35)
        case ks.Shift_L | ks.Shift_R:
            return Key.Named(NamedKey.Shift)
        case ks.Control_L | ks.Control_R:
            return Key.Named(NamedKey.Control)
        case ks.Caps_Lock:
            return Key.Named(NamedKey.CapsLock)
        case ks.Meta_L | ks.Meta_R:
            return Key.Named(NamedKey.Meta)
        case ks.Alt_L | ks.Alt_R:
            return Key.Named(NamedKey.Alt)
        case ks.Super_L | ks.Super_R:
            return Key.Named(NamedKey.Super)
        case ks.Hyper_L | ks.Hyper_R:
            return Key.Named(NamedKey.Hyper)
        case ks.ISO_Level3_Shift | ks.ISO_Level3_Latch | ks.ISO_Level3_Lock:
            return Key.Named(NamedKey.AltGraph)
        case ks.ISO_Next_Group:
            return Key.Named(NamedKey.GroupNext)
        case ks.ISO_Prev_Group:
            return Key.Named(NamedKey.GroupPrevious)
        case ks.ISO_First_Group:
            return Key.Named(NamedKey.GroupFirst)
        case ks.ISO_Last_Group:
            return Key.Named(NamedKey.GroupLast)
        case ks._3270_EraseEOF:
            return Key.Named(NamedKey.EraseEof)
        case ks._3270_Attn:
            return Key.Named(NamedKey.Attn)
        case ks._3270_Play:
            return Key.Named(NamedKey.Play)
        case ks._3270_ExSelect:
            return Key.Named(NamedKey.ExSel)
        case ks._3270_CursorSelect:
            return Key.Named(NamedKey.CrSel)
        case ks.space:
            return Key.Named(NamedKey.Space)
        case ks.XF86_MonBrightnessUp | ks.SUN_VideoRaiseBrightness:
            return Key.Named(NamedKey.BrightnessUp)
        case ks.XF86_MonBrightnessDown | ks.SUN_VideoLowerBrightness:
            return Key.Named(NamedKey.BrightnessDown)
        case ks.XF86_Standby | ks.XF86_Sleep | ks.XF86_Suspend:
            return Key.Named(NamedKey.Standby)
        case ks.XF86_AudioLowerVolume | ks.SUN_AudioLowerVolume:
            return Key.Named(NamedKey.AudioVolumeDown)
        case ks.XF86_AudioRaiseVolume | ks.SUN_AudioRaiseVolume:
            return Key.Named(NamedKey.AudioVolumeUp)
        case ks.XF86_AudioMute | ks.SUN_AudioMute:
            return Key.Named(NamedKey.AudioVolumeMute)
        case ks.XF86_AudioPlay:
            return Key.Named(NamedKey.MediaPlay)
        case ks.XF86_AudioStop:
            return Key.Named(NamedKey.MediaStop)
        case ks.XF86_AudioPause:
            return Key.Named(NamedKey.MediaPause)
        case ks.XF86_AudioPrev:
            return Key.Named(NamedKey.MediaTrackPrevious)
        case ks.XF86_AudioNext:
            return Key.Named(NamedKey.MediaTrackNext)
        case ks.XF86_AudioRecord:
            return Key.Named(NamedKey.MediaRecord)
        case ks.XF86_AudioRewind:
            return Key.Named(NamedKey.MediaRewind)
        case ks.XF86_AudioForward:
            return Key.Named(NamedKey.MediaFastForward)
        case ks.XF86_AudioRandomPlay:
            return Key.Named(NamedKey.RandomToggle)
        case ks.XF86_AudioCycleTrack:
            return Key.Named(NamedKey.MediaAudioTrack)
        case ks.XF86_HomePage:
            return Key.Named(NamedKey.BrowserHome)
        case ks.XF86_Mail:
            return Key.Named(NamedKey.LaunchMail)
        case ks.XF86_Search:
            return Key.Named(NamedKey.BrowserSearch)
        case ks.XF86_Calculator | ks.XF86_Calculater:
            return Key.Named(NamedKey.LaunchApplication2)
        case ks.XF86_Calendar:
            return Key.Named(NamedKey.LaunchCalendar)
        case ks.XF86_PowerDown | ks.XF86_PowerOff:
            return Key.Named(NamedKey.Power)
        case ks.XF86_Back:
            return Key.Named(NamedKey.BrowserBack)
        case ks.XF86_Forward:
            return Key.Named(NamedKey.BrowserForward)
        case ks.XF86_Refresh | ks.XF86_Reload:
            return Key.Named(NamedKey.BrowserRefresh)
        case ks.XF86_WakeUp:
            return Key.Named(NamedKey.WakeUp)
        case ks.XF86_Eject:
            return Key.Named(NamedKey.Eject)
        case ks.XF86_ScreenSaver:
            return Key.Named(NamedKey.LaunchScreenSaver)
        case ks.XF86_WWW:
            return Key.Named(NamedKey.LaunchWebBrowser)
        case ks.XF86_Favorites | ks.XF86_MySites:
            return Key.Named(NamedKey.BrowserFavorites)
        case ks.XF86_MyComputer:
            return Key.Named(NamedKey.LaunchApplication1)
        case ks.XF86_Close:
            return Key.Named(NamedKey.Close)
        case ks.XF86_Copy | ks.SUN_Copy:
            return Key.Named(NamedKey.Copy)
        case ks.XF86_Cut | ks.SUN_Cut:
            return Key.Named(NamedKey.Cut)
        case ks.XF86_Paste | ks.SUN_Paste:
            return Key.Named(NamedKey.Paste)
        case ks.XF86_Open | ks.SUN_Open:
            return Key.Named(NamedKey.Open)
        case ks.XF86_Excel:
            return Key.Named(NamedKey.LaunchSpreadsheet)
        case ks.XF86_LogOff:
            return Key.Named(NamedKey.LogOff)
        case ks.XF86_New:
            return Key.Named(NamedKey.New)
        case ks.XF86_Phone:
            return Key.Named(NamedKey.LaunchPhone)
        case ks.XF86_Reply:
            return Key.Named(NamedKey.MailReply)
        case ks.XF86_Save:
            return Key.Named(NamedKey.Save)
        case ks.XF86_Send:
            return Key.Named(NamedKey.MailSend)
        case ks.XF86_Spell:
            return Key.Named(NamedKey.SpellCheck)
        case ks.XF86_SplitScreen:
            return Key.Named(NamedKey.SplitScreenToggle)
        case ks.XF86_Video:
            return Key.Named(NamedKey.LaunchMediaPlayer)
        case ks.XF86_Word:
            return Key.Named(NamedKey.LaunchWordProcessor)
        case ks.XF86_ZoomIn:
            return Key.Named(NamedKey.ZoomIn)
        case ks.XF86_ZoomOut:
            return Key.Named(NamedKey.ZoomOut)
        case ks.XF86_WebCam:
            return Key.Named(NamedKey.LaunchWebCam)
        case ks.XF86_MailForward:
            return Key.Named(NamedKey.MailForward)
        case ks.XF86_Music:
            return Key.Named(NamedKey.LaunchMusicPlayer)
        case ks.XF86_Subtitle:
            return Key.Named(NamedKey.Subtitle)
        case ks.XF86_Hibernate:
            return Key.Named(NamedKey.Hibernate)
        case ks.XF86_Next_VMode:
            return Key.Named(NamedKey.VideoModeNext)
        case 0:
            return Key.Unidentified(NativeKey.Unidentified())
        case _:
            return Key.Unidentified(NativeKey.Xkb(keysym))


def keysym_location(keysym: UInt32) -> KeyLocation:
    """Maps an XKB keysym to its keyboard `KeyLocation`."""
    match keysym:
        case ks.Shift_L | ks.Control_L | ks.Meta_L | ks.Alt_L | ks.Super_L | ks.Hyper_L:
            return KeyLocation.Left
        case ks.Shift_R | ks.Control_R | ks.Meta_R | ks.Alt_R | ks.Super_R | ks.Hyper_R:
            return KeyLocation.Right
        case ks.KP_0 | ks.KP_1 | ks.KP_2 | ks.KP_3 | ks.KP_4 | ks.KP_5 | ks.KP_6 | ks.KP_7 | ks.KP_8 | ks.KP_9 | ks.KP_Space | ks.KP_Tab | ks.KP_Enter | ks.KP_F1 | ks.KP_F2 | ks.KP_F3 | ks.KP_F4 | ks.KP_Home | ks.KP_Left | ks.KP_Up | ks.KP_Right | ks.KP_Down | ks.KP_Page_Up | ks.KP_Page_Down | ks.KP_End | ks.KP_Begin | ks.KP_Insert | ks.KP_Delete | ks.KP_Equal | ks.KP_Multiply | ks.KP_Add | ks.KP_Separator | ks.KP_Subtract | ks.KP_Decimal | ks.KP_Divide:
            return KeyLocation.Numpad
        case _:
            return KeyLocation.Standard
