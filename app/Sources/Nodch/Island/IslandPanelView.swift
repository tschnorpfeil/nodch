// Adapted from Pippa: app/Sources/Pippa/Views/IslandViews.swift (IslandPanelView, IslandButtonStyle, IslandButtonRow)
import AppKit
import NodchCore
import SwiftUI

/// The open card: at the notch a row beside the housing names the state, and the card grows below it. It shows the
/// quick prompt, or what Nod is doing, waiting for, finished or failed at.
struct IslandPanelView: View {
    var model: IslandModel
    var onHeight: (CGFloat) -> Void = { _ in }
    @FocusState private var promptFocused: Bool

    var body: some View {
        let layout = model.layout
        VStack(spacing: 0) {
            if layout.notch { menuBarRow(layout) }
            VStack(alignment: .leading, spacing: IslandStyle.gap) {
                if !layout.notch { header }
                ZStack(alignment: .topLeading) {
                    if model.dropTray {
                        IslandDropTray(over: model.dropZone == .over, destination: model.dropDestination).transition(.opacity)
                    } else if model.showsPromptCard {
                        IslandPromptCard(model: model, focused: $promptFocused).transition(.opacity)
                    } else {
                        IslandStatusCard(model: model).transition(.opacity)
                    }
                }
                .animation(IslandStyle.fade, value: model.showsPrompt)
                .animation(IslandStyle.fade, value: model.tone)
                .animation(IslandStyle.fade, value: model.dropTray)
            }
            .padding(.horizontal, IslandStyle.padding)
            .padding(.top, layout.notch ? IslandStyle.notchTop : IslandStyle.padding - 2)
            .padding(.bottom, IslandStyle.padding)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onHeight($0) }
        }
        // The tray lights up by itself; any other open card lights up as a whole.
        .overlay {
            if model.dropZone == .over, !model.dropTray, model.dropDestination.uploads { dropHighlight(layout) }
        }
        .animation(IslandStyle.fade, value: model.dropZone)
        .frame(maxHeight: .infinity, alignment: .top)
        .fontDesign(.rounded)
        .environment(\.colorScheme, .dark)
        .onAppear { if model.showsPrompt { promptFocused = true } }
        .onChange(of: model.focusToken) { if model.showsPrompt { promptFocused = true } }
    }

    /// Files over an open card: show the same destination and timing as the drop tray.
    private func dropHighlight(_ layout: IslandModel.Layout) -> some View {
        let shape = RoundedRectangle(cornerRadius: IslandGeometry.cornerRadius - 6, style: .continuous)
        return shape.fill(.black.opacity(0.93))
            .overlay(shape.strokeBorder(IslandStyle.accent.opacity(0.9), lineWidth: 1.5))
            .overlay {
                IslandDropDetails(destination: model.dropDestination)
                    .padding(10)
            }
            // At the notch the ring starts just below the menu bar row, clear of the field.
            .padding(.top, layout.notch ? max(0, layout.rowHeight - 4) : 0)
            .padding(6)
            .allowsHitTesting(false)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel(model.dropDestination.spoken)
    }

    private var heading: String {
        if !model.showsPrompt, model.tone == .working {
            return model.activity.map { IslandPresentation.workingHeading($0.kind) } ?? "Working"
        }
        return model.showsPrompt ? "Ask Nod" : IslandPresentation.heading(model.tone)
    }

    /// Beside the housing: the state on the left, the count or time on the right. A click on it folds the card away.
    private func menuBarRow(_ layout: IslandModel.Layout) -> some View {
        HStack(spacing: 0) {
            // The words when they fit beside the housing, the sign alone when they do not: never a cut word.
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 6) {
                    IslandGlyph(tone: model.tone, size: 13, pulses: false, workKind: model.activity?.kind)
                    Text(heading).font(IslandStyle.line).foregroundStyle(IslandStyle.white(IslandStyle.primary))
                        .fixedSize()
                }
                IslandGlyph(tone: model.tone, size: 13, pulses: false, workKind: model.activity?.kind)
            }
            .padding(.leading, IslandStyle.padding)
            .padding(.trailing, 6)
            .frame(width: max(0, layout.rowLeft), alignment: .leading)
            Spacer(minLength: 0)
            rowTrailing
                .padding(.leading, 6)
                .padding(.trailing, IslandStyle.padding)
                .frame(width: max(0, layout.rowRight), alignment: .trailing)
        }
        .frame(height: layout.rowHeight)
        .contentShape(Rectangle())
        .onTapGesture { model.onCollapse() }
        .contextMenu { IslandAppMenu(commands: model.commands) }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(heading)
        .accessibilityAction(named: "Collapse") { model.onCollapse() }
    }

    @ViewBuilder private var rowTrailing: some View {
        if !model.showsPrompt, let (_, more) = model.approval, more > 0 {
            IslandMoreBadge(more: more)
        } else if !model.showsPrompt, let activity = model.activity {
            HStack(spacing: 6) {
                if !activity.alsoRunning.isEmpty {
                    IslandMoreBadge(more: activity.alsoRunning.count, warm: activity.hasBackgroundOther, running: true)
                }
                IslandElapsed(since: activity.since).font(IslandStyle.line).foregroundStyle(IslandStyle.white(IslandStyle.secondary))
            }
        } else if model.showsPrompt, let hotkey = model.hotkey {
            Text(hotkey).font(Font(IslandMetrics.hintFont as CTFont)).foregroundStyle(IslandStyle.white(IslandStyle.tertiary))
        }
    }

    /// Below the menu bar the card carries its own header.
    private var header: some View {
        HStack(spacing: 8) {
            IslandGlyph(tone: model.tone, size: 14, pulses: false, workKind: model.activity?.kind)
            Text(heading).font(IslandStyle.line).foregroundStyle(IslandStyle.white(IslandStyle.primary))
            Spacer(minLength: 0)
            rowTrailing
            Button { model.onCollapse() } label: {
                Image(systemName: "chevron.up").font(.system(size: 10, weight: .bold))
                    .foregroundStyle(IslandStyle.white(IslandStyle.secondary))
                    .frame(width: 22, height: 22).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Collapse (esc)")
            .accessibilityLabel("Collapse")
        }
        .contextMenu { IslandAppMenu(commands: model.commands) }
    }
}

