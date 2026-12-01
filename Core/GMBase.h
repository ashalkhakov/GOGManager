// GMBase: the small things every part of GOGManager's core needs: names
// as file systems take them, URLs, HTTP headers and dates, and the
// checksum XML's attributes. Foundation only, as everything in Core/.
//
// Ported from magog (github.com/skeeto/magog): base.cpp, gog.cpp's URL
// helpers, safefs.cpp's names. This is free and unencumbered software
// released into the public domain.

#pragma once
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

// Milliseconds since the Unix epoch, as every time in the core is kept.
typedef int64_t GMMillis;
FOUNDATION_EXPORT GMMillis GMNow(void);

enum : int64_t {
    GMMinute = 60 * 1000,
    GMHour   = 60 * GMMinute,
    GMDay    = 24 * GMHour,
};

// Names

// A copy with ASCII letters in lowercase: names compared the way Windows'
// and macOS' file systems compare them (for ASCII only, as magog does).
FOUNDATION_EXPORT NSString *GMFold(NSString *s);
FOUNDATION_EXPORT BOOL GMEqualFold(NSString *_Nullable a, NSString *_Nullable b);
FOUNDATION_EXPORT BOOL GMHasSuffixFold(NSString *s, NSString *suffix);

// A name every supported file system takes as one plain file in a folder:
// not empty, ".", "..", no control characters or <>:"/\|?*, no trailing
// dot or space, no 8.3 alias (~1), valid UTF-8, at most 255 bytes and 255
// UTF-16 units; nor a name Windows reserves (CON, NUL, COM1...).
FOUNDATION_EXPORT BOOL GMSafeName(NSString *_Nullable name);

// "2024-05-01", or "2024-05-01-2" and on: an old/<date> folder's name.
FOUNDATION_EXPORT BOOL GMOldDate(NSString *s);

// Installer-looking: .exe .bin .sh .pkg .dmg, any case.
FOUNDATION_EXPORT BOOL GMInstallerLike(NSString *name);

// Trims ASCII whitespace (space, tab, CR, LF), as magog's trim.
FOUNDATION_EXPORT NSString *GMTrim(NSString *s);

// A decimal integer, all of s (an optional '-'), or NO.
FOUNDATION_EXPORT BOOL GMParseInt(NSString *_Nullable s, int64_t *value);

// Human-readable byte count: 512 B, 1.5 MB, 4.3 GB (decimal units).
FOUNDATION_EXPORT NSString *GMHumanBytes(int64_t bytes);

// URLs

FOUNDATION_EXPORT NSString *GMURLEncode(NSString *s);
// Percent escapes decoded, and with form, '+' as a space too.
FOUNDATION_EXPORT NSString *GMURLDecode(NSString *s, BOOL form);
// The raw value of a query parameter, or nil if absent.
FOUNDATION_EXPORT NSString *_Nullable GMQueryParam(NSString *url, NSString *name);
// The last path component of a URL, without its query or fragment.
FOUNDATION_EXPORT NSString *GMURLBasename(NSString *url);
// The host of an https URL, or nil for anything else.
FOUNDATION_EXPORT NSString *_Nullable GMURLHost(NSString *url);
// May this URL see the bearer token? GOG's two API hosts only, spelled
// exactly. CDN hosts never get it.
FOUNDATION_EXPORT BOOL GMGOGHost(NSString *url);
// The slug in a manualUrl, /downloads/<slug>/en1installer0, or nil.
FOUNDATION_EXPORT NSString *_Nullable GMURLSlug(NSString *url);

// HTTP

// The value of a header by case-insensitive name, from raw
// "Name: value\r\n" lines, or nil.
FOUNDATION_EXPORT NSString *_Nullable GMHeader(NSString *headers, NSString *name);

typedef struct {
    int64_t begin;
    int64_t end;    // inclusive
    int64_t total;
    BOOL ok;
} GMContentRange;

// "bytes A-B/T" from a Content-Range header.
FOUNDATION_EXPORT GMContentRange GMParseContentRange(NSString *_Nullable v);
// An HTTP date ("Sun, 06 Nov 1994 08:49:37 GMT") in epoch ms, or -1.
FOUNDATION_EXPORT GMMillis GMParseHTTPDate(NSString *_Nullable v);
// How long a Retry-After header says to wait, in ms, or -1.
FOUNDATION_EXPORT int64_t GMRetryAfter(NSString *_Nullable v, GMMillis now);
// What identifies this version of a file at the CDN: its ETag, else its
// Last-Modified, else nil.
FOUNDATION_EXPORT NSString *_Nullable GMValidator(NSString *headers);

// Days since the epoch of a civil date, and back.
FOUNDATION_EXPORT int64_t GMEpochDays(int64_t y, int64_t m, int64_t d);
// "2024-05-01" of a moment, UTC.
FOUNDATION_EXPORT NSString *GMISODate(GMMillis ms);
// "2024-05-01T12:00:00Z" of a moment, UTC.
FOUNDATION_EXPORT NSString *GMISOTime(GMMillis ms);

// XML (the checksum XML only: attributes of start tags)

FOUNDATION_EXPORT NSString *GMXMLUnescape(NSString *s);
// An attribute of an element's start tag (the text between < and >).
FOUNDATION_EXPORT NSString *_Nullable GMTagAttr(NSString *tag, NSString *name);
// An attribute of the first element of an XML document.
FOUNDATION_EXPORT NSString *_Nullable GMXMLAttr(NSString *xml, NSString *name);
FOUNDATION_EXPORT BOOL GMIsHex32(NSString *_Nullable s);

// A failed save's every error said: entity.key: why, each of them (Core
// Data's own message names none).
FOUNDATION_EXPORT NSString *GMSaveFailure(NSError *error);

// Errors: GMErrorDomain, the message the user reads.
FOUNDATION_EXPORT NSString *const GMErrorDomain;
FOUNDATION_EXPORT NSError *GMError(NSInteger code, NSString *format, ...) NS_FORMAT_FUNCTION(2, 3);

// Sorted in place, keeping the order of what compares the same.
FOUNDATION_EXPORT void GMSortStable(NSMutableArray *array, NSComparator compare);

// Letters and digits only, lowercased: "Heroes_3 HD" is "heroes3hd".
FOUNDATION_EXPORT NSString *GMSquash(NSString *s);
// How alike two squashed names are, 0 to 100 (Dice's coefficient over
// their letter pairs).
FOUNDATION_EXPORT int GMLikeness(NSString *a, NSString *b);

NS_ASSUME_NONNULL_END
