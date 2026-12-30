// Podcast and audiobook now playing. Spotify gives episodes a shorter player view and a chapter slider of
// their own, so the music layout left the rows bunched in the upper half of the screen and on top of each
// other. Episodes are laid out here against the whole screen, from the footer up. Music stays on its own path.
#import <math.h>
#import <AVFoundation/AVFoundation.h>
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Shared/Player/PlayerState.h"
#import "Player.h"

static NSString *const kScrollList = @"scrolling_npv_collection_view_accessibility_identifier";

static __weak UIView *sg_player, *sg_stage;
static __weak UIView *sg_info, *sg_duration, *sg_controls, *sg_footer, *sg_floating;
static __weak UIView *sg_hiddenList;
static NSHashTable<UIView *> *sg_moved, *sg_unclipped;
static BOOL sg_laying;
static BOOL sg_videoShowing;
static BOOL sg_videoWanted;
static CGRect sg_episodeSquare;

BOOL SGRPlayerEpisodeVideoShowing(void) {
    return sg_videoShowing;
}

BOOL SGRPlayerIsEpisode(void) {
    NSString *uri = SGURIString(SGPlayerState().track.URI);
    return [uri hasPrefix:@"spotify:episode:"] || [uri hasPrefix:@"spotify:show:"];
}

static NSString *unitName(UIView *view) {
    UIResponder *owner = view.nextResponder;
    if (![owner isKindOfClass:UIViewController.class] || ((UIViewController *)owner).viewIfLoaded != view) return nil;
    return NSStringFromClass(owner.class);
}

static UIView *nowPlayingViewOf(UIView *view) {
    static Class controller;
    if (!controller) controller = NSClassFromString(@"_TtC19NowPlaying_ViewImpl24NowPlayingViewController");
    for (UIView *walk = view; walk; walk = walk.superview) {
        UIResponder *owner = walk.nextResponder;
        if (controller && [owner isKindOfClass:controller] && ((UIViewController *)owner).viewIfLoaded == walk) return walk;
        if ([walk.accessibilityIdentifier isEqualToString:kScrollList] && walk != view) {
            UIView *cell = view;
            while (cell.superview && cell.superview != walk) cell = cell.superview;
            return cell;
        }
    }
    return sg_player.window && [view isDescendantOfView:sg_player] ? sg_player : nil;
}

// The full-screen view the player sits in. It moves with the player while it is pulled down.
static UIView *stageOf(UIView *player) {
    UIWindow *window = player.window;
    if (!window) return nil;
    CGFloat full = window.bounds.size.height - 2;
    UIView *fallback = nil;
    for (UIView *walk = player; walk && walk != window; walk = walk.superview) {
        if ([walk.accessibilityIdentifier isEqualToString:kScrollList]) {
            UIView *outer = walk.superview;
            if (outer && outer != window && outer.bounds.size.height >= full) return outer;
            return walk;
        }
        if (!fallback && walk.bounds.size.height >= full && ![walk isKindOfClass:UIScrollView.class]) fallback = walk;
    }
    return fallback ?: player;
}

UIView *SGRPlayerEpisodeView(UIView *view) {
    return SGRPlayerIsEpisode() ? nowPlayingViewOf(view) : nil;
}

UIView *SGRPlayerEpisodeStage(UIView *view) {
    if (!SGRPlayerIsEpisode()) return nil;
    UIView *player = nowPlayingViewOf(view);
    return player ? stageOf(player) : nil;
}

// Spotify keeps an episode's now playing view about 600pt tall on a full screen. Stretch that
// surface, and any short holder under the full stage, so the rows and taps have the whole player.
void SGRPlayerExpandEpisodeSurface(UIView *view) {
    if (!view.window || !SGRPlayerIsEpisode() || SGRPlayerIsTransitioning()) return;
    UIWindow *window = view.window;
    UIView *player = nowPlayingViewOf(view) ?: view;
    CGFloat full = window.bounds.size.height;
    for (UIView *walk = player; walk && walk != window; walk = walk.superview) {
        CGFloat height = walk.bounds.size.height;
        if (height >= full - 2) break;
        if (height < 300) continue;
        CGRect frame = walk.frame;
        CGRect inWindow = walk.superview ? [walk.superview convertRect:frame toView:window] : frame;
        CGFloat want = full - inWindow.origin.y;
        if (want > frame.size.height + 1) {
            frame.size.height = want;
            walk.frame = frame;
        }
        if (walk.clipsToBounds) walk.clipsToBounds = NO;
    }
}

