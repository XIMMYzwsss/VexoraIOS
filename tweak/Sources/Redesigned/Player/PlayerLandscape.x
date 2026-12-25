// Player redesign: the lyrics turn sideways with the phone onto a landscape screen of their own. The cover
// is on the left. The title, the artist and ⋯ sit at the top of the right side, with the lines under them,
// the way Apple Music lays landscape lyrics out. A tap on the cover turns the screen back to portrait,
// as VoiceOver's escape does, for a phone held flat or on its side; the screen stays shut then until the
// phone has stood upright again.
//
// Spotify's iPhone Info.plist allows portrait only. The app stays that way. The lyrics window is the
// one that turns: the delegate answers landscape for that window and portrait for every other.
#import <objc/runtime.h>
#import "Core/SGCore.h"
#import "Redesigned/Kit/SGRKit.h"
#import "Redesigned/Lyrics/SGRKaraokeView.h"
#import "Redesigned/Lyrics/LyricsLook.h"
#import "Shared/Lyrics/Lyrics.h"
#import "Shared/Player/PlayerState.h"
#import "Player.h"

static const CGFloat kSide = 32, kControlSide = 44;
static UIWindow *sg_window;
// Shut from the screen: turning the phone again does not reopen it until it has stood upright.
static BOOL sg_shut;

#pragma mark - the screen

@interface SGRLandscapeLyricsController : UIViewController <SGPlayerStateObserver>
@end

@implementation SGRLandscapeLyricsController {
    UIView *_wash;
    UIImageView *_cover;
    SGMarqueeLabel *_title, *_artist;
    UIStackView *_controls;
    UIButton *_play, *_close, *_more;
    UIView *_grabber;
    UIView *_stage;   // the lines' own view: the karaoke view dims every sibling it has
    SGRKaraokeView *_lyrics;
    NSTimer *_rest;
    UITapGestureRecognizer *_hide;   // only while the controls are up
    UIView *_shield;                 // only while they are not: the touch that brings them back
}

// Portrait once the screen is on its way out, or the scene could not turn back while it fades.
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return sg_window.rootViewController == self ? UIInterfaceOrientationMaskLandscape : UIInterfaceOrientationMaskPortrait;
}

- (BOOL)prefersStatusBarHidden {
    return YES;
}

- (BOOL)prefersHomeIndicatorAutoHidden {
    return YES;
}

// A glyph in a 44pt square, so the touch is as large as the default control whatever the glyph's size.
static UIButton *controlButton(NSString *symbol, CGFloat size, NSString *label, SEL action, id target) {
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    SGRStyleLyricsChromeButton(button, symbol, size, UIImageSymbolWeightBold);
    button.tintColor = UIColor.whiteColor;
    button.accessibilityLabel = label;
    [button addTarget:target action:action forControlEvents:UIControlEventTouchUpInside];
    [button.widthAnchor constraintEqualToConstant:kControlSide].active = YES;
    [button.heightAnchor constraintEqualToConstant:kControlSide].active = YES;
    return button;
}

// The title and the artist at the phone's text size, capped where the column still holds a cover.
- (void)applyFonts {
    _title.font = SGRFont(UIFontTextStyleTitle3, UIFontWeightBold, UIContentSizeCategoryExtraExtraExtraLarge);
    _artist.font = SGRFont(UIFontTextStyleCallout, UIFontWeightRegular, UIContentSizeCategoryExtraExtraExtraLarge);
}

