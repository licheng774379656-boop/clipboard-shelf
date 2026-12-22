#import <Cocoa/Cocoa.h>
#import <Carbon/Carbon.h>
#import <math.h>
#import "ShelfSMSStore.h"
#import "ShelfMobileStore.h"

static NSString *const ShelfHistoryKey = @"history";
static NSString *const ShelfSnippetsKey = @"snippets";
static NSString *const ShelfSnippetDragType = @"com.cheng.ClipboardShelf.snippet";

typedef NS_ENUM(NSInteger, ShelfSection) {
    ShelfSectionHistory = 0,
    ShelfSectionSMS = 1,
    ShelfSectionMobile = 2,
    ShelfSectionSnippets = 3
};

static NSString *ShelfDisplayPreview(NSString *text, NSUInteger maximumLength) {
    if (text.length <= maximumLength) return text;
    NSRange previewRange = [text rangeOfComposedCharacterSequencesForRange:NSMakeRange(0, maximumLength)];
    return [[text substringWithRange:previewRange] stringByAppendingString:@"…"];
}

static BOOL ShelfHotKeyChordIsDown(CGEventSourceStateID state) {
    BOOL vIsDown = CGEventSourceKeyState(state, kVK_ANSI_V);
    CGEventFlags flags = CGEventSourceFlagsState(state);
    BOOL hasRequiredModifiers = (flags & kCGEventFlagMaskCommand) && (flags & kCGEventFlagMaskAlternate);
    BOOL hasConflictingModifiers = flags & (kCGEventFlagMaskShift | kCGEventFlagMaskControl);
    return vIsDown && hasRequiredModifiers && !hasConflictingModifiers;
}

@class ShelfAppDelegate;

static OSStatus ShelfHotKeyHandler(EventHandlerCallRef nextHandler, EventRef event, void *userData);
static CGEventRef ShelfHotKeyEventTapCallback(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *userInfo);

@interface ShelfPanel : NSPanel
@end

@implementation ShelfPanel
- (BOOL)canBecomeKeyWindow { return YES; }
@end

@interface ShelfHelpPanel : NSPanel
@property(nonatomic, copy) NSArray<NSString *> *actionURLs;
- (void)performHelpAction:(NSButton *)sender;
@end

@implementation ShelfHelpPanel
- (void)performHelpAction:(NSButton *)sender {
    NSString *url = sender.tag < self.actionURLs.count ? self.actionURLs[sender.tag] : nil;
    [self.sheetParent endSheet:self];
    [self orderOut:nil];
    if (url) [NSWorkspace.sharedWorkspace openURL:[NSURL URLWithString:url]];
}
- (void)cancelOperation:(id)sender {
    [self.sheetParent endSheet:self];
    [self orderOut:nil];
}
@end

@interface ShelfHelpTabView : NSTabView <NSTabViewDelegate>
- (void)scrollSelectedHelpToTop;
@end

@implementation ShelfHelpTabView
- (instancetype)initWithFrame:(NSRect)frame {
    if ((self = [super initWithFrame:frame])) self.delegate = self;
    return self;
}

- (void)viewDidMoveToWindow {
    [super viewDidMoveToWindow];
    if (self.window) {
        __weak typeof(self) weakSelf = self;
        dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf scrollSelectedHelpToTop]; });
    }
}

- (void)tabView:(NSTabView *)tabView didSelectTabViewItem:(NSTabViewItem *)tabViewItem {
    __weak typeof(self) weakSelf = self;
    dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf scrollSelectedHelpToTop]; });
}

- (void)scrollSelectedHelpToTop {
    NSScrollView *scroll = (NSScrollView *)self.selectedTabViewItem.view;
    if (![scroll isKindOfClass:NSScrollView.class]) return;
    NSTextView *text = (NSTextView *)scroll.documentView;
    if (![text isKindOfClass:NSTextView.class]) return;
    [self layoutSubtreeIfNeeded];
    [text.layoutManager ensureLayoutForTextContainer:text.textContainer];
    [text sizeToFit];
    [text setSelectedRange:NSMakeRange(0, 0)];
    CGFloat top = text.isFlipped ? 0 : MAX(0, NSHeight(text.bounds) - NSHeight(scroll.contentView.bounds));
    [scroll.contentView scrollToPoint:NSMakePoint(0, top)];
    [scroll reflectScrolledClipView:scroll.contentView];
}
@end

@interface ShelfSearchField : NSSearchField
@property(nonatomic, copy) BOOL (^navigationHandler)(NSEvent *event);
@end

@implementation ShelfSearchField
- (void)keyDown:(NSEvent *)event {
    if (self.navigationHandler && self.navigationHandler(event)) return;
    [super keyDown:event];
}
@end

@interface ShelfCardView : NSVisualEffectView
@property(nonatomic) NSInteger itemIndex;
@property(nonatomic, weak) id actionTarget;
@property(nonatomic) BOOL selectedStyle;
@property(nonatomic) BOOL hovered;
@property(nonatomic, strong) NSTrackingArea *hoverTrackingArea;
- (void)refreshAppearance;
@end

@implementation ShelfCardView
- (void)updateTrackingAreas {
    [super updateTrackingAreas];
    if (self.hoverTrackingArea) [self removeTrackingArea:self.hoverTrackingArea];
    self.hoverTrackingArea = [[NSTrackingArea alloc] initWithRect:NSZeroRect
                                                          options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
                                                            owner:self
                                                         userInfo:nil];
    [self addTrackingArea:self.hoverTrackingArea];
}

- (void)mouseEntered:(NSEvent *)event {
    self.hovered = YES;
    [self refreshAppearance];
}

- (void)mouseExited:(NSEvent *)event {
    self.hovered = NO;
    [self refreshAppearance];
}

- (void)viewDidChangeEffectiveAppearance {
    [super viewDidChangeEffectiveAppearance];
    [self refreshAppearance];
}

- (void)setSelectedStyle:(BOOL)selectedStyle {
    _selectedStyle = selectedStyle;
    self.emphasized = selectedStyle;
    [self refreshAppearance];
}

- (void)refreshAppearance {
    if (!self.layer) return;
    NSColor *fillColor;
    if (self.selectedStyle) {
        fillColor = [NSColor.controlAccentColor colorWithAlphaComponent:0.12];
    } else if (self.hovered) {
        fillColor = [NSColor.labelColor colorWithAlphaComponent:0.055];
    } else {
        fillColor = [NSColor.labelColor colorWithAlphaComponent:0.018];
    }
    NSColor *borderColor = self.selectedStyle
        ? [NSColor.controlAccentColor colorWithAlphaComponent:0.95]
        : [NSColor.separatorColor colorWithAlphaComponent:(self.hovered ? 0.78 : 0.52)];
    self.layer.backgroundColor = fillColor.CGColor;
    self.layer.borderColor = borderColor.CGColor;
    self.layer.borderWidth = self.selectedStyle ? 1.5 : 0.75;
}

- (NSView *)hitTest:(NSPoint)point {
    NSView *hitView = [super hitTest:point];
    if ([hitView isKindOfClass:NSTextField.class]) return self;
    return hitView;
}

- (void)mouseDown:(NSEvent *)event {
    [NSApp sendAction:@selector(pasteCard:) to:self.actionTarget from:self];
}
@end

@interface ShelfDragHandleView : NSImageView <NSDraggingSource>
@property(nonatomic, copy) NSString *itemIdentifier;
@property(nonatomic) NSPoint dragStartPoint;
@property(nonatomic) BOOL didDrag;
@end

@implementation ShelfDragHandleView
- (void)mouseDown:(NSEvent *)event {
    self.dragStartPoint = [self convertPoint:event.locationInWindow fromView:nil];
    self.didDrag = NO;
}

- (void)mouseDragged:(NSEvent *)event {
    if (self.didDrag || self.itemIdentifier.length == 0) return;
    NSPoint currentPoint = [self convertPoint:event.locationInWindow fromView:nil];
    if (hypot(currentPoint.x - self.dragStartPoint.x, currentPoint.y - self.dragStartPoint.y) < 4) return;
    self.didDrag = YES;

    NSView *card = self.superview;
    NSPasteboardItem *pasteboardItem = [[NSPasteboardItem alloc] init];
    [pasteboardItem setString:self.itemIdentifier forType:ShelfSnippetDragType];
    NSDraggingItem *draggingItem = [[NSDraggingItem alloc] initWithPasteboardWriter:pasteboardItem];
    NSBitmapImageRep *bitmap = [card bitmapImageRepForCachingDisplayInRect:card.bounds];
    [card cacheDisplayInRect:card.bounds toBitmapImageRep:bitmap];
    NSImage *image = [[NSImage alloc] initWithSize:card.bounds.size];
    [image addRepresentation:bitmap];
    [draggingItem setDraggingFrame:[card convertRect:card.bounds toView:nil] contents:image];
    [self beginDraggingSessionWithItems:@[draggingItem] event:event source:self];
}

- (NSDragOperation)draggingSession:(NSDraggingSession *)session sourceOperationMaskForDraggingContext:(NSDraggingContext)context {
    return NSDragOperationMove;
}
@end

@interface ShelfCollectionItem : NSCollectionViewItem
@property(nonatomic, strong) NSTextField *noteLabel;
@property(nonatomic, strong) NSTextField *contentLabel;
@property(nonatomic, strong) NSButton *pasteButton;
@property(nonatomic, strong) NSButton *editButton;
@property(nonatomic, strong) NSButton *deleteButton;
@property(nonatomic, strong) NSButton *pinButton;
@property(nonatomic, strong) ShelfDragHandleView *dragHandle;
@property(nonatomic) BOOL pinned;
- (void)configureWithItem:(NSDictionary *)item index:(NSInteger)index target:(id)target;
@end

@implementation ShelfCollectionItem

- (void)loadView {
    ShelfCardView *card = [[ShelfCardView alloc] initWithFrame:NSMakeRect(0, 0, 280, 142)];
    card.material = NSVisualEffectMaterialContentBackground;
    card.blendingMode = NSVisualEffectBlendingModeWithinWindow;
    card.state = NSVisualEffectStateActive;
    card.wantsLayer = YES;
    card.layer.cornerRadius = 8;
    card.layer.cornerCurve = kCACornerCurveContinuous;
    card.layer.masksToBounds = YES;
    self.view = card;

    self.noteLabel = [NSTextField labelWithString:@""];
    self.noteLabel.font = [NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
    self.noteLabel.textColor = NSColor.secondaryLabelColor;
    self.noteLabel.lineBreakMode = NSLineBreakByTruncatingTail;
    self.noteLabel.selectable = NO;
    self.noteLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:self.noteLabel];

    self.contentLabel = [NSTextField wrappingLabelWithString:@""];
    self.contentLabel.font = [NSFont systemFontOfSize:13 weight:NSFontWeightRegular];
    self.contentLabel.maximumNumberOfLines = 5;
    self.contentLabel.lineBreakMode = NSLineBreakByWordWrapping;
    self.contentLabel.cell.wraps = YES;
    self.contentLabel.cell.truncatesLastVisibleLine = YES;
    self.contentLabel.selectable = NO;
    self.contentLabel.alignment = NSTextAlignmentLeft;
    self.contentLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:self.contentLabel];

    self.dragHandle = [[ShelfDragHandleView alloc] init];
    self.dragHandle.image = [NSImage imageWithSystemSymbolName:@"line.3.horizontal" accessibilityDescription:@"拖拽排序"];
    self.dragHandle.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:12 weight:NSFontWeightSemibold];
    self.dragHandle.imageScaling = NSImageScaleProportionallyDown;
    self.dragHandle.toolTip = @"按住并拖拽排序";
    self.dragHandle.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:self.dragHandle];

    self.pasteButton = [self cardButton:@"doc.on.doc" tooltip:@"直接粘贴"];
    self.editButton = [self cardButton:@"pencil" tooltip:@"编辑"];
    self.deleteButton = [self cardButton:@"trash" tooltip:@"删除"];
    self.pinButton = [self cardButton:@"pin" tooltip:@"置顶"];
    [card addSubview:self.pasteButton];
    [card addSubview:self.editButton];
    [card addSubview:self.deleteButton];
    [card addSubview:self.pinButton];

    [NSLayoutConstraint activateConstraints:@[
        [self.noteLabel.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:15],
        [self.noteLabel.trailingAnchor constraintLessThanOrEqualToAnchor:self.pinButton.leadingAnchor constant:-8],
        [self.noteLabel.centerYAnchor constraintEqualToAnchor:self.pasteButton.centerYAnchor],
        [self.contentLabel.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:15],
        [self.contentLabel.trailingAnchor constraintEqualToAnchor:self.dragHandle.leadingAnchor constant:-8],
        [self.contentLabel.topAnchor constraintEqualToAnchor:card.topAnchor constant:15],
        [self.contentLabel.bottomAnchor constraintLessThanOrEqualToAnchor:self.pasteButton.topAnchor constant:-10],
        [self.dragHandle.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-10],
        [self.dragHandle.topAnchor constraintEqualToAnchor:card.topAnchor constant:9],
        [self.dragHandle.widthAnchor constraintEqualToConstant:22],
        [self.dragHandle.heightAnchor constraintEqualToConstant:22],
        [self.pasteButton.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-9],
        [self.pasteButton.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-8],
        [self.editButton.trailingAnchor constraintEqualToAnchor:self.pasteButton.leadingAnchor constant:-2],
        [self.editButton.centerYAnchor constraintEqualToAnchor:self.pasteButton.centerYAnchor],
        [self.deleteButton.trailingAnchor constraintEqualToAnchor:self.editButton.leadingAnchor constant:-2],
        [self.deleteButton.centerYAnchor constraintEqualToAnchor:self.pasteButton.centerYAnchor],
        [self.pinButton.trailingAnchor constraintEqualToAnchor:self.deleteButton.leadingAnchor constant:-2],
        [self.pinButton.centerYAnchor constraintEqualToAnchor:self.pasteButton.centerYAnchor]
    ]];
    [self updateSelectionStyle];
}

