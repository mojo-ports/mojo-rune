# Ported from Rune (https://github.com/anomalyco/rune), crates/rune-objc/src/lib.rs
# Copyright (c) 2026 Anomaly, MIT License. See /LICENSE.
"""Crate root: the upstream `pub use` list, so `from rune_objc.lib import Retained, NSString, ...` works.

Framework modules are imported directly (`rune_objc.app_kit.mod`, `rune_objc.metal.mod`, ...).
Deviations: Mojo has no macros, so `msg_send!` / `msg_send_super!` are `send` / `send_v` /
`send_super` (`runtime/dispatch.mojo`), `class!` is `require_class` (`sel.mojo`), `sel!` is `sel`,
and `autoreleasepool(|| ..)` is `with AutoreleasePool():`. Upstream re-exports without a Mojo
counterpart: `Block`, `BlockClass`, `BlockDescriptor`, `BlockFn`, `BlockHeader`, `IntoBlock`, `autoreleasepool`, `Method`, `Receiver`.
"""

from rune_objc.block import (ConcreteBlock, RcBlock)
from rune_objc.cf.mod import (CfRef)
from rune_objc.cf.objects import (CFAttributedString, CFError, CFSet, CFURL)
from rune_objc.cf.string import (CFString, NSString)
from rune_objc.cf.sys import (CFAllocatorContext, CFHashCode, CFIndex, CFNumberType, CFOptionFlags, CFRange, CFRunLoopRunResult, CFType, CFTypeID, CFURLPathStyle, UniChar)
from rune_objc.cf.values import (CFArray, CFBoolean, CFData, CFDictionary, CFNumber, CFRunLoop)
from rune_objc.class_builder import (ClassBuilder, ivar_offset, ivar_ptr_mut, register_once)
from rune_objc.retained import (Retained, Weak)
from rune_objc.runtime.mod import (AnyObject, BOOL, CGAffineTransform, CGFloat, CGPoint, CGRect, CGSize, Class, Id, Imp, Ivar, NIL, NO, NSInteger, NSPoint, NSRange, NSRect, NSSize, NSUInteger, ObjcObject, Protocol, RefType, Sel, YES, from_objc_bool, objc_bool, objc_super)
from rune_objc.sel import (lookup_class, register_sel)
from rune_objc.runtime.dispatch import send, send_super, send_super_v, send_v
from rune_objc.sel import require_class
from rune_objc.retained import AutoreleasePool
