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
        if (SGRPlayerEpisodeVideoHit(host, inHost)) {
            UIView *hit = SGRPlayerEpisodeVideoHit(host, inHost);
            for (UIView *walk = hit; walk; walk = walk.superview) {
                NSString *label = walk.accessibilityLabel.lowercaseString ?: @"";
                if ([label containsString:@"switch to audio"]) break;
                if ([label containsString:@"switch to video"]) {
                    SGRPlayerEpisodeRevealVideo();
                    break;
                }
            }
            return YES;
        }
        for (UIView *row in SGRPlayerEpisodeRows()) {
            CGRect frame = [row convertRect:row.bounds toView:host];
            if (CGRectContainsPoint(CGRectInset(frame, -16, -16), inHost)) return YES;
        }
        return NO;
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
        if (SGRPlayerLyricsOpen()) return nil;
        CGPoint inSelf = point;
        UIView *more = SGRPlayerSpotifyMore(player);
        if (more && more.window && !more.hidden && more.alpha > 0.05 && more.userInteractionEnabled) {
            CGPoint local = [more convertPoint:inSelf fromView:self];
            if ([more pointInside:local withEvent:event]) return [more hitTest:local withEvent:event] ?: more;
        }
        for (UIView *row in SGRPlayerEpisodeRows()) {
            if (!row.window || row.hidden || row.alpha < 0.05) continue;
            CGPoint local = [row convertPoint:inSelf fromView:self];
            UIView *hit = row.userInteractionEnabled ? [row hitTest:local withEvent:event] : nil;
            if (hit && hit != row) return hit;
            __block UIView *past = nil;
            SGForEachView(row, ^(UIView *view) {
                if (past || view == row || view.hidden || view.alpha < 0.05 || !view.userInteractionEnabled) return;
                NSString *name = NSStringFromClass(view.class);
                if (![view isKindOfClass:UIControl.class] && ![name containsString:@"Slider"] && ![name containsString:@"Scrubber"]
                    && ![name containsString:@"Switch"] && ![name containsString:@"Button"] && ![name containsString:@"Progress"]) return;
                CGPoint inside = [view convertPoint:inSelf fromView:self];
                if ([view pointInside:inside withEvent:event]) past = [view hitTest:inside withEvent:event] ?: view;
            });
            if (past) return past;
        }
        // A unit moved with a transform is drawn outside the stack, and the stack's own hit test
        // stops at its bounds. Ask the player for any control drawn under the finger.
        __block UIView *drawn = nil;
        CGPoint inPlayer = [self convertPoint:inSelf toView:player];
        SGForEachView(player, ^(UIView *view) {
            if (drawn || view.hidden || view.alpha < 0.05 || !view.userInteractionEnabled) return;
            NSString *name = NSStringFromClass(view.class);
            BOOL control = [view isKindOfClass:UIControl.class] || [name containsString:@"Slider"] || [name containsString:@"Scrubber"]
                || [name containsString:@"Button"] || [name containsString:@"Switch"];
            if (!control || view.bounds.size.width < 16 || view.bounds.size.height < 16) return;
            CGPoint local = [view convertPoint:inPlayer fromView:player];
            if ([view pointInside:local withEvent:event]) drawn = [view hitTest:local withEvent:event] ?: view;
        });
        if (drawn) return drawn;
        UIView *video = SGRPlayerEpisodeVideoHit(player, inPlayer);
        if (video) {
            BOOL toVideo = NO;
            for (UIView *walk = video; walk; walk = walk.superview) {
                NSString *label = walk.accessibilityLabel.lowercaseString ?: @"";
                if ([label containsString:@"switch to audio"]) break;
                if ([label containsString:@"switch to video"]) { toVideo = YES; break; }
            }
            if (toVideo) SGRPlayerEpisodeRevealVideo();
            return video;
        }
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
    if (stage && stage != player) {
        // The episode's scroll cards and masks sit above the player. The reach has to be in front
        // of those, or the finger lands on a view that is only drawn behind the controls.
        if (reach.superview != stage) [stage addSubview:reach];
        else if (stage.subviews.lastObject != reach) [stage bringSubviewToFront:reach];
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