static BOOL shownIn(UIView *view, UIView *root) {
    for (UIView *walk = view; walk && walk != root; walk = walk.superview) {
        if (walk.hidden || walk.alpha < 0.05) return NO;
    }
    return YES;
}

static NSHashTable<UIView *> *sg_hiddenVideo;

static BOOL brokenVideo(UIView *root) {
    if (!root) return NO;
    __block BOOL found = NO;
    SGForEachView(root, ^(UIView *view) {
        if (found || view.hidden || view.alpha < 0.05) return;
        NSString *label = view.accessibilityLabel.lowercaseString ?: @"";
        NSString *text = [view isKindOfClass:UILabel.class] ? (((UILabel *)view).text.lowercaseString ?: @"") : @"";
        NSString *blob = [label stringByAppendingFormat:@" %@", text];
        if ([blob containsString:@"error"] || [blob containsString:@"unavailable"] || [blob containsString:@"can't play"]
            || [blob containsString:@"cannot play"] || [blob containsString:@"try again"] || [blob containsString:@"failed"]) {
            found = YES;
        }
    });
    return found;
}

static BOOL layerHasReadyVideo(CALayer *layer) {
    if (!layer) return NO;
    if ([layer isKindOfClass:AVPlayerLayer.class] && ((AVPlayerLayer *)layer).readyForDisplay) return YES;
    for (CALayer *sub in layer.sublayers) {
        if (layerHasReadyVideo(sub)) return YES;
    }
    return NO;
}

static BOOL layerHasPlayer(CALayer *layer) {
    if (!layer) return NO;
    if ([layer isKindOfClass:AVPlayerLayer.class]) return YES;
    for (CALayer *sub in layer.sublayers) {
        if (layerHasPlayer(sub)) return YES;
    }
    return NO;
}

// A player layer that never drew a frame is the broken video surface, not a picture to show.
static BOOL videoReady(UIView *root) {
    if (!root) return NO;
    __block BOOL found = NO;
    SGForEachView(root, ^(UIView *view) {
        if (found || view.hidden || view.bounds.size.width < 80 || view.bounds.size.height < 80) return;
        if (layerHasReadyVideo(view.layer)) found = YES;
    });
    return found;
}

static BOOL videoSurfaceView(UIView *view) {
    NSString *name = NSStringFromClass(view.class);
    if ([name containsString:@"AudioVideoSwitch"] || [name containsString:@"MusicPodcastSwitcher"]) return NO;
    return [name containsString:@"Video"] || [name containsString:@"AVPlayer"] || layerHasPlayer(view.layer);
}

static void rememberHiddenVideo(UIView *view) {
    if (!sg_hiddenVideo) sg_hiddenVideo = [NSHashTable weakObjectsHashTable];
    [sg_hiddenVideo addObject:view];
    view.alpha = 0;
    view.userInteractionEnabled = NO;
}

static void hideBrokenVideo(UIView *root) {
    if (!root) return;
    SGForEachView(root, ^(UIView *view) {
        if (view.hidden || view.bounds.size.width < 40) return;
        NSString *label = view.accessibilityLabel.lowercaseString ?: @"";
        NSString *text = [view isKindOfClass:UILabel.class] ? (((UILabel *)view).text.lowercaseString ?: @"") : @"";
        NSString *name = NSStringFromClass(view.class);
        NSString *blob = [NSString stringWithFormat:@"%@ %@ %@", label, text, name.lowercaseString];
        BOOL labeled = [blob containsString:@"error"] || [blob containsString:@"unavailable"] || [blob containsString:@"can't play"]
            || [blob containsString:@"cannot play"] || [blob containsString:@"try again"];
        BOOL failedSurface = videoSurfaceView(view) && view.bounds.size.width >= 80 && view.bounds.size.height >= 80
            && !layerHasReadyVideo(view.layer);
        if (labeled || failedSurface) rememberHiddenVideo(view);
    });
}

static void showReadyVideo(UIView *root) {
    if (!root) return;
    for (UIView *view in sg_hiddenVideo.allObjects) {
        if (![view isDescendantOfView:root] && view != root) continue;
        view.alpha = 1;
        view.userInteractionEnabled = YES;
        [sg_hiddenVideo removeObject:view];
    }
}

