// This is free and unencumbered software released into the public domain.

#import "GMIconTitleCell.h"

enum {
    GMIconGap = 6,  // between the icon and the text
};

#ifdef GNUSTEP
#define GMSourceOver NSCompositeSourceOver  // GNUstep has only the old name
#else
#define GMSourceOver NSCompositingOperationSourceOver
#endif

@implementation GMCenteredCell

- (void)drawInteriorWithFrame:(NSRect)frame inView:(NSView *)view
{
    // As high as one line, in the middle of the row
    CGFloat h = MIN([super cellSizeForBounds:frame].height, NSHeight(frame));
    frame.origin.y += floor((NSHeight(frame) - h) / 2);
    frame.size.height = h;
    [super drawInteriorWithFrame:frame inView:view];
}

@end

@implementation GMIconTitleCell

/* Kept as the cell's represented object, which NSCell copies as it should
   (a table copies its cells; NSCell's copy duplicates ivars bit for bit). */
- (NSImage *)icon
{
    id o = self.representedObject;
    return [o isKindOfClass:[NSImage class]] ? o : nil;
}

- (void)setIcon:(NSImage *)icon
{
    self.representedObject = icon;
}

- (NSRect)iconRectForFrame:(NSRect)frame
{
    CGFloat side = MAX(NSHeight(frame) - 2, 0);
    return NSMakeRect(NSMinX(frame) + 1, NSMinY(frame) + (NSHeight(frame) - side) / 2, side, side);
}

- (void)drawInteriorWithFrame:(NSRect)frame inView:(NSView *)view
{
    NSRect square = [self iconRectForFrame:frame];
    NSImage *icon = self.icon;
    if (icon) {
        [icon drawInRect:square fromRect:NSZeroRect operation:GMSourceOver fraction:1 respectFlipped:YES hints:nil];
    }
    NSRect text = frame;
    CGFloat inset = NSWidth(square) + GMIconGap;
    text.origin.x += inset;
    text.size.width = MAX(NSWidth(text) - inset, 0);
    [super drawInteriorWithFrame:text inView:view];
}

- (NSSize)cellSizeForBounds:(NSRect)bounds
{
    NSSize size = [super cellSizeForBounds:bounds];
    size.width += NSHeight(bounds) + GMIconGap;
    return size;
}

@end
