import Foundation
import NodchCore

extension ClientChecks {
    nonisolated static let questionID = "00000000-0000-4000-8000-000000000012"
    nonisolated static let soonID = "00000000-0000-4000-8000-0000000000c1"
    nonisolated static let laterID = "00000000-0000-4000-8000-0000000000c2"
    /// Upper case on purpose: nodch sends it lower case, as Nod's routes expect.
    nonisolated static let interactionID = "00000000-0000-4000-8000-0000000000F1"

    // Matches Message and AppState in src/shared/contracts.ts at Nod v0.10.8 (c377119). A turn waiting on a question has
    // status "waiting" (src/server/answer-choices.ts `pendingAnswerChoicesSql`). `interaction`: the status of the
    // question's card interaction, nil for an older Nod without one.
    nonisolated static func answerFixture(pending: Bool? = true, listed: Bool = false, running: Bool = true,
                                          interaction: String? = nil, interactionID: String = interactionID) -> Data {
        let flag = (pending.map { ",\"answerChoicesPending\":\($0)" } ?? "")
            + (interaction.map { ",\"interaction\":{\"id\":\"\(interactionID)\",\"status\":\"\($0)\",\"selectedOptionIds\":[]}" } ?? "")
        let message = { (id: String, turn: String, at: String, text: String, extra: String) in
            "{\"id\":\"00000000-0000-4000-8000-0000000000\(id)\",\"role\":\"assistant\",\"text\":\"\(text)\",\"turnId\":\"00000000-0000-4000-8000-0000000000\(turn)\",\"createdAt\":\"2026-11-13T08:\(at):00.000Z\",\"attachments\":[]\(extra)}"
        }
        let messages = [
            message("10", "a1", "00", "Older answer", ""),
            "{\"id\":\"00000000-0000-4000-8000-000000000011\",\"role\":\"user\",\"text\":\"When should I book it?\",\"turnId\":\"00000000-0000-4000-8000-0000000000a2\",\"createdAt\":\"2026-11-13T08:01:00.000Z\",\"attachments\":[]}",
            message("12", "a2", "02", "## When?\\n\\nI can book **today** or later.", ",\"answerChoices\":{\"options\":[{\"id\":\"\(soonID)\",\"label\":\"Tomorrow\",\"description\":\"Friday morning\"},{\"id\":\"\(laterID)\",\"label\":\"Later\",\"description\":\"later\"}],\"multiple\":true}\(flag)"),
            // An approval card is shown as needsYou, not as the answer.
            message("13", "a2", "03", "Pause proactive notifications?", ",\"approval\":{\"id\":\"00000000-0000-4000-8000-000000000004\",\"state\":\"done\",\"title\":\"Pause\",\"app\":\"Nod\",\"slug\":\"nod\"}"),
            message("14", "a2", "04", " \\n ", ""),
            message("15", "a3", "05", "Half-writ", ""),
            // Listed last but older: createdAt decides, not the list position.
            message("16", "a1", "00", "Oldest, listed last", ""),
        ].joined(separator: ",")
        let turns = [("a1", "succeeded"), ("a2", "waiting"), ("a3", running ? "running" : "succeeded")].map { id, status in
            "{\"id\":\"00000000-0000-4000-8000-0000000000\(id)\",\"status\":\"\(status)\",\"source\":\"user\",\"createdAt\":\"2026-11-13T08:00:00.000Z\",\"finishedAt\":null,\"error\":null}"
        }.joined(separator: ",")
        return Data("""
        {"threadId":"00000000-0000-4000-8000-000000000001","hasEarlierMessages":false,"pendingAnswerChoiceMessageIds":[\(listed ? "\"\(questionID)\"" : "")],"messages":[\(messages)],"turns":[\(turns)],"activity":[],"configuration":{"llmReady":true},"futureField":{"unknown":1}}
        """.utf8)
    }