static BOOL episodeVideoShowing(UIView *player, UIView *stage) {
    if (brokenVideo(player) || brokenVideo(stage)) {
        sg_videoWanted = NO;
        return NO;
    }
    if (videoReady(player) || videoReady(stage)) {
        sg_videoWanted = NO;
        return YES;
    }
    return NO;
}

void SGRPlayerEpisodeRevealVideo(void) {
    // Switch to video stays Spotify's button. Showing the cover list before a frame is ready puts the
    // broken-image surface over the controls.
    sg_videoWanted = NO;
}

static void findUnits(UIView *player) {
    __block UIView *info = nil, *duration = nil, *controls = nil, *footer = nil, *floating = nil;
    SGForEachView(player, ^(UIView *view) {
        NSString *name = unitName(view);
        if (!name || ![name containsString:@"NowPlaying_ModesImpl"]) return;
        if (view.hidden || view.bounds.size.width < 100) return;
        if ([name hasSuffix:@"InformationElementsUnit"]) { if (!info || view.bounds.size.height > 1) info = view; }
        else if ([name hasSuffix:@"DurationElementUnit"]) { if (!duration || view.bounds.size.height > 1) duration = view; }
        else if ([name hasSuffix:@"PlaybackControlsElementsUnit"]) { if (!controls || view.bounds.size.height > 1) controls = view; }
        else if ([name hasSuffix:@"FooterElementsUnit"]) { if (!footer || view.bounds.size.height > 1) footer = view; }
        else if ([name hasSuffix:@"FloatingElementsUnit"]) { if (!floating || view.bounds.size.height > 1) floating = view; }
    });
    sg_info = info;
    sg_duration = duration;
    sg_controls = controls;
    sg_footer = footer;
    sg_floating = floating;
}

static UIView *byIdentifier(UIView *root, NSArray<NSString *> *identifiers) {
    __block UIView *found = nil;
    SGForEachView(root, ^(UIView *view) {
        if (found || view.bounds.size.width < 4 || view.bounds.size.height < 2) return;
        NSString *ident = view.accessibilityIdentifier;
        if (ident && [identifiers containsObject:ident] && shownIn(view, root)) found = view;
    });
    return found;
}

// What a unit actually draws, in the stage's coordinates, without the empty padding around it.
static CGRect drawnIn(UIView *unit, UIView *stage) {
    __block CGRect content = CGRectNull;
    CGRect own = [unit convertRect:unit.bounds toView:stage];
    SGForEachView(unit, ^(UIView *view) {
        if (view == unit) return;
        CGSize size = view.bounds.size;
        if (size.width < 2 || size.height < 2 || size.height > 140) return;
        NSString *name = NSStringFromClass(view.class);
        BOOL drawn = [view isKindOfClass:UILabel.class] || [view isKindOfClass:UIImageView.class]
            || [view isKindOfClass:UIControl.class] || [view isKindOfClass:UISlider.class]
            || [name containsString:@"Icon"] || [name containsString:@"Slider"] || [name containsString:@"Scrubber"]
            || [name containsString:@"Marquee"] || [name containsString:@"Button"] || [name containsString:@"Glyph"]
            || [name containsString:@"Segment"] || [name containsString:@"Progress"]
            || (size.height <= 8 && size.width > unit.bounds.size.width * 0.5);
        if (!drawn || !shownIn(view, unit)) return;
        if ([view isKindOfClass:UILabel.class]) {
            UILabel *label = (UILabel *)view;
            if (!label.text.length && !label.attributedText.length) return;
        }
        CGRect frame = [view convertRect:view.bounds toView:stage];
        if (CGRectGetMaxY(frame) < CGRectGetMinY(own) - 40 || CGRectGetMinY(frame) > CGRectGetMaxY(own) + 40) return;
        content = CGRectUnion(content, frame);
    });
    return content;
}

static CGRect contentIn(UIView *unit, UIView *stage) {
    CGRect content = drawnIn(unit, stage);
    return CGRectIsNull(content) ? [unit convertRect:unit.bounds toView:stage] : content;
}

static void moveUnit(UIView *unit, CGFloat from, CGFloat to) {
    if (!unit) return;
    CGAffineTransform transform = CGAffineTransformMakeTranslation(0, round(unit.transform.ty + (to - from)));
    if (fabs(transform.ty - unit.transform.ty) >= 1 || unit.transform.tx != 0 || unit.transform.a != 1) unit.transform = transform;
    [sg_moved addObject:unit];
}

