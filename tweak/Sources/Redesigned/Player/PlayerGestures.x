#import "Core/SGCore.h"
#import "Shared/Gestures/Gestures.h"
#import "Player.h"

// The cover tap used to open Spotify's 3D inspect. Disabling that tap let the collection view
// treat the same touch as a selection, and tearing the inspect view out during layout aborted.
// The tap is eaten here, and an inspect view that still appears is hidden and dismissed afterwards.
static char kBlockTapKey;

@interface SGRCoverTapBlock : NSObject
@end

@implementation SGRCoverTapBlock
- (void)sgr_eatTap:(UITapGestureRecognizer *)tap {
}
@end

static SGRCoverTapBlock *tapBlock(void) {
    static SGRCoverTapBlock *block;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ block = [SGRCoverTapBlock new]; });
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

static BOOL SGRCoverHitPassesThrough(UIView *cover, CGPoint point) {
    if (!cover) return NO;
    UIView *player = cover;
    while (player.superview && player.bounds.size.height < 600) player = player.superview;
    if (player.bounds.size.height < 600 && !SGRPlayerIsEpisode()) return NO;
    if (SGRPlayerIsEpisode()) {
        UIView *host = SGRPlayerEpisodeView(cover) ?: player;
        CGPoint inHost = [cover convertPoint:point toView:host];
        if (SGRPlayerEpisodeVideoHit(host, inHost)) return YES;
        for (UIView *row in SGRPlayerEpisodeRows()) {
            CGRect frame = [row convertRect:row.bounds toView:host];
            if (CGRectContainsPoint(CGRectInset(frame, -16, -16), inHost)) return YES;
        }
        return SGRPlayerEpisodeVideoShowing();
    }
    CGPoint inPlayer = [cover convertPoint:point toView:player];
    __block BOOL overControl = NO;
    SGForEachView(player, ^(UIView *view) {
        if (overControl || view.hidden || view.alpha < 0.05 || !view.userInteractionEnabled) return;
        if (view == cover || [view isDescendantOfView:cover]) return;
        BOOL control = [view isKindOfClass:UIControl.class] || [NSStringFromClass(view.class) containsString:@"SGRGlyphButton"];
        if (!control || view.bounds.size.width < 20 || view.bounds.size.height < 20) return;
        CGRect frame = [view convertRect:view.bounds toView:player];
        if (CGRectContainsPoint(CGRectInset(frame, -8, -8), inPlayer)) overControl = YES;
    });
    return overControl;
}

// The bottom stack is only as tall as Spotify laid it out. Title, progress and transport are moved
// with transforms, so they draw outside that stack and UIKit never hit-tests them. This band asks
// those units directly, at the place they are drawn, and lets every other touch through.
@interface SGRPlayerControlReach : UIView
@property (nonatomic, weak) UIView *player;
@end