    static func answerMappingChecks() {
        do {
            let state = try NodState.decode(answerFixture())
            let question = state.messages.first { $0.id == questionID }
            check(question?.answerChoices?.options?.first?.description == "Friday morning" && question?.answerChoices?.multiple == true && question?.answerChoicesPending == true && question?.createdAt == "2026-11-13T08:02:00.000Z" && state.pendingAnswerChoiceMessageIds == [], "state decodes answerChoices, answerChoicesPending, createdAt and pendingAnswerChoiceMessageIds")
            check((try? NodState.decode(fixture(approval: "pending"))) != nil, "state without answer fields still decodes")

            let mapper = NodStateMapper()
            let answer = mapper.answer(state)
            check(answer?.id == questionID && answer?.text == "## When?\n\nI can book **today** or later." && abs((answer?.at.timeIntervalSince1970 ?? 0) - 1794556920) < 0.01, "answer is the newest finished assistant text in full; approval, blank and running-turn messages are skipped")
            check(answer?.question == NodQuestion(choices: [.init(id: soonID, label: "Tomorrow", detail: "Friday morning"), .init(id: laterID, label: "Later", detail: "later")], multiple: true), "a pending question carries its choices")
            check(mapper.answer(try .decode(answerFixture(running: false)))?.text == "Half-writ", "the running turn's answer shows once the turn finished")
            let answered = mapper.answer(try .decode(answerFixture(pending: false))), unflagged = mapper.answer(try .decode(answerFixture(pending: nil)))
            check(answered?.id == questionID && answered?.question == nil && unflagged?.question == nil, "an answered question has no question")
            check(mapper.answer(try .decode(answerFixture(pending: nil, listed: true)))?.question?.choices.count == 2, "pendingAnswerChoiceMessageIds alone marks the question open")
            // The newest message's date parses with and without fractional seconds (2026-11-13T09:41:00Z = 1794562860).
            let newest = "2026-11-13T09:41:00"
            let fixtureText = String(decoding: answerFixture(), as: UTF8.self).replacingOccurrences(of: "2026-11-13T08:02:00.000Z", with: newest)
            for (suffix, expected) in [("Z", 1794562860.0), (".123Z", 1794562860.123)] {
                let dated = mapper.answer(try .decode(Data(fixtureText.replacingOccurrences(of: newest, with: newest + suffix).utf8)))
                check(dated?.id == questionID && abs((dated?.at.timeIntervalSince1970 ?? 0) - expected) < 0.01, "answer date parses \(newest + suffix)")
            }
            check(mapper.answer(try .decode(fixture(status: "running"))) == nil, "no answer while the only one belongs to a running turn")
            var done = NodStateMapper()
            _ = done.map(try .decode(fixture(status: "running")))
            check(done.map(try .decode(fixture())) == .done(summary: "Finished"), "done summary stays the full last text of the turn")

            // Card interactions (Nod v0.10.5): only an open one keeps the question open and names its id.
            let open = mapper.answer(try .decode(answerFixture(interaction: "open")))
            check(open?.question?.interactionID == interactionID && open?.question?.choices.count == 2,
                  "interaction: an open card interaction keeps the question and names its id")
            check(mapper.answer(state)?.question?.interactionID == nil, "interaction: without one (older Nod) the question has no interaction id")
            for status in ["selected", "fulfilled", "superseded", "expired", "cancelled"] {
                let closed = mapper.answer(try .decode(answerFixture(pending: true, listed: true, interaction: status)))
                check(closed?.id == questionID && closed?.question == nil,
                      "interaction: a \(status) interaction closes the question despite answerChoicesPending and the pending list")
            }
            presentationMappingChecks()
            askUserMappingChecks()
            openQuestionChecks()
        } catch { check(false, "answer fixtures decode: \(error)") }
    }

