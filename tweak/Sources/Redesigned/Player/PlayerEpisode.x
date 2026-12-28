// Podcast and audiobook now playing: Spotify draws a full-bleed episode surface, and the music
// player's title, progress and transport then land on top of it. Music stays on its own path.
// Episodes get the same square artwork, title under it, progress, skip 15/30 and footer.
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Shared/Player/PlayerState.h"
#import "Player.h"

static const CGFloat kEpisodeCoverMin = 160;
static __weak UIView *sg_episodeArt;
static CGRect sg_episodeSquare;

BOOL SGRPlayerIsEpisode(void) {
    NSString *uri = SGURIString(SGPlayerState().track.URI);
    return [uri hasPrefix:@"spotify:episode:"] || [uri hasPrefix:@"spotify:show:"];
}

static UIView *playerOf(UIView *view) {
    UIView *player = view;
    while (player.superview && player.bounds.size.height < 600) player = player.superview;
    return player.bounds.size.height >= 600 ? player : nil;
}

static CGRect musicSquareIn(UIView *player) {
    CGFloat side = MIN(player.bounds.size.width - 48, player.bounds.size.height * 0.42);
    side = MAX(220, side);
    CGFloat x = round((player.bounds.size.width - side) / 2);
    CGFloat y = round(MAX(player.safeAreaInsets.top + 28, 72));
    return CGRectMake(x, y, side, side);
}

static UIView *largestArtIn(UIView *root) {
    __block UIView *best = nil;
    __block CGFloat bestArea = 0;
    SGForEachView(root, ^(UIView *view) {
        if (view.hidden || view.alpha < 0.05) return;
        CGFloat w = view.bounds.size.width, h = view.bounds.size.height;
        if (w < kEpisodeCoverMin || h < kEpisodeCoverMin) return;
        NSString *name = NSStringFromClass(view.class);
        BOOL art = [view isKindOfClass:UIImageView.class]
            || [name containsString:@"ImageView"]
            || [name containsString:@"CoverArt"]
            || [name containsString:@"Video"]
            || [name containsString:@"Artwork"];
        if (!art) return;
        CGFloat area = w * h;
        if (area > bestArea) {
            bestArea = area;
            best = view;
        }
    });
    return best;
}

static UIView *episodeArtIn(UIView *player) {
    UIView *list = SGRPlayerCoverList();
    if (list) {
        UIView *art = largestArtIn(list);
        if (art) return art;
    }
    static Class vertical, video, legacy, cell;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        vertical = NSClassFromString(@"_TtC28NowPlaying_ContentLayersImpl31VerticalVideoCellImplementation");
        video = NSClassFromString(@"_TtC22NowPlaying_ElementsKit14VideoElementUI");
        legacy = NSClassFromString(@"_TtC28NowPlaying_ContentLayersImpl22LegacyCoverArtCellImpl");
        cell = NSClassFromString(@"_TtC28NowPlaying_ContentLayersImpl16CoverArtCellImpl");
    });
    __block UIView *found = nil;
    SGForEachView(player, ^(UIView *view) {
        if (found || view.hidden) return;
        if ((vertical && [view isKindOfClass:vertical]) || (video && [view isKindOfClass:video])
            || (legacy && [view isKindOfClass:legacy]) || (cell && [view isKindOfClass:cell])) {
            found = largestArtIn(view) ?: view;
        }
    });
    return found ?: largestArtIn(player);
}

static void styleSquare(UIView *art) {
    if (!art) return;
    art.layer.cornerRadius = SGRRadiusArtwork;
    art.layer.cornerCurve = kCACornerCurveContinuous;
    art.clipsToBounds = YES;
    art.hidden = NO;
    art.alpha = 1;
}

static BOOL isCoverList(UIView *view) {
    return [view isKindOfClass:UICollectionView.class] && view == SGRPlayerCoverList();
}

static void hideMusicCovers(UIView *player) {
    UIView *list = SGRPlayerCoverList();
    if (!list) return;
    list.alpha = 0;
    list.accessibilityElementsHidden = YES;
    list.userInteractionEnabled = NO;
}

static void fitIntoSquare(UIView *art, UIView *player, CGRect square) {
    if (!art || !player) return;
    UIView *mover = art;
    for (UIView *walk = art; walk && walk != player; walk = walk.superview) {
        if ([walk isKindOfClass:UICollectionViewCell.class] || walk.bounds.size.width >= player.bounds.size.width - 2) {
            mover = walk;
            break;
        }
    }
    CGRect drawn = [mover convertRect:mover.bounds toView:player];
    if (drawn.size.width < 8 || drawn.size.height < 8) return;
    CGFloat scale = MIN(square.size.width / drawn.size.width, square.size.height / drawn.size.height);
    CGFloat tx = CGRectGetMidX(square) - CGRectGetMidX(drawn);
    CGFloat ty = CGRectGetMidY(square) - CGRectGetMidY(drawn);
    CGAffineTransform transform = CGAffineTransformConcat(CGAffineTransformMakeScale(scale, scale),
                                                         CGAffineTransformMakeTranslation(tx, ty));
    if (!CGAffineTransformEqualToTransform(mover.transform, transform)) mover.transform = transform;
    mover.clipsToBounds = YES;
    styleSquare(art);
    sg_episodeArt = art;
    sg_episodeSquare = square;
}

