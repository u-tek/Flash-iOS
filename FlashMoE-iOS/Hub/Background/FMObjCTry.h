// Runs a block and returns the reason of an Objective-C exception it raised (nil if
// none), so Swift can call system APIs that report misuse by raising.
#import <Foundation/Foundation.h>
NS_ASSUME_NONNULL_BEGIN
NSString * _Nullable FMObjCTry(NS_NOESCAPE void (^block)(void));
NS_ASSUME_NONNULL_END
