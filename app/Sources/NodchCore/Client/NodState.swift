import Foundation

/// The fields consumed from Nod v0.10.5 (407cc05)'s AppState. Unknown fields remain server-owned. Fields beyond the approval and
/// activity seam are optional, so an older or newer Nod that omits them still decodes.
public struct NodState: Decodable, Sendable {
    public struct Message: Decodable, Sendable {
        public struct Approval: Decodable, Sendable {
            public struct Field: Decodable, Sendable { public let label: String; public let value: String }
            public let id: String
            public let state: String
            public let title: String
            public let app: String
            public let slug: String
            public let fields: [Field]?
            public let body: String?
            public let bodyCut: Bool?
            /// A shorter question for the card, shown instead of the message text when the approval has fields.
            public let cardQuestion: String?
            /// Nod's own words for declining.
            public let decline: String?
        }
        /// Nod's card interaction for a message with options: picks go to `POST /api/interactions/:id/select`.
        /// Status is one of open, selected, fulfilled, superseded, expired, cancelled.
        public struct Interaction: Decodable, Sendable {
            public let id: String
            public let status: String
        }
        /// The task or scheduled run a message belongs to; `kind` is "task" or "schedule".
        public struct Work: Decodable, Sendable {
            public let kind: String
            public let id: String
            public let title: String
        }
        /// The few text fields of Nod's `Presentation` (src/shared/presentation.ts) nodch reads to summarize a card.
        /// Each one decodes on its own: a card type whose field is not a string just leaves it nil.
        public struct PresentationSummary: Decodable, Sendable {
            public let type: String?
            public let title: String?
            public let caption: String?
            public let verdict: String?
            public let note: String?

            public init(type: String? = nil, title: String? = nil, caption: String? = nil, verdict: String? = nil, note: String? = nil) {
                self.type = type; self.title = title; self.caption = caption; self.verdict = verdict; self.note = note
            }

            private enum CodingKeys: String, CodingKey { case type, title, caption, verdict, note }
            public init(from decoder: Decoder) throws {
                guard let container = try? decoder.container(keyedBy: CodingKeys.self) else { self.init(); return }
                func text(_ key: CodingKeys) -> String? { (try? container.decodeIfPresent(String.self, forKey: key)) ?? nil }
                self.init(type: text(.type), title: text(.title), caption: text(.caption), verdict: text(.verdict), note: text(.note))
            }
        }
        /// Nod's `AnswerChoices` (src/shared/answer-choices.ts); decoded leniently, Nod validates answers itself.
        public struct AnswerChoices: Decodable, Sendable {
            public struct Option: Decodable, Sendable {
                public let id: String
                public let label: String
                public let description: String?
            }
            public let options: [Option]?
            public let multiple: Bool?
        }
        public let id: String
        public let role: String
        public let text: String
        public let turnId: String?
        public let createdAt: String?
        public let approval: Approval?
        public let answerChoices: AnswerChoices?
        public let answerChoicesPending: Bool?
        public let interaction: Interaction?
        public let work: Work?
        public let presentation: PresentationSummary?
    }
    public struct Turn: Decodable, Sendable {
        public let id: String
        public let status: String
        public let source: String?
        public let createdAt: String
        public let finishedAt: String?
        public let error: String?
    }
    public struct Activity: Decodable, Sendable {
        public let turnId: String
        public let taskId: String?
        public let title: String?
        public let step: String?
        public let site: String?
        public let since: String
        public let doing: String
        /// Nod's label for a tool without a site, e.g. "Running a command".
        public let tool: String?
        public let background: Bool?
        public struct Recent: Decodable, Sendable {
            public let id: String
            public let summary: String
            public let site: String?
        }
        /// Steps Nod finished in this activity, oldest first.
        public let recent: [Recent]?
        public let scheduleId: String?
        public let runId: String?
    }
    public let threadId: String
    public let messages: [Message]
    public let turns: [Turn]
    public let activity: [Activity]?
    public let pendingAnswerChoiceMessageIds: [String]?
    /// Set when the person cleared the chat; a new value starts over like a new thread.
    public let chatClearedAt: String?
    /// Nod plans first tasks for a new chat, before any turn runs.
    public let planningTasks: Bool?
    public let planningStep: String?

    public static func decode(_ data: Data) throws -> Self { try JSONDecoder().decode(Self.self, from: data) }
}

public struct NodStateMapper: Sendable {
    private var previous: NodState?
    private var doneUntil: Date?
    private var doneSummary: String?
    private var doneTook: TimeInterval?
    /// When the current `planningTasks` phase first showed, so refreshes do not reset its timer to 0:00.
    private var planningSince: Date?
    /// A turn seen failing while connected; failures from before connecting or from proactive turns stay quiet.
    private var failedTurn: String?
    public var doneDuration: TimeInterval

