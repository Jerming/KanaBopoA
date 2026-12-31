import Foundation

@MainActor
func testTypingPreferences() {
    let domain = "local.KanaBopoA.TemporaryTest." + UUID().uuidString
    let defaults = UserDefaults.standard
    defer { defaults.removePersistentDomain(forName: domain) }
    let prefs = TypingPreferences(domain: domain)
    let other = TypingPreferences(domain: domain)
    let draftFolder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)

    precondition(prefs.candidateKeys == "123456789" && prefs.candidateListTextSize == 16)
    precondition(prefs.keyboardLayout == 0 && prefs.basisKeyboardLayout == "com.apple.keylayout.US")
    precondition(prefs.shiftEnterEnabled && prefs.chooseCandidateUsingSpace && prefs.beepUponInputError)
    precondition(!prefs.big5InputEnabled && !prefs.escToCleanInputBuffer && !prefs.useHorizontalCandidateList)
    precondition(!prefs.halfWidthPunctuationEnabled && !prefs.chineseConversionEnabled && !prefs.associatedPhrasesEnabled)
    precondition(!prefs.useCustomUserPhraseLocation && !prefs.addPhraseHookEnabled)
    precondition(prefs.onDeviceAdvice)
    precondition(prefs.addPhraseHookPath.isEmpty && prefs.highlightTypos)
    precondition(prefs.effectiveUserPhraseLocation.hasSuffix("/KanaBopoA/Engine"))
    precondition(defaults.persistentDomain(forName: domain)?.isEmpty ?? true)

    prefs.candidateKeys = "  ASDfGhJkL\n"
    precondition(prefs.error == nil && other.candidateKeys == "asdfghjkl")
    precondition(defaults.persistentDomain(forName: domain)?.count == 1)
    for invalid in ["abc", "1234567890abcdef", "abcdA", "abc d", "ㄅㄆㄇㄈ"] {
        prefs.candidateKeys = invalid
        precondition(prefs.error != nil && prefs.candidateKeys == "asdfghjkl")
    }
    prefs.candidateKeys = " "
    precondition(prefs.error == nil && prefs.candidateKeys == "asdfghjkl")
    prefs.candidateListTextSize = 5
    precondition(other.candidateListTextSize == 12)
    prefs.candidateListTextSize = 250
    precondition(other.candidateListTextSize == 196)
    prefs.candidateListTextSize = 22
    precondition(prefs.candidateListTextSizeOptions == [12, 14, 16, 18, 22, 24, 32, 64, 96])

    prefs.keyboardLayout = 5
    prefs.keyboardLayout = -1
    precondition(prefs.error != nil && prefs.keyboardLayout == 5)
    prefs.basisKeyboardLayout = "com.apple.keylayout.ABC"
    prefs.controlEnterOutput = 5
    prefs.allowMovingCursorWhenChoosingCandidates = 2
    prefs.chineseConversionStyle = 1
    prefs.letterBehavior = 1
    prefs.chooseCandidateUsingSpace = false
    prefs.selectPhraseAfterCursorAsCandidate = true
    prefs.moveCursorAfterSelectingCandidate = true
    prefs.useHorizontalCandidateList = true
    prefs.shiftEnterEnabled = false
    prefs.escToCleanInputBuffer = true
    prefs.beepUponInputError = false
    prefs.big5InputEnabled = true
    prefs.onDeviceAdvice = false
    prefs.highlightTypos = false
    prefs.repeatedPunctuationToSelectCandidateEnabled = true
    prefs.showBopomofoFontAnnotationSupportItemInInputMenu = true
    prefs.halfWidthPunctuationEnabled = true
    prefs.associatedPhrasesEnabled = true
    prefs.chineseConversionEnabled = true
    prefs.useCustomUserPhraseLocation = true
    precondition(prefs.customUserPhraseLocationText.hasSuffix("/KanaBopoA/Engine"))
    precondition(defaults.persistentDomain(forName: domain)?["CustomUserPhraseLocation"] == nil)
    prefs.customUserPhraseLocation = " " + draftFolder.path + " "
    prefs.addPhraseHookPath = "./sample.sh"
    precondition(prefs.error != nil && prefs.addPhraseHookPath.isEmpty)
    prefs.addPhraseHookPath = "/A.app/Contents/Resources/add-phrase-hook.sh"
    precondition(prefs.error != nil && prefs.addPhraseHookPath.isEmpty)
    prefs.addPhraseHookPath = "-c"
    precondition(prefs.error != nil && prefs.addPhraseHookPath.isEmpty)
    prefs.addPhraseHookPath = draftFolder.appendingPathComponent("test.sh").path
    prefs.addPhraseHookEnabled = true
    precondition(prefs.error == nil)
    other.refresh()
    precondition(other.customUserPhraseLocationText == draftFolder.path)
    precondition(other.effectiveUserPhraseLocation == draftFolder.path)
    precondition(!FileManager.default.fileExists(atPath: draftFolder.path))

    let expected: [String: Any] = [
        "CandidateKeys": "asdfghjkl", "CandidateListTextSize": 22, "KeyboardLayout": 5,
        "BasisKeyboardLayout": "com.apple.keylayout.ABC", "ControlEnterOutput": 5,
        "AllowMovingCursorWhenChoosingCandidates": 2, "ChineseConversionStyle": 1, "LetterBehavior": 1,
        "ChooseCandidateUsingSpaceKey": false, "SelectPhraseAfterCursorAsCandidate": true,
        "MoveCursorAfterSelectingCandidate": true, "UseHorizontalCandidateList": true,
        "ShiftEnterEnabled": false, "EscToCleanInputBuffer": true, "BeepUponInputError": false,
        "OnDeviceAdvice": false,
        "HighlightTypos": false, "Big5InputEnabled": true, "RepeatedPunctuationToSelectCandidateEnabled": true,
        "ShowBopomofoFontAnnotationSupportItemInInputMenu": true,
        "HalfWidthPunctuationEnable": true, "AssociatedPhrasesEnabled": true, "ChineseConversionEnabled": true,
        "UseCustomUserPhraseLocation": true, "CustomUserPhraseLocation": draftFolder.path,
        "AddPhraseHookPath": draftFolder.appendingPathComponent("test.sh").path, "AddPhraseHookEnabled": true
    ]
    precondition((defaults.persistentDomain(forName: domain) as NSDictionary?)?.isEqual(to: expected) == true)
    CFPreferencesSetAppValue("ShiftEnterEnabled" as CFString, kCFBooleanTrue, domain as CFString)
    precondition(CFPreferencesAppSynchronize(domain as CFString))
    prefs.refresh()
    precondition(prefs.shiftEnterEnabled && prefs.keyboardLayout == 5 && prefs.chineseConversionEnabled)
    print("PASS • typing defaults, validation, clamping, isolated storage and \(expected.count) engine preference keys")
}

MainActor.assumeIsolated { testTypingPreferences() }