- (NSButton *)cardButton:(NSString *)symbol tooltip:(NSString *)tooltip {
    NSButton *button = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:tooltip] target:nil action:nil];
    button.bordered = NO;
    button.toolTip = tooltip;
    button.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:12 weight:NSFontWeightRegular];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [button.widthAnchor constraintEqualToConstant:26].active = YES;
    [button.heightAnchor constraintEqualToConstant:26].active = YES;
    return button;
}

- (void)configureWithItem:(NSDictionary *)item index:(NSInteger)index target:(id)target {
    ShelfCardView *card = (ShelfCardView *)self.view;
    card.itemIndex = index;
    card.actionTarget = target;
    self.dragHandle.itemIdentifier = item[@"id"];
    self.pinned = [item[@"pinned"] boolValue];
    NSString *note = item[@"note"] ?: @"";
    self.noteLabel.stringValue = note;
    self.noteLabel.hidden = note.length == 0;
    self.contentLabel.stringValue = ShelfDisplayPreview(item[@"text"] ?: @"", 700);

    self.pinButton.image = [NSImage imageWithSystemSymbolName:(self.pinned ? @"pin.fill" : @"pin") accessibilityDescription:nil];
    self.pinButton.toolTip = self.pinned ? @"取消置顶" : @"置顶";
    NSArray<NSButton *> *buttons = @[self.pasteButton, self.editButton, self.deleteButton, self.pinButton];
    NSArray<NSString *> *actions = @[@"copyRow:", @"editRow:", @"deleteRow:", @"togglePinnedRow:"];
    for (NSInteger buttonIndex = 0; buttonIndex < buttons.count; buttonIndex++) {
        buttons[buttonIndex].target = target;
        buttons[buttonIndex].action = NSSelectorFromString(actions[buttonIndex]);
        buttons[buttonIndex].tag = index;
    }
    [self updateSelectionStyle];
}

- (void)setSelected:(BOOL)selected {
    [super setSelected:selected];
    [self updateSelectionStyle];
}

- (void)updateSelectionStyle {
    if (!self.view.layer) return;
    NSColor *secondaryColor = NSColor.secondaryLabelColor;
    ShelfCardView *card = (ShelfCardView *)self.view;
    card.selectedStyle = self.selected;
    self.contentLabel.textColor = NSColor.labelColor;
    self.noteLabel.textColor = secondaryColor;
    self.pasteButton.contentTintColor = secondaryColor;
    self.editButton.contentTintColor = secondaryColor;
    self.deleteButton.contentTintColor = secondaryColor;
    self.pinButton.contentTintColor = self.pinned ? NSColor.controlAccentColor : secondaryColor;
    self.dragHandle.contentTintColor = secondaryColor;
}

@end

@interface ShelfAppDelegate : NSObject <NSApplicationDelegate, NSWindowDelegate, NSTableViewDataSource, NSTableViewDelegate, NSCollectionViewDataSource, NSCollectionViewDelegateFlowLayout, NSSearchFieldDelegate>
@property(nonatomic, strong) NSStatusItem *statusItem;
@property(nonatomic, strong) ShelfPanel *panel;
@property(nonatomic, strong) ShelfHelpPanel *helpPanel;
@property(nonatomic, strong) NSTableView *tableView;
@property(nonatomic, strong) NSScrollView *tableScrollView;
@property(nonatomic, strong) NSCollectionView *collectionView;
@property(nonatomic, strong) NSScrollView *collectionScrollView;
@property(nonatomic, strong) NSCollectionViewFlowLayout *collectionLayout;
@property(nonatomic, strong) ShelfSearchField *searchField;
@property(nonatomic, strong) NSSegmentedControl *sectionControl;
@property(nonatomic, strong) NSTextField *pausedLabel;
@property(nonatomic, strong) NSButton *permissionButton;
@property(nonatomic, strong) NSButton *toolbarActionButton;
@property(nonatomic, copy) NSArray<NSMutableDictionary *> *smsItems;
@property(nonatomic, copy) NSString *smsStatus;
@property(nonatomic) BOOL smsLoading;
@property(nonatomic) BOOL smsHasLoaded;
@property(nonatomic, strong) NSTimer *smsTimer;
@property(nonatomic, strong) ShelfMobileStore *mobileStore;
@property(nonatomic) BOOL mobileLoading;
@property(nonatomic, copy) NSString *mobileStatus;
@property(nonatomic, strong) dispatch_queue_t clipboardQueue;
@property(nonatomic, strong) NSImageView *emptyImageView;
@property(nonatomic, strong) NSTextField *emptyLabel;
@property(nonatomic, strong) NSMenuItem *monitorMenuItem;
@property(nonatomic, strong) NSMutableArray<NSMutableDictionary *> *history;
@property(nonatomic, strong) NSMutableArray<NSMutableDictionary *> *snippets;
@property(nonatomic, copy) NSArray<NSMutableDictionary *> *visibleItems;
@property(nonatomic, strong) NSTimer *clipboardTimer;
@property(nonatomic, strong) NSTimer *hotKeyPollingTimer;
@property(nonatomic, strong) id editingShortcutMonitor;
@property(nonatomic) NSInteger pasteboardChangeCount;
@property(nonatomic) BOOL monitoring;
@property(nonatomic, copy) NSString *theme;
@property(nonatomic) EventHotKeyRef hotKeyRef;
@property(nonatomic) EventHandlerRef hotKeyHandlerRef;
@property(nonatomic) CFMachPortRef hotKeyEventTap;
@property(nonatomic) CFRunLoopSourceRef hotKeyEventTapSource;
@property(nonatomic) CFTimeInterval lastHotKeyActivationTime;
@property(nonatomic) BOOL hotKeyChordWasDown;
@property(nonatomic, strong) NSURL *archiveURL;
@property(nonatomic, strong) NSURL *configurationURL;
@property(nonatomic, strong) NSRunningApplication *previousApplication;
- (void)installHotKeyEventTapIfPossible;
- (void)removeHotKeyEventTap;
- (void)handleGlobalHotKey;
- (void)startHotKeyPollingFallback;
@end

static OSStatus ShelfHotKeyHandler(EventHandlerCallRef nextHandler, EventRef event, void *userData) {
    ShelfAppDelegate *delegate = (__bridge ShelfAppDelegate *)userData;
    [delegate performSelectorOnMainThread:@selector(handleGlobalHotKey) withObject:nil waitUntilDone:NO];
    return noErr;
}

static CGEventRef ShelfHotKeyEventTapCallback(CGEventTapProxy proxy, CGEventType type, CGEventRef event, void *userInfo) {
    ShelfAppDelegate *delegate = (__bridge ShelfAppDelegate *)userInfo;
    if (type == kCGEventTapDisabledByTimeout || type == kCGEventTapDisabledByUserInput) {
        if (delegate.hotKeyEventTap && AXIsProcessTrusted()) CGEventTapEnable(delegate.hotKeyEventTap, true);
        return event;
    }
    if (type != kCGEventKeyDown || CGEventGetIntegerValueField(event, kCGKeyboardEventAutorepeat) != 0) return event;

    CGKeyCode keyCode = (CGKeyCode)CGEventGetIntegerValueField(event, kCGKeyboardEventKeycode);
    CGEventFlags flags = CGEventGetFlags(event);
    BOOL hasRequiredModifiers = (flags & kCGEventFlagMaskCommand) && (flags & kCGEventFlagMaskAlternate);
    BOOL hasConflictingModifiers = flags & (kCGEventFlagMaskShift | kCGEventFlagMaskControl);
    if (keyCode == kVK_ANSI_V && hasRequiredModifiers && !hasConflictingModifiers) {
        [delegate performSelectorOnMainThread:@selector(handleGlobalHotKey) withObject:nil waitUntilDone:NO];
    }
    return event;
}

@implementation ShelfAppDelegate

- (void)applicationDidFinishLaunching:(NSNotification *)notification {
    self.history = [NSMutableArray array];
    self.snippets = [NSMutableArray array];
    self.smsItems = @[];
    self.monitoring = YES;
    self.theme = @"light";
    self.pasteboardChangeCount = NSPasteboard.generalPasteboard.changeCount;
    [self prepareArchiveURL];
    self.mobileStore = [[ShelfMobileStore alloc] initWithDirectory:[self.archiveURL.URLByDeletingLastPathComponent URLByAppendingPathComponent:@"MobileClipboard" isDirectory:YES]];
    self.clipboardQueue = dispatch_queue_create("com.cheng.ClipboardShelf.clipboard", DISPATCH_QUEUE_SERIAL);
    [self loadArchive];
    [self applyTheme];
    NSApplication.sharedApplication.applicationIconImage = [NSImage imageNamed:@"AppIcon"];
    [self buildStatusItem];
    [self buildPanel];
    [self installEditingShortcuts];
    [self registerHotKey];
    [self startHotKeyPollingFallback];
    [self startClipboardMonitoring];
    self.smsTimer = [NSTimer scheduledTimerWithTimeInterval:3 target:self selector:@selector(refreshSMSIfVisible:) userInfo:nil repeats:YES];
    [self reloadVisibleItems];
    [self showPanel:nil];
}

- (void)applicationDidBecomeActive:(NSNotification *)notification {
    [self updateAccessibilityPermissionUI];
    [self installHotKeyEventTapIfPossible];
}

- (void)applicationWillTerminate:(NSNotification *)notification {
    [self.clipboardTimer invalidate];
    [self.smsTimer invalidate];
    [self.hotKeyPollingTimer invalidate];
    if (self.editingShortcutMonitor) [NSEvent removeMonitor:self.editingShortcutMonitor];
    if (self.hotKeyRef) UnregisterEventHotKey(self.hotKeyRef);
    if (self.hotKeyHandlerRef) RemoveEventHandler(self.hotKeyHandlerRef);
    [self removeHotKeyEventTap];
}

- (void)installEditingShortcuts {
    __weak typeof(self) weakSelf = self;
    self.editingShortcutMonitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskKeyDown handler:^NSEvent *(NSEvent *event) {
        ShelfAppDelegate *strongSelf = weakSelf;
        if (!strongSelf.panel.attachedSheet) return event;

        NSEventModifierFlags modifiers = event.modifierFlags & NSEventModifierFlagDeviceIndependentFlagsMask;
        if (!(modifiers & NSEventModifierFlagControl) || (modifiers & (NSEventModifierFlagCommand | NSEventModifierFlagOption))) {
            return event;
        }
        NSResponder *firstResponder = NSApplication.sharedApplication.keyWindow.firstResponder;
        if (![firstResponder isKindOfClass:NSTextView.class]) return event;

        NSString *key = event.charactersIgnoringModifiers.lowercaseString;
        NSTextView *textView = (NSTextView *)firstResponder;
        if ([key isEqualToString:@"c"]) {
            [textView copy:nil];
            return nil;
        }
        if ([key isEqualToString:@"v"]) {
            [textView paste:nil];
            return nil;
        }
        return event;
    }];
}

- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)sender {
    return NO;
}

#pragma mark - UI construction

- (void)buildStatusItem {
    self.statusItem = [NSStatusBar.systemStatusBar statusItemWithLength:NSSquareStatusItemLength];
    NSImage *image = [NSImage imageWithSystemSymbolName:@"clipboard" accessibilityDescription:@"剪贴架"];
    image.template = YES;
    self.statusItem.button.image = image;
    self.statusItem.button.toolTip = @"剪贴架";

    NSMenu *menu = [[NSMenu alloc] init];
    NSMenuItem *openItem = [[NSMenuItem alloc] initWithTitle:@"打开剪贴架" action:@selector(showPanel:) keyEquivalent:@"v"];
    openItem.keyEquivalentModifierMask = NSEventModifierFlagCommand | NSEventModifierFlagOption;
    openItem.target = self;
    [menu addItem:openItem];
    [menu addItem:NSMenuItem.separatorItem];

    self.monitorMenuItem = [[NSMenuItem alloc] initWithTitle:@"暂停记录" action:@selector(toggleMonitoring:) keyEquivalent:@""];
    self.monitorMenuItem.target = self;
    [menu addItem:self.monitorMenuItem];
    [menu addItem:NSMenuItem.separatorItem];

    NSMenuItem *restartItem = [[NSMenuItem alloc] initWithTitle:@"重启应用" action:@selector(restartApplication:) keyEquivalent:@""];
    restartItem.target = self;
    [menu addItem:restartItem];

    NSMenuItem *quitItem = [[NSMenuItem alloc] initWithTitle:@"退出剪贴架" action:@selector(terminate:) keyEquivalent:@"q"];
    quitItem.target = NSApplication.sharedApplication;
    [menu addItem:quitItem];
    self.statusItem.menu = menu;
    [self updateMonitoringUI];
}

