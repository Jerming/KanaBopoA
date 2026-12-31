
import Carbon
import InputMethodKit

// The active IMK client belongs to this input session. Bind both halves
// to the same controller. Do not read document contents through IMK.
@MainActor private enum NativeClient {
    private static weak var controller: McBopomofoInputMethodController?
    private static var appended: (editor: Int32, time: Double)?

    static func activate(_ owner: McBopomofoInputMethodController) {
        controller = owner
        appended = nil
        NativeTransport.listen { handle($0) }
    }
    static func deactivate(_ owner: McBopomofoInputMethodController) {
        guard controller === owner else { return }
        controller = nil
        appended = nil
    }
    private static func handle(_ req: NativeTransport.Request) -> Bool {
        guard req.valid, !IsSecureEventInputEnabled(),
              CFPreferencesCopyAppValue("fixLayout" as CFString, SwitcherAction.domain as CFString) as? Bool == true,
              let owner = controller, owner.currentClient != nil,
              owner.state is InputState.Empty || owner.state is InputState.EmptyIgnoringPreviousState ||
                owner.state is InputState.Deactivated || owner.state is InputState.Committing,
              let client = owner.currentClient as? IMKTextInput,
              let app = NSWorkspace.shared.frontmostApplication, app.processIdentifier == req.editor,
              let id = app.bundleIdentifier, client.bundleIdentifier() == id else { return false }
        let marked = client.markedRange()
        guard marked.location == NSNotFound || marked.length == 0 else { return false }
        let selected = client.selectedRange()
        let now = ProcessInfo.processInfo.systemUptime
        if req.text.isEmpty {
            guard let prior = appended, prior.editor == req.editor, now - prior.time < 0.8,
                  selected.location == NSNotFound || selected == NSRange(location:req.start,length:req.length)
            else { return false }
            appended = nil
        } else {
            guard selected.location == NSNotFound || selected.length == 0 else { return false }
            appended = (req.editor, now)
        }
        let age = ProcessInfo.processInfo.systemUptime - req.stamp
        guard req.valid, controller === owner, owner.currentClient != nil, !IsSecureEventInputEnabled(),
              NSWorkspace.shared.frontmostApplication?.processIdentifier == req.editor,
              CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType:.keyDown) > age,
              CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType:.leftMouseDown) > age
        else { appended = nil; return false }
        // IMK and AX may use different origins. Use only the insertion point
        // or the exact selection just confirmed by the host, never a document offset.
        client.insertText(req.text, replacementRange: NSRange(location: NSNotFound, length: NSNotFound))
        return true
    }
}
