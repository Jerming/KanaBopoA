@interface InputState (ZhuyinProbe)
- (NSString *)composingBuffer;
@end

static void zhuyinOptions(void) {
    configure(NO, NO, YES);
    KeyHandler *handler = [KeyHandler new];
    [handler syncWithPreferences];
    check(!handler.compositionOptions.count && ![handler applyCompositionOption:@"你好"], "empty grid");

    __block InputState *state = [NSClassFromString(@"InputStateEmpty") new];
    Class inputClass = NSClassFromString(@"McBopomofo.KeyHandlerInput");
    void (^key)(NSString *, unsigned short) = ^(NSString *s, unsigned short code) {
        KeyHandlerInput *input = [[inputClass alloc] initWithInputText:s keyCode:code charCode:[s characterAtIndex:0]
            flags:0 isVerticalMode:NO inputTextIgnoringModifiers:nil];
        check([handler handleInput:input state:state stateCallback:^(InputState *next) { state = next; }
            errorCallback:^{ check(NO, "unexpected Zhuyin error"); }], "unhandled Zhuyin key");
    };
    key(@"s", 1); key(@"u", 32); key(@"3", 20);
    key(@"c", 8); key(@"l", 37); key(@"3", 20);
    NSArray *options = handler.compositionOptions;
    check([options.firstObject isEqual:@"你好"] && [options containsObject:@"妳好"] &&
          options.count == [NSSet setWithArray:options].count, "ranked whole phrases");
    check(![handler applyCompositionOption:@"无效"] && [handler.buildInputtingState.composingBuffer isEqual:@"你好"],
          "invalid option changed composition");
    check([handler applyCompositionOption:@"妳好"] && [handler.buildInputtingState.composingBuffer isEqual:@"妳好"] &&
          [handler.compositionOptions.firstObject isEqual:@"妳好"], "apply reranked phrase");
    check([handler applyCompositionOption:@"你好"] && [handler.buildInputtingState.composingBuffer isEqual:@"你好"],
          "restore original phrase");
    key(@"\uF702", 123);
    check(!handler.compositionOptions.count, "non-final cursor");
    key(@"\uF703", 124);
    [handler fixNodeWithReading:@"ㄋㄧˇ-ㄏㄠˇ" value:@"你好" originalCursorIndex:2 useMoveCursorAfterSelectionSetting:NO];
    check(!handler.compositionOptions.count && ![handler applyCompositionOption:@"妳好"] &&
          [handler.buildInputtingState.composingBuffer isEqual:@"你好"], "manual choice changed");
    [handler clear];
    state = [NSClassFromString(@"InputStateEmpty") new];
    key(@"s", 1); key(@"u", 32); key(@"3", 20);
    key(@"e", 14); key(@"j", 38);
    check(!handler.compositionOptions.count && ![handler applyCompositionOption:@"妳"] &&
          [handler.buildInputtingState.composingBuffer isEqual:@"你ㄍㄨ"], "pending syllable changed");
    [handler clear];
    handler.inputMode = InputModePlainBopomofo;
    check(!handler.compositionOptions.count, "plain mode");
    puts("PASS native Zhuyin, reversible whole phrases, pending readings and protected choices");
}
