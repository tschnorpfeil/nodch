import Foundation
import NodchCore

/// Made-up states for `--demo` and `--snapshot`. Nothing here comes from or goes to a real Nod.
enum IslandSamples {
    static func working(step: String? = "Reading the latest invoices", site: String? = "mail.google.com",
                        title: String? = "Prepare the November expense report", seconds: TimeInterval = 42,
                        taskID: String? = nil) -> IslandState {
        .working(WorkActivity(title: title, step: step, site: site, since: Date().addingTimeInterval(-seconds), doing: .tool,
                              taskID: taskID))
    }
    /// A scheduled run with the steps Nod already finished under the live one.
    static let workingRecent = IslandState.working(WorkActivity(
        title: "Morning inbox triage", step: "Drafting a reply to the landlord", site: "mail.google.com",
        since: Date().addingTimeInterval(-96), doing: .tool, taskID: taskID, scheduleID: "demo-schedule-1",
        recent: [
            .init(id: "r1", summary: "Summarised the thread from the property manager"),
            .init(id: "r2", summary: "Flagged the electricity bill as due on Monday"),
            .init(id: "r3", summary: "Checked the calendar for a free slot next week to move the dentist appointment", site: "calendar.google.com"),
            .init(id: "r4", summary: "Archived **7** newsletters"),
            .init(id: "r5", summary: "Read **12** unread emails", site: "mail.google.com"),
        ]))

    /// Other work Nod runs at the same time: a task, a scheduled run and a background trigger.
    static let parallelOthers: [WorkActivity.ParallelWork] = [
        .init(id: "p1", kind: .task, title: "Watch flight prices to Lisbon", step: "Checking **TAP** fares", site: nil,
              since: Date().addingTimeInterval(-310), doing: .tool),
        .init(id: "p2", kind: .schedule, title: "Morning inbox triage", step: nil, site: "mail.google.com",
              since: Date().addingTimeInterval(-75), doing: .model),
        .init(id: "p3", kind: .trigger, title: nil, step: "Filing the new invoice from Stadtwerke", site: "drive.google.com",
              since: Date().addingTimeInterval(-12), doing: .tool),
    ]
    /// The person's own turn with three other pieces of work beside it.
    static let workingParallel = IslandState.working(WorkActivity(
        title: "Prepare the November expense report", step: "Reading the latest invoices", site: "mail.google.com",
        since: Date().addingTimeInterval(-42), doing: .tool, alsoRunning: parallelOthers))
    /// A scheduled run on show, with a task beside it.
    static let workingCron = IslandState.working(WorkActivity(
        title: "Morning inbox triage", step: "Archiving newsletters", site: "mail.google.com",
        since: Date().addingTimeInterval(-75), doing: .tool, taskID: taskID, scheduleID: "demo-schedule-1",
        alsoRunning: [parallelOthers[0]]))
    /// A background trigger on show, alone.
    static let workingTrigger = IslandState.working(WorkActivity(
        title: "New invoice arrived", step: "Filing the invoice from Stadtwerke", site: "drive.google.com",
        since: Date().addingTimeInterval(-12), doing: .tool, kind: .trigger))

    /// Made-up servers for the drop tray: on this Mac, and another machine.
    static let localServer = URL(string: "http://localhost:4310")!
    static let remoteServer = URL(string: "https://nod.example.com")!

    /// A made-up task id: Stop on this activity stops only that task.
    static let taskID = "00000000-0000-4000-8000-00000000d0c1"

    static let email = PendingApproval(
        id: "demo-approval-1", messageID: "demo-message-1", title: "Send this email?", app: "Gmail",
        fields: [.init(label: "To", value: "finance@example.com"),
                 .init(label: "Subject", value: "November expense report")],
        body: """
        Hi team,

        attached is the expense report for November. Totals: 1,284.50 EUR across 14 receipts. \
        Two receipts are still missing; I'll send them by Friday.

        Thanks!
        """,
        bodyCut: false,
        question: "I drafted the November expense report. Send it to finance now?")

    /// Asked by a scheduled run, with Nod's own words for declining.
    static let scheduledPost = PendingApproval(
        id: "demo-approval-5", messageID: "demo-message-5", title: "Post the weekly status to #team?", app: "Slack",
        fields: [.init(label: "Channel", value: "#team"), .init(label: "As", value: "you")],
        body: "Weekly status: the release candidate is green, docs are merged, and the FAQ is in review.",
        bodyCut: false, question: "The weekly status is ready. Post it now?",
        declineLabel: "Skip this week", work: NodWork(kind: .schedule, title: "Friday status update"))

