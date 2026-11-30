import AppKit
import NodchCore
import Observation

/// What the island's views read besides `IslandStore.state`: whether the card is open and what it shows, the quick
/// prompt (`PromptDraft`, with its voice and attachments), and actions in flight. Every call to Nod goes through
/// `store.actions`, once per explicit user action, and is never retried: a failure shows inline and waits for the person.
@MainActor @Observable final class IslandModel {
    let store: IslandStore
    /// The pointer is on the island (it reveals the resting notch's affordance and the offline wing's words).
    var hovering = false
    /// The current `.done` has shown long enough: the island reads it as rest.
    var doneExpired = false
    /// Nod answered while the card was closed and nobody opened it since: the island says "Answer ready" until then.
    var answerReady = false
    /// The answer was just copied: the key line says so for a moment.
    var answerCopied = false
    @ObservationIgnored private var copiedTask: Task<Void, Never>?
    /// That answer's id: the card shows it when opened, however late (`IslandPresentation.shownAnswer`).
    var keptAnswerID: String?
    var isOpen = false
    /// The open card shows the quick prompt instead of the state.
    var showsPrompt = false
    /// The quick prompt: text, voice, attachments. Changed only through the methods below, which carry out what it
    /// decides (`PromptEffect`).
    var draft = PromptDraft()
    /// The microphone's level while listening, 0…1.
    var voiceLevel: Float = 0
    /// Files dragged toward or over the island.
    var dropZone = IslandDropZone.none
    /// The card opened for files dragged toward the closed island: it shows one large drop target.
    var dropTray = false
    /// An answer on its way: true for Approve, false for Decline.
    private(set) var answering: Bool?
    private(set) var stopping = false
    /// A Dismiss of Nod's open question is on its way: nothing else answers it meanwhile.
    private(set) var dismissing = false
    /// A failed Approve, Decline or Stop, shown in the card until the next try or another approval.
    var actionError: String?
    /// When the current approval or question first showed; Approve, Decline and the choices wait out
    /// `IslandPresentation.answerGuard`. Set through `startAnswerGuard`.
    private(set) var approvalShownAt = Date.distantPast
    /// The guard still holds: those buttons show dimmed and take nothing.
    private(set) var answerGuarded = false
    @ObservationIgnored private var guardEnd: Task<Void, Never>?
    /// Raised to put the keyboard in the prompt field once the card can take it.
    var focusToken = 0
    var layout = Layout()
    /// The wing's content. It stays while the wing shrinks back to rest, so the words do not vanish mid-motion.
    var shown = Shown()
    var hotkey: String? = HotkeySpec.standard.display
    /// The one-time "Start nodch at login?" row in the prompt was answered (`IslandPresentation.loginOfferedKey`).
    var loginOffered = UserDefaults.standard.bool(forKey: IslandPresentation.loginOfferedKey)
    @ObservationIgnored var defaults: UserDefaults = .standard
    /// The dictation language picked from the microphone's menu; nil follows the system.
    var speechChoice: String? = SpeechLanguage.choice(UserDefaults.standard.string(forKey: SpeechLanguage.defaultsKey))
    /// What the microphone listens in right now (BCP 47), for the placeholder.
    var listeningIn: String?
    /// The languages the on-device model offers, loaded once when the menu is first wanted.
    var speechLanguages: (yours: [String], others: [String]) = ([], [])

    struct Layout: Equatable {
        var notch = false
        /// The wing's sides after the geometry clamped them.
        var leading: CGFloat = 0
        var trailing: CGFloat = 0
        /// At the notch, open: the menu bar row's parts left and right of the housing.
        var rowLeft: CGFloat = 0
        var rowRight: CGFloat = 0
        var rowHeight: CGFloat = 0
        /// The tallest the card's content may be on this display.
        var maxContent: CGFloat = 800
    }