- (void)buildPanel {
    self.panel = [[ShelfPanel alloc] initWithContentRect:NSMakeRect(0, 0, 960, 610)
                                               styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView | NSWindowStyleMaskNonactivatingPanel
                                                 backing:NSBackingStoreBuffered
                                                   defer:NO];
    self.panel.title = @"剪贴架";
    self.panel.titleVisibility = NSWindowTitleHidden;
    self.panel.titlebarAppearsTransparent = YES;
    self.panel.titlebarSeparatorStyle = NSTitlebarSeparatorStyleNone;
    self.panel.opaque = NO;
    self.panel.backgroundColor = NSColor.clearColor;
    self.panel.hasShadow = YES;
    self.panel.animationBehavior = NSWindowAnimationBehaviorNone;
    self.panel.restorable = NO;
    self.panel.movableByWindowBackground = YES;
    self.panel.level = NSFloatingWindowLevel;
    self.panel.collectionBehavior = NSWindowCollectionBehaviorCanJoinAllSpaces | NSWindowCollectionBehaviorFullScreenAuxiliary | NSWindowCollectionBehaviorStationary;
    self.panel.minSize = NSMakeSize(840, 500);
    self.panel.releasedWhenClosed = NO;
    self.panel.delegate = self;

    NSVisualEffectView *root = [[NSVisualEffectView alloc] initWithFrame:self.panel.contentView.bounds];
    root.material = NSVisualEffectMaterialUnderWindowBackground;
    root.blendingMode = NSVisualEffectBlendingModeBehindWindow;
    root.state = NSVisualEffectStateActive;
    root.wantsLayer = YES;
    root.layer.cornerRadius = 14;
    root.layer.cornerCurve = kCACornerCurveContinuous;
    root.layer.masksToBounds = YES;
    root.translatesAutoresizingMaskIntoConstraints = NO;
    self.panel.contentView = root;

    NSVisualEffectView *header = [[NSVisualEffectView alloc] init];
    header.material = NSVisualEffectMaterialHeaderView;
    header.blendingMode = NSVisualEffectBlendingModeWithinWindow;
    header.state = NSVisualEffectStateActive;
    header.emphasized = YES;
    header.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:header];

    NSImageView *titleIcon = [[NSImageView alloc] init];
    titleIcon.image = [NSImage imageNamed:@"AppIcon"];
    titleIcon.imageScaling = NSImageScaleProportionallyUpOrDown;
    titleIcon.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:titleIcon];

    NSTextField *titleLabel = [NSTextField labelWithString:@"剪贴架"];
    titleLabel.font = [NSFont systemFontOfSize:16 weight:NSFontWeightSemibold];
    titleLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:titleLabel];

    NSStackView *titleStack = [NSStackView stackViewWithViews:@[titleIcon, titleLabel]];
    titleStack.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    titleStack.alignment = NSLayoutAttributeCenterY;
    titleStack.spacing = 7;
    titleStack.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:titleStack];

    self.pausedLabel = [NSTextField labelWithString:@"记录已暂停"];
    self.pausedLabel.font = [NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
    self.pausedLabel.textColor = NSColor.secondaryLabelColor;
    self.pausedLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:self.pausedLabel];

    self.permissionButton = [NSButton buttonWithTitle:@"开启自动粘贴" target:self action:@selector(requestAccessibilityPermission:)];
    self.permissionButton.image = [NSImage imageWithSystemSymbolName:@"lock.shield" accessibilityDescription:nil];
    self.permissionButton.imagePosition = NSImageLeading;
    if (@available(macOS 26.0, *)) {
        self.permissionButton.bezelStyle = NSBezelStyleGlass;
    } else {
        self.permissionButton.bezelStyle = NSBezelStyleToolbar;
    }
    self.permissionButton.controlSize = NSControlSizeSmall;
    self.permissionButton.font = [NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
    self.permissionButton.toolTip = @"允许剪贴架把选中的内容直接粘贴到其他应用";
    self.permissionButton.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:self.permissionButton];

    NSButton *moreButton = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"ellipsis" accessibilityDescription:@"更多操作"] target:self action:@selector(showMoreMenu:)];
    if (@available(macOS 26.0, *)) {
        moreButton.bezelStyle = NSBezelStyleGlass;
    } else {
        moreButton.bezelStyle = NSBezelStyleToolbar;
    }
    moreButton.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:14 weight:NSFontWeightMedium];
    moreButton.toolTip = @"更多操作";
    moreButton.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:moreButton];

    self.sectionControl = [NSSegmentedControl segmentedControlWithLabels:@[@"历史记录", @"移动端短信", @"移动端记录", @"固定配置"] trackingMode:NSSegmentSwitchTrackingSelectOne target:self action:@selector(sectionChanged:)];
    self.sectionControl.selectedSegment = ShelfSectionSnippets;
    self.sectionControl.segmentStyle = NSSegmentStyleRounded;
    self.sectionControl.controlSize = NSControlSizeRegular;
    self.sectionControl.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:self.sectionControl];

    self.searchField = [[ShelfSearchField alloc] init];
    self.searchField.placeholderString = @"搜索内容或备注";
    self.searchField.controlSize = NSControlSizeRegular;
    self.searchField.delegate = self;
    __weak typeof(self) weakSelf = self;
    self.searchField.navigationHandler = ^BOOL(NSEvent *event) {
        return [weakSelf handleSearchNavigation:event];
    };
    self.searchField.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:self.searchField];

    NSButton *addButton = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:@"plus" accessibilityDescription:@"添加固定配置"] target:self action:@selector(addSnippet:)];
    if (@available(macOS 26.0, *)) {
        addButton.bezelStyle = NSBezelStyleGlass;
    } else {
        addButton.bezelStyle = NSBezelStyleToolbar;
    }
    addButton.controlSize = NSControlSizeRegular;
    addButton.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:13 weight:NSFontWeightMedium];
    addButton.toolTip = @"添加固定配置";
    addButton.translatesAutoresizingMaskIntoConstraints = NO;
    self.toolbarActionButton = addButton;
    [header addSubview:addButton];

    NSBox *separator = [[NSBox alloc] init];
    separator.boxType = NSBoxSeparator;
    separator.alphaValue = 0.55;
    separator.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:separator];

    self.tableScrollView = [[NSScrollView alloc] init];
    self.tableScrollView.hasVerticalScroller = YES;
    self.tableScrollView.autohidesScrollers = YES;
    self.tableScrollView.drawsBackground = NO;
    self.tableScrollView.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:self.tableScrollView];

    self.tableView = [[NSTableView alloc] init];
    self.tableView.headerView = nil;
    self.tableView.backgroundColor = NSColor.clearColor;
    self.tableView.style = NSTableViewStyleInset;
    self.tableView.rowSizeStyle = NSTableViewRowSizeStyleCustom;
    self.tableView.rowHeight = 74;
    self.tableView.intercellSpacing = NSMakeSize(0, 4);
    self.tableView.selectionHighlightStyle = NSTableViewSelectionHighlightStyleRegular;
    self.tableView.delegate = self;
    self.tableView.dataSource = self;
    self.tableView.action = @selector(copySelectedRow:);
    self.tableView.doubleAction = @selector(copySelectedRow:);
    self.tableView.target = self;
    NSTableColumn *column = [[NSTableColumn alloc] initWithIdentifier:@"main"];
    column.resizingMask = NSTableColumnAutoresizingMask;
    [self.tableView addTableColumn:column];
    self.tableScrollView.documentView = self.tableView;

    self.collectionScrollView = [[NSScrollView alloc] init];
    self.collectionScrollView.hasVerticalScroller = YES;
    self.collectionScrollView.autohidesScrollers = YES;
    self.collectionScrollView.drawsBackground = NO;
    self.collectionScrollView.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:self.collectionScrollView];

    self.collectionLayout = [[NSCollectionViewFlowLayout alloc] init];
    self.collectionLayout.sectionInset = NSEdgeInsetsMake(18, 18, 18, 18);
    self.collectionLayout.minimumInteritemSpacing = 12;
    self.collectionLayout.minimumLineSpacing = 12;
    self.collectionLayout.itemSize = NSMakeSize(292, 142);

    self.collectionView = [[NSCollectionView alloc] init];
    self.collectionView.backgroundColors = @[NSColor.clearColor];
    self.collectionView.collectionViewLayout = self.collectionLayout;
    self.collectionView.selectable = YES;
    self.collectionView.allowsMultipleSelection = NO;
    self.collectionView.dataSource = self;
    self.collectionView.delegate = self;
    [self.collectionView registerForDraggedTypes:@[ShelfSnippetDragType]];
    [self.collectionView registerClass:ShelfCollectionItem.class forItemWithIdentifier:@"ShelfCollectionItem"];
    self.collectionScrollView.documentView = self.collectionView;

    self.emptyImageView = [[NSImageView alloc] init];
    self.emptyImageView.image = [NSImage imageWithSystemSymbolName:@"tray" accessibilityDescription:nil];
    self.emptyImageView.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:25 weight:NSFontWeightRegular];
    self.emptyImageView.contentTintColor = NSColor.tertiaryLabelColor;
    self.emptyImageView.translatesAutoresizingMaskIntoConstraints = NO;

    self.emptyLabel = [NSTextField labelWithString:@"暂无复制记录"];
    self.emptyLabel.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    self.emptyLabel.textColor = NSColor.secondaryLabelColor;
    self.emptyLabel.alignment = NSTextAlignmentCenter;
    self.emptyLabel.translatesAutoresizingMaskIntoConstraints = NO;

    NSStackView *emptyStack = [NSStackView stackViewWithViews:@[self.emptyImageView, self.emptyLabel]];
    emptyStack.orientation = NSUserInterfaceLayoutOrientationVertical;
    emptyStack.alignment = NSLayoutAttributeCenterX;
    emptyStack.spacing = 9;
    emptyStack.translatesAutoresizingMaskIntoConstraints = NO;
    [root addSubview:emptyStack];

    [NSLayoutConstraint activateConstraints:@[
        [header.topAnchor constraintEqualToAnchor:root.topAnchor],
        [header.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [header.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [header.heightAnchor constraintEqualToConstant:116],

        [titleStack.centerXAnchor constraintEqualToAnchor:header.centerXAnchor],
        [titleStack.topAnchor constraintEqualToAnchor:header.topAnchor constant:18],
        [titleIcon.widthAnchor constraintEqualToConstant:22],
        [titleIcon.heightAnchor constraintEqualToConstant:22],
        [moreButton.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-17],
        [moreButton.centerYAnchor constraintEqualToAnchor:titleStack.centerYAnchor],
        [moreButton.widthAnchor constraintEqualToConstant:26],
        [moreButton.heightAnchor constraintEqualToConstant:26],
        [self.permissionButton.trailingAnchor constraintEqualToAnchor:moreButton.leadingAnchor constant:-7],
        [self.permissionButton.centerYAnchor constraintEqualToAnchor:moreButton.centerYAnchor],
        [self.permissionButton.widthAnchor constraintGreaterThanOrEqualToConstant:128],
        [self.pausedLabel.trailingAnchor constraintEqualToAnchor:self.permissionButton.leadingAnchor constant:-10],
        [self.pausedLabel.centerYAnchor constraintEqualToAnchor:moreButton.centerYAnchor],

        [self.sectionControl.leadingAnchor constraintEqualToAnchor:header.leadingAnchor constant:18],
        [self.sectionControl.bottomAnchor constraintEqualToAnchor:header.bottomAnchor constant:-16],
        [self.sectionControl.widthAnchor constraintEqualToConstant:424],
        [self.sectionControl.heightAnchor constraintEqualToConstant:28],
        [self.searchField.leadingAnchor constraintEqualToAnchor:self.sectionControl.trailingAnchor constant:12],
        [self.searchField.centerYAnchor constraintEqualToAnchor:self.sectionControl.centerYAnchor],
        [self.searchField.heightAnchor constraintEqualToConstant:30],
        [addButton.leadingAnchor constraintEqualToAnchor:self.searchField.trailingAnchor constant:8],
        [addButton.trailingAnchor constraintEqualToAnchor:header.trailingAnchor constant:-18],
        [addButton.centerYAnchor constraintEqualToAnchor:self.sectionControl.centerYAnchor],
        [addButton.widthAnchor constraintEqualToConstant:32],
        [addButton.heightAnchor constraintEqualToConstant:28],

        [separator.topAnchor constraintEqualToAnchor:header.bottomAnchor],
        [separator.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [separator.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [self.tableScrollView.topAnchor constraintEqualToAnchor:separator.bottomAnchor],
        [self.tableScrollView.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [self.tableScrollView.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [self.tableScrollView.bottomAnchor constraintEqualToAnchor:root.bottomAnchor],
        [self.collectionScrollView.topAnchor constraintEqualToAnchor:separator.bottomAnchor],
        [self.collectionScrollView.leadingAnchor constraintEqualToAnchor:root.leadingAnchor],
        [self.collectionScrollView.trailingAnchor constraintEqualToAnchor:root.trailingAnchor],
        [self.collectionScrollView.bottomAnchor constraintEqualToAnchor:root.bottomAnchor],
        [emptyStack.centerXAnchor constraintEqualToAnchor:self.collectionScrollView.centerXAnchor],
        [emptyStack.centerYAnchor constraintEqualToAnchor:self.collectionScrollView.centerYAnchor],
        [self.emptyLabel.widthAnchor constraintLessThanOrEqualToConstant:560],
        [self.emptyImageView.widthAnchor constraintEqualToConstant:30],
        [self.emptyImageView.heightAnchor constraintEqualToConstant:30]
    ]];
    [self updateMonitoringUI];
    [self updateAccessibilityPermissionUI];
}

#pragma mark - Panel and menu actions

- (void)restartApplication:(id)sender {
    if (self.panel.attachedSheet) {
        NSBeep();
        return;
    }
    [self persistArchive];

    // Wait for this process to exit so Launch Services opens a fresh instance.
    NSString *script = @"attempt=0; while /bin/kill -0 \"$2\" 2>/dev/null; do "
                        "attempt=$((attempt + 1)); [ \"$attempt\" -lt 100 ] || exit 1; "
                        "/bin/sleep 0.1; done; exec /usr/bin/open \"$1\"";
    NSTask *relauncher = [[NSTask alloc] init];
    relauncher.executableURL = [NSURL fileURLWithPath:@"/bin/sh"];
    relauncher.arguments = @[@"-c", script,
        @"ClipboardShelf-relaunch", NSBundle.mainBundle.bundlePath,
        [NSString stringWithFormat:@"%d", NSProcessInfo.processInfo.processIdentifier]];
    relauncher.standardInput = [NSFileHandle fileHandleForReadingAtPath:@"/dev/null"];
    relauncher.standardOutput = [NSFileHandle fileHandleForWritingAtPath:@"/dev/null"];
    relauncher.standardError = [NSFileHandle fileHandleForWritingAtPath:@"/dev/null"];
    NSError *error = nil;
    if (![relauncher launchAndReturnError:&error]) {
        NSAlert *alert = [NSAlert alertWithError:error];
        [self showPanel:nil];
        [alert beginSheetModalForWindow:self.panel completionHandler:nil];
        return;
    }
    [NSApp terminate:nil];
}

- (void)positionPanelNearMouse {
    NSPoint mouseLocation = NSEvent.mouseLocation;
    NSScreen *targetScreen = nil;
    for (NSScreen *screen in NSScreen.screens) {
        if (NSPointInRect(mouseLocation, screen.frame)) {
            targetScreen = screen;
            break;
        }
    }
    if (!targetScreen) targetScreen = NSScreen.mainScreen;

    NSRect visibleFrame = targetScreen.visibleFrame;
    NSSize panelSize = self.panel.frame.size;
    CGFloat gap = 10;
    CGFloat originX = mouseLocation.x - panelSize.width / 2;
    CGFloat originY = mouseLocation.y - gap - panelSize.height;
    if (originY < NSMinY(visibleFrame)) {
        CGFloat originAboveMouse = mouseLocation.y + gap;
        originY = originAboveMouse + panelSize.height <= NSMaxY(visibleFrame)
            ? originAboveMouse
            : mouseLocation.y - panelSize.height / 2;
    }
    originX = MIN(MAX(originX, NSMinX(visibleFrame)), NSMaxX(visibleFrame) - panelSize.width);
    originY = MIN(MAX(originY, NSMinY(visibleFrame)), NSMaxY(visibleFrame) - panelSize.height);
    NSRect targetFrame = NSMakeRect(originX, originY, panelSize.width, panelSize.height);
    [self.panel setFrame:targetFrame display:NO animate:NO];
}

- (void)showPanel:(id)sender {
    BOOL secureInputActive = IsSecureEventInputEnabled();
    NSRunningApplication *frontmostApplication = NSWorkspace.sharedWorkspace.frontmostApplication;
    if (frontmostApplication.processIdentifier != NSProcessInfo.processInfo.processIdentifier) {
        self.previousApplication = frontmostApplication;
    }
    BOOL needsReveal = !self.panel.visible;
    if (needsReveal) {
        self.panel.animationBehavior = NSWindowAnimationBehaviorNone;
        self.panel.alphaValue = 0;
        [self positionPanelNearMouse];
    }
    self.sectionControl.selectedSegment = ShelfSectionSnippets;
    self.searchField.stringValue = @"";
    [self reloadVisibleItems];
    if (needsReveal) [self.panel orderFrontRegardless];
    if (!secureInputActive) [NSApplication.sharedApplication activateIgnoringOtherApps:YES];
    [self.panel makeKeyWindow];
    dispatch_async(dispatch_get_main_queue(), ^{
        self.panel.alphaValue = 1;
        [self updateCollectionItemSize];
        [self.panel makeFirstResponder:self.searchField];
        [self.searchField.currentEditor selectAll:nil];
    });
}

- (void)togglePanel:(id)sender {
    if (self.panel.visible) {
        [self dismissPanelRestoringPreviousApplication];
    } else {
        [self showPanel:nil];
    }
}

- (void)windowDidResignKey:(NSNotification *)notification {
    if (!self.panel.attachedSheet) [self.panel orderOut:nil];
}

- (void)windowDidResize:(NSNotification *)notification {
    [self updateCollectionItemSize];
}

- (void)sectionChanged:(id)sender {
    [self reloadVisibleItems];
    [self refreshSMSIfVisible:nil];
    if (self.sectionControl.selectedSegment == ShelfSectionMobile) [self receiveMobileClipboard:NO];
}

- (void)controlTextDidChange:(NSNotification *)notification {
    [self reloadVisibleItems];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)textView doCommandBySelector:(SEL)commandSelector {
    if (control != self.searchField) return NO;

    if (commandSelector == @selector(moveUp:)) {
        [self moveVerticalSelectionByDirection:-1];
        return YES;
    }
    if (commandSelector == @selector(moveDown:)) {
        [self moveVerticalSelectionByDirection:1];
        return YES;
    }
    if (commandSelector == @selector(moveLeft:) && self.searchField.stringValue.length == 0) {
        if (self.sectionControl.selectedSegment == ShelfSectionSnippets) {
            [self moveSelectionByOffset:-1];
        }
        return YES;
    }
    if (commandSelector == @selector(moveRight:) && self.searchField.stringValue.length == 0) {
        if (self.sectionControl.selectedSegment == ShelfSectionSnippets) {
            [self moveSelectionByOffset:1];
        }
        return YES;
    }
    if (commandSelector == @selector(insertTab:) || commandSelector == @selector(insertBacktab:)) {
        [self toggleSection];
        return YES;
    }
    if (commandSelector == @selector(insertNewline:) || commandSelector == @selector(insertNewlineIgnoringFieldEditor:)) {
        if (self.visibleItems.count > 0) {
            [self copyItemAtVisibleRow:[self selectedVisibleItemIndex]];
        }
        return YES;
    }
    if (commandSelector == @selector(cancelOperation:)) {
        if (self.searchField.stringValue.length > 0) {
            self.searchField.stringValue = @"";
            [self reloadVisibleItems];
        } else {
            [self dismissPanelRestoringPreviousApplication];
        }
        return YES;
    }
    return NO;
}

- (BOOL)handleSearchNavigation:(NSEvent *)event {
    switch (event.keyCode) {
        case kVK_UpArrow:
            [self moveVerticalSelectionByDirection:-1];
            return YES;
        case kVK_DownArrow:
            [self moveVerticalSelectionByDirection:1];
            return YES;
        case kVK_LeftArrow:
        case kVK_RightArrow:
            if (self.searchField.stringValue.length > 0) return NO;
            if (self.sectionControl.selectedSegment == ShelfSectionSnippets) {
                [self moveSelectionByOffset:event.keyCode == kVK_LeftArrow ? -1 : 1];
            }
            return YES;
        case kVK_Tab:
            [self toggleSection];
            return YES;
        case kVK_Return:
        case kVK_ANSI_KeypadEnter:
            if (self.visibleItems.count == 0) return YES;
            [self copyItemAtVisibleRow:[self selectedVisibleItemIndex]];
            return YES;
        case kVK_Escape:
            if (self.searchField.stringValue.length > 0) {
                self.searchField.stringValue = @"";
                [self reloadVisibleItems];
            } else {
                [self dismissPanelRestoringPreviousApplication];
            }
            return YES;
        default:
            return NO;
    }
}

- (void)moveVerticalSelectionByDirection:(NSInteger)direction {
    NSInteger offset = self.sectionControl.selectedSegment == ShelfSectionSnippets ? direction * 3 : direction;
    [self moveSelectionByOffset:offset];
}

- (void)moveSelectionByOffset:(NSInteger)offset {
    NSInteger count = self.visibleItems.count;
    if (count == 0) return;

    NSInteger selectedIndex = [self selectedVisibleItemIndex];
    NSInteger targetIndex;
    if (selectedIndex < 0) {
        targetIndex = offset > 0 ? 0 : count - 1;
    } else {
        targetIndex = MIN(MAX(selectedIndex + offset, 0), count - 1);
    }

    if (self.sectionControl.selectedSegment == ShelfSectionSnippets) {
        NSIndexPath *indexPath = [NSIndexPath indexPathForItem:targetIndex inSection:0];
        self.collectionView.selectionIndexPaths = [NSSet setWithObject:indexPath];
        [self.collectionView scrollToItemsAtIndexPaths:[NSSet setWithObject:indexPath]
                                        scrollPosition:NSCollectionViewScrollPositionNearestHorizontalEdge | NSCollectionViewScrollPositionNearestVerticalEdge];
    } else {
        [self.tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:targetIndex] byExtendingSelection:NO];
        [self.tableView scrollRowToVisible:targetIndex];
    }
}

- (NSInteger)selectedVisibleItemIndex {
    if (self.sectionControl.selectedSegment == ShelfSectionSnippets) {
        NSIndexPath *indexPath = self.collectionView.selectionIndexPaths.anyObject;
        return indexPath ? indexPath.item : (self.visibleItems.count > 0 ? 0 : -1);
    }
    return self.tableView.selectedRow >= 0 ? self.tableView.selectedRow : (self.visibleItems.count > 0 ? 0 : -1);
}

- (void)toggleSection {
    self.sectionControl.selectedSegment = (self.sectionControl.selectedSegment + 1) % self.sectionControl.segmentCount;
    [self sectionChanged:nil];
}

- (void)updateCollectionItemSize {
    CGFloat availableWidth = self.collectionScrollView.contentSize.width - 60;
    CGFloat itemWidth = MAX(220, floor(availableWidth / 3));
    self.collectionLayout.itemSize = NSMakeSize(itemWidth, 142);
    [self.collectionLayout invalidateLayout];
}

- (void)dismissPanelRestoringPreviousApplication {
    [self dismissPanelRestoringPreviousApplicationAndPaste:NO];
}

- (void)dismissPanelRestoringPreviousApplicationAndPaste:(BOOL)shouldPaste {
    NSRunningApplication *applicationToRestore = self.previousApplication;
    [self.panel orderOut:nil];
    if (!applicationToRestore || applicationToRestore.terminated) return;

    dispatch_async(dispatch_get_main_queue(), ^{
        [applicationToRestore activateWithOptions:NSApplicationActivateIgnoringOtherApps];
        if (!shouldPaste) return;
        [self pasteIntoApplication:applicationToRestore remainingAttempts:12];
    });
}

- (void)pasteIntoApplication:(NSRunningApplication *)application remainingAttempts:(NSInteger)remainingAttempts {
    BOOL isFrontmost = NSWorkspace.sharedWorkspace.frontmostApplication.processIdentifier == application.processIdentifier;
    if (!isFrontmost && remainingAttempts > 0) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.08 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            [self pasteIntoApplication:application remainingAttempts:remainingAttempts - 1];
        });
        return;
    }

    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.12 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        CGEventSourceRef source = CGEventSourceCreate(kCGEventSourceStateHIDSystemState);
        CGEventRef pasteDown = CGEventCreateKeyboardEvent(source, kVK_ANSI_V, true);
        CGEventRef pasteUp = CGEventCreateKeyboardEvent(source, kVK_ANSI_V, false);
        if (!pasteDown || !pasteUp) {
            if (pasteDown) CFRelease(pasteDown);
            if (pasteUp) CFRelease(pasteUp);
            if (source) CFRelease(source);
            return;
        }
        CGEventSetFlags(pasteDown, kCGEventFlagMaskCommand);
        CGEventSetFlags(pasteUp, kCGEventFlagMaskCommand);
        CGEventPost(kCGHIDEventTap, pasteDown);
        CGEventPost(kCGHIDEventTap, pasteUp);
        CFRelease(pasteDown);
        CFRelease(pasteUp);
        if (source) CFRelease(source);
    });
}