static NSMapTable<CALayer *, CALayer *> *sg_masks;
static NSMapTable<UIView *, UIView *> *sg_maskViews;
static NSMapTable<CALayer *, NSNumber *> *sg_raised;
static NSMapTable<UIView *, NSNumber *> *sg_covered;
static NSMapTable<UIView *, NSNumber *> *sg_coveredTouch;
static NSHashTable<CALayer *> *sg_unmasked;

static void unmask(CALayer *layer) {
    if (layer.masksToBounds) {
        layer.masksToBounds = NO;
        [sg_unmasked addObject:layer];
    }
    CALayer *mask = layer.mask;
    if (mask) {
        if (![sg_masks objectForKey:layer]) [sg_masks setObject:mask forKey:layer];
        layer.mask = nil;
    }
}

static void unclip(UIView *view, UIView *stage) {
    for (UIView *walk = view; walk && walk != stage; walk = walk.superview) {
        if (walk.clipsToBounds) {
            walk.clipsToBounds = NO;
            [sg_unclipped addObject:walk];
        }
        UIView *maskView = walk.maskView;
        if (maskView) {
            if (![sg_maskViews objectForKey:walk]) [sg_maskViews setObject:maskView forKey:walk];
            walk.maskView = nil;
        }
    }
    for (CALayer *layer = view.layer; layer && layer != stage.layer; layer = layer.superlayer) unmask(layer);
}

static void cover(UIView *view) {
    if (!view) return;
    if (![sg_covered objectForKey:view]) [sg_covered setObject:@(view.alpha) forKey:view];
    if (sg_coveredTouch && ![sg_coveredTouch objectForKey:view]) [sg_coveredTouch setObject:@(view.userInteractionEnabled) forKey:view];
    if (view.alpha != 0) view.alpha = 0;
    // Alpha 0 still takes the touch. The rows drawn over this view never see it.
    if (view.userInteractionEnabled) view.userInteractionEnabled = NO;
}

static void raiseBranch(UIView *view) {
    CALayer *layer = view.layer;
    if (![sg_raised objectForKey:layer]) [sg_raised setObject:@(layer.zPosition) forKey:layer];
    CGFloat top = layer.zPosition;
    for (CALayer *sibling in layer.superlayer.sublayers) {
        if (sibling != layer && sibling.zPosition >= top) top = sibling.zPosition + 1;
    }
    if (layer.zPosition != top) layer.zPosition = top;
}

static BOOL holdsField(UIView *view) {
    UIView *field = (UIView *)SGRPlayerField();
    return field && (view == field || [field isDescendantOfView:view]);
}

// Spotify keeps an episode's player shorter than the screen and draws its scroll cards, a tap-to-scroll
// strip and a mask over the room under it. The rows moved down into that room have to show through.
static void uncover(UIView *player, UIView *stage, UIView *rows) {
    if (!rows) return;
    unclip(rows, stage);
    CGFloat playerBottom = CGRectGetMaxY([player convertRect:player.bounds toView:stage]);
    CGFloat stageWidth = stage.bounds.size.width;
    static Class tapToScroll;
    if (!tapToScroll) tapToScroll = NSClassFromString(@"_TtC21NowPlaying_ScrollImpl28NPVTapToScrollViewController");

    for (UIView *walk = rows; walk && walk != stage; walk = walk.superview) {
        UIView *parent = walk.superview;
        if (!parent) break;
        BOOL list = [parent.accessibilityIdentifier isEqualToString:kScrollList];
        if (parent != stage || list) raiseBranch(walk);
        if (list) {
            UIScrollView *scroll = (UIScrollView *)parent;
            if (@available(iOS 26.0, *)) {
                if (!scroll.bottomEdgeEffect.hidden) scroll.bottomEdgeEffect.hidden = YES;
            }
        }
        CGFloat branchBottom = CGRectGetMaxY([walk convertRect:walk.bounds toView:stage]);
        for (UIView *sibling in parent.subviews) {
            if (sibling == walk || sibling.hidden || holdsField(sibling)) continue;
            NSString *name = NSStringFromClass(sibling.class);
            if ([name hasPrefix:@"SGR"]) continue;
            UIResponder *owner = sibling.nextResponder;
            if (tapToScroll && [owner isKindOfClass:tapToScroll]) {
                cover(sibling);
                sibling.userInteractionEnabled = NO;
                continue;
            }
            CGRect frame = [sibling convertRect:sibling.bounds toView:stage];
            if (frame.size.width < stageWidth * 0.5 || frame.size.height < 1) continue;
            CGFloat edge = list ? branchBottom : playerBottom;
            if (CGRectGetMinY(frame) < edge - 24) continue;
            if ([name containsString:@"Switch"]) continue;
            if (sg_videoShowing) {
                UIView *covers = SGRPlayerCoverList();
                if ([name containsString:@"Video"] || [name containsString:@"AVPlayer"] || holdsField(sibling)) continue;
                if (covers && (sibling == covers || [sibling isDescendantOfView:covers] || [covers isDescendantOfView:sibling])) continue;
            }
            if (list || parent == stage || [name containsString:@"Gradient"] || [name containsString:@"Mask"]
                || [name containsString:@"Scrim"] || [name containsString:@"Shad"] || [name containsString:@"Overlay"]
                || (sibling.backgroundColor && CGColorGetAlpha(sibling.backgroundColor.CGColor) > 0.05)) {
                cover(sibling);
            }
        }
    }

    if (tapToScroll) {
        UIResponder *owner = player.nextResponder;
        while (owner && ![NSStringFromClass(owner.class) hasSuffix:@"NPVScrollViewController"]) owner = owner.nextResponder;
        if (![owner isKindOfClass:UIViewController.class]) return;
        UIViewController *scroll = (UIViewController *)owner;
        for (UIViewController *child in scroll.childViewControllers) {
            if ([child isKindOfClass:tapToScroll]) {
                cover(child.viewIfLoaded);
                child.viewIfLoaded.userInteractionEnabled = NO;
            }
        }
    }
}

