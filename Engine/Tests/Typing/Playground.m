// Optional interactive test client. It links the verified IME objects, uses
// its own temporary phrase folder, and never registers a system input method.
#import "Probe.m"

@interface TrialEditor : NSTextView
@property(weak) id<IMKTextInput> inputTarget;
@property(weak) IMKInputController *engine;
@end
@implementation TrialEditor
- (void)keyDown:(NSEvent *)event {
    if (![self.engine handleEvent:event client:self.inputTarget]) [super keyDown:event];
}
- (void)mouseDown:(NSEvent *)event {
    if (self.hasMarkedText) [self.engine commitComposition:self.inputTarget];
    [super mouseDown:event];
}
@end

@interface Lab: ProbeClient <NSWindowDelegate>
@property(strong) IMKInputController *ime;
@property(strong) TrialEditor *editor;
@property(strong) NSTextField *result;
@property(strong) NSWindow *window;
@property(strong) NSTextField *keys;
@end

@implementation Lab
- (NSRange)markedRange { return self.editor.markedRange; }
- (void)insertText:(id)text replacementRange:(NSRange)range {
    [self.editor insertText:text replacementRange:range];
    [self update];
}
- (void)setMarkedText:(id)text selectionRange:(NSRange)selection replacementRange:(NSRange)range {
    [self.editor setMarkedText:text selectedRange:selection replacementRange:range];
    [self update];
}
- (NSDictionary *)attributesForCharacterIndex:(NSUInteger)index lineHeightRectangle:(NSRect *)rect {
    NSRange marked = self.editor.markedRange;
    NSUInteger offset = marked.location == NSNotFound ? self.editor.selectedRange.location :
        marked.location + MIN(index, marked.length);
    *rect = [self.editor firstRectForCharacterRange:NSMakeRange(offset, 0) actualRange:NULL];
    return @{@"IMKTextOrientation": @1};
}
- (void)update {
    dispatch_async(dispatch_get_main_queue(), ^{
        self.result.stringValue = self.editor.hasMarkedText ?
        @"組字中" : @"已送出";
    });
}
- (void)startSession {
    if (self.ime) [self.ime deactivateServer:self];
    self.ime = controller();
    self.editor.engine = self.ime;
    self.editor.inputTarget = self;
    [self.ime activateServer:self];
    self.editor.string = @"";
    [self.window makeFirstResponder:self.editor];
}
- (void)windowDidResignKey:(NSNotification *)notification {
    if (self.ime) [self.ime deactivateServer:self];
    self.ime = nil;
}
- (void)windowDidBecomeKey:(NSNotification *)notification {
    if (self.ime) return;
    self.ime = controller();
    self.editor.engine = self.ime;
    self.editor.inputTarget = self;
    [self.ime activateServer:self];
}
- (void)run:(NSButton *)button {
    NSArray<NSString *> *input = @[@"eji6", @"su3cl3a87", @"ru,6mp4fm06vu04wj/ tk ", @"qi41j4ru6294"];
    if (button.tag < input.count) {
        [self startSession];
        NSString *s = input[button.tag];
        self.keys.stringValue = [@"按鍵    " stringByAppendingString:s];
        NSString *map = @"asdfhgzxcv bqwerty123465=97-80]ou[ip\rlj'k;\\,/nm.";
        for (NSUInteger i = 0; i < s.length; ++i) {
            NSString *key = [s substringWithRange:NSMakeRange(i, 1)];
            NSUInteger code = [key isEqual:@" "] ? 49 : [map rangeOfString:key].location;
            check(code != NSNotFound, "unknown example key");
            type(self.ime, self, key, code);
        }
        return;
    }
    if (!self.editor.hasMarkedText) return;
    NSInteger idx = button.tag - input.count;
    NSArray *strings = @[@"\t", @"\033", @"\r"];
    unsigned short codes[] = {48, 53, 36};
    NSEvent *key = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:0
        timestamp:0 windowNumber:0 context:nil characters:strings[idx] charactersIgnoringModifiers:strings[idx]
        isARepeat:NO keyCode:codes[idx]];
    [self.ime handleEvent:key client:self];
    [self.window makeFirstResponder:self.editor];
}
- (void)windowWillClose:(NSNotification *)notification {
    [self.ime deactivateServer:self];
    [NSApp terminate:nil];
}
- (void)open {
    self.window = [[NSWindow alloc] initWithContentRect:NSMakeRect(0,0,660,280) styleMask:NSWindowStyleMaskTitled|NSWindowStyleMaskClosable backing:NSBackingStoreBuffered defer:NO];
    self.window.title = @"小古注音 5.0  ·  試打  ·  簡體輸出";
    self.window.delegate = self;
    [self.window center];
    self.editor = [[TrialEditor alloc] initWithFrame:NSMakeRect(20,113,620,67)];
    self.editor.richText = NO;
    self.editor.allowsUndo = NO;
    self.editor.font = [NSFont systemFontOfSize:28];
    self.editor.textContainerInset = NSMakeSize(10,10);
    self.editor.automaticSpellingCorrectionEnabled = NO;
    self.editor.automaticTextCompletionEnabled = NO;
    [self.window.contentView addSubview:self.editor];
    self.keys = [NSTextField labelWithString:@"直接打字或點選範例，範例會清空試打區。"];
    self.keys.frame = NSMakeRect(25,185,610,24);
    self.keys.font = [NSFont monospacedSystemFontOfSize:15 weight:NSFontWeightMedium];
    [self.window.contentView addSubview:self.keys];
    self.result = [NSTextField labelWithString:@""];
    self.result.frame = NSMakeRect(25,63,610,34);
    self.result.font = [NSFont systemFontOfSize:17];
    [self.window.contentView addSubview:self.result];
    NSArray *titles = @[@"國 → 国", @"你好嗎", @"全線／權限", @"錯字提示",
                        @"Tab  接受校對", @"Esc  忽略或還原", @"Return  送出"];
    for (NSUInteger i = 0; i < titles.count; ++i) {
        NSButton *button = [NSButton buttonWithTitle:titles[i] target:self action:@selector(run:)];
        button.tag = i;
        button.frame = i < 4 ? NSMakeRect(15 + 158*i, 227, 155, 35) : NSMakeRect(15 + 210*(i-4), 18, 201, 36);
        [self.window.contentView addSubview:button];
    }
    [self.window makeKeyAndOrderFront:nil];
    [NSApp activate];
}
@end