/// Files dragged toward the closed island: the card grows into one large target, and grows a little more and lights
/// up while they are over it. Dropped, they become chips in the prompt; nothing is sent until Return.
// Adapted from Pippa: app/Sources/Pippa/Views/IslandViews.swift (IslandPanelView.dropTray)
struct IslandDropTray: View {
    var over: Bool
    /// Where the files would go, from the session's address (`IslandModel.dropDestination`).
    var destination: IslandPresentation.DropDestination
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: IslandStyle.wellRadius, style: .continuous)
        // Lit only when files would really go to Nod: a tray that cannot upload does not invite a drop.
        let lit = over && destination.uploads
        VStack(spacing: IslandStyle.buttonGap) {
            Image(systemName: "arrow.down.doc.fill")
                .font(.system(size: 28, weight: .medium))
                .foregroundStyle(lit ? IslandStyle.accent : IslandStyle.white(IslandStyle.secondary))
                .symbolEffect(.bounce, value: reduceMotion ? false : lit)
                .padding(.bottom, 2)
            Text("Drop files for Nod")
                .font(IslandStyle.title).foregroundStyle(IslandStyle.white(IslandStyle.primary))
            IslandDropDetails(destination: destination)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(.vertical, lit ? 30 : 24).padding(.horizontal, IslandStyle.padding)
        .background(shape.fill(lit ? IslandStyle.accent.opacity(0.14) : IslandStyle.white(0.06)))
        .overlay(shape.strokeBorder(lit ? IslandStyle.accent : IslandStyle.white(0.18),
                                    style: StrokeStyle(lineWidth: lit ? 1.5 : 1, dash: lit ? [] : [5, 4])))
        .animation(reduceMotion ? nil : .spring(response: 0.3, dampingFraction: 0.8), value: lit)
        .accessibilityElement(children: .combine)
        .accessibilityLabel(lit ? "Release to attach the files for Nod. " + destination.spoken : destination.spoken)
    }
}

/// The server and timing shown wherever files can be released.
private struct IslandDropDetails: View {
    let destination: IslandPresentation.DropDestination

    var body: some View {
        VStack(spacing: 5) {
            if let line = destination.destination {
                HStack(spacing: 5) {
                    Image(systemName: destination.place == .thisMac ? "laptopcomputer" : "network")
                        .font(.system(size: 11, weight: .semibold)).accessibilityHidden(true)
                    Text(line).lineLimit(1).truncationMode(.middle)
                }
                .font(IslandStyle.small.weight(.semibold)).foregroundStyle(IslandStyle.white(IslandStyle.primary - 0.1))
            }
            Text(destination.note)
                .font(IslandStyle.small).foregroundStyle(IslandStyle.white(IslandStyle.secondary))
                .fixedSize(horizontal: false, vertical: true)
        }
        .multilineTextAlignment(.center)
    }
}

/// The quick prompt: Return sends once, Escape discards. Opened with the shortcut it listens, and the words stream
/// into the field; the first keystroke turns the microphone off and keeps them. Dropped files show as chips under
/// the field. A failed send keeps the text and says why under it. Nod's last answer sits above the field while a
/// follow-up still reads in context, and Nod's open question offers its choices there.
struct IslandPromptCard: View {
    var model: IslandModel
    var focused: FocusState<Bool>.Binding
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let draft = model.draft
        VStack(alignment: .leading, spacing: 10) {
            if let answer = model.shownAnswer {
                IslandAnswer(model: model, answer: answer)
            }
            if model.tone == .needsYou, model.approval != nil {
                // The approval waits while the person types: one click shows its card, the draft stays. The card's
                // buttons wait out the guard again from now.
                Button {
                    // Leaving the prompt turns the microphone off, as closing it does; the words stay.
                    model.perform(model.draft.closed())
                    model.showsPrompt = false
                    model.startAnswerGuard()
                } label: {
                    Text("\(statusLine) — Show").lineLimit(1).truncationMode(.tail)
                        .font(IslandStyle.small.weight(.semibold)).foregroundStyle(IslandStyle.accent)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contentTransition(.identity).transaction { $0.animation = nil }
                .accessibilityLabel(statusLine)
                .accessibilityHint("Shows the approval")
            } else if model.tone != .rest, model.tone != .done, model.asking == nil {
                Text(statusLine).lineLimit(1).truncationMode(.tail)
                .font(IslandStyle.small).foregroundStyle(IslandStyle.white(IslandStyle.secondary))
                // A new line replaces the old one at once: under the card's fade the two showed on top of each other.
                .contentTransition(.identity).transaction { $0.animation = nil }
                .accessibilityElement(children: .combine)
            }
            HStack(alignment: .top, spacing: IslandStyle.buttonGap) {
                field(draft)
                IslandOpenButton(model: model, showsKey: false)
            }
            if !draft.attachments.isEmpty {
                IslandChips(model: model, attachments: draft.attachments)
            }
            voiceStatus(draft)
            if model.offersLogin, !draft.sending { loginOffer }
            footer(draft)
        }
        .animation(IslandStyle.fade, value: draft.error)
        .animation(IslandStyle.fade, value: draft.attachments)
        .animation(IslandStyle.fade, value: draft.voice)
    }

    private func field(_ draft: PromptDraft) -> some View {
        // The transcriber writes `draft` directly; only the person's own edits come through the binding.
        let text = Binding(get: { model.draft.display }, set: { model.typed($0) })
        // While the microphone is on, the words show in `live` on top of the field. The focused field does not
        // reliably take the transcriber's words while it is being edited (it stayed empty mid-sentence), so its own
        // text is hidden then; it keeps the focus, so the first keystroke still takes over (`PromptDraft.takeOver`).
        let live = draft.voice.isActive || draft.voice == .finishing
        return ZStack(alignment: .topLeading) {
            TextField("Ask Nod", text: text,
                      prompt: Text(live ? "" : placeholder(draft)).foregroundStyle(IslandStyle.white(IslandStyle.secondary)),
                      axis: .vertical)
                .lineLimit(1...5)
                .textFieldStyle(.plain)
                .foregroundStyle(live ? Color.clear : IslandStyle.white(IslandStyle.primary))
                .focused(focused)
                .disabled(draft.sending)
                .onSubmit { model.submitPrompt() }
            if live { liveWords(draft) }
        }
            .font(IslandStyle.body)
            .onChange(of: draft.display) {
                if let shown = IslandFieldEditor.show(model.draft.display) { model.draft.fieldShows(shown) }
            }
            .padding(.vertical, 6)
            .padding(.trailing, 50)
            .padding(.horizontal, 10)
            .frame(minHeight: IslandStyle.controlHeight)
            .background(RoundedRectangle(cornerRadius: IslandStyle.wellRadius, style: .continuous).fill(IslandStyle.white(0.1)))
            .overlay(alignment: .topTrailing) {
                HStack(spacing: 2) {
                    IslandMicButton(model: model, voice: draft.voice, level: model.voiceLevel)
                    if draft.sending || draft.voice == .finishing {
                        ProgressView().controlSize(.small).scaleEffect(0.7)
                            .frame(width: 18, height: IslandStyle.controlHeight)
                            .accessibilityHidden(true)
                    } else {
                        // The same path as Return, so the mouse can send too.
                        Button { model.submitPrompt() } label: {
                            Image(systemName: "return").font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(IslandStyle.white(draft.canSend ? IslandStyle.secondary : IslandStyle.disabled))
                                .frame(width: 18, height: IslandStyle.controlHeight)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!draft.canSend)
                        .help("Send (↩)")
                        .accessibilityLabel("Send")
                    }
                }
                .padding(.trailing, 6)
            }
            .accessibilityLabel("Ask Nod")
            .accessibilityHint((draft.voice == .listening ? "Listening. Typing takes over, Return sends, " : "Return sends, ")
                               + (draft.discardsOnEscape ? "Escape discards" : "Escape closes"))
    }

