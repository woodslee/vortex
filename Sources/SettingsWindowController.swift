import AppKit

private final class FlippedSettingsView: NSView {
    override var isFlipped: Bool { true }
}

@MainActor
final class SettingsWindowController: NSWindowController, NSTextFieldDelegate {
    private var settings: EffectSettings
    private var sliders: [NSSlider] = []
    private var fields: [NSTextField] = []
    private var adaptive: NSButton!
    var onChange: ((EffectSettings) -> Void)?
    var onPreview: (() -> Void)?

    init(settings: EffectSettings, initialGroup: SettingsGroup = .motion) {
        self.settings = settings
        let window = NSWindow(contentRect: CGRect(x: 0, y: 0, width: 680, height: 630),
            styleMask: [.titled, .closable, .miniaturizable, .resizable], backing: .buffered, defer: false)
        window.title = "Vortex · 设置"
        window.minSize = CGSize(width: 660, height: 520)
        window.isReleasedWhenClosed = false
        window.level = .statusBar
        window.hidesOnDeactivate = false
        window.collectionBehavior = [.moveToActiveSpace, .fullScreenAuxiliary]
        super.init(window: window)
        buildContents(initialGroup: initialGroup)
        window.center()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not supported") }

    func update(_ value: EffectSettings) {
        settings = value
        for i in EffectParameter.all.indices {
            sliders[i].doubleValue = Double(settings[keyPath: EffectParameter.all[i].keyPath] * EffectParameter.all[i].scale)
            fields[i].stringValue = EffectParameter.all[i].formatted(settings)
        }
        adaptive.state = settings.adaptiveRelief ? .on : .off
    }

    private func buildContents(initialGroup: SettingsGroup) {
        guard let content = window?.contentView else { return }
        let description = NSTextField(labelWithString: "调整即时生效，并自动保存。可打开预览后边看边调。")
        description.frame = CGRect(x: 20, y: 590, width: 640, height: 20)
        description.textColor = .secondaryLabelColor
        description.autoresizingMask = [.width, .minYMargin]
        content.addSubview(description)
        let tabs = NSTabView(frame: CGRect(x: 14, y: 58, width: 652, height: 522))
        tabs.autoresizingMask = [.width, .height]
        content.addSubview(tabs)
        sliders = EffectParameter.all.map { _ in NSSlider() }
        fields = EffectParameter.all.map { _ in NSTextField() }
        for group in SettingsGroup.allCases {
            let item = NSTabViewItem(identifier: group.rawValue)
            item.label = group.rawValue
            let scroll = NSScrollView(frame: CGRect(x: 0, y: 0, width: 620, height: 470))
            scroll.hasVerticalScroller = true
            scroll.autohidesScrollers = true
            scroll.drawsBackground = false
            let rows = EffectParameter.all.indices.filter { EffectParameter.all[$0].group == group }
            let document = FlippedSettingsView(frame: CGRect(x: 0, y: 0, width: 610, height: max(450, rows.count * 58 + 68)))
            scroll.documentView = document
            for (row, i) in rows.enumerated() { addRow(index: i, y: CGFloat(18 + row * 58), to: document) }
            if group == .ball {
                adaptive = NSButton(checkboxWithTitle: "根据背景纹理与亮度自动调整立体明暗", target: self, action: #selector(adaptiveChanged))
                adaptive.frame = CGRect(x: 20, y: CGFloat(22 + rows.count * 58), width: 550, height: 25)
                document.addSubview(adaptive)
            }
            item.view = scroll
            tabs.addTabViewItem(item)
        }
        tabs.selectTabViewItem(withIdentifier: initialGroup.rawValue)
        let reset = NSButton(title: "恢复默认值", target: self, action: #selector(resetDefaults))
        reset.bezelStyle = .rounded
        reset.frame = CGRect(x: 18, y: 15, width: 120, height: 30)
        reset.autoresizingMask = [.maxXMargin, .maxYMargin]
        content.addSubview(reset)
        let preview = NSButton(title: "预览当前效果", target: self, action: #selector(previewEffect))
        preview.bezelStyle = .rounded
        preview.frame = CGRect(x: 520, y: 15, width: 142, height: 30)
        preview.autoresizingMask = [.minXMargin, .maxYMargin]
        content.addSubview(preview)
        update(settings)
    }

    private func addRow(index: Int, y: CGFloat, to document: NSView) {
        let parameter = EffectParameter.all[index]
        let label = NSTextField(labelWithString: parameter.title)
        label.frame = CGRect(x: 20, y: y + 2, width: 154, height: 21)
        document.addSubview(label)
        let slider = sliders[index]
        slider.minValue = Double(parameter.range.lowerBound * parameter.scale)
        slider.maxValue = Double(parameter.range.upperBound * parameter.scale)
        slider.tag = index
        slider.target = self
        slider.action = #selector(sliderChanged(_:))
        slider.isContinuous = true
        slider.frame = CGRect(x: 175, y: y, width: 260, height: 24)
        slider.setAccessibilityLabel(parameter.title)
        document.addSubview(slider)
        let field = fields[index]
        field.tag = index
        field.delegate = self
        field.target = self
        field.action = #selector(fieldChanged(_:))
        field.alignment = .right
        field.frame = CGRect(x: 450, y: y, width: 76, height: 24)
        field.setAccessibilityLabel(parameter.title + "数值")
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = false
        formatter.minimumFractionDigits = parameter.decimals
        formatter.maximumFractionDigits = parameter.decimals
        formatter.isLenient = true
        field.formatter = formatter
        document.addSubview(field)
        let unit = NSTextField(labelWithString: parameter.unit)
        unit.frame = CGRect(x: 535, y: y + 2, width: 48, height: 21)
        unit.textColor = .secondaryLabelColor
        document.addSubview(unit)
        if !parameter.hint.isEmpty {
            let hint = NSTextField(labelWithString: parameter.hint)
            hint.font = .systemFont(ofSize: 10.5)
            hint.textColor = .secondaryLabelColor
            hint.frame = CGRect(x: 20, y: y + 28, width: 568, height: 17)
            document.addSubview(hint)
        }
    }

    @objc private func sliderChanged(_ sender: NSSlider) {
        let parameter = EffectParameter.all[sender.tag]
        var value = Float(sender.doubleValue) / parameter.scale
        if parameter.integer { value = value.rounded() }
        settings[keyPath: parameter.keyPath] = value
        commit()
    }

    @objc private func fieldChanged(_ sender: NSTextField) {
        let parameter = EffectParameter.all[sender.tag]
        guard let formatter = sender.formatter as? NumberFormatter,
              let number = formatter.number(from: sender.stringValue) else { update(settings); return }
        settings[keyPath: parameter.keyPath] = number.floatValue / parameter.scale
        commit()
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        if let field = notification.object as? NSTextField { fieldChanged(field) }
    }

    @objc private func adaptiveChanged() {
        settings.adaptiveRelief = adaptive.state == .on
        commit()
    }

    private func commit() {
        settings = settings.normalized()
        update(settings)
        onChange?(settings)
    }

    @objc private func resetDefaults() { settings = .defaults; commit() }
    @objc private func previewEffect() { onPreview?() }
}
