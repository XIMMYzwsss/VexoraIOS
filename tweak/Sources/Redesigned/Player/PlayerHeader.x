// Player redesign: the header is the Music app's. A grabber sits at the top, the ⋯ stays on the
// trailing side, and Spotify's minimize chevron and "Playing from" line go, so the cover can sit
// under a quiet top the way the screenshots show. Swipe down still dismisses the player, and the
// chevron stays hittable in the leading corner. No glass is drawn on any of it.
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Shared/Player/SpeedPitch.h"
#import "Player.h"
#import "Shared/ListeningStats/ListeningStats.h"

static char kCloseKey, kMoreKey, kGrabberKey, kContextIdKey;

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
    SGPlayerMenuWatchMoreButton(more);
    SGRPlayerMenuWatchMoreButton(more);
    more.alpha = 1;
    more.hidden = NO;
    more.userInteractionEnabled = YES;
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

static void musicHeader(UIViewController *unit) {
    UIView *host = unit.viewIfLoaded;
    if (!host) return;
    SGHideLiquidGlassIn(host);

    UIView *minBtn = SGRFindByIdentifier(host, @"now-playing-minimize-button", &kCloseKey);
    // Hidden to the eye, still the dismiss control in that corner.
    if (minBtn) {
        minBtn.alpha = 0;
        minBtn.userInteractionEnabled = YES;
        minBtn.accessibilityElementsHidden = NO;
    }

    UIView *moreBtn = SGRFindByIdentifier(host, @"Context menu", &kMoreKey);
    UIView *named = SGRFindByIdentifier(host, @"now-playing-context*", &kContextIdKey);
    if (named) {
        hideChrome(named);
        UIView *anchor = named;
        while (anchor.superview && anchor.superview != host) anchor = anchor.superview;
        if (anchor.superview == host && anchor != minBtn && anchor != moreBtn) hideChrome(anchor);
    }

    SGForEachView(host, ^(UIView *view) {
        if (![view isKindOfClass:UILabel.class]) return;
        UILabel *label = (UILabel *)view;
        if (viewInside(label, minBtn) || viewInside(label, moreBtn)) return;
        NSString *text = visibleText(label);
        if (text.length < 2) return;
        NSString *lower = text.lowercaseString;
        if ([lower hasPrefix:@"playing"] || [lower containsString:@"playing from"]) {
            SGListeningRememberContext(text);
            hideChrome(label);
            UIView *anchor = label;
            while (anchor.superview && anchor.superview != host) anchor = anchor.superview;
            if (anchor.superview == host && anchor != minBtn && anchor != moreBtn) hideChrome(anchor);
        }
    });

    UIView *grabber = objc_getAssociatedObject(host, &kGrabberKey);
    if (!grabber) {
        grabber = [UIView new];
        grabber.userInteractionEnabled = NO;
        grabber.accessibilityElementsHidden = YES;
        grabber.backgroundColor = [UIColor colorWithWhite:1 alpha:0.38];
        grabber.layer.cornerRadius = 2.5;
        grabber.layer.cornerCurve = kCACornerCurveContinuous;
        objc_setAssociatedObject(host, &kGrabberKey, grabber, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    if (grabber.superview != host) [host addSubview:grabber];
    else if (host.subviews.lastObject != grabber) [host bringSubviewToFront:grabber];
    CGFloat width = 36, height = 5;
    grabber.bounds = CGRectMake(0, 0, width, height);
    grabber.center = CGPointMake(CGRectGetMidX(host.bounds), MAX(10, host.safeAreaInsets.top > 0 ? 8 : 12));
    grabber.hidden = NO;
    grabber.alpha = 1;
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
