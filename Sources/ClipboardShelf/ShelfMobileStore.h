#import <Cocoa/Cocoa.h>

@interface ShelfMobileStore : NSObject
- (instancetype)initWithDirectory:(NSURL *)directory;
- (NSArray<NSMutableDictionary *> *)records;
+ (BOOL)hasRemoteMarker:(NSPasteboard *)pasteboard;
- (BOOL)capture:(NSPasteboard *)pasteboard manual:(BOOL)manual error:(NSError **)error;
- (BOOL)copyRecord:(NSDictionary *)record toPasteboard:(NSPasteboard *)pasteboard;
- (void)removeRecord:(NSDictionary *)record;
@end
