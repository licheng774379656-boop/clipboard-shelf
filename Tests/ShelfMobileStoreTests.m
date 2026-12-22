#import <Cocoa/Cocoa.h>
#import "../Sources/ClipboardShelf/ShelfMobileStore.h"

static void Check(BOOL value, NSString *message) {
    if (!value) { NSLog(@"FAIL: %@", message); exit(1); }
}

int main(void) {
    @autoreleasepool {
        NSURL *directory = [[NSURL fileURLWithPath:NSTemporaryDirectory()] URLByAppendingPathComponent:NSUUID.UUID.UUIDString];
        ShelfMobileStore *store = [[ShelfMobileStore alloc] initWithDirectory:directory];
        NSPasteboard *input = [NSPasteboard pasteboardWithUniqueName];
        NSPasteboard *output = [NSPasteboard pasteboardWithUniqueName];
        [input clearContents];
        Check([input setString:@"Hello from test" forType:NSPasteboardTypeString], @"write test input");
        Check(![store capture:input manual:NO error:nil] && store.records.count == 0, @"local copies are not classified as mobile automatically");
        NSError *captureError = nil;
        BOOL captured = [store capture:input manual:YES error:&captureError];
        if (!captured) NSLog(@"Capture error: %@", captureError);
        Check(captured, @"manual receive");
        Check([store.records.firstObject[@"note"] containsString:@"来源未确认"], @"manual source is not claimed to be an iPhone");
        Check([store copyRecord:store.records.firstObject toPasteboard:output] && [[output stringForType:NSPasteboardTypeString] isEqual:@"Hello from test"], @"text copy round-trip");
        Check(![ShelfMobileStore hasRemoteMarker:output], @"outgoing copies do not retain incoming remote marker");
        [input setData:[NSData data] forType:@"com.apple.is-remote-clipboard"];
        Check([store capture:input manual:NO error:nil] && store.records.count == 1, @"remote marker capture deduplicates text");
        Check([store.records.firstObject[@"note"] containsString:@"远端标记"], @"remote marker is identified honestly");
        [input clearContents];
        [input setString:@"Secret fixture" forType:NSPasteboardTypeString];
        [input setData:[NSData data] forType:@"org.nspasteboard.ConcealedType"];
        Check(![store capture:input manual:YES error:nil] && store.records.count == 1, @"concealed clipboard content is excluded");

        [input clearContents];
        [input setData:[@"image fixture" dataUsingEncoding:NSUTF8StringEncoding] forType:NSPasteboardTypePNG];
        NSError *imageError = nil;
        Check(![store capture:input manual:YES error:&imageError] && imageError != nil && store.records.count == 1, @"image-only clipboard is rejected");
        NSDictionary *imageRecord = @{@"id": NSUUID.UUID.UUIDString, @"kind": @"image", @"text": @"Legacy image", @"date": @0};
        NSInteger outputChange = output.changeCount;
        Check(![store copyRecord:imageRecord toPasteboard:output] && output.changeCount == outputChange, @"legacy image cannot replace clipboard");
        NSMutableArray *saved = [store.records mutableCopy];
        [saved addObject:[imageRecord mutableCopy]];
        NSURL *archive = [directory URLByAppendingPathComponent:@"mobile-records.json"];
        [[NSJSONSerialization dataWithJSONObject:saved options:0 error:nil] writeToURL:archive atomically:YES];
        ShelfMobileStore *reloaded = [[ShelfMobileStore alloc] initWithDirectory:directory];
        Check(reloaded.records.count == 1 && [reloaded copyRecord:reloaded.records.firstObject toPasteboard:output], @"restart preserves text and excludes legacy image");
        [reloaded removeRecord:reloaded.records.firstObject];
        Check(reloaded.records.count == 0, @"remove text record");
        [input clearContents];
        NSError *error = nil;
        Check(![reloaded capture:input manual:YES error:&error] && error != nil, @"empty clipboard reports receive failure");
        [NSFileManager.defaultManager removeItemAtURL:directory error:nil];
        [input releaseGlobally];
        [output releaseGlobally];
        NSLog(@"PASS: mobile source classification, text receive/copy, image rejection, legacy filtering, deduplication, persistence, deletion and empty clipboard");
    }
    return 0;
}
