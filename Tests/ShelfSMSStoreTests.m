#import <Cocoa/Cocoa.h>
#import <sqlite3.h>
#import "../Sources/ClipboardShelf/ShelfSMSStore.h"

static void Require(BOOL condition, NSString *message) {
    if (!condition) { NSLog(@"FAIL: %@", message); exit(1); }
}

static void Insert(sqlite3 *db, NSString *text, NSData *body, NSTimeInterval date, BOOL outgoing, NSString *service) {
    sqlite3_stmt *stmt;
    Require(sqlite3_prepare_v2(db, "INSERT INTO message(text, attributedBody, date, is_from_me, service, handle_id) VALUES(?,?,?,?,?,1)", -1, &stmt, NULL) == SQLITE_OK, @"prepare fixture");
    if (text) sqlite3_bind_text(stmt, 1, text.UTF8String, -1, SQLITE_TRANSIENT);
    if (body) sqlite3_bind_blob(stmt, 2, body.bytes, (int)body.length, SQLITE_TRANSIENT);
    sqlite3_bind_int64(stmt, 3, (sqlite3_int64)(date * 1e9));
    sqlite3_bind_int(stmt, 4, outgoing);
    sqlite3_bind_text(stmt, 5, service.UTF8String, -1, SQLITE_TRANSIENT);
    Require(sqlite3_step(stmt) == SQLITE_DONE, @"insert fixture");
    sqlite3_finalize(stmt);
}

int main(void) {
    @autoreleasepool {
        Require([[ShelfSMSStore verificationCodeInText:@"【测试】验证码为 012345，5分钟内有效"] isEqual:@"012345"], @"Chinese code with leading zero");
        Require([[ShelfSMSStore verificationCodeInText:@"Your verification code is 987654."] isEqual:@"987654"], @"English code");
        Require([[ShelfSMSStore verificationCodeInText:@"4321 is your security code."] isEqual:@"4321"], @"code preceding keyword");
        Require(![ShelfSMSStore verificationCodeInText:@"联系电话 13800138000"], @"ordinary phone number is not a code");
        Require(![ShelfSMSStore verificationCodeInText:@"验证码服务电话 13800138000"], @"long number excluded");
        Require(![ShelfSMSStore verificationCodeInText:@"订单编号 123456"], @"ordinary number excluded");

        NSString *path = [NSTemporaryDirectory() stringByAppendingPathComponent:[NSUUID.UUID.UUIDString stringByAppendingString:@".db"]];
        sqlite3 *db;
        Require(sqlite3_open(path.fileSystemRepresentation, &db) == SQLITE_OK, @"create fixture database");
        Require(sqlite3_exec(db, "CREATE TABLE handle(id TEXT); INSERT INTO handle VALUES('Test Sender'); CREATE TABLE message(text TEXT, attributedBody BLOB, date INTEGER, is_from_me INTEGER, service TEXT, handle_id INTEGER)", NULL, NULL, NULL) == SQLITE_OK, @"create fixture schema");
        NSDate *now = [NSDate dateWithTimeIntervalSince1970:1800000000];
        Insert(db, @"验证码 123456", nil, now.timeIntervalSinceReferenceDate - 10, NO, @"SMS");
#pragma clang diagnostic push
#pragma clang diagnostic ignored "-Wdeprecated-declarations"
        NSData *body = [NSArchiver archivedDataWithRootObject:[[NSAttributedString alloc] initWithString:@"Your passcode is 654321"]];
#pragma clang diagnostic pop
        Insert(db, nil, body, now.timeIntervalSinceReferenceDate - 5, NO, @"RCS");
        Insert(db, @"\uFFFC", body, now.timeIntervalSinceReferenceDate - 6, NO, @"SMS");
        Insert(db, @"验证码 222222", nil, now.timeIntervalSinceReferenceDate - 90000, NO, @"SMS");
        Insert(db, @"验证码 333333", nil, now.timeIntervalSinceReferenceDate - 20, YES, @"SMS");
        Insert(db, @"验证码 444444", nil, now.timeIntervalSinceReferenceDate - 20, NO, @"iMessage");
        Insert(db, @"订单 555555", nil, now.timeIntervalSinceReferenceDate - 20, NO, @"SMS");
        sqlite3_close(db);
        NSData *before = [NSData dataWithContentsOfFile:path];
        NSError *error = nil;
        NSArray *items = [ShelfSMSStore messagesAtPath:path now:now error:&error];
        Require(error == nil && items.count == 4, @"filter date, service and direction, keeping ordinary SMS");
        Require([items[0][@"code"] isEqual:@"654321"], @"decode attributed body and order newest first");
        Require([items[1][@"code"] isEqual:@"654321"], @"placeholder text falls back to attributed body");
        Require([items[2][@"note"] isEqual:@"Test Sender"], @"sender included");
        Require([items[3][@"text"] isEqual:@"订单 555555"] && [items[3][@"code"] length] == 0, @"SMS without verification keywords remains visible without inventing a code");
        Require(fabs([items[0][@"date"] doubleValue] - (now.timeIntervalSince1970 - 5)) < 0.1, @"Apple epoch conversion");
        Require([before isEqualToData:[NSData dataWithContentsOfFile:path]], @"reader leaves database unchanged");
        NSString *missing = [path stringByAppendingString:@".missing"];
        error = nil;
        Require([ShelfSMSStore messagesAtPath:missing now:now error:&error].count == 0 && error != nil, @"missing database reports setup error");
        Require(![NSFileManager.defaultManager fileExistsAtPath:missing], @"read-only reader never creates a database");
        [NSFileManager.defaultManager removeItemAtPath:path error:nil];
        NSLog(@"PASS: SMS extraction, attributed text, filters, ordering, epoch, read-only and missing database");
    }
    return 0;
}