- (void)traitCollectionDidChange:(UITraitCollection *)previous {
    [super traitCollectionDidChange:previous];
    [self applyFonts];
    [self.view setNeedsLayout];
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.blackColor;
    self.view.opaque = YES;

    // Lyrics sit on Trippy Cover, the same moving artwork as portrait lyrics.
    _wash = SGRPlayerMakeLyricsWash();
    _wash.frame = self.view.bounds;
    _wash.clipsToBounds = YES;
    _wash.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    SGRPlayerPaintLyricsWash(_wash);
    [self.view addSubview:_wash];
    NSString *identity = nil;
    UIImage *art = SGRNowPlayingArtwork(NULL, &identity);

    _cover = [UIImageView new];
    _cover.contentMode = UIViewContentModeScaleAspectFill;
    _cover.clipsToBounds = YES;
    _cover.layer.cornerRadius = SGRRadiusArtwork;
    _cover.layer.cornerCurve = kCACornerCurveContinuous;
    _cover.image = art;
    _cover.userInteractionEnabled = YES;
    [_cover addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(turnBack)]];
    [self.view addSubview:_cover];

    _grabber = [UIView new];
    _grabber.userInteractionEnabled = NO;
    _grabber.backgroundColor = [UIColor colorWithWhite:1 alpha:0.42];
    _grabber.layer.cornerRadius = 2.5;
    _grabber.layer.cornerCurve = kCACornerCurveContinuous;
    [self.view addSubview:_grabber];

    // A title or artist too long for the column scrolls, as the player's own do.
    _title = [SGMarqueeLabel new];
    _title.textColor = UIColor.whiteColor;
    _artist = [SGMarqueeLabel new];
    _artist.textColor = [UIColor colorWithWhite:1 alpha:0.6];
    [self applyFonts];
    [self.view addSubview:_title];
    [self.view addSubview:_artist];
    // Landscape lyrics keep the cover, the names and the lines. The ⋯ and the transport stay off this screen.
    _close = controlButton(@"arrow.down.right.and.arrow.up.left", 17, @"Exit full screen", @selector(turnBack), self);
    _close.hidden = YES;
    _more = controlButton(@"ellipsis", 18, @"More", @selector(openMore), self);
    _more.hidden = YES;
    _more.userInteractionEnabled = NO;
    _play = controlButton(@"pause.fill", 30, @"Pause", @selector(togglePlay), self);
    _controls = [[UIStackView alloc] initWithArrangedSubviews:@[
        controlButton(@"backward.fill", 24, @"Previous track", @selector(previous), self), _play,
        controlButton(@"forward.fill", 24, @"Next track", @selector(next), self),
    ]];
    _controls.hidden = YES;
    _controls.userInteractionEnabled = NO;

    _stage = [UIView new];
    _stage.backgroundColor = UIColor.clearColor;
    _stage.opaque = NO;
    [self.view addSubview:_stage];
    _lyrics = [[SGRKaraokeView alloc] initWithFrame:CGRectZero];
    _lyrics.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _lyrics.extrasEnabled = SGEnabled(SGRKeyPlayerTranslateButton);
    _lyrics.paintsBackdrop = NO;
    [_stage addSubview:_lyrics];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(backdropChanged) name:SGRLyricsLookDidChangeNotification object:nil];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(backdropChanged) name:SGRLyricsCoverColorsDidChangeNotification object:nil];
    __weak SGRLandscapeLyricsController *weakSelf = self;
    _lyrics.browsingBegan = ^{ [weakSelf rest]; };

    _hide = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(rest)];
    _hide.enabled = NO;
    _shield = [[UIView alloc] initWithFrame:self.view.bounds];
    _shield.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    _shield.accessibilityElementsHidden = YES;
    [_shield addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(wake)]];
    [_shield addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(wake)]];
    SGAddPlayerStateObserver(self);
    [self playerStateDidChange:SGPlayerState()];
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(artworkChanged)
                                               name:SGRNowPlayingArtworkDidChangeNotification object:nil];
    // The shield is hidden from VoiceOver, so turning it on brings the controls back and keeps them.
    [NSNotificationCenter.defaultCenter addObserver:self selector:@selector(wake)
                                               name:UIAccessibilityVoiceOverStatusDidChangeNotification object:nil];
    [self applyChrome];
}

- (void)dealloc {
    [NSNotificationCenter.defaultCenter removeObserver:self];
    [_rest invalidate];
}

- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    CGRect safe = UIEdgeInsetsInsetRect(self.view.bounds, self.view.safeAreaInsets);
    _grabber.bounds = CGRectMake(0, 0, 54, 5);
    _grabber.center = CGPointMake(CGRectGetMidX(self.view.bounds), CGRectGetMinY(safe) + 10);
    CGFloat left = CGRectGetMinX(safe) + kSide;
    CGFloat titleHeight = ceil(_title.font.lineHeight), artistHeight = ceil(_artist.font.lineHeight);
    CGFloat side = MIN(safe.size.height - 28, safe.size.width * 0.42);
    CGFloat top = CGRectGetMidY(safe) - side / 2 + 6;
    _cover.frame = CGRectMake(left, top, side, side);
    CGFloat linesLeft = CGRectGetMaxX(_cover.frame) + 28;
    CGFloat textTop = CGRectGetMinY(_cover.frame);
    CGFloat textWidth = MAX(40, CGRectGetMaxX(safe) - kSide - linesLeft);
    _title.frame = CGRectMake(linesLeft, textTop, textWidth, titleHeight);
    _artist.frame = CGRectMake(linesLeft, CGRectGetMaxY(_title.frame), textWidth, artistHeight);
    CGFloat stageY = CGRectGetMaxY(_artist.frame) + 18;
    CGFloat stageH = MAX(1, CGRectGetMaxY(safe) - 8 - stageY);
    _stage.frame = CGRectMake(linesLeft, stageY, CGRectGetMaxX(safe) - linesLeft, stageH);
    _lyrics.frame = _stage.bounds;
    _wash.hidden = NO;
    _wash.alpha = 1;
    _wash.clipsToBounds = YES;
    _wash.frame = self.view.bounds;
    SGRPlayerPaintLyricsWash(_wash);
    [self.view sendSubviewToBack:_wash];
}

