// Podcasts are not supported. An episode that starts is paused at once, so nothing keeps playing, and
// a plain notice says so. Songs are left alone.
#import "Core/SGCore.h"
#import "Headers/SPTPlayer.h"
#import "Shared/Gestures/Gestures.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/Player/PlayerState.h"

static NSString *sg_blockedURI;
static BOOL sg_noticeUp;

static BOOL podcastURI(NSString *uri) {
    return [uri hasPrefix:@"spotify:episode:"] || [uri hasPrefix:@"spotify:show:"];
}

static UIWindow *keyWindow(void) {
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *candidate in ((UIWindowScene *)scene).windows) {
            if (candidate.isKeyWindow) return candidate;
        }
    }
    return nil;
}

static void pausePodcast(void) {
    SGPlayerPause();
    SGPausePlayback();
    id player = SGKaraokePlayer();
    if ([player respondsToSelector:@selector(pause:)]) [player pause:nil];
}

@interface SGPodcastNotice : UIView
@end

@implementation SGPodcastNotice
- (void)dismiss {
    sg_noticeUp = NO;
    [self removeFromSuperview];
}
@end

static BOOL showUnsupported(void) {
    if (sg_noticeUp) return YES;
    UIWindow *window = keyWindow();
    if (!window) return NO;
    sg_noticeUp = YES;

    SGPodcastNotice *notice = [[SGPodcastNotice alloc] initWithFrame:window.bounds];
    notice.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    notice.backgroundColor = [UIColor colorWithWhite:0 alpha:0.45];

    UIView *card = [UIView new];
    card.backgroundColor = [UIColor colorWithWhite:0.12 alpha:1];
    card.layer.cornerRadius = 18;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.translatesAutoresizingMaskIntoConstraints = NO;
    [notice addSubview:card];

    UILabel *title = [UILabel new];
    title.text = @"Vexora Spotify";
    title.textColor = UIColor.whiteColor;
    title.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    title.textAlignment = NSTextAlignmentCenter;
    title.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:title];

    UILabel *message = [UILabel new];
    message.text = @"Vexora Spotify doesn't support them.";
    message.textColor = [UIColor colorWithWhite:1 alpha:0.72];
    message.font = [UIFont systemFontOfSize:15];
    message.textAlignment = NSTextAlignmentCenter;
    message.numberOfLines = 0;
    message.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:message];

    UIButton *ok = [UIButton buttonWithType:UIButtonTypeSystem];
    [ok setTitle:@"OK" forState:UIControlStateNormal];
    [ok setTitleColor:UIColor.whiteColor forState:UIControlStateNormal];
    ok.titleLabel.font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    ok.backgroundColor = [UIColor colorWithWhite:1 alpha:0.14];
    ok.layer.cornerRadius = 12;
    ok.layer.cornerCurve = kCACornerCurveContinuous;
    ok.translatesAutoresizingMaskIntoConstraints = NO;
    [ok addTarget:notice action:@selector(dismiss) forControlEvents:UIControlEventTouchUpInside];
    [card addSubview:ok];

    [NSLayoutConstraint activateConstraints:@[
        [card.centerXAnchor constraintEqualToAnchor:notice.centerXAnchor],
        [card.centerYAnchor constraintEqualToAnchor:notice.centerYAnchor],
        [card.widthAnchor constraintEqualToConstant:280],
        [title.topAnchor constraintEqualToAnchor:card.topAnchor constant:20],
        [title.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:18],
        [title.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-18],
        [message.topAnchor constraintEqualToAnchor:title.bottomAnchor constant:8],
        [message.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:18],
        [message.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-18],
        [ok.topAnchor constraintEqualToAnchor:message.bottomAnchor constant:16],
        [ok.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:18],
        [ok.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-18],
        [ok.heightAnchor constraintEqualToConstant:44],
        [ok.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-16],
    ]];
    [window addSubview:notice];
    return YES;
}

static void stopPodcast(SPTPlayerState *state) {
    NSString *uri = SGURIString(state.track.URI);
    if (!podcastURI(uri)) {
        sg_blockedURI = nil;
        return;
    }
    pausePodcast();
    for (NSNumber *delay in @[@0.15, @0.4, @0.9, @1.6]) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay.doubleValue * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (!podcastURI(SGURIString(SGPlayerState().track.URI))) return;
            if (!SGPlayerState().isPaused || SGPlayerIsPlaying()) pausePodcast();
        });
    }
    if ([sg_blockedURI isEqualToString:uri]) return;
    if (!showUnsupported()) return;
    sg_blockedURI = uri;
}

@interface SGPodcastBlocker : NSObject <SGPlayerStateObserver>
@end

@implementation SGPodcastBlocker
- (void)playerStateDidChange:(SPTPlayerState *)state {
    dispatch_async(dispatch_get_main_queue(), ^{
        stopPodcast(state);
    });
}
@end

static SGPodcastBlocker *sg_podcastBlocker;

%ctor {
    %init;
    sg_podcastBlocker = [SGPodcastBlocker new];
    SGAddPlayerStateObserver(sg_podcastBlocker);
}
