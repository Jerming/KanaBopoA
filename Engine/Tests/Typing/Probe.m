#import <Cocoa/Cocoa.h>
#import <InputMethodKit/InputMethodKit.h>
#import <objc/runtime.h>
#import "LanguageModelManager.h"

// The release IME exposes these Swift entry points to Objective-C. No private
// mangled symbol names or copies of the selection/conversion logic are needed.
@interface KeyHandlerInput: NSObject
- (instancetype)initWithInputText:(NSString *)s keyCode:(uint16_t)kc charCode:(uint16_t)cc
    flags:(NSEventModifierFlags)flags isVerticalMode:(BOOL)vertical inputTextIgnoringModifiers:(NSString *)text;
@end
@interface InputState: NSObject
- (NSArray<NSString *> *)menu;
- (NSString *)poppedText;
@end
@protocol MacroController
+ (id<MacroController>)shared;
- (NSString *)handle:(NSString *)input;
@end

static void check(BOOL ok, const char *message) {
    if (!ok) {
        fprintf(stderr, "Typing probe failed: %s\n", message);
        exit(1);
    }
}

@interface ProbeClient: NSObject<IMKTextInput>
@property(nonatomic, copy) NSAttributedString *marked;
@property(nonatomic) NSRange selection;
@property(nonatomic, copy) NSString *sent;
@end
@implementation ProbeClient
- (void)overrideKeyboardWithKeyboardNamed:(NSString *)layout {}
- (NSRange)markedRange { return self.marked.length ? NSMakeRange(0, self.marked.length) : NSMakeRange(NSNotFound, 0); }
- (void)insertText:(id)text replacementRange:(NSRange)range {
    check(range.location == NSNotFound, "explicit commit outside composition");
    check(self.sent == nil && [text isKindOfClass:NSString.class], "duplicate or styled commit");
    self.sent = text;
    self.marked = nil;
}
- (void)setMarkedText:(id)text selectionRange:(NSRange)selection replacementRange:(NSRange)range {
    check(range.location == NSNotFound, "explicit overwrite of client text");
    self.marked = [text isKindOfClass:NSString.class] ? [[NSAttributedString alloc] initWithString:text] : text;
    self.selection = selection;
}
- (NSDictionary *)attributesForCharacterIndex:(NSUInteger)index lineHeightRectangle:(NSRect *)rect {
    *rect = NSMakeRect(150, 150, 12, 20);
    return @{@"IMKTextOrientation": @1};
}
@end

static NSString *hint;
// Suppress presentation in this disposable process. Inspect the native tooltip
// text just as its panel would be shown, without putting it on the user's screen.
static void capturePanel(NSWindow *window, SEL selector, id sender) {
    for (NSView *view in window.contentView.subviews) {
        if ([view isKindOfClass:NSTextField.class]) hint = ((NSTextField *)view).stringValue;
    }
}

static void configure(BOOL simplified, BOOL big5, BOOL highlight) {
    NSString *folder = [NSFileManager.defaultManager.currentDirectoryPath stringByAppendingPathComponent:@"Phrases"];
    NSDictionary *flags = @{
        @"UseCustomUserPhraseLocation": @YES, @"CustomUserPhraseLocation": folder,
        @"AppleLanguages": @[@"zh-Hant"], @"AppleLocale": @"zh_TW", @"KeyboardLayout": @0,
        @"ChineseConversionEnabled": @(simplified), @"ChineseConversionStyle": @0,
        @"AssociatedPhrasesEnabled": @NO, @"AddPhraseHookEnabled": @NO, @"BeepUponInputError": @NO
    };
    NSMutableDictionary *settings = flags.mutableCopy;
    if (big5) settings[@"Big5InputEnabled"] = @YES;
    if (!highlight) settings[@"HighlightTypos"] = @NO;
    [NSUserDefaults.standardUserDefaults setVolatileDomain:settings forName:NSArgumentDomain];
    check([LanguageModelManager.dataFolderPath isEqual:folder], "test phrase folder not isolated");
}

static IMKInputController *controller(void) {
    Class cls = NSClassFromString(@"McBopomofoInputMethodController");
    IMKInputController *result = [[cls alloc] initWithServer:nil delegate:nil client:nil];
    check(result != nil, "missing IMK controller");
    return result;
}

// Construct a key value and pass it directly to the controller. No NSApp or
// system event queue receives it.
static void typeKey(IMKInputController *ime, ProbeClient *target, NSString *text, unsigned short code,
                    NSEventModifierFlags flags) {
    NSEvent *key = [NSEvent keyEventWithType:NSEventTypeKeyDown location:NSZeroPoint modifierFlags:flags
        timestamp:0 windowNumber:0 context:nil characters:text charactersIgnoringModifiers:text.lowercaseString
        isARepeat:NO keyCode:code];
    check([ime handleEvent:key client:target], "key not handled");
}

