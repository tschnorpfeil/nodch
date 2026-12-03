import Foundation
import NodchCore

@MainActor enum ClientChecks {
    static func run() async {
        parserChecks()
        mappingChecks()
        answerMappingChecks()
        do { try configurationChecks(); try await transportChecks(); try await uploadChecks(); try await answerChecks(); try await stopChecks(); try await retryChecks() }
        catch { check(false, "client checks: \(error)") }
    }

    static func parserChecks() {
        var parser = SSEParser()
        let wire = "\u{FEFF}: heartbeat\r\nevent: refresh\r\nid: 42\r\ndata: first 🦉\r\ndata:second\r\n\r\n:keepalive\n\ndata:\n\nevent: discarded\n\nevent: activity\rdata: {\"type\":\"activity\"}\r\rdata: unfinished"
        var events: [SSEEvent] = []
        // Every UTF-8 byte, including emoji and CRLF, arrives in a separate chunk.
        for byte in wire.utf8 { events += parser.append(Data([byte])) }
        check(events.count == 3, "SSE partial UTF-8, CR/LF/CRLF, BOM and heartbeats")
        check(events.first?.data == "first 🦉\nsecond" && events.first?.event == "refresh" && events.first?.id == "42", "SSE multiline data and event/id fields")
        check(events.dropFirst().first?.data == "" && events.dropFirst().first?.event == "message", "SSE empty data dispatches; event without data resets")
        check(events.last?.event == "activity", "SSE partial trailing event is not dispatched")
        var batch = SSEParser()
        check(batch.append(Data("data: a\n\ndata: b\n\n".utf8)).map(\.data) == ["a", "b"], "SSE multiple events in one chunk")
    }

    // Matches src/shared/contracts.ts and GET /api/state at Nod v0.10.8 (c377119).
    static func fixture(status: String = "succeeded", approval: String? = nil, activity: Bool = false,
                        thread: String = "00000000-0000-4000-8000-000000000001") -> Data {
        let card = approval.map { ",\"approval\":{\"id\":\"00000000-0000-4000-8000-000000000004\",\"state\":\"\($0)\",\"title\":\"Pause notifications?\",\"app\":\"Nod\",\"slug\":\"nod\",\"fields\":[{\"label\":\"Paused\",\"value\":\"Yes\"}],\"body\":\"Preview\",\"bodyCut\":true}" } ?? ""
        return Data("""
        {"threadId":"\(thread)","hasEarlierMessages":false,"hiddenMessageCount":0,"hiddenMessageIds":[],"pendingAnswerChoiceMessageIds":[],"messages":[{"id":"00000000-0000-4000-8000-000000000003","role":"assistant","text":"Finished","turnId":"00000000-0000-4000-8000-000000000002","createdAt":"2026-11-13T08:00:00.000Z","attachments":[]\(card)}],"turns":[{"id":"00000000-0000-4000-8000-000000000002","status":"\(status)","source":"user","createdAt":"2026-11-13T08:00:00.000Z","finishedAt":null,"error":\(status == "failed" ? "\"Model failed\"" : "null")}],"activity":[\(activity ? "{\"turnId\":\"00000000-0000-4000-8000-000000000002\",\"taskId\":null,\"title\":\"Checking\",\"step\":\"Reading\",\"site\":\"example.org\",\"since\":\"2026-11-13T08:00:00.125Z\",\"doing\":\"tool\",\"quietSince\":\"2026-11-13T08:00:00.125Z\"}" : "")],"verificationRequests":[],"planningTasks":false,"configuration":{"provider":"compatible","model":"nodch-contract","llmReady":true,"modelReconnect":false,"integrationsReady":false,"conversationResetEnabled":true}}
        """.utf8)
    }

