# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shell/src/message_dialog.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Native modal message dialogs: severity, button roles, the builder, and default/cancel button
resolution.

Deviations (step 121.2): `MessageDialog` is built with free functions and consuming setters
(`var self -> MessageDialog`), since Mojo 1.3 has no closures or trait objects. `headless` is a
parameter, and the offscreen-dialog suppression (`crate::compose::offscreen_dialogs_suppressed`) is
not ported. The macOS live backend (`NSAlert`, via rune_objc) is ported in `_macos_show`. The
Windows `TaskDialogIndirect`/`MessageBoxW` and Linux `zenity`/`kdialog` backends are not in the
tree, so on those targets `show` and `is_supported` fall to the non-desktop branch: `Unsupported`
and False. `MessageResult` is a union; `Clicked` carries the 0-based index.
"""

from std.sys import CompilationTarget

from rune_objc.app_kit.app import NSApplication
from rune_objc.app_kit.dialogs import NSAlert
from rune_objc.app_kit.enums import NSAlertStyle
from rune_objc.cf.string import NSString
from rune_objc.foundation.system import NSThread
from rune_objc.retained import AutoreleasePool


comptime _NS_ALERT_FIRST_BUTTON_RETURN = 1000
"""`NSAlertFirstButtonReturn` (`1000` in AppKit's `NSAlert.h`)."""
comptime _NS_ALERT_STYLE_WARNING = 0
comptime _NS_ALERT_STYLE_INFORMATIONAL = 1
comptime _NS_ALERT_STYLE_CRITICAL = 2


enum MessageKind(Copyable, ImplicitlyCopyable):
    case Info
    case Warning
    case Error


enum MessageButtonRole(Copyable, ImplicitlyCopyable):
    case Normal
    case Default
    case Cancel
    case Destructive


@fieldwise_init
struct MessageButton(Copyable, Movable):
    var label: String
    var role: MessageButtonRole


def message_button(label: String) -> MessageButton:
    return MessageButton(label, MessageButtonRole.Normal)


def message_button_default(label: String) -> MessageButton:
    return MessageButton(label, MessageButtonRole.Default)


def message_button_cancel(label: String) -> MessageButton:
    return MessageButton(label, MessageButtonRole.Cancel)


def message_button_destructive(label: String) -> MessageButton:
    return MessageButton(label, MessageButtonRole.Destructive)


def _is_default(r: MessageButtonRole) -> Bool:
    match r:
        case MessageButtonRole.Default:
            return True
        case MessageButtonRole.Normal:
            return False
        case MessageButtonRole.Cancel:
            return False
        case MessageButtonRole.Destructive:
            return False


def _is_normal(r: MessageButtonRole) -> Bool:
    match r:
        case MessageButtonRole.Normal:
            return True
        case MessageButtonRole.Default:
            return False
        case MessageButtonRole.Cancel:
            return False
        case MessageButtonRole.Destructive:
            return False


def _is_cancel(r: MessageButtonRole) -> Bool:
    match r:
        case MessageButtonRole.Cancel:
            return True
        case MessageButtonRole.Normal:
            return False
        case MessageButtonRole.Default:
            return False
        case MessageButtonRole.Destructive:
            return False


union MessageResult(Copyable, ImplicitlyCopyable):
    case Clicked(Int)
    case Dismissed()
    case Unsupported()


def message_result_clicked(r: MessageResult) -> Optional[Int]:
    match r:
        case MessageResult.Clicked(index):
            return Optional[Int](index)
        case MessageResult.Dismissed():
            return None
        case MessageResult.Unsupported():
            return None


def message_result_is_supported(r: MessageResult) -> Bool:
    match r:
        case MessageResult.Clicked(_):
            return True
        case MessageResult.Dismissed():
            return True
        case MessageResult.Unsupported():
            return False


def message_result_is_dismissed(r: MessageResult) -> Bool:
    match r:
        case MessageResult.Dismissed():
            return True
        case MessageResult.Clicked(_):
            return False
        case MessageResult.Unsupported():
            return False


struct MessageDialog(Copyable, Movable):
    """Builder for a blocking, platform-native modal message dialog."""

    var title: String
    var message: String
    var detail: Optional[String]
    var kind: MessageKind
    var buttons: List[MessageButton]

    def __init__(out self, message: String, kind: MessageKind):
        self.title = String()
        self.message = message
        self.detail = None
        self.kind = kind
        self.buttons = List[MessageButton]()

    def title_set(var self, title: String) -> MessageDialog:
        self.title = title
        return self^

    def message_set(var self, message: String) -> MessageDialog:
        self.message = message
        return self^

    def detail_set(var self, detail: String) -> MessageDialog:
        if detail.byte_length() == 0:
            self.detail = None
        else:
            self.detail = Optional[String](detail)
        return self^

    def kind_set(var self, kind: MessageKind) -> MessageDialog:
        self.kind = kind
        return self^

    def button_add(var self, var button: MessageButton) -> MessageDialog:
        self.buttons.append(button^)
        return self^

    def ok_cancel(var self, ok_label: String, cancel_label: String) -> MessageDialog:
        self.buttons.append(message_button_default(ok_label))
        self.buttons.append(message_button_cancel(cancel_label))
        return self^

    def title_text(self) -> String:
        return self.title

    def message_text(self) -> String:
        return self.message

    def effective_buttons(self) -> List[MessageButton]:
        if len(self.buttons) == 0:
            var ok = List[MessageButton]()
            ok.append(message_button_default("OK"))
            return ok^
        return self.buttons.copy()

    def default_button_index(self) -> Optional[Int]:
        return resolve_default_button_index(self.effective_buttons())

    def cancel_button_index(self) -> Optional[Int]:
        return resolve_cancel_button_index(self.effective_buttons())


def resolve_default_button_index(buttons: List[MessageButton]) -> Optional[Int]:
    # 1. first Default, 2. else first Normal, 3. else first Cancel, 4. else 0.
    if len(buttons) == 0:
        return None
    for i in range(len(buttons)):
        if _is_default(buttons[i].role):
            return Optional[Int](i)
    for i in range(len(buttons)):
        if _is_normal(buttons[i].role):
            return Optional[Int](i)
    for i in range(len(buttons)):
        if _is_cancel(buttons[i].role):
            return Optional[Int](i)
    return Optional[Int](0)


def resolve_cancel_button_index(buttons: List[MessageButton]) -> Optional[Int]:
    for i in range(len(buttons)):
        if _is_cancel(buttons[i].role):
            return Optional[Int](i)
    return None


def combined_body(message: String, detail: Optional[String]) -> String:
    var has_detail = False
    var d = String()
    if detail:
        d = detail.value()
        has_detail = d.byte_length() > 0
    if message.byte_length() > 0 and has_detail:
        return message + "\n\n" + d
    if message.byte_length() > 0:
        return message
    if has_detail:
        return d
    return String()


def alert_style_raw(kind: MessageKind) -> Int:
    """Maps `MessageKind` to AppKit's raw `NSAlertStyle` value."""
    match kind:
        case MessageKind.Info:
            return _NS_ALERT_STYLE_INFORMATIONAL
        case MessageKind.Warning:
            return _NS_ALERT_STYLE_WARNING
        case MessageKind.Error:
            return _NS_ALERT_STYLE_CRITICAL


def map_modal_response(response: Int, button_count: Int) -> MessageResult:
    """Maps an `NSAlert.runModal` return code to a `MessageResult`. AppKit numbers the buttons
    from `NSAlertFirstButtonReturn` in the order they were added; any other code is Dismissed."""
    if response < _NS_ALERT_FIRST_BUTTON_RETURN:
        return MessageResult.Dismissed()
    var offset = response - _NS_ALERT_FIRST_BUTTON_RETURN
    if offset < button_count:
        return MessageResult.Clicked(offset)
    return MessageResult.Dismissed()


def button_key_equivalent(
    index: Int, default_idx: Optional[Int], cancel_idx: Optional[Int]
) -> Optional[String]:
    """The explicit `keyEquivalent` for button `index`, or None to leave AppKit's default.
    Return activates the default button; Escape activates the cancel button."""
    if default_idx and default_idx.value() == index:
        return Optional[String]("\r")
    if cancel_idx and cancel_idx.value() == index:
        var esc = String()
        esc.append(Codepoint(unsafe_unchecked_codepoint=UInt32(27)))
        return Optional[String](esc)
    if index == 0 and default_idx:
        return Optional[String]("")
    return None


def _primary_text(dialog: MessageDialog) -> String:
    # macOS alerts show no titlebar: the title stands in for the message when it is empty.
    if dialog.message.byte_length() > 0:
        return dialog.message
    return dialog.title


def _macos_show(dialog: MessageDialog) -> MessageResult:
    """The macOS backend: a modal `NSAlert` on the main thread (upstream `macos::live::show`)."""
    if not NSThread.is_main_thread():
        return MessageResult.Unsupported()
    with AutoreleasePool():
        # Make sure the shared application exists, so runModal works before any window does.
        _ = NSApplication.shared_application()
        var alert = NSAlert.new()
        alert[].set_alert_style(NSAlertStyle(UInt(alert_style_raw(dialog.kind))))
        alert[].set_message_text(NSString.from_str(_primary_text(dialog)))
        if dialog.detail:
            var informative = dialog.detail.value()
            if informative.byte_length() > 0:
                alert[].set_informative_text(NSString.from_str(informative))
        var buttons = dialog.effective_buttons()
        var default_idx = resolve_default_button_index(buttons)
        var cancel_idx = resolve_cancel_button_index(buttons)
        for i in range(len(buttons)):
            var button = alert[].add_button_with_title(NSString.from_str(buttons[i].label))
            var key = button_key_equivalent(i, default_idx, cancel_idx)
            if key:
                button[].set_key_equivalent(NSString.from_str(key.value()))
            if buttons[i].role == MessageButtonRole.Destructive:
                _ = button[].set_has_destructive_action(True)
        var response = alert[].run_modal()
        return map_modal_response(response, len(buttons))


def message_dialog_is_supported(headless: Bool) -> Bool:
    if headless:
        return False
    comptime if CompilationTarget.is_macos():
        return NSThread.is_main_thread()
    else:
        # Windows and Linux backends are not in the tree.
        return False


def message_dialog_try_show(dialog: MessageDialog, headless: Bool) -> MessageResult:
    if headless:
        return MessageResult.Unsupported()
    comptime if CompilationTarget.is_macos():
        return _macos_show(dialog)
    else:
        return MessageResult.Unsupported()


def message_dialog_show(dialog: MessageDialog, headless: Bool) -> Optional[Int]:
    return message_result_clicked(message_dialog_try_show(dialog, headless))