- (void)showMoreMenu:(NSButton *)sender {
    NSMenu *menu = [[NSMenu alloc] init];
    NSString *monitorTitle = self.monitoring ? @"暂停记录" : @"继续记录";
    NSMenuItem *monitorItem = [[NSMenuItem alloc] initWithTitle:monitorTitle action:@selector(toggleMonitoring:) keyEquivalent:@""];
    monitorItem.target = self;
    [menu addItem:monitorItem];

    NSMenuItem *themeItem = [[NSMenuItem alloc] initWithTitle:@"主题" action:nil keyEquivalent:@""];
    NSMenu *themeMenu = [[NSMenu alloc] initWithTitle:@"主题"];
    NSMenuItem *lightItem = [[NSMenuItem alloc] initWithTitle:@"白色主题" action:@selector(selectTheme:) keyEquivalent:@""];
    lightItem.image = [NSImage imageWithSystemSymbolName:@"sun.max" accessibilityDescription:nil];
    lightItem.representedObject = @"light";
    lightItem.state = [self.theme isEqualToString:@"light"] ? NSControlStateValueOn : NSControlStateValueOff;
    lightItem.target = self;
    [themeMenu addItem:lightItem];
    NSMenuItem *darkItem = [[NSMenuItem alloc] initWithTitle:@"黑色主题" action:@selector(selectTheme:) keyEquivalent:@""];
    darkItem.image = [NSImage imageWithSystemSymbolName:@"moon" accessibilityDescription:nil];
    darkItem.representedObject = @"dark";
    darkItem.state = [self.theme isEqualToString:@"dark"] ? NSControlStateValueOn : NSControlStateValueOff;
    darkItem.target = self;
    [themeMenu addItem:darkItem];
    themeItem.submenu = themeMenu;
    [menu addItem:themeItem];

    NSMenuItem *smsSetup = [[NSMenuItem alloc] initWithTitle:@"短信同步与权限设置" action:@selector(showSMSSetup:) keyEquivalent:@""];
    smsSetup.target = self;
    [menu addItem:smsSetup];

    NSMenuItem *clipboardSetup = [[NSMenuItem alloc] initWithTitle:@"手机剪贴板连接说明" action:@selector(showMobileSetup:) keyEquivalent:@""];
    clipboardSetup.target = self;
    [menu addItem:clipboardSetup];

    [menu addItem:NSMenuItem.separatorItem];
    NSMenuItem *clearItem = [[NSMenuItem alloc] initWithTitle:@"清空历史记录" action:@selector(confirmClearHistory:) keyEquivalent:@""];
    clearItem.target = self;
    clearItem.enabled = self.history.count > 0;
    [menu addItem:clearItem];
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(0, sender.bounds.size.height + 4) inView:sender];
}