static void type(IMKInputController *ime, ProbeClient *target, NSString *text, unsigned short code) {
    typeKey(ime, target, text, code, 0);
}

// Keep advice at its default. Even a fully decodable Zhuyin sequence must
// reach the client one literal character at a time while Caps Lock is held.
static void capsEnglish(BOOL uppercase) {
    configure(NO, NO, YES);
    IMKInputController *ime = controller();
    ProbeClient *client = [ProbeClient new];
    [ime activateServer:client];
    hint = nil;
    NSString *letters = @"hello su3cl3a87";
    unsigned short codes[] = {4, 14, 37, 37, 31, 49, 1, 32, 20, 8, 37, 20, 0, 28, 26};
    for (NSUInteger i = 0; i < letters.length; i++) {
        NSString *expected = [letters substringWithRange:NSMakeRange(i, 1)];
        typeKey(ime, client, uppercase ? expected.uppercaseString : expected, codes[i], NSEventModifierFlagCapsLock);
        check([client.sent isEqual:expected] && !client.marked.length, "Caps Lock must commit lowercase letters and digits");
        client.sent = nil;
    }
    [ime commitComposition:client];
    check(!hint && !client.sent && !client.marked.length, "delayed or duplicated Caps Lock input");
    type(ime, client, @"e", 14);
    type(ime, client, @"j", 38);
    type(ime, client, @"i", 34);
    type(ime, client, @"6", 22);
    check([client.marked.string isEqual:@"國"] && !client.sent, "failed to resume Zhuyin after Caps Lock");
    type(ime, client, @"\r", 36);
    [ime deactivateServer:client];
    check([client.sent isEqual:@"國"], "Caps Lock leaked into next composition");
    printf("PASS default advice, Caps Lock %s → literal lowercase English, spaces and digits, then Zhuyin\n",
           uppercase ? "uppercase" : "lowercase");
}

static void country(BOOL simplified) {
    configure(simplified, NO, YES);
    IMKInputController *ime = controller();
    ProbeClient *client = [ProbeClient new];
    NSArray<NSString *> *keys = @[@"e", @"j", @"i", @"6"];
    NSArray *expected = @[@"ㄍ", @"ㄍㄨ", @"ㄍㄨㄛ", @"國"];
    unsigned short codes[] = {14, 38, 34, 22};
    for (int i = 0; i < 4; i++) {
        type(ime, client, keys[i], codes[i]);
        check(client.sent == nil, "premature commit during Zhuyin composition");
        check([client.marked.string isEqual:expected[i]], "wrong composition");
    }
    type(ime, client, @"\r", 36);
    check([client.sent isEqual:simplified ? @"国" : @"國"] && !client.marked.length, "wrong output");
    printf("PASS e j i 6 → 國, Return → %s\n", client.sent.UTF8String);
}

// Follow the native caret's preference-change path while 國 is still marked.
// Use the probe's volatile domain and local notification only. Never broadcast
// a mode change to the user's running input method.
static void changeScriptWhileMarked(BOOL simplified) {
    configure(!simplified, NO, YES);
    IMKInputController *ime = controller();
    ProbeClient *client = [ProbeClient new];
    [ime activateServer:client];
    type(ime, client, @"e", 14);
    type(ime, client, @"j", 38);
    type(ime, client, @"i", 34);
    type(ime, client, @"6", 22);
    check([client.marked.string isEqual:@"國"] && !client.sent, "missing composition before script change");
    NSRange selection = client.selection;
    configure(simplified, NO, YES);
    [NSNotificationCenter.defaultCenter postNotificationName:@"KanaBopoAEnginePreferencesDidChange" object:nil];
    check(!client.sent && [client.marked.string isEqual:@"國"] && NSEqualRanges(selection, client.selection),
          "script change modified marked text or selection");
    type(ime, client, @"\r", 36);
    [ime deactivateServer:client];
    check(!client.marked.length && [client.sent isEqual:simplified ? @"国" : @"國"], "wrong script at commit");
    printf("PASS change script with active composition, preserve selection, commit %s once\n", client.sent.UTF8String);
}

