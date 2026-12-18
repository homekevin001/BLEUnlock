#import "ReminderHardware.h"
#import <CoreGraphics/CoreGraphics.h>
#import <IOKit/IOKitLib.h>
#import <objc/runtime.h>
#import <dlfcn.h>
#import <os/log.h>

// Only the OS family with a known protocol and a tested actuator calibration.
// An ordinary display brightness control says nothing about lid lighting.
static BOOL supportedPlatform(void) {
#if defined(__arm64__)
    return NSProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27;
#else
    return NO;
#endif
}

static NSNumber *number(id value) {
    return [value isKindOfClass:NSNumber.class] ? value : nil;
}

static NSDictionary *properties(io_service_t device) {
    CFMutableDictionaryRef result = NULL;
    if (!device || IORegistryEntryCreateCFProperties(device, &result, kCFAllocatorDefault, 0)) return nil;
    return CFBridgingRelease(result);
}

static io_service_t findService(const char *name, BOOL (^matches)(io_service_t)) {
    io_iterator_t it = IO_OBJECT_NULL;
    if (IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching(name), &it)) return IO_OBJECT_NULL;
    io_service_t device;
    while ((device = IOIteratorNext(it))) {
        if (matches(device)) break;
        IOObjectRelease(device);
    }
    IOObjectRelease(it);
    return device;
}

static NSNumber *internalPadID(void) {
    io_service_t pad = findService("AppleMultitouchDevice", ^BOOL(io_service_t device) {
        NSDictionary *p = properties(device);
        return [number(p[@"MT Built-In"]) isEqual:@YES] && [number(p[@"ActuationSupported"]) isEqual:@YES] &&
            [p[@"Product"] isEqual:@"Apple Internal Keyboard / Trackpad"] && number(p[@"Multitouch ID"]).unsignedLongLongValue;
    });
    if (!pad) return nil;
    NSNumber *identifier = number(properties(pad)[@"Multitouch ID"]);
    IOObjectRelease(pad);
    // A second device (e.g. a Magic Trackpad) must not supply our calibration.
    io_service_t actuator = findService("AppleActuatorDevice", ^BOOL(io_service_t device) {
        NSDictionary *p = properties(device);
        return [number(p[@"Multitouch Actuator ID"]) isEqual:identifier] && [number(p[@"ActuatorRevision"]) isEqual:@10];
    });
    if (!actuator) return nil;
    IOObjectRelease(actuator);
    return identifier;
}

@protocol BrightnessAPI <NSObject>
- (id)copyPropertyForKey:(NSString *)key;
- (NSArray *)copyKeyboardBacklightIDs;
- (BOOL)setProperty:(id)value forKey:(NSString *)key;
- (BOOL)setProperty:(id)value withKey:(NSString *)key andDisplay:(uint64_t)display;
- (BOOL)setProperty:(id)value withKey:(NSString *)key keyboardID:(uint64_t)keyboard;
@end

// Check private method signatures against our declarations before first use.
static BOOL supports(Class type, SEL selector) {
    Method method = class_getInstanceMethod(type, selector);
    const char *expected = protocol_getMethodDescription(@protocol(BrightnessAPI), selector, YES, YES).types;
    return method && expected && !strcmp(method_getTypeEncoding(method), expected);
}

static BOOL deviceIDs(id ids) {
    if (![ids isKindOfClass:NSArray.class] || [ids count] > 64) return NO;
    for (id value in ids) if (!number(value) || [value longLongValue] < 0) return NO;
    return YES;
}

// The managed list can be empty with third-party displays. Recompute the union
// for each rising edge so a display rearrangement cannot leave a stale target.
static NSSet<NSNumber *> *displayIDs(id<BrightnessAPI> client) {
    id list = [client copyPropertyForKey:@"CBDisplayList"];
    if (list && ![list isKindOfClass:NSDictionary.class]) return nil;
    NSArray *managed = list[@"CBDisplayDeviceIDs"] ?: @[];
    if (!deviceIDs(managed)) return nil;
    NSMutableSet *ids = [NSMutableSet setWithArray:managed];
    CGDirectDisplayID online[32];
    uint32_t count = 0;
    if (CGGetOnlineDisplayList(32, online, &count) != kCGErrorSuccess || count >= 32) return nil;
    for (uint32_t i = 0; i < count; i++) [ids addObject:@(online[i])];
    return ids;
}

@implementation BLUReminderHardware {
    io_service_t _domain, _lamp;
    id<BrightnessAPI> _client;
    NSArray<NSNumber *> *_keyboards;
    BOOL _overridden;
    CFTypeRef _pad;
    IOReturn (*_actuate)(CFTypeRef, int32_t, uint32_t, float, float);
    IOReturn (*_close)(CFTypeRef);
}

- (BOOL)flag:(CFStringRef)key {
    if (!_domain) _domain = IOServiceGetMatchingService(kIOMainPortDefault, IOServiceMatching("IOPMrootDomain"));
    if (!_domain) return NO;
    id value = CFBridgingRelease(IORegistryEntryCreateCFProperty(_domain, key, kCFAllocatorDefault, 0));
    return [number(value) isEqual:@YES];
}

- (BOOL)closedAndAwake {
    return [self flag:CFSTR("AppleClamshellState")] && [self flag:CFSTR("SleepDisabled")];
}

