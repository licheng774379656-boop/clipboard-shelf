#import "ShelfMobileStore.h"

@interface ShelfMobileStore ()
@property(nonatomic, strong) NSURL *directory;
@property(nonatomic, strong) NSMutableArray<NSMutableDictionary *> *entries;
@end

@implementation ShelfMobileStore
- (instancetype)initWithDirectory:(NSURL *)directory {
    if ((self = [super init])) {
        _directory = directory;
        _entries = [NSMutableArray array];
        NSData *data = [NSData dataWithContentsOfURL:[directory URLByAppendingPathComponent:@"mobile-records.json"]];
        id saved = data ? [NSJSONSerialization JSONObjectWithData:data options:NSJSONReadingMutableContainers error:nil] : nil;
        if ([saved isKindOfClass:NSArray.class]) {
            for (id record in saved) {
                if (![record isKindOfClass:NSDictionary.class] || ![record[@"text"] isKindOfClass:NSString.class] || ![record[@"id"] isKindOfClass:NSString.class] || ![record[@"date"] isKindOfClass:NSNumber.class]) continue;
                if (![record[@"kind"] isEqual:@"text"]) continue;
                [_entries addObject:[record mutableCopy]];
            }
        }
    }
    return self;
}

- (NSArray<NSMutableDictionary *> *)records {
    @synchronized (self) { return [[NSArray alloc] initWithArray:self.entries copyItems:YES]; }
}

+ (BOOL)hasRemoteMarker:(NSPasteboard *)pasteboard {
    // An observed system UTI, not a documented promise of source-device identity.
    return [pasteboard.types containsObject:@"com.apple.is-remote-clipboard"];
}

- (BOOL)capture:(NSPasteboard *)pasteboard manual:(BOOL)manual error:(NSError **)error {
    @synchronized (self) {
        NSInteger change = pasteboard.changeCount;
        BOOL remote = [ShelfMobileStore hasRemoteMarker:pasteboard];
        if (!manual && !remote) return NO;
        if ([pasteboard.types containsObject:@"org.nspasteboard.ConcealedType"] || [pasteboard.types containsObject:@"org.nspasteboard.TransientType"]) return NO;
        NSString *text = [pasteboard stringForType:NSPasteboardTypeString];
        if (change != pasteboard.changeCount) return NO;
        NSMutableDictionary *record = [@{@"id": NSUUID.UUID.UUIDString, @"date": @(NSDate.date.timeIntervalSince1970), @"note": remote ? @"通用剪贴板 · 远端标记" : @"手动接收 · 来源未确认"} mutableCopy];
        if (text.length > 0 && text.length <= 1024 * 1024) {
            record[@"kind"] = @"text";
            record[@"text"] = text;
        } else {
            if (error) *error = [NSError errorWithDomain:@"ClipboardShelf.Mobile" code:1 userInfo:@{NSLocalizedDescriptionKey: @"没有读到可接收的文字，请在手机复制文字后重试（仅支持文字，上限 1M 字符）"}];
            return NO;
        }
        NSMutableDictionary *duplicateRecord = nil;
        for (NSMutableDictionary *existing in self.entries) {
            BOOL duplicate = [record[@"text"] isEqual:existing[@"text"]];
            if (duplicate) {
                duplicateRecord = existing;
                record[@"id"] = existing[@"id"];
                break;
            }
        }
        NSError *writeError = nil;
        if (![NSFileManager.defaultManager createDirectoryAtURL:self.directory withIntermediateDirectories:YES attributes:nil error:&writeError]) {
            if (error) *error = writeError;
            return NO;
        }
        if (duplicateRecord) [self.entries removeObjectIdenticalTo:duplicateRecord];
        [self.entries insertObject:record atIndex:0];
        while (self.entries.count > 100) {
            NSDictionary *last = self.entries.lastObject;
            [self removeRecord:last];
        }
        [self save];
        return YES;
    }
}

- (BOOL)copyRecord:(NSDictionary *)record toPasteboard:(NSPasteboard *)pasteboard {
    @synchronized (self) {
        if (![record[@"kind"] isEqual:@"text"]) return NO;
        NSString *text = record[@"text"];
        if (text.length == 0) return NO;
        [pasteboard prepareForNewContentsWithOptions:0];
        return [pasteboard writeObjects:@[text]];
    }
}

- (void)removeRecord:(NSDictionary *)record {
    @synchronized (self) {
        NSUInteger index = [self.entries indexOfObjectPassingTest:^BOOL(NSDictionary *entry, NSUInteger idx, BOOL *stop) { return [entry[@"id"] isEqual:record[@"id"]]; }];
        if (index == NSNotFound) return;
        [self.entries removeObjectAtIndex:index];
        [self save];
    }
}

- (void)save {
    NSData *data = [NSJSONSerialization dataWithJSONObject:self.entries options:0 error:nil];
    [data writeToURL:[self.directory URLByAppendingPathComponent:@"mobile-records.json"] options:NSDataWritingAtomic error:nil];
}
@end