static void features(void) {
    configure(NO, NO, YES);
    KeyHandler *handler = [KeyHandler new];
    [handler syncWithPreferences];
    __block InputState *state = [NSClassFromString(@"InputStateEmpty") new];
    __block NSString *output;
    Class keyClass = NSClassFromString(@"McBopomofo.KeyHandlerInput");
    check(state && keyClass, "missing release input classes");
    BOOL (^key)(NSString *, unsigned short, NSEventModifierFlags) =
        ^BOOL(NSString *s, unsigned short code, NSEventModifierFlags flags) {
        KeyHandlerInput *input = [[keyClass alloc] initWithInputText:s keyCode:code charCode:[s characterAtIndex:0]
            flags:flags isVerticalMode:NO inputTextIgnoringModifiers:nil];
        return [handler handleInput:input state:state stateCallback:^(InputState *next) {
            state = next;
            if ([next respondsToSelector:@selector(poppedText)]) output = next.poppedText;
        } errorCallback:^{ check(NO, "feature key error"); }];
    };
    key(@"`", 50, NSEventModifierFlagControl);
    check(![state isKindOfClass:NSClassFromString(@"InputStateBig5")], "Big5 enabled by default");
    check(key(@"\\", 42, NSEventModifierFlagControl) &&
          [state isKindOfClass:NSClassFromString(@"InputStateSelectingFeature")], "feature menu");
    NSArray *expected = @[@"Big5 內碼輸入", @"日期與時間", @"數字輸入"];
    check([state.menu isEqual:expected] && !NSClassFromString(@"InputStateIcuTransform"), "feature menu changed");
    Class<MacroController> macros = NSClassFromString(@"McBopomofo.InputMacroController");
    NSString *date = [[macros shared] handle:@"MACRO@DATE_TODAY_SHORT"];
    check(date.length > 0 && ![date containsString:@"MACRO@"], "date macro unavailable");
    configure(NO, YES, YES);
    state = [NSClassFromString(@"InputStateEmpty") new];
    check(key(@"`", 50, NSEventModifierFlagControl) &&
          [state isKindOfClass:NSClassFromString(@"InputStateBig5")], "Big5 opt-in unavailable");
    check(key(@"a", 0, 0) && key(@"4", 21, 0) && key(@"a", 0, 0) && key(@"4", 21, 0) &&
          [output isEqual:@"中"], "Big5 A4A4");
    puts("PASS feature menu, date macro, no ICU transform, Big5 opt-in → 中");
}

static void typo(BOOL enabled) {
    configure(NO, NO, enabled);
    IMKInputController *ime = controller();
    ProbeClient *client = [ProbeClient new];
    NSString *keys = @"qi41j4ru6294";
    unsigned short codes[] = {12, 34, 21, 18, 38, 21, 15, 32, 22, 19, 25, 21};
    hint = nil;
    for (NSUInteger i = 0; i < keys.length; i++) {
        type(ime, client, [keys substringWithRange:NSMakeRange(i, 1)], codes[i]);
    }
    check([client.marked.string isEqual:@"迫不急待"], "test phrase not selected");
    check(NSEqualRanges(client.selection, NSMakeRange(4, 0)), "composition caret moved");
    for (NSUInteger i = 0; i < 4; i++) {
        BOOL colored = [client.marked attribute:NSBackgroundColorAttributeName atIndex:i effectiveRange:nil] != nil;
        check(colored == (enabled && i == 2), "unexpected typo highlight");
    }
    check(enabled ? [hint isEqual:@"建議「迫不及待」"] : !hint, "native tooltip");
    type(ime, client, @"\r", 36);
    check([client.sent isEqual:@"迫不急待"] && !client.marked.length, "unrequested autocorrection");
    printf("PASS typo %s, original committed unchanged\n", enabled ? "highlight and suggestion" : "off");
}

#include "ZhuyinOptions.inc"

static void commitOwnership(void) {
    configure(YES, NO, YES);
    IMKInputController *ime = controller();
    ProbeClient *owner = [ProbeClient new];
    ProbeClient *other = [ProbeClient new];
    [ime activateServer:owner];
    type(ime, owner, @"e", 14);
    type(ime, owner, @"j", 38);
    type(ime, owner, @"i", 34);
    type(ime, owner, @"6", 22);
    [ime commitComposition:other];
    check(!other.sent && !other.marked, "foreign commit wrote to a different client");
    check(!owner.sent && [owner.marked.string isEqual:@"國"], "foreign commit consumed the owner's input");
    [ime commitComposition:owner];
    [ime deactivateServer:owner];
    check([owner.sent isEqual:@"国"] && !owner.marked.length, "owner lost composition or script conversion");
    puts("PASS forced Zhuyin commit goes to the owner exactly once");
}

int probeMain(void) {
    @autoreleasepool {
        setbuf(stdout, NULL);
        check([NSBundle.mainBundle.bundleIdentifier hasPrefix:@"test.xiaogu.typing."], "wrong bundle domain");
        configure(NO, NO, YES);
        [LanguageModelManager loadDataModels];
        [LanguageModelManager setupDataModelValueConverter];
        [NSApplication.sharedApplication setActivationPolicy:NSApplicationActivationPolicyProhibited];
        method_setImplementation(class_getInstanceMethod(NSWindow.class, @selector(orderFront:)), (IMP)capturePanel);
        country(NO);
        country(YES);
        country(NO);
        changeScriptWhileMarked(YES);
        changeScriptWhileMarked(NO);
        capsEnglish(YES);
        capsEnglish(NO);
        features();
        commitOwnership();
        zhuyinOptions();
        configure(NO, NO, YES);
        [LanguageModelManager loadUserPhrasesWithPlainBopomofoEnabled:NO];
        typo(YES);
        typo(NO);
    }
    return 0;
}
