import Carbon
import Cocoa
import InputMethodKit

extension McBopomofoInputMethodController {
    func ownsComposition(_ client: Any?) -> Bool {
        guard let owner = currentClient else { return true }
        guard let client else { return false }
        return (owner as AnyObject) === (client as AnyObject)
    }

    // Only a visible suggestion or a reversible ranking can consume a key.
    // All ordinary input goes directly to the original phonetic engine.
    func handleAdviceKey(_ event: NSEvent, client: Any?) -> Bool {
        guard event.type == .keyDown else { return false }
        let revision = advice.generation
        let fix = advice.correction
        let prior = advice.priorRanking
        let interrupted = IsSecureEventInputEnabled() ||
            !event.modifierFlags.intersection([.command, .control, .option, .capsLock]).isEmpty
        advice.invalidate(clearContext: interrupted)
        guard !interrupted, !event.modifierFlags.contains(.shift), AdviceSession.enabled,
              let target = client as? IMKTextInput, let current = state as? InputState.Inputting
        else { return false }

        if event.keyCode == 48, let fix, AdviceSession.highlight {
            let text = current.composingBuffer
            let anchor = CompositionAnchor(revision: revision, owner: target as AnyObject,
                                           range: target.markedRange(), text: text)
            guard let corrected = fix.applying(to: text, at: anchor) else { return false }
            keyHandler.clear()
            handle(state: .Committing(poppedText: corrected), client: client)
            return true
        }
        guard event.keyCode == 53 else { return false }
        if fix != nil {
            advice.priorRanking = prior
            present(current, on: target)
            return true
        }
        guard let prior, keyHandler.applyCompositionOption(prior),
              let restored = keyHandler.buildInputtingState() as? InputState.Inputting else { return false }
        state = restored
        present(restored, on: target)
        return true
    }

    private func present(_ active: InputState.Inputting, on client: IMKTextInput,
                         correction: LocalAdvisor.Suggestion? = nil) {
        hideTooltip()
        let text = NSMutableAttributedString(attributedString: active.attributedString)
        if let correction {
            text.addAttributes([.underlineStyle: NSUnderlineStyle.thick.rawValue,
                                .underlineColor: NSColor.systemOrange], range: correction.range)
        }
        client.setMarkedText(text, selectionRange: NSMakeRange(Int(active.cursorIndex), 0),
                             replacementRange: NSMakeRange(NSNotFound, NSNotFound))
        if let correction {
            show(tooltip: "建議「" + correction.replacement + "」", composingBuffer: active.composingBuffer,
                 cursorIndex: active.cursorIndex, client: client)
        }
    }

    /// Wait for a pause before computing alternatives. A key, candidate click,
    /// settings change, focus loss or commit invalidates the request.
    func scheduleAdvice(for active: InputState.Inputting, owner: IMKTextInput, hasHint: Bool) {
        let original = active.composingBuffer
        guard !hasHint, currentClient != nil, AdviceSession.enabled,
              keyHandler.inputMode == .bopomofo, !IsSecureEventInputEnabled(),
              (2...128).contains(original.utf16.count), active.cursorIndex == original.utf16.count,
              LocalAdvisor.isHan(original)
        else { return }
        let generation = advice.generation
        let clientID = ObjectIdentifier(owner as AnyObject)
        advice.task = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
            guard let (_, anchor) = self?.adviceTarget(generation, clientID, text: original),
                  LocalAdvisor.available, let context = self?.advice.context else { return }
            let options = (self?.keyHandler.compositionOptions() ?? []).filter(LocalAdvisor.isHan)
            let simplified = Preferences.chineseConversionEnabled && Preferences.chineseConversionStyle == .model
            guard let request = LocalAdvisor.Request(context: context, current: original, candidates: options,
                                                     highlight: AdviceSession.highlight, simplified: simplified),
                  let result = await LocalAdvisor.advise(request),
                  let self, let (client, current) = self.adviceTarget(generation, clientID, text: original),
                  current == anchor else { return }

            if !result.selection.utf8.elementsEqual(original.utf8) {
                guard self.keyHandler.applyCompositionOption(result.selection),
                      let next = self.keyHandler.buildInputtingState() as? InputState.Inputting else { return }
                self.state = next
                self.advice.priorRanking = original
                self.present(next, on: client)
            }

            // Native re-ranking can change the marked range's UTF-16 length.
            // The correction belongs to the selected text at the same location.
            guard let fix = result.correction, AdviceSession.highlight,
                  let (target, selected) = self.adviceTarget(generation, clientID, text: result.selection),
                  selected.range.location == anchor.range.location,
                  let state = self.state as? InputState.Inputting else { return }
            self.advice.correction = PendingCorrection(suggestion: fix, anchor: selected)
            self.present(state, on: target, correction: fix)
        }
    }

    @MainActor private func adviceTarget(_ generation: UInt64, _ owner: ObjectIdentifier, text: String)
        -> (IMKTextInput, CompositionAnchor)? {
        guard !Task.isCancelled, generation == advice.generation, currentClient != nil,
              AdviceSession.enabled, !IsSecureEventInputEnabled(),
              let active = state as? InputState.Inputting, active.composingBuffer.utf8.elementsEqual(text.utf8),
              let live = currentClient as? IMKTextInput, ObjectIdentifier(live as AnyObject) == owner,
              ownsComposition(live) else { return nil }
        // IMK metadata only. Never read the editor's selected or committed text.
        let range = live.markedRange()
        guard let anchor = CompositionAnchor(revision: generation, owner: live as AnyObject, range: range, text: text),
              generation == advice.generation, !Task.isCancelled else { return nil }
        return (live, anchor)
    }
}
