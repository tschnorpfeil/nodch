# Real Nod client contract

Run from the nodch repository with Swift 6.4 command-line tools, Node >=24.21,
Docker, curl and git:

```sh
scripts/contract.sh
```

The script clones **unmodified Nod `c3771194929c3579e9d57acdf2145a773ab3fda0` (`nod-v0.10.8`)** into
`$TMPDIR/nodch-contract/nod` (falling back to `/tmp/nodch-contract`). It refuses a
modified checkout. Dependencies are installed with `npx -y pnpm@10.34.5`; nothing
is installed globally. Package-manager caches, per-run data and logs stay below
that cache directory. It starts its own disposable PostgreSQL 17 container,
a minimal Python workspace container with networking disabled, Nod's original
`src/server/index.ts` and a loopback-only OpenAI-compatible model stub. The model
and Nod server default to ports 14311 and 14310. Override them with
`NODCH_STUB_PORT` and `NODCH_CONTRACT_PORT` if needed.

Nod runs with an isolated environment and a disposable vault key. No real model
keys, connected accounts, browser container, voice models or paid services are
needed. The stub calls Nod's real `memory` tool (renamed from
`manage_personal_context` in Nod v0.10.x) with
`notification_preferences_update {proactivePaused:true}`. Its trust response
requires confirmation; its confirmation response satisfies Nod's strict
`{text, question, action, decline}` schema. Nod creates and executes the
approval itself. No database rows, server source, adapters or approval services
are replaced by the fixture.

`NodchContract` uses the production `NodClient` and `NodSession` to assert:

- Anonymous state request returns 401; access-key cookie returns 200.
- SSE connects and fetches the initial state.
- Uploading a small text file returns its Artifact; sending its `attachmentIds`
  with empty text is accepted. GET state retains the attachment on that message.
- SSE plus state exposes `.needsYou` for the stub's approval scenario.
- Explicit approval is accepted; a second explicit answer returns 409.
- Stop is accepted; the pinned Nod checkout remains clean.

A trap stops both processes and removes only this run's two containers, including
on failure or Ctrl-C. Data and logs remain in the printed `run.*` directory for
inspection. Nod may log its own shutdown/resource or PostgreSQL deprecation
warnings; failed contract assertions still cause a nonzero exit. To inspect the
checkout independently:

```sh
git -C "${TMPDIR:-/tmp}/nodch-contract/nod" rev-parse HEAD
git -C "${TMPDIR:-/tmp}/nodch-contract/nod" status --porcelain
```

## Live Nod and nodch for a screenshot

Keep this command running in a terminal:

```sh
scripts/contract.sh --serve
```

It prints a browser access link and the exact `NOD_URL` and `NOD_DATA_ROOT` for
that run. Open the printed access link in the default browser; the fragment sets
Nod's browser cookie. Send any prompt in Nod to create a pending **Pause proactive
notifications?** approval. Leave it pending while taking the screenshot. `--serve`
does not run the approval assertions or answer the approval. The stub supports
this one synthetic scenario; it is not a general-purpose assistant.

In another terminal, use the **printed** environment values to launch nodch:

```sh
NOD_URL=http://127.0.0.1:14310 \
NOD_DATA_ROOT=/absolute/path/from/the/printed/run/data \
  swift run --package-path app Nodch
```

The UI integrator must create and retain a session, attach its store to the UI,
and call `start()`; stop observation with `disconnect()`:

```swift
let configuration = try NodConfiguration.fromEnvironment()
let session = NodSession(client: NodClient(configuration: configuration))
let store = session.store
session.start()
```

The app does this in `NodConnection.connect()` (`Connection.swift`): it creates the session
with the island's store and starts it. The session implements the `NodActions` seam
in `Model.swift`. `openNod(path:)` opens the configured HTTP server plus the
requested path in the browser using `NSWorkspace`. A nil path follows the
user's general Open Nod setting.

For interactive client assertions against the running fixture:

```sh
NOD_URL=http://127.0.0.1:14310 \
NOD_DATA_ROOT=/absolute/path/from/the/printed/run/data \
  swift run --package-path app NodchContract
```

Use a fresh `--serve` run for this command: the contract expects an idle initial
conversation. Ctrl-C in the serving terminal cleans up the processes and containers.

## Verified server details

Sources in the pinned Nod checkout:

- `src/server/network.ts`: the source server's default port is **4310**.
- `src/server/config.ts`: default data root is `.local`, resolved against **Nod's
  working directory**, not a universal application-support directory. When nodch
  starts elsewhere, set `NOD_DATA_ROOT` explicitly.
- `src/server/access.ts` and `app.ts`: `NOD_AUTH_TOKEN` enables Bearer auth;
  otherwise read `<dataRoot>/access-key` and send `nod-access-<port>=<key>` as a
  cookie. The configured URL supplies the allowed Host header; remote deployments
  must match Nod's configured public origin. nodch's environment loader prefers
  a nonempty token over the key file and reads the key again for each request.
- `src/server/app.ts`, `audio-messages.ts`, `thread.ts`: approval answers use
  nonempty `text`, `replyToMessageId`, a fresh `clientMessageId`, and
  `approvalAnswer {approvalId,approved}`. Stale answers return 409. The session
  refreshes state and throws the conflict; it never repeats a send or approval.
