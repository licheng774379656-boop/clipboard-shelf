#define main ShelfApplicationMain
#import "../Sources/ClipboardShelf/main.m"
#undef main

static void Check(BOOL condition, NSString *message) {
    if (!condition) { NSLog(@"FAIL: %@", message); exit(1); }
}

static NSView *FindView(NSView *root, Class type) {
    if ([root isKindOfClass:type]) return root;
    for (NSView *view in root.subviews) {
        NSView *found = FindView(view, type);
        if (found) return found;
    }
    return nil;
}

static NSButton *FindButton(NSView *root, NSString *title) {
    if ([root isKindOfClass:NSButton.class] && [((NSButton *)root).title isEqual:title]) return (NSButton *)root;
    for (NSView *view in root.subviews) {
        NSButton *button = FindButton(view, title);
        if (button) return button;
    }
    return nil;
}

int main(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyProhibited];
        ShelfAppDelegate *delegate = [[ShelfAppDelegate alloc] init];
        [delegate buildPanel];
        [delegate showMobileSetup:nil];
        NSWindow *sheet = delegate.panel.attachedSheet;
        Check(sheet != nil && [sheet.defaultButtonCell.title isEqual:@"关闭"], @"mobile help close button is default");
        Check([sheet.defaultButtonCell.keyEquivalent isEqual:@"\r"], @"Return activates close");
        NSButton *close = FindButton(sheet.contentView, @"关闭");
        NSButton *link = FindButton(sheet.contentView, @"Apple 连接说明");
        Check(close && link && NSMinY([close convertRect:close.bounds toView:nil]) < NSMinY([link convertRect:link.bounds toView:nil]), @"mobile help close button is below the link button");
        Check(close.focusRingType == NSFocusRingTypeNone && sheet.firstResponder != close, @"close button has no focus ring and is not automatically focused");
        ShelfHelpTabView *tabs = (ShelfHelpTabView *)FindView(sheet.contentView, ShelfHelpTabView.class);
        Check(tabs.tabViewItems.count == 2, @"both help sections exist");
        for (NSTabViewItem *tab in tabs.tabViewItems) {
            [tabs selectTabViewItem:tab];
            NSScrollView *scroll = (NSScrollView *)tab.view;
            NSTextView *text = (NSTextView *)scroll.documentView;
            [text setSelectedRange:NSMakeRange(text.string.length, 0)];
            [text scrollRangeToVisible:text.selectedRange];
            [tabs scrollSelectedHelpToTop];
            Check(text.selectedRange.location == 0, @"help selection starts at beginning");
            Check(fabs(scroll.contentView.bounds.origin.y) < 1, @"help scroll position returns to top");
        }
        [NSApp endSheet:sheet returnCode:NSAlertSecondButtonReturn];
        [sheet orderOut:nil];
        [delegate showSMSSetup:nil];
        sheet = delegate.panel.attachedSheet;
        Check(sheet != nil && [sheet.defaultButtonCell.title isEqual:@"关闭"], @"SMS help close button is default");
        Check([sheet.defaultButtonCell.keyEquivalent isEqual:@"\r"], @"SMS Return activates close");
        close = FindButton(sheet.contentView, @"关闭");
        link = FindButton(sheet.contentView, @"Apple 同步说明");
        Check(close && link && NSMinY([close convertRect:close.bounds toView:nil]) < NSMinY([link convertRect:link.bounds toView:nil]), @"SMS close button is below other actions");
        Check(close.focusRingType == NSFocusRingTypeNone && sheet.firstResponder != close, @"SMS close button is not automatically focused");
        [NSApp endSheet:sheet returnCode:NSAlertThirdButtonReturn];
        [sheet orderOut:nil];
        NSLog(@"PASS: both close defaults, Return shortcuts, help tabs and scroll-to-top");
    }
    return 0;
}