    /// What was heard so far, the words still being recognized dimmed after it, or where the microphone is at.
    private func liveWords(_ draft: PromptDraft) -> some View {
        let (heard, hearing) = draft.live
        var words = AttributedString(heard)
        words.foregroundColor = IslandStyle.white(IslandStyle.primary)
        var pending = AttributedString(hearing)
        pending.foregroundColor = IslandStyle.white(IslandStyle.secondary)
        words.append(pending)
        return Group {
            if draft.display.isEmpty {
                Text(placeholder(draft)).foregroundStyle(IslandStyle.white(IslandStyle.secondary))
            } else {
                // The newest words stay in view: a long dictation loses its start, not its end.
                Text(words).lineLimit(5).truncationMode(.head)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .allowsHitTesting(false)
    }

    private func placeholder(_ draft: PromptDraft) -> String {
        switch draft.voice {
        case .starting: "Getting the microphone ready…"
        case .listening: model.listeningIn.map { "Listening in \(SpeechLanguage.shortName($0))… or type" } ?? "Listening… or type"
        default:
            if !draft.attachments.isEmpty { "Ask about the files…" }
            else if model.asking != nil { "Or answer in your own words…" }
            else if model.shownAnswer != nil { "Follow up…" }
            else { "Ask Nod…" }
        }
    }

    static let microphoneSettings = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Microphone")!

    @ViewBuilder private func voiceStatus(_ draft: PromptDraft) -> some View {
        if case .unavailable(let hint) = draft.voice {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                footnote(hint.text, symbol: "mic.slash")
                if hint == .microphoneDenied {
                    Button { NSWorkspace.shared.open(Self.microphoneSettings) } label: {
                        HStack(spacing: 3) {
                            Text("Open Settings")
                            Image(systemName: "arrow.up.right").font(.system(size: 8, weight: .bold))
                        }
                        .font(IslandStyle.caption.weight(.semibold)).foregroundStyle(IslandStyle.accent)
                        .fixedSize()
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Open Microphone privacy settings")
                }
            }
        } else if draft.voice.isActive || draft.voice == .finishing || draft.voiceReady {
            HStack(spacing: 7) {
                if draft.voice == .listening {
                    HStack(alignment: .center, spacing: 2) {
                        ForEach(0..<5) { index in
                            Capsule().fill(IslandStyle.accent)
                                .frame(width: 3, height: 4 + CGFloat(min(1, max(0, model.voiceLevel * 2 - Float(index) * 0.18))) * 10)
                        }
                    }
                    .frame(width: 23, height: 14)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: model.voiceLevel)
                    .accessibilityHidden(true)
                } else {
                    Image(systemName: draft.voiceReady ? "checkmark.circle.fill" : "mic.fill")
                        .foregroundStyle(IslandStyle.accent)
                }
                Text(draft.voice == .starting ? "Preparing microphone…" :
                     draft.voice == .listening ? "Listening · type to take over" :
                     draft.voice == .finishing ? "Transcribing…" : "Ready to edit")
            }
            .font(IslandStyle.caption).foregroundStyle(IslandStyle.white(IslandStyle.secondary))
            .accessibilityElement(children: .combine)
        }
    }

    /// Shown once under the field: Start at login only turns on with a click on Turn on.
    private var loginOffer: some View {
        HStack(spacing: 10) {
            Text("Start nodch at login?")
                .font(IslandStyle.caption).foregroundStyle(IslandStyle.white(IslandStyle.secondary))
            Button("Turn on") { model.turnOnLogin() }
                .font(IslandStyle.caption.weight(.semibold)).foregroundStyle(IslandStyle.accent)
                .accessibilityHint("Starts nodch when you log in")
            Button("Not now") { model.answerLoginOffer() }
                .font(IslandStyle.caption).foregroundStyle(IslandStyle.white(IslandStyle.secondary))
        }
        .buttonStyle(.plain)
        .accessibilityElement(children: .contain)
    }

    @ViewBuilder private func footer(_ draft: PromptDraft) -> some View {
        if let error = draft.error {
            IslandErrorLine(text: error)
        } else if let notice = draft.notice {
            footnote(notice, symbol: "info.circle")
        } else {
            Text(model.answerCopied ? IslandPresentation.answerCopied
                 : IslandPresentation.promptHints(question: model.asking?.question, discards: draft.discardsOnEscape,
                                                  answer: model.shownAnswer != nil))
                .font(IslandStyle.caption).foregroundStyle(IslandStyle.white(IslandStyle.tertiary))
                .accessibilityHidden(true)
        }
    }

    private func footnote(_ text: String, symbol: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 5) {
            Image(systemName: symbol).font(.system(size: 10, weight: .semibold))
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .font(IslandStyle.caption).foregroundStyle(IslandStyle.white(IslandStyle.secondary))
        .accessibilityElement(children: .combine)
    }

    private var statusLine: String {
        switch model.tone {
        case .offline: "Nod isn’t connected"
        case .needsYou: "Waiting for you: \(model.line)"
        case .working: "Working: \(model.line)"
        default: model.line
        }
    }
}

/// The focused field's editor, from AppKit. SwiftUI may leave it at an older text when the binding changes from
/// outside (the transcriber) while it is being edited; then the next keystroke would edit that older text. `show`
/// puts the draft's text into it, caret at the end. A no-op when the editor already shows it, holds an unfinished
/// input-method composition, or is not the island's. Returns what the editor holds afterwards, nil when unknown.
@MainActor enum IslandFieldEditor {
    static func show(_ text: String) -> String? {
        guard let window = NSApp.keyWindow as? IslandPanel, let editor = window.firstResponder as? NSTextView,
              editor.isFieldEditor, !editor.hasMarkedText() else { return nil }
        if editor.string != text {
            editor.string = text
            editor.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        }
        return editor.string
    }
}

/// Nod's answer in full, as Markdown, scrolling when it is long. On an open question its choices follow: one click
/// answers a single-choice question; on a multiple-choice one the clicks tick choices and Send answers.
struct IslandAnswer: View {
    var model: IslandModel
    let answer: NodAnswer

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let work = answer.work { IslandWorkLabel(work: work) }
            IslandScrollingArea(maxHeight: max(80, min(300, model.layout.maxContent - 190))) {
                IslandMarkdown(text: answer.text)
                    .contextMenu { Button("Copy answer") { model.copyAnswer() } }
            }
            if answer.hasRichCard {
                IslandRichCardLink(title: answer.cardTitle) { model.openNod() }
            }
            if let question = answer.question {
                VStack(alignment: .leading, spacing: 6) {
                    ForEach(question.choices) { choice in choiceButton(choice, multiple: question.multiple) }
                }
                .disabled(model.draft.sending || model.dismissing || model.answerGuarded)
                .opacity(model.answerGuarded ? 0.55 : 1)
                if let error = model.actionError { IslandErrorLine(text: error) }
                if question.multiple {
                    HStack {
                        dismissButton
                        Spacer(minLength: 0)
                        Button { model.sendPicks() } label: {
                            HStack(spacing: 6) {
                                if model.draft.sending { ProgressView().controlSize(.mini) }
                                Text(model.draft.display.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "Send" : "Send with my words")
                            }
                        }
                        .buttonStyle(IslandButtonStyle(prominent: true))
                        .disabled(model.picked.isEmpty || model.draft.sending || model.dismissing || model.answerGuarded)
                        .accessibilityHint("Option-Return, when the field is empty")
                    }
                } else {
                    HStack {
                        Spacer(minLength: 0)
                        dismissButton
                    }
                }
            }
        }
        .id(answer.id)
        .animation(IslandStyle.fade, value: model.actionError)
    }

    /// Cancels the question in Nod with one explicit click. Escape never does this; it only folds the card away.
    private var dismissButton: some View {
        Button { model.dismissQuestion() } label: {
            HStack(spacing: 6) {
                if model.dismissing { ProgressView().controlSize(.mini) }
                Text("Dismiss")
            }
        }
        .buttonStyle(IslandButtonStyle())
        .disabled(model.draft.sending || model.dismissing || model.answerGuarded)
        .help("Dismiss the question in Nod")
        .accessibilityLabel("Dismiss question")
        .accessibilityHint("Cancels this question in Nod")
    }

    private func choiceButton(_ choice: NodQuestion.Choice, multiple: Bool) -> some View {
        let ticked = model.picked.contains(choice.id)
        let highlighted = model.asking?.id == answer.id && model.highlightedChoice == choice.id
        return Button { model.pick(choice) } label: {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                if multiple {
                    Image(systemName: ticked ? "checkmark.square.fill" : "square").font(.system(size: 12, weight: .medium))
                        .foregroundStyle(ticked ? IslandStyle.accent : IslandStyle.white(IslandStyle.secondary))
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(choice.label).font(IslandStyle.body).foregroundStyle(IslandStyle.white(IslandStyle.primary))
                    if let detail = choice.detail, !detail.isEmpty, detail.lowercased() != choice.label.lowercased() {
                        Text(detail).font(IslandStyle.small).foregroundStyle(IslandStyle.white(IslandStyle.secondary))
                    }
                }
                .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
        }
        .buttonStyle(IslandChoiceButtonStyle(ticked: ticked, highlighted: highlighted))
        .accessibilityLabel(choice.label)
        .accessibilityAddTraits(ticked ? .isSelected : [])
    }
}