    /// Many long fields and a long question on top of a long body: the decision row must stay reachable.
    static let tall = PendingApproval(
        id: "demo-approval-4", messageID: "demo-message-4", title: "Send this invitation to the whole launch group?", app: "Gmail",
        fields: (1...12).map { .init(label: "To \($0)", value: "launch-team-member-\($0)@a-long-company-domain.example.com") },
        body: longPost.body, bodyCut: false,
        question: String(repeating: "Nod prepared the invitation with every attendee from the planning sheet. ", count: 4) + "Send it now?")

    static let longPost = PendingApproval(
        id: "demo-approval-2", messageID: "demo-message-2", title: "Publish this post to the team channel?", app: "Slack",
        fields: [.init(label: "Channel", value: "#launch-coordination"),
                 .init(label: "As", value: "you")],
        body: (1...9).map { n in
            "\(n). " + [
                "The release candidate passed the full regression suite on all three platforms overnight.",
                "Docs for the new connectors are merged; screenshots still need a refresh before Thursday.",
                "Support asked for a short FAQ on the pricing change, especially for annual plans.",
                "The migration script was tested against a copy of the largest workspace and finished in 11 minutes.",
                "Marketing wants the announcement at 16:00 CET so it lands before the US morning.",
                "We keep the old endpoint for 90 days and log every call so we can reach out to remaining users.",
                "On-call for launch week is Priya, then Jonas; escalation goes to the platform channel.",
                "Rollback plan: flip the feature flag, then redeploy the previous image if errors stay above 1 %.",
                "Thanks everyone. This one was a team effort from the first design doc to the last bug bash.",
            ][n - 1]
        }.joined(separator: "\n\n"),
        bodyCut: false)

    static let cutNote = PendingApproval(
        id: "demo-approval-3", messageID: "demo-message-3", title: "Create this calendar event?", app: "Google Calendar",
        fields: [.init(label: "When", value: "Tue, 17 Nov, 10:00 – 10:45"),
                 .init(label: "Guests", value: "ana@example.com, ben@example.com, chris@example.com")],
        body: "Agenda: review Q4 numbers, agree on the hiring plan, and decide which of the three vendor offers we take forward. "
            + "Please read the attached one-pager before the call; it covers the cost comparison and the",
        bodyCut: true)

    // Quick prompts, built through the same steps the app takes.

    static var failedSend: PromptDraft {
        var draft = PromptDraft(text: "Summarise my unread mail from today")
        _ = draft.submit()
        draft.sendFailed("Nod didn’t accept the message: the server answered 503.")
        return draft
    }

    /// Opened with the shortcut: some words final, the latest still being recognized.
    static var listening: PromptDraft {
        var draft = PromptDraft()
        _ = draft.open(.hotkey)
        draft.voiceStarted()
        draft.heard("Please summarize my unread email", final: true)
        draft.heard("from today and flag anything urgent", final: false)
        return draft
    }

    static var voiceStarting: PromptDraft {
        var draft = PromptDraft()
        _ = draft.open(.hotkey)
        return draft
    }

    static var voiceFinishing: PromptDraft {
        var draft = listening
        _ = draft.finishVoice()
        return draft
    }

    static var voiceReady: PromptDraft {
        var draft = voiceFinishing
        _ = draft.voiceFinished()
        return draft
    }

    static var voiceNoSpeech: PromptDraft {
        var draft = voiceStarting
        _ = draft.finishVoice(noSpeech: true)
        _ = draft.voiceFinished()
        return draft
    }

    static var voiceDenied: PromptDraft {
        var draft = PromptDraft()
        _ = draft.open(.hotkey)
        draft.voiceUnavailable(.microphoneDenied)
        return draft
    }

    /// Three dropped files: one uploaded, one still uploading, one refused.
    static var attachments: PromptDraft {
        var draft = PromptDraft(text: "What do these say about Q4?")
        let folder = URL(fileURLWithPath: "/Users/demo/Documents", isDirectory: true)
        _ = draft.drop(["Q4 report.pdf", "receipts-november.zip", "Board deck final v7 (copy).key"].map {
            DroppedFile(url: folder.appendingPathComponent($0), isDirectory: false)
        })
        draft.uploaded(1, as: NodAttachment(id: "demo-upload-1", name: "Q4 report.pdf", mimeType: "application/pdf", size: 482_133))
        draft.uploadFailed(3, reason: "Choose a file between 1 byte and 90 MiB to upload.")
        return draft
    }

