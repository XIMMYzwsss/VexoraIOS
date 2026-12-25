// Locked look and lock-screen choices: the settings pages for these are gone, so every launch writes
// the values the app now always uses.
#import "Core/SGCore.h"
#import "Shared/Fonts/Fonts.h"
#import "Shared/LyricsSources/LyricsSources.h"
#import "Shared/LocalFiles/LocalLyrics.h"
#import "Shared/LiveActivity/LiveActivity.h"
#import "Shared/AnimatedArtwork/AnimatedArtwork.h"
#import "Redesigned/Home/Home.h"
#import "Redesigned/Navbar/Navbar.h"
#import "Redesigned/Kit/SGRAccent.h"

%ctor {
    SGSetEnabled(SGKeyLiveActivity, NO);
    SGSetEnabled(SGRKeyNavbarProfilePhoto, YES);
    SGSetInt(SGRKeyAccent, 0xE22400);
    SGSetEnabled(SGRKeyHomeGlass, YES);
    SGSetEnabled(SGRKeyHomeTopPicks, YES);
    SGSetInt(SGKeyAppFont, SGAppFontSystem);
    SGSetEnabled(SGRKeyNavbar, YES);
    SGSetEnabled(SGRKeyNavbarHideLabels, YES);
    SGSetEnabled(SGRKeyNavbarAppleIcons, YES);
    SGLyricsSetOrder(@[SGImportedLRCKey, SGSpicyLyricsKey, @"binilyrics", @"musixmatch", @"unison",
                       @"netease", @"lrclib", @"qqmusic", @"kugou"]);
    SGSetFlagOverride(@"ios-feature-lockscreen.like_dislike_enabled", @NO);
    SGSetInt(SGKeyFullScreenArtwork, SGLockArtworkMotionFill);
    SGSetEnabled(SGKeyLockScreenCanvasLyrics, NO);
    SGSetEnabled(SGKeyLockScreenExclusiveLyrics, NO);
    SGSetEnabled(SGKeyLockScreenStar, NO);
    [NSUserDefaults.standardUserDefaults setObject:@[@"canvas", @"applemusic"] forKey:SGKeyMotionSources];
    SGSetEnabled(SGKeyMotionLowData, NO);
}