    static func mappingChecks() {
        do {
            var mapper = NodStateMapper(doneDuration: 2)
            let now = Date()
            check(mapper.map(try .decode(fixture()), now: now) == .rest, "state ignores historical completion on initial connect")
            let running = try NodState.decode(fixture(status: "running", activity: true))
            if case .working(let work) = mapper.map(running, now: now) {
                check(work.doing == .tool && work.site == "example.org" && work.title == "Checking" && abs(work.since.timeIntervalSince1970 - 1794556800.125) < 0.01, "state maps real Activity fields and fractional timestamp")
            } else { check(false, "state maps Activity") }
            let pending = try NodState.decode(fixture(status: "running", approval: "pending", activity: true))
            if case .needsYou(let approval, let more) = mapper.map(pending, now: now) {
                check(approval.messageID.hasSuffix("3") && approval.id.hasSuffix("4") && more == 0 && approval.bodyCut && approval.fields.first?.value == "Yes" && approval.question == "Finished", "pending approval wins over running activity and carries the question")
            } else { check(false, "pending approval wins") }
            var duplicate = try JSONSerialization.jsonObject(with: fixture(approval: "pending")) as! [String: Any]
            duplicate["messages"] = (duplicate["messages"] as! [[String: Any]]) + (duplicate["messages"] as! [[String: Any]])
            if case .needsYou(_, let more) = mapper.map(try .decode(JSONSerialization.data(withJSONObject: duplicate)), now: now) {
                check(more == 1, "state counts additional pending approvals")
            } else { check(false, "multiple approvals") }
            _ = mapper.map(running, now: now)
            let finished = try NodState.decode(fixture())
            check(mapper.map(finished, now: now) == .done(summary: "Finished"), "newly completed turn shows done")
            check(mapper.map(finished, now: now.addingTimeInterval(1)) == .done(summary: "Finished"), "refresh does not extend completion deadline")
            check(mapper.map(finished, now: now.addingTimeInterval(3)) == .rest, "done expires to rest")
            // How long the turn took: finishedAt - createdAt (08:00:00.000Z in the fixture). Without a usable pair there
            // is no duration, and the done state is otherwise unchanged.
            let ran = String(decoding: fixture(status: "running"), as: UTF8.self)
            for (finishedAt, expected, label) in [("\"2026-11-13T08:00:42.500Z\"", 42.5, "a finishedAt after createdAt gives the duration"),
                                                 ("\"2026-11-13T08:01:05Z\"", 65, "a finishedAt without fractions parses too"),
                                                 ("null", nil, "a missing finishedAt gives no duration"),
                                                 ("\"yesterday\"", nil, "an unreadable finishedAt gives no duration"),
                                                 ("\"2026-11-13T07:59:00.000Z\"", nil, "a finishedAt before createdAt gives no duration")] as [(String, Double?, String)] {
                var timed = NodStateMapper()
                _ = timed.map(try .decode(Data(ran.utf8)))
                let done = String(decoding: fixture(), as: UTF8.self).replacingOccurrences(of: "\"finishedAt\":null", with: "\"finishedAt\":\(finishedAt)")
                check(timed.map(try .decode(Data(done.utf8)), now: now) == .done(summary: "Finished", took: expected), "state: \(label)")
            }
            check(mapper.map(try .decode(fixture(status: "failed"))) == .failed(message: "Model failed"), "failed turn exposes server error")
            var cold = NodStateMapper()
            check(cold.map(try .decode(fixture(status: "failed"))) == .rest, "a failure from before connecting stays quiet")
            var proactive = NodStateMapper()
            _ = proactive.map(try .decode(fixture(status: "running")))
            let eventFailure = String(decoding: fixture(status: "failed"), as: UTF8.self).replacingOccurrences(of: "\"source\":\"user\"", with: "\"source\":\"event\"")
            check(proactive.map(try .decode(Data(eventFailure.utf8))) == .rest, "a failed proactive turn stays quiet")
            var stopped = NodStateMapper()
            _ = stopped.map(try .decode(fixture(status: "running")))
            check(stopped.map(try .decode(fixture(status: "cancelled"))) == .rest, "a turn cancelled by Stop returns to rest")
            var both = try JSONSerialization.jsonObject(with: fixture(status: "running", activity: true)) as! [String: Any]
            var items = both["activity"] as! [[String: Any]]
            var background = items[0]; background["background"] = true; background["title"] = "Weekly digest"
            var own = items[0]; own["since"] = "2026-11-13T08:05:00.000Z"; own["step"] = NSNull(); own["site"] = NSNull(); own["tool"] = "Running a command"
            items = [background, own]; both["activity"] = items
            var mixed = NodStateMapper()
            if case .working(let work) = mixed.map(try .decode(JSONSerialization.data(withJSONObject: both))) {
                check(work.title == "Checking" && work.step == "Running a command", "own turn wins over older background work; tool label fills the step")
            } else { check(false, "activity with background work maps") }
            for status in ["working", "done", "declined", "expired", "uncertain"] {
                var fresh = NodStateMapper()
                check(fresh.map(try .decode(fixture(approval: status))) == .rest, "approval state \(status) is not pending")
            }
            var fresh = NodStateMapper()
            if case .working(let work) = fresh.map(try .decode(fixture(status: "queued"))) {
                check(work.doing == .queued, "queued turn maps without activity")
            } else { check(false, "queued turn maps") }
            _ = fresh.map(running)
            check(fresh.map(try .decode(fixture(thread: "another-thread"))) == .rest, "thread change does not announce old completion")
            v0105MappingChecks(now: now)
            parallelMappingChecks(now: now)
            parallelTurnChecks(now: now)
        } catch { check(false, "JSON fixtures decode: \(error)") }
    }

