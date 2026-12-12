#import "VirtualDisplay.h"

NSErrorDomain const RSVirtualDisplayErrorDomain = @"RSVirtualDisplayErrorDomain";

// CoreGraphics' virtual displays, as Chromium's ui/display/mac/test/virtual_display_mac_util.mm
// and DeskPad declare them: only what this file uses. The classes are private, so they are
// declared here as protocols, under names of this file's own, and never linked: each class
// is looked up by its name, and each method checked for, before anything is sent to it.

@protocol RSCGVirtualDisplayDescriptor <NSObject>
@property (retain, nonatomic) dispatch_queue_t queue;
- (void)setDispatchQueue:(dispatch_queue_t)queue;
@property (retain, nonatomic) NSString *name;
@property (nonatomic) unsigned int maxPixelsWide;
@property (nonatomic) unsigned int maxPixelsHigh;
@property (nonatomic) CGSize sizeInMillimeters;
@property (nonatomic) unsigned int serialNum;
@property (nonatomic) unsigned int productID;
@property (nonatomic) unsigned int vendorID;
@property (nonatomic) CGPoint redPrimary;
@property (nonatomic) CGPoint greenPrimary;
@property (nonatomic) CGPoint bluePrimary;
@property (nonatomic) CGPoint whitePoint;
@property (copy, nonatomic) void (^terminationHandler)(id, id);
@end

@protocol RSCGVirtualDisplayMode <NSObject>
- (instancetype)initWithWidth:(unsigned int)width height:(unsigned int)height refreshRate:(double)refreshRate;
@end

@protocol RSCGVirtualDisplaySettings <NSObject>
@property (retain, nonatomic) NSArray *modes;
@property (nonatomic) unsigned int hiDPI;
@end

@protocol RSCGVirtualDisplay <NSObject>
@property (readonly, nonatomic) unsigned int displayID;
- (instancetype)initWithDescriptor:(id<RSCGVirtualDisplayDescriptor>)descriptor;
- (BOOL)applySettings:(id<RSCGVirtualDisplaySettings>)settings;
@end

static NSError *RSVirtualDisplayError(NSString *description) {
    return [NSError errorWithDomain:RSVirtualDisplayErrorDomain
                               code:1
                           userInfo:@{NSLocalizedDescriptionKey: description}];
}

/// The class of `name`, if this macOS has it, and the methods of it in `selectors` that its
/// instances do not answer, added to `missing`.
static Class RSVirtualDisplayLookUp(NSString *name, NSArray<NSString *> *selectors, NSMutableArray<NSString *> *missing) {
    Class found = NSClassFromString(name);
    if (found == Nil) {
        [missing addObject:name];
        return Nil;
    }
    for (NSString *selector in selectors) {
        if (![found instancesRespondToSelector:NSSelectorFromString(selector)]) {
            [missing addObject:[NSString stringWithFormat:@"-[%@ %@]", name, selector]];
        }
    }
    return found;
}

@implementation RSVirtualDisplay {
    // The display lives as long as this object holds it.
    id<RSCGVirtualDisplay> _display;
}

