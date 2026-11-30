import AppKit
import Foundation

@MainActor public final class NodSession: NodActions {
    public let store: IslandStore
    public let client: NodClient
    private var mapper: NodStateMapper
    private var latest: NodState?
    private var connectionTask: Task<Void, Never>?
    private var refreshTask: Task<Void, Never>?
    private var fetchTask: Task<NodState, Error>?
    private var doneTask: Task<Void, Never>?
    private var retryWait: Task<Void, Never>?
    private var refreshPending = false
    private var generation = 0
    private let reconnectBase: TimeInterval
    private let reconnectCap: TimeInterval
    private let retryBase: TimeInterval
    private let retryCap: TimeInterval

    public init(client: NodClient, store: IslandStore = IslandStore(), doneDuration: TimeInterval = 3,
                reconnectBase: TimeInterval = 0.5, reconnectCap: TimeInterval = 15,
                retryBase: TimeInterval = 1, retryCap: TimeInterval = 30) {
        self.client = client; self.store = store; self.mapper = NodStateMapper(doneDuration: doneDuration)
        self.reconnectBase = max(0.01, reconnectBase)
        self.reconnectCap = max(self.reconnectBase, reconnectCap)
        self.retryBase = max(0.01, retryBase)
        self.retryCap = max(self.retryBase, retryCap)
        store.actions = self
        store.server = client.configuration.baseURL
    }

    deinit { connectionTask?.cancel(); refreshTask?.cancel(); retryWait?.cancel(); fetchTask?.cancel(); doneTask?.cancel() }

    /// Start once after constructing the session; disconnect when its owner stops observing.
    public func start() {
        guard connectionTask == nil else { return }
        store.connecting = true
        let base = reconnectBase, cap = reconnectCap
        connectionTask = Task { [weak self, client] in
            var delay = base
            while !Task.isCancelled {
                let connectedAt = Date()
                do {
                    for try await event in client.events() {
                        guard !Task.isCancelled else { return }
                        switch event {
                        case .connected: self?.requestRefresh()
                        case .update(let type):
                            if NodEvent.refreshing.contains(type) { self?.requestRefresh() }
                        }
                    }
                    if !Task.isCancelled { self?.show(NodClientError.network("Event stream disconnected.")) }
                } catch {
                    if Task.isCancelled { return }
                    self?.show(error)
                }
                if Date().timeIntervalSince(connectedAt) > 30 { delay = base }
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                delay = min(cap, delay * 2)
            }
        }
    }

    /// Opens the event stream again at once (after the Mac wakes, or when the network returns) instead of waiting out
    /// the backoff. The session stays the same: an upload, send or answer on its way completes as usual.
    public func restartStream() {
        connectionTask?.cancel(); connectionTask = nil
        start()
    }

    public func disconnect() {
        generation += 1
        connectionTask?.cancel(); connectionTask = nil
        refreshTask?.cancel(); refreshTask = nil
        retryWait?.cancel(); retryWait = nil
        fetchTask?.cancel(); fetchTask = nil
        doneTask?.cancel(); doneTask = nil
        refreshPending = false
    }

    /// Concurrent refresh requests share one GET; no mutation uses this retry path.
    public func refresh() async throws {
        if let fetchTask { _ = try await fetchTask.value; return }
        let currentGeneration = generation
        let task = Task { [weak self, client] () throws -> NodState in
            do {
                let state = try await client.state()
                try Task.checkCancellation()
                guard let self, self.generation == currentGeneration else { throw CancellationError() }
                self.fetchTask = nil
                self.latest = state
                self.apply(state)
                return state
            } catch {
                if let self, self.generation == currentGeneration {
                    self.fetchTask = nil
                    if !(error is CancellationError) { self.show(error) }
                }
                throw error
            }
        }
        fetchTask = task
        _ = try await task.value
    }

    /// A failed fetch is retried with backoff (retryBase doubling up to retryCap), because the event
    /// stream may stay connected and quiet. A new request or event cuts the wait short. This also covers
    /// 401 and missing credentials: Nod may restart with a new key, and the cap keeps it to a few GETs a minute.
    private func requestRefresh() {
        refreshPending = true
        retryWait?.cancel()
        guard refreshTask == nil else { return }
        let currentGeneration = generation
        refreshTask = Task { [weak self] in
            await Task.yield()
            var delay = self?.retryBase ?? 1
            while !Task.isCancelled, let self, self.generation == currentGeneration, self.refreshPending {
                self.refreshPending = false
                do { try await self.refresh(); delay = self.retryBase }
                catch {
                    if error is CancellationError || self.refreshPending { continue }
                    let wait = Task<Void, Never> { _ = try? await Task.sleep(for: .seconds(delay)) }
                    self.retryWait = wait
                    await wait.value
                    if self.retryWait == wait { self.retryWait = nil }
                    // Slept the full time: try again. Cancelled: a new request already set refreshPending.
                    if !wait.isCancelled { self.refreshPending = true }
                    delay = min(self.retryCap, delay * 2)
                }
            }
            if self?.generation == currentGeneration { self?.refreshTask = nil }
        }
    }

