#import "TouchBarPrivate.h"
#import <dlfcn.h>
#import <objc/message.h>

typedef void (*DFRSystemModalShowsCloseBoxFn)(BOOL);
typedef void (*DFRElementSetControlStripPresenceFn)(NSString *, BOOL);
typedef int (*DisplayServicesGetBrightnessFn)(CGDirectDisplayID, float *);
typedef int (*DisplayServicesSetBrightnessFn)(CGDirectDisplayID, float);

static void *EnsureDFRFoundationLoaded(void) {
    static void *handle = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        handle = dlopen("/System/Library/PrivateFrameworks/DFRFoundation.framework/DFRFoundation", RTLD_LAZY);
    });
    return handle;
}

static void *EnsureDisplayServicesLoaded(void) {
    static void *handle = NULL;
    static dispatch_once_t onceToken;
    dispatch_once(&onceToken, ^{
        handle = dlopen("/System/Library/PrivateFrameworks/DisplayServices.framework/DisplayServices", RTLD_LAZY);
    });
    return handle;
}

void MTB_PresentSystemModalTouchBar(NSTouchBar *touchBar, NSString * _Nullable identifier) {
    MTB_PresentSystemModalTouchBarWithPlacement(touchBar, 0, identifier);
}

void MTB_PresentSystemModalTouchBarWithPlacement(NSTouchBar *touchBar, NSInteger placement, NSString * _Nullable identifier) {
    EnsureDFRFoundationLoaded();
    SEL placementSel = NSSelectorFromString(@"presentSystemModalTouchBar:placement:systemTrayItemIdentifier:");
    if ([NSTouchBar respondsToSelector:placementSel]) {
        ((void (*)(id, SEL, NSTouchBar *, long long, NSString *))objc_msgSend)(
            [NSTouchBar class],
            placementSel,
            touchBar,
            (long long)placement,
            identifier
        );
        return;
    }
    SEL sel = NSSelectorFromString(@"presentSystemModalTouchBar:systemTrayItemIdentifier:");
    if ([NSTouchBar respondsToSelector:sel]) {
        ((void (*)(id, SEL, NSTouchBar *, NSString *))objc_msgSend)([NSTouchBar class], sel, touchBar, identifier);
        return;
    }
    SEL legacySel = NSSelectorFromString(@"presentSystemModalFunctionBar:systemTrayItemIdentifier:");
    if ([NSTouchBar respondsToSelector:legacySel]) {
        ((void (*)(id, SEL, NSTouchBar *, NSString *))objc_msgSend)([NSTouchBar class], legacySel, touchBar, identifier);
    }
}

void MTB_DismissSystemModalTouchBar(NSTouchBar *touchBar) {
    EnsureDFRFoundationLoaded();
    SEL sel = NSSelectorFromString(@"dismissSystemModalTouchBar:");
    if ([NSTouchBar respondsToSelector:sel]) {
        ((void (*)(id, SEL, NSTouchBar *))objc_msgSend)([NSTouchBar class], sel, touchBar);
        return;
    }
    SEL legacySel = NSSelectorFromString(@"dismissSystemModalFunctionBar:");
    if ([NSTouchBar respondsToSelector:legacySel]) {
        ((void (*)(id, SEL, NSTouchBar *))objc_msgSend)([NSTouchBar class], legacySel, touchBar);
    }
}

void MTB_SetSystemModalShowsCloseBox(BOOL showsCloseBox) {
    void *handle = EnsureDFRFoundationLoaded();
    if (!handle) return;
    DFRSystemModalShowsCloseBoxFn fn = (DFRSystemModalShowsCloseBoxFn)dlsym(handle, "DFRSystemModalShowsCloseBoxWhenFrontMost");
    if (fn) {
        fn(showsCloseBox);
    }
}

void MTB_AddSystemTrayItem(NSTouchBarItem *item) {
    EnsureDFRFoundationLoaded();
    SEL sel = NSSelectorFromString(@"addSystemTrayItem:");
    if ([NSTouchBarItem respondsToSelector:sel]) {
        ((void (*)(id, SEL, NSTouchBarItem *))objc_msgSend)([NSTouchBarItem class], sel, item);
    }
}

void MTB_RemoveSystemTrayItem(NSTouchBarItem *item) {
    EnsureDFRFoundationLoaded();
    SEL sel = NSSelectorFromString(@"removeSystemTrayItem:");
    if ([NSTouchBarItem respondsToSelector:sel]) {
        ((void (*)(id, SEL, NSTouchBarItem *))objc_msgSend)([NSTouchBarItem class], sel, item);
    }
}

void MTB_SetControlStripPresenceForIdentifier(NSString *identifier, BOOL present) {
    void *handle = EnsureDFRFoundationLoaded();
    if (!handle) return;
    DFRElementSetControlStripPresenceFn fn = (DFRElementSetControlStripPresenceFn)dlsym(handle, "DFRElementSetControlStripPresenceForIdentifier");
    if (fn) {
        fn(identifier, present);
    }
}

BOOL MTB_GetDisplayBrightness(CGDirectDisplayID displayID, float *outBrightness) {
    void *handle = EnsureDisplayServicesLoaded();
    if (!handle || !outBrightness) return NO;
    DisplayServicesGetBrightnessFn fn = (DisplayServicesGetBrightnessFn)dlsym(handle, "DisplayServicesGetBrightness");
    if (!fn) return NO;
    return fn(displayID, outBrightness) == 0;
}

BOOL MTB_SetDisplayBrightness(CGDirectDisplayID displayID, float brightness) {
    void *handle = EnsureDisplayServicesLoaded();
    if (!handle) return NO;
    DisplayServicesSetBrightnessFn fn = (DisplayServicesSetBrightnessFn)dlsym(handle, "DisplayServicesSetBrightness");
    if (!fn) return NO;
    float clamped = fminf(fmaxf(brightness, 0.0f), 1.0f);
    return fn(displayID, clamped) == 0;
}