    static let failed = IslandState.failed(message: "The browser session expired while filling in the form. Sign in again in Nod, then retry from there.")
    static let offline = IslandState.offline(reason: ConnectionCheck.unreachable.message(address: ConnectionSettings.defaultURL))
    static let connecting = IslandState.offline(reason: ConnectionCheck.display(ConnectionSettings.defaultURL))
    static let done = IslandState.done(summary: "Expense report sent to finance")
    /// A turn that ran 42 s: the wing carries "0:42" after the summary.
    static let doneTook = IslandState.done(summary: "Expense report sent to finance", took: 42)

    /// A Markdown answer as Nod writes it: the wing must read it as plain text, the card render it.
    static let answer = NodAnswer(id: "demo-answer-1", text: """
        **Morgen ist Samstag, der 14. November.** Ich sehe deinen Kalender:

        - 10:00 *Laufen* mit Ana
        - 14:30 `Zahnarzt` (Dr. Weber)

        ### Offen
        1. Die Rechnung von **Stadtwerke** ist am Montag fällig.
        2. Bens Geburtstag ist am Sonntag.

        > Tipp: Sag „erinner mich“, dann trage ich es ein.
        """, at: Date())
    static let answerDone = IslandState.done(summary: answer.text)
    static let question = NodAnswer(id: "demo-question-1", text: "Wann soll ich den Termin bei **Dr. Weber** verschieben?",
                                    at: Date(), question: NodQuestion(choices: [
                                        .init(id: "q1", label: "Nächste Woche", detail: "Dienstag oder Mittwoch vormittags"),
                                        .init(id: "q2", label: "Übernächste Woche"),
                                        .init(id: "q3", label: "Gar nicht, absagen"),
                                    ], multiple: false))
    /// A question from a task, with its context above the text.
    static let taskQuestion = NodAnswer(id: "demo-question-3", text: "Der Flug ist um **38 €** günstiger geworden. Soll ich umbuchen?",
                                        at: Date(), question: NodQuestion(choices: [
                                            .init(id: "t1", label: "Ja, umbuchen"),
                                            .init(id: "t2", label: "Nein, weiter beobachten"),
                                        ], multiple: false),
                                        work: NodWork(kind: .task, title: "Flight watch: Berlin → Lisbon"))
    /// An answer Nod shows as a rich card: the island has only nodch's short summary of it.
    static let richCard = NodAnswer(id: "demo-answer-2", text: "Wetter morgen: 14 °C, leichter Regen am Nachmittag.",
                                    at: Date(), work: NodWork(kind: .schedule, title: "Morning briefing"), hasRichCard: true,
                                    cardTitle: "Berlin weather")
    /// A rich card with no accompanying text: nodch summarised its heading, lead and footnote, so no card title repeats below.
    static let richCardSummary = NodAnswer(id: "demo-answer-3", text: "**Which laptop?**\n\nTake the Air.\n\nPrices from today.",
                                           at: Date(), work: NodWork(kind: .task, title: "Laptop comparison"),
                                           hasRichCard: true, cardTitle: nil)
    /// A Nod v0.10.8 card-picking question: a presentation card sits beside the choices.
    static let cardQuestion = NodAnswer(id: "demo-question-4", text: "Which flight works best?",
                                        at: Date(), question: NodQuestion(choices: [
                                            .init(id: "f1", label: "TAP TP 535", detail: "08:15 – 11:05 · direct · 189 €"),
                                            .init(id: "f2", label: "Lufthansa LH 1168", detail: "13:40 – 18:15 · 1 stop · 164 €"),
                                            .init(id: "f3", label: "Eurowings EW 8600", detail: "17:20 – 20:10 · direct · 212 €"),
                                        ], multiple: false, interactionID: "demo-interaction-1"),
                                        work: NodWork(kind: .task, title: "Lisbon trip"),
                                        hasRichCard: true, cardTitle: "Flights Berlin → Lisbon")
    static let picks = NodAnswer(id: "demo-question-2", text: "Welche E-Mails soll ich archivieren?", at: Date(),
                                 question: NodQuestion(choices: [
                                     .init(id: "p1", label: "Newsletter"), .init(id: "p2", label: "Benachrichtigungen"),
                                     .init(id: "p3", label: "Rechnungen", detail: "erst nach dem Bezahlen"),
                                 ], multiple: true))
}

/// Fake actions for `--demo`: they log what a real session would send to Nod and move the demo along, nothing else.
@MainActor
final class DemoActions: NodActions {
    weak var store: IslandStore?
    var failNextSend = true