    /// After a change: a fetch already in flight predates it, so wait that out and then fetch again.
    private func refreshAfterChange(_ started: Int) {
        guard started == generation else { return }
        let older = fetchTask
        Task { [weak self] in
            if let older { _ = try? await older.value }
            guard let self, self.generation == started else { return }
            self.requestRefresh()
        }
    }

    private func apply(_ state: NodState) {
        store.connecting = false
        store.state = mapper.map(state)
        store.answer = mapper.answer(state)
        if case .done = store.state {
            guard doneTask == nil else { return }
            doneTask = Task { [weak self] in
                guard let duration = self?.mapper.doneDuration else { return }
                do { try await Task.sleep(for: .seconds(duration)) } catch { return }
                guard let self, let latest = self.latest else { return }
                self.store.state = self.mapper.map(latest)
                self.doneTask = nil
            }
        } else { doneTask?.cancel(); doneTask = nil }
    }

    private func show(_ error: Error) {
        store.connecting = false
        doneTask?.cancel(); doneTask = nil
        // Plain words that name the address nodch tried, not environment variables.
        store.state = .offline(reason: ConnectionCheck(error: error, sentCredential: client.configuration.sendsCredential)
            .message(address: client.configuration.baseURL))
    }

    // Every mutation remembers the generation it started in. One that comes back after `disconnect` (Settings saved
    // another server) neither refreshes nor writes the shared store: the new session owns it now.

    public func send(prompt: String, attachments: [NodAttachment]) async throws {
        let started = generation
        do { _ = try await client.send(prompt: prompt, attachments: attachments); refreshAfterChange(started) }
        catch { handleActionError(error, started); throw error }
    }

    public func upload(file: URL) async throws -> NodAttachment {
        let started = generation
        let attachment: NodAttachment
        do { attachment = try await client.upload(file: file) }
        catch { handleActionError(error, started); throw error }
        // Uploaded to the server nodch has just left: the new one doesn't know it, so it never joins a prompt.
        guard started == generation else {
            throw NodClientError.configuration("nodch switched to another Nod while this file was uploading. Drop it again.")
        }
        return attachment
    }

    public func answer(approval: PendingApproval, approved: Bool) async throws {
        let started = generation
        do { _ = try await client.answer(approval: approval, approved: approved); refreshAfterChange(started) }
        catch let error as NodClientError { try await handleAnswerError(error, started) }
    }

    public func answer(question: NodAnswer, choices: [NodQuestion.Choice], text: String) async throws {
        let started = generation
        let gone: Set<Int> = question.question?.interactionID != nil ? [404] : []
        do { _ = try await client.answer(question: question, choices: choices, text: text); refreshAfterChange(started) }
        catch let error as NodClientError { try await handleAnswerError(error, started, gone: gone) }
    }

    /// Dismisses the open question once. A 409 or 404 means it is already gone: state is fetched again, nothing repeats.
    public func dismiss(question: NodAnswer) async throws {
        let started = generation
        do { try await client.dismiss(question: question); refreshAfterChange(started) }
        catch let error as NodClientError { try await handleAnswerError(error, started, gone: [404]) }
    }

    /// A 409 means the approval or question is gone (Nod: `question_unavailable` for questions); `gone` adds statuses
    /// that mean the same for one action.
    private func handleAnswerError(_ error: NodClientError, _ started: Int, gone: Set<Int> = []) async throws -> Never {
        guard started == generation else { throw error }
        let isGone: Bool = switch error {
        case .conflict: true
        case .http(let status, _): gone.contains(status)
        default: false
        }
        if isGone {
            // Wait out any older snapshot, then fetch after the conflict. Never repeat the POST.
            if let fetchTask { _ = try? await fetchTask.value }
            if started == generation { try? await refresh() }
        } else { handleActionError(error, started) }
        throw error
    }

    public func stop(_ scope: StopScope) async throws {
        let started = generation
        do { try await client.stop(scope); refreshAfterChange(started) }
        catch { handleActionError(error, started); throw error }
    }

    private func handleActionError(_ error: Error, _ started: Int) {
        guard started == generation else { return }
        if let error = error as? NodClientError {
            switch error {
            case .unauthorized, .credentials, .network: show(error)
            default: break
            }
        }
    }

    public func openNod(path: String?) {
        let workspace = NSWorkspace.shared
        let appURL = workspace.urlForApplication(withBundleIdentifier: "dev.nod.desktop")
        // The app keeps its own server setting: a plain open follows the person's choice (Settings › Open Nod in); an
        // open for what the card shows goes to the browser, at the server nodch uses.
        let plan = OpenTarget.saved(UserDefaults.standard)
            .plan(path: path, configuration: client.configuration, appInstalled: appURL != nil)
        switch plan {
        case .browser(let url):
            workspace.open(url)
        case .app(let fallbackURL):
            guard let appURL else { workspace.open(fallbackURL); return }
            let configuration = NSWorkspace.OpenConfiguration()
            configuration.activates = true
            workspace.openApplication(at: appURL, configuration: configuration) { app, error in
                if app == nil || error != nil {
                    Task { @MainActor in NSWorkspace.shared.open(fallbackURL) }
                }
            }
        }
    }
}
