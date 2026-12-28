# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-notify/src/model.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Port of model.rs (step 124.3): value types of the API.

Ported: `Urgency` (as `Int` codes, see URGENCY_*), `un_interruption_level`,
`DeliveredNotification`, `Action`, `Notification` with its builders, `Click` and `Identity`
with their builders, plus the user-info keys `ACTION`, `INPUT` and `TOKEN`.

Differences from the Rust source: `Vec<(String, String)>` is `List[Tuple[String, String]]`;
`Option<&str>` is `Optional[String]` (a copy, since Mojo 1.3 has no borrowed Option here);
`PathBuf` is `String`; builders take `var self` and return `Self`; fields are prefixed with
`_` because Mojo 1.3 does not allow a field and a method with the same name.
Not ported: `Click`'s `Default` derive is not needed (no caller uses it).
"""

from rune_notify.image import NotificationImage, Dur


comptime ACTION: String = "rune.action"
comptime INPUT: String = "rune.input."
comptime TOKEN: String = "rune.activation_token"

comptime URGENCY_LOW: Int = 0
comptime URGENCY_NORMAL: Int = 1
comptime URGENCY_TIME_SENSITIVE: Int = 2
comptime URGENCY_CRITICAL: Int = 3


def un_interruption_level(urgency: Int) -> Int:
    """Apple's `UNNotificationInterruptionLevel` for an urgency code (0 to 3)."""
    return urgency


struct DeliveredNotification(Copyable, Movable):
    """Metadata for a notification currently delivered in the system's notification center."""

    var id: String
    var group: Optional[String]
    var title: String

    def __init__(out self, var id: String, var group: Optional[String], var title: String):
        self.id = id^
        self.group = group^
        self.title = title^


struct Action(Copyable, Movable):
    """A button (`is_reply` False) or a text box with its send button (`is_reply` True)."""

    var is_reply: Bool
    var id: String
    var label: String
    var placeholder: String

    def __init__(out self, is_reply: Bool, var id: String, var label: String, var placeholder: String):
        self.is_reply = is_reply
        self.id = id^
        self.label = label^
        self.placeholder = placeholder^


struct Notification(Copyable, Movable):
    """One notification to post, built with `Notification(id, title)` and the builders below."""

    var _id: String
    var _title: String
    var _body: String
    var _info: List[Tuple[String, String]]
    var _actions: List[Action]
    var _sound: Bool
    var _group: Optional[String]
    var _urgency: Int
    var _avatar: Optional[NotificationImage]
    var _image: Optional[NotificationImage]
    var _expires_after: Optional[Dur]

    def __init__(out self, var id: String, var title: String):
        """Posting another notification with the same `id` replaces this one."""
        self._id = id^
        self._title = title^
        self._body = String()
        self._info = List[Tuple[String, String]]()
        self._actions = List[Action]()
        self._sound = False
        self._group = None
        self._urgency = URGENCY_NORMAL
        self._avatar = None
        self._image = None
        self._expires_after = None

    def body(var self, var body: String) -> Self:
        self._body = body^
        return self^

    def info(var self, var key: String, var value: String) -> Self:
        self._info.append((key^, value^))
        return self^

    def action(var self, var id: String, var label: String) -> Self:
        self._actions.append(Action(False, id^, label^, String()))
        return self^

    def reply(var self, var id: String, var placeholder: String, var label: String) -> Self:
        self._actions.append(Action(True, id^, label^, placeholder^))
        return self^

    def sound(var self, enabled: Bool) -> Self:
        self._sound = enabled
        return self^

    def group(var self, var group: String) -> Self:
        """An empty string clears the group."""
        if group.byte_length() == 0:
            self._group = None
        else:
            self._group = group^
        return self^

    def urgency(var self, urgency: Int) -> Self:
        self._urgency = urgency
        return self^

    def avatar(var self, var image: NotificationImage) -> Self:
        self._avatar = image^
        return self^

    def image(var self, var image: NotificationImage) -> Self:
        self._image = image^
        return self^

    def expires_after(var self, duration: Dur) -> Self:
        """A zero duration disables expiry in the platform layer."""
        self._expires_after = duration
        return self^


struct Identity(Copyable, Movable):
    """Who the app's notifications come from, built with `Identity(id, name)` and the builders."""

    var _id: String
    var _name: String
    var _icon: Optional[String]
    var _icon_name: Optional[String]
    var _scheme: Optional[String]

    def __init__(out self, var id: String, var name: String):
        self._id = id^
        self._name = name^
        self._icon = None
        self._icon_name = None
        self._scheme = None

    def icon(var self, var path: String) -> Self:
        self._icon = path^
        return self^

    def icon_name(var self, var name: String) -> Self:
        self._icon_name = name^
        return self^

    def activation(var self, var scheme: String) -> Self:
        self._scheme = scheme^
        return self^


struct Click(Copyable, Movable):
    """A click on one of the app's notifications, or on its default action."""

    var id: String
    var info: List[Tuple[String, String]]

    def __init__(out self, var id: String, var info: List[Tuple[String, String]]):
        self.id = id^
        self.info = info^

    def get(self, key: String) -> Optional[String]:
        """The user-info value posted under `key` (first match)."""
        for pair in self.info:
            if pair[0] == key:
                return pair[1]
        return None

    def action(self) -> Optional[String]:
        """The button clicked; None for a click on the notification itself."""
        return self.get(ACTION)

    def input(self, id: String) -> Optional[String]:
        """What was typed in text box `id`."""
        for pair in self.info:
            var k = pair[0].as_bytes()
            var p = INPUT.as_bytes()
            if len(k) >= len(p):
                var same = True
                for i in range(len(p)):
                    if k[i] != p[i]:
                        same = False
                        break
                if same and String(unsafe_from_utf8=Span(k[len(p):])) == id:
                    return pair[1]
        return None

    def activation_token(self) -> Optional[String]:
        """Linux: the XDG activation token sent with the click; None elsewhere."""
        return self.get(TOKEN)