    func send(prompt: String, attachments: [NodAttachment]) async throws {
        print("demo: send(prompt: \"\(prompt)\", attachments: \(attachments.map(\.name)))")
        try await Task.sleep(for: .milliseconds(450))
        // The first send fails once, so the inline error can be seen; the next one goes through.
        if failNextSend {
            failNextSend = false
            throw DemoError(message: "Nod didn’t accept the message (demo: the first send fails on purpose). Press Return to try again.")
        }
        store?.state = IslandSamples.working(step: "Thinking about: \(prompt)", site: nil, title: prompt, seconds: 0)
    }

    func answer(approval: PendingApproval, approved: Bool) async throws {
        print("demo: answer(approval: \(approval.id), approved: \(approved))")
        try await Task.sleep(for: .milliseconds(400))
        store?.state = approved ? IslandSamples.working(step: "Doing what you approved", site: nil, title: approval.title, seconds: 0)
                                : .done(summary: "Declined: \(approval.title)")
    }

    func answer(question: NodAnswer, choices: [NodQuestion.Choice], text: String) async throws {
        print("demo: answer(question: \(question.id), choices: \(choices.map(\.label)), text: \"\(text)\")")
        try await Task.sleep(for: .milliseconds(400))
        store?.state = IslandSamples.working(step: "Thinking about your answer", site: nil, title: nil, seconds: 0)
    }

    func dismiss(question: NodAnswer) async throws {
        print("demo: dismiss(question: \(question.id))")
        try await Task.sleep(for: .milliseconds(300))
        store?.state = .rest
    }

    func upload(file: URL) async throws -> NodAttachment {
        print("demo: upload(file: \(file.lastPathComponent))")
        try await Task.sleep(for: .milliseconds(350))
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        return NodAttachment(id: UUID().uuidString.lowercased(), name: file.lastPathComponent, mimeType: "application/octet-stream", size: size)
    }

    func stop(_ scope: StopScope) async throws {
        print("demo: stop(\(scope))")
        try await Task.sleep(for: .milliseconds(300))
        store?.state = .done(summary: "Stopped")
    }

    func openNod(path: String?) {
        print("demo: openNod(path: \(path.map { "\"\($0)\"" } ?? "nil"))")
    }

    struct DemoError: LocalizedError {
        var message: String
        var errorDescription: String? { message }
    }
}

/// `--demo`: every state in turn, on a loop. Each step waits a little longer while an approval is open, so there is
/// time to read it; answering one moves on through `DemoActions`.
@MainActor
final class DemoScript {
    let store: IslandStore
    let actions = DemoActions()
    private var task: Task<Void, Never>?

    init(store: IslandStore) {
        self.store = store
        actions.store = store
        // The drop tray names where files would go.
        store.server = IslandSamples.localServer
    }

    func start() {
        print("demo: cycling through every state; ⌥Space opens the quick prompt. Ctrl-C to quit.")
        task = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                for (seconds, state) in Self.steps() {
                    print("demo: state → \(Self.name(state))")
                    // A turn that ends brings its answer, so the closed island can say "Answer ready".
                    if case .done = state { store.answer = NodAnswer(id: UUID().uuidString, text: IslandSamples.answer.text, at: Date()) }
                    store.state = state
                    try? await Task.sleep(for: .seconds(seconds))
                }
            }
        }
    }

    private static func steps() -> [(Double, IslandState)] {
        [
            (4, IslandSamples.offline),
            (4, .rest),
            (3, IslandSamples.working(step: nil, site: nil, title: "Prepare the November expense report", seconds: 0)),
            (4, IslandSamples.working(step: "Reading the latest invoices", site: "mail.google.com", seconds: 3)),
            (10, .needsYou(IslandSamples.email, more: 0)),
            (4, IslandSamples.working(step: "Filling in the expense form", site: "expenses.example.com", seconds: 21)),
            (5, IslandSamples.workingRecent),
            (10, .needsYou(IslandSamples.scheduledPost, more: 0)),
            (10, .needsYou(IslandSamples.longPost, more: 2)),
            (10, .needsYou(IslandSamples.cutNote, more: 1)),
            (5, IslandSamples.done),
            (4, .rest),
            (6, IslandSamples.failed),
        ]
    }

    private static func name(_ state: IslandState) -> String {
        switch state {
        case .offline: "offline"
        case .rest: "rest"
        case .working(let a): "working(\(a.step ?? a.title ?? "-"))"
        case .needsYou(let a, let more): "needsYou(\(a.id), more: \(more))"
        case .asks(let a): "asks(\(a.id))"
        case .done: "done"
        case .failed: "failed"
        }
    }
}