void SGRPlayerLayoutEpisode(UIView *player) {
    if (!player || player.bounds.size.height < 600 || !SGRPlayerIsEpisode() || SGRPlayerLyricsOpen()) return;
    CGRect square = musicSquareIn(player);
    hideMusicCovers(player);
    UIView *art = episodeArtIn(player);
    if (art) fitIntoSquare(art, player, square);
    else sg_episodeSquare = square;
    SGForEachView(player, ^(UIView *view) {
        if (view == art || (art && ([art isDescendantOfView:view] || [view isDescendantOfView:art]))) return;
        if (SGRPlayerCoverList() && (view == SGRPlayerCoverList() || [view isDescendantOfView:SGRPlayerCoverList()])) return;
        CGRect frame = [view convertRect:view.bounds toView:player];
        if (frame.size.width < 160 || frame.size.height < 160 || frame.size.height > player.bounds.size.height * 0.7) return;
        if (CGRectGetMidY(frame) > CGRectGetMaxY(square) + 24) return;
        NSString *name = NSStringFromClass(view.class);
        if ([view isKindOfClass:UIImageView.class] || [name containsString:@"Image"] || [name containsString:@"Cover"]
            || [name containsString:@"Video"] || [name containsString:@"Artwork"]) {
            view.alpha = 0;
            view.userInteractionEnabled = NO;
        }
    });

    static char kSliderKey, kPlayKey;
    UIView *slider = SGRFindByIdentifier(player, @"SPTNowPlayingSliderV2", &kSliderKey);
    UIView *play = SGRFindByIdentifier(player, @"SPTNowPlayingPlayButton", &kPlayKey);
    if (slider) {
        slider.hidden = NO;
        slider.alpha = 1;
        slider.userInteractionEnabled = YES;
        for (UIView *walk = slider.superview; walk && walk != player; walk = walk.superview) {
            walk.hidden = NO;
            if (walk.alpha < 0.05) walk.alpha = 1;
        }
    }
    if (play) {
        play.hidden = NO;
        play.alpha = 1;
    }

    // A leftover episode marquee was running through the transport.
    SGForEachView(player, ^(UIView *view) {
        NSString *name = NSStringFromClass(view.class);
        if (![name containsString:@"Marquee"] && ![view isKindOfClass:UILabel.class]) return;
        NSString *ident = view.accessibilityIdentifier ?: @"";
        if (isCoverList(view) || [view isDescendantOfView:SGRPlayerCoverList()]) return;
        if ([ident isEqualToString:@"now-playing-title-label"]
            || [ident isEqualToString:@"now-playing-subtitle-label"]
            || [ident containsString:@"now-playing-time"]) return;
        CGRect frame = [view convertRect:view.bounds toView:player];
        if (CGRectGetMinY(frame) < CGRectGetMaxY(square) - 8) return;
        if (CGRectGetMinY(frame) > player.bounds.size.height - 160) return;
        UIView *title = SGRFindByIdentifier(player, @"now-playing-title-label", &kSliderKey);
        if (title && (view == title || [view isDescendantOfView:title] || [title isDescendantOfView:view])) return;
        if (frame.size.width > player.bounds.size.width * 0.45 && frame.size.height < 36) {
            view.alpha = 0;
            view.accessibilityElementsHidden = YES;
        }
    });
}

CGRect SGRPlayerEpisodeCoverFrameIn(UIView *host) {
    if (!host || !SGRPlayerIsEpisode()) return CGRectNull;
    if (sg_episodeArt.window) return [host convertRect:sg_episodeArt.bounds fromView:sg_episodeArt];
    if (!CGRectIsEmpty(sg_episodeSquare) && host.bounds.size.height >= 600) return sg_episodeSquare;
    UIView *player = playerOf(host) ?: host;
    return musicSquareIn(player);
}

%hook _TtC28NowPlaying_ContentLayersImpl31VerticalVideoCellImplementation
- (void)layoutSubviews {
    %orig;
    if (!SGRPlayerIsEpisode()) return;
    UIView *player = playerOf((UIView *)self);
    if (player) SGRPlayerLayoutEpisode(player);
}
%end

%hook _TtC22NowPlaying_ElementsKit14VideoElementUI
- (void)layoutSubviews {
    %orig;
    if (!SGRPlayerIsEpisode()) return;
    UIView *player = playerOf((UIView *)self);
    if (player) SGRPlayerLayoutEpisode(player);
}
%end

%hook _TtC28NowPlaying_ContentLayersImpl22LegacyCoverArtCellImpl
- (void)layoutSubviews {
    %orig;
    if (!SGRPlayerIsEpisode()) return;
    UIView *player = playerOf((UIView *)self);
    if (player) SGRPlayerLayoutEpisode(player);
}
%end

%ctor {
    if (!SGRedesignedUI()) return;
    %init;
}
