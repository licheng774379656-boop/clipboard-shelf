#import <Foundation/Foundation.h>

@interface ShelfSMSStore : NSObject
+ (NSString *)verificationCodeInText:(NSString *)text;
+ (NSArray<NSMutableDictionary *> *)messagesAtPath:(NSString *)path now:(NSDate *)now error:(NSError **)error;
@end
