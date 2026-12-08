// This is free and unencumbered software released into the public domain.

#import "GMLanguages.h"
#import "GMBase.h"

// Every name seen in a library of 513 games (2026-11), including GOG's
// Ukrainian, whose first letter is a Latin y: in English, the code GOG's
// installers register (lang_code), and Inno Setup's name (/LANG).
static NSArray<NSArray<NSString *> *> *GMLanguageRows(void)
{
    static NSArray *rows;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        rows = @[
            @[ @"English", @"English", @"en-US", @"english" ],
            @[ @"Deutsch", @"German", @"de-DE", @"german" ],
            @[ @"français", @"French", @"fr-FR", @"french" ],
            @[ @"español", @"Spanish", @"es-ES", @"spanish" ],
            @[ @"Español (AL)", @"Spanish (Latin America)", @"es-MX", @"latam" ],
            @[ @"italiano", @"Italian", @"it-IT", @"italian" ],
            @[ @"русский", @"Russian", @"ru-RU", @"russian" ],
            @[ @"polski", @"Polish", @"pl-PL", @"polish" ],
            @[ @"český", @"Czech", @"cs-CZ", @"czech" ],
            @[ @"中文(简体)", @"Chinese (Simplified)", @"zh-Hans", @"chinese" ],
            @[ @"中文(繁體)", @"Chinese (Traditional)", @"zh-Hant", @"chinesetraditional" ],
            @[ @"日本語", @"Japanese", @"ja-JP", @"japanese" ],
            @[ @"한국어", @"Korean", @"ko-KR", @"korean" ],
            @[ @"svenska", @"Swedish", @"sv-SE", @"swedish" ],
            @[ @"Português do Brasil", @"Portuguese (Brazil)", @"pt-BR", @"brazilian" ],
            @[ @"português", @"Portuguese", @"pt-PT", @"portuguese" ],
            @[ @"magyar", @"Hungarian", @"hu-HU", @"hungarian" ],
            @[ @"Dansk", @"Danish", @"da-DK", @"danish" ],
            @[ @"nederlands", @"Dutch", @"nl-NL", @"dutch" ],
            @[ @"suomi", @"Finnish", @"fi-FI", @"finnish" ],
            @[ @"Türkçe", @"Turkish", @"tr-TR", @"turkish" ],
            @[ @"norsk", @"Norwegian", @"nb-NO", @"norwegian" ],
            @[ @"yкраїнська", @"Ukrainian", @"uk-UA", @"ukrainian" ],
            @[ @"українська", @"Ukrainian", @"uk-UA", @"ukrainian" ],
            @[ @"العربية", @"Arabic", @"ar", @"arabic" ],
            @[ @"română", @"Romanian", @"ro-RO", @"romanian" ],
            @[ @"ไทย", @"Thai", @"th-TH", @"thai" ],
            @[ @"Ελληνικά", @"Greek", @"el-GR", @"greek" ],
            @[ @"български", @"Bulgarian", @"bg-BG", @"bulgarian" ],
            @[ @"עברית", @"Hebrew", @"he-IL", @"hebrew" ],
            @[ @"Tiếng Việt", @"Vietnamese", @"vi-VN", @"vietnamese" ],
            @[ @"slovenský", @"Slovak", @"sk-SK", @"slovak" ],
            @[ @"srpski", @"Serbian", @"sr-RS", @"serbian" ],
            @[ @"hrvatski", @"Croatian", @"hr-HR", @"croatian" ],
            @[ @"eesti", @"Estonian", @"et-EE", @"estonian" ],
            @[ @"latviešu", @"Latvian", @"lv-LV", @"latvian" ],
            @[ @"lietuvių", @"Lithuanian", @"lt-LT", @"lithuanian" ],
            @[ @"català", @"Catalan", @"ca-ES", @"catalan" ],
            @[ @"Bahasa Indonesia", @"Indonesian", @"id-ID", @"indonesian" ],
        ];
    });
    return rows;
}