- (BOOL)connectPad {
    if (!supportedPlatform()) return NO;
    NSNumber *identifier = internalPadID();
    if (!identifier) return NO;
    static void *handle;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        handle = dlopen("/System/Library/PrivateFrameworks/MultitouchSupport.framework/MultitouchSupport", RTLD_LAZY | RTLD_LOCAL);
    });
    if (!handle) return NO;
    CFTypeRef (*create)(uint64_t) = dlsym(handle, "MTActuatorCreateFromDeviceID");
    IOReturn (*openPad)(CFTypeRef, uint32_t) = dlsym(handle, "MTActuatorOpen");
    _actuate = dlsym(handle, "MTActuatorActuate");
    _close = dlsym(handle, "MTActuatorClose");
    if (!create || !openPad || !_actuate || !_close) return NO;
    CFTypeRef pad = create(identifier.unsignedLongLongValue);
    if (!pad) return NO;
    if (openPad(pad, 0) != kIOReturnSuccess) {
        CFRelease(pad);
        return NO;
    }
    _pad = pad;
    return YES;
}

- (BOOL)tap {
    // Wave 6, Firm, default gain and duration. No trackpad preference writes.
    return _pad && _actuate(_pad, 6, 4, 1.f, 1.f) == kIOReturnSuccess;
}

- (void)releasePad {
    if (!_pad) return;
    _close(_pad);
    CFRelease(_pad);
    _pad = NULL;
}

- (BOOL)connectLogo {
    if (!supportedPlatform()) return NO;
    _lamp = findService("AppleARMPWMDevice", ^BOOL(io_service_t device) {
        io_name_t name;
        return IORegistryEntryGetName(device, name) == KERN_SUCCESS && !strcmp(name, "bklb-backlight");
    });
    if (!_lamp) return NO;
    static void *handle;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        handle = dlopen("/System/Library/PrivateFrameworks/CoreBrightness.framework/CoreBrightness", RTLD_LAZY | RTLD_LOCAL);
    });
    if (!handle) return NO;
    @try {
        Class b = NSClassFromString(@"BrightnessSystemClient");
        Class k = NSClassFromString(@"KeyboardBrightnessClient");
        if (!b || !k ||
            !supports(b, @selector(copyPropertyForKey:)) ||
            !supports(b, @selector(setProperty:forKey:)) ||
            !supports(b, @selector(setProperty:withKey:andDisplay:)) ||
            !supports(b, @selector(setProperty:withKey:keyboardID:)) ||
            !supports(k, @selector(copyKeyboardBacklightIDs))) return NO;
        _client = [b new];
        id<BrightnessAPI> keyboard = [k new];
        NSArray *ids = [keyboard copyKeyboardBacklightIDs];
        if (!deviceIDs(ids) || !ids.count) return NO;
        _keyboards = [ids copy];
        return _client != nil;
    } @catch (NSException *exception) { return NO; }
}

- (BLULogoReading)readLogo {
    @try {
        if (![number([_client copyPropertyForKey:@"LEBacklightMode"]) isEqual:@2])
            return BLULogoReadingUnavailable;
        id state = [_client copyPropertyForKey:@"LEPWMState"];
        if (![state isKindOfClass:NSDictionary.class]) return BLULogoReadingUnavailable;
        NSNumber *factor = number(state[@"Factor"]);
        NSDictionary *p = properties(_lamp);
        NSNumber *enabled = number(p[@"enabled"]), *high = number(p[@"high-period"]);
        if (!enabled || !high || !factor) return BLULogoReadingUnavailable;
        // macOS retains the last duty cycle even when the emitter is off.
        if (!enabled.boolValue) {
            return [number([_client copyPropertyForKey:@"CBClamshellState"]) isEqual:@YES]
                ? BLULogoReadingDark : BLULogoReadingChanging;
        }
        return factor.doubleValue > .04 && high.doubleValue > 0 ? BLULogoReadingLit : BLULogoReadingChanging;
    } @catch (NSException *exception) { return BLULogoReadingUnavailable; }
}

// Route a transient event only to CoreBrightness. Never set sleep preferences,
// backlight brightness, light curves or the physical IOPM lid state.
// See https://github.com/Ark0N/LogoLight/blob/main/docs/corebrightnessd.md#the-lid
- (BOOL)setLogoLit:(BOOL)lit {
    @try {
        NSSet *displays = lit ? displayIDs(_client) : nil;
        if (lit && (!displays.count || ![self flag:CFSTR("AppleClamshellState")])) return NO;
        if (!lit) {
            if (![_client setProperty:@YES forKey:@"ClamshellUpdate"]) return NO;
            _overridden = NO;
            return YES;
        }
        _overridden = YES;
        if (![_client setProperty:@NO forKey:@"ClamshellUpdate"]) return NO;
        // Immediately reinstate the real position for all keyboards and displays.
        for (NSNumber *key in _keyboards) {
            if (![_client setProperty:@YES withKey:@"ClamshellUpdate" keyboardID:key.unsignedLongLongValue]) return NO;
        }
        if (![self flag:CFSTR("AppleClamshellState")]) return NO;
        for (NSNumber *display in displays) {
            if (![_client setProperty:@YES withKey:@"ClamshellUpdate" andDisplay:display.unsignedLongLongValue]) return NO;
        }
        return YES;
    } @catch (NSException *exception) { return NO; }
}

- (void)releaseLogo {
    // A real open event already gives control back to macOS. Never send stale
    // closed events after opening, even when a delayed timer is being cancelled.
    if (_overridden && [self flag:CFSTR("AppleClamshellState")]) {
        BOOL restored = NO;
        @try { restored = [_client setProperty:@YES forKey:@"ClamshellUpdate"]; }
        @catch (NSException *exception) {}
        if (!restored) os_log_error(OS_LOG_DEFAULT, "BLEUnlock: logo handoff failed");
    }
    _overridden = NO;
    _keyboards = nil;
    _client = nil;
    if (_lamp) IOObjectRelease(_lamp);
    _lamp = IO_OBJECT_NULL;
}

- (void)dealloc {
    [self releaseLogo];
    [self releasePad];
    if (_domain) IOObjectRelease(_domain);
}
@end
