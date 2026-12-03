// Adapted from Pippa: app/Sources/Pippa/App/IslandSnapshots.swift
import AppKit
import NodchCore
import ServiceManagement

/// `Nodch --snapshot <folder>`: renders the island in each state at a synthetic notch (a 185 × 32 pt housing) and as
/// the pill below a menu bar, in front of a neutral desktop, at 2x. Uses the real views, geometry and wing measures
/// with made-up states; nothing talks to Nod.
@MainActor
enum IslandSnapshots {
    struct Scene {
        var name: String
        var state: IslandState
        var open = false
        var prompt: PromptDraft?
        var hovering = false
        var level: Float = 0
        var drop = IslandDropZone.none
        /// The card opened as the drop tray for files dragged toward it.
        var tray = false
        /// The session's address; nil is no configured session.
        var server: URL? = IslandSamples.localServer
        var answer: NodAnswer?
        var picked: Set<String> = []
        /// The click guard still holds: Approve, Decline and the choices show dimmed.
        var guarded = false
        /// Nod answered while the card was closed; nobody opened it yet.
        var answerReady = false
        /// A session is starting and has not heard from Nod yet.
        var connecting = false
        /// Start at login's status, when the scene has a login item (the offer shows for `.notRegistered`).
        var login: SMAppService.Status?
    }