    public init(doneDuration: TimeInterval = 3) { self.doneDuration = doneDuration }

    public mutating func map(_ state: NodState, now: Date = Date()) -> IslandState {
        defer { previous = state }
        // Another thread, or the same one cleared: nothing seen before belongs to what shows now.
        if previous?.threadId != state.threadId || previous?.chatClearedAt != state.chatClearedAt {
            doneUntil = nil; doneSummary = nil; doneTook = nil; planningSince = nil; failedTurn = nil; previous = nil
        }
        let approvals = state.messages.compactMap { message -> PendingApproval? in
            guard message.role == "assistant", let approval = message.approval, approval.state == "pending" else { return nil }
            let fields = approval.fields ?? []
            // Nod's web app (message.tsx) shows the shorter card question for an approval with fields.
            let question = (fields.isEmpty ? nil : Self.trimmed(approval.cardQuestion)) ?? Self.trimmed(message.text)
            return PendingApproval(id: approval.id, messageID: message.id, title: approval.title, app: approval.app,
                                   fields: fields.map { .init(label: $0.label, value: $0.value) },
                                   body: approval.body, bodyCut: approval.bodyCut ?? false,
                                   question: question, declineLabel: Self.trimmed(approval.decline),
                                   work: Self.work(message.work))
        }
        if let first = approvals.first { doneUntil = nil; planningSince = nil; return .needsYou(first, more: approvals.count - 1) }
        // Nod sorts activity by start; the person's own turn wins over older background work.
        if let activities = state.activity, !activities.isEmpty {
            let primary = activities.firstIndex(where: { $0.background != true }) ?? 0
            let activity = activities[primary]
            doneUntil = nil; planningSince = nil
            let recent = (activity.recent ?? []).compactMap { step -> WorkActivity.RecentStep? in
                guard let summary = Self.trimmed(step.summary) else { return nil }
                return .init(id: step.id, summary: summary, site: step.site)
            }
            return .working(WorkActivity(title: activity.title, step: activity.step ?? activity.tool, site: activity.site,
                                         since: Self.date(activity.since) ?? now,
                                         doing: WorkActivity.Doing(rawValue: activity.doing) ?? .model,
                                         taskID: activity.taskId, scheduleID: activity.scheduleId,
                                         recent: Array(recent.prefix(4)), kind: Self.kind(activity),
                                         alsoRunning: Self.alsoRunning(activities, except: primary, now: now)))
        }
        let latest = state.turns.max { $0.createdAt < $1.createdAt }
        let planningStep = Self.trimmed(state.planningStep)
        if let running = state.turns.first(where: { $0.status == "running" || $0.status == "queued" }) {
            doneUntil = nil; planningSince = nil
            return .working(WorkActivity(title: nil, step: planningStep, site: nil, since: Self.date(running.createdAt) ?? now,
                                         doing: running.status == "queued" ? .queued : .model))
        }
        // A new chat: Nod plans its first tasks before any turn runs.
        if state.planningTasks == true {
            doneUntil = nil
            let since = planningSince ?? now
            planningSince = since
            return .working(WorkActivity(title: nil, step: planningStep ?? "Planning…", site: nil, since: since, doing: .model))
        }
        planningSince = nil
        // A question Nod waits on outranks the "done" moment of the turn that asked it.
        if let asked = answer(state), asked.question != nil { doneUntil = nil; return .asks(asked) }
        if let latest, latest.status == "failed", latest.source != "event", let previous,
           previous.turns.first(where: { $0.id == latest.id })?.status != "failed" {
            failedTurn = latest.id
        }
        if let latest, latest.status == "failed", failedTurn == latest.id {
            doneUntil = nil
            return .failed(message: latest.error ?? "Nod could not finish this turn.")
        }
        if let latest, latest.status == "succeeded", let previous,
           previous.turns.first(where: { $0.id == latest.id })?.status != "succeeded" {
            doneUntil = now.addingTimeInterval(doneDuration)
            doneSummary = state.messages.last(where: { $0.role == "assistant" && $0.turnId == latest.id && Self.shownText($0) != nil })
                .flatMap(Self.shownText)
            doneTook = Self.took(latest)
        }
        if let until = doneUntil, now < until { return .done(summary: doneSummary, took: doneTook) }
        return .rest
    }