    /// Nod v0.10.5's `activity[]` lists every running piece of work: the one on show and what else runs beside it.
    static func parallelMappingChecks(now: Date) {
        do {
            let base = (try JSONSerialization.jsonObject(with: fixture(status: "running", activity: true)) as! [String: Any])
            let item = (base["activity"] as! [[String: Any]])[0]
            func entry(_ turn: String, title: String?, task: String? = nil, schedule: String? = nil, background: Bool? = nil,
                       step: String? = nil, tool: String? = nil, doing: String = "model") -> [String: Any] {
                var copy = item
                copy["turnId"] = turn; copy["title"] = title ?? NSNull(); copy["taskId"] = task ?? NSNull()
                copy["step"] = step ?? NSNull(); copy["tool"] = tool ?? NSNull(); copy["site"] = NSNull(); copy["doing"] = doing
                if let schedule { copy["scheduleId"] = schedule }
                if let background { copy["background"] = background }
                return copy
            }
            func map(_ entries: [[String: Any]]) throws -> WorkActivity? {
                var json = base; json["activity"] = entries
                var mapper = NodStateMapper()
                if case .working(let work) = mapper.map(try .decode(JSONSerialization.data(withJSONObject: json)), now: now) { return work }
                return nil
            }
            let cron = entry("t-cron", title: "Morning brief", schedule: "s1", background: true, step: "Reading **mail**")
            let trigger = entry("t-trig", title: "New invoice", background: true, tool: "Running a command", doing: "tool")
            let task = entry("t-task", title: "Watch prices", task: "00000000-0000-4000-8000-00000000d0c1")
            let chat = entry("t-chat", title: nil, doing: "queued")

            // Kinds: a schedule id wins over the background flag; background alone is a trigger; a task id a task.
            check(try map([chat])?.kind == .chat && map([task])?.kind == .task && map([cron])?.kind == .schedule
                  && map([trigger])?.kind == .trigger, "parallel: each activity maps to chat, task, schedule or trigger")
            check(try map([chat])?.alsoRunning == [], "parallel: a single activity runs alone")

            // The person's own turn is on show; the rest keep Nod's order.
            guard let mixed = try map([cron, trigger, chat, task]) else { check(false, "parallel: mixed activity maps"); return }
            check(mixed.kind == .chat && mixed.alsoRunning.map(\.id) == ["t-cron", "t-trig", "t-task"]
                  && mixed.alsoRunning.map(\.kind) == [.schedule, .trigger, .task],
                  "parallel: the own turn shows, the others keep Nod's order")
            check(mixed.alsoRunning[0].step == "Reading **mail**" && mixed.alsoRunning[1].step == "Running a command"
                  && mixed.alsoRunning[1].doing == .tool && mixed.alsoRunning[0].title == "Morning brief"
                  && abs(mixed.alsoRunning[0].since.timeIntervalSince1970 - 1794556800.125) < 0.01,
                  "parallel: other work keeps title, step (or tool label), doing and start")
            check(mixed.hasBackgroundOther, "parallel: a scheduled run or trigger beside the work is background")
            check(try map([chat, task])?.hasBackgroundOther == false, "parallel: a task beside the chat is not background")

            // Only background work: the first one shows.
            guard let quiet = try map([trigger, cron]) else { check(false, "parallel: background-only activity maps"); return }
            check(quiet.kind == .trigger && quiet.title == "New invoice" && quiet.alsoRunning.map(\.id) == ["t-cron"],
                  "parallel: with only background work the first one shows")

            // A repeated turn id still gives each row its own id.
            check(try Set(map([chat, task, task])?.alsoRunning.map(\.id) ?? []).count == 2,
                  "parallel: repeated turn ids stay distinct")
        } catch { check(false, "parallel fixtures decode: \(error)") }
    }

