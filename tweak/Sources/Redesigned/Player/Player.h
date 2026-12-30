#import <UIKit/UIKit.h>

@class SGRArtworkField;
@class SGModSection;

// The field behind the player.
#define SGRKeyPlayerBackground @"spotifyglass.redesign.player.background"
#define SGRKeyPlayerAnimatedFallback @"spotifyglass.redesign.player.animatedFallback"
typedef NS_ENUM(NSInteger, SGRPlayerBackgroundKind) {
    SGRPlayerBackgroundStill,
    SGRPlayerBackgroundColours,
    SGRPlayerBackgroundFluid,
    SGRPlayerBackgroundAnimated,
    SGRPlayerBackgroundVisualiser,
    SGRPlayerBackgroundFill,
};
SGRPlayerBackgroundKind SGRPlayerBackground(void);
SGRPlayerBackgroundKind SGRPlayerAnimatedFallback(void);
NSArray<NSString *> *SGRPlayerBackgroundNames(void);

#define SGRKeyPlayerBackdropOpacity @"spotifyglass.redesign.player.backdropOpacity"
#define SGRKeyPlayerFillOpacity @"spotifyglass.redesign.player.fillOpacity"
#define SGRKeyPlayerFluidOpacity @"spotifyglass.redesign.player.fluidOpacity"
#define SGRKeyPlayerCanvasBlurOpacity @"spotifyglass.redesign.player.canvasBlurOpacity"
#define SGRKeyPlayerLyricsBlurOpacity @"spotifyglass.redesign.player.lyricsBlurOpacity"
#define SGRKeyPlayerVisualiserBlurOpacity @"spotifyglass.redesign.player.visualiserBlurOpacity"
extern NSNotificationName const SGRPlayerBlurOpacityDidChangeNotification;
void SGRPlayerApplyBackgroundToField(SGRArtworkField *field, SGRPlayerBackgroundKind kind);

#define SGRKeyPlayerMotion @"spotifyglass.redesign.player.movingBackground"
#pragma mark - the ⋯ menu (PlayerMenu.x)

void SGRPlayerMenuWatchMoreButton(UIView *button);
void SGRPlayerMenuNoteMoreTap(UIView *button);
void SGRPlayerTapMore(void);
BOOL SGRPlayerMoreIsOpening(void);
UIView *SGRPlayerMoreGlyph(UIView *player);
UIView *SGRPlayerSpotifyMore(UIView *player);
void SGRPlayerPlaceMoreBesideTitle(UIView *player);
void SGRPlayerFadeDeviceName(BOOL faded);
UIView *SGRPlayerDeviceNameLabel(void);
void SGRPlayerPlaceGrabber(UIView *player);
void SGRPlayerStripTopChrome(UIView *player);
void SGRPlayerUpdateMusicShift(UIView *player);
CGFloat SGRPlayerMusicShift(void);
// Title, progress and transport as one stack, with the gaps from the Apple Music player.
void SGRPlayerPlaceStack(UIView *player);
// Hands taps to title, progress and transport controls drawn outside the bottom stack's bounds.
void SGRPlayerPlaceControlReach(UIView *player);

// The field behind the player, nil until the player has laid out once (PlayerField.x).
SGRArtworkField *SGRPlayerField(void);
void SGRPlayerHoldField(void);

#pragma mark - the cover (PlayerArtwork.x)

// The sideways list of covers behind the player, nil until one has laid out.
UIView *SGRPlayerCoverList(void);
CGRect SGRPlayerCoverFrameIn(UIView *host);
CGRect SGRPlayerArtworkAreaIn(UIView *host);
void SGRPlayerSetCoverHidden(BOOL hidden);
CGFloat SGRPlayerCoverScale(void);
// Podcasts and audiobooks use a different now-playing surface; the music layout stays as it is.
BOOL SGRPlayerIsEpisode(void);
void SGRPlayerExpandEpisodeSurface(UIView *view);
void SGRPlayerLayoutEpisode(UIView *player);
CGRect SGRPlayerEpisodeCoverFrameIn(UIView *host);
UIView *SGRPlayerEpisodeView(UIView *view);
UIView *SGRPlayerEpisodeStage(UIView *view);
NSArray<UIView *> *SGRPlayerEpisodeRows(void);
UIView *SGRPlayerEpisodeVideoHit(UIView *player, CGPoint inPlayer);
BOOL SGRPlayerEpisodeVideoShowing(void);
void SGRPlayerEpisodeVideoChanged(void);
void SGRPlayerEpisodeRevealVideo(void);
void SGRPlayerPlaceDeviceName(UIView *footer);