static void restoreEpisode(void) {
    sg_videoWanted = NO;
    sg_videoShowing = NO;
    for (UIView *view in sg_hiddenVideo.allObjects) {
        view.alpha = 1;
        view.userInteractionEnabled = YES;
    }
    sg_hiddenVideo = nil;
    if (!sg_moved && !sg_unclipped && !sg_hiddenList && !sg_covered) return;
    for (UIView *view in sg_moved.allObjects) view.transform = CGAffineTransformIdentity;
    for (UIView *view in sg_unclipped.allObjects) view.clipsToBounds = YES;
    for (CALayer *layer in sg_unmasked.allObjects) layer.masksToBounds = YES;
    for (CALayer *layer in sg_masks.keyEnumerator.allObjects) {
        if (!layer.mask) layer.mask = [sg_masks objectForKey:layer];
    }
    for (UIView *view in sg_maskViews.keyEnumerator.allObjects) {
        if (!view.maskView) view.maskView = [sg_maskViews objectForKey:view];
    }
    for (CALayer *layer in sg_raised.keyEnumerator.allObjects) layer.zPosition = [sg_raised objectForKey:layer].doubleValue;
    for (UIView *view in sg_covered.keyEnumerator.allObjects) view.alpha = [sg_covered objectForKey:view].doubleValue;
    for (UIView *view in sg_coveredTouch.keyEnumerator.allObjects) view.userInteractionEnabled = [sg_coveredTouch objectForKey:view].boolValue;
    sg_unmasked = nil;
    sg_masks = nil;
    sg_maskViews = nil;
    sg_raised = nil;
    sg_covered = nil;
    sg_coveredTouch = nil;
    UIView *list = sg_hiddenList;
    if (list) {
        list.alpha = 1;
        list.userInteractionEnabled = YES;
        list.accessibilityElementsHidden = NO;
    }
    UIView *covers = SGRPlayerCoverList();
    if (covers) covers.userInteractionEnabled = YES;
    sg_hiddenList = nil;
    sg_moved = nil;
    sg_unclipped = nil;
    UIView *footer = sg_footer;
    sg_info = sg_duration = sg_controls = sg_footer = sg_floating = nil;
    [footer setNeedsLayout];
}

