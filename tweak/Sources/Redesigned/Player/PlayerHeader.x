// Player redesign: the header is the Music app's. A grabber sits at the top of the player, Spotify's
// minimize chevron and playlist line go, and the ⋯ moves to the title row. Swipe down still dismisses
// the player, and the chevron stays hittable in the leading corner. No glass is drawn on any of it.
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Shared/Player/SpeedPitch.h"
#import "Player.h"
#import "Shared/ListeningStats/ListeningStats.h"

static char kCloseKey, kMoreKey, kGrabberKey, kContextIdKey;
static __weak UIView *sg_moreButton;

static void watchMore(UIViewController *unit) {
    UIView *host = unit.viewIfLoaded;
    if (!host) return;
    UIView *more = SGRFindByIdentifier(host, @"Context menu", &kMoreKey);
    if (!more) {
        static BOOL logged;
        if (!logged) {
            logged = YES;
            SGLog(@"redesign player: Context menu not found in %@, left as Spotify's", NSStringFromClass(host.class));
        }
        return;
    }
    sg_moreButton = more;
    SGPlayerMenuWatchMoreButton(more);
    SGRPlayerMenuWatchMoreButton(more);
}

void SGRPlayerTapMore(void) {
    UIView *more = sg_moreButton;
    if (!more) return;
    if ([more isKindOfClass:UIControl.class]) {
        [(UIControl *)more sendActionsForControlEvents:UIControlEventTouchUpInside];
        return;
    }
    for (UIView *sub in more.subviews) {
        if ([sub isKindOfClass:UIControl.class]) {
            [(UIControl *)sub sendActionsForControlEvents:UIControlEventTouchUpInside];
            return;
        }
    }
}

static NSString *visibleText(UILabel *label) {
    NSString *text = label.text.length ? label.text : label.attributedText.string;
    return [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
}

static BOOL viewInside(UIView *view, UIView *ancestor) {
    if (!ancestor) return NO;
    for (UIView *walk = view; walk; walk = walk.superview) {
        if (walk == ancestor) return YES;
    }
    return NO;
}

static void hideChrome(UIView *view) {
    if (!view) return;
    if (view.alpha != 0) view.alpha = 0;
    view.accessibilityElementsHidden = YES;
}

void SGRPlayerPlaceGrabber(UIView *player) {
    if (!player) return;
    UIView *grabber = objc_getAssociatedObject(player, &kGrabberKey);
    if (!grabber) {
        grabber = [UIView new];
        grabber.userInteractionEnabled = NO;
        grabber.accessibilityElementsHidden = YES;
        grabber.backgroundColor = [UIColor colorWithWhite:1 alpha:0.42];
        grabber.layer.cornerRadius = 2.5;
        grabber.layer.cornerCurve = kCACornerCurveContinuous;
        objc_setAssociatedObject(player, &kGrabberKey, grabber, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (grabber.superview != player) [player addSubview:grabber];
    else if (player.subviews.lastObject != grabber) [player bringSubviewToFront:grabber];
    grabber.bounds = CGRectMake(0, 0, 36, 5);
    // Apple Music sits the grabber just under the status bar, about 12pt into the safe area.
    CGFloat y = MAX(player.safeAreaInsets.top - 10, 12);
    grabber.center = CGPointMake(CGRectGetMidX(player.bounds), y);
    grabber.hidden = SGRPlayerLyricsOpen() && player.bounds.size.width > player.bounds.size.height;
    grabber.alpha = 1;
}

static void musicHeader(UIViewController *unit) {
    UIView *host = unit.viewIfLoaded;
    if (!host) return;
    SGHideLiquidGlassIn(host);

    UIView *minBtn = SGRFindByIdentifier(host, @"now-playing-minimize-button", &kCloseKey);
    if (minBtn) {
        minBtn.alpha = 0;
        minBtn.userInteractionEnabled = YES;
        minBtn.accessibilityElementsHidden = NO;
    }

    UIView *moreBtn = SGRFindByIdentifier(host, @"Context menu", &kMoreKey);
    // The Music app keeps ⋯ beside the title, so the header copy stays hittable only as a fallback.
    if (moreBtn) {
        moreBtn.alpha = 0;
        moreBtn.userInteractionEnabled = YES;
    }

    UIView *named = SGRFindByIdentifier(host, @"now-playing-context*", &kContextIdKey);
    if (named) {
        hideChrome(named);
        UIView *anchor = named;
        while (anchor.superview && anchor.superview != host) anchor = anchor.superview;
        if (anchor.superview == host && anchor != minBtn && anchor != moreBtn) hideChrome(anchor);
    }

    // The playlist name is often just the name, with no "Playing from" prefix, and it sat in a pill
    // over the grabber. Every header label that is not inside a button goes.
    SGForEachView(host, ^(UIView *view) {
        if (view == host) return;
        if (viewInside(view, minBtn) || viewInside(view, moreBtn)) return;
        if ([view isKindOfClass:UILabel.class]) {
            NSString *text = visibleText((UILabel *)view);
            if (text.length) SGListeningRememberContext(text);
            hideChrome(view);
            return;
        }
        NSString *name = NSStringFromClass(view.class);
        if ([name containsString:@"Marquee"] || [view.accessibilityIdentifier hasPrefix:@"now-playing-context"]) hideChrome(view);
    });

    UIView *player = host;
    while (player.superview && player.bounds.size.height < player.superview.bounds.size.height - 1) player = player.superview;
    SGRPlayerPlaceGrabber(player.window ? player : host);
}

%hook _TtC20NowPlaying_ModesImpl18HeaderElementsUnit
- (void)viewDidLayoutSubviews {
    %orig;
    watchMore((UIViewController *)self);
    musicHeader((UIViewController *)self);
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    SGRequireClasses(@[@"_TtC20NowPlaying_ModesImpl18HeaderElementsUnit"]);
}
