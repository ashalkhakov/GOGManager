// GMLanguages: GOG's language names, in their own languages as
// gameDetails gives them, and in English as GOGManager shows them; and the
// languages and audio formats an extra's name gives (GOG gives extras no
// language: their names say it, as "manual (PL)", "(HU, PL)", "(Win/DE)",
// "Making Of - ENG", "Spellbook DE", "Language Patch - Polish" or
// "Russian localization (Fargus)").
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// In English if known, else as GOG names it.
FOUNDATION_EXPORT NSString *GMLanguageInEnglish(NSString *gog);
// Inno Setup's name of it, as /LANG takes it, or nil if unknown.
FOUNDATION_EXPORT NSString *_Nullable GMLanguageInno(NSString *gog);
// Whether an installed game's language, as its registration names it
// (Inno's name, and a code such as en-US), is GOG's language gog. The
// code decides when there is one: exactly, or by its first part when only
// one language has it ("de-AT" is German; "es" could be either Spanish).
FOUNDATION_EXPORT BOOL GMLanguageMatches(NSString *gog, NSString *_Nullable inno, NSString *_Nullable code);
// Without its variant: "Chinese (Simplified)" is Chinese.
FOUNDATION_EXPORT NSString *GMLanguageBase(NSString *english);
// English names, as GMLanguageBase gives them, at most 8.
FOUNDATION_EXPORT NSArray<NSString *> *GMExtraLanguages(NSString *name);

typedef NS_OPTIONS(NSUInteger, GMAudio) {
    GMAudioMP3 = 1 << 0,
    GMAudioFLAC = 1 << 1,
    GMAudioWAV = 1 << 2,
    GMAudioOGG = 1 << 3,
};
FOUNDATION_EXPORT GMAudio GMAudioFormats(NSString *s);

NS_ASSUME_NONNULL_END
