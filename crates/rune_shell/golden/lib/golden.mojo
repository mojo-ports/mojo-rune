# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-shell/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Golden driver for rune_shell lib: prints the same cases and record format as
golden/lib/rust/main.rs (login_item.rs, message_dialog.rs and open_url.rs encode_outside_host, non-macOS
branches). Diff the two outputs. Run it with pixi run mojo run --Werror --fp-mode contract=off -I crates.
Headless is True throughout, matching the Rust driver's RUNE_LOGIN_ITEM=memory and GOLDEN_HEADLESS.
"""
from rune_shell.login_item.mod import (
    LoginItemMemory,
    LoginItemOptions,
    LoginItemStatus,
    disable_with,
    enable_with,
    memory_key,
    open_settings,
    set_enabled_with,
    status_name,
    status_with,
    validate_app_id,
    validate_arg,
    validate_display_name,
    validate_explicit,
    validate_macos_agent_plist,
)
from rune_shell.message_dialog.mod import (
    MessageButton,
    MessageButtonRole,
    MessageDialog,
    MessageKind,
    combined_body,
    message_button,
    message_button_cancel,
    message_button_default,
    message_button_destructive,
    message_dialog_is_supported,
    message_dialog_show,
    message_dialog_try_show,
    message_result_clicked,
)
from rune_shell.open_url.mod import encode_outside_host
from rune_shell.lib import login_item_status, set_login_item


def _cp_str(cp: UInt32) -> String:
    var out = String()
    out.append(Codepoint(unsafe_unchecked_codepoint=cp))
    return out


def _cp(s: String) -> String:
    # Decodes the control tokens of the case table, as the Rust driver's cp().
    var out = s.replace("<NUL>", _cp_str(0))
    out = out.replace("<TAB>", _cp_str(9))
    out = out.replace("<LF>", _cp_str(10))
    out = out.replace("<CR>", _cp_str(13))
    out = out.replace("<DEL>", _cp_str(127))
    out = out.replace("<C1>", _cp_str(0x85))
    return out


def _esc(s: String) -> String:
    return s.replace(_cp_str(0), "\\0").replace("\n", "\\n")


def _b(x: Bool) -> String:
    if x:
        return "true"
    return "false"


def _idx(o: Optional[Int]) -> String:
    if o:
        return String(o.value())
    return "<none>"


def _role_name(r: MessageButtonRole) -> String:
    match r:
        case MessageButtonRole.Normal:
            return "Normal"
        case MessageButtonRole.Default:
            return "Default"
        case MessageButtonRole.Cancel:
            return "Cancel"
        case MessageButtonRole.Destructive:
            return "Destructive"


def _kind_name(k: MessageKind) -> String:
    match k:
        case MessageKind.Info:
            return "Info"
        case MessageKind.Warning:
            return "Warning"
        case MessageKind.Error:
            return "Error"


def _dialog_record(name: String, d: MessageDialog) -> String:
    var labels = String()
    var first = True
    for b in d.effective_buttons():
        if not first:
            labels += ","
        first = False
        labels += b.label + ":" + _role_name(b.role)
    var detail = String("<none>")
    if d.detail:
        detail = d.detail.value()
    return (
        "dialog|" + name + "|kind=" + _kind_name(d.kind) + "|title=" + d.title_text()
        + "|msg=" + d.message_text() + "|detail=" + detail + "|buttons=" + labels
        + "|default=" + _idx(d.default_button_index())
        + "|cancel=" + _idx(d.cancel_button_index())
    )


def _ok_id(v: String) -> String:
    return "Ok:" + _esc(v)


def _try_app_id(raw: String) -> String:
    try:
        return _ok_id(validate_app_id(_cp(raw)))
    except e:
        return "Err:" + String(e)


def _try_display(raw: String) -> String:
    try:
        return _ok_id(validate_display_name(_cp(raw)))
    except e:
        return "Err:" + String(e)


def _try_arg(raw: String) -> String:
    try:
        return _ok_id(validate_arg(_cp(raw)))
    except e:
        return "Err:" + String(e)


def _try_plist(raw: String) -> String:
    try:
        return _ok_id(validate_macos_agent_plist(_cp(raw)))
    except e:
        return "Err:" + String(e)


def _explicit(o: LoginItemOptions) -> String:
    try:
        validate_explicit(o)
        return "Ok"
    except e:
        return "Err:" + String(e)


def _status_res(r: LoginItemStatus) -> String:
    return status_name(r)


def _enable_res(o: LoginItemOptions, mut m: LoginItemMemory) -> String:
    try:
        return "Ok:" + status_name(enable_with(o, True, m, None))
    except e:
        return "Err:" + String(e)


def _disable_res(o: LoginItemOptions, mut m: LoginItemMemory) -> String:
    try:
        return "Ok:" + status_name(disable_with(o, True, m, None))
    except e:
        return "Err:" + String(e)


def _set_res(enabled: Bool, o: LoginItemOptions, mut m: LoginItemMemory) -> String:
    try:
        return "Ok:" + status_name(set_enabled_with(enabled, o, True, m, None))
    except e:
        return "Err:" + String(e)


def _status(o: LoginItemOptions, mut m: LoginItemMemory) -> String:
    return _status_res(status_with(o, True, m, None))


def main() raises:
    # validate_app_id
    var app_ids = [
        "com.example.notes", "", " a", "a ", ".hidden", "a..b", "a/b", "a\\b", "a<TAB>b",
        "ok<DEL>", "ok<C1>x", "ü-app", "a<LF>", "<NUL>",
    ]
    for input in app_ids:
        print("app_id|" + input + "|" + _try_app_id(input))
    var displays = ["Notes", "", "  ", "Bad<NUL>name", "Tab<TAB>", "ü"]
    for input in displays:
        print("display|" + input + "|" + _try_display(input))
    var args = ["--hidden", "a<LF>b", "a<CR>", "ok", "<NUL>", "a<TAB>b"]
    for input in args:
        print("arg|" + input + "|" + _try_arg(input))
    var plists = [
        "com.example.job.plist", "job.plist", ".plist", "job", "a/b.plist", "x:y.plist",
        "x..y.plist", " a.plist", "a.plist ", "a\\b.plist", "a<NUL>.plist", "<TAB>a.plist",
    ]
    for input in plists:
        print("plist|" + input + "|" + _try_plist(input))

    # validate_explicit over whole option sets
    var empty = LoginItemOptions()
    print("explicit|empty|" + _explicit(empty))
    print("explicit|app_a/b|" + _explicit(LoginItemOptions().app_id_set("a/b")))
    print("explicit|display_empty|" + _explicit(LoginItemOptions().display_name_set("")))
    print("explicit|arg_lf|" + _explicit(LoginItemOptions().arg("a\nb")))
    print("explicit|plist_bad|" + _explicit(LoginItemOptions().macos_agent_plist_set("job")))
    var all_good = (
        LoginItemOptions()
        .app_id_set("com.example.a")
        .display_name_set("A")
        .arg("--hidden")
        .macos_agent_plist_set("job.plist")
    )
    print("explicit|all_good|" + _explicit(all_good))

    # Headless memory backend, in the order the Rust driver runs it.
    var mem = LoginItemMemory()
    var default_opts = LoginItemOptions()
    print("status_default|" + _status(default_opts, mem))
    print("enable|" + _enable_res(default_opts, mem))
    print("status_after_enable|" + _status(default_opts, mem))
    print("disable|" + _disable_res(default_opts, mem))
    var a = LoginItemOptions().app_id_set("com.example.a")
    var b = LoginItemOptions().app_id_set("com.example.b")
    print("enable_a|" + _enable_res(a, mem))
    print("status_a|" + _status(a, mem))
    print("status_b|" + _status(b, mem))
    var bad = LoginItemOptions().app_id_set("a/b")
    print("enable_bad|" + _enable_res(bad, mem))
    print("status_bad|" + _status(bad, mem))
    var plist = LoginItemOptions().macos_agent_plist_set("job.plist")
    print("enable_plist|" + _enable_res(plist, mem))
    print("status_plist|" + _status(plist, mem))
    print("status_default_after_plist|" + _status(default_opts, mem))
    var keyed = LoginItemOptions().app_id_set("a").macos_agent_plist_set("job.plist")
    print("memory_key_a_plist|" + _esc(memory_key(keyed, None)))
    print("memory_key_default|" + _esc(memory_key(LoginItemOptions(), None)))
    print("set_false|" + _set_res(False, default_opts, mem))
    print("set_true|" + _set_res(True, default_opts, mem))
    print("disable_plist|" + _disable_res(plist, mem))
    print("status_plist_after|" + _status(plist, mem))
    try:
        open_settings(True)
        print("open_settings|Ok")
    except e:
        print("open_settings|Err:" + String(e))
    var lf = LoginItemOptions().arg("a\nb")
    print("enable_lf|" + _enable_res(lf, mem))
    print("status_lf|" + _status(lf, mem))
    var empty_name = LoginItemOptions().app_id_set("com.example.a").display_name_set("")
    print("enable_empty_name|" + _enable_res(empty_name, mem))

    # MessageDialog builders and button resolution
    var d1 = MessageDialog("hi", MessageKind.Info)
    print(_dialog_record("info_plain", d1))
    var d2 = MessageDialog("careful", MessageKind.Warning).title_set("Confirm").detail_set("more")
    print(_dialog_record("warning_detail", d2))
    var d3 = MessageDialog("boom", MessageKind.Error).detail_set("")
    print(_dialog_record("error_empty_detail", d3))
    var d4 = (
        MessageDialog("x", MessageKind.Info)
        .button_add(message_button("Save"))
        .button_add(message_button_destructive("Delete"))
        .button_add(message_button_cancel("Cancel"))
    )
    print(_dialog_record("normal_destructive_cancel", d4))
    var d5 = (
        MessageDialog("q", MessageKind.Info)
        .button_add(message_button_destructive("Quit"))
        .button_add(message_button_cancel("Cancel"))
    )
    print(_dialog_record("destructive_cancel", d5))
    var d6 = (
        MessageDialog("q", MessageKind.Info)
        .button_add(message_button_destructive("Quit"))
        .button_add(message_button_default("Keep"))
    )
    print(_dialog_record("destructive_default", d6))
    var d7 = MessageDialog("q", MessageKind.Info).button_add(message_button_destructive("Quit"))
    print(_dialog_record("destructive_only", d7))
    var d8 = MessageDialog("q", MessageKind.Info).ok_cancel("OK", "Cancel")
    print(_dialog_record("ok_cancel", d8))
    var d9 = MessageDialog("q", MessageKind.Info).button_add(message_button("Plain"))
    print(_dialog_record("from_str", d9))
    var d10 = MessageDialog("", MessageKind.Info).detail_set("d")
    print(_dialog_record("empty_message_detail", d10))
    var d11 = (
        MessageDialog("hi", MessageKind.Info)
        .kind_set(MessageKind.Error)
        .message_set("changed")
    )
    print(_dialog_record("kind_message_set", d11))

    # combined_body
    var body_msg = ["m", "m", "", "", "m", ""]
    var body_has_detail = [False, True, True, False, True, True]
    var body_detail = ["", "d", "d", "", "", ""]
    for i in range(len(body_msg)):
        var det: Optional[String] = None
        var det_text = String("N")
        if body_has_detail[i]:
            det = Optional[String](body_detail[i])
            det_text = "S(" + body_detail[i] + ")"
        print("body|" + body_msg[i] + "|" + det_text + "|" + _esc(combined_body(body_msg[i], det)))

    # Native show and support, headless
    var d = MessageDialog("hi", MessageKind.Info)
    print("is_supported|" + _b(message_dialog_is_supported(True)))
    var r = message_dialog_try_show(d, True)
    if message_result_clicked(r):
        print("try_show|Clicked")
    else:
        print("try_show|Unsupported")
    print("show|None")

    # encode_outside_host
    var encode_cases = [
        "https://example.com/a",
        "https://bücher.de/ä?q=ü",
        "http://user:pä@ex.com:8080/ö#ü",
        "mailto:jöhn@ex.com",
        "ftp://x/ä",
        "ünïcode",
        "https://ex.com",
        "https://ä",
        "https://pä@host?x=ö",
        "https://h:ä/",
        "https://a%C3%A4/ä",
    ]
    for input in encode_cases:
        print("encode|" + input + "|" + encode_outside_host(input))