    /// Turns end in any order at Nod v0.10.8 (c377119): a parallel task can fail or finish after a newer chat turn, and a
    /// quiet scheduled or event run (`NO_REPLY`) succeeds without a message.
    static func parallelTurnChecks(now: Date) {
        typealias T = (id: String, status: String, source: String, created: String, finished: String?)
        func state(_ turns: [T], messages: [(turn: String, text: String)] = [], activity: [[String: Any]] = [],
                   cleared: String? = nil) throws -> NodState {
            let turnJSON: [[String: Any]] = turns.map { turn in
                ["id": turn.id, "status": turn.status, "source": turn.source, "createdAt": "2026-11-13T08:\(turn.created):00.000Z",
                 "finishedAt": turn.finished.map { "2026-11-13T08:\($0):00.000Z" } ?? NSNull(),
                 "error": turn.status == "failed" ? "Task \(turn.id) broke" : NSNull()]
            }
            let messageJSON: [[String: Any]] = messages.enumerated().map { index, message in
                ["id": "m\(index)", "role": "assistant", "text": message.text, "turnId": message.turn,
                 "createdAt": "2026-11-13T08:30:0\(index).000Z"]
            }
            var json: [String: Any] = ["threadId": "thread", "messages": messageJSON, "turns": turnJSON, "activity": activity]
            if let cleared { json["chatClearedAt"] = cleared }
            return try .decode(JSONSerialization.data(withJSONObject: json))
        }
        // The chat turn started after the task and finished first.
        let chat: T = ("chat", "succeeded", "user", "05", "06")
        let task = { (status: String, finished: String?) -> T in ("task", status, "task", "00", finished) }
        let chatText = (turn: "chat", text: "Chat answer")
        do {
            let running = try state([chat, task("running", nil)], messages: [chatText])
            let failed = try state([chat, task("failed", "07")], messages: [chatText])
            var mapper = NodStateMapper(doneDuration: 2)
            _ = mapper.map(running, now: now)
            check(mapper.map(failed, now: now) == .failed(message: "Task task broke"),
                  "turns: an older parallel task that fails shows although a newer chat turn exists")
            check(mapper.map(failed, now: now.addingTimeInterval(60)) == .failed(message: "Task task broke"),
                  "turns: the failure stays on show across idle refreshes")

            var worked = mapper
            _ = worked.map(try state([chat, task("failed", "07"), ("next", "running", "user", "08", nil)]), now: now)
            let nextDone = try state([chat, task("failed", "07"), ("next", "succeeded", "user", "08", "09")],
                                     messages: [chatText, ("next", "Next answer")])
            check(worked.map(nextDone, now: now) == .done(summary: "Next answer", took: 60)
                  && worked.map(nextDone, now: now.addingTimeInterval(5)) == .rest,
                  "turns: new work that finishes replaces the failure with done and then rests")
            var cancelled = mapper
            _ = cancelled.map(try state([chat, task("failed", "07"), ("stop", "running", "user", "08", nil)]), now: now)
            check(cancelled.map(try state([chat, task("failed", "07"), ("stop", "cancelled", "user", "08", "09")]), now: now) == .rest,
                  "turns: a cancelled turn drops the failure on show")
            var succeeded = mapper
            check(succeeded.map(try state([chat, task("failed", "07"), ("next", "succeeded", "user", "08", "09")],
                                         messages: [chatText, ("next", "Next answer")]), now: now) == .done(summary: "Next answer", took: 60),
                  "turns: a newly succeeded turn replaces the failure with done")
            var cleared = mapper
            check(cleared.map(try state([chat, task("failed", "07")], cleared: "2026-11-13T08:10:00.000Z"), now: now) == .rest,
                  "turns: clearing the chat drops the parallel failure")

            var finishing = NodStateMapper(doneDuration: 2)
            _ = finishing.map(running, now: now)
            check(finishing.map(try state([chat, task("succeeded", "07")], messages: [chatText, ("task", "Prices dropped")]), now: now)
                  == .done(summary: "Prices dropped", took: 420),
                  "turns: an older parallel task that succeeds shows done with its own summary")

            for source in ["schedule", "event"] {
                var quiet = NodStateMapper(doneDuration: 2)
                _ = quiet.map(try state([chat, ("run", "running", source, "00", nil)], messages: [chatText]), now: now)
                check(quiet.map(try state([chat, ("run", "succeeded", source, "00", "07")], messages: [chatText]), now: now) == .rest,
                      "turns: a quiet \(source) run without a message stays at rest")
                var keepsFailure = mapper
                let bgActivity: [[String: Any]] = [["turnId": "run", "taskId": NSNull(), "title": "Quiet check", "step": NSNull(),
                                                    "site": NSNull(), "since": "2026-11-13T08:08:00.000Z", "doing": "model",
                                                    "background": true]]
                if case .working = keepsFailure.map(try state([chat, task("failed", "07"), ("run", "running", source, "08", nil)],
                                                              messages: [chatText], activity: bgActivity), now: now) {
                    check(keepsFailure.map(try state([chat, task("failed", "07"), ("run", "succeeded", source, "08", "09")],
                                                     messages: [chatText]), now: now) == .failed(message: "Task task broke"),
                          "turns: a quiet \(source) run passing through running does not drop an active failure")
                } else { check(false, "turns: quiet \(source) run shows as working while running") }
            }
            var brief = NodStateMapper(doneDuration: 2)
            _ = brief.map(try state([chat, ("run", "running", "schedule", "00", nil)], messages: [chatText]), now: now)
            check(brief.map(try state([chat, ("run", "succeeded", "schedule", "00", "07")], messages: [chatText, ("run", "Your brief")]),
                             now: now) == .done(summary: "Your brief", took: 420),
                  "turns: a scheduled run with a message shows done")

            // A parallel task that fails while another turn is still running still surfaces once work ends.
            var midWork = NodStateMapper(doneDuration: 2)
            let liveChat: [[String: Any]] = [["turnId": "chat", "taskId": NSNull(), "title": NSNull(), "step": "Writing",
                                              "site": NSNull(), "since": "2026-11-13T08:05:00.000Z", "doing": "model"]]
            _ = midWork.map(try state([task("running", nil), ("chat", "running", "user", "05", nil)], activity: liveChat), now: now)
            if case .working = midWork.map(try state([task("failed", "06"), ("chat", "running", "user", "05", nil)], activity: liveChat), now: now) {
                check(midWork.map(try state([task("failed", "06"), ("chat", "succeeded", "user", "05", "07")],
                                            messages: [chatText]), now: now) == .failed(message: "Task task broke"),
                      "turns: a parallel failure during other work surfaces once that work ends")
                check(midWork.map(try state([task("failed", "06"), ("chat", "succeeded", "user", "05", "07"),
                                             ("after", "succeeded", "user", "08", "09")],
                                            messages: [chatText, ("after", "Fresh")]), now: now) == .done(summary: "Fresh", took: 60),
                      "turns: once shown, a later succeeded turn clears the failure")
            } else { check(false, "turns: running chat stays working while parallel task fails") }

            var both = NodStateMapper(doneDuration: 2)
            _ = both.map(try state([task("running", nil), ("other", "running", "task", "01", nil)]), now: now)
            check(both.map(try state([task("failed", "07"), ("other", "succeeded", "task", "01", "08")], messages: [("other", "All good")]),
                           now: now) == .failed(message: "Task task broke"),
                  "turns: a failure outranks a success in the same snapshot")

            var cold = NodStateMapper()
            check(cold.map(failed, now: now) == .rest, "turns: a parallel failure from before connecting stays quiet")
            var event = NodStateMapper()
            _ = event.map(try state([chat, ("trigger", "running", "event", "00", nil)]), now: now)
            check(event.map(try state([chat, ("trigger", "failed", "event", "00", "07")]), now: now) == .rest,
                  "turns: a failed event turn stays quiet")
        } catch { check(false, "turn fixtures decode: \(error)") }
    }

