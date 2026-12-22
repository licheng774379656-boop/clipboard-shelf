#define main ShelfApplicationMain
#import "../Sources/ClipboardShelf/main.m"
#undef main

static void Check(BOOL success, NSString *message) {
    if (!success) { NSLog(@"FAIL: %@", message); exit(1); }
}

@interface ShelfCopyTestDelegate : ShelfAppDelegate
@property(nonatomic, copy) NSString *copiedText;
@property(nonatomic) NSUInteger pasteInvocations;
@end
@implementation ShelfCopyTestDelegate
- (BOOL)writeTextToSystemClipboard:(NSString *)text {
    self.copiedText = text;
    return text.length > 0;
}
- (void)copyItemAtVisibleRow:(NSInteger)row {
    self.pasteInvocations++;
}
@end

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
        ShelfCopyTestDelegate *copyDelegate = [[ShelfCopyTestDelegate alloc] init];
        copyDelegate.visibleItems = @[[ @{@"text": @"Copy-only fixture"} mutableCopy]];
        NSButton *copySender = [[NSButton alloc] init];
        copySender.tag = 0;
        [copyDelegate copyRow:copySender];
        Check([copyDelegate.copiedText isEqual:@"Copy-only fixture"] && copyDelegate.pasteInvocations == 0, @"copy icon writes text without invoking automatic paste");
        copySender.tag = -1;
        copyDelegate.copiedText = nil;
        [copyDelegate copyRow:copySender];
        Check(copyDelegate.copiedText == nil, @"invalid row does not replace clipboard");
        ShelfAppDelegate *delegate = [[ShelfAppDelegate alloc] init];
        delegate.history = [@[[ @{@"id": @"history", @"text": @"Sample history", @"date": @0} mutableCopy]] mutableCopy];
        delegate.snippets = [@[[ @{@"id": @"fixed", @"text": @"Sample configuration"} mutableCopy]] mutableCopy];
        delegate.smsItems = @[[ @{@"id": @"sms", @"text": @"验证码 012345", @"code": @"012345", @"note": @"Test", @"date": @0} mutableCopy]];
        [delegate buildPanel];
        [delegate reloadVisibleItems];
        Check(delegate.sectionControl.segmentCount == 4 && delegate.sectionControl.selectedSegment == ShelfSectionSnippets, @"four tabs, fixed selected by default");
        Check([[delegate.sectionControl labelForSegment:2] isEqual:@"移动端记录"] && [[delegate.sectionControl labelForSegment:3] isEqual:@"固定配置"], @"mobile records follow mobile SMS");
        for (NSInteger iteration = 0; iteration < 10; iteration++) {
            [delegate toggleSection];
            Check(delegate.sectionControl.selectedSegment == 0 && [delegate.visibleItems[0][@"id"] isEqual:@"history"], @"history uses history data");
            Check(!delegate.tableScrollView.hidden && delegate.collectionScrollView.hidden && delegate.tableView.rowHeight == 74, @"history layout and custom height");
            [delegate toggleSection];
            Check(delegate.sectionControl.selectedSegment == 1 && [delegate.visibleItems[0][@"code"] isEqual:@"012345"], @"SMS uses code data");
            [delegate toggleSection];
            Check(delegate.sectionControl.selectedSegment == ShelfSectionMobile && delegate.collectionScrollView.hidden, @"mobile records use list layout");
            [delegate toggleSection];
            Check(delegate.sectionControl.selectedSegment == ShelfSectionSnippets && [delegate.visibleItems[0][@"id"] isEqual:@"fixed"], @"fixed configurations still use grid data");
        }
        [delegate toggleSection];
        [delegate toggleSection];
        delegate.searchField.stringValue = @"012345";
        [delegate reloadVisibleItems];
        Check(delegate.visibleItems.count == 1, @"search codes");
        NSView *smsRow = [delegate tableView:delegate.tableView viewForTableColumn:delegate.tableView.tableColumns.firstObject row:0];
        NSUInteger buttonCount = 0;
        BOOL hasCodeAction = NO;
        BOOL hasFullTextAction = NO;
        BOOL hasTwoLinePreview = NO;
        NSColor *codeTint = nil;
        NSColor *fullTextTint = nil;
        for (NSView *view in smsRow.subviews) {
            if ([view isKindOfClass:NSTextField.class]) {
                NSTextField *label = (NSTextField *)view;
                if (label.maximumNumberOfLines == 2 && label.cell.wraps && label.cell.truncatesLastVisibleLine) hasTwoLinePreview = YES;
            }
            if (![view isKindOfClass:NSButton.class]) continue;
            NSButton *button = (NSButton *)view;
            buttonCount++;
            Check(button.action != @selector(deleteRow:), @"SMS has no delete action");
            if (button.action == @selector(copySMSCode:)) {
                hasCodeAction = button.enabled && !button.hidden;
                codeTint = button.contentTintColor;
            }
            if (button.action == @selector(copySMSFullText:)) {
                hasFullTextAction = button.enabled && !button.hidden;
                fullTextTint = button.contentTintColor;
            }
        }
        Check(buttonCount == 2 && hasCodeAction && hasFullTextAction, @"SMS has separate code and full-text copy buttons");
        Check(hasTwoLinePreview, @"SMS preview wraps to two lines and truncates the final line");
        Check([codeTint isEqual:fullTextTint], @"SMS copy buttons use matching colors");
        delegate.smsItems = @[[ @{@"id": @"ordinary", @"text": @"Ordinary SMS", @"code": @"", @"note": @"Test", @"date": @0} mutableCopy]];
        delegate.searchField.stringValue = @"";
        [delegate reloadVisibleItems];
        smsRow = [delegate tableView:delegate.tableView viewForTableColumn:delegate.tableView.tableColumns.firstObject row:0];
        for (NSView *view in smsRow.subviews) {
            if (![view isKindOfClass:NSButton.class]) continue;
            NSButton *button = (NSButton *)view;
            if (button.action == @selector(copySMSCode:)) Check(button.hidden, @"code copy hidden when no code is recognized");
            if (button.action == @selector(copySMSFullText:)) Check(button.enabled && !button.hidden, @"full text copy remains visible and enabled");
        }
        Check(delegate.history.count == 1 && delegate.snippets.count == 1, @"SMS controls leave other lists unchanged");
        [delegate.panel orderOut:nil];
        NSLog(@"PASS: four-tab order and cycling, data routing, history row height, default grid, SMS search and separate copy controls");
    }
    return 0;
}