- (nullable instancetype)initWithName:(NSString *)name
                                width:(uint32_t)width
                               height:(uint32_t)height
                                error:(NSError **)error {
    self = [super init];
    if (self == nil) {
        return nil;
    }

    // What the display cannot be made without. Its colours and its end are set where this
    // macOS has them, and its queue by either name Chromium and DeskPad know it by.
    NSMutableArray<NSString *> *missing = [NSMutableArray array];
    Class descriptorClass = RSVirtualDisplayLookUp(@"CGVirtualDisplayDescriptor", @[
        @"setName:", @"setMaxPixelsWide:", @"setMaxPixelsHigh:", @"setSizeInMillimeters:", @"setSerialNum:",
        @"setProductID:", @"setVendorID:",
    ], missing);
    if (descriptorClass != Nil && ![descriptorClass instancesRespondToSelector:@selector(setQueue:)] &&
        ![descriptorClass instancesRespondToSelector:@selector(setDispatchQueue:)]) {
        [missing addObject:@"-[CGVirtualDisplayDescriptor setQueue:] or -[CGVirtualDisplayDescriptor setDispatchQueue:]"];
    }
    Class modeClass = RSVirtualDisplayLookUp(@"CGVirtualDisplayMode", @[@"initWithWidth:height:refreshRate:"], missing);
    Class settingsClass = RSVirtualDisplayLookUp(@"CGVirtualDisplaySettings", @[@"setModes:", @"setHiDPI:"], missing);
    Class displayClass = RSVirtualDisplayLookUp(
        @"CGVirtualDisplay", @[@"initWithDescriptor:", @"applySettings:", @"displayID"], missing);
    if (missing.count > 0) {
        if (error != NULL) {
            *error = RSVirtualDisplayError([NSString
                stringWithFormat:@"this macOS has no CGVirtualDisplay as RenderScreens declares it: no %@",
                                 [missing componentsJoinedByString:@", no "]]);
        }
        return nil;
    }

    // Each private method is sent through its protocol, so that no other class's method of
    // the same name is taken for it.
    id<RSCGVirtualDisplayDescriptor> descriptor = [[descriptorClass alloc] init];
    dispatch_queue_t queue = dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0);
    if ([descriptor respondsToSelector:@selector(setQueue:)]) {
        descriptor.queue = queue;
    } else {
        [descriptor setDispatchQueue:queue];
    }
    descriptor.name = name;
    // Room for both of the modes below, however macOS reads them.
    descriptor.maxPixelsWide = width * 4;
    descriptor.maxPixelsHigh = height * 4;
    // About 220 pixels an inch at width x height points and 2x, as a Retina display has.
    descriptor.sizeInMillimeters = CGSizeMake(width * 2 / 220.0 * 25.4, height * 2 / 220.0 * 25.4);
    descriptor.serialNum = 0x0C12;
    descriptor.productID = 0x0C12;
    descriptor.vendorID = 0x0C12;
    // sRGB's primaries and its D65 white, so that the display holds the tokens' sRGB colours
    // without clipping them. RenderScreens converts each capture from the display's colours
    // to sRGB whatever they are.
    if ([descriptor respondsToSelector:@selector(setRedPrimary:)] &&
        [descriptor respondsToSelector:@selector(setGreenPrimary:)] &&
        [descriptor respondsToSelector:@selector(setBluePrimary:)] &&
        [descriptor respondsToSelector:@selector(setWhitePoint:)]) {
        descriptor.redPrimary = CGPointMake(0.64, 0.33);
        descriptor.greenPrimary = CGPointMake(0.30, 0.60);
        descriptor.bluePrimary = CGPointMake(0.15, 0.06);
        descriptor.whitePoint = CGPointMake(0.3127, 0.3290);
    }
    if ([descriptor respondsToSelector:@selector(setTerminationHandler:)]) {
        descriptor.terminationHandler = ^(id first, id second) {
            fprintf(stderr, "RenderScreens: macOS ended the virtual display\n");
        };
    }

    id<RSCGVirtualDisplay> display = [(id<RSCGVirtualDisplay>)[displayClass alloc] initWithDescriptor:descriptor];
    if (display == nil) {
        if (error != NULL) {
            *error = RSVirtualDisplayError([NSString
                stringWithFormat:@"macOS refused a virtual display of %u x %u points", width, height]);
        }
        return nil;
    }

    // HiDPI: macOS offers modes at two pixels a point as well. Chromium gives a mode's size
    // in points, DeskPad in pixels: given both ways, one of them is width x height points at
    // 2x whichever way macOS reads it, and the display's most pixels hold either. The
    // caller finds that mode among the display's modes once macOS offers them, which it
    // does a moment after this returns.
    id<RSCGVirtualDisplaySettings> settings = [[settingsClass alloc] init];
    settings.hiDPI = 1;
    settings.modes = @[
        [(id<RSCGVirtualDisplayMode>)[modeClass alloc] initWithWidth:width * 2 height:height * 2 refreshRate:60],
        [(id<RSCGVirtualDisplayMode>)[modeClass alloc] initWithWidth:width height:height refreshRate:60],
    ];
    if (![display applySettings:settings]) {
        if (error != NULL) {
            *error = RSVirtualDisplayError([NSString
                stringWithFormat:@"macOS refused the modes of the virtual display: %u x %u points at 2x", width, height]);
        }
        return nil;
    }

    _display = display;
    _displayID = display.displayID;
    return self;
}

@end
