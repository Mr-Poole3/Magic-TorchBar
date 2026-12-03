#import <AppKit/AppKit.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

/// Presents a system-wide modal Touch Bar that replaces the default Touch Bar.
/// Passing `nil` for `identifier` keeps it purely modal; passing a control strip
/// identifier associates it with a Control Strip tray item.
void MTB_PresentSystemModalTouchBar(NSTouchBar *touchBar, NSString * _Nullable identifier);

/// Presents a system-wide modal Touch Bar with an explicit placement value
/// (0 = app region alongside Control Strip, 1 = full Touch Bar takeover).
void MTB_PresentSystemModalTouchBarWithPlacement(NSTouchBar *touchBar, NSInteger placement, NSString * _Nullable identifier);

/// Dismisses a previously presented system-wide modal Touch Bar.
void MTB_DismissSystemModalTouchBar(NSTouchBar *touchBar);

/// Controls whether the system modal Touch Bar shows the leading close (`X`) button.
void MTB_SetSystemModalShowsCloseBox(BOOL showsCloseBox);

/// Registers or unregisters a Touch Bar item in the macOS Control Strip tray.
void MTB_AddSystemTrayItem(NSTouchBarItem *item);
void MTB_RemoveSystemTrayItem(NSTouchBarItem *item);
void MTB_SetControlStripPresenceForIdentifier(NSString *identifier, BOOL present);

/// Reads the current built-in display brightness [0.0, 1.0]. Returns NO if unavailable.
BOOL MTB_GetDisplayBrightness(CGDirectDisplayID displayID, float *outBrightness);

/// Sets the built-in display brightness [0.0, 1.0]. Returns NO if unavailable.
BOOL MTB_SetDisplayBrightness(CGDirectDisplayID displayID, float brightness);

NS_ASSUME_NONNULL_END