    struct Shown: Equatable {
        var tone: IslandTone = .rest
        var wing = IslandWing()
        var line = ""
        var since: Date?
        var stopScope: StopScope?
        /// Done: how long the turn took, when worth saying.
        var took: TimeInterval?
        /// Files are dragged toward (or over) the closed island.
        var drop = IslandDropZone.none
        /// Working: what started the work on show, so a scheduled run or a trigger carries its own sign.
        var workKind: WorkActivity.Kind? = nil
    }

    @ObservationIgnored var onCompactClick: () -> Void = {}
    @ObservationIgnored var onCollapse: () -> Void = {}
    /// Nod was asked to come to the front: the card gets out of its way.
    @ObservationIgnored var onOpenedNod: () -> Void = {}
    /// The prompt went out: the card closes and the keyboard goes back.
    @ObservationIgnored var onSent: () -> Void = {}
    /// Settings…, Start at login and Quit for the right-click menus.
    @ObservationIgnored var commands = AppCommands()
    @ObservationIgnored var log: (String) -> Void = { print("nodch: \($0)") }
    /// The microphone; nil (snapshots) reads as voice not available.
    @ObservationIgnored var voice: VoiceSource?

    init(store: IslandStore) { self.store = store }

    var state: IslandState { store.state }
    var tone: IslandTone { IslandPresentation.tone(store.state, doneAge: doneExpired ? .infinity : 0, answerReady: answerReady) }
    var line: String { IslandPresentation.line(store.state, answerReady: answerReady) }
    var wing: IslandWing? { wing(notch: layout.notch) }
    /// The wing at a camera housing (`notch`) or below a menu bar.
    func wing(notch: Bool) -> IslandWing? {
        if dropZone != .none, !isOpen { return IslandWing() }
        return IslandPresentation.wing(store.state, tone: tone, hovering: hovering && !isOpen, notch: notch)
    }
    /// The wing's words: while files are dragged toward the closed island, where they go.
    var wingLine: String {
        // The same words near and over: a wing that changed width under the pointer could flicker between the two.
        dropZone != .none && !isOpen ? "Drop files for Nod" : line
    }
    var sending: Bool { draft.sending }
    /// The card shows the prompt (with an answer or Nod's question above it), not a status card.
    var showsPromptCard: Bool { showsPrompt || tone == .rest || tone == .done || asking != nil }
    var showsApprovalCard: Bool { !showsPromptCard && approval != nil }
    /// ⇧⌘C or "Copy answer": the answer on show goes to the pasteboard as Nod wrote it (Markdown).
    func copyAnswer() {
        guard let answer = shownAnswer else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(answer.text, forType: .string)
        answerCopied = true
        announce(IslandPresentation.answerCopied)
        copiedTask?.cancel()
        copiedTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            if !Task.isCancelled { self?.answerCopied = false }
        }
    }

    /// Says `text` to VoiceOver now.
    func announce(_ text: String) {
        NSAccessibility.post(element: NSApp as Any, notification: .announcementRequested,
                             userInfo: [.announcement: text, .priority: NSAccessibilityPriorityLevel.high.rawValue])
    }

    /// What the open card offers to the keyboard (`IslandPresentation.keyAction`).
    var cardOffers: IslandPresentation.CardOffers {
        guard isOpen else { return .init() }
        guard showsPromptCard else {
            return .init(approval: approval != nil, approvable: approval?.0.approvableHere ?? true, stop: activity != nil)
        }
        let field = draft.display.trimmingCharacters(in: .whitespacesAndNewlines)
        return .init(picks: asking?.question?.multiple == true && !picked.isEmpty && field.isEmpty && !draft.sending && !dismissing,
                     answer: shownAnswer != nil)
    }
    var approval: (PendingApproval, more: Int)? {
        if case .needsYou(let approval, let more) = store.state { (approval, more) } else { nil }
    }
    var activity: WorkActivity? { if case .working(let activity) = store.state { activity } else { nil } }
    /// Nod's question that waits for the person's pick or own words.
    var asking: NodAnswer? { if case .asks(let answer) = store.state { answer } else { nil } }
    /// The answer above the prompt field: the open question, or the last answer while a follow-up still reads in context.
    var shownAnswer: NodAnswer? { IslandPresentation.shownAnswer(store.answer, state: store.state, kept: keptAnswerID) }
    /// Choices ticked on a question that takes several.
    var picked: Set<String> = []
    var highlightedChoice: String?

    static let notConnected = "nodch isn’t connected to Nod yet."

    func answer(approved: Bool) {
        guard answering == nil, let (approval, _) = approval else { return }
        // A shortened approval is approved in Nod, after reading all of it. Declining stays open.
        if approved, !approval.approvableHere { actionError = IslandPresentation.cannotApproveShortened; return }
        guard IslandPresentation.acceptsAnswer(shownFor: Date().timeIntervalSince(approvalShownAt)) else { return }
        guard let actions = store.actions else { actionError = Self.notConnected; return }
        answering = approved
        actionError = nil
        Task {
            do { try await actions.answer(approval: approval, approved: approved) } catch {
                actionError = (approved ? "Couldn’t approve: " : "Couldn’t decline: ") + Self.describe(error)
            }
            answering = nil
        }
    }

    /// The card shows a new decision (or shows it again): the guard starts at `shownAt`. The buttons come back by
    /// themselves when it ends; nobody has to move the pointer.
    func startAnswerGuard(at shownAt: Date = Date()) {
        approvalShownAt = shownAt
        guardEnd?.cancel()
        let remaining = IslandPresentation.answerGuardRemaining(shownFor: Date().timeIntervalSince(shownAt))
        answerGuarded = remaining > 0
        guard remaining > 0 else { return }
        guardEnd = Task { [weak self] in
            try? await Task.sleep(for: .seconds(remaining))
            guard !Task.isCancelled else { return }
            self?.answerGuarded = false
        }
    }

    /// Stops what the island shows: that activity's task, or all of the thread's work when it has none. Nothing
    /// without a running activity (a wing still shrinking from "working" keeps its Stop for a moment). A failure is
    /// shown, never retried or widened to all work.
    func stop(_ scope: StopScope) {
        guard !stopping, activity?.stopScope == scope else { return }
        guard let actions = store.actions else { actionError = Self.notConnected; return }
        stopping = true
        actionError = nil
        Task {
            do { try await actions.stop(scope) } catch {
                actionError = (scope == .thread ? "Couldn’t stop all work: " : "Couldn’t stop the task: ") + Self.describe(error)
            }
            stopping = false
        }
    }

    // MARK: Quick prompt

    /// Carries out what the draft decided: the microphone, uploads and the one send.
    func perform(_ effects: [PromptEffect]) {
        for effect in effects {
            switch effect {
            case .startVoice: startVoice()
            case .stopVoice(let finalize):
                voiceLevel = 0
                if !finalize { voiceGeneration += 1 }
                voice?.stop(finalize: finalize)
            case .upload(let id, let file): upload(id, file)
            case .send(let prompt, let attachments, let target): send(prompt, attachments, target: target)
            }
        }
    }

    /// The field changed under the person's hands (not by the transcriber).
    func typed(_ value: String) { highlightedChoice = nil; perform(draft.typed(value)) }
    func toggleVoice() { perform(draft.toggleVoice()) }
    /// Return: sends once, after the microphone is off. On success the card closes; on failure the text stays with
    /// the error under it.
    /// The question (or new message) and the Nod that Return meant are taken now: a send that waits for dictation
    /// goes out only if the card still shows them (`send`).
    func submitPrompt() {
        guard !dismissing, draft.acceptsSubmit,
              IslandPresentation.acceptsTypedSubmit(question: asking != nil, draft: draft,
                                                    shownFor: Date().timeIntervalSince(approvalShownAt)) else { return }
        actionError = nil
        submittedTo = store.actions
        perform(draft.submit(to: .current(question: asking?.id, files: draft.ready)))
    }
    /// The Nod session that was connected when Return was pressed.
    @ObservationIgnored private weak var submittedTo: NodActions?
    func dropped(_ files: [DroppedFile], for actions: NodActions?) {
        guard let actions, store.actions === actions else {
            for file in files { PromiseDrops.discard(file.url) }
            let reason = "The Nod connection changed. Drop the files again."
            draft.rejectDrop(reason)
            announce(IslandPresentation.notSent(reason))
            return
        }
        perform(draft.drop(files))
    }
    func removeAttachment(_ id: Int) { draft.remove(id) }

    /// From the microphone's menu: nil follows the system again. A microphone that is on starts over in it.
    func chooseSpeechLanguage(_ id: String?) {
        guard id != speechChoice else { return }
        speechChoice = id
        if let id { UserDefaults.standard.set(id, forKey: SpeechLanguage.defaultsKey) } else {
            UserDefaults.standard.removeObject(forKey: SpeechLanguage.defaultsKey)
        }
        // The new language's speech model gets ready in the background, also when the microphone is off now.
        voice?.prepare()
        perform(draft.languageChanged())
    }

    func loadSpeechLanguages() {
        guard speechLanguages.yours.isEmpty, speechLanguages.others.isEmpty else { return }
        Task { speechLanguages = SpeechLanguage.menu(supported: await SpeechSupport.supported(), system: Locale.preferredLanguages) }
    }

    @ObservationIgnored private var voiceGeneration = 0

    private func startVoice() {
        guard let voice else { draft.voiceUnavailable(.speechUnavailable); return }
        voiceGeneration += 1
        let generation = voiceGeneration
        voice.start { [weak self] event in
            guard let self, self.voiceGeneration == generation else { return }
            self.heard(event)
        }
    }

    private func heard(_ event: VoiceEvent) {
        switch event {
        case .started(let language):
            listeningIn = language
            draft.voiceStarted()
        case .unavailable(let hint):
            voiceLevel = 0
            draft.voiceUnavailable(hint)
        case .heard(let words, let final): draft.heard(words, final: final)
        case .level(let level): voiceLevel = draft.voice == .listening ? level : 0
        case .silence(let noSpeech): perform(draft.finishVoice(noSpeech: noSpeech))
        case .finished:
            voiceLevel = 0
            perform(draft.voiceFinished())
        }
    }

    private func upload(_ id: Int, _ file: URL) {
        guard let actions = store.actions else { draft.uploadFailed(id, reason: Self.notConnected); announce(IslandPresentation.notSent(Self.notConnected)); PromiseDrops.discard(file); return }
        Task {
            do { draft.uploaded(id, as: try await actions.upload(file: file)) } catch {
                draft.uploadFailed(id, reason: Self.describe(error))
                announce(IslandPresentation.notSent(Self.describe(error)))
            }
            // A copy nodch received from Mail or Photos is not needed once it is on Nod (or failed to get there).
            PromiseDrops.discard(file)
        }
    }

    /// Arrow keys only move the highlight, and only while the field is empty. Return acts like a click on the
    /// highlighted choice.
    func questionKey(_ key: UInt16) -> Bool {
        guard let question = asking?.question, !draft.sending, !dismissing else { return false }
        if key == 125 || key == 126 {
            guard IslandPresentation.arrowsMoveChoices(field: draft.display, choices: question.choices.count) else { return false }
            highlightedChoice = IslandPresentation.nextChoice(highlightedChoice, choices: question.choices.map(\.id), down: key == 125)
            return true
        }
        guard key == 36 || key == 76, let id = highlightedChoice,
              let choice = question.choices.first(where: { $0.id == id }) else { return false }
        pick(choice)
        return true
    }

    /// A choice on Nod's question. On a single-choice question the click is the answer; otherwise it ticks the choice.
    func pick(_ choice: NodQuestion.Choice) {
        guard let asked = asking, let question = asked.question, !draft.sending, !dismissing else { return }
        actionError = nil
        // A card that just appeared by itself ignores clicks for a moment, like an approval.
        guard IslandPresentation.acceptsAnswer(shownFor: Date().timeIntervalSince(approvalShownAt)) else { return }
        guard question.multiple else { answer(asked, choices: [choice], withWords: false); return }
        if picked.contains(choice.id) { picked.remove(choice.id) } else { picked.insert(choice.id) }
    }

    /// Sends the ticked choices of a multiple-choice question, with the words in the field if there are any.
    func sendPicks() {
        guard let asked = asking, let question = asked.question, !picked.isEmpty, !draft.sending, !dismissing else { return }
        actionError = nil
        // The same guard as a single choice: a card that just (re)appeared ignores Send for a moment.
        guard IslandPresentation.acceptsAnswer(shownFor: Date().timeIntervalSince(approvalShownAt)) else { return }
        answer(asked, choices: question.choices.filter { picked.contains($0.id) }, withWords: true)
    }

    /// Dismiss on Nod's open question: one explicit click cancels it in Nod, once, never retried. Escape never comes
    /// here; it only folds the card away. Words or files in the field stay, and then the card stays open for them.
    func dismissQuestion() {
        guard let asked = asking, asked.question != nil, !draft.sending, !dismissing else { return }
        // A card that just appeared by itself ignores clicks for a moment, like the choices.
        guard IslandPresentation.acceptsAnswer(shownFor: Date().timeIntervalSince(approvalShownAt)) else { return }
        guard let actions = store.actions else {
            actionError = Self.notConnected
            announce(IslandPresentation.notSent(Self.notConnected))
            return
        }
        dismissing = true
        actionError = nil
        submittedTo = nil
        perform(draft.closed())
        Task {
            do {
                try await actions.dismiss(question: asked)
                // A question that arrived meanwhile keeps its own ticks, highlight and card.
                if asking == nil || asking?.id == asked.id {
                    picked = []
                    highlightedChoice = nil
                    if !draft.discardsOnEscape { onCollapse() }
                }
            } catch {
                let message = "Couldn’t dismiss: " + Self.describe(error)
                actionError = message
                announce(IslandPresentation.notSent(message))
            }
            dismissing = false
        }
    }

    /// One answer to Nod's question, from one click, through the draft's send lifecycle: nothing else goes out while it
    /// is on its way, a failure shows under the field, and only the words that went with it are cleared.
    private func answer(_ asked: NodAnswer, choices: [NodQuestion.Choice], withWords: Bool) {
        guard let effects = draft.answerChoice() else { return }
        perform(effects)
        let token = draft.sendToken
        let text = withWords ? draft.display.trimmingCharacters(in: .whitespacesAndNewlines) : ""
        guard let actions = store.actions else { draft.sendFailed(Self.notConnected, token: token); announce(IslandPresentation.notSent(Self.notConnected)); return }
        Task {
            do {
                try await actions.answer(question: asked, choices: choices, text: text)
                finishSend(token: token, questionID: asked.id, keepingText: text.isEmpty)
            } catch {
                failSend(error, token: token, questionID: asked.id)
            }
        }
    }

    private func send(_ prompt: String, _ attachments: [NodAttachment], target: PromptTarget) {
        guard let actions = store.actions else { draft.sendFailed(Self.notConnected); announce(IslandPresentation.notSent(Self.notConnected)); return }
        let token = draft.sendToken
        let intended = submittedTo
        submittedTo = nil
        // Return was meant for what the card showed then. A question that changed, appeared or went while the words
        // were finalized, or another Nod, calls the send off; the words and files stay for the person to check.
        let changed = intended !== actions ? IslandPresentation.serverChanged
            : target != .current(question: asking?.id, files: attachments) ? IslandPresentation.targetChanged : nil
        if let changed {
            draft.sendFailed(changed, token: token)
            announce(IslandPresentation.notSent(changed))
            if isOpen, showsPromptCard { focusToken += 1 }
            return
        }
        // Words typed under Nod's open question answer it, as Nod's own composer does; files go out as a new message.
        let asked = attachments.isEmpty ? asking : nil
        let choices = asked?.question.map { question in question.choices.filter { picked.contains($0.id) } } ?? []
        Task {
            do {
                if let asked {
                    try await actions.answer(question: asked, choices: asked.question?.multiple == true ? choices : [], text: prompt)
                } else {
                    try await actions.send(prompt: prompt, attachments: attachments)
                }
                finishSend(token: token, questionID: asked?.id)
            } catch {
                failSend(error, token: token, questionID: asked?.id)
            }
        }
    }

    /// A later question can arrive before Nod acknowledges this send. Complete the old draft without closing it.
    private func finishSend(token: Int, questionID: String?, keepingText: Bool = false) {
        guard draft.sending, draft.sendToken == token else { return }
        if let questionID, asking?.id == questionID { picked = [] }
        // An answer never carries files: chips dropped beside it (uploading, ready or failed) stay for a later message.
        let keepingFiles = !keepingText && questionID != nil && !draft.attachments.isEmpty
        if keepingText { draft.answeredKeepingText(token: token) }
        else if keepingFiles { draft.answeredKeepingFiles(token: token) }
        else { _ = draft.sent(token: token) }
        if let current = asking, current.id != questionID {
            if isOpen { focusToken += 1 }
        } else if !keepingText && !keepingFiles {
            onSent()
        } else if isOpen, showsPrompt {
            focusToken += 1
        }
    }

    private func failSend(_ error: Error, token: Int, questionID: String?) {
        guard draft.sending, draft.sendToken == token else { return }
        let newQuestion = asking.map { $0.id != questionID } ?? false
        let prefix = newQuestion ? (questionID == nil ? "Couldn’t send the previous message: " : "Couldn’t send the previous answer: ") : ""
        draft.sendFailed(prefix + Self.describe(error), token: token)
        announce(IslandPresentation.notSent(prefix + Self.describe(error)))
        if isOpen, showsPrompt { focusToken += 1 }
    }

    /// The prompt offers Start at login: not registered, never offered, and Nod is reachable.
    var offersLogin: Bool {
        IslandPresentation.offersLogin(notRegistered: commands.loginStatus == .notRegistered, offeredBefore: loginOffered,
                                       connected: tone != .offline)
    }

    /// "Turn on" in the login offer: one explicit click. A refusal, or an approval macOS still wants, opens Settings
    /// to explain it, like the right-click menu does.
    func turnOnLogin() {
        answerLoginOffer()
        if commands.setStartsAtLogin(true) != nil || commands.loginStatus == .requiresApproval { commands.openSettings() }
    }

    /// "Not now" in the login offer: remembered, nothing registered.
    func answerLoginOffer() {
        loginOffered = true
        defaults.set(true, forKey: IslandPresentation.loginOfferedKey)
    }

    /// The page of Nod the card on show belongs to (`IslandPresentation.openPage`); nil opens Nod as Settings says.
    var openPage: IslandPresentation.NodPage? {
        IslandPresentation.openPage(store.state, prompt: showsPromptCard, answerShown: shownAnswer != nil)
    }

    /// What the drop tray says about where files go: the session's address, whether it is on this Mac, whether it is up.
    var dropDestination: IslandPresentation.DropDestination {
        IslandPresentation.dropDestination(server: store.server)
    }

    /// "Open Nod" from a button, a link or ⌘Return: the page that fits the card, in the browser at nodch's own server.
    /// Without a connection the card stays and says why.
    func openNod() {
        guard let actions = store.actions else { actionError = Self.notConnected; return }
        actions.openNod(path: openPage?.path)
        onOpenedNod()
    }

    static func describe(_ error: Error) -> String {
        let text = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        return text.isEmpty ? "Something went wrong." : text
    }
}