    static let scenes: [Scene] = [
        Scene(name: "offline", state: IslandSamples.offline),
        Scene(name: "offline-hover", state: IslandSamples.offline, hovering: true),
        Scene(name: "offline-open", state: IslandSamples.offline, open: true),
        Scene(name: "connecting-open", state: IslandSamples.connecting, open: true, connecting: true),
        Scene(name: "rest", state: .rest),
        Scene(name: "rest-hover", state: .rest, hovering: true),
        Scene(name: "working", state: IslandSamples.working()),
        Scene(name: "working-open", state: IslandSamples.working()),
        Scene(name: "working-task", state: IslandSamples.working(taskID: IslandSamples.taskID)),
        Scene(name: "working-task-open", state: IslandSamples.working(taskID: IslandSamples.taskID), open: true),
        // A question Nod asked before it went back to work: its text stays above the prompt, its choices do not.
        Scene(name: "prompt-working-cached-question", state: IslandSamples.working(), open: true, prompt: PromptDraft(),
              answer: IslandSamples.question),
        Scene(name: "working-open-untitled", state: .working(WorkActivity(title: nil, step: nil, site: nil,
                                                                             since: Date().addingTimeInterval(-425), doing: .model)), open: true),
        Scene(name: "needs-you", state: .needsYou(IslandSamples.email, more: 0), open: true),
        Scene(name: "needs-you-guarded", state: .needsYou(IslandSamples.email, more: 0), open: true, guarded: true),
        Scene(name: "needs-you-compact", state: .needsYou(IslandSamples.email, more: 2)),
        Scene(name: "needs-you-long", state: .needsYou(IslandSamples.longPost, more: 2), open: true),
        Scene(name: "needs-you-tall", state: .needsYou(IslandSamples.tall, more: 0), open: true),
        Scene(name: "needs-you-cut", state: .needsYou(IslandSamples.cutNote, more: 2), open: true),
        Scene(name: "done", state: IslandSamples.done),
        Scene(name: "done-took", state: IslandSamples.doneTook),
        Scene(name: "done-markdown", state: IslandSamples.answerDone, answer: IslandSamples.answer),
        Scene(name: "answer-ready", state: .rest, answer: IslandSamples.answer, answerReady: true),
        Scene(name: "answer-open", state: IslandSamples.answerDone, open: true, prompt: PromptDraft(), answer: IslandSamples.answer),
        Scene(name: "prompt-follow-up", state: .rest, open: true, prompt: PromptDraft(), answer: IslandSamples.answer),
        Scene(name: "asks", state: .asks(IslandSamples.question)),
        Scene(name: "asks-open", state: .asks(IslandSamples.question), open: true, prompt: PromptDraft(), answer: IslandSamples.question),
        Scene(name: "asks-multiple-open", state: .asks(IslandSamples.picks), open: true, prompt: PromptDraft(),
              answer: IslandSamples.picks, picked: ["p1", "p2"]),
        Scene(name: "failed", state: IslandSamples.failed),
        Scene(name: "failed-open", state: IslandSamples.failed, open: true),
        Scene(name: "prompt", state: .rest, open: true, prompt: PromptDraft()),
        Scene(name: "prompt-login-offer", state: .rest, open: true, prompt: PromptDraft(), login: .notRegistered),
        Scene(name: "prompt-text", state: .rest, open: true, prompt: PromptDraft(text: "Summarise my unread mail from today")),
        Scene(name: "prompt-error", state: IslandSamples.working(), open: true, prompt: IslandSamples.failedSend),
        Scene(name: "prompt-after-failure", state: IslandSamples.failed, open: true, prompt: PromptDraft()),
        Scene(name: "prompt-approval-waiting", state: .needsYou(IslandSamples.email, more: 0), open: true, prompt: PromptDraft()),
        Scene(name: "prompt-preparing", state: .rest, open: true, prompt: IslandSamples.voiceStarting),
        Scene(name: "prompt-transcribing", state: .rest, open: true, prompt: IslandSamples.voiceFinishing),
        Scene(name: "prompt-ready", state: .rest, open: true, prompt: IslandSamples.voiceReady),
        Scene(name: "prompt-listening", state: .rest, open: true, prompt: IslandSamples.listening, level: 0.6),
        Scene(name: "prompt-no-speech", state: .rest, open: true, prompt: IslandSamples.voiceNoSpeech),
        Scene(name: "prompt-voice-unavailable", state: .rest, open: true, prompt: IslandSamples.voiceDenied),
        Scene(name: "prompt-attachments", state: .rest, open: true, prompt: IslandSamples.attachments),
        Scene(name: "drop-near", state: .rest, drop: .near),
        Scene(name: "drop-over", state: IslandSamples.working(), drop: .over),
        Scene(name: "drop-open", state: .rest, open: true, prompt: IslandSamples.attachments, drop: .over),
        Scene(name: "drop-over-working-card", state: IslandSamples.working(taskID: IslandSamples.taskID),
              open: true, drop: .over, server: IslandSamples.remoteServer),
        Scene(name: "drop-tray", state: .rest, open: true, drop: .near, tray: true),
        Scene(name: "drop-tray-over", state: IslandSamples.working(), open: true, drop: .over, tray: true),
        Scene(name: "drop-tray-remote", state: .rest, open: true, drop: .near, tray: true, server: IslandSamples.remoteServer),
        Scene(name: "drop-tray-remote-over", state: .rest, open: true, drop: .over, tray: true, server: IslandSamples.remoteServer),
        Scene(name: "drop-tray-not-configured", state: IslandSamples.offline, open: true, drop: .near, tray: true, server: nil),
        Scene(name: "drop-tray-offline", state: IslandSamples.offline, open: true, drop: .over, tray: true),
        Scene(name: "working-recent-open", state: IslandSamples.workingRecent, open: true),
        Scene(name: "needs-you-work-decline", state: .needsYou(IslandSamples.scheduledPost, more: 0), open: true),
        Scene(name: "asks-work-open", state: .asks(IslandSamples.taskQuestion), open: true, prompt: PromptDraft(),
              answer: IslandSamples.taskQuestion),
        Scene(name: "answer-rich-card-open", state: .done(summary: IslandSamples.richCard.text), open: true, prompt: PromptDraft(),
              answer: IslandSamples.richCard),
        Scene(name: "answer-rich-card-summary-open", state: .done(summary: IslandSamples.richCardSummary.text), open: true,
              prompt: PromptDraft(), answer: IslandSamples.richCardSummary),
        Scene(name: "asks-card-open", state: .asks(IslandSamples.cardQuestion), open: true, prompt: PromptDraft(),
              answer: IslandSamples.cardQuestion),
        Scene(name: "needs-you-cut-guarded", state: .needsYou(IslandSamples.cutNote, more: 0), open: true, guarded: true),
        Scene(name: "working-parallel", state: IslandSamples.workingParallel),
        Scene(name: "working-parallel-open", state: IslandSamples.workingParallel, open: true),
        Scene(name: "working-cron", state: IslandSamples.workingCron),
        Scene(name: "working-cron-open", state: IslandSamples.workingCron, open: true),
        Scene(name: "working-trigger", state: IslandSamples.workingTrigger),
        Scene(name: "working-trigger-open", state: IslandSamples.workingTrigger, open: true),
    ].map { scene in
        var scene = scene
        if scene.name == "working-open" { scene.open = true }
        return scene
    }