- (void)applyChrome {
    UIColor *outline = SGRLyricsOutlineColor() ?: UIColor.whiteColor;
    _title.outlineColor = outline;
    _artist.outlineColor = outline;
    SGRRefreshLyricsChromeButton(_close);
    SGRRefreshLyricsChromeButton(_more);
    SGRRefreshLyricsChromeButton(_play);
    for (UIView *view in _controls.arrangedSubviews)
        if ([view isKindOfClass:UIButton.class]) SGRRefreshLyricsChromeButton((UIButton *)view);
}

- (void)backdropChanged {
    [self.view setNeedsLayout];
    [self applyChrome];
}

- (void)viewDidAppear:(BOOL)animated {
    [super viewDidAppear:animated];
    [self restartRest];
}

// The window comes up clear and fades in as the scene turns, so the screen is never seen laid out upright.
- (void)viewWillTransitionToSize:(CGSize)size withTransitionCoordinator:(id<UIViewControllerTransitionCoordinator>)coordinator {
    [super viewWillTransitionToSize:size withTransitionCoordinator:coordinator];
    UIWindow *window = self.view.window;
    if (!window || window != sg_window || size.width <= size.height) return;
    [coordinator animateAlongsideTransition:^(id<UIViewControllerTransitionCoordinatorContext> context) {
        window.alpha = 1;
    } completion:nil];
}

- (void)artworkChanged {
    NSString *identity = nil;
    UIImage *art = SGRNowPlayingArtwork(NULL, &identity);
    if (!art) return;
    // On the field's clock, so the cover and the colors behind it change as one.
    UIImageView *cover = _cover;
    [UIView transitionWithView:cover duration:SGRCrossfade options:UIViewAnimationOptionTransitionCrossDissolve
                    animations:^{ cover.image = art; } completion:nil];
    SGRPlayerPaintLyricsWash(_wash);
    [self.view setNeedsLayout];
}

- (void)playerStateDidChange:(SPTPlayerState *)state {
    if (!state) return;
    _title.text = state.track.trackTitle;
    _artist.text = state.track.artistName;
    SGRStyleLyricsChromeButton(_play, state.isPaused ? @"play.fill" : @"pause.fill", 30, UIImageSymbolWeightBold);
    _play.accessibilityLabel = state.isPaused ? @"Play" : @"Pause";
    SGRPlayerPaintLyricsWash(_wash);
    // A pause brings the controls back and keeps them; playing again, from here or anywhere, starts the
    // clock. The tap on the play button cannot: the state saying so arrives a beat after it.
    if (state.isPaused) [self setControlsShown:YES];
    else if (!_rest && !_shield.superview) [self restartRest];
}

#pragma mark - controls

- (id<SPTPlayer>)player {
    id player = SGKaraokePlayer();
    return [player conformsToProtocol:@protocol(SPTPlayer)] || [player respondsToSelector:@selector(pause:)] ? player : nil;
}

- (void)togglePlay {
    id<SPTPlayer> player = self.player;
    if (SGPlayerState().isPaused) [player resume:nil];
    else [player pause:nil];
    [self restartRest];
}

- (void)previous {
    [self.player skipToPreviousTrackWithOptions:nil];
    [self restartRest];
}

- (void)next {
    [self.player skipToNextTrackWithOptions:nil];
    [self restartRest];
}

- (void)turnBack {
    sg_shut = YES;
    SGRPlayerShowLandscape(NO);
}

- (void)openMore {
    UIWindow *window = sg_window;
    window.hidden = YES;
    SGRPlayerTapMore();
    [self waitForMenu:window tries:0];
}