void SGRPlayerLayoutEpisode(UIView *view) {
    if (!SGRPlayerIsEpisode()) {
        restoreEpisode();
        return;
    }
    if (sg_laying || !view.window || SGRPlayerIsTransitioning() || SGRPlayerLyricsOpen()) return;
    SGRPlayerExpandEpisodeSurface(view);
    UIView *player = nowPlayingViewOf(view);
    if (!player || player.bounds.size.height < 300) return;
    UIView *stage = stageOf(player);
    if (!stage) return;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        SGLog(@"redesign player: episode surface %.0fx%.0f, stage %.0fx%.0f", player.bounds.size.width, player.bounds.size.height,
              stage.bounds.size.width, stage.bounds.size.height);
    });
    sg_laying = YES;
    sg_player = player;
    sg_stage = stage;
    if (!sg_moved) sg_moved = [NSHashTable weakObjectsHashTable];
    if (!sg_unclipped) sg_unclipped = [NSHashTable weakObjectsHashTable];
    if (!sg_unmasked) sg_unmasked = [NSHashTable weakObjectsHashTable];
    if (!sg_masks) sg_masks = [NSMapTable weakToStrongObjectsMapTable];
    if (!sg_maskViews) sg_maskViews = [NSMapTable weakToStrongObjectsMapTable];
    if (!sg_raised) sg_raised = [NSMapTable weakToStrongObjectsMapTable];
    if (!sg_covered) sg_covered = [NSMapTable weakToStrongObjectsMapTable];
    if (!sg_coveredTouch) sg_coveredTouch = [NSMapTable weakToStrongObjectsMapTable];

    findUnits(player);
    UIView *info = sg_info, *duration = sg_duration, *controls = sg_controls, *footer = sg_footer, *floating = sg_floating;

    sg_videoShowing = episodeVideoShowing(player, stage);
    if (sg_videoShowing) {
        showReadyVideo(player);
        showReadyVideo(stage);
    } else {
        hideBrokenVideo(player);
        hideBrokenVideo(stage);
    }
    UIView *list = SGRPlayerCoverList();
    if (list && !sg_videoShowing) {
        if (list.alpha != 0) list.alpha = 0;
        list.userInteractionEnabled = NO;
        list.accessibilityElementsHidden = YES;
        sg_hiddenList = list;
    } else if (list && sg_videoShowing) {
        if (list.alpha < 0.05) list.alpha = 1;
        list.hidden = NO;
        list.userInteractionEnabled = YES;
        list.accessibilityElementsHidden = NO;
        if (list.layer.mask) list.layer.mask = nil;
        sg_hiddenList = nil;
    }

    UIWindow *window = player.window;
    CGRect bounds = stage.bounds;
    CGFloat top = CGRectGetMinY(bounds);
    CGFloat height = MIN(bounds.size.height, window.bounds.size.height);
    CGFloat width = bounds.size.width;
    CGFloat safeTop = window.safeAreaInsets.top, safeBottom = window.safeAreaInsets.bottom;
    BOOL compact = height < 740;

    for (UIView *unit in @[info ?: NSNull.null, duration ?: NSNull.null, controls ?: NSNull.null, footer ?: NSNull.null, floating ?: NSNull.null]) {
        if (![unit isKindOfClass:UIView.class]) continue;
        unclip(unit, stage);
        if (unit.alpha < 0.05) unit.alpha = 1;
    }

    // Footer, just over the home indicator as on the music player.
    CGFloat footerMiddle = top + height - MAX(safeBottom + 36, 48);
    if (footer) {
        CGFloat now = [footer convertPoint:CGPointMake(CGRectGetMidX(footer.bounds), CGRectGetMidY(footer.bounds)) toView:stage].y;
        moveUnit(footer, now, footerMiddle);
    }

    // Transport.
    BOOL volume = SGRPlayerVolumeOn();
    CGFloat playMiddle = footerMiddle - (volume ? (compact ? 128 : 146) : (compact ? 92 : 104));
    CGFloat playTop = playMiddle - 32;
    if (controls) {
        UIView *play = byIdentifier(controls, @[@"SPTNowPlayingPlayButton", @"SPTNowPlayingPlayButtonV2", @"nowplaying-play-button"]);
        CGRect row = play ? [play convertRect:play.bounds toView:stage] : contentIn(controls, stage);
        moveUnit(controls, CGRectGetMidY(row), playMiddle);
        playTop = playMiddle - MIN(MAX(row.size.height, 44), 72) / 2;
    }

    // Progress, with its times and chapter name.
    CGFloat durationBottom = playTop - (compact ? 18 : 26);
    CGFloat durationTop = durationBottom - 44;
    if (duration) {
        CGRect row = contentIn(duration, stage);
        CGFloat rowHeight = MIN(MAX(row.size.height, 30), 96);
        moveUnit(duration, CGRectGetMaxY(row), durationBottom);
        durationTop = durationBottom - rowHeight;
    }

    // Title and show.
    CGFloat infoBottom = durationTop - (compact ? 16 : 22);
    CGFloat infoTop = infoBottom - 50;
    if (info) {
        UIView *title = byIdentifier(info, @[@"now-playing-title-label"]);
        UIView *artist = byIdentifier(info, @[@"now-playing-subtitle-label"]);
        CGRect row = CGRectNull;
        if (title) row = [title convertRect:title.bounds toView:stage];
        if (artist) row = CGRectUnion(row, [artist convertRect:artist.bounds toView:stage]);
        if (CGRectIsNull(row)) row = contentIn(info, stage);
        else {
            CGRect drawn = drawnIn(info, stage);
            if (!CGRectIsNull(drawn) && drawn.size.height < row.size.height + 50) row = CGRectUnion(row, drawn);
        }
        moveUnit(info, CGRectGetMaxY(row), infoBottom);
        infoTop = infoBottom - row.size.height;
    }

    // Switch to video and the other chips sit over the title.
    CGFloat above = infoTop;
    if (floating && floating.bounds.size.height > 1) {
        CGRect row = drawnIn(floating, stage);
        if (!CGRectIsNull(row) && row.size.height > 1 && row.size.height < 120) {
            CGFloat bottom = above - 14;
            moveUnit(floating, CGRectGetMaxY(row), bottom);
            above = bottom - row.size.height;
        }
    }

    // Anything else Spotify stacks with these rows goes over them too.
    UIView *stack = info.superview ?: controls.superview;
    if ([stack isKindOfClass:UIStackView.class]) {
        for (UIView *sibling in ((UIStackView *)stack).arrangedSubviews) {
            if (sibling == info || sibling == duration || sibling == controls || sibling == footer || sibling == floating) continue;
            if (sibling.hidden || sibling.alpha < 0.05 || sibling.bounds.size.height < 1) continue;
            if ((info && [info isDescendantOfView:sibling]) || (controls && [controls isDescendantOfView:sibling])
                || (duration && [duration isDescendantOfView:sibling]) || (footer && [footer isDescendantOfView:sibling])
                || (floating && [floating isDescendantOfView:sibling])) continue;
            CGRect row = drawnIn(sibling, stage);
            if (CGRectIsNull(row) || row.size.height > 120) continue;
            CGFloat bottom = above - 12;
            moveUnit(sibling, CGRectGetMaxY(row), bottom);
            above = bottom - row.size.height;
        }
    }

    // A switcher Spotify keeps outside those rows.
    __block UIView *switcher = nil;
    SGForEachView(player, ^(UIView *candidate) {
        if (switcher || candidate.bounds.size.height < 8 || candidate.bounds.size.height > 80) return;
        NSString *ident = candidate.accessibilityIdentifier ?: @"";
        NSString *name = NSStringFromClass(candidate.class);
        BOOL chip = [ident isEqualToString:@"nowplaying-audio-video-switch-button"] || [ident isEqualToString:@"nowplaying-npv-musicvideos-switch"]
            || [name hasSuffix:@"AudioVideoSwitchButton"] || [name hasSuffix:@"MusicPodcastSwitcherElementUI"];
        if (!chip || !shownIn(candidate, player)) return;
        for (UIView *walk = candidate; walk && walk != player; walk = walk.superview) {
            if ([sg_moved containsObject:walk] && walk != candidate) return;
        }
        switcher = candidate;
    });
    if (switcher) {
        for (UIView *walk = switcher; walk && walk != player; walk = walk.superview) {
            walk.hidden = NO;
            if (walk.alpha < 0.05) walk.alpha = 1;
            walk.userInteractionEnabled = YES;
        }
        CGRect row = [switcher convertRect:switcher.bounds toView:stage];
        if ([sg_moved containsObject:switcher] || CGRectGetMaxY(row) > above - 8) {
            unclip(switcher.superview, stage);
            CGFloat bottom = above - 14;
            moveUnit(switcher, CGRectGetMaxY(row), bottom);
            above = bottom - row.size.height;
        }
    }

    CGFloat room = above - (top + MAX(safeTop, 20) + 24) - 18;
    CGFloat side = MAX(120, MIN(width - 48, room));
    sg_episodeSquare = CGRectMake(CGRectGetMinX(bounds) + round((width - side) / 2), top + MAX(safeTop, 20) + 24, side, side);

    if (footer && controls && footer.superview) {
        SGRPlayerPlaceVolume(footer.superview, controls, footer, 28);
    }
    if (footer) SGRPlayerPlaceDeviceName(footer);
    uncover(player, stage, footer ?: controls ?: info);

    sg_laying = NO;
    SGRPlayerPlaceMoreBesideTitle(player);
    SGRPlayerPlaceControlReach(player);
}

