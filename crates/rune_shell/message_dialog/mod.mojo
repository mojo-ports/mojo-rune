# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shell/src/message_dialog.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Native modal message dialogs: severity, button roles, the builder, and default/cancel button
resolution.

Deviations (step 121.2): `MessageDialog` is built with free functions and consuming setters
(`var self -> MessageDialog`), since Mojo 1.3 has no closures or trait objects. `headless` is a
parameter, and the offscreen-dialog suppression (`crate::compose::offscreen_dialogs_suppressed`) is
not ported. The live backends (macOS `NSAlert`, Windows `TaskDialogIndirect`/`MessageBoxW`, Linux
`zenity`/`kdialog`) are not in the tree, so `show` and `is_supported` fall to the non-desktop
branch: `Unsupported` and False. `MessageResult` is a union; `Clicked` carries the 0-based index.
"""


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


def message_dialog_is_supported(headless: Bool) -> Bool:
    if headless:
        return False
    # Live backends are not ported: the non-desktop branch reports False.
    return False


def message_dialog_try_show(dialog: MessageDialog, headless: Bool) -> MessageResult:
    if headless:
        return MessageResult.Unsupported()
    # Live backends are not ported: the non-desktop branch reports Unsupported.
    return MessageResult.Unsupported()


def message_dialog_show(dialog: MessageDialog, headless: Bool) -> Optional[Int]:
    return message_result_clicked(message_dialog_try_show(dialog, headless))
