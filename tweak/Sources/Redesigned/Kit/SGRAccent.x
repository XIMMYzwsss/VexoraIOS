#import "Core/SGCore.h"
#import "SGRAccent.h"
#import "Settings/SGPageStyle.h"
#import <math.h>
#import <objc/runtime.h>

static const uint32_t kGreens[] = {0x1ED760, 0x1DB954};

static NSInteger sg_accent = -1;   // 0xRRGGBB once chosen, read at launch

// The redesign's own green until another is picked; Spotify's is a pick of its own, stored as -1.
static const NSInteger kDefaultAccent = 0xE22400;

static NSInteger chosen(void) {
    NSInteger rgb = SGInt(SGRKeyAccent, kDefaultAccent);
    return rgb >= 0 && rgb <= 0xFFFFFF ? rgb : -1;
}

static void unpack(uint32_t rgb, CGFloat *r, CGFloat *g, CGFloat *b) {
    *r = ((rgb >> 16) & 0xFF) / 255.0;
    *g = ((rgb >> 8) & 0xFF) / 255.0;
    *b = (rgb & 0xFF) / 255.0;
}

UIColor *SGRAccentColor(void) {
    NSInteger rgb = chosen();
    if (rgb < 0) return nil;
    CGFloat r, g, b;
    unpack((uint32_t)rgb, &r, &g, &b);
    return [UIColor colorWithRed:r green:g blue:b alpha:1];
}

NSString *SGRAccentLabel(void) {
    NSInteger rgb = chosen();
    return rgb < 0 ? @"Spotify green" : [NSString stringWithFormat:@"#%06lX", (long)rgb];
}

#pragma mark - picker

@interface SGRAccentPicker : NSObject <UIColorPickerViewControllerDelegate>
@end

@implementation SGRAccentPicker

- (void)colorPickerViewControllerDidFinish:(UIColorPickerViewController *)picker {
    CGFloat r = 0, g = 0, b = 0, a = 0;
    [picker.selectedColor getRed:&r green:&g blue:&b alpha:&a];
    uint32_t rgb = ((uint32_t)lround(MIN(1, MAX(0, r)) * 255) << 16)
                 | ((uint32_t)lround(MIN(1, MAX(0, g)) * 255) << 8)
                 | (uint32_t)lround(MIN(1, MAX(0, b)) * 255);
    SGSetInt(SGRKeyAccent, rgb);
}

@end

void SGRPickAccent(void) {
    static SGRAccentPicker *delegate;
    if (!delegate) delegate = [SGRAccentPicker new];
    UIColorPickerViewController *picker = [UIColorPickerViewController new];
    picker.supportsAlpha = NO;
    picker.selectedColor = SGRAccentColor() ?: [UIColor colorWithRed:0x1E / 255.0 green:0xD7 / 255.0 blue:0x60 / 255.0 alpha:1];
    picker.delegate = delegate;
    [SGTopController() presentViewController:picker animated:YES completion:nil];
}

static BOOL swap(CGFloat *r, CGFloat *g, CGFloat *b) {
    for (size_t i = 0; i < sizeof(kGreens) / sizeof(kGreens[0]); i++) {
        CGFloat gr, gg, gb;
        unpack(kGreens[i], &gr, &gg, &gb);
        if (fabs(*r - gr) > 0.01 || fabs(*g - gg) > 0.01 || fabs(*b - gb) > 0.01) continue;
        CGFloat ar, ag, ab;
        unpack((uint32_t)sg_accent, &ar, &ag, &ab);
        CGFloat factor = MAX(gr, MAX(gg, gb)) / (0xD7 / 255.0);
        *r = MIN(1, ar * factor);
        *g = MIN(1, ag * factor);
        *b = MIN(1, ab * factor);
        return YES;
    }
    return NO;
}

%hook UIColor
- (UIColor *)initWithRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a {
    swap(&r, &g, &b);
    return %orig(r, g, b, a);
}
+ (UIColor *)colorWithRed:(CGFloat)r green:(CGFloat)g blue:(CGFloat)b alpha:(CGFloat)a {
    swap(&r, &g, &b);
    return %orig(r, g, b, a);
}
%end

static CGColorRef swappedCopy(CGColorRef color) {
    if (!color || CFGetTypeID(color) != CGColorGetTypeID() || CGColorGetNumberOfComponents(color) != 4) return NULL;
    const CGFloat *c = CGColorGetComponents(color);
    CGFloat r = c[0], g = c[1], b = c[2];
    if (!swap(&r, &g, &b)) return NULL;
    CGFloat out[] = {r, g, b, c[3]};
    return CGColorCreate(CGColorGetColorSpace(color), out);
}

static id swappedValue(id value) {
    CGColorRef swapped = swappedCopy((__bridge CGColorRef)value);
    if (!swapped) return value;
    id boxed = (__bridge_transfer id)swapped;
    return boxed;
}

