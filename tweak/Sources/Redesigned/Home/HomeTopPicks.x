// Home redesign: Top picks, the first shelf of cards drawn large the way the Music app draws its top shelf.
//
// A shelf is a Home_CarouselKit.TouchCancellingCollectionView in a cell of the page's list (HomeSections.x), a
// compositional layout of its own with cards 149 by 195 under a 40pt heading (trees: the 393x235 shelf, cards at
// {149, 195}: a square picture over 46pt of text). Its sizes are Spotify's, made by the layout's section provider each
// time the layout is asked for one. So every compositional layout's provider is wrapped, and while the large shelf's
// provider runs, a size kSmallest or more wide is made kScale as wide and taller by as much as it widened: the
// picture grows, the text under it does not. The page's cell is made taller by the same amount.
//
// The shelf drawn large is the one nearest the top of the page: the lowest index any shelf has been measured at.
// Cells are reused across shelves, so each measuring sets or clears the mark on the layout it holds.
#import <math.h>
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Home.h"

static const CGFloat kScale = 1.4, kSmallest = 120, kHeading = 40;
// Room added under a large card's text, so a long title or an author's name stays inside the glass card.
static const CGFloat kTextRoom = 24;
static char kAuraKey, kAuraRGBKey;
static char kLargeKey, kNaturalKey, kWrappedKey, kWidthKey, kAskedKey;
static _Thread_local BOOL sg_enlarging;
// The narrowest size kSmallest or more wide the running provider made, at Spotify's width: its cards.
static _Thread_local CGFloat sg_cardWidth;
static NSInteger sg_topIndex = NSIntegerMax;
// Where the shortcuts and the top shelf are in the page, to put the shelf first.
static NSIndexPath *sg_shortcutsPath, *sg_topPath;
static NSIndexPath *sg_headingPath;
static NSDictionary<NSIndexPath *, NSValue *> *sg_closedFrames;
static __weak UICollectionViewLayout *sg_pageLayout;
static _Thread_local BOOL sg_reordering;
static void stripBase(UIView *cell, NSUInteger depth);

// The layout a wrapped provider belongs to, set once the layout is made.
@interface SGRLayoutBox : NSObject
@property (nonatomic, weak) UICollectionViewCompositionalLayout *layout;
@end
@implementation SGRLayoutBox
@end

