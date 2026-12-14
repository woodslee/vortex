import AppKit
import MetalKit
import Carbon

@main
struct VortexApp {
    @MainActor static func main() {
        let app = NSApplication.shared
        app.setActivationPolicy(.accessory)
        if CommandLine.arguments.contains("--self-test") {
            do {
                try SelfCheck.run()
                exit(0)
            } catch {
                fputs("SELF-CHECK FAILED: \(error)\n", stderr)
                exit(1)
            }
        }
        let delegate = AppDelegate()
        app.delegate = delegate
        withExtendedLifetime(delegate) { app.run() }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate, NSWindowDelegate {
    private var statusItem: NSStatusItem!
    private var startItem: NSMenuItem!
    private var stopItem: NSMenuItem!
    private var stateItem: NSMenuItem!
    private var effectItems: [NSMenuItem] = []
    private var reliefSlider: NSSlider!
    private var reliefReadout: NSTextField!
    private var settings = EffectSettings.load()
    private var reliefStrength: Float { settings.reliefStrength }
    private var settingsController: SettingsWindowController?
    private var selectedEffect = DesktopEffect(rawValue: UserDefaults.standard.integer(forKey: "selectedEffect")) ?? .vortex
    private let desktop = DesktopVortex()
    private var startTask: Task<Void, Never>?
    private var running = false
    private var starting = false
    private var previewWindow: NSWindow?
    private var previewRenderer: VortexRenderer?
    private var previewIsWallpaperOnly = false
    private var hotKey: EventHotKeyRef?
    private var hotKeyHandler: EventHandlerRef?
    private var settingsShortcutMonitor: Any?

    func applicationDidFinishLaunching(_ notification: Notification) {
        if CommandLine.arguments.contains("--ball") { selectedEffect = .ball }
        desktop.effect = selectedEffect
        desktop.settings = settings
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        let menu = NSMenu()
        menu.autoenablesItems = false
        let title = NSMenuItem(title: "Vortex · 桌面特效", action: nil, keyEquivalent: "")
        title.isEnabled = false
        menu.addItem(title)
        stateItem = NSMenuItem(title: "准备就绪", action: nil, keyEquivalent: "")
        stateItem.isEnabled = false
        menu.addItem(stateItem)
        menu.addItem(.separator())
        startItem = NSMenuItem(title: "开始", action: #selector(start), keyEquivalent: "")
        startItem.image = NSImage(systemSymbolName: "play.fill", accessibilityDescription: nil)
        startItem.target = self
        menu.addItem(startItem)
        stopItem = NSMenuItem(title: "结束", action: #selector(stop), keyEquivalent: ".")
        stopItem.keyEquivalentModifierMask = [.control, .option, .command]
        stopItem.image = NSImage(systemSymbolName: "stop.fill", accessibilityDescription: nil)
        stopItem.target = self
        menu.addItem(stopItem)
        menu.addItem(.separator())
        let effects = NSMenuItem(title: "效果", action: nil, keyEquivalent: "")
        effects.image = NSImage(systemSymbolName: "wand.and.stars", accessibilityDescription: nil)
        let effectMenu = NSMenu(title: "效果")
        effectMenu.autoenablesItems = false
        for effect in DesktopEffect.allCases {
            let item = NSMenuItem(title: effect.title, action: #selector(selectEffect(_:)), keyEquivalent: "")
            item.tag = effect.rawValue
            item.image = NSImage(systemSymbolName: effect.symbol, accessibilityDescription: nil)
            item.target = self
            effectItems.append(item)
            effectMenu.addItem(item)
        }
        effectMenu.addItem(.separator())
        let relief = NSMenuItem()
        relief.view = makeReliefControl()
        effectMenu.addItem(relief)
        effects.submenu = effectMenu
        menu.addItem(effects)
        menu.addItem(.separator())
        let preview = NSMenuItem(title: "效果预览…", action: #selector(showPreview), keyEquivalent: "")
        preview.target = self
        menu.addItem(preview)
        let wallpaper = NSMenuItem(title: "背景预览…", action: #selector(showWallpaperPreview), keyEquivalent: "")
        wallpaper.target = self
        menu.addItem(wallpaper)
        menu.addItem(.separator())
        let preferences = NSMenuItem(title: "设置…", action: #selector(showSettings), keyEquivalent: ",")
        preferences.image = NSImage(systemSymbolName: "slider.horizontal.3", accessibilityDescription: nil)
        preferences.target = self
        menu.addItem(preferences)
        menu.addItem(.separator())
        let quit = NSMenuItem(title: "退出 Vortex", action: #selector(quitApp), keyEquivalent: "q")
        quit.target = self
        menu.addItem(quit)
        statusItem.menu = menu
        desktop.onFailure = { [weak self] error in
            guard let self else { return }
            self.stop()
            self.showError(error)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(screenChanged),
            name: NSApplication.didChangeScreenParametersNotification, object: nil)
        registerStopShortcut()
        settingsShortcutMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { [weak self] event in
            let modifiers = event.modifierFlags.intersection(.deviceIndependentFlagsMask)
            if modifiers == .command && event.charactersIgnoringModifiers == "," {
                self?.showSettings()
                return nil
            }
            return event
        }
        updateMenu()
        if CommandLine.arguments.contains("--wallpaper-preview") {
            showWallpaperPreview()
        } else if CommandLine.arguments.contains("--preview") { showPreview() }
        if CommandLine.arguments.contains("--start") { start() }
        if CommandLine.arguments.contains("--settings") { showSettings() }
    }

    @objc func start() {
        guard !running, !starting else { return }
        previewWindow?.close()
        starting = true
        updateMenu()
        startTask = Task { [weak self] in
            guard let self else { return }
            do {
                try await desktop.start()
                try Task.checkCancellation()
                starting = false
                running = true
                updateMenu()
            } catch {
                guard !Task.isCancelled else { return }
                starting = false
                running = false
                updateMenu()
                showError(error)
            }
        }
    }

    @objc func stop() {
        startTask?.cancel()
        startTask = nil
        desktop.stop()
        running = false
        starting = false
        updateMenu()
    }

    private func updateMenu() {
        startItem.isEnabled = !running && !starting
        stopItem.isEnabled = running || starting
        stateItem.title = starting ? "正在读取桌面…" : running ? "\(selectedEffect.title)运行中 · 主屏幕" : "准备就绪 · \(selectedEffect.title)"
        statusItem.button?.toolTip = "Vortex · \(selectedEffect.title)\(running ? "运行中" : " · 点击开始")"
        statusItem.button?.image = NSImage(systemSymbolName: selectedEffect.symbol, accessibilityDescription: "Vortex · \(selectedEffect.title)")
        statusItem.button?.image?.isTemplate = true
        for item in effectItems { item.state = item.tag == selectedEffect.rawValue ? .on : .off }
        reliefSlider.isEnabled = selectedEffect == .ball
        reliefSlider.doubleValue = Double(reliefStrength) * 100
        reliefReadout.stringValue = "\(Int((reliefStrength * 100).rounded()))%"
        statusItem.button?.appearsDisabled = false
    }

    private func makeReliefControl() -> NSView {
        let view = NSView(frame: CGRect(x: 0, y: 0, width: 260, height: 78))
        let label = NSTextField(labelWithString: "立体感强度")
        label.font = .systemFont(ofSize: 12, weight: .medium)
        label.frame = CGRect(x: 14, y: 52, width: 142, height: 17)
        view.addSubview(label)
        reliefReadout = NSTextField(labelWithString: "\(Int((reliefStrength * 100).rounded()))%")
        reliefReadout.alignment = .right
        reliefReadout.font = .monospacedDigitSystemFont(ofSize: 12, weight: .regular)
        reliefReadout.frame = CGRect(x: 174, y: 52, width: 72, height: 17)
        view.addSubview(reliefReadout)
        reliefSlider = NSSlider(value: Double(reliefStrength) * 100, minValue: 0, maxValue: 100,
            target: self, action: #selector(adjustRelief(_:)))
        reliefSlider.frame = CGRect(x: 14, y: 27, width: 232, height: 20)
        reliefSlider.isContinuous = true
        reliefSlider.setAccessibilityLabel("圆球立体感强度")
        view.addSubview(reliefSlider)
        let hint = NSTextField(labelWithString: "单色背景自动增强 · 0% 关闭明暗")
        hint.font = .systemFont(ofSize: 10)
        hint.textColor = .secondaryLabelColor
        hint.frame = CGRect(x: 14, y: 7, width: 232, height: 15)
        view.addSubview(hint)
        return view
    }

    @objc private func adjustRelief(_ sender: NSSlider) {
        var updated = settings
        updated.reliefStrength = Float(sender.doubleValue / 100)
        applySettings(updated)
    }

    private func applySettings(_ value: EffectSettings) {
        let normalized = value.normalized()
        guard normalized != settings else { return }
        settings = normalized
        settings.save()
        desktop.settings = settings
        previewRenderer?.settings = settings
        settingsController?.update(settings)
        updateMenu()
    }

    @objc private func showSettings() {
        if settingsController == nil {
            let controller = SettingsWindowController(settings: settings,
                initialGroup: selectedEffect == .ball ? .ball : .vortex)
            controller.onChange = { [weak self] in self?.applySettings($0) }
            controller.onPreview = { [weak self] in self?.showPreview() }
            settingsController = controller
        }
        settingsController?.update(settings)
        settingsController?.showWindow(nil)
        settingsController?.window?.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
    }

    @objc private func selectEffect(_ sender: NSMenuItem) {
        guard let effect = DesktopEffect(rawValue: sender.tag), effect != selectedEffect else { return }
        selectedEffect = effect
        UserDefaults.standard.set(effect.rawValue, forKey: "selectedEffect")
        desktop.effect = effect
        previewRenderer?.effect = effect
        updatePreviewTitle()
        updateMenu()
    }

    private func updatePreviewTitle() {
        previewWindow?.title = "Vortex · \(selectedEffect.title)预览（\(previewIsWallpaperOnly ? "示例壁纸" : "示例桌面")）"
        previewWindow?.subtitle = selectedEffect.previewDescription
    }

    @objc func showPreview() {
        openPreview(wallpaperOnly: false)
    }

    @objc func showWallpaperPreview() {
        openPreview(wallpaperOnly: true)
    }

    private func openPreview(wallpaperOnly: Bool) {
        if let previewWindow, previewIsWallpaperOnly == wallpaperOnly {
            previewWindow.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
            return
        }
        previewWindow?.close()
        do {
            let image = DemoScene.makeImage(wallpaperOnly: wallpaperOnly)
            let renderer = try VortexRenderer(size: DemoScene.size, demoImage: image,
                effect: selectedEffect, settings: settings)
            let width = min(1120, (NSScreen.main?.visibleFrame.width ?? 1280) - 100)
            let size = CGSize(width: width, height: width * 900 / 1440)
            let window = NSWindow(contentRect: CGRect(origin: .zero, size: size),
                styleMask: [.titled, .closable, .miniaturizable], backing: .buffered, defer: false)
            window.isReleasedWhenClosed = false
            window.delegate = self
            window.contentView = renderer.makeView(frame: CGRect(origin: .zero, size: size))
            window.center()
            previewRenderer = renderer
            previewIsWallpaperOnly = wallpaperOnly
            previewWindow = window
            updatePreviewTitle()
            window.makeKeyAndOrderFront(nil)
            NSApp.activate(ignoringOtherApps: true)
        } catch { showError(error) }
    }

    func windowWillClose(_ notification: Notification) {
        guard let window = notification.object as? NSWindow, window === previewWindow else { return }
        if let view = window.contentView as? MTKView {
            view.isPaused = true
            view.delegate = nil
        }
        previewWindow = nil
        previewRenderer = nil
    }

    private func showError(_ error: Error) {
        let alert = NSAlert()
        alert.messageText = error is CaptureError && !CGPreflightScreenCaptureAccess()
            ? "允许读取屏幕，开启桌面特效" : "暂时无法开启桌面特效"
        alert.informativeText = error.localizedDescription
        if case CaptureError.permissionRequired = error {
            alert.informativeText += "\n\n请在「系统设置 → 隐私与安全性 → 屏幕与系统音频录制」中允许 Vortex，然后重新打开 App。画面只在本机处理。"
            alert.addButton(withTitle: "打开系统设置")
            alert.addButton(withTitle: "先看效果预览")
            alert.addButton(withTitle: "稍后")
            NSApp.activate(ignoringOtherApps: true)
            let choice = alert.runModal()
            if choice == .alertFirstButtonReturn,
               let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
                NSWorkspace.shared.open(url)
            } else if choice == .alertSecondButtonReturn { showPreview() }
        } else {
            alert.addButton(withTitle: "好")
            NSApp.activate(ignoringOtherApps: true)
            alert.runModal()
        }
    }

    @objc private func screenChanged() { stop() }
    @objc private func quitApp() { NSApp.terminate(nil) }

    func applicationWillTerminate(_ notification: Notification) {
        desktop.stop()
        if let settingsShortcutMonitor { NSEvent.removeMonitor(settingsShortcutMonitor) }
        if let hotKey { UnregisterEventHotKey(hotKey) }
        if let hotKeyHandler { RemoveEventHandler(hotKeyHandler) }
    }

    private func registerStopShortcut() {
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        let pointer = Unmanaged.passUnretained(self).toOpaque()
        InstallEventHandler(GetApplicationEventTarget(), { _, _, context in
            guard let context else { return OSStatus(eventNotHandledErr) }
            MainActor.assumeIsolated {
                Unmanaged<AppDelegate>.fromOpaque(context).takeUnretainedValue().stop()
            }
            return noErr
        }, 1, &eventType, pointer, &hotKeyHandler)
        let id = EventHotKeyID(signature: 0x56525458, id: 1)
        RegisterEventHotKey(UInt32(kVK_ANSI_Period), UInt32(controlKey | optionKey | cmdKey),
            id, GetApplicationEventTarget(), 0, &hotKey)
    }
}