    /// A card Nod sends without text (`Message.presentation`): nodch summarizes title, caption and verdict.
    static func presentationMappingChecks() {
        func cardState(_ presentation: String, text: String = "", turn: String = "succeeded") -> String {
            let id = "00000000-0000-4000-8000-0000000000"
            return """
            {"threadId":"\(id)01","messages":[{"id":"\(id)20","role":"assistant","text":"Earlier","turnId":"\(id)a0","createdAt":"2026-11-13T07:00:00.000Z"},{"id":"\(id)21","role":"assistant","text":"\(text)","turnId":"\(id)a1","createdAt":"2026-11-13T08:00:00.000Z","presentation":\(presentation),"work":{"kind":"task","id":"\(id)e1","title":"Flight watch"}}],"turns":[{"id":"\(id)a1","status":"\(turn)","source":"user","createdAt":"2026-11-13T08:00:00.000Z","finishedAt":null,"error":null}],"activity":[]}
            """
        }
        do {
            let mapper = NodStateMapper()
            let compare = #"{"type":"compare","title":" Which laptop? ","columns":[{"label":"A"}],"rows":[],"verdict":"Take the Air.","note":"Prices from today."}"#
            let card = mapper.answer(try .decode(Data(cardState(compare).utf8)))
            check(card?.id.hasSuffix("21") == true && card?.hasRichCard == true && card?.work == NodWork(kind: .task, title: "Flight watch")
                  && card?.text == "**Which laptop?**\n\nTake the Air.\n\nPrices from today." && card?.cardTitle == nil,
                  "presentation: a card without text becomes a short Markdown summary; the title is its heading, not cardTitle")
            let caption = mapper.answer(try .decode(Data(cardState(#"{"type":"facts","title":{"odd":1},"caption":"Three facts"}"#).utf8)))
            check(caption?.text == "Three facts" && caption?.cardTitle == nil, "presentation: a caption alone is enough; a title of another shape is ignored")
            let empty = mapper.answer(try .decode(Data(cardState(#"{"type":"items","title":"  ","items":[]}"#).utf8)))
            check(empty?.text == "Earlier" && empty?.hasRichCard == false, "presentation: a card without usable text is skipped as blank")
            let odd = mapper.answer(try .decode(Data(cardState(#"["not","a","card"]"#).utf8)))
            check(odd?.text == "Earlier", "presentation: a presentation of another shape still decodes and is skipped")
            let texted = mapper.answer(try .decode(Data(cardState(#"{"type":"draft","title":"Reply"}"#, text: "Here is the draft.").utf8)))
            check(texted?.text == "Here is the draft." && texted?.hasRichCard == true && texted?.cardTitle == "Reply",
                  "presentation: Nod's own text wins over the summary, and the card's title comes along")
            for title in [#""  ""#, #"{"odd":1}"#, "null"] {
                let untitled = mapper.answer(try .decode(Data(cardState(#"{"type":"items","title":\#(title),"items":[]}"#, text: "Pick one.").utf8)))
                check(untitled?.hasRichCard == true && untitled?.cardTitle == nil, "presentation: a card title \(title) leaves cardTitle nil")
            }
            var done = NodStateMapper()
            _ = done.map(try .decode(Data(cardState(compare, turn: "running").utf8)))
            if case .done(let summary, _) = done.map(try .decode(Data(cardState(compare).utf8))) {
                check(summary?.hasPrefix("**Which laptop?**") == true, "presentation: done names the card's summary")
            } else { check(false, "presentation: done names the card's summary") }
        } catch { check(false, "presentation fixtures decode: \(error)") }
    }

    /// Nod v0.10.8 (c377119) `ask_user` with a card: the question message carries its text, a `presentation` (`items`
    /// or `compare`; flights arrive as items), the choices, `answerChoicesPending` and an open interaction.
    nonisolated static func askUserFixture(card: String = "items", interaction: String = "open") -> Data {
        let id = "00000000-0000-4000-8000-0000000000"
        let presentation = card == "compare"
            ? #"{"type":"compare","title":" Which **laptop**? ","columns":[{"label":"Air"},{"label":"Pro"}],"rows":[]}"#
            : #"{"type":"items","title":"Flights to *Lisbon*","items":[{"title":"TP 1"},{"title":"LH 2"}]}"#
        return Data("""
        {"threadId":"\(id)01","pendingAnswerChoiceMessageIds":[],"messages":[{"id":"\(questionID)","role":"assistant","text":"Which one should I book?","turnId":"\(id)a2","createdAt":"2026-11-13T08:02:00.000Z","presentation":\(presentation),"answerChoices":{"options":[{"id":"\(soonID)","label":"TP 1"},{"id":"\(laterID)","label":"LH 2"}],"multiple":false},"answerChoicesPending":true,"interaction":{"id":"\(interactionID)","status":"\(interaction)"}}],"turns":[{"id":"\(id)a2","status":"waiting","source":"user","createdAt":"2026-11-13T08:00:00.000Z","finishedAt":null,"error":null}],"activity":[]}
        """.utf8)
    }

    static func askUserMappingChecks() {
        do {
            for (card, title) in [("items", "Flights to Lisbon"), ("compare", "Which laptop?")] {
                var mapper = NodStateMapper()
                if case .asks(let asked) = mapper.map(try .decode(askUserFixture(card: card))) {
                    check(asked.id == questionID && asked.text == "Which one should I book?" && asked.hasRichCard && asked.cardTitle == title
                          && asked.question?.interactionID == interactionID && asked.question?.choices.map(\.label) == ["TP 1", "LH 2"],
                          "ask_user: a question with a \(card) card asks with its text, plain card title and interaction")
                } else { check(false, "ask_user: a question with a \(card) card maps to asks") }
            }
            var closed = NodStateMapper()
            check(closed.map(try .decode(askUserFixture(interaction: "selected"))) == .rest,
                  "ask_user: a closed interaction closes the card question")
        } catch { check(false, "ask_user fixtures decode: \(error)") }
    }

    /// A question from a parallel task stays open after a newer plain answer from another turn.
    static func openQuestionChecks() {
        func state(pending: Bool = true, interaction: String = "open") throws -> NodState {
            let id = "00000000-0000-4000-8000-0000000000"
            return try .decode(Data("""
            {"threadId":"\(id)01","messages":[{"id":"\(questionID)","role":"assistant","text":"Which day?","turnId":"\(id)a2","createdAt":"2026-11-13T08:02:00.000Z","answerChoices":{"options":[{"id":"\(soonID)","label":"Friday"}],"multiple":false},"answerChoicesPending":\(pending),"interaction":{"id":"\(interactionID)","status":"\(interaction)"},"work":{"kind":"task","id":"\(id)e1","title":"Trip"}},{"id":"\(id)30","role":"assistant","text":"Your inbox is clear.","turnId":"\(id)a3","createdAt":"2026-11-13T08:05:00.000Z"}],"turns":[{"id":"\(id)a2","status":"waiting","source":"task","createdAt":"2026-11-13T08:00:00.000Z","finishedAt":null,"error":null},{"id":"\(id)a3","status":"succeeded","source":"user","createdAt":"2026-11-13T08:04:00.000Z","finishedAt":"2026-11-13T08:05:00.000Z","error":null}],"activity":[]}
            """.utf8))
        }
        do {
            var mapper = NodStateMapper()
            let open = try state()
            if case .asks(let asked) = mapper.map(open) {
                check(asked.id == questionID && asked.question?.interactionID == interactionID && asked.work == NodWork(kind: .task, title: "Trip"),
                      "open question: an older task question still asks after a newer plain answer")
            } else { check(false, "open question: an older task question still asks after a newer plain answer") }
            let latest = mapper.answer(open)
            check(latest?.id.hasSuffix("30") == true && latest?.question == nil, "open question: the latest answer stays Nod's newest message")
            for (name, closed) in [("a selected interaction", try state(interaction: "selected")), ("a cleared pending flag", try state(pending: false))] {
                var fresh = mapper
                check(fresh.map(closed) == .rest, "open question: \(name) stops asking")
            }
        } catch { check(false, "open question fixtures decode: \(error)") }
    }

    /// The `ask_user` card question answers through its interaction: one pick posts once to the select route.
    static func askUserSelectChecks(session: NodSession) async throws {
        let picked = Data(#"{"interactionId":"00000000-0000-4000-8000-0000000000f1","status":"selected","selectedOptionIds":["x"],"alreadySelected":false,"submitted":{"threadId":"thread","turnId":"turn","messageId":"message"}}"#.utf8)
        ClientStub.configure { request in .init(body: request.httpMethod == "POST" ? picked : askUserFixture()) }
        try await session.refresh()
        guard case .asks(let asked) = session.store.state, let choice = asked.question?.choices.first else {
            check(false, "ask_user: the session shows the card question"); return
        }
        ClientStub.configure { request in .init(body: request.httpMethod == "POST" ? picked : askUserFixture(interaction: "selected")) }
        try await session.answer(question: asked, choices: [choice], text: "")
        let posts = ClientStub.requests.filter { $0.httpMethod == "POST" }
        let body = posts.first.map { try? JSONSerialization.jsonObject(with: requestBody($0)) as? [String: Any] } ?? nil
        check(posts.map { $0.url?.path } == ["/api/interactions/\(interactionID.lowercased())/select"] && body?["optionIds"] as? [String] == [soonID],
              "ask_user: a pick on the card question posts once to the interaction's select route")
        try await eventually { ClientStub.requests.contains { $0.url?.path == "/api/state" } }
    }

    static func answerChecks() async throws {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [ClientStub.self]
        let transport = URLSession(configuration: configuration)
        defer { transport.invalidateAndCancel() }
        let client = NodClient(configuration: .init(credential: .bearer("fixture")), session: transport)
        let session = NodSession(client: client)
        defer { session.disconnect() }
        let state = answerFixture()
        let submission = Data("{\"threadId\":\"thread\",\"turnId\":\"turn\",\"messageId\":\"message\"}".utf8)
        ClientStub.configure { request in .init(body: request.httpMethod == "POST" ? submission : state) }
        try await session.refresh()
        guard let answer = session.store.answer, let question = answer.question else {
            check(false, "session publishes the answer on refresh"); return
        }
        check(answer.id == questionID, "session publishes the answer on refresh")
        let soon = question.choices[0], later = question.choices[1]

        // Nod v0.10.8 (c377119) src/server/thread.ts: only picks → text == choiceAnswerText(picks); picks + custom →
        // writtenAnswer(picks, text) is nonempty; custom only → nonempty text. All need replyToMessageId.
        let cases: [(String, [NodQuestion.Choice], String, String, [String]?, Bool?)] = [
            ("only picks", [later, soon], "", "Tomorrow: Friday morning\nLater", [soonID, laterID], nil),
            ("picks and own words", [soon], "  At 9, please \n", "Tomorrow: Friday morning\nAt 9, please", [soonID], true),
            ("only own words", [], " At 9 ", "At 9", nil, true),
        ]
        for (name, choices, text, expected, ids, custom) in cases {
            ClientStub.configure { request in .init(body: request.httpMethod == "POST" ? submission : state) }
            try await session.answer(question: answer, choices: choices, text: text)
            let posts = ClientStub.requests.filter { $0.httpMethod == "POST" }
            guard posts.count == 1, posts[0].url?.path == "/api/messages",
                  let json = try JSONSerialization.jsonObject(with: requestBody(posts[0])) as? [String: Any] else {
                check(false, "question answer \(name): one POST /api/messages"); continue
            }
            let selection = json["questionAnswer"] as? [String: Any] ?? [:]
            let id = json["clientMessageId"] as? String ?? ""
            check(json["text"] as? String == expected && json["replyToMessageId"] as? String == questionID
                  && selection["choiceIds"] as? [String] == ids && selection["custom"] as? Bool == custom
                  && selection.count == (ids == nil ? 0 : 1) + (custom == nil ? 0 : 1)
                  && json["approvalAnswer"] == nil && UUID(uuidString: id) != nil && id == id.lowercased(),
                  "question answer \(name): text, replyToMessageId and questionAnswer as Nod's web app sends them")
            try await eventually { ClientStub.requests.contains { $0.url?.path == "/api/state" } }
        }

        let single = NodAnswer(id: questionID, text: answer.text, at: answer.at, question: NodQuestion(choices: question.choices, multiple: false))
        let invalid: [(String, NodAnswer, [NodQuestion.Choice], String)] = [
            ("no pick and blank text", answer, [], " \n "),
            ("a pick Nod did not offer", answer, [.init(id: "00000000-0000-4000-8000-0000000000ff", label: "Other")], ""),
            ("two picks on a single-choice question", single, [soon, later], ""),
            ("a pick and own words on a single-choice question", single, [soon], "and more"),
            ("a message without an open question", NodAnswer(id: questionID, text: "Done", at: answer.at), [soon], ""),
        ]
        for (name, target, choices, text) in invalid {
            ClientStub.configure { _ in .init(body: submission) }
            do { try await session.answer(question: target, choices: choices, text: text); check(false, "question answer with \(name) is rejected") }
            catch NodClientError.invalidInput { check(!ClientStub.requests.contains { $0.httpMethod == "POST" }, "question answer with \(name) sends nothing") }
        }

        ClientStub.configure { request in
            request.httpMethod == "POST"
                ? .init(status: 409, body: Data("{\"code\":\"question_unavailable\",\"error\":\"This question is no longer waiting for an answer.\"}".utf8))
                : .init(body: answerFixture(pending: false))
        }
        do { try await session.answer(question: answer, choices: [soon], text: ""); check(false, "409 question_unavailable") }
        catch NodClientError.conflict(let reason) {
            let requests = ClientStub.requests
            check(reason.contains("no longer waiting") && requests.filter { $0.httpMethod == "POST" }.count == 1
                  && requests.filter { $0.url?.path == "/api/state" }.count == 1 && session.store.answer?.question == nil,
                  "409 question_unavailable throws conflict, refreshes state and never repeats the answer")
        }
        try await interactionChecks(session: session, client: client, base: answer)
        try await dismissChecks(session: session, client: client, base: answer)
        try await askUserSelectChecks(session: session)
    }

    /// Picks without own words on an open card interaction go to `POST /api/interactions/:id/select` (Nod v0.10.8
    /// src/server/app.ts), once; everything else still answers with `POST /api/messages`.
    static func interactionChecks(session: NodSession, client: NodClient, base: NodAnswer) async throws {
        guard let choices = base.question?.choices else { check(false, "interaction: base question"); return }
        let soon = choices[0], later = choices[1]
        func asked(_ interaction: String?) -> NodAnswer {
            var answer = base; answer.question?.interactionID = interaction; return answer
        }
        let state = answerFixture(interaction: "open")
        let submitted = #"{"interactionId":"00000000-0000-4000-8000-0000000000f1","status":"selected","selectedOptionIds":["x"],"alreadySelected":false,"submitted":{"threadId":"thread","turnId":"turn","messageId":"message"}}"#
        let path = "/api/interactions/\(interactionID.lowercased())/select"
        let posts = { ClientStub.requests.filter { $0.httpMethod == "POST" } }

        ClientStub.configure { request in .init(body: request.httpMethod == "POST" ? Data(submitted.utf8) : state) }
        let sent = try await client.answer(question: asked(interactionID), choices: [later, soon], text: "")
        let body = posts().first.map { try? JSONSerialization.jsonObject(with: requestBody($0)) as? [String: Any] } ?? nil
        check(posts().count == 1 && posts()[0].url?.path == path && body?.count == 1 && body?["optionIds"] as? [String] == [soonID, laterID]
              && sent?.messageId == "message",
              "interaction: picks without words post once to the interaction's select route, in question order")

        ClientStub.configure { request in
            .init(body: request.httpMethod == "POST" ? Data(#"{"interactionId":"x","status":"selected","selectedOptionIds":["x"],"alreadySelected":true}"#.utf8) : state)
        }
        let again = try await client.answer(question: asked(interactionID), choices: [soon], text: "")
        check(again == nil && posts().count == 1, "interaction: alreadySelected without submitted succeeds with nothing new sent")

        ClientStub.configure { request in .init(body: request.httpMethod == "POST" ? Data(submitted.utf8) : state) }
        try await session.answer(question: asked(interactionID), choices: [soon], text: "")
        check(posts().map { $0.url?.path } == [path], "interaction: the session selects through the interaction once")
        try await eventually { ClientStub.requests.contains { $0.url?.path == "/api/state" } }

        let message = Data("{\"threadId\":\"thread\",\"turnId\":\"turn\",\"messageId\":\"message\"}".utf8)
        for (name, target, picks, text) in [("picks with own words", asked(interactionID), [soon], "at 9"),
                                            ("own words only", asked(interactionID), [], "at 9"),
                                            ("an interaction id that is not a UUID", asked("not-a-uuid"), [soon], "")]
            as [(String, NodAnswer, [NodQuestion.Choice], String)] {
            ClientStub.configure { request in .init(body: request.httpMethod == "POST" ? message : state) }
            _ = try await client.answer(question: target, choices: picks, text: text)
            check(posts().map { $0.url?.path } == ["/api/messages"], "interaction: \(name) answers with /api/messages")
        }

        for (status, code) in [(409, "interaction_closed"), (409, "interaction_expired")] {
            ClientStub.configure { request in
                request.httpMethod == "POST"
                    ? .init(status: status, body: Data("{\"error\":\"This card is no longer open for selection.\",\"code\":\"\(code)\"}".utf8))
                    : .init(body: answerFixture(interaction: "expired"))
            }
            do { try await session.answer(question: asked(interactionID), choices: [soon], text: ""); check(false, "interaction: \(code) throws") }
            catch NodClientError.conflict {
                check(posts().count == 1 && ClientStub.requests.filter { $0.url?.path == "/api/state" }.count == 1
                      && session.store.answer?.question == nil,
                      "interaction: \(code) throws conflict, refreshes state and never repeats the selection")
            }
        }
    }

    /// Dismiss posts `{}` once: to the open interaction, else to the message. Ids that are not UUIDs send nothing; a
    /// 409 or 404 refreshes state and is not retried.
    static func dismissChecks(session: NodSession, client: NodClient, base: NodAnswer) async throws {
        func asked(_ interaction: String?, id: String = questionID) -> NodAnswer {
            var answer = base; answer.id = id; answer.question?.interactionID = interaction; return answer
        }
        let posts = { ClientStub.requests.filter { $0.httpMethod == "POST" } }
        let ok = Data("{\"ok\":true}".utf8), state = answerFixture(pending: false)
        for (name, target, path) in [("an open interaction", asked(interactionID), "/api/interactions/\(interactionID.lowercased())/dismiss"),
                                     ("a question without interaction", asked(nil, id: questionID.uppercased()), "/api/messages/\(questionID)/dismiss")] {
            ClientStub.configure { request in .init(body: request.httpMethod == "POST" ? ok : state) }
            try await session.dismiss(question: target)
            let body = posts().first.map { String(decoding: requestBody($0), as: UTF8.self) }
            check(posts().map { $0.url?.path } == [path] && body == "{}", "dismiss: \(name) posts {} once to \(path)")
            try await eventually { ClientStub.requests.contains { $0.url?.path == "/api/state" } }
        }
        for (name, target) in [("an interaction id that is not a UUID", asked("../thread")),
                               ("a message id that is not a UUID", asked(nil, id: "message-1")),
                               ("a message without an open question", NodAnswer(id: questionID, text: "Done", at: base.at))] {
            ClientStub.configure { _ in .init(body: ok) }
            do { try await session.dismiss(question: target); check(false, "dismiss: \(name) is refused") }
            catch NodClientError.invalidInput { check(posts().isEmpty, "dismiss: \(name) is refused and sends nothing") }
        }
        for status in [409, 404] {
            ClientStub.configure { request in
                request.httpMethod == "POST" ? .init(status: status, body: Data("{\"error\":\"Gone.\"}".utf8)) : .init(body: state)
            }
            do { try await session.dismiss(question: asked(interactionID)); check(false, "dismiss: HTTP \(status) throws") }
            catch let error as NodClientError {
                let requests = ClientStub.requests
                check(error == (status == 409 ? .conflict("Gone.") : .http(404, "Gone.")) && posts().count == 1
                      && requests.filter { $0.url?.path == "/api/state" }.count == 1 && session.store.answer?.question == nil,
                      "dismiss: HTTP \(status) refreshes state, throws and is never retried")
            }
        }
        ClientStub.configure { request in .init(status: 500, body: Data("{\"error\":\"Boom\"}".utf8)) }
        do { try await session.dismiss(question: asked(interactionID)); check(false, "dismiss: HTTP 500 throws") }
        catch { check(posts().count == 1 && !ClientStub.requests.contains { $0.url?.path == "/api/state" }, "dismiss: HTTP 500 throws without retry or refresh") }
    }
}