// The rows an episode draws outside its own bounds, for the touches that land on them.
NSArray<UIView *> *SGRPlayerEpisodeRows(void) {
    NSMutableArray<UIView *> *rows = [NSMutableArray array];
    UIView *footer = sg_footer;
    for (UIView *sibling in footer.superview.subviews) {
        if ([NSStringFromClass(sibling.class) isEqualToString:@"SGRVolumeRow"]) [rows addObject:sibling];
    }
    for (UIView *unit in @[footer ?: NSNull.null, sg_controls ?: NSNull.null, sg_duration ?: NSNull.null,
                           sg_info ?: NSNull.null, sg_floating ?: NSNull.null]) {
        if ([unit isKindOfClass:UIView.class]) [rows addObject:unit];
    }
    for (UIView *unit in sg_moved.allObjects) {
        if (![rows containsObject:unit]) [rows addObject:unit];
    }
    return rows;
}

static BOOL videoControl(UIView *view) {
    NSString *ident = view.accessibilityIdentifier ?: @"";
    NSString *name = NSStringFromClass(view.class);
    NSString *label = view.accessibilityLabel.lowercaseString ?: @"";
    return [ident isEqualToString:@"nowplaying-audio-video-switch-button"]
        || [ident isEqualToString:@"nowplaying-npv-musicvideos-switch"]
        || [ident containsString:@"audio-video"]
        || [name hasSuffix:@"AudioVideoSwitchButton"]
        || [name hasSuffix:@"MusicPodcastSwitcherElementUI"]
        || [label containsString:@"switch to video"]
        || [label containsString:@"switch to audio"];
}

