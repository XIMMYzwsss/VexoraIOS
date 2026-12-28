// Player redesign: the header is the Music app's. A grabber sits at the top of the player, Spotify's
// minimize chevron and playlist line go, and the ⋯ moves to the title row. Swipe down still dismisses
// the player, and the chevron stays hittable in the leading corner. No glass is drawn on any of it.
#import <math.h>
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Shared/Player/SpeedPitch.h"
#import "Player.h"
#import "Shared/ListeningStats/ListeningStats.h"

static char kCloseKey, kMoreKey, kGrabberKey, kContextIdKey, kMoreGlyphKey;
static __weak UIView *sg_moreButton;
static __weak UIView *sg_morePlayer;
static __weak UIView *sg_moreHolder;
static CGFloat sg_musicShift;
static BOOL sg_openingMore;

static UIView *findMore(UIView *root);

static void showSpotifyMore(UIView *more) {
    if (!more) return;
    for (UIView *walk = more; walk; walk = walk.superview) {
        walk.hidden = NO;
        walk.userInteractionEnabled = YES;
        if (walk.alpha < 0.05) walk.alpha = 1;
        UIResponder *owner = walk.nextResponder;
        if ([owner isKindOfClass:UIViewController.class]
            && [NSStringFromClass(owner.class) containsString:@"HeaderElementsUnit"]) break;
    }
    more.hidden = NO;
    more.alpha = 1;
    more.userInteractionEnabled = YES;
    more.accessibilityElementsHidden = NO;
}

UIView *SGRPlayerSpotifyMore(UIView *player) {
    if (sg_moreButton && sg_moreButton.window) return sg_moreButton;
    return findMore(player);
}

// The title-row copy never opened the menu: it was a stand-in that tried to fire Spotify's hidden
// button, and the title view and the lyrics overlay sat on top of that stand-in. Spotify's own
// button works, so it is moved beside the title and left as the control the finger actually hits.
// On an episode the ⋯ moves alone, so no chip or row it shares a holder with comes along onto the title.
static UIView *episodeMoreHolder(UIView *more, UIView *player) {
    UIView *holder = more;
    for (UIView *view = more; view && view != player; view = view.superview) {
        if (view.clipsToBounds) view.clipsToBounds = NO;
        if (view.hidden) view.hidden = NO;
        if (!view.userInteractionEnabled) view.userInteractionEnabled = YES;
        UIView *parent = view.superview;
        if (holder != view || !parent || parent == player) continue;
        UIResponder *owner = parent.nextResponder;
        if ([owner isKindOfClass:UIViewController.class] && ((UIViewController *)owner).viewIfLoaded == parent) continue;
        if (parent.bounds.size.width > more.bounds.size.width + 24 || parent.bounds.size.height > more.bounds.size.height + 24) continue;
        holder = parent;
    }
    return holder;
}

void SGRPlayerPlaceMoreBesideTitle(UIView *player) {
    if (!player) return;
    UIView *more = SGRPlayerSpotifyMore(player);
    if (!more) return;
    sg_moreButton = more;
    showSpotifyMore(more);
    UIView *holder = more;
    if (SGRPlayerIsEpisode()) {
        UIView *whole = SGRPlayerEpisodeView(player);
        if (whole) player = whole;
        if (!more.window || ![more isDescendantOfView:player]) {
            UIView *found = findMore(player);
            if (!found) return;
            more = sg_moreButton = found;
            showSpotifyMore(more);
        }
        holder = episodeMoreHolder(more, player);
        UIView *stale = sg_moreHolder;
        if (stale && stale != holder && [holder isDescendantOfView:stale]) stale.transform = CGAffineTransformIdentity;
    } else {
        for (UIView *view = more; view && view != player; view = view.superview) {
            view.clipsToBounds = NO;
            view.hidden = NO;
            view.userInteractionEnabled = YES;
            if ([view.superview isKindOfClass:UIStackView.class]) holder = view;
        }
    }
    static char kTitleKey;
    UIView *title = SGRFindByIdentifier(player, @"now-playing-title-label", &kTitleKey);
    CGFloat midY = title && title.bounds.size.height > 8
        ? CGRectGetMidY([title convertRect:title.bounds toView:player])
        : player.bounds.size.height * 0.62;
    CGPoint target = CGPointMake(player.bounds.size.width - 28, midY);
    CGPoint drawn = [more convertPoint:CGPointMake(CGRectGetMidX(more.bounds), CGRectGetMidY(more.bounds)) toView:player];
    drawn.x -= holder.transform.tx;
    drawn.y -= holder.transform.ty;
    CGAffineTransform move = CGAffineTransformMakeTranslation(round(target.x - drawn.x), round(target.y - drawn.y));
    if (!CGAffineTransformEqualToTransform(holder.transform, move)) holder.transform = move;
    if (sg_moreHolder && sg_moreHolder != holder && !SGRPlayerIsEpisode() && [sg_moreHolder isDescendantOfView:holder]) {
        sg_moreHolder.transform = CGAffineTransformIdentity;
        drawn = [more convertPoint:CGPointMake(CGRectGetMidX(more.bounds), CGRectGetMidY(more.bounds)) toView:player];
        drawn.x -= holder.transform.tx;
        drawn.y -= holder.transform.ty;
        holder.transform = CGAffineTransformMakeTranslation(round(target.x - drawn.x), round(target.y - drawn.y));
    }
    sg_moreHolder = holder;
}