%hook CAShapeLayer
- (void)setFillColor:(CGColorRef)color {
    CGColorRef swapped = swappedCopy(color);
    CGColorRef used = swapped ?: color;
    %orig(used);
    if (swapped) CGColorRelease(swapped);
}
- (void)setStrokeColor:(CGColorRef)color {
    CGColorRef swapped = swappedCopy(color);
    CGColorRef used = swapped ?: color;
    %orig(used);
    if (swapped) CGColorRelease(swapped);
}
%end

%hook CALayer
- (void)setBackgroundColor:(CGColorRef)color {
    CGColorRef swapped = swappedCopy(color);
    CGColorRef used = swapped ?: color;
    %orig(used);
    if (swapped) CGColorRelease(swapped);
}
%end

%hook CABasicAnimation
- (void)setFromValue:(id)value {
    id used = swappedValue(value);
    %orig(used);
}
- (void)setToValue:(id)value {
    id used = swappedValue(value);
    %orig(used);
}
%end

%hook CAKeyframeAnimation
- (void)setValues:(NSArray *)values {
    NSMutableArray *mapped = nil;
    for (NSUInteger i = 0; i < values.count; i++) {
        id swapped = swappedValue(values[i]);
        if (swapped == values[i] && !mapped) continue;
        if (!mapped) mapped = [values mutableCopy];
        mapped[i] = swapped;
    }
    NSArray *used = mapped ?: values;
    %orig(used);
}
%end

static char kWashKey;

static BOOL darkPlate(CGColorRef color) {
    if (!color || CFGetTypeID(color) != CGColorGetTypeID() || CGColorGetAlpha(color) < 0.85) return NO;
    const CGFloat *c = CGColorGetComponents(color);
    size_t n = CGColorGetNumberOfComponents(color);
    CGFloat r, g, b;
    if (n == 2) {
        r = g = b = c[0];
    } else if (n >= 3) {
        r = c[0];
        g = c[1];
        b = c[2];
    } else {
        return NO;
    }
    CGFloat brightest = MAX(r, MAX(g, b));
    if (brightest <= 0.01 || brightest > 0.32) return NO;
    return fabs(r - g) < 0.05 && fabs(g - b) < 0.05 && fabs(r - b) < 0.05;
}

static void clearDarkPlates(UIView *view, UIView *page) {
    if (view != page) {
        NSString *name = NSStringFromClass(view.class);
        BOOL keep = [name hasPrefix:@"SGR"] || [view isKindOfClass:UIImageView.class] || [view isKindOfClass:UILabel.class]
            || [view isKindOfClass:UIControl.class];
        if (!keep && view.backgroundColor && darkPlate(view.backgroundColor.CGColor)
            && view.bounds.size.width >= page.bounds.size.width * 0.7 && view.bounds.size.height >= 40) {
            view.backgroundColor = UIColor.clearColor;
            view.opaque = NO;
        }
        if ([view isKindOfClass:UIScrollView.class]) {
            UIScrollView *scroll = (UIScrollView *)view;
            if (scroll.backgroundColor && darkPlate(scroll.backgroundColor.CGColor)) scroll.backgroundColor = UIColor.clearColor;
            UIView *background = scroll.backgroundView;
            if (background.backgroundColor && darkPlate(background.backgroundColor.CGColor)) background.backgroundColor = UIColor.clearColor;
        }
    }
    for (UIView *sub in view.subviews) {
        if ([NSStringFromClass(sub.class) hasPrefix:@"SGR"]) continue;
        clearDarkPlates(sub, page);
    }
}

void SGRPinAccentWash(UIView *page) {
    if (!page || page.bounds.size.width < 50 || page.bounds.size.height < 80) return;
    clearDarkPlates(page, page);
    CAGradientLayer *wash = objc_getAssociatedObject(page, &kWashKey);
    if (!wash) {
        wash = [CAGradientLayer layer];
        wash.zPosition = -1;
        objc_setAssociatedObject(page, &kWashKey, wash, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (wash.superlayer != page.layer) [page.layer insertSublayer:wash atIndex:0];
    UIColor *accent = SGRAccent();
    CGFloat height = MIN(360, MAX(220, page.bounds.size.height * 0.42));
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    wash.frame = CGRectMake(0, 0, page.bounds.size.width, height);
    wash.colors = @[(id)[accent colorWithAlphaComponent:0.92].CGColor, (id)[accent colorWithAlphaComponent:0].CGColor];
    wash.locations = @[@0, @1];
    wash.startPoint = CGPointMake(0.5, 0);
    wash.endPoint = CGPointMake(0.5, 1);
    wash.hidden = NO;
    wash.opacity = 1;
    [CATransaction commit];
}

%ctor {
    if (!SGRedesignedUI()) return;
    sg_accent = chosen();
    if (sg_accent >= 0) %init;
}
