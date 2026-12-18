#import <Foundation/Foundation.h>

// No direct link to either private framework. All methods run on the main queue.
typedef NS_ENUM(NSInteger, BLULogoReading) {
    BLULogoReadingUnavailable, BLULogoReadingChanging, BLULogoReadingDark, BLULogoReadingLit
};

@interface BLUReminderHardware : NSObject
- (BOOL)closedAndAwake;
- (BOOL)connectLogo;
- (BLULogoReading)readLogo;
- (BOOL)setLogoLit:(BOOL)lit;
- (void)releaseLogo;
- (BOOL)connectPad;
- (BOOL)tap;
- (void)releasePad;
@end