static void watchMore(UIViewController *unit) {
    UIView *host = unit.viewIfLoaded;
    if (!host) return;
    UIView *player = host;
    while (player.superview && player.bounds.size.height < player.superview.bounds.size.height - 1) player = player.superview;
    UIView *more = findMore(player.window ? player : host);
    if (!more) more = findMore(host);
    if (!more) {
        static BOOL logged;
        if (!logged) {
            logged = YES;
            SGLog(@"redesign player: more button not found in %@, left as Spotify's", NSStringFromClass(host.class));
        }
        return;
    }
    sg_moreButton = more;
    SGPlayerMenuWatchMoreButton(more);
    SGRPlayerMenuWatchMoreButton(more);
}

BOOL SGRPlayerMoreIsOpening(void) {
    return sg_openingMore;
}

UIView *SGRPlayerMoreGlyph(UIView *player) {
    if (!player) return nil;
    for (UIView *view in player.subviews) {
        if ([view isKindOfClass:NSClassFromString(@"SGRGlyphButton")] && [view.accessibilityLabel isEqualToString:@"More"]) return view;
    }
    return objc_getAssociatedObject(player, &kMoreGlyphKey);
}

static void fireSpotifyMore(UIView *more) {
    if (!more) return;
    __block UIControl *control = [more isKindOfClass:UIControl.class] ? (UIControl *)more : nil;
    if (!control) {
        SGForEachView(more, ^(UIView *view) {
            if (!control && [view isKindOfClass:UIControl.class]) control = (UIControl *)view;
        });
    }
    if (control) {
        control.enabled = YES;
        control.userInteractionEnabled = YES;
        if (!SGRFire(control)) [control accessibilityActivate];
    } else if (![more accessibilityActivate]) {
        SGRActivate(more);
    }
}

void SGRPlayerTapMore(void) {
    UIView *more = sg_moreButton;
    if (more && !more.window) more = nil;
    if (more && sg_morePlayer && more != sg_morePlayer && ![more isDescendantOfView:sg_morePlayer]) more = nil;
    if (!more && sg_morePlayer) more = findMore(sg_morePlayer);
    if (!more && sg_morePlayer.window) more = findMore(sg_morePlayer.window);
    if (more) {
        sg_moreButton = more;
        SGPlayerMenuWatchMoreButton(more);
        SGRPlayerMenuWatchMoreButton(more);
    }
    if (!more) {
        SGLog(@"redesign player: ⋯ tapped, Spotify more button missing");
        return;
    }
    sg_openingMore = YES;
    for (UIView *walk = more; walk; walk = walk.superview) {
        walk.hidden = NO;
        walk.userInteractionEnabled = YES;
    }
    more.userInteractionEnabled = YES;
    more.hidden = NO;
    more.alpha = 1;
    SGRPlayerMenuNoteMoreTap(more);
    fireSpotifyMore(more);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        sg_openingMore = NO;
        showSpotifyMore(more);
    });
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
    grabber.bounds = CGRectMake(0, 0, 54, 5);
    grabber.layer.cornerRadius = 2.5;
    // Measured on the Apple Music shot: the grabber sits about 51pt down, just under the status bar.
    CGFloat y = MAX(player.safeAreaInsets.top - 8, 51);
    grabber.center = CGPointMake(CGRectGetMidX(player.bounds), y);
    grabber.hidden = SGRPlayerLyricsOpen() && player.bounds.size.width > player.bounds.size.height;
    grabber.alpha = 1;
}