- (void)waitForMenu:(UIWindow *)window tries:(NSInteger)tries {
    if (!window || window != sg_window) return;
    BOOL menuUp = NO;
    for (UIWindow *other in window.windowScene.windows) {
        if (other == window || other.hidden) continue;
        if (other.rootViewController.presentedViewController) menuUp = YES;
    }
    if (menuUp) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self waitForMenu:window tries:tries + 1];
        });
        return;
    }
    if (tries < 8) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self waitForMenu:window tries:tries + 1];
        });
        return;
    }
    window.hidden = NO;
}

// VoiceOver's two-finger scrub.
- (BOOL)accessibilityPerformEscape {
    [self turnBack];
    return YES;
}

// The lines on their own, unless VoiceOver needs the controls to be there.
- (void)rest {
}

- (void)wake {
    [self setControlsShown:YES];
}

- (void)setControlsShown:(BOOL)shown {
    [_rest invalidate];
    _rest = nil;
    _hide.enabled = NO;
    if (shown) [_shield removeFromSuperview];
    else if (!_shield.superview) {
        _shield.frame = self.view.bounds;
        [self.view addSubview:_shield];
    }
    // Back at a tap with the Kit's response, from where a fade out is; they go with the slow fade, as the
    // portrait player's do (PlayerLyrics.x).
    SGRAnimate(shown ? SGRMotionRespond : SGRMotionFade, ^{
        for (UIView *view in @[self->_title, self->_artist]) view.alpha = shown ? 1 : 0;
        self->_controls.alpha = 0;
        self->_close.alpha = 0;
        self->_more.alpha = 0;
        self->_lyrics.extrasHidden = !shown;
    }, nil);
    if (shown) [self restartRest];
}

- (void)restartRest {
    [_rest invalidate];
    _rest = nil;
}

@end

#pragma mark - turning

// Device landscape left is the interface's landscape right, and the other way round.
static UIInterfaceOrientationMask maskForDevice(UIDeviceOrientation orientation) {
    if (orientation == UIDeviceOrientationLandscapeLeft) return UIInterfaceOrientationMaskLandscapeRight;
    if (orientation == UIDeviceOrientationLandscapeRight) return UIInterfaceOrientationMaskLandscapeLeft;
    if (orientation == UIDeviceOrientationPortrait) return UIInterfaceOrientationMaskPortrait;
    return 0;
}

static UIInterfaceOrientationMask orientationsFor(id self, SEL _cmd, UIApplication *application, UIWindow *window) {
    (void)self; (void)_cmd; (void)application;
    if (window && window == sg_window) {
        UIInterfaceOrientationMask side = maskForDevice(UIDevice.currentDevice.orientation);
        return side ? side : UIInterfaceOrientationMaskLandscape;
    }
    return UIInterfaceOrientationMaskPortrait;
}

// The delegate's answer replaces the portrait-only Info.plist. The sideways lyrics window stays landscape;
// every other window stays portrait.
static void answerForOrientations(void) {
    static BOOL done;
    id delegate = UIApplication.sharedApplication.delegate;
    if (done || !delegate) return;
    done = YES;
    SEL selector = @selector(application:supportedInterfaceOrientationsForWindow:);
    Method method = class_getInstanceMethod([delegate class], selector);
    if (method) method_setImplementation(method, (IMP)orientationsFor);
    else class_addMethod([delegate class], selector, (IMP)orientationsFor, "Q@:@@");
    SGLog(@"redesign player: horizontal layout answer for %@", NSStringFromClass([delegate class]));
}

// A landscape window still clear when no turn is coming to fade it in.
static void reveal(UIWindow *window) {
    if (window && window == sg_window && window.alpha < 1) SGRAnimate(SGRMotionFade, ^{ window.alpha = 1; }, nil);
}

static BOOL appIsActive(void) {
    return UIApplication.sharedApplication.applicationState == UIApplicationStateActive;
}

static void requestOrientations(UIWindowScene *scene, UIInterfaceOrientationMask mask) {
    if (!scene || !appIsActive()) return;
    __weak UIWindow *window = sg_window;
    if (@available(iOS 16.0, *)) {
        UIWindowSceneGeometryPreferencesIOS *preferences = [[UIWindowSceneGeometryPreferencesIOS alloc] initWithInterfaceOrientations:mask];
        [scene requestGeometryUpdateWithPreferences:preferences errorHandler:^(NSError *error) {
            SGLog(@"redesign player: the scene did not turn: %@", error.localizedDescription);
            dispatch_async(dispatch_get_main_queue(), ^{ reveal(window); });
        }];
    }
}