/// Compact clickable link to open Nod's full rich card (`Message.presentation`).
private struct IslandRichCardLink: View {
    let title: String?
    let action: () -> Void

    private var trimmedTitle: String? {
        guard let title else { return nil }
        let clean = title.trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? nil : clean
    }

    var body: some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: "rectangle.on.rectangle")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(IslandStyle.accent)
                    .accessibilityHidden(true)
                if let cardTitle = trimmedTitle {
                    Text(cardTitle)
                        .font(IslandStyle.small.weight(.medium))
                        .foregroundStyle(IslandStyle.white(IslandStyle.primary))
                        .lineLimit(1)
                        .truncationMode(.tail)
                    Spacer(minLength: 8)
                    HStack(spacing: 3) {
                        Text("Full card in Nod")
                        Image(systemName: "arrow.up.right")
                            .font(.system(size: 8.5, weight: .bold))
                    }
                    .font(IslandStyle.caption.weight(.semibold))
                    .foregroundStyle(IslandStyle.accent)
                    .fixedSize()
                } else {
                    Text("Full card in Nod")
                        .font(IslandStyle.small.weight(.medium))
                        .foregroundStyle(IslandStyle.accent)
                        .fixedSize()
                    Spacer(minLength: 0)
                    Image(systemName: "arrow.up.right")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(IslandStyle.accent.opacity(0.85))
                }
            }
        }
        .buttonStyle(IslandRichCardButtonStyle())
        .help("Open the full card in Nod (⌘↩)")
        .accessibilityLabel(trimmedTitle.map { "\($0). Open full card in Nod" } ?? "Open full card in Nod")
        .accessibilityHint("Command-Return")
    }
}

private struct IslandRichCardButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        IslandRichCardRow(label: configuration.label, isPressed: configuration.isPressed)
    }
}

private struct IslandRichCardRow<Label: View>: View {
    let label: Label
    let isPressed: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Without Xcode there is no SwiftUI macro plugin: `@State` is spelled out.
    private let hoverState = State(initialValue: false)
    private var hovering: Bool { hoverState.wrappedValue }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: IslandStyle.wellRadius - 2, style: .continuous)
        label
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(shape.fill(IslandStyle.white(isPressed ? 0.18 : hovering ? 0.14 : 0.08)))
            .contentShape(shape)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isPressed)
            .onHover { hoverState.wrappedValue = $0 }
    }
}

/// Voice on or off by hand. While it listens a soft ring breathes with the microphone's level.
struct IslandMicButton: View {
    var model: IslandModel
    let voice: VoiceState
    let level: Float
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let listening = voice == .listening
        Button { model.toggleVoice() } label: {
            ZStack {
                Circle().fill(IslandStyle.accent.opacity(listening ? 0.22 : 0))
                    .frame(width: 20, height: 20)
                    .scaleEffect(listening ? 0.8 + CGFloat(level) * 0.45 : 0.6)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: level)
                Image(systemName: symbol).font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(color)
            }
            .frame(width: 26, height: IslandStyle.controlHeight)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(voice == .finishing || model.draft.sending)
        .help(listening || voice == .starting ? "Stop listening  ·  right-click for the language" : "Dictate  ·  right-click for the language")
        .accessibilityLabel(listening || voice == .starting ? "Stop listening" : "Dictate")
        .contextMenu { IslandLanguageMenu(model: model) }
    }

    private var symbol: String {
        switch voice {
        case .listening, .starting, .finishing: "mic.fill"
        case .unavailable: "mic.slash"
        case .off: "mic"
        }
    }

    private var color: Color {
        switch voice {
        case .listening: IslandStyle.accent
        case .starting, .finishing: IslandStyle.white(IslandStyle.secondary)
        case .unavailable: IslandStyle.white(IslandStyle.tertiary)
        case .off: IslandStyle.white(IslandStyle.secondary)
        }
    }
}

/// The dictation language: the system's by default, the person's own languages next, every other one below.
struct IslandLanguageMenu: View {
    var model: IslandModel

