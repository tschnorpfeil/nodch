// Adapted from Pippa: app/Sources/Pippa/App/Island.swift
import AppKit
import NodchCore
import Observation

/// Follows `IslandStore.state` and drives the presenter: the wing for each state, the card that opens by itself for an
/// approval (without the keyboard), "done" that goes back to rest, the quick prompt on the shortcut (listening) or a
/// click, files dragged onto the island, and the display the island lives on. The microphone is on only while the
/// card shows the prompt: every way of closing it turns it off.
@MainActor
final class IslandController {
    let model: IslandModel
    let presenter: IslandPresenter
    private var openCause: IslandPresentation.OpenCause?
    private var lastState: IslandState
    /// The app in front when the shortcut was pressed: it gets the keyboard back when the prompt closes.
    private var previousApp: NSRunningApplication?
    private var doneTimer: Task<Void, Never>?
    private var ticker: Timer?
    private var observers: [NSObjectProtocol] = []
    private var dragMonitor: Any?
    /// The drag pasteboard when the button went down: a file drag changes it.
    private var dragStart = 0
    private var dragEnd: Task<Void, Never>?

    init(store: IslandStore, voice: VoiceSource? = MicrophoneVoice()) {
        model = IslandModel(store: store)
        model.voice = voice
        presenter = IslandPresenter(model: model)
        if case .asks = store.state { lastState = .rest } else { lastState = store.state }
    }