// A second window and a pending turn can keep the scene from finishing exit. Drop both at once.
static void dropLandscapeNow(void) {
    UIWindow *window = sg_window;
    if (!window) return;
    sg_window = nil;
    window.userInteractionEnabled = NO;
    window.hidden = YES;
    window.rootViewController = nil;
    SGRPlayerPortraitLyricsObscured(NO);
    SGLog(@"redesign player: the sideways lyrics window left before exit");
}

static UIWindowScene *phoneScene(void) {
    UIWindowScene *fallback = nil;
    for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
        if (![scene isKindOfClass:UIWindowScene.class]) continue;
        if (!fallback) fallback = (UIWindowScene *)scene;
        if (scene.activationState == UISceneActivationStateForegroundActive) return (UIWindowScene *)scene;
    }
    return fallback;
}

void SGRPlayerShowLandscape(BOOL show) {
    if (!show && !appIsActive()) {
        dropLandscapeNow();
        return;
    }
    UIWindowScene *scene = phoneScene();
    if (!scene) return;
    if (show && !sg_window) {
        if (!appIsActive()) return;
        answerForOrientations();
        sg_window = [[UIWindow alloc] initWithWindowScene:scene];
        sg_window.windowLevel = UIWindowLevelNormal + 1;
        sg_window.overrideUserInterfaceStyle = UIUserInterfaceStyleDark;
        sg_window.alpha = 0;
        sg_window.rootViewController = [SGRLandscapeLyricsController new];
        SGRPlayerPortraitLyricsObscured(YES);
        [sg_window makeKeyAndVisible];
        UIInterfaceOrientationMask side = maskForDevice(UIDevice.currentDevice.orientation);
        requestOrientations(scene, side ? side : UIInterfaceOrientationMaskLandscape);
        if (UIInterfaceOrientationIsLandscape(scene.interfaceOrientation)) reveal(sg_window);
        SGLog(@"redesign player: the lyrics turn sideways");
    } else if (!show && sg_window) {
        UIWindow *window = sg_window;
        sg_window = nil;
        window.userInteractionEnabled = NO;
        [window.rootViewController dismissViewControllerAnimated:NO completion:nil];
        if (@available(iOS 16.0, *)) [window.rootViewController setNeedsUpdateOfSupportedInterfaceOrientations];
        requestOrientations(scene, UIInterfaceOrientationMaskPortrait);
        SGRAnimate(SGRMotionFade, ^{ window.alpha = 0; }, ^(BOOL finished) {
            (void)finished;
            window.hidden = YES;
            SGRPlayerPortraitLyricsObscured(NO);
            SGRPlayerResumePortrait();
            if (sg_window) return;
            for (UIWindow *other in scene.windows) {
                if (other != window && !other.hidden && other.windowLevel == UIWindowLevelNormal) {
                    [other makeKeyWindow];
                    break;
                }
            }
        });
        SGLog(@"redesign player: the lyrics turn back");
    }
}

static void orientationChanged(void) {
    if (!appIsActive()) return;
    UIDeviceOrientation orientation = UIDevice.currentDevice.orientation;
    if (UIDeviceOrientationIsLandscape(orientation)) {
        if (!sg_shut && SGEnabled(SGRKeyLandscapeLyrics) && SGRPlayerLyricsOpen()) SGRPlayerShowLandscape(YES);
    } else if (orientation == UIDeviceOrientationPortrait) {
        sg_shut = NO;
        SGRPlayerShowLandscape(NO);
    }
}

void SGRPlayerLyricsOrientationChanged(void) {
    orientationChanged();
}

void SGRPlayerForceLandscapeLyrics(void) {
    if (SGEnabled(SGRKeyLandscapeLyrics) && SGRPlayerLyricsOpen()) SGRPlayerShowLandscape(YES);
}

%ctor {
    if (!SGRedesignedUI()) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        [UIDevice.currentDevice beginGeneratingDeviceOrientationNotifications];
        [NSNotificationCenter.defaultCenter addObserverForName:UIDeviceOrientationDidChangeNotification object:nil queue:nil
                                                    usingBlock:^(NSNotification *note) { orientationChanged(); }];
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationDidEnterBackgroundNotification object:nil queue:nil
                                                    usingBlock:^(NSNotification *note) { dropLandscapeNow(); }];
        [NSNotificationCenter.defaultCenter addObserverForName:UIApplicationWillTerminateNotification object:nil queue:nil
                                                    usingBlock:^(NSNotification *note) { dropLandscapeNow(); }];
    });
}
