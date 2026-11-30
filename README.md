# nodch

**A notch mode for [Nod](https://github.com/n8n-io/nod) on the Mac.** Ask Nod, see what it is doing, answer its
questions and approve what it wants to do, without leaving the app you are in.

**Unofficial.** nodch is an independent project and is not affiliated with or endorsed by n8n.

<p align="center"><img src="docs/images/tour.gif" width="620" alt="A tour of nodch in the notch: dictating a prompt, following parallel tasks, schedules and triggers, seeing finished steps under the live one, reading an answer, answering a question with choices and Dismiss, and approving a scheduled action"></p>

nodch lives in the MacBook notch, or at the top of the screen on displays without one, on the display you are
working on. It does a few things and hands everything else to Nod:

- **Ask.** <kbd>⌥ Space</kbd> opens a prompt and starts listening. Speak, and your words appear as you say them; type,
  and the microphone steps aside. Drag files toward the notch and the island opens into a drop target for them.
- **Follow.** While Nod works, the island shows the current step, recently finished steps and a timer, with a button to
  stop the task or stop all work. When multiple tasks, scheduled runs or triggers run in parallel, a `+N` badge shows
  in the wing and the open card lists what else is running.
- **Read.** When Nod finishes while the island is closed, it says **Answer ready** until you open it. The answer
  shows in full, with its formatting, above the prompt, so you can follow up. Self-contained Nod cards show a short
  summary with a jump to Nod for the full card.
- **Answer.** When Nod asks you something, its choices are buttons and the keyboard is already in nodch: pick with
  the arrow keys, type your own answer, or **Dismiss** the question in Nod.
- **Approve.** When Nod wants to act, you can review the action (including which task or schedule asked) and decide. If
  Nod shortens the preview, use **Review in Nod** to read the full action and approve it there.
- **Go deeper.** <kbd>⌘ Return</kbd> opens your connected Nod in the browser when the card shows work, a decision
  or a result. A task, scheduled run or parallel work card opens **Scheduled**. A question, approval or answer opens **Chat**.

nodch has no chat of its own. It talks to your running Nod over Nod's HTTP API.

| | |
|---|---|
| <img src="docs/images/parallel.png" alt="Nod working with a +3 badge and Also running list for parallel tasks, scheduled runs and triggers"> | <img src="docs/images/recent.png" alt="A scheduled run in the notch with recently finished steps under the live step"> |
| <img src="docs/images/dictation.png" alt="The quick prompt listening, with the spoken words in the field"> | <img src="docs/images/question.png" alt="A task question from Nod with choice buttons and a Dismiss action"> |
| <img src="docs/images/approval.png" alt="A scheduled approval card with custom decline label and Approve"> | <img src="docs/images/settings.png" alt="nodch Settings with the Nod server address and token"> |

## Install

You need a Mac with **macOS 26** and a running **Nod** that nodch can reach: Nod run from source, or Nod's
self-host stack (`deployment/self-host`). The Nod desktop app alone keeps its server private, so nodch cannot connect
to it.

1. Download `Nodch-<version>.zip` from the [latest release](https://github.com/tschnorpfeil/nodch/releases/latest),
   unzip it and move **Nodch** to Applications. The app is signed and notarized.
2. Open it. If nodch can't reach Nod at `http://localhost:4310`, its Settings open: enter the address you open Nod at
   and, if set, the server token (`NOD_AUTH_TOKEN` in Nod's `.env`). **Test connection**, then **Save**. For a source
   checkout that uses an access key, follow the launch instructions under [Build from source](#build-from-source).
3. Press the shortcut shown in Settings (default <kbd>⌥ Space</kbd>). The first time, macOS asks for the microphone.

Right-click the island for **Settings…**, **Start at login** and **Quit nodch**.

## Keys

| Key | Where | Does |
|---|---|---|
| <kbd>⌥ Space</kbd> | anywhere | Open the prompt; again to hide it (your words stay) |
| <kbd>Return</kbd> | prompt | Send |
| <kbd>Esc</kbd> | prompt | Discard and close |
| <kbd>↑</kbd> <kbd>↓</kbd>, <kbd>Return</kbd> | Nod's question | Move between choices, pick one |
| <kbd>⌥ Return</kbd> | full approval / question | Approve, or send the ticked choices |
| <kbd>⌥ ⌫</kbd> | approval | Decline |
| <kbd>⌘ .</kbd> | while Nod works | Stop the displayed task, or stop all work when nodch shows the main conversation |
| <kbd>⇧ ⌘ C</kbd> | under an answer | Copy the whole answer (or right-click it) |
| <kbd>⌘ Return</kbd> | any card | Open Nod, or review a shortened approval in Nod |
| <kbd>⌘ ,</kbd> / <kbd>⌘ Q</kbd> | any card | Settings / Quit |

Plain <kbd>Return</kbd> never approves. A card that appears by itself ignores clicks and keys for a moment, so a
click meant for another app doesn't decide anything. To change the prompt's shortcut or turn it off, open Settings
(<kbd>⌘ ,</kbd>), click the shortcut and press the new one. It applies at once.

## Dictation

Speech becomes text on your Mac with Apple's on-device speech model, which macOS downloads once, for free. No audio
leaves the Mac. nodch listens in the first of your system languages (System Settings › General › Language & Region)
that the model supports, and falls back to US English. Pick another language in Settings, or right-click the
microphone. The
microphone is on only while the prompt listens; it stops by itself after a pause, and the first key you type stops it
too.

## Privacy

- nodch talks only to the Nod address you set. It has no telemetry and no other servers.
- A general **Open Nod** follows **Settings › Open Nod in**. Automatic opens the Nod app for a Nod on this Mac and
  the browser otherwise. Opening work, a decision or a result uses the connected server in the browser, since the
  Nod app keeps its own server setting.
- The token is kept in your login Keychain; the address in nodch's preferences.
- While you drag over the island, it shows the destination host and port. A file you drop uploads to that Nod right
  away, before you press Return.
- See [SECURITY.md](SECURITY.md) for details and how to report a problem.

## Troubleshooting

| You see | Do |
|---|---|
| "Nothing answers at …" | Start Nod, or fix the address in Settings. |
| "doesn’t accept this address" (403) | The address must match Nod's `NOD_PUBLIC_URL` exactly: scheme, host and port, for example `https://<mac>.<tailnet>.ts.net:4310`. |
| "Nod asks for a token" (401) | Paste `NOD_AUTH_TOKEN` from Nod's `.env` into Settings and **Save**. It is kept in your Keychain, so it is there however nodch is started. A token set only as an environment variable (a LaunchAgent, a terminal) is missing when you open nodch from Finder: while nodch runs with it, click **Save on this Mac** in Settings once. |
| "Nod rejected the token" (401) | The saved token is not the one Nod has now. Paste the current `NOD_AUTH_TOKEN` into Settings. |
| <kbd>⌥ Space</kbd> does nothing | macOS or another app owns the shortcut. Settings says so; choose another one there. |
| "Voice is off: allow nodch…" | Click **Open Settings** next to it and allow nodch under Microphone. |
| "Voice is off: no microphone found." | Connect a microphone, or pick one in System Settings › Sound › Input. |
| "Nod isn’t connected" | Fix what the card says, then **Retry**. |

To uninstall, quit nodch, turn off Start at login and delete the app. To remove its settings too:
`defaults delete dev.nodch.Nodch`, and delete every "nodch: Nod token (…)" item in Keychain Access (one per saved server),
or run `security delete-generic-password -s dev.nodch.Nodch` once per saved server.

## Build from source

Needs macOS 26 and the Swift 6 command-line tools; Xcode is not needed.

```sh
swift build --package-path app
swift run --package-path app NodchChecks   # the checks; must exit 0
scripts/bundle.sh                          # build/Nodch.app, ad-hoc signed
open build/Nodch.app
```

Environment variables override Settings, which is handy for scripts and LaunchAgents:

```sh
NOD_URL=http://localhost:4310 NOD_AUTH_TOKEN=<token> swift run --package-path app Nodch
```

For a Nod run from source with an access key, give nodch the server address and Nod's data directory:

```sh
env -u NOD_AUTH_TOKEN NOD_URL=http://localhost:4310 NOD_DATA_ROOT="/path/to/nod/.local" swift run --package-path app Nodch
```

With a server token in the environment, **Save on this Mac** in Settings keeps the connection for starts without it.

Without a Nod at hand:

```sh
swift run --package-path app Nodch --demo              # cycles through every state
swift run --package-path app Nodch --snapshot <dir>    # renders every state to PNG
swift run --package-path app Nodch --transcribe <file> # the prompt's speech-to-text on an audio file
scripts/contract.sh                                    # a real Nod with a free stub model (Node 24, Docker)
```

See [docs/contract.md](docs/contract.md) for the contract test, [CONTRIBUTING.md](CONTRIBUTING.md) before a pull
request, and `scripts/release.sh` for a signed, notarized build.

## License

Apache-2.0, see [LICENSE](LICENSE) and [NOTICE](NOTICE). Parts are adapted from
[Pippa](https://github.com/tschnorpfeil/pippa) (MIT).
