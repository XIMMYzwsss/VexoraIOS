#import "Core/SGCore.h"
#import "Shared/Gestures/Gestures.h"

static char kBlockTapKey;

@interface SGCoverTapBlock : NSObject
@end

@implementation SGCoverTapBlock
- (void)sgr_eatTap:(UITapGestureRecognizer *)tap {
}
@end

static SGCoverTapBlock *tapBlock(void) {
    static SGCoverTapBlock *block;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ block = [SGCoverTapBlock new]; });
    return block;
}

static void blockCoverTap(UIView *tilt) {
    if (!tilt || tilt.bounds.size.width < 200) return;
    UITapGestureRecognizer *ours = objc_getAssociatedObject(tilt, &kBlockTapKey);
    if (!ours) {
        ours = [[UITapGestureRecognizer alloc] initWithTarget:tapBlock() action:@selector(sgr_eatTap:)];
        ours.cancelsTouchesInView = YES;
        [tilt addGestureRecognizer:ours];
        objc_setAssociatedObject(tilt, &kBlockTapKey, ours, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    for (UIGestureRecognizer *gesture in tilt.gestureRecognizers) {
        if (gesture == ours || ![gesture isKindOfClass:UITapGestureRecognizer.class]) continue;
        if (((UITapGestureRecognizer *)gesture).numberOfTapsRequired != 1) continue;
        gesture.enabled = NO;
    }
    if (!SGFlag(SGKeyGestures, NO)) return;
    for (UIView *view = tilt; view; view = view.superview) {
        for (UIGestureRecognizer *gesture in view.gestureRecognizers) {
            if (![gesture isKindOfClass:UITapGestureRecognizer.class]) continue;
            if (((UITapGestureRecognizer *)gesture).numberOfTapsRequired != 2) continue;
            [ours requireGestureRecognizerToFail:gesture];
        }
    }
}

static char kHideKey;

static void hideInspectNow(UIView *view) {
    if (!view) return;
    view.hidden = YES;
    view.alpha = 0;
    view.userInteractionEnabled = NO;
}

static void hideInspect(UIView *view) {
    if (!view) return;
    hideInspectNow(view);
    if (!view.window || objc_getAssociatedObject(view, &kHideKey)) return;
    objc_setAssociatedObject(view, &kHideKey, @YES, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    __weak UIView *weakView = view;
    dispatch_async(dispatch_get_main_queue(), ^{
        UIView *strong = weakView;
        if (!strong.window) return;
        hideInspectNow(strong);
        for (UIResponder *responder = strong; responder; responder = responder.nextResponder) {
            if (![responder respondsToSelector:@selector(dismissTiltMode)]) continue;
            [responder performSelector:@selector(dismissTiltMode)];
            break;
        }
    });
}

%hook _TtC35CreativeWorkCommons_CoverArtTiltKit16CoverArtTiltView
- (void)handleTap {
}
- (void)handleTap:(id)sender {
}
- (void)handleTapGesture {
}
- (void)handleTapGesture:(id)sender {
}
- (void)handleTapped {
}
- (void)handleTapAction {
}
- (void)handleTapEventWithSender:(id)sender {
}
- (void)coverArtTapped {
}
- (BOOL)accessibilityActivate {
    return NO;
}
- (void)layoutSubviews {
    %orig;
    blockCoverTap((UIView *)self);
}
%end

%hook _TtC35NowPlaying_ContentLayerPlatformImpl24AccessibleCollectionView
- (void)layoutSubviews {
    %orig;
    SGGestureAttach((UIView *)self);
}
%end

%hook _TtC35CreativeWorkCommons_CoverArtTiltKit26CoverArtTiltHapticProvider
- (void)triggerHaptic {
}
%end

%hook _TtC35CreativeWorkCommons_CoverArtTiltKit20CoverArtTiltModeView
- (void)willMoveToWindow:(UIWindow *)window {
    if (window) hideInspectNow((UIView *)self);
    %orig;
}
- (void)didMoveToWindow {
    %orig;
    hideInspect((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    hideInspectNow((UIView *)self);
}
%end

%hook _TtC35CreativeWorkCommons_CoverArtTiltKit33CoverArtTiltFullscreenArtworkView
- (void)willMoveToWindow:(UIWindow *)window {
    if (window) hideInspectNow((UIView *)self);
    %orig;
}
- (void)didMoveToWindow {
    %orig;
    hideInspect((UIView *)self);
}
- (void)layoutSubviews {
    %orig;
    hideInspectNow((UIView *)self);
}
%end

%ctor {
    if (!SGNativeUI()) return;
    %init;
    SGRequireClasses(@[
        @"_TtC35NowPlaying_ContentLayerPlatformImpl24AccessibleCollectionView",
        @"_TtC35CreativeWorkCommons_CoverArtTiltKit16CoverArtTiltView",
        @"_TtC35CreativeWorkCommons_CoverArtTiltKit26CoverArtTiltHapticProvider",
        @"_TtC35CreativeWorkCommons_CoverArtTiltKit20CoverArtTiltModeView",
        @"_TtC35CreativeWorkCommons_CoverArtTiltKit33CoverArtTiltFullscreenArtworkView",
    ]);
}