    var body: some View {
        let choice = Binding(get: { model.speechChoice }, set: { model.chooseSpeechLanguage($0) })
        let menu = model.speechLanguages
        Picker("Dictation Language", selection: choice) {
            Text(menu.yours.first.map { "Automatic (\(SpeechLanguage.name($0)))" } ?? "Automatic").tag(String?.none)
            ForEach(menu.yours, id: \.self) { Text(SpeechLanguage.name($0)).tag(Optional($0)) }
        }
        .pickerStyle(.inline)
        if !menu.others.isEmpty {
            Menu("Other Languages") {
                Picker("Other Languages", selection: choice) {
                    ForEach(menu.others, id: \.self) { Text(SpeechLanguage.name($0)).tag(Optional($0)) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }
        }
    }
}

/// A small dot that says the microphone is on; it fades slowly in and out, still under Reduce Motion.
struct IslandListeningDot: View {
    let active: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30, paused: reduceMotion || !active)) { context in
            let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1.6) / 1.6
            let opacity = active ? (reduceMotion ? 1 : 0.7 + 0.3 * cos(phase * 2 * .pi)) : 0.4
            Circle().fill(active ? IslandStyle.accent : IslandStyle.white(IslandStyle.secondary))
                .frame(width: 6, height: 6)
                .opacity(opacity)
        }
        .frame(width: 6, height: 6)
    }
}