- `src/server/app.ts` and `events.ts`: public SSE encodes the event type in JSON
  `data`, not an `event:` field. At this revision the public endpoint forwards
  `refresh`, `activity` and `delta`; internal `working` is not forwarded. The
  client accepts `working` as well. Heartbeats are comments every 15 seconds.
  JSON and text responses of at least 1,024 bytes are compressed with `br` or
  `gzip` when `Accept-Encoding` allows it (`URLSession` decodes both);
  `text/event-stream` is excluded.
- `src/shared/contracts.ts`: pending message approvals take precedence over work
  activity; historical successful turns do not flash done on initial connection.
- `src/shared/files.ts`, `src/server/app.ts` and `artifacts.ts`: POST `/api/uploads`
  accepts one multipart field named `file`, limited to **90 MiB** (94,371,840
  bytes), and returns an Artifact (`id`, `name`, `mimeType`, `size`, `url`). Files
  must contain at least one byte. The client follows symlinks, rejects folders, packages, unreadable,
  empty and oversized files before any request, infers MIME with the extension's
  UTType (falling back to `application/octet-stream`), and uses the normal auth.
  Uploads expire after 24 hours; this client does not renew them or retry uploads.
- `src/server/audio-messages.ts` (`messageInput`), `app.ts:491` and
  `thread.ts` (`submitUserMessage`): a normal text message may have empty text
  when `attachmentIds` contains uploaded UUIDs. Whitespace becomes empty text;
  the route requires text or attachments. The client rejects blank text without
  attachments locally. Explicit approval answers still require nonempty text and
  no attachments. The real contract sends an attachment-only user message through
  the normal `/api/messages` route; no audio route is used.
- `src/server/app.ts` (`POST /api/interactions/:id/select`, `POST /api/interactions/:id/dismiss`,
  `POST /api/messages/:id/dismiss`), `src/runtime/tools.ts` (`ask_user`) and `src/shared/contracts.ts`:
  open choice cards carry `Message.interaction { id, status }` and, when `ask_user` passes a
  `presentation` (`items`, `compare` or `flights`), the card sits on the same question message. Pure
  choice picks on an open interaction post `{ optionIds }` to `/api/interactions/:id/select`; custom
  text or older Nod servers keep `POST /api/messages` with `questionAnswer`. Explicit question
  dismissal posts `{}` to `/api/interactions/:id/dismiss` or `/api/messages/:id/dismiss`. Closed
  interactions close the question locally; 409/404 refreshes state without retrying.
- `src/shared/contracts.ts` and `src/server/activity.ts`: `Activity` carries concurrent sessions
  (`taskId`, `scheduleId`, `runId`, `background`) and up to four finished steps in `recent`.
  `MessageApproval` carries optional `cardQuestion` and `decline`; `Message` carries optional `work`
  and `presentation`; `AppState` carries `chatClearedAt`, `planningTasks` and `planningStep`. Quiet
  scheduled runs (`NO_REPLY`) finish with `succeeded` and no assistant message.
- `docs/src/content/docs/connect/local-models.mdx` and `src/providers/pi/`: the
  compatible provider uses `/v1/models` and OpenAI chat completions, including
  streamed tool calls. `NOD_TRUST_MODEL=selected` keeps all model calls on the
  local stub.

Deterministic, network-free checks are part of `swift run --package-path app
NodchChecks`. A `URLProtocol` fixture covers SSE reconnects, event-triggered
refreshes, coalescing, authentication failures, mutation bodies and no retries.

## Latest acceptance output (2026-12-03)

`swift build --package-path app` and `swift run --package-path app NodchChecks`
exited 0 (`All checks passed.`). `scripts/contract.sh` exited 0 against the
pinned, unmodified Nod (`nod-v0.10.8`):

```text
PASS without credentials -> 401
PASS with credentials -> 200
PASS SSE connects and loads initial state
PASS send prompt -> accepted
PASS SSE + state -> IslandState.needsYou
PASS approve -> accepted
PASS duplicate approval -> 409 (no retry)
PASS stop -> accepted, island settles (rest)
PASS upload text file -> Artifact with id, name, MIME and size
PASS send attachment without text -> accepted
PASS GET state with uploaded attachment -> 200
PASS GET state -> sent message carries uploaded attachment
PASS Nod pinned revision -> c3771194929c3579e9d57acdf2145a773ab3fda0
PASS Nod git status --porcelain -> clean
```

Root cause of the 2026-11-13 failure: that run used a pre-merge draft of
PR #2 (commit `a26210b`) whose client sent `clientMessageId` as Swift's
uppercase `UUID().uuidString`. Nod uses that value as the message id
(`src/server/thread.ts:718`) and returns it verbatim as `messageId`
(`thread.ts:777`), but stores it in a `uuid` column (`src/server/db.ts:107`),
so `GET /api/state` reports it lowercase and the contract's `id ==
submission.messageId` lookup found no message. Nod did store the attachment.
The merged client already lowercases the id (`NodClient.swift`, guarded by the
checks "send uses a lowercase client message ID" and "client message ID is
lowercase, as Nod returns it"). Re-running the contract with `.lowercased()`
removed from `send` reproduced the failure: the response carried
`BA302A44-…`, the state stored `ba302a44-…`.
