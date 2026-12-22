#import "VirtualScreen.h"

// CoreGraphics' own classes, private: what Chromium's tests, DeskPad and BetterDisplay make virtual screens with.
@interface CGVirtualDisplayDescriptor : NSObject
@property(retain, nonatomic) dispatch_queue_t queue;
@property(retain, nonatomic) NSString *name;
@property(nonatomic) unsigned int maxPixelsWide, maxPixelsHigh, vendorID, productID, serialNum;
@property(nonatomic) CGSize sizeInMillimeters;
@end
@interface CGVirtualDisplayMode : NSObject
- (instancetype)initWithWidth:(unsigned int)width height:(unsigned int)height refreshRate:(double)refreshRate;
@end
@interface CGVirtualDisplaySettings : NSObject
@property(retain, nonatomic) NSArray *modes;
@property(nonatomic) unsigned int hiDPI;
@end
@interface CGVirtualDisplay : NSObject
- (instancetype)initWithDescriptor:(CGVirtualDisplayDescriptor *)descriptor;
- (BOOL)applySettings:(CGVirtualDisplaySettings *)settings;
@property(readonly, nonatomic) unsigned int displayID;
@end

@implementation VirtualScreen {
    CGVirtualDisplay *_display;
}

- (nullable instancetype)initWithName:(NSString *)name width:(unsigned int)width height:(unsigned int)height
                                hiDPI:(BOOL)hiDPI refreshRate:(double)refreshRate {
    Class descriptorClass = NSClassFromString(@"CGVirtualDisplayDescriptor"), displayClass = NSClassFromString(@"CGVirtualDisplay"),
          settingsClass = NSClassFromString(@"CGVirtualDisplaySettings"), modeClass = NSClassFromString(@"CGVirtualDisplayMode");
    if (!(self = [super init]) || !descriptorClass || !displayClass || !settingsClass || !modeClass) return nil;
    CGVirtualDisplayDescriptor *descriptor = [[descriptorClass alloc] init];
    descriptor.queue = dispatch_get_main_queue();
    descriptor.name = name;
    descriptor.maxPixelsWide = hiDPI ? width * 2 : width;
    descriptor.maxPixelsHigh = hiDPI ? height * 2 : height;
    descriptor.sizeInMillimeters = CGSizeMake(600, 340);
    // The same three each time give the same display, which macOS then remembers as one screen, not a new one per use.
    descriptor.vendorID = 0x4D54;
    descriptor.productID = 0x0001;
    descriptor.serialNum = 0x0001;
    _display = [[displayClass alloc] initWithDescriptor:descriptor];
    CGVirtualDisplaySettings *settings = [[settingsClass alloc] init];
    // With hiDPI, a mode in points comes as that size at twice the pixels too (and at the same pixels).
    settings.hiDPI = hiDPI;
    settings.modes = @[[[modeClass alloc] initWithWidth:width height:height refreshRate:refreshRate]];
    if (!_display || ![_display applySettings:settings]) return nil;
    return self;
}

- (CGDirectDisplayID)displayID { return _display.displayID; }

@end