static UICollectionViewCompositionalLayoutSectionProvider wrapped(UICollectionViewCompositionalLayoutSectionProvider provider, SGRLayoutBox *box) {
    return ^NSCollectionLayoutSection *(NSInteger section, id<NSCollectionLayoutEnvironment> environment) {
        UICollectionViewCompositionalLayout *layout = box.layout;
        BOOL was = sg_enlarging;
        CGFloat wasWidth = sg_cardWidth;
        sg_enlarging = layout && objc_getAssociatedObject(layout, &kLargeKey) != nil;
        sg_cardWidth = 0;
        NSCollectionLayoutSection *made = provider(section, environment);
        if (layout && sg_cardWidth > 0) objc_setAssociatedObject(layout, &kWidthKey, @(sg_cardWidth), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        sg_enlarging = was;
        sg_cardWidth = wasWidth;
        return made;
    };
}

static UICollectionViewCompositionalLayout *boxed(UICollectionViewCompositionalLayout *made, SGRLayoutBox *box) {
    box.layout = made;
    if (made) objc_setAssociatedObject(made, &kWrappedKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    return made;
}

%hook UICollectionViewCompositionalLayout
- (instancetype)initWithSectionProvider:(UICollectionViewCompositionalLayoutSectionProvider)provider
                          configuration:(UICollectionViewCompositionalLayoutConfiguration *)configuration {
    if (!provider) return %orig;
    SGRLayoutBox *box = [SGRLayoutBox new];
    return boxed(%orig(wrapped(provider, box), configuration), box);
}
- (instancetype)initWithSectionProvider:(UICollectionViewCompositionalLayoutSectionProvider)provider {
    if (!provider) return %orig;
    SGRLayoutBox *box = [SGRLayoutBox new];
    return boxed(%orig(wrapped(provider, box)), box);
}
%end

// How much a card of Spotify's `width` grows: its picture is as wide as it is, so it grows as much in height.
static CGFloat growth(CGFloat width) {
    return round(width * kScale) - width + kTextRoom;
}

%hook NSCollectionLayoutSize
+ (instancetype)sizeWithWidthDimension:(NSCollectionLayoutDimension *)width heightDimension:(NSCollectionLayoutDimension *)height {
    if (!width.isAbsolute || width.dimension < kSmallest) return %orig;
    // The cards come first, then the row that holds them all (1634 by 195 on the phone): the row is as many cards
    // wide, so it widens by kScale too, but grows in height only as much as a card does.
    sg_cardWidth = sg_cardWidth > 0 ? MIN(sg_cardWidth, width.dimension) : width.dimension;
    if (!sg_enlarging || !(height.isAbsolute || height.isEstimated)) return %orig;
    CGFloat grow = growth(sg_cardWidth);
    NSCollectionLayoutDimension *wider = [NSCollectionLayoutDimension absoluteDimension:round(width.dimension * kScale)];
    NSCollectionLayoutDimension *taller = height.isAbsolute ? [NSCollectionLayoutDimension absoluteDimension:height.dimension + grow]
                                                            : [NSCollectionLayoutDimension estimatedDimension:height.dimension + grow];
    return %orig(wider, taller);
}
%end


// The page's layout, with the top shelf (and the heading just above it) laid out before the shortcuts: the two
// blocks trade places, so the page is as tall as it was. Only frames change; the cells are Spotify's.
static NSArray<NSIndexPath *> *pathsBetween(UICollectionView *list, NSIndexPath *from, NSIndexPath *to) {
    NSMutableArray *paths = [NSMutableArray array];
    for (NSInteger sec = from.section; sec <= to.section; sec++) {
        NSInteger count = [list numberOfItemsInSection:sec];
        for (NSInteger item = (sec == from.section ? from.item : 0); item < count; item++) {
            NSIndexPath *path = [NSIndexPath indexPathForItem:item inSection:sec];
            if ([path compare:to] == NSOrderedDescending) return paths;
            [paths addObject:path];
        }
    }
    return paths;
}

static NSDictionary<NSIndexPath *, NSValue *> *swappedFrames(UICollectionViewLayout *layout) {
    UICollectionView *list = layout.collectionView;
    if (!list || !sg_shortcutsPath || !sg_topPath || [sg_shortcutsPath compare:sg_topPath] != NSOrderedAscending) return nil;
    if (sg_pageLayout != layout) return nil;
    NSArray<NSIndexPath *> *paths = pathsBetween(list, sg_shortcutsPath, sg_topPath);
    if (paths.count < 2) return nil;
    sg_reordering = YES;
    NSMutableArray<UICollectionViewLayoutAttributes *> *items = [NSMutableArray array];
    for (NSIndexPath *path in paths) {
        UICollectionViewLayoutAttributes *a = [layout layoutAttributesForItemAtIndexPath:path];
        if (!a) { sg_reordering = NO; return nil; }
        [items addObject:a];
    }
    sg_reordering = NO;
    UICollectionViewLayoutAttributes *shortcuts = items.firstObject, *top = items.lastObject;
    NSMutableArray<UICollectionViewLayoutAttributes *> *order = [NSMutableArray array];
    NSMutableArray<UICollectionViewLayoutAttributes *> *rest = [NSMutableArray array];
    UICollectionViewLayoutAttributes *heading = nil;
    for (NSUInteger i = 1; i + 1 < items.count; i++) {
        // A short cell right before the shelf is its heading.
        if (i + 2 == items.count && items[i].frame.size.height < 80) heading = items[i];
        else [rest addObject:items[i]];
    }
    sg_headingPath = heading.indexPath;
    [order addObject:top];
    [order addObject:shortcuts];
    [order addObjectsFromArray:rest];
    CGFloat gap = MAX(0, CGRectGetMinY(items[1].frame) - CGRectGetMaxY(shortcuts.frame));
    // The top shelf's heading is gone; the room it had goes between the shelf and the shortcuts.
    CGFloat spare = heading ? heading.frame.size.height + gap : 0;
    CGFloat y = CGRectGetMinY(shortcuts.frame);
    NSMutableDictionary *frames = [NSMutableDictionary dictionary];
    for (UICollectionViewLayoutAttributes *a in order) {
        CGRect frame = a.frame;
        frame.origin.y = y;
        frames[a.indexPath] = [NSValue valueWithCGRect:frame];
        y += frame.size.height + gap + (a == top ? spare : 0);
    }
    if (heading) {
        CGRect gone = heading.frame;
        gone.size.height = 0;
        gone.origin.y = CGRectGetMinY(shortcuts.frame);
        frames[heading.indexPath] = [NSValue valueWithCGRect:gone];
    }
    return frames;
}

// A dropped Home section can keep the height it was first measured at. Close that space and lift
// everything under it, including after the top shelf and the shortcuts have traded places.
static NSDictionary<NSIndexPath *, NSValue *> *closedFrames(UICollectionViewLayout *layout, NSArray<UICollectionViewLayoutAttributes *> *items) {
    UICollectionView *list = layout.collectionView;
    if (!list) return nil;
    NSMutableArray<UICollectionViewLayoutAttributes *> *cells = [NSMutableArray array];
    BOOL dropped = NO;
    for (UICollectionViewLayoutAttributes *item in items) {
        if (item.representedElementCategory != UICollectionElementCategoryCell) continue;
        [cells addObject:item];
        if (SGRHomeIndexDropped(list, item.indexPath)) dropped = YES;
    }
    if (!dropped || cells.count < 2) return nil;
    [cells sortUsingComparator:^NSComparisonResult(UICollectionViewLayoutAttributes *a, UICollectionViewLayoutAttributes *b) {
        CGFloat dy = CGRectGetMinY(a.frame) - CGRectGetMinY(b.frame);
        if (fabs(dy) > 0.5) return dy < 0 ? NSOrderedAscending : NSOrderedDescending;
        return [a.indexPath compare:b.indexPath];
    }];
    NSMutableDictionary *frames = [NSMutableDictionary dictionary];
    CGFloat cursor = CGRectGetMinY(cells.firstObject.frame);
    CGFloat prevBottom = cursor;
    BOOL started = NO;
    for (UICollectionViewLayoutAttributes *cell in cells) {
        CGRect frame = cell.frame;
        CGFloat gap = started ? MAX(0, CGRectGetMinY(cell.frame) - prevBottom) : 0;
        prevBottom = CGRectGetMaxY(cell.frame);
        if (SGRHomeIndexDropped(list, cell.indexPath)) frame.size.height = 0;
        if (started) frame.origin.y = cursor + gap;
        frames[cell.indexPath] = [NSValue valueWithCGRect:frame];
        if (frame.size.height > 0.5) cursor = CGRectGetMaxY(frame);
        else if (!started) cursor = CGRectGetMinY(frame);
        started = YES;
    }
    return frames;
}

static NSArray *applyFrames(NSArray *items, NSDictionary *frames, CGRect rect, BOOL hideHeadings) {
    NSMutableArray *out = [NSMutableArray array];
    for (UICollectionViewLayoutAttributes *item in items) {
        UICollectionViewLayoutAttributes *a = item;
        NSValue *moved = a.representedElementCategory == UICollectionElementCategoryCell ? frames[a.indexPath] : nil;
        if (moved) {
            a = [item copy];
            a.frame = moved.CGRectValue;
            if (hideHeadings && [a.indexPath isEqual:sg_headingPath]) { a.hidden = YES; a.alpha = 0; }
            if (a.frame.size.height < 0.5) { a.hidden = YES; a.alpha = 0; }
        }
        if (CGRectIntersectsRect(a.frame, rect)) [out addObject:a];
    }
    return out;
}

%hook UICollectionViewCompositionalLayout
- (NSArray<UICollectionViewLayoutAttributes *> *)layoutAttributesForElementsInRect:(CGRect)rect {
    if (sg_reordering || sg_pageLayout != (UICollectionViewLayout *)self) return %orig;
    // Asked for the whole list, so a block that moves into the rect is found and a dropped
    // section above the rect still lifts what is on screen.
    NSDictionary *frames = swappedFrames((UICollectionViewLayout *)self);
    sg_reordering = YES;
    NSArray *all = %orig(CGRectInfinite);
    sg_reordering = NO;
    if (frames) all = applyFrames(all, frames, CGRectInfinite, YES);
    NSDictionary *closed = closedFrames((UICollectionViewLayout *)self, all);
    sg_closedFrames = closed;
    if (!frames && !closed) {
        NSMutableArray *out = [NSMutableArray array];
        for (UICollectionViewLayoutAttributes *item in all) {
            if (CGRectIntersectsRect(item.frame, rect)) [out addObject:item];
        }
        return out;
    }
    if (!closed) return applyFrames(all, frames, rect, YES);
    return applyFrames(all, closed, rect, NO);
}

- (UICollectionViewLayoutAttributes *)layoutAttributesForItemAtIndexPath:(NSIndexPath *)path {
    UICollectionViewLayoutAttributes *a = %orig;
    if (sg_reordering || sg_pageLayout != (UICollectionViewLayout *)self || !a) return a;
    NSValue *moved = swappedFrames((UICollectionViewLayout *)self)[path];
    if (moved) {
        a = [a copy];
        a.frame = moved.CGRectValue;
        if ([path isEqual:sg_headingPath]) { a.hidden = YES; a.alpha = 0; }
    }
    NSValue *closed = sg_closedFrames[path];
    if (closed) {
        a = [a copy];
        a.frame = closed.CGRectValue;
        if (a.frame.size.height < 0.5) { a.hidden = YES; a.alpha = 0; }
    } else {
        UICollectionView *list = ((UICollectionViewLayout *)self).collectionView;
        if (SGRHomeIndexDropped(list, path)) {
            a = [a copy];
            CGRect frame = a.frame;
            frame.size.height = 0;
            a.frame = frame;
            a.hidden = YES;
            a.alpha = 0;
        }
    }
    return a;
}
%end

%hook _TtC12Element_List18CollectionViewCell
- (void)layoutSubviews {
    %orig;
    UICollectionViewCell *cell = (UICollectionViewCell *)self;
    UICollectionView *page = sg_pageLayout.collectionView;
    if (page && cell.superview == page && objc_getAssociatedObject(page, &kAuraKey)) stripBase(cell, 3);
}

- (UICollectionViewLayoutAttributes *)preferredLayoutAttributesFittingAttributes:(UICollectionViewLayoutAttributes *)attributes {
    UICollectionViewLayoutAttributes *result = %orig;
    static Class shelf;
    if (!shelf) shelf = NSClassFromString(@"_TtC16Home_CarouselKit29TouchCancellingCollectionView");
    UIView *content = ((UICollectionViewCell *)self).contentView.subviews.firstObject;
    // Home's sections only, as HomeSections.x tells them: a shelf on another page is not Home's top.
    BOOL homeSection = [NSStringFromClass(object_getClass(content)) containsString:@"Home_EvoPageImpl13HomeStructure"];
    if (homeSection) {
        UICollectionView *pageList = nil;
        for (UIView *v = ((UIView *)self).superview; v; v = v.superview) {
            if ([v isKindOfClass:UICollectionView.class]) { pageList = (UICollectionView *)v; break; }
        }
        if (pageList && pageList.collectionViewLayout != sg_pageLayout) {
            sg_pageLayout = pageList.collectionViewLayout;
            sg_shortcutsPath = sg_topPath = nil;
            sg_closedFrames = nil;
        }
    }
    if (SGRHomeSectionCollapsed((UIView *)self)) {
        result.size = CGSizeMake(result.size.width, 0);
        result.frame = CGRectMake(result.frame.origin.x, result.frame.origin.y, result.size.width, 0);
        return result;
    }
    if (!homeSection) return result;
    UIView *root = content.subviews.firstObject;
    if (SGRHomeArtistShelf(root)) {
        result.size = CGSizeMake(result.size.width, 0);
        result.frame = CGRectMake(result.frame.origin.x, result.frame.origin.y, result.size.width, 0);
        SGRHomeRememberDrop((UIView *)self, YES);
        return result;
    }
    if (root && ![root isKindOfClass:shelf ?: NSObject.class] && [root isKindOfClass:UICollectionView.class]) {
        UIView *first = ((UICollectionView *)root).visibleCells.firstObject;
        if ([NSStringFromClass(object_getClass(first.subviews.firstObject)) containsString:@"Home_AnchorsAndShortcutsKit"]
            && ![attributes.indexPath isEqual:sg_shortcutsPath]) {
            sg_shortcutsPath = attributes.indexPath;
            [sg_pageLayout invalidateLayout];
        }
    }
    NSInteger index = attributes.indexPath.section * 10000 + attributes.indexPath.item;
    if (!shelf || ![root isKindOfClass:shelf] || result.size.height <= kHeading) {
        // The top's place holds something else now (the feed came again): the next shelf measured takes it.
        if (index == sg_topIndex) sg_topIndex = NSIntegerMax;
        return result;
    }
    UICollectionViewLayout *layout = ((UICollectionView *)root).collectionViewLayout;
    if (index < sg_topIndex) sg_topIndex = index;
    if (index == sg_topIndex && ![attributes.indexPath isEqual:sg_topPath]) {
        sg_topPath = attributes.indexPath;
        [sg_pageLayout invalidateLayout];
    }
    BOOL large = SGFlag(SGRKeyHomeTopPicks, YES) && index == sg_topIndex;
    BOOL was = objc_getAssociatedObject(layout, &kLargeKey) != nil;
    // The shelf's height as Spotify sizes it, from a measuring before it was large.
    if (!was) objc_setAssociatedObject(layout, &kNaturalKey, @(result.size.height), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (large != was) {
        objc_setAssociatedObject(layout, &kLargeKey, large ? @YES : nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [layout invalidateLayout];
        static dispatch_once_t once;
        dispatch_once(&once, ^{
            SGLog(@"redesign home: top picks at %ld, its layout %@ (%@)", (long)index, NSStringFromClass(layout.class),
                  objc_getAssociatedObject(layout, &kWrappedKey) ? @"sized by a provider" : @"not made by a provider: left as it is");
        });
    }
    NSNumber *natural = objc_getAssociatedObject(layout, &kNaturalKey);
    // Spotify's height for the shelf: its first measuring can be an estimate (244 for 235), so a lower one replaces
    // it. Measured with its cards drawn large it comes out taller, and is not taken: grown again, it would grow on
    // every pass.
    if (large && natural && result.size.height < natural.doubleValue) {
        natural = @(result.size.height);
        objc_setAssociatedObject(layout, &kNaturalKey, natural, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSNumber *card = objc_getAssociatedObject(layout, &kWidthKey);
    // Never shorter than what the shelf lays out: Spotify's height can be taken before its tallest card sized
    // itself (a title on 4 lines), and the shelf then scrolls inside its cell. The shelf's height comes from its
    // cards, not from the cell, so taking it does not feed back.
    if (natural && large && card) result.size = CGSizeMake(result.size.width, MAX(natural.doubleValue + growth(card.doubleValue),
                                                                              ceil(layout.collectionViewContentSize.height)));
    else if (natural && was) result.size = CGSizeMake(result.size.width, natural.doubleValue);
    return result;
}
%end


BOOL SGRHomeShelfIsLarge(UIView *view) {
    static Class shelf;
    if (!shelf) shelf = NSClassFromString(@"_TtC16Home_CarouselKit29TouchCancellingCollectionView");
    for (UIView *v = view.superview; v; v = v.superview) {
        if (shelf && [v isKindOfClass:shelf]) return objc_getAssociatedObject(((UICollectionView *)v).collectionViewLayout, &kLargeKey) != nil;
    }
    return NO;
}

SGModRow *SGRHomeTopPicksRow(void) {
    return SGWithSymbol(SGSwitchRow(@"Top picks", @"Draw Home's first shelf large", SGRKeyHomeTopPicks), @"rectangle.stack");
}

// The cards style themselves as they lay out, which can be before the shelf is large: ask each once more.
static void pokeCards(UICollectionView *shelf) {
    static char kPokedKey;
    NSHashTable *poked = objc_getAssociatedObject(shelf, &kPokedKey);
    if (!poked) {
        poked = [NSHashTable weakObjectsHashTable];
        objc_setAssociatedObject(shelf, &kPokedKey, poked, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    for (UICollectionViewCell *cell in shelf.visibleCells) {
        if ([poked containsObject:cell]) continue;
        [poked addObject:cell];
        void (^poke)(void) = ^{
            SGForEachView(cell, ^(UIView *v) {
                if ([v.accessibilityIdentifier isEqualToString:@"Components.UI.HomeCard"]) [v setNeedsLayout];
            });
        };
        poke();
        __weak UICollectionViewCell *weak = cell;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{ if (weak) poke(); });
    }
}

// The page's gradient: behind the list, locked to the accent. Cells lose their base-surface backgrounds so it shows through.
static UICollectionView *pageListOf(UIView *shelf) {
    for (UIView *v = shelf.superview; v; v = v.superview) {
        if ([v isKindOfClass:UICollectionView.class] && v != shelf) return (UICollectionView *)v;
    }
    return nil;
}

// Cells made or reused after the gradient came carry Spotify's black again: cleared as they lay out.
static BOOL homePlate(CGColorRef color) {
    if (SGIsBaseSurface(color)) return YES;
    if (!color || CFGetTypeID(color) != CGColorGetTypeID() || CGColorGetAlpha(color) < 0.85) return NO;
    const CGFloat *c = CGColorGetComponents(color);
    size_t n = CGColorGetNumberOfComponents(color);
    CGFloat r = n == 2 ? c[0] : (n >= 3 ? c[0] : 1);
    CGFloat g = n == 2 ? c[0] : (n >= 3 ? c[1] : 1);
    CGFloat b = n == 2 ? c[0] : (n >= 3 ? c[2] : 1);
    CGFloat brightest = MAX(r, MAX(g, b));
    return brightest > 0.01 && brightest <= 0.32 && fabs(r - g) < 0.05 && fabs(g - b) < 0.05;
}

static void stripBase(UIView *cell, NSUInteger depth) {
    if (homePlate(cell.layer.backgroundColor)) cell.layer.backgroundColor = NULL;
    if (depth == 0) return;
    for (UIView *sub in cell.subviews) stripBase(sub, depth - 1);
}

static void paintAura(UICollectionView *list, UIColor *color) {
    CAGradientLayer *gradient = objc_getAssociatedObject(list, &kAuraKey);
    if (!gradient) {
        gradient = [CAGradientLayer layer];
        gradient.zPosition = -1;
        gradient.locations = @[@0, @0.35, @1];
        objc_setAssociatedObject(list, &kAuraKey, gradient, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [list.layer insertSublayer:gradient atIndex:0];
        for (UIView *cell in list.subviews) {
            SGForEachView(cell, ^(UIView *v) {
                if (SGIsBaseSurface(v.layer.backgroundColor)) v.layer.backgroundColor = NULL;
            });
        }
    }
    // Sit the wash in the visible top of the list. The old overscroll frame slid the accent above the clip
    // after a scroll changed the inset, and the flat list background stayed on top.
    if (list.backgroundColor) list.backgroundColor = UIColor.clearColor;
    if (gradient.superlayer != list.layer) [list.layer insertSublayer:gradient atIndex:0];
    CGFloat inset = list.adjustedContentInset.top;
    CGRect frame = CGRectMake(0, -inset, list.bounds.size.width, inset + 320);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (!CGRectEqualToRect(gradient.frame, frame)) gradient.frame = frame;
    gradient.hidden = NO;
    gradient.opacity = 1;
    [CATransaction commit];
    NSArray *to = @[(id)color.CGColor, (id)color.CGColor, (id)[color colorWithAlphaComponent:0].CGColor];
    NSNumber *painted = objc_getAssociatedObject(list, &kAuraRGBKey);
    if (painted && painted.integerValue == SGRAccentRGB() && gradient.colors.count == 3) {
        gradient.colors = to;
        return;
    }
    CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"colors"];
    fade.fromValue = gradient.presentationLayer.colors ?: gradient.colors;
    fade.toValue = to;
    fade.duration = SGRCrossfade;
    [gradient addAnimation:fade forKey:@"colors"];
    gradient.colors = to;
    objc_setAssociatedObject(list, &kAuraRGBKey, @(SGRAccentRGB()), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
}

static void followAlbum(UICollectionView *shelf) {
    if (SGFlag(SGRKeyHomeTopPicks, YES)) pokeCards(shelf);
    if (!SGRHomeGlassStyle()) return;
    UICollectionView *list = pageListOf(shelf);
    // The wash stays on the accent. Cover colours used to replace it as the shelf scrolled.
    if (list) paintAura(list, SGRAccent());
}

// The large shelf's cards sized themselves after its cell was measured and no longer fit: measure the cell again.
%hook _TtC16Home_CarouselKit29TouchCancellingCollectionView
- (void)layoutSubviews {
    %orig;
    UICollectionView *list = (UICollectionView *)self;
    BOOL nested = NO;
    for (UIView *walk = list.superview; walk; walk = walk.superview) {
        if ([walk isKindOfClass:UICollectionView.class]) { nested = YES; break; }
    }
    // The page list lays out on every scroll. Put the accent wash back when the page returns to the top.
    if (!nested && list.bounds.size.height >= 300 && SGRHomeGlassStyle()) {
        paintAura(list, SGRAccent());
        if (list.superview) SGRPinAccentWash(list.superview);
        return;
    }
    if (SGRHomeGlassStyle() || objc_getAssociatedObject(list.collectionViewLayout, &kLargeKey))
        followAlbum(list);
}

- (void)setContentSize:(CGSize)size {
    %orig;
    UICollectionView *shelf = (UICollectionView *)self;
    UICollectionViewLayout *layout = shelf.collectionViewLayout;
    if (!objc_getAssociatedObject(layout, &kLargeKey) || size.height <= shelf.bounds.size.height + 0.5) return;
    NSNumber *asked = objc_getAssociatedObject(layout, &kAskedKey);
    if (asked && asked.doubleValue == size.height) return;
    objc_setAssociatedObject(layout, &kAskedKey, @(size.height), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIView *cell = shelf.superview;
    while (cell && ![cell isKindOfClass:UICollectionViewCell.class]) cell = cell.superview;
    dispatch_async(dispatch_get_main_queue(), ^{ [cell invalidateIntrinsicContentSize]; });
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
}