CGFloat SGRPlayerMusicShift(void) {
    return sg_musicShift;
}

void SGRPlayerUpdateMusicShift(UIView *player) {
    if (!player) {
        sg_musicShift = 0;
        return;
    }
    if (SGRPlayerLyricsOpen()) return;
    static char kTitleMeasureKey;
    UIView *title = SGRFindByIdentifier(player, @"now-playing-title-label", &kTitleMeasureKey);
    if (!title || title.bounds.size.height < 8 || SGRPlayerIsTransitioning()) return;
    CGRect drawn = [title convertRect:title.bounds toView:player];
    if (CGRectGetMinY(drawn) < 40) return;
    // Take out the shift already on the title unit, not the last value we meant to apply.
    CGFloat applied = 0;
    for (UIView *view = title; view; view = view.superview) {
        UIResponder *owner = view.nextResponder;
        if (![owner isKindOfClass:UIViewController.class] || ((UIViewController *)owner).viewIfLoaded != view) continue;
        if (![NSStringFromClass(owner.class) containsString:@"InformationElementsUnit"]) continue;
        applied = view.transform.ty;
        break;
    }
    CGFloat currentTop = CGRectGetMinY(drawn) - applied;
    CGFloat target = player.bounds.size.height * 0.555;
    if (SGRPlayerSquareCoverShown()) {
        CGRect cover = SGRPlayerCoverFrameIn(player);
        if (CGRectIsNull(cover) || cover.size.height < 80) return;
        target = CGRectGetMaxY(cover) + 18;
    }
    CGFloat shift = round(target - currentTop);
    if (shift > 40) shift = 40;
    if (shift < -150) shift = -150;
    sg_musicShift = shift;
}

static UIView *findMore(UIView *root) {
    if (!root) return nil;
    UIView *more = SGRFindByIdentifier(root, @"Components.UI.ContextMenuButtonNowPlayingView", &kMoreKey);
    if (!more) more = SGRFindByIdentifier(root, @"Context menu", &kMoreKey);
    if (more) return more;
    __block UIView *found = nil;
    SGForEachView(root, ^(UIView *view) {
        if (found || [NSStringFromClass(view.class) containsString:@"SGRGlyphButton"]) return;
        NSString *name = NSStringFromClass(view.class);
        NSString *label = view.accessibilityLabel.lowercaseString ?: @"";
        NSString *ident = view.accessibilityIdentifier.lowercaseString ?: @"";
        if ([name containsString:@"ContextMenuButtonNowPlaying"]
            || [ident containsString:@"contextmenubuttonnowplaying"]
            || [ident containsString:@"context menu"] || [ident containsString:@"contextmenu"]
            || [label isEqualToString:@"more"] || [label containsString:@"context menu"]
            || [label containsString:@"more options"]) found = view;
    });
    return found;
}

