import Foundation
import Observation

// The seam between the Nod client (Client/) and the island UI (the Nodch target and Island/).
// The client writes `IslandStore.state`; the UI only reads it and calls `NodActions`.

/// What Nod is doing, mapped from Nod's `Activity` (src/shared/contracts.ts).
public struct WorkActivity: Equatable, Sendable {
    public enum Doing: String, Sendable { case queued, model, tool }
    /// What started the work: the chat's own turn, a task, a scheduled run, or a background event trigger.
    public enum Kind: String, Equatable, Sendable { case chat, task, schedule, trigger }
    /// Another activity Nod runs at the same time (Nod's `activity[]` beyond the one on show).
    public struct ParallelWork: Equatable, Sendable, Identifiable {
        public var id: String
        public var kind: Kind
        public var title: String?
        public var step: String?
        public var site: String?
        public var since: Date
        public var doing: Doing

        public init(id: String, kind: Kind, title: String?, step: String?, site: String?, since: Date, doing: Doing) {
            self.id = id; self.kind = kind; self.title = title; self.step = step; self.site = site
            self.since = since; self.doing = doing
        }
    }
    public var title: String?
    public var step: String?
    public var site: String?
    public var since: Date
    public var doing: Doing
    /// Nod's `taskId` for this activity: a task Nod can stop on its own. Nil for the chat's own turn (`StopScope.thread`).
    /// Kept as Nod sent it: an id that is not a UUID makes the task stop fail, it never widens to the thread.
    public var taskID: String?
    /// Nod's `scheduleId`: the activity is a scheduled run, shown on Nod's tasks page.
    public var scheduleID: String?
    /// One step Nod finished in this activity (`Activity.recent`), newest first (as Nod sends them).
    public struct RecentStep: Equatable, Sendable, Identifiable {
        public var id: String
        public var summary: String
        public var site: String?

        public init(id: String, summary: String, site: String? = nil) { self.id = id; self.summary = summary; self.site = site }
    }
    /// Up to the last four steps Nod finished, each with a summary.
    public var recent: [RecentStep]
    /// What started the work on show.
    public var kind: Kind
    /// Everything else Nod runs right now, in Nod's order.
    public var alsoRunning: [ParallelWork]

    /// `kind` nil infers it from the ids: a schedule id means a scheduled run, a task id a task, otherwise the chat.
    public init(title: String?, step: String?, site: String?, since: Date, doing: Doing, taskID: String? = nil,
                scheduleID: String? = nil, recent: [RecentStep] = [], kind: Kind? = nil, alsoRunning: [ParallelWork] = []) {
        self.title = title; self.step = step; self.site = site; self.since = since; self.doing = doing
        self.taskID = taskID; self.scheduleID = scheduleID; self.recent = recent
        self.kind = kind ?? (scheduleID != nil ? .schedule : taskID != nil ? .task : .chat)
        self.alsoRunning = alsoRunning
    }

    /// A scheduled run or a background trigger runs beside the work on show.
    public var hasBackgroundOther: Bool { alsoRunning.contains { $0.kind == .schedule || $0.kind == .trigger } }

    /// What Stop stops for this activity: the task on show, or all of the thread's work when it has no task.
    public var stopScope: StopScope { taskID.map(StopScope.task) ?? .thread }
}

/// What a Stop click asks Nod to end. Nod v0.10.8 (c377119): `POST /api/tasks/:id/stop` (src/server/tasks.ts) ends one task;
/// `POST /api/thread/stop` (src/server/app.ts) ends everything the thread runs. A failed task stop never becomes a
/// thread stop.
public enum StopScope: Equatable, Sendable {
    case task(String)
    case thread
}

/// The task or scheduled run a message belongs to, mapped from Nod's `Message.work`.
public struct NodWork: Equatable, Sendable {
    public enum Kind: String, Sendable { case task, schedule }
    public var kind: Kind
    public var title: String

    public init(kind: Kind, title: String) { self.kind = kind; self.title = title }
}

/// A pending approval, mapped from Nod's `MessageApproval` with `state == "pending"`.
public struct PendingApproval: Equatable, Sendable, Identifiable {
    public struct Field: Equatable, Sendable { public var label: String; public var value: String
        public init(label: String, value: String) { self.label = label; self.value = value } }
    public var id: String
    /// The message that carries the approval; Nod expects it as `replyToMessageId`.
    public var messageID: String
    public var title: String
    /// The question Nod asks in the message that carries the approval, e.g. "Pause proactive notifications? …". With
    /// fields, Nod's shorter `cardQuestion` when it sent one.
    public var question: String?
    /// Nod's own words for declining (`MessageApproval.decline`); nil means the usual "Decline".
    public var declineLabel: String?
    /// The task or scheduled run that asks for the approval.
    public var work: NodWork?
    public var app: String
    public var fields: [Field]
    public var body: String?
    /// Nod cut the body; the full text is only in Nod's window.
    public var bodyCut: Bool
    /// The island may send Approve for this: only when the person saw all of it. A shortened approval is reviewed in
    /// Nod (and approved there); the island can still decline it.
    public var approvableHere: Bool { !bodyCut }

    public init(id: String, messageID: String, title: String, app: String, fields: [Field], body: String?, bodyCut: Bool,
                question: String? = nil, declineLabel: String? = nil, work: NodWork? = nil) {
        self.id = id; self.messageID = messageID; self.title = title; self.question = question; self.app = app
        self.fields = fields; self.body = body; self.bodyCut = bodyCut
        self.declineLabel = declineLabel; self.work = work
    }
}