static NSArray<NSString *> *_Nullable GMLanguageRow(NSString *gog)
{
    for (NSArray *row in GMLanguageRows())
        if ([row[0] isEqual:gog]) return row;
    return nil;
}

NSString *GMLanguageInEnglish(NSString *gog)
{
    return GMLanguageRow(gog)[1] ?: gog;
}

NSString *GMLanguageInno(NSString *gog)
{
    return GMLanguageRow(gog)[3];
}

BOOL GMLanguageMatches(NSString *gog, NSString *inno, NSString *code)
{
    NSArray *row = GMLanguageRow(gog);
    if (!row) return inno.length && GMEqualFold(gog, inno);
    if (!code.length) return inno.length && GMEqualFold(row[3], inno);
    if (GMEqualFold(row[2], code)) return YES;
    NSString *want = [code componentsSeparatedByString:@"-"][0];
    if (!GMEqualFold([row[2] componentsSeparatedByString:@"-"][0], want)) return NO;
    for (NSArray *o in GMLanguageRows())
        if (GMEqualFold([o[2] componentsSeparatedByString:@"-"][0], want) && ![o[1] isEqual:row[1]]) return NO;
    return YES;
}

NSString *GMLanguageBase(NSString *english)
{
    NSRange r = [english rangeOfString:@" ("];
    return r.location == NSNotFound ? english : [english substringToIndex:r.location];
}

// Codes of two or three letters count outside parentheses only in
// capitals, where "IT" or "ES" can't be an ordinary word.
static NSString *GMLanguageWord(NSString *w)
{
    static NSDictionary *words;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        NSArray *pairs = @[
            @"english", @"English", @"en", @"English", @"eng", @"English", @"german", @"German", @"deutsch", @"German", @"de", @"German",
            @"ger", @"German", @"deu", @"German", @"french", @"French", @"fr", @"French", @"fra", @"French", @"fre", @"French",
            @"spanish", @"Spanish", @"es", @"Spanish", @"spa", @"Spanish", @"esp", @"Spanish", @"italian", @"Italian", @"it", @"Italian",
            @"ita", @"Italian", @"russian", @"Russian", @"ru", @"Russian", @"rus", @"Russian", @"polish", @"Polish", @"polski", @"Polish",
            @"pl", @"Polish", @"pol", @"Polish", @"czech", @"Czech", @"cz", @"Czech", @"cs", @"Czech", @"cze", @"Czech",
            @"hungarian", @"Hungarian", @"hu", @"Hungarian", @"hun", @"Hungarian", @"chinese", @"Chinese", @"zh", @"Chinese",
            @"zhs", @"Chinese", @"zht", @"Chinese", @"cn", @"Chinese", @"japanese", @"Japanese", @"jp", @"Japanese", @"jpn", @"Japanese",
            @"korean", @"Korean", @"kr", @"Korean", @"kor", @"Korean", @"portuguese", @"Portuguese", @"pt", @"Portuguese",
            @"brazilian", @"Portuguese", @"turkish", @"Turkish", @"tr", @"Turkish", @"ukrainian", @"Ukrainian", @"ua", @"Ukrainian",
            @"ukr", @"Ukrainian", @"dutch", @"Dutch", @"swedish", @"Swedish", @"danish", @"Danish", @"finnish", @"Finnish",
            @"norwegian", @"Norwegian", @"greek", @"Greek", @"romanian", @"Romanian", @"arabic", @"Arabic",
        ];
        NSMutableDictionary *d = [NSMutableDictionary dictionary];
        for (NSUInteger i = 0; i < pairs.count; i += 2) d[pairs[i]] = pairs[i + 1];
        words = d;
    });
    return words[GMFold(w)];
}

static BOOL GMOneOf(NSString *w, NSArray<NSString *> *set)
{
    return [set containsObject:GMFold(w)];
}