- (void)selectTheme:(NSMenuItem *)sender {
    NSString *theme = sender.representedObject;
    if (![theme isEqualToString:@"light"] && ![theme isEqualToString:@"dark"]) return;
    self.theme = theme;
    [self applyTheme];
    [self persistConfigurations];
    [self reloadVisibleItems];
}

- (void)applyTheme {
    NSString *appearanceName = [self.theme isEqualToString:@"dark"] ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua;
    NSApplication.sharedApplication.appearance = [NSAppearance appearanceNamed:appearanceName];
}

- (void)toggleMonitoring:(id)sender {
    self.monitoring = !self.monitoring;
    [self updateMonitoringUI];
    [self persistArchive];
}

- (void)updateMonitoringUI {
    self.pausedLabel.hidden = self.monitoring;
    self.monitorMenuItem.title = self.monitoring ? @"暂停记录" : @"继续记录";
}

- (void)updateAccessibilityPermissionUI {
    BOOL enabled = AXIsProcessTrusted();
    self.permissionButton.title = enabled ? @"辅助功能已开启" : @"开启辅助功能权限";
    self.permissionButton.image = [NSImage imageWithSystemSymbolName:(enabled ? @"checkmark.shield.fill" : @"lock.shield") accessibilityDescription:nil];
    self.permissionButton.contentTintColor = enabled ? NSColor.systemGreenColor : NSColor.controlAccentColor;
    self.permissionButton.toolTip = enabled ? @"自动粘贴权限已开启" : @"开启后可将选中的内容直接粘贴到其他应用";
}

- (void)requestAccessibilityPermission:(id)sender {
    NSDictionary *options = @{(__bridge NSString *)kAXTrustedCheckOptionPrompt: @YES};
    AXIsProcessTrustedWithOptions((__bridge CFDictionaryRef)options);
    [self updateAccessibilityPermissionUI];
    if (!AXIsProcessTrusted()) {
        NSURL *settingsURL = [NSURL URLWithString:@"x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility"];
        [NSWorkspace.sharedWorkspace openURL:settingsURL];
    }
}

- (void)confirmClearHistory:(id)sender {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = @"清空全部历史记录？";
    alert.informativeText = @"固定配置不会受到影响。";
    [alert addButtonWithTitle:@"清空"];
    [alert addButtonWithTitle:@"取消"];
    alert.alertStyle = NSAlertStyleWarning;
    [alert beginSheetModalForWindow:self.panel completionHandler:^(NSModalResponse returnCode) {
        if (returnCode == NSAlertFirstButtonReturn) {
            [self.history removeAllObjects];
            [self persistArchive];
            [self reloadVisibleItems];
        }
    }];
}

#pragma mark - Table view

- (NSInteger)numberOfSectionsInCollectionView:(NSCollectionView *)collectionView {
    return 1;
}

- (NSInteger)collectionView:(NSCollectionView *)collectionView numberOfItemsInSection:(NSInteger)section {
    return self.visibleItems.count;
}

- (NSCollectionViewItem *)collectionView:(NSCollectionView *)collectionView
     itemForRepresentedObjectAtIndexPath:(NSIndexPath *)indexPath {
    ShelfCollectionItem *item = [collectionView makeItemWithIdentifier:@"ShelfCollectionItem" forIndexPath:indexPath];
    [item configureWithItem:self.visibleItems[indexPath.item] index:indexPath.item target:self];
    return item;
}

- (NSDragOperation)collectionView:(NSCollectionView *)collectionView
                     validateDrop:(id<NSDraggingInfo>)draggingInfo
                proposedIndexPath:(NSIndexPath **)proposedDropIndexPath
                    dropOperation:(NSCollectionViewDropOperation *)proposedDropOperation {
    NSString *query = [self.searchField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (self.sectionControl.selectedSegment != ShelfSectionSnippets || query.length > 0) return NSDragOperationNone;
    if (![draggingInfo.draggingPasteboard availableTypeFromArray:@[ShelfSnippetDragType]]) return NSDragOperationNone;
    *proposedDropOperation = NSCollectionViewDropBefore;
    return NSDragOperationMove;
}

- (BOOL)collectionView:(NSCollectionView *)collectionView
             acceptDrop:(id<NSDraggingInfo>)draggingInfo
               indexPath:(NSIndexPath *)indexPath
           dropOperation:(NSCollectionViewDropOperation)dropOperation {
    NSString *identifier = [draggingInfo.draggingPasteboard stringForType:ShelfSnippetDragType];
    NSUInteger sourceIndex = [self.snippets indexOfObjectPassingTest:^BOOL(NSDictionary *item, NSUInteger index, BOOL *stop) {
        return [item[@"id"] isEqualToString:identifier];
    }];
    if (sourceIndex == NSNotFound) return NO;

    NSMutableDictionary *entry = self.snippets[sourceIndex];
    BOOL isPinned = [entry[@"pinned"] boolValue];
    NSUInteger pinnedCount = [self.snippets indexesOfObjectsPassingTest:^BOOL(NSDictionary *item, NSUInteger index, BOOL *stop) {
        return [item[@"pinned"] boolValue];
    }].count;
    NSUInteger targetIndex = MIN((NSUInteger)indexPath.item, self.snippets.count);
    targetIndex = isPinned ? MIN(targetIndex, pinnedCount) : MAX(targetIndex, pinnedCount);

    [self.snippets removeObjectAtIndex:sourceIndex];
    if (sourceIndex < targetIndex) targetIndex--;
    targetIndex = MIN(targetIndex, self.snippets.count);
    [self.snippets insertObject:entry atIndex:targetIndex];
    [self persistArchive];
    [self reloadVisibleItems];

    NSIndexPath *selectedPath = [NSIndexPath indexPathForItem:targetIndex inSection:0];
    self.collectionView.selectionIndexPaths = [NSSet setWithObject:selectedPath];
    [self.collectionView scrollToItemsAtIndexPaths:[NSSet setWithObject:selectedPath]
                                    scrollPosition:NSCollectionViewScrollPositionNearestVerticalEdge];
    return YES;
}

- (void)pasteCard:(ShelfCardView *)card {
    if (card.itemIndex < 0 || card.itemIndex >= self.visibleItems.count) return;
    NSIndexPath *indexPath = [NSIndexPath indexPathForItem:card.itemIndex inSection:0];
    self.collectionView.selectionIndexPaths = [NSSet setWithObject:indexPath];
    [self copyItemAtVisibleRow:card.itemIndex];
}

- (NSInteger)numberOfRowsInTableView:(NSTableView *)tableView {
    return self.visibleItems.count;
}

- (NSView *)tableView:(NSTableView *)tableView viewForTableColumn:(NSTableColumn *)tableColumn row:(NSInteger)row {
    NSDictionary *item = self.visibleItems[row];
    BOOL isSnippet = self.sectionControl.selectedSegment == ShelfSectionSnippets;
    BOOL isSMS = self.sectionControl.selectedSegment == 1;
    BOOL isMobile = self.sectionControl.selectedSegment == ShelfSectionMobile;

    NSTableCellView *cell = [[NSTableCellView alloc] init];
    cell.identifier = @"ShelfCell";

    NSImageView *icon = [[NSImageView alloc] init];
    icon.image = [NSImage imageWithSystemSymbolName:(isSnippet ? @"pin.fill" : @"doc.on.clipboard") accessibilityDescription:nil];
    if (isSMS) icon.image = [NSImage imageWithSystemSymbolName:@"message" accessibilityDescription:@"手机短信"];
    if (isMobile) {
        icon.image = [NSImage imageWithSystemSymbolName:@"iphone" accessibilityDescription:@"跨设备记录"];
        icon.imageScaling = NSImageScaleProportionallyDown;
    }
    icon.contentTintColor = isSnippet ? NSColor.controlAccentColor : NSColor.secondaryLabelColor;
    icon.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:13 weight:NSFontWeightMedium];
    icon.translatesAutoresizingMaskIntoConstraints = NO;
    [cell addSubview:icon];

    BOOL hasSMSCode = isSMS && [item[@"code"] length] > 0;
    NSString *preview = hasSMSCode ? [NSString stringWithFormat:@"%@  ·  %@", item[@"code"], ShelfDisplayPreview(item[@"text"], 200)] : ShelfDisplayPreview(item[@"text"] ?: @"", 700);
    NSTextField *primary = [NSTextField wrappingLabelWithString:preview];
    primary.font = [NSFont systemFontOfSize:13 weight:NSFontWeightRegular];
    primary.maximumNumberOfLines = isSMS || isMobile || (isSnippet && [item[@"note"] length] > 0) ? 2 : 3;
    primary.lineBreakMode = isSMS || isMobile ? NSLineBreakByWordWrapping : NSLineBreakByTruncatingTail;
    if (isSMS || isMobile) {
        primary.cell.wraps = YES;
        primary.cell.truncatesLastVisibleLine = YES;
    }
    primary.selectable = NO;
    primary.textColor = NSColor.labelColor;
    primary.translatesAutoresizingMaskIntoConstraints = NO;
    [cell addSubview:primary];

    NSTextField *secondary;
    if (isSnippet) {
        secondary = [NSTextField labelWithString:item[@"note"] ?: @""];
        secondary.font = [NSFont systemFontOfSize:11 weight:NSFontWeightMedium];
    } else {
        NSDate *date = [NSDate dateWithTimeIntervalSince1970:[item[@"date"] doubleValue]];
        NSRelativeDateTimeFormatter *formatter = [[NSRelativeDateTimeFormatter alloc] init];
        formatter.unitsStyle = NSRelativeDateTimeFormatterUnitsStyleFull;
        secondary = [NSTextField labelWithString:[formatter localizedStringForDate:date relativeToDate:NSDate.date]];
        if (isSMS) secondary.stringValue = [NSString stringWithFormat:@"%@  ·  %@", item[@"note"], secondary.stringValue];
        secondary.font = [NSFont systemFontOfSize:11];
    }
    secondary.textColor = NSColor.secondaryLabelColor;
    secondary.lineBreakMode = NSLineBreakByTruncatingTail;
    secondary.translatesAutoresizingMaskIntoConstraints = NO;
    [cell addSubview:secondary];

    NSButton *copyButton = [self iconButton:@"doc.on.doc" tooltip:(isMobile ? @"复制，可在手机粘贴" : (isSMS ? @"复制全部内容" : @"复制")) action:(isMobile ? @selector(copyMobileRow:) : (isSMS ? @selector(copySMSFullText:) : @selector(copyRow:))) row:row];
    [cell addSubview:copyButton];
    NSButton *middleButton = [self iconButton:(isSMS ? @"number" : (isSnippet ? @"pencil" : @"pin")) tooltip:(isSMS ? @"复制验证码" : (isSnippet ? @"编辑" : @"固定为配置")) action:(isSMS ? @selector(copySMSCode:) : (isSnippet ? @selector(editRow:) : @selector(pinRow:))) row:row];
    [cell addSubview:middleButton];
    NSButton *deleteButton = nil;
    if (isSMS) {
        middleButton.hidden = !hasSMSCode;
        middleButton.contentTintColor = NSColor.secondaryLabelColor;
        copyButton.contentTintColor = NSColor.secondaryLabelColor;
    } else {
        deleteButton = [self iconButton:@"trash" tooltip:@"删除" action:@selector(deleteRow:) row:row];
        deleteButton.contentTintColor = NSColor.secondaryLabelColor;
        [cell addSubview:deleteButton];
        [NSLayoutConstraint activateConstraints:@[
            [deleteButton.trailingAnchor constraintEqualToAnchor:middleButton.leadingAnchor constant:-3],
            [deleteButton.centerYAnchor constraintEqualToAnchor:copyButton.centerYAnchor]
        ]];
    }
    NSButton *leadingAction = isSMS ? (hasSMSCode ? middleButton : copyButton) : deleteButton;

    BOOL hasSecondary = secondary.stringValue.length > 0;
    [NSLayoutConstraint activateConstraints:@[
        [icon.leadingAnchor constraintEqualToAnchor:cell.leadingAnchor constant:14],
        [icon.topAnchor constraintEqualToAnchor:cell.topAnchor constant:14],
        [icon.widthAnchor constraintEqualToConstant:17],
        [icon.heightAnchor constraintEqualToConstant:17],
        [copyButton.trailingAnchor constraintEqualToAnchor:cell.trailingAnchor constant:-13],
        [copyButton.centerYAnchor constraintEqualToAnchor:cell.centerYAnchor],
        [middleButton.trailingAnchor constraintEqualToAnchor:copyButton.leadingAnchor constant:-3],
        [middleButton.centerYAnchor constraintEqualToAnchor:copyButton.centerYAnchor],
        [primary.leadingAnchor constraintEqualToAnchor:icon.trailingAnchor constant:10],
        [primary.trailingAnchor constraintEqualToAnchor:leadingAction.leadingAnchor constant:-12]
    ]];

    if (hasSecondary) {
        if (isSnippet) {
            // Put the note first so it acts as a compact label for the saved text.
            [NSLayoutConstraint activateConstraints:@[
                [secondary.leadingAnchor constraintEqualToAnchor:primary.leadingAnchor],
                [secondary.trailingAnchor constraintEqualToAnchor:primary.trailingAnchor],
                [secondary.topAnchor constraintEqualToAnchor:cell.topAnchor constant:12],
                [primary.topAnchor constraintEqualToAnchor:secondary.bottomAnchor constant:5],
                [primary.bottomAnchor constraintLessThanOrEqualToAnchor:cell.bottomAnchor constant:-9]
            ]];
        } else {
            [NSLayoutConstraint activateConstraints:@[
                [primary.topAnchor constraintEqualToAnchor:cell.topAnchor constant:12],
                [secondary.leadingAnchor constraintEqualToAnchor:primary.leadingAnchor],
                [secondary.trailingAnchor constraintEqualToAnchor:primary.trailingAnchor],
                [secondary.topAnchor constraintEqualToAnchor:primary.bottomAnchor constant:5],
                [secondary.bottomAnchor constraintLessThanOrEqualToAnchor:cell.bottomAnchor constant:-9]
            ]];
        }
    } else {
        [primary.topAnchor constraintEqualToAnchor:cell.topAnchor constant:17].active = YES;
        [primary.bottomAnchor constraintLessThanOrEqualToAnchor:cell.bottomAnchor constant:-12].active = YES;
    }
    return cell;
}