/// A file uploaded to Nod and not yet sent, mapped from Nod's `Artifact` (POST /api/uploads). Nod keeps an upload for
/// a day; it goes out as one of the message's `attachmentIds`.
public struct NodAttachment: Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var mimeType: String
    public var size: Int

    public init(id: String, name: String, mimeType: String, size: Int) {
        self.id = id; self.name = name; self.mimeType = mimeType; self.size = size
    }
}

/// A question Nod waits on, mapped from a message's `answerChoices` (src/shared/answer-choices.ts).
public struct NodQuestion: Equatable, Sendable {
    public struct Choice: Equatable, Sendable, Identifiable {
        public var id: String
        public var label: String
        /// Nod's optional `description` for the choice.
        public var detail: String?

        public init(id: String, label: String, detail: String? = nil) { self.id = id; self.label = label; self.detail = detail }
    }
    public var choices: [Choice]
    /// The person may pick several choices; otherwise exactly one, or only their own words.
    public var multiple: Bool
    /// Nod's open card interaction for this question (`Message.interaction` with status "open"). Picks without own
    /// words then go to `POST /api/interactions/:id/select`; nil on older Nod servers.
    public var interactionID: String?

    public init(choices: [Choice], multiple: Bool, interactionID: String? = nil) {
        self.choices = choices; self.multiple = multiple; self.interactionID = interactionID
    }
}

/// Nod's latest answer in the conversation: the newest assistant message with text and without an approval.
public struct NodAnswer: Equatable, Sendable, Identifiable {
    /// The message id; Nod expects it as `replyToMessageId` when the person answers the question.
    public var id: String
    /// Full text, Markdown as Nod wrote it. For a card without text, a short summary of the card nodch wrote.
    public var text: String
    public var at: Date
    /// Set only while Nod waits for the person to pick (answerChoicesPending, or listed in pendingAnswerChoiceMessageIds)
    /// and no card interaction on the message has closed.
    public var question: NodQuestion?
    /// The task or scheduled run the answer belongs to.
    public var work: NodWork?
    /// Nod shows this answer with a rich card (`Message.presentation`); only Nod's window shows all of it.
    public var hasRichCard: Bool
    /// The card's title as plain text, when Nod sent the card beside its own text (e.g. an `ask_user` question with
    /// items to pick from). Nil when the card has no usable title, or when `text` is nodch's summary of a card without
    /// text: that summary already starts with the title.
    public var cardTitle: String?

    public init(id: String, text: String, at: Date, question: NodQuestion? = nil, work: NodWork? = nil,
                hasRichCard: Bool = false, cardTitle: String? = nil) {
        self.id = id; self.text = text; self.at = at; self.question = question; self.work = work
        self.hasRichCard = hasRichCard; self.cardTitle = cardTitle
    }
}

public enum IslandState: Equatable, Sendable {
    /// Nod cannot be reached or rejected the credentials.
    case offline(reason: String)
    /// Connected, nothing going on.
    case rest
    case working(WorkActivity)
    /// Nod waits for the user. `more` counts further pending approvals.
    case needsYou(PendingApproval, more: Int)
    /// Nod asked a question with answer choices and waits for the person's pick or own words.
    case asks(NodAnswer)
    /// A turn just finished; the UI shows it briefly, then returns to rest. `took` is how long the turn ran, from
    /// Nod's `createdAt` to `finishedAt` (so it includes any wait in the queue); nil when Nod sent no usable pair.
    case done(summary: String?, took: TimeInterval? = nil)
    case failed(message: String)
}

/// Everything the UI may ask of Nod. Each call is one explicit user action; implementations never retry an approval.
@MainActor public protocol NodActions: AnyObject {
    /// Sends one message. `attachments` were uploaded with `upload(file:)`; the text may be empty when there are some.
    func send(prompt: String, attachments: [NodAttachment]) async throws
    /// Uploads one file the person dropped on the island. Nothing is sent until they send the prompt.
    func upload(file: URL) async throws -> NodAttachment
    func answer(approval: PendingApproval, approved: Bool) async throws
    /// Answers Nod's open question with the picked `choices` and/or the person's own `text`. One action per click, never repeated.
    func answer(question: NodAnswer, choices: [NodQuestion.Choice], text: String) async throws
    /// Dismisses Nod's open question without answering it, once. Never repeated.
    func dismiss(question: NodAnswer) async throws
    /// Stops the work `scope` names, once. A task stop that fails is reported, never repeated as a thread stop.
    func stop(_ scope: StopScope) async throws
    /// Opens Nod. `nil` is a plain "Open Nod": the app or the browser, as chosen in Settings. A path is "Open Nod" for
    /// what the card shows (e.g. "/" or "/tasks"): the browser, at the exact server nodch uses, whatever the Nod app
    /// has set. Never carries the token or key, and never does anything in Nod.
    func openNod(path: String?)
}

public extension NodActions {
    /// Actions that cannot dismiss a question (demo data) do nothing.
    func dismiss(question: NodAnswer) async throws {}
}

@MainActor @Observable public final class IslandStore {
    public var state: IslandState
    /// Nod's latest answer, set on every state fetch.
    public var answer: NodAnswer?
    /// A session has started and no state or error has come back yet: the offline card says "Connecting".
    public var connecting = false
    public weak var actions: NodActions?
    /// The Nod address the current session talks to (scheme, host and port; never a credential). Set with the session
    /// and cleared when it goes, so "nil" means nodch has no session to upload to.
    public var server: URL?

    public init(state: IslandState = .offline(reason: "Not connected"), answer: NodAnswer? = nil) {
        self.state = state; self.answer = answer
    }
}