int labMain(void) {
    @autoreleasepool {
        [NSApplication sharedApplication];
        [NSApp setActivationPolicy:NSApplicationActivationPolicyRegular];
        NSString *folder = [NSTemporaryDirectory() stringByAppendingPathComponent:NSUUID.UUID.UUIDString];
        NSFileManager *fm = NSFileManager.defaultManager;
        if (![fm createDirectoryAtPath:[folder stringByAppendingPathComponent:@"Phrases"]
            withIntermediateDirectories:YES attributes:nil error:NULL] || ![fm changeCurrentDirectoryPath:folder]) return 1;
        configure(YES, NO, YES);
        // Seed just the isolated trial dictionary so the typo sample is deterministic.
        NSString *path = [folder stringByAppendingPathComponent:@"Phrases/data.txt"];
        if (![@"迫不急待 ㄆㄛˋ-ㄅㄨˋ-ㄐㄧˊ-ㄉㄞˋ\n" writeToFile:path atomically:YES
            encoding:NSUTF8StringEncoding error:NULL]) return 1;
        [LanguageModelManager loadDataModels];
        [LanguageModelManager setupDataModelValueConverter];
        [LanguageModelManager loadUserPhrasesWithPlainBopomofoEnabled:NO];
        Lab *lab = [Lab new];
        [lab open];
        [lab.window makeFirstResponder:lab.editor];
        [NSApp run];
    }
    return 0;
}