static BOOL GMCapitals(NSString *w)
{
    for (NSUInteger i = 0; i < w.length; i++) {
        unichar c = [w characterAtIndex:i];
        if (c < 'A' || c > 'Z') return NO;
    }
    return YES;
}

static BOOL GMWordChar(unichar c)
{
    return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z') || (c >= '0' && c <= '9') || c >= 0x80;
}

/* Words, and whether a '-' came before each. */
static NSArray<NSArray *> *GMWords(NSString *s)
{
    NSMutableArray *r = [NSMutableArray array];
    NSUInteger i = 0, n = s.length;
    while (i < n) {
        BOOL dash = NO;
        for (; i < n && !GMWordChar([s characterAtIndex:i]); i++) dash |= [s characterAtIndex:i] == '-';
        NSUInteger beg = i;
        for (; i < n && GMWordChar([s characterAtIndex:i]); i++) {
        }
        if (i > beg) [r addObject:@[ [s substringWithRange:NSMakeRange(beg, i - beg)], @(dash) ]];
    }
    return r;
}

NSArray<NSString *> *GMExtraLanguages(NSString *name)
{
    static NSArray *quals, *nouns;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        quals = @[ @"and", @"win", @"windows", @"linux", @"mac", @"osx", @"macos", @"original", @"game", @"optional", @"legacy",
                   @"version", @"simplified", @"traditional", @"only", @"edition", @"language", @"languages" ];
        nouns = @[ @"localization", @"localisation", @"language", @"translation", @"patch", @"version", @"manual", @"voices", @"subtitles" ];
    });
    NSMutableOrderedSet *r = [NSMutableOrderedSet orderedSet];
    // Parenthesized lists: every word a language or a qualifier; after
    // "AKA" the rest is a title
    for (NSUInteger i = 0; i < name.length; i++) {
        if ([name characterAtIndex:i] != '(') continue;
        NSUInteger end = i + 1;
        while (end < name.length && [name characterAtIndex:end] != ')') end++;
        NSString *group = [name substringWithRange:NSMakeRange(i + 1, end - i - 1)];
        NSMutableOrderedSet *found = [NSMutableOrderedSet orderedSet];
        BOOL ok = YES;
        for (NSArray *w in GMWords(group)) {
            NSString *lang = GMLanguageWord(w[0]);
            if (lang) {
                [found addObject:lang];
            } else if (GMEqualFold(w[0], @"aka")) {
                break;
            } else if (!GMOneOf(w[0], quals)) {
                ok = NO;
                break;
            }
        }
        if (ok) [r unionOrderedSet:found];
        i = end;
    }
    // Words anywhere: a capitalized code ("Spellbook DE"), a full name
    // before a noun ("Russian localization"), or last after a dash
    // ("Language Patch - Polish")
    NSArray *words = GMWords(name);
    for (NSUInteger k = 0; k < words.count; k++) {
        NSString *w = words[k][0];
        NSString *lang = GMLanguageWord(w);
        if (!lang) continue;
        NSString *next = k + 1 < words.count ? words[k + 1][0] : nil;
        BOOL code = w.length <= 3;
        if (code ? GMCapitals(w) : (next && GMOneOf(next, nouns)) || ([words[k][1] boolValue] && !next)) [r addObject:lang];
    }
    NSArray *all = r.array;
    return all.count > 8 ? [all subarrayWithRange:NSMakeRange(0, 8)] : all;
}

GMAudio GMAudioFormats(NSString *s)
{
    GMAudio r = 0;
    for (NSArray *w in GMWords(s)) {
        NSString *f = GMFold(w[0]);
        if ([f isEqual:@"mp3"]) r |= GMAudioMP3;
        if ([f isEqual:@"flac"]) r |= GMAudioFLAC;
        if ([f isEqual:@"wav"]) r |= GMAudioWAV;
        if ([f isEqual:@"ogg"]) r |= GMAudioOGG;
    }
    return r;
}
