#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>

NS_ASSUME_NONNULL_BEGIN

/// A screen with no picture of its own and one mode, from macOS's private CGVirtualDisplay, for as long as this
/// object lives.
@interface VirtualScreen : NSObject
/// nil where macOS has no virtual screens to give. `width` and `height` are in points; `hiDPI` draws them at twice
/// that in pixels, as a screen with Retina scaling does.
- (nullable instancetype)initWithName:(NSString *)name width:(unsigned int)width height:(unsigned int)height
                                hiDPI:(BOOL)hiDPI refreshRate:(double)refreshRate;
@property(readonly) CGDirectDisplayID displayID;
@end

NS_ASSUME_NONNULL_END
