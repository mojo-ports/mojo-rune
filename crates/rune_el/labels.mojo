# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-el/src/labels.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
#
# The words Rune itself puts on screen: a text field's menu, selectable text's Copy, the Windows
# caption buttons, the macOS menu bar's standard items, find bar and fold readouts. They are English
# until the app names them in its own language (`Labels.set_labels`), and `Labels.set_locale` says
# which language that is.
#
# Deviations:
# - `Label<'a>` owns its text (`String` payloads) instead of borrowing `&str`.
# - The app's namer is a `def(Label) thin` function pointer. Mojo has no capturing closures to store,
#   so a namer cannot keep state of its own; it reads what it needs from `Label` alone.
# - Upstream keeps the namer, locale and direction in process-wide `RwLock`/atomic statics, and its
#   test lock guards them. Here they live in a `Labels` value the app holds (one per process, the
#   same way the rest of the port runs single-threaded). The epoch counter is kept per `Labels`.
# - `Copy`, `Eq` and `Hash` derives are not ported (no call site compares or hashes a `Label`).
"""The words Rune puts on screen (`Label`, `english`) and the app's names for them (`Labels`)."""

from rune_text_types.tt_direction import Direction


union Label(Copyable, ImplicitlyCopyable):
    """Something Rune names on screen.

    Cases with a payload carry what the English text needs: a `String` for an app or dictionary name,
    an `Int` count or line number, or `Optional[String]` for a search field's optional name.
    """

    case Cut()
    case Copy()
    case Paste()
    case SelectAll()
    case Undo()
    case Redo()
    # A misspelled word's item that adds the word to the user's dictionary.
    case LearnSpelling()
    # Shown, disabled, in place of the suggestions when the checker has none.
    case NoGuesses()
    # The field menu's checkbox for the app's spellcheck setting.
    case Spellcheck()
    # The field menu's submenu of dictionaries.
    case SpellcheckLanguages()
    # A dictionary in that submenu, by its language tag (`en-US`).
    case Language(String)
    # A top-level menu of the native menu bar, by the name its items give.
    case Menu(String)
    # The Window menu's Minimize item (macOS) and the Windows custom-titlebar minimize button.
    case Minimize()
    # The Windows custom-titlebar caption button that maximizes a restored window.
    case Maximize()
    # The Windows custom-titlebar caption button that restores a maximized window.
    case Restore()
    # The Window menu's Zoom item (macOS).
    case Zoom()
    # The Window menu's Close item (macOS) and the Windows custom-titlebar close button.
    case Close()
    # The Window menu's Bring All to Front item (macOS).
    case BringAllToFront()
    # The Edit menu's system and text-substitution items (macOS).
    case StartDictation()
    case EmojiAndSymbols()
    # The Edit menu's Spelling and Grammar submenu title.
    case SpellingAndGrammar()
    # The Spelling and Grammar toggle item.
    case CheckSpellingWhileTyping()
    # The Edit menu's Substitutions submenu title.
    case Substitutions()
    # The Substitutions toggle items.
    case SmartQuotes()
    case SmartDashes()
    case TextReplacement()
    # The app menu's items; some carry the app's name.
    case About(String)
    case Services()
    case Hide(String)
    case HideOthers()
    case ShowAll()
    case Quit(String)
    # A Markdown block's marker before `n` lines nested past the container bound.
    case MoreNestedLines(Int)
    # A link's default context-menu items.
    case OpenLink()
    case CopyLink()
    # An opted-in image's context-menu items.
    case SaveImageAs()
    case CopyImage()
    case CopyImageAddress()
    # A keycap word longer than one character (`Ctrl`, `Page Up`, `F5`). Single characters and macOS
    # glyphs are not labels, so native key equivalents never pick up a translated word.
    case Key(String)
    # A text field's clear button.
    case Clear()
    # A tab strip's close button.
    case CloseTab()
    # Busy, attention, unread, failed and saved statuses in a tab strip or sidebar row.
    case Working()
    case NeedsAttention()
    case Unread()
    case Failed()
    case Saved()
    # An indeterminate spinner or loader.
    case Loading()
    # A search field's placeholder or accessible name, optionally naming what it searches.
    case Search(Optional[String])
    # Zoom controls.
    case ZoomIn()
    case ZoomOut()
    case ZoomToFit()
    # A drawn pop-up or context menu's accessible name.
    case ContextMenu()
    # A sortable item's assistive actions.
    case MoveUp()
    case MoveDown()
    # A find bar's match buttons and status readouts. `MatchCount(current, total)` is 1-based, or 0
    # when no match is active.
    case PreviousMatch()
    case NextMatch()
    case NoMatches()
    case MatchCount(Int, Int)
    # A code gutter fold button, for a 1-based line number.
    case ExpandFold(Int)
    case CollapseFold(Int)
    # The web hidden inputs' fallback accessible names.
    case TextInput()
    case PasswordInput()
    # A table column resize divider's accessible name and description.
    case ResizeColumn(String)
    case ResizeColumnHint()
    # A button or action that cancels a dialog, prompt, or in-progress operation.
    case Cancel()


comptime Namer = def(Label) thin -> Optional[String]