void SGRPlayerStripTopChrome(UIView *player) {
    if (!player) return;
    sg_morePlayer = player;
    UIView *more = findMore(player);
    if (more) {
        sg_moreButton = more;
        SGPlayerMenuWatchMoreButton(more);
        SGRPlayerMenuWatchMoreButton(more);
        showSpotifyMore(more);
    }
    UIView *minimize = SGRFindByIdentifier(player, @"now-playing-minimize-button", &kCloseKey);
    if (minimize) {
        minimize.alpha = 0;
        minimize.userInteractionEnabled = YES;
    }

    CGFloat band = player.safeAreaInsets.top + 96;
    SGForEachView(player, ^(UIView *view) {
        if (view == player) return;
        for (UIView *walk = view; walk; walk = walk.superview) {
            if ([NSStringFromClass(walk.class) containsString:@"SGRPlayerLyricsOverlay"]) return;
        }
        NSString *ident = view.accessibilityIdentifier ?: @"";
        if ([ident isEqualToString:@"now-playing-title-label"] || [ident isEqualToString:@"now-playing-subtitle-label"]) return;
        if ([ident isEqualToString:@"Components.UI.ShuffleButton"] || [ident isEqualToString:@"Nowplaying-RepeatButton"]
            || [ident isEqualToString:@"Components.ConnectButtonOutputSwitcher"] || [ident isEqualToString:@"QueueButtonNowPlaying"]
            || [ident isEqualToString:@"nowplaying-audio-video-switch-button"] || [ident isEqualToString:@"nowplaying-npv-musicvideos-switch"]) return;
        BOOL inTitle = NO;
        for (UIView *walk = view; walk; walk = walk.superview) {
            if ([walk.accessibilityIdentifier isEqualToString:@"npv.bottomStackView"]) {
                inTitle = YES;
                break;
            }
            UIResponder *owner = walk.nextResponder;
            if ([owner isKindOfClass:UIViewController.class] && [NSStringFromClass(owner.class) containsString:@"InformationElementsUnit"]) {
                inTitle = YES;
                break;
            }
            if ([owner isKindOfClass:UIViewController.class] && [NSStringFromClass(owner.class) containsString:@"FloatingElementsUnit"]) {
                inTitle = YES;
                break;
            }
        }
        if (inTitle) return;
        if ([ident isEqualToString:@"now-playing-minimize-button"]) {
            view.alpha = 0;
            return;
        }
        if (sg_moreButton && (view == sg_moreButton || [view isDescendantOfView:sg_moreButton] || [sg_moreButton isDescendantOfView:view])) {
            showSpotifyMore(sg_moreButton);
            return;
        }
        CGRect frame = [view convertRect:view.bounds toView:player];
        if (CGRectGetMidY(frame) > band || frame.size.height < 2) return;
        BOOL text = [view isKindOfClass:UILabel.class] || [NSStringFromClass(view.class) containsString:@"Marquee"];
        NSString *label = view.accessibilityLabel.lowercaseString ?: @"";
        if ([ident containsString:@"audio-video"] || [ident containsString:@"musicvideos-switch"]
            || [label containsString:@"switch to video"] || [label containsString:@"switch to audio"]) return;
        BOOL pill = frame.size.height <= 40 && frame.size.width >= 72 && frame.size.width <= player.bounds.size.width - 70
            && fabs(CGRectGetMidX(frame) - CGRectGetMidX(player.bounds)) < 36;
        BOOL ours = [view isKindOfClass:NSClassFromString(@"SGRGlyphButton")];
        BOOL topButton = !ours && [view isKindOfClass:UIControl.class] && frame.size.width <= 52 && frame.size.height <= 52
            && CGRectGetMinX(frame) < 64;
        if (text || pill || topButton) {
            if (text && [view isKindOfClass:UILabel.class]) {
                NSString *value = visibleText((UILabel *)view);
                if (value.length) SGListeningRememberContext(value);
            }
            view.alpha = 0;
            if (topButton) view.userInteractionEnabled = NO;
            if (pill || text) view.accessibilityElementsHidden = YES;
        }
    });

    // The header unit itself: hide every child so a pill that is not a label still goes.
    SGForEachView(player, ^(UIView *view) {
        UIResponder *owner = view.nextResponder;
        if (![owner isKindOfClass:UIViewController.class] || ((UIViewController *)owner).viewIfLoaded != view) return;
        if (![NSStringFromClass(owner.class) containsString:@"HeaderElementsUnit"]) return;
        for (UIView *child in view.subviews) {
            if (child == objc_getAssociatedObject(player, &kGrabberKey)) continue;
            if (sg_moreButton && (child == sg_moreButton || [sg_moreButton isDescendantOfView:child])) {
                showSpotifyMore(sg_moreButton);
                if (SGRPlayerIsEpisode() && child != sg_moreButton) {
                    UIView *alone = episodeMoreHolder(sg_moreButton, view);
                    for (UIView *walk = alone; walk && walk != view; walk = walk.superview) {
                        for (UIView *sibling in walk.superview.subviews) {
                            if (sibling == walk || sibling.bounds.size.width < 8) continue;
                            if (sibling.alpha != 0) sibling.alpha = 0;
                            sibling.userInteractionEnabled = NO;
                        }
                    }
                }
                continue;
            }
            child.alpha = 0;
            child.userInteractionEnabled = NO;
        }
    });

    SGRPlayerPlaceGrabber(player);
    SGRPlayerPlaceMoreBesideTitle(player);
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

    UIView *moreBtn = findMore(host);
    if (moreBtn) {
        sg_moreButton = moreBtn;
        showSpotifyMore(moreBtn);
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
    SGRPlayerStripTopChrome(player.window ? player : host);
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
