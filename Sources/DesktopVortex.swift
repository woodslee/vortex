import AppKit
import ScreenCaptureKit
import CoreMedia
import MetalKit

enum CaptureError: LocalizedError {
    case permissionRequired
    case noDisplay
    case noFrames
    case cannotExcludeSelf

    var errorDescription: String? {
        switch self {
        case .permissionRequired: return "需要允许 Vortex 读取屏幕画面，才能在真实桌面上呈现涡流或圆球效果。"
        case .noDisplay: return "没有找到可用的主屏幕。"
        case .noFrames: return "暂时没有收到屏幕画面，请结束后重试。"
        case .cannotExcludeSelf: return "无法安全排除特效覆盖层，请退出 App 后重新打开。"
        }
    }
}

private final class CaptureOutput: NSObject, SCStreamOutput, SCStreamDelegate {
    let frames: LatestFrame
    var onFailure: ((Error) -> Void)?

    init(frames: LatestFrame, onFailure: @escaping (Error) -> Void) {
        self.frames = frames
        self.onFailure = onFailure
    }

    func stream(_ stream: SCStream, didOutputSampleBuffer sampleBuffer: CMSampleBuffer,
                of type: SCStreamOutputType) {
        guard type == .screen, sampleBuffer.isValid,
              let attachments = CMSampleBufferGetSampleAttachmentsArray(sampleBuffer,
                createIfNecessary: false) as? [[SCStreamFrameInfo: Any]],
              let rawStatus = attachments.first?[.status] as? Int,
              SCFrameStatus(rawValue: rawStatus) == .complete,
              let buffer = sampleBuffer.imageBuffer else { return }
        frames.set(buffer)
    }

    func stream(_ stream: SCStream, didStopWithError error: Error) {
        DispatchQueue.main.async { [weak self] in self?.onFailure?(error) }
    }
}

private final class OverlayWindow: NSWindow {
    override var canBecomeKey: Bool { false }
    override var canBecomeMain: Bool { false }
}

@MainActor
final class DesktopVortex {
    private var window: NSWindow?
    private var renderer: VortexRenderer?
    private var stream: SCStream?
    private var output: CaptureOutput?
    private var generation = UUID()
    var onFailure: ((Error) -> Void)?
    var effect: DesktopEffect = .vortex {
        didSet { renderer?.effect = effect }
    }
    var settings: EffectSettings = .defaults {
        didSet { renderer?.settings = settings }
    }

    func start() async throws {
        stop()
        let token = UUID()
        generation = token
        guard CGPreflightScreenCaptureAccess() || CGRequestScreenCaptureAccess() else {
            throw CaptureError.permissionRequired
        }
        try Task.checkCancellation()
        guard let screen = NSScreen.screens.first,
              let displayID = screen.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? CGDirectDisplayID
        else { throw CaptureError.noDisplay }

        let renderer = try VortexRenderer(size: screen.frame.size, effect: effect, settings: settings)
        let overlay = OverlayWindow(contentRect: screen.frame, styleMask: .borderless,
            backing: .buffered, defer: false, screen: screen)
        overlay.setFrame(screen.frame, display: false)
        overlay.isOpaque = false
        overlay.backgroundColor = .clear
        overlay.hasShadow = false
        overlay.ignoresMouseEvents = true
        overlay.hidesOnDeactivate = false
        overlay.isReleasedWhenClosed = false
        overlay.level = NSWindow.Level(rawValue: NSWindow.Level.statusBar.rawValue - 1)
        overlay.collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .stationary, .ignoresCycle]
        overlay.contentView = renderer.makeView(frame: CGRect(origin: .zero, size: screen.frame.size))
        self.window = overlay
        self.renderer = renderer

        var pendingStream: SCStream?
        var pendingOutput: CaptureOutput?
        do {
            // Include desktop icons, wallpaper, and every other app's windows.
            let content = try await SCShareableContent.excludingDesktopWindows(false, onScreenWindowsOnly: false)
            try checkSession(token)
            guard let display = content.displays.first(where: { $0.displayID == displayID }) else {
                throw CaptureError.noDisplay
            }
            let ownApps = content.applications.filter { $0.processID == ProcessInfo.processInfo.processIdentifier }
            guard !ownApps.isEmpty else { throw CaptureError.cannotExcludeSelf }
            let filter = SCContentFilter(display: display, excludingApplications: ownApps, exceptingWindows: [])
            let configuration = SCStreamConfiguration()
            configuration.width = Int(screen.frame.width * screen.backingScaleFactor)
            configuration.height = Int(screen.frame.height * screen.backingScaleFactor)
            configuration.pixelFormat = kCVPixelFormatType_32BGRA
            configuration.colorSpaceName = CGColorSpace.sRGB
            configuration.minimumFrameInterval = CMTime(value: 1, timescale: 60)
            configuration.queueDepth = 3
            configuration.showsCursor = false
            configuration.capturesAudio = false
            configuration.scalesToFit = true

            let output = CaptureOutput(frames: renderer.frames) { [weak self] error in
                guard let self, self.generation == token else { return }
                self.onFailure?(error)
            }
            let stream = SCStream(filter: filter, configuration: configuration, delegate: output)
            pendingStream = stream
            pendingOutput = output
            try stream.addStreamOutput(output, type: .screen,
                sampleHandlerQueue: DispatchQueue(label: "studio.vortex.capture", qos: .userInteractive))
            self.stream = stream
            self.output = output
            try await stream.startCapture()
            try checkSession(token)

            // Don't show a blank/stale desktop if capture is unavailable.
            for _ in 0..<100 {
                try checkSession(token)
                if renderer.frames.get() != nil { break }
                try await Task.sleep(nanoseconds: 50_000_000)
            }
            guard renderer.frames.get() != nil else { throw CaptureError.noFrames }
            try checkSession(token)
            overlay.orderFrontRegardless()
        } catch {
            // A stop can race with startCapture(). Stop this local stream again
            // after startup resolves, even if a newer session already exists.
            pendingOutput?.onFailure = nil
            if let pendingStream { try? await pendingStream.stopCapture() }
            if generation == token { stop() }
            throw error
        }
    }

    func stop() {
        generation = UUID()
        output?.onFailure = nil
        if let view = window?.contentView as? MTKView {
            view.isPaused = true
            view.delegate = nil
        }
        window?.orderOut(nil)
        window?.close()
        window = nil
        renderer = nil
        if let stream {
            // Retain the receiver until ScreenCaptureKit finishes shutting down.
            let receiver = output
            Task {
                try? await stream.stopCapture()
                withExtendedLifetime(receiver) {}
            }
        }
        stream = nil
        output = nil
    }

    private func checkSession(_ token: UUID) throws {
        try Task.checkCancellation()
        if generation != token { throw CancellationError() }
    }
}
