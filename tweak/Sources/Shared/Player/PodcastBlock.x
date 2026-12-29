// Podcasts are not supported. An episode that starts is paused at once, so nothing keeps playing, and
// the alert says so. Songs are left alone.
#import "Core/SGCore.h"
#import "Headers/SPTPlayer.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/Player/PlayerState.h"

static NSString *sg_blockedURI;
static BOOL sg_alertUp;

static BOOL podcastURI(NSString *uri) {
    return [uri hasPrefix:@"spotify:episode:"] || [uri hasPrefix:@"spotify:show:"];
}

static UIViewController *topController(void) {
    UIWindow *window = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        for (UIWindow *candidate in ((UIWindowScene *)scene).windows) {
            if (candidate.isKeyWindow) { window = candidate; break; }
        }
        if (window) break;
    }
    UIViewController *controller = window.rootViewController;
    while (controller.presentedViewController) controller = controller.presentedViewController;
    return controller;
}

static BOOL showUnsupported(void) {
    if (sg_alertUp) return YES;
    UIViewController *host = topController();
    if (!host) return NO;
    sg_alertUp = YES;
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"Vexora Spotify"
                                                                   message:@"Vexora Spotify doesn't support them."
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleDefault handler:^(UIAlertAction *action) {
        (void)action;
        sg_alertUp = NO;
    }]];
    [host presentViewController:alert animated:YES completion:nil];
    return YES;
}

static void stopPodcast(SPTPlayerState *state) {
    NSString *uri = SGURIString(state.track.URI);
    if (!podcastURI(uri)) {
        sg_blockedURI = nil;
        return;
    }
    id player = SGKaraokePlayer();
    if ([player respondsToSelector:@selector(pause:)] && (!state.isPaused || SGPlayerIsPlaying())) {
        [player pause:nil];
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