- (NSButton *)iconButton:(NSString *)symbol tooltip:(NSString *)tooltip action:(SEL)action row:(NSInteger)row {
    NSButton *button = [NSButton buttonWithImage:[NSImage imageWithSystemSymbolName:symbol accessibilityDescription:tooltip] target:self action:action];
    button.bordered = NO;
    button.toolTip = tooltip;
    button.tag = row;
    button.symbolConfiguration = [NSImageSymbolConfiguration configurationWithPointSize:12 weight:NSFontWeightRegular];
    button.translatesAutoresizingMaskIntoConstraints = NO;
    [button.widthAnchor constraintEqualToConstant:26].active = YES;
    [button.heightAnchor constraintEqualToConstant:26].active = YES;
    return button;
}

- (void)copySelectedRow:(id)sender {
    NSInteger row = self.tableView.clickedRow;
    if (row < 0) row = self.tableView.selectedRow;
    [self copyItemAtVisibleRow:row];
}

- (void)copyRow:(NSButton *)sender {
    if (sender.tag < 0 || sender.tag >= self.visibleItems.count) return;
    [self writeTextToSystemClipboard:self.visibleItems[sender.tag][@"text"]];
}

- (BOOL)writeTextToSystemClipboard:(NSString *)text {
    if (text.length == 0) return NO;
    NSPasteboard *pasteboard = NSPasteboard.generalPasteboard;
    [pasteboard prepareForNewContentsWithOptions:0];
    BOOL written = [pasteboard writeObjects:@[text]];
    if (written) self.pasteboardChangeCount = pasteboard.changeCount;
    else NSBeep();
    return written;
}

- (void)copySMSCode:(NSButton *)sender {
    [self copySMSValueForKey:@"code" row:sender.tag];
}

- (void)copyMobileRow:(NSButton *)sender {
    if (self.sectionControl.selectedSegment != ShelfSectionMobile || sender.tag < 0 || sender.tag >= self.visibleItems.count) return;
    if ([self.mobileStore copyRecord:self.visibleItems[sender.tag] toPasteboard:NSPasteboard.generalPasteboard]) {
        self.pasteboardChangeCount = NSPasteboard.generalPasteboard.changeCount;
    } else {
        NSBeep();
    }
}

- (void)copySMSFullText:(NSButton *)sender {
    [self copySMSValueForKey:@"text" row:sender.tag];
}

- (void)copySMSValueForKey:(NSString *)key row:(NSInteger)row {
    if (self.sectionControl.selectedSegment != 1 || row < 0 || row >= self.visibleItems.count) return;
    NSString *text = self.visibleItems[row][key];
    [self writeTextToSystemClipboard:text];
}

- (void)copyItemAtVisibleRow:(NSInteger)row {
    if (row < 0 || row >= self.visibleItems.count) return;
    if (self.sectionControl.selectedSegment == ShelfSectionMobile) {
        if (![self.mobileStore copyRecord:self.visibleItems[row] toPasteboard:NSPasteboard.generalPasteboard]) { NSBeep(); return; }
        self.pasteboardChangeCount = NSPasteboard.generalPasteboard.changeCount;
        if (AXIsProcessTrusted()) [self dismissPanelRestoringPreviousApplicationAndPaste:YES];
        return;
    }
    BOOL isSMS = self.sectionControl.selectedSegment == 1;
    NSDictionary *item = self.visibleItems[row];
    NSString *text = isSMS && [item[@"code"] length] > 0 ? item[@"code"] : item[@"text"];
    if (![self writeTextToSystemClipboard:text]) return;
    if (!isSMS) [self recordText:text];
    BOOL canPasteAutomatically = AXIsProcessTrusted();
    if (!canPasteAutomatically) {
        [self updateAccessibilityPermissionUI];
        NSBeep();
        return;
    }
    [self dismissPanelRestoringPreviousApplicationAndPaste:canPasteAutomatically];
}

- (void)pinRow:(NSButton *)sender {
    if (self.sectionControl.selectedSegment == 1) return;
    if (sender.tag < 0 || sender.tag >= self.visibleItems.count) return;
    NSDictionary *entry = self.visibleItems[sender.tag];
    NSString *text = entry[@"text"];
    for (NSDictionary *snippet in self.snippets) {
        if ([snippet[@"text"] isEqualToString:text]) return;
    }
    [self.snippets insertObject:[self newSnippetWithText:text note:@""] atIndex:0];
    [self persistArchive];
}

- (void)editRow:(NSButton *)sender {
    if (sender.tag < 0 || sender.tag >= self.visibleItems.count) return;
    [self presentSnippetEditor:self.visibleItems[sender.tag]];
}

- (void)togglePinnedRow:(NSButton *)sender {
    if (sender.tag < 0 || sender.tag >= self.visibleItems.count) return;
    NSMutableDictionary *entry = self.visibleItems[sender.tag];
    BOOL willPin = ![entry[@"pinned"] boolValue];
    entry[@"pinned"] = @(willPin);
    [self.snippets removeObjectIdenticalTo:entry];

    NSUInteger targetIndex = 0;
    if (!willPin) {
        while (targetIndex < self.snippets.count && [self.snippets[targetIndex][@"pinned"] boolValue]) targetIndex++;
    }
    [self.snippets insertObject:entry atIndex:targetIndex];
    [self persistArchive];
    [self reloadVisibleItems];

    NSUInteger visibleIndex = [self.visibleItems indexOfObjectIdenticalTo:entry];
    if (visibleIndex != NSNotFound) {
        self.collectionView.selectionIndexPaths = [NSSet setWithObject:[NSIndexPath indexPathForItem:visibleIndex inSection:0]];
    }
}

- (void)deleteRow:(NSButton *)sender {
    if (sender.tag < 0 || sender.tag >= self.visibleItems.count) return;
    NSMutableDictionary *item = self.visibleItems[sender.tag];
    if (self.sectionControl.selectedSegment == 1) {
        return;
    }
    if (self.sectionControl.selectedSegment == ShelfSectionMobile) {
        [self.mobileStore removeRecord:item];
        [self reloadVisibleItems];
        return;
    }
    NSMutableArray *source = self.sectionControl.selectedSegment == ShelfSectionSnippets ? self.snippets : self.history;
    [source removeObject:item];
    [self persistArchive];
    [self reloadVisibleItems];
}

- (void)addSnippet:(id)sender {
    if (self.sectionControl.selectedSegment == ShelfSectionMobile) {
        [self receiveMobileClipboard:YES];
        return;
    }
    if (self.sectionControl.selectedSegment == 1) {
        [self refreshSMSIfVisible:nil];
        return;
    }
    [self presentSnippetEditor:nil];
}

