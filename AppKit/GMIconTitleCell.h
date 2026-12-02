// GMCenteredCell: text centred on a row taller than a line (the games
// table's columns, MainWindow.xib, whose rows are as high as an icon).
//
// GMIconTitleCell: a title with its icon before it (the games table's
// Game column): the icon drawn in a square as high as the row, the text
// beside it, centred. No icon: the square is left empty, so the titles
// stay aligned.
//
// This is free and unencumbered software released into the public domain.

#pragma once
#import <Cocoa/Cocoa.h>

NS_ASSUME_NONNULL_BEGIN

@interface GMCenteredCell : NSTextFieldCell
@end

@interface GMIconTitleCell : GMCenteredCell
@property (nonatomic, strong, nullable) NSImage *icon;
@end

NS_ASSUME_NONNULL_END