    /// Fields Nod v0.10.5 (407cc05) added: approval card question, decline label and work; activity recent steps and
    /// scheduleId; chatClearedAt, planningTasks and planningStep.
    static func v0105MappingChecks(now: Date) {
        func edited(_ data: Data, _ change: (inout [String: Any]) -> Void) throws -> NodState {
            var json = try JSONSerialization.jsonObject(with: data) as! [String: Any]
            change(&json)
            return try .decode(JSONSerialization.data(withJSONObject: json))
        }
        do {
            func approvalState(fields: Bool, cardQuestion: String?, decline: String?) throws -> NodState {
                try edited(fixture(approval: "pending")) { json in
                    var messages = json["messages"] as! [[String: Any]]
                    var approval = messages[0]["approval"] as! [String: Any]
                    if !fields { approval["fields"] = [] }
                    approval["cardQuestion"] = cardQuestion; approval["decline"] = decline
                    messages[0]["approval"] = approval
                    messages[0]["work"] = ["kind": "schedule", "id": "00000000-0000-4000-8000-0000000000e1", "title": "Morning brief"]
                    json["messages"] = messages
                }
            }
            var mapper = NodStateMapper()
            if case .needsYou(let approval, _) = mapper.map(try approvalState(fields: true, cardQuestion: " Pause them? ", decline: " Keep them on ")) {
                check(approval.question == "Pause them?" && approval.declineLabel == "Keep them on"
                      && approval.work == NodWork(kind: .schedule, title: "Morning brief"),
                      "v0.10.5: an approval with fields shows Nod's card question, its decline label and its work")
            } else { check(false, "v0.10.5: an approval with fields shows Nod's card question") }
            if case .needsYou(let approval, _) = mapper.map(try approvalState(fields: false, cardQuestion: "Pause them?", decline: " ")) {
                check(approval.question == "Finished" && approval.declineLabel == nil,
                      "v0.10.5: without fields the message text is the question; a blank decline label is nil")
            } else { check(false, "v0.10.5: without fields the message text is the question") }
            if case .needsYou(let approval, _) = mapper.map(try approvalState(fields: true, cardQuestion: "  ", decline: nil)) {
                check(approval.question == "Finished", "v0.10.5: a blank card question falls back to the message text")
            } else { check(false, "v0.10.5: a blank card question falls back to the message text") }

            // Activity: the four newest finished steps with a summary (Nod orders recent newest-first), and its schedule id.
            let schedule = "00000000-0000-4000-8000-0000000000e2"
            let scheduled = try edited(fixture(status: "running", activity: true)) { json in
                var items = json["activity"] as! [[String: Any]]
                items[0]["scheduleId"] = schedule; items[0]["runId"] = "00000000-0000-4000-8000-0000000000e3"
                items[0]["recent"] = (1...6).map { ["id": "r\($0)", "summary": $0 == 2 ? " " : " Step \($0) ", "site": $0 == 1 ? "example.org" : NSNull()] }
                json["activity"] = items
            }
            check(scheduled.activity?.first?.runId?.hasSuffix("e3") == true && scheduled.activity?.first?.recent?.count == 6,
                  "v0.10.5: Activity decodes recent, scheduleId and runId")
            if case .working(let work) = mapper.map(scheduled, now: now) {
                check(work.scheduleID == schedule && work.recent.map(\.id) == ["r1", "r3", "r4", "r5"]
                      && work.recent.first?.summary == "Step 1" && work.recent.first?.site == "example.org",
                      "v0.10.5: working keeps the four newest steps with a summary in server order and the schedule id")
            } else { check(false, "v0.10.5: working keeps recent steps") }

            // Planning: a planning step fills a running turn without activity; planning alone shows as work.
            let planning = { (status: String, step: Any) in
                try edited(fixture(status: status)) { json in json["planningTasks"] = true; json["planningStep"] = step }
            }
            var planner = NodStateMapper()
            if case .working(let work) = planner.map(try planning("running", " Looking at your **calendar** "), now: now) {
                check(work.step == "Looking at your **calendar**" && work.doing == .model, "v0.10.5: a running turn without activity shows the planning step")
            } else { check(false, "v0.10.5: a running turn without activity shows the planning step") }
            if case .working(let work) = planner.map(try planning("succeeded", "Finding first tasks"), now: now) {
                check(work.step == "Finding first tasks" && work.since == now && work.taskID == nil, "v0.10.5: planning tasks without a turn shows as work")
            } else { check(false, "v0.10.5: planning tasks without a turn shows as work") }
            if case .working(let work) = planner.map(try planning("succeeded", "Still planning"), now: now.addingTimeInterval(5)) {
                check(work.since == now, "v0.10.5: planning refresh keeps its original start time")
            } else { check(false, "v0.10.5: planning refresh keeps its original start time") }
            let blankWork = try edited(fixture(approval: "pending")) { json in
                var messages = json["messages"] as! [[String: Any]]
                messages[0]["work"] = ["kind": "task", "id": "t1", "title": "  \n "]
                json["messages"] = messages
            }
            var workMapper = NodStateMapper()
            if case .needsYou(let approval, _) = workMapper.map(blankWork, now: now) {
                check(approval.work == nil, "v0.10.5: blank work title is omitted")
            } else { check(false, "v0.10.5: blank work title is omitted") }
            var bare = NodStateMapper()
            if case .working(let work) = bare.map(try planning("succeeded", NSNull()), now: now) {
                check(work.step == "Planning…", "v0.10.5: planning without a step says Planning…")
            } else { check(false, "v0.10.5: planning without a step says Planning…") }
            var idle = NodStateMapper()
            let notPlanning = try edited(fixture()) { json in json["planningTasks"] = false; json["planningStep"] = "x" }
            check(idle.map(notPlanning, now: now) == .rest, "v0.10.5: planningTasks false stays at rest")

            // A cleared chat starts over: the turn that finished before the clear is not announced.
            var cleared = NodStateMapper()
            _ = cleared.map(try .decode(fixture(status: "running")), now: now)
            let clearedState = try edited(fixture()) { $0["chatClearedAt"] = "2026-11-13T08:10:00.000Z" }
            check(clearedState.chatClearedAt == "2026-11-13T08:10:00.000Z" && cleared.map(clearedState, now: now) == .rest,
                  "v0.10.5: a cleared chat does not announce the old completion")
            var failing = NodStateMapper()
            _ = failing.map(try .decode(fixture(status: "running")), now: now)
            check(failing.map(try .decode(fixture(status: "failed")), now: now) == .failed(message: "Model failed"), "v0.10.5: a failure shows before a clear")
            let clearedFailure = try edited(fixture(status: "failed")) { $0["chatClearedAt"] = "2026-11-13T08:10:00.000Z" }
            check(failing.map(clearedFailure, now: now) == .rest, "v0.10.5: clearing the chat drops the failure on show")
            check(failing.map(clearedFailure, now: now) == .rest, "v0.10.5: the same clear does not reset again")
        } catch { check(false, "v0.10.5 fixtures decode: \(error)") }
    }

