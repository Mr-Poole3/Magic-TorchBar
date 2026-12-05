#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

/// Presents a system-wide modal Touch Bar with an explicit placement value
/// (0 = app region alongside Control Strip, 1 = full Touch Bar takeover).
void MTB_PresentSystemModalTouchBarWithPlacement(NSTouchBar *touchBar, NSInteger placement, NSString * _Nullable identifier);

/// Dismisses a previously presented system-wide modal Touch Bar.
void MTB_DismissSystemModalTouchBar(NSTouchBar *touchBar);

/// Controls whether the system modal Touch Bar shows the leading close (`X`) button.
void MTB_SetSystemModalShowsCloseBox(BOOL showsCloseBox);

/// Reads the current built-in display brightness [0.0, 1.0]. Returns NO if unavailable.
BOOL MTB_GetDisplayBrightness(CGDirectDisplayID displayID, float *outBrightness);

/// Sets the built-in display brightness [0.0, 1.0]. Returns NO if unavailable.
BOOL MTB_SetDisplayBrightness(CGDirectDisplayID displayID, float brightness);

NS_ASSUME_NONNULL_END