    /// Nod's latest answer: the newest assistant message with nonempty text (or a card nodch can summarize) and without
    /// an approval card (that one is shown as `.needsYou`). Messages of a running or queued turn are skipped: Nod
    /// refreshes state while the turn works, and its text can still change or grow, so the panel would flicker through
    /// half-written answers. The last finished answer stays until the turn ends. A turn waiting on a question has status "waiting", so open questions still show.
    public func answer(_ state: NodState) -> NodAnswer? {
        let busy = Set(state.turns.filter { $0.status == "running" || $0.status == "queued" }.map(\.id))
        let pendingIDs = Set(state.pendingAnswerChoiceMessageIds ?? [])
        let candidates = state.messages.enumerated().filter { _, message in
            message.role == "assistant" && message.approval == nil
                && Self.shownText(message) != nil
                && !(message.turnId.map(busy.contains) ?? false)
        }
        // Parse each date once, not per comparison.
        let dated: [(offset: Int, element: NodState.Message, date: Date)] = candidates.map {
            (offset: $0.offset, element: $0.element, date: $0.element.createdAt.flatMap(Self.date) ?? .distantPast)
        }
        // Nod lists messages oldest first; createdAt decides, the list order breaks ties.
        let latestEntry = dated.max { lhs, rhs in lhs.date == rhs.date ? lhs.offset < rhs.offset : lhs.date < rhs.date }
        guard let latestEntry else { return nil }
        let latest = latestEntry.element
        var question: NodQuestion?
        // A card interaction that is no longer open (selected, fulfilled, superseded, expired, cancelled) closes the
        // question, whatever the older flags say.
        let interactionOpen = latest.interaction.map { $0.status == "open" } ?? true
        if let choices = latest.answerChoices, let options = choices.options, !options.isEmpty, interactionOpen,
           latest.answerChoicesPending == true || pendingIDs.contains(latest.id) {
            question = NodQuestion(choices: options.map { .init(id: $0.id, label: $0.label, detail: $0.description) },
                                   multiple: choices.multiple ?? false, interactionID: latest.interaction?.id)
        }
        return NodAnswer(id: latest.id, text: Self.shownText(latest) ?? latest.text, at: latestEntry.date,
                         question: question, work: Self.work(latest.work), hasRichCard: latest.presentation != nil)
    }

    /// The text nodch shows for a message: Nod's own text, or for a card without text a short Markdown summary of the
    /// card (title, caption, verdict, note) and a pointer to Nod. Nil when there is nothing to show.
    static func shownText(_ message: NodState.Message) -> String? {
        if trimmed(message.text) != nil { return message.text }
        guard let card = message.presentation else { return nil }
        // The title is set in bold, so Markdown inside it would nest; Nod writes it as plain text anyway.
        let title = trimmed(card.title.map(MarkdownPlain.line)), caption = trimmed(card.caption), verdict = trimmed(card.verdict)
        guard title != nil || caption != nil || verdict != nil else { return nil }
        let lines = [title.map { "**\($0)**" }, caption, verdict, trimmed(card.note), "*Open in Nod for the full card.*"]
        return lines.compactMap { $0 }.joined(separator: "\n\n")
    }

    /// What started an activity: a schedule id wins, then Nod's background flag (an event trigger), then a task id.
    static func kind(_ activity: NodState.Activity) -> WorkActivity.Kind {
        if activity.scheduleId != nil { return .schedule }
        if activity.background == true { return .trigger }
        return activity.taskId != nil ? .task : .chat
    }

    /// Every activity but the one on show, in Nod's order. Nod keeps one activity per session, so turn ids are unique;
    /// a repeated one still gets a distinct id so lists never collide.
    static func alsoRunning(_ activities: [NodState.Activity], except primary: Int, now: Date) -> [WorkActivity.ParallelWork] {
        var seen = Set<String>()
        return activities.enumerated().compactMap { index, entry -> WorkActivity.ParallelWork? in
            guard index != primary else { return nil }
            var id = entry.turnId
            if seen.contains(id) { id += "#\(index)" }
            seen.insert(id)
            return .init(id: id, kind: kind(entry), title: entry.title, step: entry.step ?? entry.tool, site: entry.site,
                         since: date(entry.since) ?? now, doing: WorkActivity.Doing(rawValue: entry.doing) ?? .model)
        }
    }

    private static func work(_ work: NodState.Message.Work?) -> NodWork? {
        guard let work, let kind = NodWork.Kind(rawValue: work.kind), let title = trimmed(work.title) else { return nil }
        return NodWork(kind: kind, title: title)
    }

    private static func trimmed(_ text: String?) -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        return text
    }

    private static let fractionalDate = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    private static let plainDate = Date.ISO8601FormatStyle()

    /// How long a finished turn ran. nil unless both timestamps parse and the span is not negative.
    static func took(_ turn: NodState.Turn) -> TimeInterval? {
        guard let finished = turn.finishedAt.flatMap(date), let created = date(turn.createdAt) else { return nil }
        let span = finished.timeIntervalSince(created)
        return span.isFinite && span >= 0 ? span : nil
    }

    private static func date(_ text: String) -> Date? {
        (try? fractionalDate.parse(text)) ?? (try? plainDate.parse(text))
    }
}