/// The dropped files under the field: uploading, ready or failed, each with its own ×. A failed one says why.
struct IslandChips: View {
    var model: IslandModel
    let attachments: [PromptAttachment]

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            IslandFlow(spacing: 6) {
                ForEach(attachments) { chip($0) }
            }
            ForEach(attachments.filter { if case .failed = $0.status { true } else { false } }) { attachment in
                if case .failed(let reason) = attachment.status {
                    IslandErrorLine(text: "\(attachment.name): \(reason)")
                }
            }
        }
    }

    private func chip(_ attachment: PromptAttachment) -> some View {
        let failed = if case .failed = attachment.status { true } else { false }
        return HStack(spacing: 5) {
            Group {
                switch attachment.status {
                case .uploading: ProgressView().controlSize(.mini).scaleEffect(0.8)
                case .ready: Image(systemName: "doc.fill").foregroundStyle(IslandStyle.white(IslandStyle.secondary))
                case .failed: Image(systemName: "exclamationmark.circle.fill").foregroundStyle(IslandStyle.bad)
                }
            }
            .font(.system(size: 10, weight: .semibold))
            .frame(width: 12, height: 12)
            Text(attachment.name)
                .font(IslandStyle.caption)
                .foregroundStyle(failed ? IslandStyle.bad : IslandStyle.white(attachment.status == .uploading ? IslandStyle.secondary : IslandStyle.primary))
                .lineLimit(1).truncationMode(.middle)
                .frame(maxWidth: 150, alignment: .leading)
                .fixedSize(horizontal: true, vertical: false)
            Button { model.removeAttachment(attachment.id) } label: {
                Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                    .foregroundStyle(IslandStyle.white(IslandStyle.secondary))
                    .frame(width: 16, height: 16)
                    .background(Circle().fill(IslandStyle.white(0.1)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .disabled(model.draft.sending)
            .help("Remove")
            .accessibilityLabel("Remove \(attachment.name)")
        }
        .padding(.leading, 8).padding(.trailing, 4)
        .frame(height: 24)
        .background(Capsule().fill(failed ? IslandStyle.bad.opacity(0.14) : IslandStyle.white(0.1)))
        .accessibilityElement(children: .contain)
        .accessibilityLabel(accessibility(attachment))
    }

    private func accessibility(_ attachment: PromptAttachment) -> String {
        switch attachment.status {
        case .uploading: "\(attachment.name), uploading"
        case .ready: "\(attachment.name), ready"
        case .failed(let reason): "\(attachment.name), failed: \(reason)"
        }
    }
}

/// Left to right, wrapping onto the next row.
struct IslandFlow: SwiftUI.Layout {
    var spacing: CGFloat = 6

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrange(width: proposal.width ?? .infinity, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, frame) in arrange(width: bounds.width, subviews: subviews).frames.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrange(width: CGFloat, subviews: Subviews) -> (frames: [CGRect], size: CGSize) {
        var frames: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for subview in subviews {
            let size = subview.sizeThatFits(.unspecified)
            if x > 0, x + size.width > width { x = 0; y += row + spacing; row = 0 }
            frames.append(CGRect(origin: CGPoint(x: x, y: y), size: size))
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, x - spacing)
        }
        return (frames, CGSize(width: widest, height: frames.isEmpty ? 0 : y + row))
    }
}

/// What Nod is doing, waiting for, finished or failed at, with the actions that fit.
struct IslandStatusCard: View {
    var model: IslandModel

    var body: some View {
        switch model.tone {
        case .needsYou:
            if let (approval, more) = model.approval {
                IslandApprovalCard(model: model, approval: approval, more: more).id(approval.id)
            }
        case .working:
            working
        case .offline:
            message(title: model.store.connecting ? "Connecting to Nod…" : "Nod isn’t connected", text: offlineReason, prominentOpen: true)
        case .failed:
            message(title: "Nod couldn’t finish", text: model.line, prominentOpen: true)
        case .rest, .done:
            // Shown by the prompt card, with the answer above the field.
            EmptyView()
        }
    }

    private var offlineReason: String? {
        if case .offline(let reason) = model.state { reason } else { nil }
    }

    private var working: some View {
        let activity = model.activity
        let card = activity.map(IslandPresentation.workingCard) ?? (title: "Working…", step: nil)
        let scope = activity?.stopScope ?? .thread
        return VStack(alignment: .leading, spacing: IslandStyle.gap) {
            // The header already says "Scheduled" or "Trigger" with a tinted spinner; only a task needs an eyebrow.
            if let kind = activity?.kind, kind == .task {
                VStack(alignment: .leading, spacing: 4) {
                    kindEyebrow(kind)
                    Text(card.title)
                        .font(IslandStyle.title).foregroundStyle(IslandStyle.white(IslandStyle.primary))
                        .fixedSize(horizontal: false, vertical: true)
                }
            } else {
                Text(card.title)
                    .font(IslandStyle.title).foregroundStyle(IslandStyle.white(IslandStyle.primary))
                    .fixedSize(horizontal: false, vertical: true)
            }
            let site = activity?.site.flatMap { $0.isEmpty ? nil : $0 }
            if card.step != nil || site != nil { VStack(alignment: .leading, spacing: 7) {
                // The header's sign already spins; the step gets a quiet arrow, not a second spinner.
                if let step = card.step {
                    row(text: step) {
                        Image(systemName: "arrow.turn.down.right").font(.system(size: 11, weight: .medium))
                            .foregroundStyle(IslandStyle.white(IslandStyle.secondary))
                    }
                }
                if let site {
                    row(text: site) {
                        Image(systemName: "globe").font(.system(size: 11, weight: .medium))
                            .foregroundStyle(IslandStyle.white(IslandStyle.secondary))
                    }
                }
            } }
            if let recent = activity?.recent, !recent.isEmpty { trail(Array(recent.prefix(4))) }
            if let others = activity?.alsoRunning, !others.isEmpty { alsoRunning(others) }
            if let error = model.actionError { IslandErrorLine(text: error) }
            HStack(spacing: IslandStyle.buttonGap) {
                IslandOpenButton(model: model)
                Spacer(minLength: 0)
                Button { model.stop(scope) } label: {
                    HStack(spacing: 6) {
                        if model.stopping { ProgressView().controlSize(.mini) } else {
                            RoundedRectangle(cornerRadius: 1.5).frame(width: 8, height: 8)
                        }
                        Text(IslandPresentation.stopName(scope, short: true))
                    }
                }
                .buttonStyle(IslandButtonStyle())
                .disabled(model.stopping || activity == nil)
                .help("\(IslandPresentation.stopName(scope)) (⌘.)")
                .accessibilityLabel(IslandPresentation.stopName(scope))
                .accessibilityHint("Command-Period")
            }
        }
    }

    /// What started the work on show, above its title: a scheduled run, a trigger or a task.
    private func kindEyebrow(_ kind: WorkActivity.Kind) -> some View {
        let label = switch kind { case .schedule: "Scheduled"; case .trigger: "Trigger"; case .task, .chat: "Task" }
        return HStack(spacing: 5) {
            Image(systemName: IslandWorkKind.symbol(kind)).font(.system(size: 10, weight: .semibold))
                .accessibilityHidden(true)
            Text(label)
        }
        .font(IslandStyle.caption.weight(.semibold))
        .foregroundStyle(IslandWorkKind.tint(kind))
        .accessibilityElement(children: .combine)
    }

    /// The most other pieces of work the card lists; the rest are only counted.
    private static let alsoRunningLimit = 5

    /// Other work Nod runs at the same time, one quiet row each. Nothing here can be stopped or switched to: the card
    /// stays on the work on show, and Nod's own window has the rest.
    private func alsoRunning(_ others: [WorkActivity.ParallelWork]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Rectangle().fill(IslandStyle.white(0.1)).frame(height: 1)
                .accessibilityHidden(true)
            Text("Also running (\(others.count))")
                .font(IslandStyle.caption.weight(.semibold))
                .foregroundStyle(IslandStyle.white(IslandStyle.tertiary))
                .accessibilityAddTraits(.isHeader)
            ForEach(others.prefix(Self.alsoRunningLimit)) { item in
                let summary = IslandPresentation.parallelSummary(item)
                HStack(spacing: 8) {
                    Image(systemName: IslandWorkKind.symbol(item.kind)).font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(IslandWorkKind.tint(item.kind))
                        .frame(width: 14, height: 14)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(summary.title).font(IslandStyle.small.weight(.medium))
                            .foregroundStyle(IslandStyle.white(IslandStyle.primary - 0.1))
                            .lineLimit(1).truncationMode(.tail)
                        Text(summary.subtitle).font(IslandStyle.caption)
                            .foregroundStyle(IslandStyle.white(IslandStyle.secondary))
                            .lineLimit(1).truncationMode(.tail)
                    }
                    Spacer(minLength: 6)
                    IslandElapsed(since: item.since).font(IslandStyle.caption)
                        .foregroundStyle(IslandStyle.white(IslandStyle.secondary))
                }
                .padding(.horizontal, 9).padding(.vertical, 6)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous).fill(IslandStyle.white(0.06)))
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(summary.title + ", " + summary.subtitle + ", running for "
                                    + IslandPresentation.elapsed(Date().timeIntervalSince(item.since)))
            }
            if others.count > Self.alsoRunningLimit {
                Text("+\(others.count - Self.alsoRunningLimit) more in Nod")
                    .font(IslandStyle.caption).foregroundStyle(IslandStyle.white(IslandStyle.tertiary))
            }
        }
    }

    /// Steps Nod already finished, newest first (as Nod sends them), quieter than the live step above them.
    private func trail(_ steps: [WorkActivity.RecentStep]) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            ForEach(steps) { step in
                let summary = MarkdownPlain.line(step.summary)
                let site = step.site.flatMap { $0.isEmpty ? nil : $0 }
                HStack(alignment: .firstTextBaseline, spacing: 9) {
                    Image(systemName: "checkmark").font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(IslandStyle.white(IslandStyle.tertiary))
                        .frame(width: 14, height: 12).alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 3 }
                    let summaryText = Text(summary).foregroundStyle(IslandStyle.white(IslandStyle.secondary))
                    (site.map {
                        Text("\(summaryText)\(Text(" · \($0)").foregroundStyle(IslandStyle.white(IslandStyle.tertiary)))")
                    } ?? summaryText)
                        .font(IslandStyle.caption)
                        .lineLimit(1).truncationMode(.tail)
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Done: " + summary + (site.map { ", \($0)" } ?? ""))
            }
        }
    }

    private func row<Icon: View>(text: String, @ViewBuilder icon: () -> Icon) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            icon().frame(width: 14, height: 14).alignmentGuide(.firstTextBaseline) { $0[VerticalAlignment.center] + 4 }
            Text(text).font(IslandStyle.small).foregroundStyle(IslandStyle.white(IslandStyle.primary - 0.1))
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func message(title: String, text: String?, prominentOpen: Bool) -> some View {
        VStack(alignment: .leading, spacing: IslandStyle.gap) {
            VStack(alignment: .leading, spacing: 5) {
                Text(title).font(IslandStyle.title).foregroundStyle(IslandStyle.white(IslandStyle.primary))
                if let text, !text.isEmpty {
                    IslandScrollingText(text: text, maxHeight: min(IslandStyle.bodyMaxHeight, model.layout.maxContent - 120), well: false)
                }
            }
            if let error = model.actionError { IslandErrorLine(text: error) }
            HStack(spacing: IslandStyle.buttonGap) {
                Spacer(minLength: 0)
                if model.tone == .offline {
                    Button("Settings…") { model.commands.openSettings() }.buttonStyle(IslandButtonStyle())
                    Button("Retry") { model.commands.reconnect() }.buttonStyle(IslandButtonStyle())
                        .accessibilityHint("Connects to Nod again")
                }
                IslandOpenButton(model: model, prominent: prominentOpen)
            }
        }
    }
}

/// An approval: what Nod wants to do, in full, and the person's decision. Nothing is pre-selected, Return never
/// approves, and Escape only folds the card away.
struct IslandApprovalCard: View {
    var model: IslandModel
    let approval: PendingApproval
    let more: Int