- (void)presentSnippetEditor:(NSMutableDictionary *)snippet {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = snippet ? @"编辑固定配置" : @"添加固定配置";
    [alert addButtonWithTitle:@"保存"];
    [alert addButtonWithTitle:@"取消"];

    NSView *accessory = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 460, 250)];
    NSTextField *contentLabel = [NSTextField labelWithString:@"内容"];
    contentLabel.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    contentLabel.frame = NSMakeRect(0, 228, 460, 18);
    [accessory addSubview:contentLabel];

    NSScrollView *textScroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 65, 460, 158)];
    textScroll.hasVerticalScroller = YES;
    textScroll.borderType = NSBezelBorder;
    NSTextView *textView = [[NSTextView alloc] initWithFrame:textScroll.contentView.bounds];
    textView.font = [NSFont systemFontOfSize:13];
    textView.string = snippet[@"text"] ?: @"";
    textView.autoresizingMask = NSViewWidthSizable;
    textScroll.documentView = textView;
    [accessory addSubview:textScroll];

    NSTextField *noteLabel = [NSTextField labelWithString:@"备注"];
    noteLabel.font = [NSFont systemFontOfSize:12 weight:NSFontWeightMedium];
    noteLabel.frame = NSMakeRect(0, 40, 460, 18);
    [accessory addSubview:noteLabel];
    NSTextField *noteField = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 8, 460, 26)];
    noteField.placeholderString = @"例如：客服常用回复";
    noteField.stringValue = snippet[@"note"] ?: @"";
    [accessory addSubview:noteField];
    alert.accessoryView = accessory;

    [alert beginSheetModalForWindow:self.panel completionHandler:^(NSModalResponse returnCode) {
        if (returnCode != NSAlertFirstButtonReturn) return;
        NSString *text = textView.string;
        if ([text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length == 0) return;
        NSString *note = [noteField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (snippet) {
            snippet[@"text"] = text;
            snippet[@"note"] = note;
            snippet[@"updated"] = @([NSDate.date timeIntervalSince1970]);
        } else {
            [self.snippets insertObject:[self newSnippetWithText:text note:note] atIndex:0];
        }
        self.sectionControl.selectedSegment = ShelfSectionSnippets;
        [self persistArchive];
        [self reloadVisibleItems];
    }];
}

- (void)reloadVisibleItems {
    NSArray *source = self.sectionControl.selectedSegment == ShelfSectionSnippets ? self.snippets : self.history;
    BOOL isSMS = self.sectionControl.selectedSegment == 1;
    if (isSMS) source = self.smsItems;
    BOOL isMobile = self.sectionControl.selectedSegment == ShelfSectionMobile;
    if (isMobile) source = self.mobileStore.records;
    self.toolbarActionButton.image = [NSImage imageWithSystemSymbolName:(isSMS ? @"arrow.clockwise" : @"plus") accessibilityDescription:(isSMS ? @"刷新短信" : @"添加固定配置")];
    self.toolbarActionButton.toolTip = isSMS ? @"刷新短信" : @"添加固定配置";
    if (isMobile) {
        self.toolbarActionButton.image = [NSImage imageWithSystemSymbolName:@"square.and.arrow.down" accessibilityDescription:@"接收剪贴板"];
        self.toolbarActionButton.toolTip = @"接收当前通用剪贴板，来源未确认";
        self.toolbarActionButton.enabled = !self.mobileLoading;
    } else self.toolbarActionButton.enabled = YES;
    NSString *query = [self.searchField.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (query.length == 0) {
        self.visibleItems = [source copy];
    } else {
        NSPredicate *predicate = [NSPredicate predicateWithBlock:^BOOL(NSDictionary *item, NSDictionary *bindings) {
            NSString *text = item[@"text"] ?: @"";
            NSString *note = item[@"note"] ?: @"";
            return [text localizedCaseInsensitiveContainsString:query] || [note localizedCaseInsensitiveContainsString:query];
        }];
        self.visibleItems = [source filteredArrayUsingPredicate:predicate];
    }
    BOOL usesGrid = self.sectionControl.selectedSegment == ShelfSectionSnippets;
    self.tableScrollView.hidden = usesGrid;
    self.collectionScrollView.hidden = !usesGrid;

    if (usesGrid) {
        [self updateCollectionItemSize];
        [self.collectionView reloadData];
        if (self.visibleItems.count > 0) {
            NSIndexPath *firstItem = [NSIndexPath indexPathForItem:0 inSection:0];
            self.collectionView.selectionIndexPaths = [NSSet setWithObject:firstItem];
            [self.collectionView scrollToItemsAtIndexPaths:[NSSet setWithObject:firstItem]
                                            scrollPosition:NSCollectionViewScrollPositionNearestVerticalEdge];
        }
    } else {
        [self.tableView reloadData];
        if (self.visibleItems.count > 0) {
            [self.tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:0] byExtendingSelection:NO];
            [self.tableView scrollRowToVisible:0];
        }
    }
    self.emptyLabel.hidden = self.visibleItems.count > 0;
    self.emptyImageView.hidden = self.emptyLabel.hidden;
    if (!self.emptyLabel.hidden) {
        BOOL searching = query.length > 0;
        if (searching) {
            self.emptyLabel.stringValue = self.sectionControl.selectedSegment == ShelfSectionSnippets ? @"没有匹配的配置" : @"没有匹配的记录";
        } else {
            self.emptyLabel.stringValue = self.sectionControl.selectedSegment == ShelfSectionSnippets ? @"暂无固定配置" : @"暂无复制记录";
        }
        if (isSMS && query.length == 0) self.emptyLabel.stringValue = self.smsStatus ?: @"正在读取已同步的短信…";
        if (isMobile && query.length == 0) self.emptyLabel.stringValue = self.mobileStatus ?: @"暂无接收的移动端记录";
    }
}

- (void)refreshSMSIfVisible:(id)sender {
    if (!self.panel.visible || self.sectionControl.selectedSegment != 1 || self.smsLoading) return;
    self.smsLoading = YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSError *error;
        NSString *path = [NSHomeDirectory() stringByAppendingPathComponent:@"Library/Messages/chat.db"];
        NSArray *items = [ShelfSMSStore messagesAtPath:path now:NSDate.date error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.smsLoading = NO;
            NSString *status = error ? error.localizedDescription : @"最近 24 小时没有收到已同步的短信";
            BOOL changed = !self.smsHasLoaded || ![self.smsItems isEqualToArray:items] || ![self.smsStatus isEqualToString:status];
            self.smsHasLoaded = YES;
            self.smsItems = items;
            self.smsStatus = status;
            if (changed && self.sectionControl.selectedSegment == 1) {
                NSString *selectedID = self.tableView.selectedRow >= 0 && self.tableView.selectedRow < self.visibleItems.count ? self.visibleItems[self.tableView.selectedRow][@"id"] : nil;
                [self reloadVisibleItems];
                NSUInteger selected = [self.visibleItems indexOfObjectPassingTest:^BOOL(NSDictionary *item, NSUInteger idx, BOOL *stop) { return [item[@"id"] isEqual:selectedID]; }];
                if (selected != NSNotFound) [self.tableView selectRowIndexes:[NSIndexSet indexSetWithIndex:selected] byExtendingSelection:NO];
            }
        });
    });
}

- (void)showSMSSetup:(id)sender {
    NSTextField *text = [NSTextField wrappingLabelWithString:@"1. iPhone 和 Mac 登录同一个 Apple 账户，并开启 iMessage。\n2. iPhone「设置 > App > 信息 > 短信转发」中开启这台 Mac；也可在两端开启「信息」iCloud 同步。\n3. 确认 Mac「信息」中能收到短信，再在「隐私与安全性 > 完全磁盘访问权限」中添加当前剪贴架，授权后重启应用。\n\n剪贴架只读最近 24 小时收到的 SMS/RCS 短信，每 3 秒刷新。列表保留在内存中。识别到验证码时粘贴验证码，其他短信粘贴全文。短信同步可能有延迟。"];
    text.font = [NSFont systemFontOfSize:13];
    text.selectable = YES;
    [self presentHelpSheetWithTitle:@"连接 iPhone 短信" summary:@"将 iPhone 短信同步到 Mac 后，在剪贴架中查看。" content:text height:210 actions:@[
        @{@"title": @"打开权限设置", @"url": @"x-apple.systempreferences:com.apple.preference.security?Privacy_AllFiles"},
        @{@"title": @"Apple 同步说明", @"url": @"https://support.apple.com/zh-cn/102545"}
    ]];
}

#pragma mark - Clipboard

- (void)receiveMobileClipboard:(BOOL)manual {
    if (self.mobileLoading || !self.mobileStore || !self.clipboardQueue) return;
    if (!manual && ![ShelfMobileStore hasRemoteMarker:NSPasteboard.generalPasteboard]) return;
    self.mobileLoading = YES;
    if (manual) self.mobileStatus = @"正在接收通用剪贴板…";
    if (self.sectionControl.selectedSegment == ShelfSectionMobile) [self reloadVisibleItems];
    dispatch_async(self.clipboardQueue, ^{
        NSError *error = nil;
        BOOL captured = [self.mobileStore capture:NSPasteboard.generalPasteboard manual:manual error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.mobileLoading = NO;
            self.mobileStatus = captured ? nil : (error.localizedDescription ?: @"暂未读到内容，请在手机复制后重新接收");
            if (self.sectionControl.selectedSegment == ShelfSectionMobile) [self reloadVisibleItems];
            if (manual && !captured) {
                NSAlert *alert = [[NSAlert alloc] init];
                alert.messageText = @"未接收到剪贴板内容";
                alert.informativeText = self.mobileStatus;
                [alert addButtonWithTitle:@"好"];
                [alert beginSheetModalForWindow:self.panel completionHandler:nil];
            }
        });
    });
}

- (void)showMobileSetup:(id)sender {
    NSArray<NSString *> *labels = @[@"连接与使用", @"故障排查"];
    NSString *connectionHelp = @"连接条件\n"
         "两端登录同一个 Apple 账户，开启 Wi-Fi、蓝牙和接力，保持靠近（约 10 米内）。\n\n"
         "开启接力\n"
         "Mac：系统设置 > 通用 > 隔空投送与连续互通 > 允许在这台 Mac 和 iCloud 设备之间使用接力。旧版系统可能显示为「隔空投送与接力」。\n"
         "iPhone：设置 > 通用 > 隔空播放与连续互通 > 接力。旧版系统可能显示为「隔空播放与接力」。\n\n"
         "手机 → Mac\n"
         "在手机复制文字，随后到「移动端记录」点右上角的接收按钮。系统带有远端标记时，应用会尝试自动接收。\n\n"
         "Mac → 手机\n"
         "点击记录右侧的复制图标，再立即到 iPhone 输入框长按「粘贴」。Mac 其他应用中的普通复制也可使用系统通用剪贴板。\n"
         "复制图标只复制并保留窗口；点击记录行或按回车，会粘贴到 Mac 原来的输入位置。\n\n"
         "支持范围与记录\n"
         "剪贴架仅接收和复制文字。移动端记录保存在这台 Mac，最多 100 条，不会把整份历史同步到手机。\n"
         "手动接收可能读到 Mac 当前内容，因此标注「来源未确认」。系统不保证提供远端标记，也不提供手机每次复制的完整历史。\n"
         "通用剪贴板内容只短暂可用；任一设备再次复制会替换当前内容。";
    NSString *troubleshootingHelp = @"先做一次系统复制对比\n"
         "退出剪贴架，在 Mac「备忘录」输入一段新文字并按 ⌘C，立即到 iPhone「备忘录」长按粘贴。再反向测试一次。\n"
         "系统复制也失败时，优先排查接力连接；只有剪贴架失败时，先确认按的是右侧复制图标，并尝试从菜单栏重启应用。\n\n"
         "连接检查\n"
         "确认同一 Apple 账户、Wi-Fi、蓝牙和接力都已开启，两台设备保持靠近。可重新关闭再打开两端的接力。\n"
         "使用 VPN 或代理时，检查是否允许局域网通信；在方便时暂时停用后对比测试。\n\n"
         "只有一个方向失败\n"
         "手机 → Mac 正常，不代表 Mac → 手机一定正常。先用两端「备忘录」分别测试，排除目标 App 限制。\n"
         "本次 Mac → iPhone 单向故障在重新启动 Mac 接力服务后恢复。相同情况可在 Mac「终端」尝试运行：\n\n"
         "killall useractivityd\n\n"
         "此操作会短暂中断当前用户的接力，系统会自动重新启动该服务。它不修改 Apple 账户或网络配置，也不能保证解决所有连接问题。无需 sudo。\n\n"
         "重新测试\n"
         "恢复连接或重启服务后，务必重新复制一段新文字；不要只反复粘贴原来的旧内容。仍未恢复时，可重启两台设备，并检查系统更新。\n\n"
         "连接状态说明\n"
         "应用写入 Mac 剪贴板成功，不等于 iPhone 已接收；Apple 没有提供可供本应用查询的手机接收回执。";
    NSArray<NSString *> *sections = @[connectionHelp, troubleshootingHelp];
    ShelfHelpTabView *tabs = [[ShelfHelpTabView alloc] initWithFrame:NSMakeRect(0, 0, 560, 320)];
    tabs.focusRingType = NSFocusRingTypeNone;
    for (NSUInteger index = 0; index < sections.count; index++) {
        NSTabViewItem *tab = [[NSTabViewItem alloc] initWithIdentifier:labels[index]];
        tab.label = labels[index];
        NSScrollView *scroll = [[NSScrollView alloc] initWithFrame:NSMakeRect(0, 0, 536, 290)];
        scroll.hasVerticalScroller = YES;
        scroll.autohidesScrollers = YES;
        scroll.drawsBackground = NO;
        NSTextView *text = [[NSTextView alloc] initWithFrame:scroll.contentView.bounds];
        text.editable = NO;
        text.selectable = YES;
        text.drawsBackground = NO;
        text.focusRingType = NSFocusRingTypeNone;
        text.verticallyResizable = YES;
        text.horizontallyResizable = NO;
        text.minSize = NSMakeSize(0, scroll.contentSize.height);
        text.maxSize = NSMakeSize(CGFLOAT_MAX, CGFLOAT_MAX);
        text.autoresizingMask = NSViewWidthSizable;
        text.textContainerInset = NSMakeSize(10, 10);
        text.textContainer.widthTracksTextView = YES;
        text.textContainer.containerSize = NSMakeSize(scroll.contentSize.width, CGFLOAT_MAX);
        NSMutableParagraphStyle *paragraph = [[NSMutableParagraphStyle alloc] init];
        paragraph.lineSpacing = 3;
        NSAttributedString *content = [[NSAttributedString alloc] initWithString:sections[index] attributes:@{
            NSFontAttributeName: [NSFont systemFontOfSize:13],
            NSForegroundColorAttributeName: NSColor.labelColor,
            NSParagraphStyleAttributeName: paragraph
        }];
        [text.textStorage setAttributedString:content];
        scroll.documentView = text;
        tab.view = scroll;
        [tabs addTabViewItem:tab];
    }
    [self presentHelpSheetWithTitle:@"手机剪贴板连接说明" summary:@"通过 Apple 通用剪贴板，在 iPhone 与 Mac 之间复制文字。" content:tabs height:320 actions:@[
        @{@"title": @"Apple 连接说明", @"url": @"https://support.apple.com/zh-cn/102430"}
    ]];
    dispatch_async(dispatch_get_main_queue(), ^{ [tabs scrollSelectedHelpToTop]; });
}