    static func run(into folder: URL) async -> Int32 {
        do { try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true) } catch {
            FileHandle.standardError.write(Data("nodch: cannot create \(folder.path): \(error.localizedDescription)\n".utf8))
            return 1
        }
        var written = 0
        for scene in scenes {
            for notch in [true, false] {
                let file = folder.appendingPathComponent("\(scene.name)-\(notch ? "notch" : "pill").png")
                if await render(scene, notch: notch, to: file) { written += 1 } else {
                    FileHandle.standardError.write(Data("nodch: could not write \(file.lastPathComponent)\n".utf8))
                }
            }
        }
        written += await SettingsSnapshots.run(into: folder)
        print("\(written) snapshots in \(folder.path)")
        return written == scenes.count * 2 + SettingsSnapshots.scenes.count * 2 ? 0 : 1
    }

    private static func render(_ scene: Scene, notch: Bool, to file: URL) async -> Bool {
        let size = NSSize(width: 900, height: scene.open ? 560 : 110)
        let barHeight: CGFloat = notch ? 32 : 24
        let canvas = Canvas(frame: NSRect(origin: .zero, size: size))
        canvas.barHeight = barHeight
        let placement: IslandPlacement
        if notch {
            let housing = CGRect(x: ((size.width - 185) / 2).rounded(), y: size.height - barHeight, width: 185, height: barHeight)
            canvas.housing = housing
            placement = .notch(housing: housing, screen: canvas.bounds)
        } else {
            let visible = CGRect(x: 0, y: 0, width: size.width, height: size.height - barHeight)
            placement = IslandGeometry.placement(screen: canvas.bounds, visible: visible, leftArea: nil, rightArea: nil, topInset: 0)
        }
        let window = SnapshotWindow(contentRect: canvas.frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: .darkAqua)
        window.contentView = canvas

        let store = IslandStore(state: scene.state, answer: scene.answer)
        store.connecting = scene.connecting
        store.server = scene.server
        let model = IslandModel(store: store)
        model.picked = scene.picked
        if let login = scene.login {
            model.commands = AppCommands(loginItem: FixedLoginItem(login))
            model.loginOffered = false
        }
        model.hovering = scene.hovering
        model.isOpen = scene.open
        model.answerReady = scene.answerReady
        if let prompt = scene.prompt {
            model.showsPrompt = true
            model.draft = prompt
        }
        model.voiceLevel = scene.level
        model.dropZone = scene.drop
        model.dropTray = scene.tray
        var height: CGFloat = 200
        var view: IslandView?
        func layout() {
            guard let view else { return }
            let compact = IslandController.compact(model, placement)
            IslandController.apply(compact, to: model, placement: placement)
            let rect = compact.map { IslandGeometry.compact(placement, leading: $0.leading, trailing: $0.trailing) } ?? IslandGeometry.rest(placement)
            let openRect = IslandGeometry.open(placement, contentHeight: ceil(height))
            let frame = IslandGeometry.windowFrame(placement, covering: [rect] + (scene.open ? [openRect] : []))
            view.frame = frame
            view.show(placement, compactShape: rect, compactTarget: rect, compactAlpha: compact == nil ? 0 : 1,
                      open: scene.open ? 1 : 0, openRect: openRect, origin: frame.origin)
        }
        view = IslandView(model: model) { measured in
            guard abs(measured - height) > 0.5 else { return }
            height = measured
            layout()
        }
        if let view { canvas.addSubview(view) }
        layout()
        window.setFrameOrigin(NSPoint(x: -4000, y: -4000))
        window.orderFrontRegardless()
        // Let SwiftUI lay out and report the card's height before drawing.
        for _ in 0..<7 { try? await Task.sleep(for: .milliseconds(120)); canvas.layoutSubtreeIfNeeded(); layout() }
        // The card started the click guard when it appeared: settle it either way, so the picture never depends on timing.
        if model.approval != nil || model.asking != nil {
            model.startAnswerGuard(at: scene.guarded ? Date() : .distantPast)
            try? await Task.sleep(for: .milliseconds(120)); canvas.layoutSubtreeIfNeeded(); layout()
        }
        // Twice the points, like a Retina display.
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * 2), pixelsHigh: Int(size.height * 2),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                                         colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0) else { return false }
        rep.size = size
        canvas.cacheDisplay(in: canvas.bounds, to: rep)
        window.orderOut(nil)
        guard let data = rep.representation(using: .png, properties: [:]) else { return false }
        do { try data.write(to: file) } catch { return false }
        return true
    }

    /// A desktop with a menu bar and, for a MacBook, the camera housing.
    private final class Canvas: NSView {
        var barHeight: CGFloat = 24
        var housing: CGRect?
        override func draw(_ dirtyRect: NSRect) {
            NSGradient(starting: NSColor(srgbRed: 0.16, green: 0.20, blue: 0.35, alpha: 1),
                       ending: NSColor(srgbRed: 0.34, green: 0.40, blue: 0.53, alpha: 1))?.draw(in: bounds, angle: -65)
            NSColor.white.withAlphaComponent(0.06).setFill()
            NSRect(x: 0, y: bounds.maxY - barHeight, width: bounds.width, height: barHeight).fill()
            // A few menu bar words, so the island is judged against a real bar.
            let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 13, weight: .semibold),
                                                             .foregroundColor: NSColor.white.withAlphaComponent(0.9)]
            ("Finder" as NSString).draw(at: NSPoint(x: 40, y: bounds.maxY - barHeight + (barHeight - 16) / 2), withAttributes: attributes)
            ("Fri 13 Nov  10:42" as NSString).draw(at: NSPoint(x: bounds.maxX - 140, y: bounds.maxY - barHeight + (barHeight - 16) / 2),
                                                   withAttributes: attributes)
            guard let housing else { return }
            NSColor.black.setFill()
            let path = NSBezierPath(roundedRect: housing, xRadius: 10, yRadius: 10)
            path.appendRect(NSRect(x: housing.minX, y: housing.midY, width: housing.width, height: housing.height / 2))
            path.fill()
        }
    }

    private final class SnapshotWindow: NSWindow {
        override func constrainFrameRect(_ frameRect: NSRect, to screen: NSScreen?) -> NSRect { frameRect }
    }
}