UIView *SGRPlayerEpisodeVideoHit(UIView *player, CGPoint inPlayer) {
    if (!player) return nil;
    __block UIView *found = nil;
    SGForEachView(player, ^(UIView *view) {
        if (found || view.hidden || view.alpha < 0.05 || !view.userInteractionEnabled) return;
        if (!videoControl(view)) return;
        CGPoint local = [view convertPoint:inPlayer fromView:player];
        if (![view pointInside:local withEvent:nil]) return;
        found = [view hitTest:local withEvent:nil] ?: view;
    });
    return found;
}

void SGRPlayerEpisodeVideoChanged(void) {
    if (!SGRPlayerIsEpisode()) return;
    if (sg_player.window) SGRPlayerLayoutEpisode(sg_player);
    else if (sg_stage.window) SGRPlayerLayoutEpisode(sg_stage);
}

CGRect SGRPlayerEpisodeCoverFrameIn(UIView *host) {
    if (!host || !SGRPlayerIsEpisode()) return CGRectNull;
    UIView *stage = sg_stage;
    if (stage.window && !CGRectIsEmpty(sg_episodeSquare)) return [host convertRect:sg_episodeSquare fromView:stage];
    CGFloat side = MAX(220, MIN(host.bounds.size.width - 48, host.bounds.size.height * 0.42));
    return CGRectMake(round((host.bounds.size.width - side) / 2), MAX(host.safeAreaInsets.top + 28, 72), side, side);
}

%hook _TtC21NowPlaying_ScrollImpl23NPVScrollViewController
- (void)viewDidLayoutSubviews {
    %orig;
    UIView *host = ((UIViewController *)self).viewIfLoaded;
    if (host && SGRPlayerIsEpisode()) SGRPlayerLayoutEpisode(host);
}
%end

%hook _TtC21NowPlaying_ScrollImpl28NPVTapToScrollViewController
- (void)viewDidLayoutSubviews {
    %orig;
    if (SGRPlayerIsEpisode()) {
        UIView *host = ((UIViewController *)self).viewIfLoaded;
        host.alpha = 0;
        host.userInteractionEnabled = NO;
    }
}
%end

@interface SGRPlayerEpisodeWatcher : NSObject <SGPlayerStateObserver>
@end

@implementation SGRPlayerEpisodeWatcher
- (void)playerStateDidChange:(SPTPlayerState *)state {
    dispatch_async(dispatch_get_main_queue(), ^{
        if (!SGRPlayerIsEpisode()) restoreEpisode();
        else if (sg_player.window) SGRPlayerLayoutEpisode(sg_player);
    });
}
@end

static SGRPlayerEpisodeWatcher *sg_episodeWatcher;

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
    sg_episodeWatcher = [SGRPlayerEpisodeWatcher new];
    SGAddPlayerStateObserver(sg_episodeWatcher);
}
