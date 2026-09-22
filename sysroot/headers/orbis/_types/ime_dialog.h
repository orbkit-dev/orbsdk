// Copyright © 2026 Mikołaj Mikołajczyk
// SPDX-License-Identifier: MIT
/* Sony's IME Dialog takes UTF-16. The SDK's header spells it wchar_t, which is 32-bit here
 * (decision-15), so its text pointers were the wrong width and OrbisImeKeycode had another layout
 * than Sony's. The SDK's header is read with wchar_t meaning char16_t; nothing else changes. ORB-48.
 */
#ifndef _ORBSDK_IME_DIALOG_TYPES_H
#define _ORBSDK_IME_DIALOG_TYPES_H

/* <stdint.h> first, so it is not read under the macro below. The SDK's header also includes its
 * rtc.h, which has no include guard and no wchar_t, so it is left to the SDK's header. */
#include <stdint.h>
#ifndef __cplusplus
#include <uchar.h>
#endif

#pragma push_macro("wchar_t")
#undef wchar_t
#define wchar_t char16_t
#include_next <orbis/_types/ime_dialog.h>
#pragma pop_macro("wchar_t")

#endif /* _ORBSDK_IME_DIALOG_TYPES_H */