#pragma mark - the lyrics in the player (PlayerLyrics.x)

// Allow the lyrics screen to rotate into its two-column landscape layout.
#define SGRKeyLandscapeLyrics @"spotifyglass.redesign.landscapeLyrics"
void SGRPlayerLyricsOrientationChanged(void);
void SGRPlayerResumePortrait(void);
void SGRPlayerForceLandscapeLyrics(void);

// Whether the playing track has lyrics the player can show.
BOOL SGRPlayerLyricsAvailable(void);
// Whether the player is showing them.
BOOL SGRPlayerLyricsOpen(void);
// Shows them, or puts the cover back; does nothing when there are none to show.
void SGRPlayerToggleLyrics(void);
void SGRPlayerLyricsChanged(void);
// Vexora's Trippy Cover behind the player while lyrics are up.
UIView *SGRPlayerMakeLyricsWash(void);
void SGRPlayerPaintLyricsWash(UIView *wash);
#define SGRKeyLyricsAutoHide @"spotifyglass.redesign.lyrics.autoHide"
#define SGRKeyLyricsLandscapeAutoHide @"spotifyglass.redesign.lyrics.landscapeAutoHide"
#define SGRKeyPlayerVolumeMatchSlider @"spotifyglass.redesign.player.volume.matchSlider"
#define SGRKeyPlayerKaraokeButton @"spotifyglass.redesign.player.karaokeButton"
#define SGRKeyPlayerTranslateButton @"spotifyglass.redesign.player.translateButton"

// The system volume slider below the player controls.
#define SGRKeyPlayerVolume @"spotifyglass.redesign.player.volume"
#define SGRKeyHidePlayerVolume @"spotifyglass.redesign.player.hideVolume"
#define SGRKeyHidePlayerVolumeThumb @"spotifyglass.redesign.player.hideVolumeThumb"
BOOL SGRPlayerVolumeOn(void);
BOOL SGRPlayerPlaceVolume(UIView *stack, UIView *controls, UIView *row, CGFloat margin);

// The cover's color may tint the player's controls.
#define SGRKeyPlayerFollowsCover @"spotifyglass.redesign.player.followsCover"
BOOL SGRPlayerFollowsCover(void);
void SGRPlayerSetCoverAccent(UIColor *cover);
void SGRPlayerPaintCover(UIView *stack);

// Landscape lyrics take over the player when enabled.
#define SGRKeyLyricsLandscape @"spotifyglass.redesign.lyrics.landscape"
void SGRPlayerShowLandscape(BOOL show);
void SGRPlayerShowPortraitLyrics(BOOL show);
void SGRPlayerPortraitLyricsObscured(BOOL obscured);

void SGRPlayerMotionLyricsChanged(void);
void SGRPlayerMotionFieldLaidOut(void);
void SGRPlayerMotionCoverLaidOut(void);
BOOL SGRPlayerMotionShowing(void);
BOOL SGRPlayerSpotifyVideoShowing(void);
// The square cover over the field. Off while the background is already that artwork, and while lyrics are up.
BOOL SGRPlayerSquareCoverShown(void);
UIView *SGRPlayerMotionPreview(void (^arrived)(void));
CGFloat SGRPlayerClipDim(CGFloat luminance, BOOL contrast, BOOL lyrics);

BOOL SGRPlayerVisualiserShowing(void);
void SGRPlayerVisualiserUpdate(void);
UIView *SGRPlayerVisualiserPreview(void);
void SGRPlayerMenuSetBackground(SGRPlayerBackgroundKind kind);

void SGRPlayerVanish(UIView *view);

UIViewController *SGRPlayerSettingsPage(NSArray<SGModSection *> *more);