    func start() {
        model.loadSpeechLanguages()
        // The speech model is checked and installed now, not on the first ⌥Space. No microphone, no permission prompt.
        model.voice?.prepare()
        model.onCompactClick = { [weak self] in self?.compactClicked() }
        model.onCollapse = { [weak self] in self?.presenter.close() }
        model.onSent = { [weak self] in self?.closePrompt() }
        // Nod comes to the front, so the keyboard goes there, not back to the app before; a draft stays for next
        // time, neither sent nor discarded.
        model.onOpenedNod = { [weak self] in
            self?.previousApp = nil
            self?.presenter.close()
        }
        presenter.view.onHover = { [weak self] inside in
            guard let self, model.hovering != inside else { return }
            model.hovering = inside
            refresh()
        }
        presenter.view.onPanelShown = { [weak self] in
            guard let self else { return }
            // Reopening keeps the SwiftUI card alive, so its onAppear does not run: restart the click guard here.
            // An approval card, or Nod's question with its choices, waits out the guard again on every showing.
            if model.approval != nil && !model.showsPrompt || model.asking?.question != nil { model.startAnswerGuard() }
            guard model.showsPrompt else { return }
            model.focusToken += 1
        }
        presenter.onEscape = { [weak self] in self?.escape() }
        presenter.onQuestionKey = { [weak self] key in self?.model.questionKey(key) ?? false }
        presenter.onCardKey = { [weak self] key, modifier in self?.cardKey(key, modifier) ?? false }
        presenter.closesOnOutsideClick = { [weak self] in
            guard let cause = self?.openCause else { return true }
            return IslandPresentation.closesOnOutsideClick(cause)
        }
        presenter.onClosed = { [weak self] in
            guard let self else { return }
            openCause = nil
            model.isOpen = false
            model.dropTray = false
            if !model.answerReady { model.keptAnswerID = nil }
            model.highlightedChoice = nil
            model.perform(model.draft.closed())
        }
        presenter.view.onDragOver = { [weak self] over in self?.dragOver(over) }
        presenter.view.onDrop = { [weak self] files, actions in self?.dropped(files, for: actions) }
        presenter.onIdle = { [weak self] in self?.refresh() }

        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: NSApplication.didChangeScreenParametersNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                // A display came or went: start again from rest on whichever display has the island now.
                self?.presenter.close(animated: false)
                self?.refresh()
            }
        })
        observers.append(NSWorkspace.shared.notificationCenter.addObserver(forName: NSWorkspace.activeSpaceDidChangeNotification,
                                                                           object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refresh() }
        })

        // Mouse events of other apps need no permission; the drag pasteboard tells a file drag from any other.
        dragMonitor = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]) { [weak self] event in
            let type = event.type
            MainActor.assumeIsolated { self?.followDrag(type) }
        }
        HotkeyCenter.shared.onPress = { [weak self] in self?.hotkeyPressed() }
        showHotkey(HotkeyCenter.shared.apply())
        observe()
        stateChanged()
    }

    /// The hint in the wing and the prompt names the shortcut in effect; none when it is off or taken.
    func showHotkey(_ status: HotkeyStatus) { model.hotkey = status.inEffect?.display }

    private func observe() {
        withObservationTracking {
            _ = model.store.state
            _ = model.store.answer
        } onChange: { [weak self] in
            Task { @MainActor in
                self?.stateChanged()
                self?.observe()
            }
        }
    }

    private func stateChanged() {
        let old = lastState, new = model.store.state
        lastState = new
        if case .done = new {
            if old != new || doneTimer == nil { startDoneTimer() }
        } else {
            doneTimer?.cancel()
            doneTimer = nil
            model.doneExpired = false
        }
        // A card that opened by itself for an approval folds away now: its person is not reading along.
        let arrived = IslandPresentation.answerArrived(from: old, to: new, open: model.isOpen && openCause != .approval,
                                                       answer: model.store.answer)
        if arrived {
            model.answerReady = true
            model.keptAnswerID = model.store.answer?.id
            NSHapticFeedbackManager.defaultPerformer.perform(.levelChange, performanceTime: .now)
        } else if model.answerReady,
                  IslandPresentation.endsAnswerReady(new, answer: model.store.answer, kept: model.keptAnswerID) {
            // New work, a question, an approval, a failure, or a cleared/replaced chat ends "Answer ready".
            // A dropped connection (offline) keeps it while the answer stays: once back, the island says "Answer ready" again.
            model.answerReady = false
        }
        if model.keptAnswerID != nil,
           model.store.answer == nil || model.store.answer?.id != model.keptAnswerID {
            model.keptAnswerID = nil
        }
        if let text = IslandPresentation.announcement(from: old, to: new, answerArrived: arrived, shortcut: model.hotkey) {
            model.announce(text)
        }
        let newQuestion = IslandPresentation.newQuestion(from: old, to: new)
        if IslandPresentation.waitingID(old) != IslandPresentation.waitingID(new) {
            model.actionError = nil; model.startAnswerGuard(); model.picked = []; model.highlightedChoice = nil
        }
        if case .working = new {} else if case .working = old { model.actionError = nil }
        // "Not connected" from Open Nod no longer holds once the connection changed.
        if case .offline = old, old != new { model.actionError = nil }
        // An open card turns into the answer (with the prompt under it) when Nod finishes or asks, so it stays at rest.
        if model.isOpen, model.tone == .done || model.asking != nil { model.showsPrompt = true }
        switch IslandPresentation.reaction(from: old, to: new, open: openCause) {
        case .reveal: open(.approval)
        case .conceal: presenter.close()
        case .none: break
        }
        if newQuestion, model.isOpen {
            // Nod's question takes the keyboard at once, so the person can pick with the arrows or type an answer.
            let front = NSWorkspace.shared.frontmostApplication
            if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier { previousApp = front }
            model.showsPrompt = true
            presenter.open(key: true)
            model.focusToken += 1
        }
        refresh()
    }

    /// "Done" shows for a moment, then the island reads it as rest.
    private func startDoneTimer() {
        doneTimer?.cancel()
        model.doneExpired = false
        doneTimer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(IslandPresentation.doneDuration))
            guard !Task.isCancelled, let self else { return }
            model.doneExpired = true
            refresh()
        }
    }

    func refresh() {
        // A card on a state with nothing to show folds away (done went back to rest).
        if model.isOpen, !model.showsPrompt, !model.dropTray, model.tone == .rest { presenter.close() }
        if presenter.isIdle, !model.isOpen, let placement = Self.placement(), placement != presenter.placement {
            presenter.place(placement, compact: Self.compact(model, placement))
        }
        guard presenter.placement != nil else { return }
        refreshElapsed()
        // The elapsed time grows a digit now and then: measure again every second while Nod works.
        if model.tone == .working {
            if ticker == nil {
                ticker = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in
                    MainActor.assumeIsolated { self?.refreshElapsed() }
                }
            }
        } else {
            ticker?.invalidate()
            ticker = nil
        }
    }

    /// Re-measures the compact wing on the current display without querying `NSScreen.screens`.
    private func refreshElapsed() {
        guard let placement = presenter.placement else { return }
        let compact = Self.compact(model, placement)
        Self.apply(compact, to: model, placement: placement)
        presenter.setCompact(compact)
    }

    /// The wing's two sides for the current state, or nil for rest.
    static func compact(_ model: IslandModel, _ placement: IslandPlacement, now: Date = Date()) -> (leading: CGFloat, trailing: CGFloat)? {
        guard let wing = model.wing(notch: placement.isNotch) else { return nil }
        let elapsed = model.activity.map { now.timeIntervalSince($0.since) }
        let drop = model.isOpen ? IslandDropZone.none : model.dropZone
        let showsWorkKind = IslandCompactView.showsWorkKind(tone: model.tone, kind: model.activity?.kind, drop: drop, wing: wing)
        return IslandMetrics.wing(wing, line: model.wingLine, elapsed: elapsed, took: IslandPresentation.took(model.state),
                                  hint: model.hotkey ?? "", notch: placement.isNotch, showsWorkKind: showsWorkKind)
    }

    /// The content the wing shows and its sides after the geometry clamped them. A wing going back to rest keeps its
    /// last content, so its words fade with the shape instead of vanishing first.
    static func apply(_ compact: (leading: CGFloat, trailing: CGFloat)?, to model: IslandModel, placement: IslandPlacement) {
        guard let compact, let wing = model.wing(notch: placement.isNotch) else { return }
        let drop = model.isOpen ? IslandDropZone.none : model.dropZone
        let activity = model.activity
        let shown = IslandModel.Shown(tone: model.tone, wing: wing, line: model.wingLine, since: activity?.since,
                                     stopScope: activity?.stopScope, took: IslandPresentation.took(model.state), drop: drop,
                                     workKind: activity?.kind)
        if shown != model.shown { model.shown = shown }
        let rect = IslandGeometry.compact(placement, leading: compact.leading, trailing: compact.trailing)
        var layout = model.layout
        switch placement {
        case .notch(let housing, _):
            layout.leading = max(0, housing.minX - rect.minX)
            layout.trailing = max(0, rect.maxX - housing.maxX)
        case .menuBar:
            layout.trailing = compact.trailing
            layout.leading = max(0, rect.width - compact.trailing)
        }
        if layout != model.layout { model.layout = layout }
    }

    /// On the display under the pointer: at its notch when it has one, otherwise below its menu bar.
    static func placement() -> IslandPlacement? {
        let screens = NSScreen.screens
        let main = NSScreen.main.flatMap { main in screens.firstIndex { $0 == main } } ?? (screens.isEmpty ? nil : 0)
        guard let index = IslandGeometry.screenIndex(frames: screens.map(\.frame), pointer: NSEvent.mouseLocation, fallback: main)
        else { return nil }
        let screen = screens[index]
        if let housing = IslandGeometry.housing(screen: screen.frame, leftArea: screen.auxiliaryTopLeftArea,
                                                rightArea: screen.auxiliaryTopRightArea, topInset: screen.safeAreaInsets.top) {
            return .notch(housing: housing, screen: screen.frame)
        }
        return IslandGeometry.placement(screen: screen.frame, visible: screen.visibleFrame, leftArea: nil, rightArea: nil, topInset: 0)
    }

    // MARK: Actions

    private func open(_ cause: IslandPresentation.OpenCause) {
        if !model.isOpen, presenter.isIdle, let placement = Self.placement(), placement != presenter.placement {
            presenter.place(placement, compact: Self.compact(model, placement))
        }
        guard presenter.placement != nil else { return }
        model.dropTray = cause == .dropTray
        switch cause {
        case .hotkey where !IslandPresentation.hotkeyOpensPrompt(model.tone):
            model.showsPrompt = false
        case .hotkey, .drop:
            model.showsPrompt = true
            model.perform(model.draft.open(cause == .hotkey ? .hotkey : .drop))
        case .click:
            // At rest, right after an answer, on Nod's question and after a failure the card is the prompt.
            model.showsPrompt = IslandPresentation.clickOpensPrompt(model.tone, asking: model.asking != nil)
            if model.showsPrompt { model.perform(model.draft.open(.click)) }
        case .approval:
            // The person may be typing in the prompt they opened: the approval waits in the wing for them.
            if model.isOpen, model.showsPrompt { return }
            // Nod's question is answered in the prompt card; an approval has its own card.
            model.showsPrompt = model.asking != nil
        case .dropTray:
            // Files on their way: the card is one large target until they land (then it turns into the prompt).
            model.showsPrompt = false
        }
        openCause = cause
        model.isOpen = true
        // Opened, so read: the island stops saying "Answer ready". The drop tray shows no answer, so nothing is read.
        if cause != .dropTray { model.answerReady = false }
        presenter.open(key: IslandPresentation.takesKey(cause))
        if IslandPresentation.takesKey(cause), model.showsPrompt { model.focusToken += 1 }
        refresh()
    }

    private func compactClicked() {
        if model.isOpen { presenter.close(); return }
        open(.click)
    }

    private func hotkeyPressed() {
        let action = IslandPresentation.hotkey(open: model.isOpen, prompt: model.showsPrompt, key: presenter.panel.isKeyWindow,
                                               approvalCard: model.showsApprovalCard, offline: model.tone == .offline)
        // Closing turns the microphone off (`PromptDraft.closed`) and keeps the draft.
        if action == .hide { closePrompt(); return }
        // The approval card keeps showing; its keys work now. The click guard keeps running from when it appeared.
        if action == .takeKey { presenter.open(key: true); return }
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier { previousApp = front }
        if action == .prompt {
            model.showsPrompt = true
            model.perform(model.draft.open(.hotkey))
            openCause = .hotkey
            presenter.open(key: true)
            model.focusToken += 1
        } else {
            open(.hotkey)
        }
    }

    /// ⌘Return, ⌥Return, ⌥⌫ or ⌘. on the card that has the keyboard: the same as a click on its button.
    private func cardKey(_ key: IslandPresentation.CardKey, _ modifier: IslandPresentation.KeyModifier) -> Bool {
        guard model.isOpen, let action = IslandPresentation.keyAction(key, modifier, offers: model.cardOffers) else { return false }
        switch action {
        case .approve: model.answer(approved: true)
        case .decline: model.answer(approved: false)
        case .stop:
            if let scope = model.shown.stopScope { model.stop(scope) }
        case .sendPicks: model.sendPicks()
        case .copyAnswer: model.copyAnswer()
        case .openNod: model.openNod()
        }
        return true
    }

    /// Escape: the prompt is discarded and the keyboard goes back; any other card only folds away.
    private func escape() {
        if model.showsPrompt {
            model.perform(model.draft.escape())
            closePrompt()
        } else {
            presenter.close()
        }
    }

    private func closePrompt() {
        presenter.close()
        if let app = previousApp, !app.isTerminated { app.activate() }
        previousApp = nil
    }

    // MARK: Drops

    /// A file drag in another app: near the top of the island's display the closed island grows into a drop tray.
    private func followDrag(_ type: NSEvent.EventType) {
        switch type {
        case .leftMouseDown:
            dragStart = NSPasteboard(name: .drag).changeCount
        case .leftMouseUp where model.dropZone != .none:
            // The drop reaches the island after this event: a zone that got nothing goes away once it would have.
            dragEnd?.cancel()
            dragEnd = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(600))
                guard !Task.isCancelled, let self, NSEvent.pressedMouseButtons & 1 == 0 else { return }
                setDropZone(.none)
            }
        case .leftMouseDragged:
            guard !model.isOpen || openCause == .dropTray, model.dropZone != .over else { return }
            let board = NSPasteboard(name: .drag)
            guard board.changeCount != dragStart, DropReader.carriesFiles(board) else { return }
            if model.dropZone == .none, !model.isOpen, presenter.isIdle, let placement = Self.placement(), placement != presenter.placement {
                presenter.place(placement, compact: Self.compact(model, placement))
            }
            guard let placement = presenter.placement else { return }
            let pointer = NSEvent.mouseLocation
            // The open tray reaches further down than the zone that opened it: it stays while the pointer is close to
            // it, so its edge does not fold it away under the pointer.
            let near = IslandDropZone.isNear(pointer: pointer, placement: placement, screens: NSScreen.screens.map(\.frame))
                || openCause == .dropTray && IslandDropZone.keepsTray(pointer: pointer, tray: presenter.panel.frame)
            setDropZone(near ? .near : .none)
        default:
            break
        }
    }

    private func dragOver(_ over: Bool) {
        if over { setDropZone(.over) } else if model.dropZone == .over { setDropZone(.near) }
    }

    /// The zone, and with it the tray: it opens when files come near the closed island and folds away when they
    /// leave. A card the person or an approval opened stays as it is and takes the files where it is.
    private func setDropZone(_ zone: IslandDropZone) {
        guard model.dropZone != zone else { return }
        model.dropZone = zone
        if zone != .none, !model.isOpen {
            open(.dropTray)
        } else if zone == .none, openCause == .dropTray {
            presenter.close()
        }
        // During a drag the island gets no mouse-exited event: the files went elsewhere, so the pointer did too.
        if zone == .none { model.hovering = false }
        refresh()
    }

    /// Files dropped on the island: the prompt opens with the keyboard (and the microphone as it was), one chip per
    /// file, each uploading at once. Nothing is sent until Return.
    private func dropped(_ files: [DroppedFile], for actions: NodActions?) {
        dragEnd?.cancel()
        // The tray the files landed on turns into the prompt instead of folding away first.
        let fromTray = openCause == .dropTray
        if fromTray {
            openCause = .drop
            model.dropTray = false
        }
        setDropZone(.none)
        // An empty drop still opens the prompt: its notice says nothing arrived, instead of the drop vanishing.
        let front = NSWorkspace.shared.frontmostApplication
        if front?.processIdentifier != ProcessInfo.processInfo.processIdentifier { previousApp = front }
        if model.isOpen {
            if !model.showsPrompt || fromTray {
                model.showsPrompt = true
                model.perform(model.draft.open(.drop))
            }
            openCause = .drop
            presenter.open(key: true)
            model.focusToken += 1
        } else {
            open(.drop)
        }
        model.dropped(files, for: actions)
        refresh()
    }
}