    static func configurationChecks() throws {
        let directory = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)
            .appendingPathComponent(".build/client-checks-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let key = String(repeating: "a", count: 43)
        try key.write(to: directory.appendingPathComponent("access-key"), atomically: true, encoding: .utf8)
        let cookie = try NodConfiguration.fromEnvironment(["NOD_DATA_ROOT": directory.path])
        let cookieRequest = try cookie.request(path: "/api/state")
        check(cookie.baseURL.port == 4310 && cookieRequest.value(forHTTPHeaderField: "Cookie") == "nod-access-4310=\(key)" && cookieRequest.value(forHTTPHeaderField: "Authorization") == nil, "access-key file builds Nod port cookie; default port is 4310")
        let bearer = try NodConfiguration.fromEnvironment(["NOD_URL": "http://localhost:5432", "NOD_AUTH_TOKEN": "token", "NOD_DATA_ROOT": "/unavailable"])
        let request = try bearer.request(path: "/api/state")
        check(request.value(forHTTPHeaderField: "Authorization") == "Bearer token" && request.value(forHTTPHeaderField: "Cookie") == nil && request.url?.host == "localhost", "bearer takes precedence over access-key file and preserves host")
        check(bearer.browserURL(path: "https://other.example/vault").host == "localhost" && bearer.browserURL(path: "/vault").path == "/vault", "openNod paths stay on configured server")
        do { _ = try NodConfiguration.fromEnvironment(["NOD_URL": "file:///etc/passwd"]); check(false, "invalid configuration rejected") }
        catch { check(true, "invalid configuration rejected") }
        do { _ = try NodConfiguration.fromEnvironment(["NOD_DATA_ROOT": directory.appendingPathComponent("missing").path]).request(path: "/api/state"); check(false, "missing credentials") }
        catch NodClientError.credentials { check(true, "missing access-key reports credentials") }
    }
}
