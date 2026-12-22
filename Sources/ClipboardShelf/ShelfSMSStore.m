#import "ShelfSMSStore.h"
#import <sqlite3.h>

@implementation ShelfSMSStore

+ (NSString *)verificationCodeInText:(NSString *)text {
    static NSRegularExpression *keywords;
    static NSRegularExpression *digits;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        keywords = [NSRegularExpression regularExpressionWithPattern:@"验证码|校验码|动态码|验证代码|一次性密码|verification\\s*code|security\\s*code|one[- ]time\\s*(?:code|password)|passcode|\\bOTP\\b" options:NSRegularExpressionCaseInsensitive error:nil];
        digits = [NSRegularExpression regularExpressionWithPattern:@"(?<![A-Za-z0-9])[0-9]{4,8}(?![A-Za-z0-9])" options:0 error:nil];
    });
    NSArray<NSTextCheckingResult *> *anchors = [keywords matchesInString:text options:0 range:NSMakeRange(0, text.length)];
    if (anchors.count == 0) return nil;
    NSTextCheckingResult *best;
    NSUInteger bestDistance = NSUIntegerMax;
    for (NSTextCheckingResult *match in [digits matchesInString:text options:0 range:NSMakeRange(0, text.length)]) {
        for (NSTextCheckingResult *anchor in anchors) {
            NSUInteger distance = match.range.location >= NSMaxRange(anchor.range)
                ? match.range.location - NSMaxRange(anchor.range)
                : (anchor.range.location >= NSMaxRange(match.range) ? anchor.range.location - NSMaxRange(match.range) : 0);
            if (distance <= 40 && distance < bestDistance) {
                best = match;
                bestDistance = distance;
            }
        }
    }
    return best ? [text substringWithRange:best.range] : nil;
}

+ (NSString *)textFromAttributedBody:(NSData *)data {
    if (data.length == 0 || data.length > 1024 * 1024) return nil;
    @try {
        // Messages also stores text as Apple's legacy attributed-string archive.
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        id body = [NSUnarchiver unarchiveObjectWithData:data];
#pragma clang diagnostic pop
        return [body isKindOfClass:NSAttributedString.class] ? [body string] : nil;
    } @catch (NSException *exception) {
        return nil;
    }
}

+ (NSArray<NSMutableDictionary *> *)messagesAtPath:(NSString *)path now:(NSDate *)now error:(NSError **)error {
    sqlite3 *database = NULL;
    sqlite3_stmt *statement = NULL;
    NSMutableArray *items = [NSMutableArray array];
    int result = sqlite3_open_v2(path.fileSystemRepresentation, &database, SQLITE_OPEN_READONLY | SQLITE_OPEN_NOMUTEX, NULL);
    if (result == SQLITE_OK) {
        sqlite3_busy_timeout(database, 150);
        const char *query = "SELECT m.ROWID, m.text, m.attributedBody, m.date, COALESCE(h.id, '') "
            "FROM message m LEFT JOIN handle h ON h.ROWID = m.handle_id "
            "WHERE m.is_from_me = 0 AND m.service IN ('SMS', 'RCS') "
            "AND m.date > ? ORDER BY m.date DESC LIMIT 200";
        result = sqlite3_prepare_v2(database, query, -1, &statement, NULL);
        if (result == SQLITE_OK) {
            // Messages timestamps use the 2001 epoch, in nanoseconds on supported macOS releases.
            sqlite3_bind_int64(statement, 1, (sqlite3_int64)((now.timeIntervalSinceReferenceDate - 86400) * 1e9));
            while ((result = sqlite3_step(statement)) == SQLITE_ROW) {
                const unsigned char *rawText = sqlite3_column_text(statement, 1);
                NSString *text = rawText ? [NSString stringWithUTF8String:(const char *)rawText] : nil;
                NSString *visibleText = [[text stringByReplacingOccurrencesOfString:@"\uFFFC" withString:@""] stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
                if (visibleText.length == 0) {
                    const void *blob = sqlite3_column_blob(statement, 2);
                    int length = sqlite3_column_bytes(statement, 2);
                    if (blob && length > 0) text = [self textFromAttributedBody:[NSData dataWithBytes:blob length:length]];
                }
                if (text.length == 0 || text.length > 20000) continue;
                NSString *code = [self verificationCodeInText:text];
                double date = sqlite3_column_double(statement, 3) / 1e9 + NSTimeIntervalSince1970;
                if (date > now.timeIntervalSince1970 + 300) continue;
                const unsigned char *sender = sqlite3_column_text(statement, 4);
                NSString *source = sender ? [NSString stringWithUTF8String:(const char *)sender] : @"";
                [items addObject:[@{@"id": [NSString stringWithFormat:@"sms-%lld", sqlite3_column_int64(statement, 0)],
                                   @"text": text, @"code": code ?: @"", @"note": source ?: @"",
                                   @"date": @(date)} mutableCopy]];
            }
        }
    }
    if (result != SQLITE_DONE && result != SQLITE_OK && error) {
        NSString *reason = (result == SQLITE_CANTOPEN || result == SQLITE_AUTH || result == SQLITE_PERM)
            ? @"请先开启短信同步，并为剪贴架授予完全磁盘访问权限"
            : @"短信读取暂不可用，请稍后重试或检查信息数据库兼容性";
        *error = [NSError errorWithDomain:@"ClipboardShelf.SMS" code:result userInfo:@{NSLocalizedDescriptionKey: reason}];
    }
    if (statement) sqlite3_finalize(statement);
    if (database) sqlite3_close(database);
    return (result == SQLITE_DONE || result == SQLITE_OK) ? items : @[];
}
@end
