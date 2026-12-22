#import "Core/SGCore.h"
#import "Shared/Gestures/Gestures.h"

// Spotify opens the 3D cover inspect from a tap on the artwork. The Music app player does not,
// so every tap path into that mode is closed and the inspect view is dismissed if it still appears.
static void disableInspectTaps(UIView *view) {
    if (!view) return;
    for (UIGestureRecognizer *gesture in view.gestureRecognizers) {
        if (![gesture isKindOfClass:UITapGestureRecognizer.class]) continue;
        if (((UITapGestureRecognizer *)gesture).numberOfTapsRequired != 1) continue;
        gesture.enabled = NO;
    }
    for (UIView *sub in view.subviews) disableInspectTaps(sub);
}

static void dismissInspect(UIView *view) {
    if (!view) return;
    view.hidden = YES;
    view.alpha = 0;
    view.userInteractionEnabled = NO;
    for (UIResponder *responder = view; responder; responder = responder.nextResponder) {
        if ([responder respondsToSelector:@selector(dismissTiltMode)]) {
            [responder performSelector:@selector(dismissTiltMode)];
            break;
        }
    }
    [view removeFromSuperview];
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
- (void)coverArtTapped {
}
- (BOOL)accessibilityActivate {
    return NO;
}
- (void)addGestureRecognizer:(UIGestureRecognizer *)gesture {
    %orig;
    if ([gesture isKindOfClass:UITapGestureRecognizer.class]
        && ((UITapGestureRecognizer *)gesture).numberOfTapsRequired == 1) {
        gesture.enabled = NO;
    }
}
- (void)layoutSubviews {
    %orig;
    disableInspectTaps((UIView *)self);
}
%end

%hook _TtC28NowPlaying_ContentLayersImpl16CoverArtCellImpl
- (void)layoutSubviews {
    %orig;
    disableInspectTaps((UIView *)self);
}
%end

%hook _TtC35NowPlaying_ContentLayerPlatformImpl24AccessibleCollectionView
- (void)layoutSubviews {
    %orig;
    SGGestureAttach((UIView *)self);
    disableInspectTaps((UIView *)self);
}
%end

%hook _TtC35CreativeWorkCommons_CoverArtTiltKit20CoverArtTiltModeView
- (void)didMoveToWindow {
    %orig;
    if (((UIView *)self).window) dismissInspect((UIView *)self);
}
%end

%hook _TtC35CreativeWorkCommons_CoverArtTiltKit33CoverArtTiltFullscreenArtworkView
- (void)didMoveToWindow {
    %orig;
    if (((UIView *)self).window) dismissInspect((UIView *)self);
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    SGRequireClasses(@[
        @"_TtC35NowPlaying_ContentLayerPlatformImpl24AccessibleCollectionView",
        @"_TtC35CreativeWorkCommons_CoverArtTiltKit16CoverArtTiltView",
        @"_TtC28NowPlaying_ContentLayersImpl16CoverArtCellImpl",
        @"_TtC35CreativeWorkCommons_CoverArtTiltKit20CoverArtTiltModeView",
        @"_TtC35CreativeWorkCommons_CoverArtTiltKit33CoverArtTiltFullscreenArtworkView",
    ]);
}
