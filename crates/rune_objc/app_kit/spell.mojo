# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/app_kit/spell.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Mechanical port of upstream `app_kit/spell.rs` (enums, constants, externs, object types, methods).

Deviations: see `macros.mojo` (types, enums, `Option<&T>` as `Int`) and `runtime/mod.mojo`
(symbols by `dlsym`). Methods merged from other upstream files live with their type.
"""

from rune_objc.cf.string import (NSString)
from rune_objc.foundation.collections import (NSArray, NSDictionary)
from rune_objc.macros import (alloc, borrowed, maybe_borrowed, ns_str, opt_ns_str, owned)
from rune_objc.retained import (Retained)
from rune_objc.runtime.dispatch import (send, send_v)
from rune_objc.runtime.mod import (AnyObject, NSRange, ObjcObject)
from rune_objc.sel import (require_class)


@fieldwise_init
struct NSSpellChecker(ObjcObject):
    """Upstream `NSSpellChecker` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def shared_spell_checker() -> Retained[NSSpellChecker]:
        return borrowed[Self](send[Int](require_class("NSSpellChecker"), "sharedSpellChecker"), "+[NSSpellChecker sharedSpellChecker] returned NULL")

    def check_spelling_of_string(self, string: NSString, offset: Int) -> NSRange:
        return send[NSRange](self.ptr, "checkSpellingOfString:startingAt:", string.as_objc_ptr(), offset)

    def guesses_for_word_range(self, range: NSRange, string: NSString, language: Optional[NSString], tag: Int) -> Optional[Retained[NSArray]]:
        return maybe_borrowed[NSArray](send[Int](self.ptr, "guessesForWordRange:inString:language:inSpellDocumentWithTag:", range, string.as_objc_ptr(), opt_ns_str(language), tag))

    def learn_word(self, word: NSString):
        send_v(self.ptr, "learnWord:", word.as_objc_ptr())

    def request_checking_of_string(self, string: NSString, range: NSRange, checking_types: UInt64, options: Int, tag: Int, completion_handler: Int) -> Int:
        return send[Int](self.ptr, "requestCheckingOfString:range:types:options:inSpellDocumentWithTag:completionHandler:", string.as_objc_ptr(), range, checking_types, options, tag, completion_handler)

    @staticmethod
    def is_automatic_quote_substitution_enabled() -> Bool:
        return send[Bool](require_class("NSSpellChecker"), "isAutomaticQuoteSubstitutionEnabled")

    @staticmethod
    def is_automatic_dash_substitution_enabled() -> Bool:
        return send[Bool](require_class("NSSpellChecker"), "isAutomaticDashSubstitutionEnabled")

    @staticmethod
    def is_automatic_text_replacement_enabled() -> Bool:
        return send[Bool](require_class("NSSpellChecker"), "isAutomaticTextReplacementEnabled")

    @staticmethod
    def is_automatic_period_substitution_enabled() -> Bool:
        return send[Bool](require_class("NSSpellChecker"), "isAutomaticPeriodSubstitutionEnabled")

    def user_replacements_dictionary(self) -> Retained[NSDictionary]:
        return borrowed[NSDictionary](send[Int](self.ptr, "userReplacementsDictionary"), "NSSpellChecker.userReplacementsDictionary returned NULL")

    def user_quotes_array_for_language(self, language: NSString) -> Retained[NSArray]:
        return borrowed[NSArray](send[Int](self.ptr, "userQuotesArrayForLanguage:", language.as_objc_ptr()), "NSSpellChecker.userQuotesArrayForLanguage: returned NULL")


@fieldwise_init
struct NSAccessibilityCustomAction(ObjcObject):
    """Upstream `NSAccessibilityCustomAction` (derefs to `NSObject`: use `x.view[NSObject]()`)."""

    var ptr: Int

    def as_ptr(self) -> Int:
        return self.ptr

    @staticmethod
    def with_name_target_selector(name: NSString, target: AnyObject, selector: Int) -> Retained[NSAccessibilityCustomAction]:
        return owned[Self](send[Int](alloc("NSAccessibilityCustomAction"), "initWithName:target:selector:", name.as_objc_ptr(), target.as_ptr(), selector), "NSAccessibilityCustomAction.initWithName:target:selector: failed")

    def name(self) -> NSString:
        return ns_str(send[Int](self.ptr, "name"), "NSAccessibilityCustomAction.name returned NULL")

    def selector(self) -> Int:
        """The action selector (`SEL`), 0 for none (upstream `Option<Sel>`)."""
        return send[Int](self.ptr, "selector")