- (void)presentHelpSheetWithTitle:(NSString *)title summary:(NSString *)summary content:(NSView *)content height:(CGFloat)height actions:(NSArray<NSDictionary *> *)actions {
    if (self.panel.attachedSheet) return;
    CGFloat sheetHeight = height + 118 + (actions.count + 1) * 34;
    ShelfHelpPanel *sheet = [[ShelfHelpPanel alloc] initWithContentRect:NSMakeRect(0, 0, 608, sheetHeight) styleMask:NSWindowStyleMaskTitled backing:NSBackingStoreBuffered defer:NO];
    sheet.titleVisibility = NSWindowTitleHidden;
    sheet.titlebarAppearsTransparent = YES;
    sheet.actionURLs = [actions valueForKey:@"url"];
    self.helpPanel = sheet;
    NSView *root = sheet.contentView;
    NSTextField *heading = [NSTextField labelWithString:title];
    heading.font = [NSFont systemFontOfSize:15 weight:NSFontWeightSemibold];
    NSTextField *subtitle = [NSTextField wrappingLabelWithString:summary];
    subtitle.font = [NSFont systemFontOfSize:13];
    subtitle.textColor = NSColor.secondaryLabelColor;
    for (NSView *view in @[heading, subtitle, content]) {
        view.translatesAutoresizingMaskIntoConstraints = NO;
        [root addSubview:view];
    }
    [NSLayoutConstraint activateConstraints:@[
        [heading.topAnchor constraintEqualToAnchor:root.topAnchor constant:16],
        [heading.leadingAnchor constraintEqualToAnchor:root.leadingAnchor constant:24],
        [heading.trailingAnchor constraintEqualToAnchor:root.trailingAnchor constant:-24],
        [subtitle.topAnchor constraintEqualToAnchor:heading.bottomAnchor constant:8],
        [subtitle.leadingAnchor constraintEqualToAnchor:heading.leadingAnchor],
        [subtitle.trailingAnchor constraintEqualToAnchor:heading.trailingAnchor],
        [content.topAnchor constraintEqualToAnchor:subtitle.bottomAnchor constant:18],
        [content.leadingAnchor constraintEqualToAnchor:heading.leadingAnchor],
        [content.trailingAnchor constraintEqualToAnchor:heading.trailingAnchor],
        [content.heightAnchor constraintEqualToConstant:height]
    ]];
    NSView *previous = content;
    for (NSUInteger index = 0; index <= actions.count; index++) {
        BOOL isClose = index == actions.count;
        NSButton *button = [NSButton buttonWithTitle:(isClose ? @"关闭" : actions[index][@"title"]) target:sheet action:@selector(performHelpAction:)];
        button.tag = index;
        button.bezelStyle = NSBezelStyleRounded;
        button.focusRingType = NSFocusRingTypeNone;
        button.translatesAutoresizingMaskIntoConstraints = NO;
        [root addSubview:button];
        if (isClose) {
            button.bezelColor = NSColor.controlAccentColor;
            button.contentTintColor = NSColor.whiteColor;
            button.keyEquivalent = @"\r";
            sheet.defaultButtonCell = button.cell;
        }
        [NSLayoutConstraint activateConstraints:@[
            [button.topAnchor constraintEqualToAnchor:previous.bottomAnchor constant:(index == 0 ? 18 : 6)],
            [button.centerXAnchor constraintEqualToAnchor:root.centerXAnchor],
            [button.widthAnchor constraintEqualToConstant:228],
            [button.heightAnchor constraintEqualToConstant:28]
        ]];
        previous = button;
    }
    [root layoutSubtreeIfNeeded];
    [self.panel beginSheet:sheet completionHandler:nil];
    [sheet makeFirstResponder:nil];
}

- (void)startClipboardMonitoring {
    self.clipboardTimer = [NSTimer scheduledTimerWithTimeInterval:0.55 target:self selector:@selector(inspectPasteboard:) userInfo:nil repeats:YES];
    [NSRunLoop.mainRunLoop addTimer:self.clipboardTimer forMode:NSRunLoopCommonModes];
}

- (void)inspectPasteboard:(NSTimer *)timer {
    NSPasteboard *pasteboard = NSPasteboard.generalPasteboard;
    if (pasteboard.changeCount == self.pasteboardChangeCount) return;
    self.pasteboardChangeCount = pasteboard.changeCount;
    if (!self.monitoring) return;
    if ([ShelfMobileStore hasRemoteMarker:pasteboard]) {
        [self receiveMobileClipboard:NO];
        return;
    }
    NSString *text = [pasteboard stringForType:NSPasteboardTypeString];
    if (text) [self recordText:text];
}

- (void)recordText:(NSString *)text {
    if ([text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet].length == 0) return;
    NSIndexSet *matches = [self.history indexesOfObjectsPassingTest:^BOOL(NSDictionary *item, NSUInteger index, BOOL *stop) {
        return [item[@"text"] isEqualToString:text];
    }];
    [self.history removeObjectsAtIndexes:matches];
    [self.history insertObject:[@{@"id": NSUUID.UUID.UUIDString, @"text": text, @"date": @([NSDate.date timeIntervalSince1970])} mutableCopy] atIndex:0];
    while (self.history.count > 200) [self.history removeLastObject];
    [self persistArchive];
    if (self.sectionControl.selectedSegment == 0) [self reloadVisibleItems];
}

#pragma mark - Persistence

- (void)prepareArchiveURL {
    NSURL *support = [NSFileManager.defaultManager URLsForDirectory:NSApplicationSupportDirectory inDomains:NSUserDomainMask].firstObject;
    NSURL *supportDirectory = [support URLByAppendingPathComponent:@"ClipboardShelf" isDirectory:YES];
    self.archiveURL = [supportDirectory URLByAppendingPathComponent:@"archive.json"];

    NSURL *applicationDirectory = NSBundle.mainBundle.bundleURL.URLByDeletingLastPathComponent;
    NSURL *configurationDirectory = [applicationDirectory URLByAppendingPathComponent:@"ClipboardShelfData" isDirectory:YES];
    NSError *directoryError = nil;
    BOOL created = [NSFileManager.defaultManager createDirectoryAtURL:configurationDirectory
                                          withIntermediateDirectories:YES
                                                           attributes:nil
                                                                error:&directoryError];
    if (created && [NSFileManager.defaultManager isWritableFileAtPath:configurationDirectory.path]) {
        self.configurationURL = [configurationDirectory URLByAppendingPathComponent:@"fixed-configs.json"];
    } else {
        self.configurationURL = [supportDirectory URLByAppendingPathComponent:@"fixed-configs.json"];
    }
}

- (void)loadArchive {
    NSData *data = [NSData dataWithContentsOfURL:self.archiveURL];
    if (data) {
        NSDictionary *archive = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
        if ([archive isKindOfClass:NSDictionary.class]) {
            NSArray *savedHistory = archive[ShelfHistoryKey];
            NSArray *savedSnippets = archive[ShelfSnippetsKey];
            if ([savedHistory isKindOfClass:NSArray.class]) {
                for (NSDictionary *item in savedHistory) [self.history addObject:[item mutableCopy]];
            }
            if ([savedSnippets isKindOfClass:NSArray.class]) {
                for (NSDictionary *item in savedSnippets) [self.snippets addObject:[item mutableCopy]];
            }
            NSNumber *monitoring = archive[@"monitoring"];
            if ([monitoring isKindOfClass:NSNumber.class]) self.monitoring = monitoring.boolValue;
        }
    }

    NSData *configurationData = [NSData dataWithContentsOfURL:self.configurationURL];
    id configurationRoot = configurationData ? [NSJSONSerialization JSONObjectWithData:configurationData options:0 error:nil] : nil;
    NSArray *savedConfigurations = nil;
    if ([configurationRoot isKindOfClass:NSArray.class]) {
        savedConfigurations = configurationRoot;
    } else if ([configurationRoot isKindOfClass:NSDictionary.class]) {
        savedConfigurations = configurationRoot[ShelfSnippetsKey];
        NSString *savedTheme = configurationRoot[@"theme"];
        if ([savedTheme isEqualToString:@"light"] || [savedTheme isEqualToString:@"dark"]) {
            self.theme = savedTheme;
        }
    }
    if ([savedConfigurations isKindOfClass:NSArray.class]) {
        [self.snippets removeAllObjects];
        for (NSDictionary *item in savedConfigurations) {
            if ([item isKindOfClass:NSDictionary.class] && [item[@"text"] isKindOfClass:NSString.class]) {
                NSMutableDictionary *configuration = [item mutableCopy];
                if (![configuration[@"pinned"] isKindOfClass:NSNumber.class]) configuration[@"pinned"] = @NO;
                [self.snippets addObject:configuration];
            }
        }
    }
    NSMutableArray *orderedConfigurations = [NSMutableArray arrayWithCapacity:self.snippets.count];
    for (NSMutableDictionary *item in self.snippets) {
        if ([item[@"pinned"] boolValue]) [orderedConfigurations addObject:item];
    }
    for (NSMutableDictionary *item in self.snippets) {
        if (![item[@"pinned"] boolValue]) [orderedConfigurations addObject:item];
    }
    self.snippets = orderedConfigurations;
    [self persistConfigurations];
}

- (void)persistArchive {
    NSDictionary *archive = @{
        ShelfHistoryKey: self.history,
        ShelfSnippetsKey: self.snippets,
        @"monitoring": @(self.monitoring)
    };
    NSData *data = [NSJSONSerialization dataWithJSONObject:archive options:NSJSONWritingPrettyPrinted error:nil];
    if (!data) return;
    NSURL *directory = self.archiveURL.URLByDeletingLastPathComponent;
    [NSFileManager.defaultManager createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:nil];
    [data writeToURL:self.archiveURL options:NSDataWritingAtomic error:nil];
    [self persistConfigurations];
}

- (void)persistConfigurations {
    NSDictionary *configuration = @{
        @"theme": self.theme ?: @"light",
        ShelfSnippetsKey: self.snippets
    };
    NSData *data = [NSJSONSerialization dataWithJSONObject:configuration options:NSJSONWritingPrettyPrinted error:nil];
    if (!data) return;
    NSURL *directory = self.configurationURL.URLByDeletingLastPathComponent;
    [NSFileManager.defaultManager createDirectoryAtURL:directory withIntermediateDirectories:YES attributes:nil error:nil];
    [data writeToURL:self.configurationURL options:NSDataWritingAtomic error:nil];
}

- (NSMutableDictionary *)newSnippetWithText:(NSString *)text note:(NSString *)note {
    NSTimeInterval now = [NSDate.date timeIntervalSince1970];
    return [@{
        @"id": NSUUID.UUID.UUIDString,
        @"text": text,
        @"note": note,
        @"pinned": @NO,
        @"created": @(now),
        @"updated": @(now)
    } mutableCopy];
}

#pragma mark - Hot key

- (void)registerHotKey {
    EventTypeSpec eventType = {kEventClassKeyboard, kEventHotKeyPressed};
    InstallEventHandler(GetApplicationEventTarget(), ShelfHotKeyHandler, 1, &eventType, (__bridge void *)self, &_hotKeyHandlerRef);
    EventHotKeyID hotKeyID = {'CLIP', 1};
    RegisterEventHotKey(kVK_ANSI_V, cmdKey | optionKey, hotKeyID, GetApplicationEventTarget(), 0, &_hotKeyRef);
    [self installHotKeyEventTapIfPossible];
}

- (void)installHotKeyEventTapIfPossible {
    if (!AXIsProcessTrusted()) {
        [self removeHotKeyEventTap];
        return;
    }
    if (self.hotKeyEventTap) {
        if (!CGEventTapIsEnabled(self.hotKeyEventTap)) CGEventTapEnable(self.hotKeyEventTap, true);
        return;
    }

    CGEventMask eventMask = CGEventMaskBit(kCGEventKeyDown);
    self.hotKeyEventTap = CGEventTapCreate(kCGSessionEventTap,
                                           kCGHeadInsertEventTap,
                                           kCGEventTapOptionListenOnly,
                                           eventMask,
                                           ShelfHotKeyEventTapCallback,
                                           (__bridge void *)self);
    if (!self.hotKeyEventTap) return;

    self.hotKeyEventTapSource = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, self.hotKeyEventTap, 0);
    if (!self.hotKeyEventTapSource) {
        CFRelease(self.hotKeyEventTap);
        self.hotKeyEventTap = NULL;
        return;
    }
    CFRunLoopAddSource(CFRunLoopGetMain(), self.hotKeyEventTapSource, kCFRunLoopCommonModes);
    CGEventTapEnable(self.hotKeyEventTap, true);
}

- (void)removeHotKeyEventTap {
    if (self.hotKeyEventTapSource) {
        CFRunLoopRemoveSource(CFRunLoopGetMain(), self.hotKeyEventTapSource, kCFRunLoopCommonModes);
        CFRelease(self.hotKeyEventTapSource);
        self.hotKeyEventTapSource = NULL;
    }
    if (self.hotKeyEventTap) {
        CFRelease(self.hotKeyEventTap);
        self.hotKeyEventTap = NULL;
    }
}

- (void)handleGlobalHotKey {
    CFTimeInterval now = CACurrentMediaTime();
    if (now - self.lastHotKeyActivationTime < 0.25) return;
    self.lastHotKeyActivationTime = now;
    [self togglePanel:nil];
}

- (void)startHotKeyPollingFallback {
    self.hotKeyPollingTimer = [NSTimer timerWithTimeInterval:0.025
                                                      target:self
                                                    selector:@selector(pollGlobalHotKeyState:)
                                                    userInfo:nil
                                                     repeats:YES];
    [NSRunLoop.mainRunLoop addTimer:self.hotKeyPollingTimer forMode:NSRunLoopCommonModes];
}

- (void)pollGlobalHotKeyState:(NSTimer *)timer {
    BOOL chordIsDown = ShelfHotKeyChordIsDown(kCGEventSourceStateHIDSystemState)
        || ShelfHotKeyChordIsDown(kCGEventSourceStateCombinedSessionState);
    if (chordIsDown && !self.hotKeyChordWasDown) [self handleGlobalHotKey];
    self.hotKeyChordWasDown = chordIsDown;
}

@end

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        NSApplication *application = NSApplication.sharedApplication;
        ShelfAppDelegate *delegate = [[ShelfAppDelegate alloc] init];
        application.delegate = delegate;
        [application setActivationPolicy:NSApplicationActivationPolicyAccessory];
        [application run];
    }
    return 0;
}