@implementation SGRPlayerControlReach
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *player = self.player;
    if (!player.window || self.hidden || self.alpha < 0.01) return nil;
    if (SGRPlayerIsEpisode()) {
        CGPoint inSelf = point;
        for (UIView *row in SGRPlayerEpisodeRows()) {
            if (!row.window || row.hidden || row.alpha < 0.05 || !row.userInteractionEnabled) continue;
            CGPoint local = [row convertPoint:inSelf fromView:self];
            UIView *hit = [row hitTest:local withEvent:event];
            if (hit && hit != row) return hit;
            __block UIView *past = nil;
            SGForEachView(row, ^(UIView *view) {
                if (past || view == row || view.hidden || view.alpha < 0.05 || !view.userInteractionEnabled) return;
                NSString *name = NSStringFromClass(view.class);
                if (![view isKindOfClass:UIControl.class] && ![name containsString:@"Slider"] && ![name containsString:@"Scrubber"]
                    && ![name containsString:@"Switch"] && ![name containsString:@"Button"]) return;
                CGPoint inside = [view convertPoint:inSelf fromView:self];
                if ([view pointInside:inside withEvent:event]) past = [view hitTest:inside withEvent:event] ?: view;
            });
            if (past) return past;
        }
        UIView *video = SGRPlayerEpisodeVideoHit(player, [self convertPoint:inSelf toView:player]);
        if (video) return video;
        // Video, Switch to audio, and the rest of the player sit under this overlay. Hand those
        // taps through instead of swallowing them.
        return nil;
    }
    CGPoint inPlayer = [self convertPoint:point toView:player];
    UIView *spotifyMore = SGRPlayerSpotifyMore(player);
    if (spotifyMore && !spotifyMore.hidden && spotifyMore.alpha > 0.05 && spotifyMore.userInteractionEnabled) {
        CGPoint local = [spotifyMore convertPoint:inPlayer fromView:player];
        if ([spotifyMore pointInside:local withEvent:event]) {
            return [spotifyMore hitTest:local withEvent:event] ?: spotifyMore;
        }
    }
    __block UIView *moreHit = nil;
    __block UIView *hideHit = nil;
    SGForEachView(player, ^(UIView *view) {
        if (view.hidden || view.alpha < 0.05 || !view.userInteractionEnabled) return;
        BOOL more = [view isKindOfClass:NSClassFromString(@"SGRGlyphButton")]
            && [view.accessibilityLabel isEqualToString:@"More"];
        NSString *name = NSStringFromClass(view.class);
        BOOL hide = [name containsString:@"HideButton"];
        if (!more && !hide) return;
        CGPoint local = [view convertPoint:inPlayer fromView:player];
        if (![view pointInside:local withEvent:event]) return;
        UIView *hit = [view hitTest:local withEvent:event] ?: view;
        if (more && !moreHit) moreHit = hit;
        if (hide && !hideHit) hideHit = hit;
    });
    if (moreHit) return moreHit;
    if (hideHit) return hideHit;
    NSArray<NSString *> *units = @[
        @"FooterElementsUnit",
        @"PlaybackControlsElementsUnit",
        @"DurationElementUnit",
        @"InformationElementsUnit",
        @"HeaderElementsUnit",
    ];
    for (NSString *name in units) {
        __block UIView *unit = nil;
        SGForEachView(player, ^(UIView *view) {
            if (unit) return;
            UIResponder *owner = view.nextResponder;
            if (![owner isKindOfClass:UIViewController.class] || ((UIViewController *)owner).viewIfLoaded != view) return;
            if ([NSStringFromClass(owner.class) containsString:name]) unit = view;
        });
        if (!unit || unit.hidden || unit.alpha < 0.05 || !unit.userInteractionEnabled) continue;
        UIView *hit = [unit hitTest:[unit convertPoint:inPlayer fromView:player] withEvent:event];
        if (hit && hit != unit) return hit;
    }
    return nil;
}
@end

static char kControlReachKey;

void SGRPlayerPlaceControlReach(UIView *player) {
    if (!player) return;
    SGRPlayerControlReach *reach = objc_getAssociatedObject(player, &kControlReachKey);
    if (!reach) {
        reach = [SGRPlayerControlReach new];
        reach.player = player;
        reach.backgroundColor = UIColor.clearColor;
        objc_setAssociatedObject(player, &kControlReachKey, reach, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    UIView *stage = SGRPlayerIsEpisode() ? SGRPlayerEpisodeStage(player) : nil;
    UIView *branch = player;
    while (stage && branch.superview && branch.superview != stage) branch = branch.superview;
    if (stage && stage != player && branch.superview == stage && ![stage isKindOfClass:UIScrollView.class]) {
        NSArray<UIView *> *order = stage.subviews;
        NSUInteger at = [order indexOfObject:branch];
        if (reach.superview != stage || at + 1 >= order.count || order[at + 1] != reach) [stage insertSubview:reach aboveSubview:branch];
        if (!CGRectEqualToRect(reach.frame, stage.bounds)) reach.frame = stage.bounds;
        return;
    }
    if (reach.superview != player) [player addSubview:reach];
    else if (player.subviews.lastObject != reach) [player bringSubviewToFront:reach];
    if (!CGRectEqualToRect(reach.frame, player.bounds)) reach.frame = player.bounds;
    for (UIView *view in player.subviews) {
        if ([view isKindOfClass:NSClassFromString(@"SGRGlyphButton")] && [view.accessibilityLabel isEqualToString:@"More"]) {
            [player bringSubviewToFront:view];
            break;
        }
    }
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
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (SGRCoverHitPassesThrough((UIView *)self, point)) return nil;
    return %orig;
}
%end

%hook _TtC35NowPlaying_ContentLayerPlatformImpl24AccessibleCollectionView
- (void)layoutSubviews {
    %orig;
    SGGestureAttach((UIView *)self);
}
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (SGRCoverHitPassesThrough((UIView *)self, point)) return nil;
    return %orig;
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
    if (!SGRedesignedUI()) return;
    %init;
    SGRequireClasses(@[
        @"_TtC35NowPlaying_ContentLayerPlatformImpl24AccessibleCollectionView",
        @"_TtC35CreativeWorkCommons_CoverArtTiltKit16CoverArtTiltView",
        @"_TtC35CreativeWorkCommons_CoverArtTiltKit26CoverArtTiltHapticProvider",
        @"_TtC35CreativeWorkCommons_CoverArtTiltKit20CoverArtTiltModeView",
        @"_TtC35CreativeWorkCommons_CoverArtTiltKit33CoverArtTiltFullscreenArtworkView",
    ]);
}