    var body: some View {
        VStack(alignment: .leading, spacing: IslandStyle.gap) {
            IslandScrollingArea(maxHeight: detailsMax) { details }
            if !approval.approvableHere {
                // The preview stays; the one way on is Review in Nod below. Approving a text that was not shown in full
                // is Nod's to offer, so there is no Approve here.
                HStack(alignment: .firstTextBaseline, spacing: 7) {
                    Image(systemName: "scissors").font(.system(size: 11, weight: .semibold)).foregroundStyle(IslandStyle.warn)
                        .accessibilityHidden(true)
                    Text(IslandPresentation.shortenedNotice)
                        .font(IslandStyle.small).foregroundStyle(IslandStyle.white(IslandStyle.secondary + 0.1))
                        .fixedSize(horizontal: false, vertical: true)
                }
                .accessibilityElement(children: .combine)
            }
            if let error = model.actionError { IslandErrorLine(text: error) }
            IslandButtonRow(lead: true) {
                if approval.approvableHere {
                    IslandOpenButton(model: model)
                    decision(declineTitle, approved: false)
                    decision("Approve", approved: true)
                } else {
                    IslandOpenButton(model: model, prominent: true, title: IslandPresentation.reviewInNod)
                    decision(declineTitle, approved: false)
                }
            }
            if more > 0 {
                Text(more == 1 ? "1 more approval waits after this one." : "\(more) more approvals wait after this one.")
                    .font(IslandStyle.caption).foregroundStyle(IslandStyle.white(IslandStyle.tertiary + 0.1))
            }
            Text(IslandPresentation.approvalHints(approvable: approval.approvableHere)).font(IslandStyle.caption)
                .foregroundStyle(IslandStyle.white(IslandStyle.tertiary))
                .accessibilityHidden(true)
        }
        .animation(IslandStyle.fade, value: model.actionError)
        // The click guard runs from when the card is on screen, also after the prompt hid it or it was folded away.
        .onAppear { model.startAnswerGuard() }
        .onChange(of: approval.id) { model.startAnswerGuard() }
    }

    /// Nod's own words for declining, when it sent them.
    private var declineTitle: String {
        approval.declineLabel.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 } ?? "Decline"
    }

    /// Title, question, fields and body scroll together in what the display leaves after the button row and the key
    /// line (26 pt of the reserve), so the decision stays reachable however long Nod's text is.
    private var detailsMax: CGFloat {
        max(120, model.layout.maxContent - 196)
    }

    private var details: some View {
        VStack(alignment: .leading, spacing: IslandStyle.gap) {
            VStack(alignment: .leading, spacing: 4) {
                if let work = approval.work { IslandWorkLabel(work: work).padding(.bottom, 2) }
                if !approval.app.isEmpty {
                    Text(approval.app.uppercased())
                        .font(IslandStyle.caption.weight(.semibold)).tracking(0.6)
                        .foregroundStyle(IslandStyle.accent)
                        .accessibilityLabel("App: \(approval.app)")
                }
                Text(approval.title.isEmpty ? "Nod wants to go ahead" : approval.title)
                    .font(IslandStyle.title).foregroundStyle(IslandStyle.white(IslandStyle.primary))
                    .fixedSize(horizontal: false, vertical: true)
                if let question = approval.question {
                    Text(question).font(IslandStyle.small)
                        .foregroundStyle(IslandStyle.white(IslandStyle.secondary))
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !approval.fields.isEmpty {
                Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 12, verticalSpacing: 6) {
                    ForEach(Array(approval.fields.enumerated()), id: \.offset) { _, field in
                        GridRow {
                            Text(field.label).font(IslandStyle.small)
                                .foregroundStyle(IslandStyle.white(IslandStyle.secondary))
                                .gridColumnAlignment(.leading)
                                .fixedSize()
                            Text(field.value).font(IslandStyle.small.weight(.medium))
                                .foregroundStyle(IslandStyle.white(IslandStyle.primary))
                                .textSelection(.enabled)
                                .fixedSize(horizontal: false, vertical: true)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .accessibilityElement(children: .combine)
                    }
                }
            }
            if let body = approval.body, !body.isEmpty {
                Text(body)
                    .font(IslandStyle.body).foregroundStyle(IslandStyle.white(IslandStyle.primary - 0.05))
                    .lineSpacing(2).textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(10)
                    .background(RoundedRectangle(cornerRadius: IslandStyle.wellRadius - 2, style: .continuous).fill(IslandStyle.white(0.07)))
            }
        }
    }

    private func decision(_ title: String, approved: Bool) -> some View {
        let busy = model.answering
        return Button { model.answer(approved: approved) } label: {
            HStack(spacing: 6) {
                if busy == approved { ProgressView().controlSize(.mini).tint(.white) }
                Text(title)
            }
        }
        .buttonStyle(IslandButtonStyle(prominent: approved))
        // Dimmed while the click guard holds, so an early click is visibly not taken.
        .disabled(busy != nil || model.answerGuarded)
        .accessibilityLabel(approved ? "Approve: \(approval.title)" : "\(declineTitle): \(approval.title)")
        .accessibilityHint(approved ? "Option-Return" : "Option-Delete")
    }
}

/// Content shown in full: up to `maxHeight` as is, taller inside a scroll view that says it scrolls. Never cut.
struct IslandScrollingArea<Content: View>: View {
    let maxHeight: CGFloat
    @ViewBuilder var content: Content
    /// Without Xcode there is no SwiftUI macro plugin: `@State` is spelled out.
    private let heightState = State(initialValue: CGFloat(0))
    private var height: CGFloat { heightState.wrappedValue }

    var body: some View {
        let overflows = height > maxHeight + 0.5
        VStack(alignment: .leading, spacing: 5) {
            ScrollView {
                content
                    .padding(.bottom, overflows ? 8 : 0)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heightState.wrappedValue = $0 }
            }
            .scrollIndicators(overflows ? .visible : .never)
            .frame(height: max(1, min(height, maxHeight)))
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, overflows ? .black.opacity(0.15) : .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: 18)
                }
            }
            if overflows {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.down").font(.system(size: 9, weight: .bold))
                    Text("Scroll for the full text")
                }
                .font(IslandStyle.caption).foregroundStyle(IslandStyle.white(IslandStyle.tertiary + 0.1))
                .accessibilityHidden(true)
            }
        }
    }
}

/// Text that is shown in full: up to `maxHeight` as is, longer inside a scroll view that says it scrolls. Never cut.
struct IslandScrollingText: View {
    let text: String
    let maxHeight: CGFloat
    var well: Bool
    /// Without Xcode there is no SwiftUI macro plugin: `@State` is spelled out.
    private let heightState = State(initialValue: CGFloat(0))
    private var height: CGFloat { heightState.wrappedValue }

    var body: some View {
        let overflows = height > maxHeight + 0.5
        VStack(alignment: .leading, spacing: 5) {
            ScrollView {
                Text(text)
                    .font(well ? IslandStyle.body : IslandStyle.small)
                    .foregroundStyle(IslandStyle.white(well ? IslandStyle.primary - 0.05 : IslandStyle.secondary + 0.15))
                    .lineSpacing(2)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(well ? 10 : 0)
                    .padding(.bottom, overflows ? 8 : 0)
                    .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { heightState.wrappedValue = $0 }
            }
            .scrollIndicators(overflows ? .visible : .never)
            .frame(height: max(1, min(height, maxHeight)))
            .mask {
                VStack(spacing: 0) {
                    Color.black
                    LinearGradient(colors: [.black, overflows ? .black.opacity(0.15) : .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: 18)
                }
            }
            .background {
                if well { RoundedRectangle(cornerRadius: IslandStyle.wellRadius - 2, style: .continuous).fill(IslandStyle.white(0.07)) }
            }
            if overflows {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.down").font(.system(size: 9, weight: .bold))
                    Text("Scroll for the full text")
                }
                .font(IslandStyle.caption).foregroundStyle(IslandStyle.white(IslandStyle.tertiary + 0.1))
                .accessibilityHidden(true)
            }
        }
    }
}

