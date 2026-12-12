// RenderScreens' own display. Only RenderScreens links this target: never the app.

#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// The domain of RSVirtualDisplay's errors, whose description says why there is no display.
extern NSErrorDomain const RSVirtualDisplayErrorDomain;

/// A display that exists only in software, for as long as this object lives: RenderScreens
/// opens its windows on one, so that they draw at two pixels a point whatever displays the
/// Mac has, a CI runner's 1x display included.
///
/// It is made with CoreGraphics' CGVirtualDisplay, which macOS has but does not publish.
/// VirtualDisplay.m declares the part of its interface it uses, as Chromium's tests
/// (ui/display/mac/test/virtual_display_mac_util.mm) and DeskPad declare it, and looks each
/// class and method up by name before it uses it: on a macOS without them, it fails with
/// their names instead of crashing, and nothing links against them.
@interface RSVirtualDisplay : NSObject

/// The display's id, as CGDirectDisplayID and NSScreen's "NSScreenNumber" give it.
@property (nonatomic, readonly) CGDirectDisplayID displayID;

/// Makes a display named `name` that offers a mode of `width` by `height` points at two
/// pixels a point, with sRGB's primaries and white point. macOS adds the display, and then
/// its modes, a moment after this returns, and it does not choose the mode: the caller
/// waits for the mode and sets it with CGDisplaySetDisplayMode. Nil, with `error` saying
/// why, when this macOS has no CGVirtualDisplay as declared here, or refuses the display.
- (nullable instancetype)initWithName:(NSString *)name
                                width:(uint32_t)width
                               height:(uint32_t)height
                                error:(NSError **)error NS_DESIGNATED_INITIALIZER;

- (instancetype)init NS_UNAVAILABLE;
+ (instancetype)new NS_UNAVAILABLE;

@end

NS_ASSUME_NONNULL_END