def english(item: Label) -> String:
    """Rune's English for `item`: what it reads when the app names nothing."""
    match item:
        case Label.Cut():
            return "Cut"
        case Label.Copy():
            return "Copy"
        case Label.Paste():
            return "Paste"
        case Label.SelectAll():
            return "Select All"
        case Label.Undo():
            return "Undo"
        case Label.Redo():
            return "Redo"
        case Label.LearnSpelling():
            return "Learn Spelling"
        case Label.NoGuesses():
            return "No Guesses Found"
        case Label.Spellcheck():
            return "Spellcheck"
        case Label.SpellcheckLanguages():
            return "Spellcheck Languages"
        case Label.Language(tag):
            # The field menu names a dictionary itself when the app doesn't.
            return tag
        case Label.Menu(name):
            return name
        case Label.Minimize():
            return "Minimize"
        case Label.Maximize():
            return "Maximize"
        case Label.Restore():
            return "Restore"
        case Label.Zoom():
            return "Zoom"
        case Label.Close():
            return "Close"
        case Label.BringAllToFront():
            return "Bring All to Front"
        case Label.StartDictation():
            return "Start Dictation…"
        case Label.EmojiAndSymbols():
            return "Emoji & Symbols"
        case Label.SpellingAndGrammar():
            return "Spelling and Grammar"
        case Label.CheckSpellingWhileTyping():
            return "Check Spelling While Typing"
        case Label.Substitutions():
            return "Substitutions"
        case Label.SmartQuotes():
            return "Smart Quotes"
        case Label.SmartDashes():
            return "Smart Dashes"
        case Label.TextReplacement():
            return "Text Replacement"
        case Label.About(app):
            return "About " + app
        case Label.Services():
            return "Services"
        case Label.Hide(app):
            return "Hide " + app
        case Label.HideOthers():
            return "Hide Others"
        case Label.ShowAll():
            return "Show All"
        case Label.Quit(app):
            return "Quit " + app
        case Label.MoreNestedLines(n):
            if n == 1:
                return "1 more nested line"
            return String(n) + " more nested lines"
        case Label.OpenLink():
            return "Open Link"
        case Label.CopyLink():
            return "Copy Link"
        case Label.SaveImageAs():
            return "Save Image As…"
        case Label.CopyImage():
            return "Copy Image"
        case Label.CopyImageAddress():
            return "Copy Image Address"
        case Label.Key(word):
            return word
        case Label.Clear():
            return "Clear"
        case Label.CloseTab():
            return "Close tab"
        case Label.Working():
            return "Working"
        case Label.NeedsAttention():
            return "Needs attention"
        case Label.Unread():
            return "Unread"
        case Label.Failed():
            return "Failed"
        case Label.Saved():
            return "Saved"
        case Label.Loading():
            return "Loading"
        case Label.Search(name):
            if name and name.value().byte_length() > 0:
                return "Search " + name.value()
            return "Search"
        case Label.ZoomIn():
            return "Zoom in"
        case Label.ZoomOut():
            return "Zoom out"
        case Label.ZoomToFit():
            return "Zoom to fit"
        case Label.ContextMenu():
            return "Context menu"
        case Label.MoveUp():
            return "Move up"
        case Label.MoveDown():
            return "Move down"
        case Label.PreviousMatch():
            return "Previous match"
        case Label.NextMatch():
            return "Next match"
        case Label.NoMatches():
            return "No matches"
        case Label.MatchCount(current, total):
            return String(current) + " of " + String(total)
        case Label.ExpandFold(line):
            return "Expand fold at line " + String(line)
        case Label.CollapseFold(line):
            return "Collapse fold at line " + String(line)
        case Label.TextInput():
            return "Text input"
        case Label.PasswordInput():
            return "Password input"
        case Label.ResizeColumn(column):
            return "Resize " + column
        case Label.ResizeColumnHint():
            return "Drag, or use Left and Right arrow keys; Enter fits or resets"
        case Label.Cancel():
            return "Cancel"


struct Labels(Movable):
    """The app's label namer, language and direction, and the epoch that counts namer changes.

    Upstream's process-wide statics (`set_labels`, `set_locale`, `set_direction`, `label`, `epoch`)
    are methods here: the app holds one `Labels` and passes it where a label is shown.
    """

    var names: Optional[Namer]
    var epoch: UInt64
    var locale_tag: Optional[String]
    var rtl: Bool

    def __init__(out self):
        self.names = None
        self.epoch = 0
        self.locale_tag = None
        self.rtl = False

    def set_labels(mut self, names: Namer):
        """Names Rune's own labels with `names`. A label `names` returns None for keeps its English."""
        self.names = Optional[Namer](names)
        self.epoch += 1

    def set_locale(mut self, tag: String):
        """The language the app's labels are in, as a BCP 47 tag (`de`, `zh-Hant`)."""
        self.locale_tag = Optional[String](tag)

    def locale(self) -> Optional[String]:
        """The app's language (`set_locale`), if it said."""
        return self.locale_tag

    def set_direction(mut self, direction: Direction):
        """The way the app's language reads. Only `Rtl` makes it right to left; `Ltr` and `Auto` do not."""
        self.rtl = direction == Direction.Rtl

    def is_rtl(self) -> Bool:
        """Whether the app's language reads right to left (`set_direction`)."""
        return self.rtl

    def named(self, item: Label) -> Optional[String]:
        """The app's name for `item`, if it gave one."""
        if self.names:
            var f = self.names.value()
            return f(item)
        return None

    def label(self, item: Label) -> String:
        """What `item` reads now: the app's name for it, else Rune's English."""
        var name = self.named(item)
        if name:
            return name.value()
        return english(item)

    def current_epoch(self) -> UInt64:
        """Counter bumped whenever `set_labels` replaces the namer."""
        return self.epoch