/// The task or scheduled run a message belongs to: one quiet line above it.
struct IslandWorkLabel: View {
    let work: NodWork

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: work.kind == .schedule ? "clock" : "checklist").font(.system(size: 10, weight: .semibold))
            Text(work.title).lineLimit(1).truncationMode(.tail)
        }
        .font(IslandStyle.caption).foregroundStyle(IslandStyle.white(IslandStyle.secondary))
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(work.kind == .schedule ? "Scheduled: \(work.title)" : "Task: \(work.title)")
    }
}

struct IslandErrorLine: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "exclamationmark.circle.fill").font(.system(size: 11)).foregroundStyle(IslandStyle.bad)
            Text(text).font(IslandStyle.small).foregroundStyle(IslandStyle.bad)
                .fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Error: \(text)")
    }
}

/// "Open Nod": everything bigger than the notch happens in Nod's own window.
struct IslandOpenButton: View {
    var model: IslandModel
    var prominent = false
    /// ⌘↩ in the button; off beside the prompt field, whose footer names it instead.
    var showsKey = true
    var title = "Open Nod"

    var body: some View {
        Button { model.openNod() } label: {
            HStack(spacing: 5) {
                Text(title)
                Image(systemName: "arrow.up.right").font(.system(size: 9, weight: .bold)).opacity(0.8)
                // The key in the hint style, inside the button: these rows have room, so the card does not grow.
                if showsKey {
                    Text("⌘↩").font(IslandStyle.caption).foregroundStyle(IslandStyle.white(IslandStyle.tertiary))
                        .accessibilityHidden(true)
                }
            }
        }
        .buttonStyle(IslandButtonStyle(prominent: prominent))
        .help("\(title) (⌘↩)")
        .accessibilityLabel(title)
        .accessibilityHint("Command-Return")
    }
}

/// Capsule buttons that read on black: quiet, or the one primary action with white text on blue.
struct IslandButtonStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        IslandCapsuleButton(label: configuration.label, prominent: prominent, isPressed: configuration.isPressed)
    }
}

// Adapted from Pippa: app/Sources/Pippa/Views/IslandStyles.swift (hover feedback)
/// The capsule itself, with subtle hover feedback while enabled; without motion under Reduce Motion.
private struct IslandCapsuleButton<Label: View>: View {
    let label: Label
    let prominent: Bool
    let isPressed: Bool
    @Environment(\.isEnabled) private var isEnabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Without Xcode there is no SwiftUI macro plugin: `@State` is spelled out.
    private let hoverState = State(initialValue: false)
    private var hovering: Bool { hoverState.wrappedValue && isEnabled }

    private var fill: Color {
        if prominent {
            return isPressed ? IslandStyle.accentFill.opacity(0.8)
                : hovering ? IslandStyle.accentFill.mix(with: .white, by: 0.12) : IslandStyle.accentFill
        }
        return IslandStyle.white(isPressed ? 0.24 : hovering ? 0.19 : 0.14)
    }

    var body: some View {
        label
            .font(IslandStyle.detail)
            .lineLimit(1)
            .foregroundStyle(prominent ? Color.white : IslandStyle.white(IslandStyle.primary))
            .padding(.horizontal, 13)
            .frame(height: IslandStyle.controlHeight)
            .background(Capsule().fill(fill)
                .shadow(color: .black.opacity(prominent && hovering && !isPressed ? 0.35 : 0), radius: 3, y: 1))
            .contentShape(Capsule())
            .opacity(isEnabled ? 1 : 0.55)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: hovering)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: isPressed)
            .onHover { hoverState.wrappedValue = $0 }
            .fixedSize()
    }
}

extension View {
    /// A text field's quiet well on the island, as tall as the buttons beside it.
    func islandWell() -> some View {
        padding(.horizontal, 10)
            .frame(height: IslandStyle.controlHeight)
            .background(RoundedRectangle(cornerRadius: IslandStyle.wellRadius, style: .continuous).fill(IslandStyle.white(0.1)))
    }
}

/// Capsule buttons on the right, 8 pt apart, wrapping onto another row instead of truncating. With `lead`, the first
/// one sits at the left of the same row when everything fits, otherwise on its own row below the others.
struct IslandButtonRow: SwiftUI.Layout {
    var lead = false

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        arrangement(width: proposal.width, subviews: subviews).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (index, frame) in arrangement(width: bounds.width, subviews: subviews).frames.enumerated() {
            subviews[index].place(at: CGPoint(x: bounds.minX + frame.minX, y: bounds.minY + frame.minY), proposal: ProposedViewSize(frame.size))
        }
    }

    private func arrangement(width: CGFloat?, subviews: Subviews) -> (frames: [CGRect], size: CGSize) {
        let gap = IslandStyle.buttonGap
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let oneRow = sizes.map(\.width).reduce(0, +) + gap * CGFloat(max(0, sizes.count - 1))
        let width = width ?? oneRow
        let first = lead ? 1 : 0
        var rows: [[Int]] = [[]]
        var used: CGFloat = 0
        for index in first..<sizes.count {
            let needed = (rows[rows.count - 1].isEmpty ? 0 : gap) + sizes[index].width
            if !rows[rows.count - 1].isEmpty, used + needed > width {
                rows.append([index]); used = sizes[index].width
            } else {
                rows[rows.count - 1].append(index); used += needed
            }
        }
        let leadBeside = lead && rows.count == 1 && oneRow <= width
        if lead && !leadBeside { rows.append([0]) }
        var frames = [CGRect](repeating: .zero, count: sizes.count)
        var y: CGFloat = 0
        for (number, row) in rows.enumerated() where !row.isEmpty {
            let height = (row + (leadBeside && number == 0 ? [0] : [])).map { sizes[$0].height }.max() ?? 0
            if lead && row == [0] && !leadBeside {
                frames[0] = CGRect(origin: CGPoint(x: 0, y: y + (height - sizes[0].height) / 2), size: sizes[0])
            } else {
                var x = width
                for index in row.reversed() {
                    x -= sizes[index].width
                    frames[index] = CGRect(origin: CGPoint(x: x, y: y + (height - sizes[index].height) / 2), size: sizes[index])
                    x -= gap
                }
                if leadBeside && number == 0 {
                    frames[0] = CGRect(origin: CGPoint(x: 0, y: y + (height - sizes[0].height) / 2), size: sizes[0])
                }
            }
            y += height + gap
        }
        return (frames, CGSize(width: width, height: max(0, y - gap)))
    }
}
