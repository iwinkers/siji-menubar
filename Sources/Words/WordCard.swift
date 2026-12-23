import Cocoa

// MARK: - 背景

/// 不透明背景：避免毛玻璃材质在窗口激活/失活时改变文字渲染（字重、明暗跳变）
final class CardBackgroundView: NSView {
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { false }
    override func draw(_ dirtyRect: NSRect) {
        NSColor.controlBackgroundColor.setFill()
        dirtyRect.fill()
    }
}

// MARK: - 气泡内容



func dlog(_ msg: String) {
    let line = "[\(Date())] \(msg)\n"
    let url = URL(fileURLWithPath: "/tmp/cet4.log")
    if let h = try? FileHandle(forWritingTo: url) {
        h.seekToEndOfFile()
        h.write(line.data(using: .utf8)!)
        try? h.close()
    } else {
        try? line.data(using: .utf8)?.write(to: url)
    }
}

final class GlassRimView: NSView {
    private let radius: CGFloat
    init(cornerRadius: CGFloat) {
        radius = cornerRadius
        super.init(frame: .zero)
        wantsLayer = true
        layer?.masksToBounds = true
        layer?.cornerRadius = cornerRadius
    }
    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func draw(_ dirtyRect: NSRect) {
        let dark = effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let inset = bounds.insetBy(dx: 0.75, dy: 0.75)
        let path = NSBezierPath(roundedRect: inset, xRadius: radius, yRadius: radius)

        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let cgPath = CGPath(roundedRect: inset, cornerWidth: radius, cornerHeight: radius, transform: nil)

        // 镜面高光：从左上方的强反光渐变到右下方的微弱冷光
        ctx.saveGState()
        ctx.addPath(cgPath)
        ctx.setLineWidth(1.6)
        ctx.replacePathWithStrokedPath()
        ctx.clip()
        let edgeGradient = NSGradient(colors: [
            NSColor.white.withAlphaComponent(dark ? 0.55 : 0.75),
            NSColor.white.withAlphaComponent(dark ? 0.06 : 0.12)
        ])
        edgeGradient?.draw(in: bounds, angle: -55)
        ctx.restoreGState()

        // 顶部液体高光
        ctx.saveGState()
        ctx.addPath(cgPath)
        ctx.clip()
        let topHeight = min(bounds.height, 110)
        let sheen = NSGradient(colors: [
            NSColor.white.withAlphaComponent(dark ? 0.20 : 0.30),
            NSColor.white.withAlphaComponent(0.02),
            NSColor.white.withAlphaComponent(0.0)
        ])
        sheen?.draw(in: NSRect(x: 0, y: bounds.height - topHeight, width: bounds.width, height: topHeight), angle: -90)

        // 底部内阴影，制造厚度
        let bottomHeight = min(bounds.height * 0.45, 90)
        let innerShadow = NSGradient(colors: [
            NSColor.black.withAlphaComponent(dark ? 0.22 : 0.10),
            NSColor.black.withAlphaComponent(0.0)
        ])
        innerShadow?.draw(in: NSRect(x: 0, y: 0, width: bounds.width, height: bottomHeight), angle: 90)
        ctx.restoreGState()

        // 左上角弧光
        ctx.saveGState()
        ctx.addPath(cgPath)
        ctx.clip()
        let glow = NSGradient(colors: [
            NSColor.white.withAlphaComponent(dark ? 0.22 : 0.32),
            NSColor.white.withAlphaComponent(0.0)
        ])
        glow?.draw(in: NSRect(x: -40, y: bounds.height - 120, width: 170, height: 120), angle: -35)
        ctx.restoreGState()

        NSColor.black.withAlphaComponent(0.001).setFill()
        path.fill()
    }
}

enum GlassSetting {
    static let key = "glassStrength"
    static let fallback: Double = 0.2
    static var value: Double {
        if let v = UserDefaults.standard.object(forKey: key) as? Double { return min(max(v, 0), 1) }
        return fallback
    }
    static func set(_ v: Double) { UserDefaults.standard.set(min(max(v, 0), 1), forKey: key) }
}

final class CardController: NSViewController {
    private let wordLabel = NSTextField(labelWithString: "")
    private let usLabel = NSTextField(labelWithString: "")
    private let ukLabel = NSTextField(labelWithString: "")
    private let meaningLabel = NSTextField(wrappingLabelWithString: "")
    private let exampleEnLabel = NSTextField(wrappingLabelWithString: "")
    private let exampleCnLabel = NSTextField(wrappingLabelWithString: "")
    private let cnRow = NSView()
    private let phraseLabel = NSTextField(wrappingLabelWithString: "")
    private let idiomTitleLabel = NSTextField(wrappingLabelWithString: "")
    private let idiomMeaningLabel = NSTextField(wrappingLabelWithString: "")
    private let idiomSourceLabel = NSTextField(wrappingLabelWithString: "")
    private let idiomDivider = NSBox()
    private let idiomStack = NSStackView()
    private let footerLabel = NSTextField(labelWithString: "")
    private let speakButton = NSButton()
    private let nextButton = NSButton()
    private let openButton = NSButton()

    var onSpeak: (() -> Void)?
    var onNext: (() -> Void)?
    var onOpen: (() -> Void)?

    /// 嵌进「四季」面板时不再自带玻璃底板（面板本身已经是系统毛玻璃，套两层框很难看）
    var embedded = false
    var width: CGFloat = 384
    private var glassViewRef: Any?
    private var infoStack: NSStackView!
    private var mainStack: NSStackView!
    private let infoDivider = NSBox()

    func applyGlassStrength(_ v: Double) {
        guard #available(macOS 26.0, *), let g = glassViewRef as? NSGlassEffectView else { return }
        let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let alpha = 0.02 + 0.16 * min(max(v, 0), 1)
        g.tintColor = dark ? NSColor.black.withAlphaComponent(alpha) : NSColor.white.withAlphaComponent(alpha)
    }

    override func loadView() {
        let root = NSView()
        root.translatesAutoresizingMaskIntoConstraints = false

        let glassHost: NSView
        if embedded {
            // 直接铺在面板上，不画自己的圆角/边框
            glassHost = root
        } else if #available(macOS 26.0, *) {
            let glass = NSGlassEffectView()
            glass.style = .clear
            glass.cornerRadius = 22
            if #available(macOS 27.0, *) { glass.effectIsInteractive = false }
            glassViewRef = glass
            let dark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            glass.tintColor = dark ? NSColor.black.withAlphaComponent(0.04) : NSColor.white.withAlphaComponent(0.05)
            glass.translatesAutoresizingMaskIntoConstraints = false
            glass.contentView = root
            NSLayoutConstraint.activate([
                root.leadingAnchor.constraint(equalTo: glass.leadingAnchor),
                root.trailingAnchor.constraint(equalTo: glass.trailingAnchor),
                root.topAnchor.constraint(equalTo: glass.topAnchor),
                root.bottomAnchor.constraint(equalTo: glass.bottomAnchor)
            ])
            glassHost = glass
        } else {
            let fx = NSVisualEffectView()
            fx.material = .hudWindow
            fx.blendingMode = .behindWindow
            fx.state = .active
            fx.wantsLayer = true
            fx.layer?.cornerRadius = 18
            fx.layer?.masksToBounds = true
            fx.translatesAutoresizingMaskIntoConstraints = false
            fx.addSubview(root)
            NSLayoutConstraint.activate([
                root.leadingAnchor.constraint(equalTo: fx.leadingAnchor),
                root.trailingAnchor.constraint(equalTo: fx.trailingAnchor),
                root.topAnchor.constraint(equalTo: fx.topAnchor),
                root.bottomAnchor.constraint(equalTo: fx.bottomAnchor)
            ])
            glassHost = fx
        }

        wordLabel.font = .systemFont(ofSize: 30, weight: .semibold)
        wordLabel.textColor = .labelColor
        wordLabel.lineBreakMode = .byTruncatingTail

        usLabel.font = .systemFont(ofSize: 13.5, weight: .regular)
        usLabel.textColor = .secondaryLabelColor
        usLabel.lineBreakMode = .byTruncatingTail

        ukLabel.font = .systemFont(ofSize: 13.5, weight: .regular)
        ukLabel.textColor = .tertiaryLabelColor
        ukLabel.lineBreakMode = .byTruncatingTail

        meaningLabel.font = .systemFont(ofSize: 15, weight: .regular)
        meaningLabel.textColor = .labelColor
        meaningLabel.maximumNumberOfLines = 0
        meaningLabel.preferredMaxLayoutWidth = width - 36

        exampleEnLabel.font = .systemFont(ofSize: 14, weight: .regular)
        exampleEnLabel.textColor = .labelColor
        exampleEnLabel.maximumNumberOfLines = 0
        exampleEnLabel.preferredMaxLayoutWidth = width - 36

        exampleCnLabel.font = .systemFont(ofSize: 13, weight: .regular)
        exampleCnLabel.textColor = .secondaryLabelColor
        exampleCnLabel.maximumNumberOfLines = 0
        exampleCnLabel.lineBreakMode = .byWordWrapping
        exampleCnLabel.cell?.wraps = true
        exampleCnLabel.cell?.isScrollable = false
        exampleCnLabel.preferredMaxLayoutWidth = width - 36

        phraseLabel.font = .systemFont(ofSize: 13.5, weight: .regular)
        phraseLabel.textColor = .secondaryLabelColor
        phraseLabel.maximumNumberOfLines = 0
        phraseLabel.preferredMaxLayoutWidth = width - 36

        footerLabel.font = .systemFont(ofSize: 11.5, weight: .regular)
        footerLabel.textColor = .tertiaryLabelColor

        idiomTitleLabel.maximumNumberOfLines = 0
        idiomTitleLabel.preferredMaxLayoutWidth = width - 36
        idiomMeaningLabel.font = .systemFont(ofSize: 15, weight: .regular)
        idiomMeaningLabel.textColor = .secondaryLabelColor
        idiomMeaningLabel.maximumNumberOfLines = 0
        idiomMeaningLabel.preferredMaxLayoutWidth = width - 36
        idiomSourceLabel.maximumNumberOfLines = 0
        idiomSourceLabel.preferredMaxLayoutWidth = width - 36
        idiomDivider.boxType = .separator

        for l in [wordLabel, usLabel, ukLabel, meaningLabel, exampleEnLabel, exampleCnLabel, phraseLabel, idiomTitleLabel, idiomMeaningLabel, idiomSourceLabel, footerLabel] {
            l.isSelectable = false
            l.isEditable = false
            l.refusesFirstResponder = true
        }

        infoDivider.boxType = .separator
        infoDivider.translatesAutoresizingMaskIntoConstraints = false

        exampleCnLabel.translatesAutoresizingMaskIntoConstraints = false
        cnRow.addSubview(exampleCnLabel)
        NSLayoutConstraint.activate([
            exampleCnLabel.leadingAnchor.constraint(equalTo: cnRow.leadingAnchor, constant: 12),
            exampleCnLabel.trailingAnchor.constraint(equalTo: cnRow.trailingAnchor),
            exampleCnLabel.topAnchor.constraint(equalTo: cnRow.topAnchor),
            exampleCnLabel.bottomAnchor.constraint(equalTo: cnRow.bottomAnchor)
        ])

        infoStack = NSStackView(views: [phraseLabel, infoDivider, exampleEnLabel, cnRow])
        infoStack.orientation = .vertical
        infoStack.alignment = .width
        infoStack.spacing = 7
        infoStack.detachesHiddenViews = true
        for l in [exampleEnLabel, cnRow, phraseLabel, infoDivider] {
            l.widthAnchor.constraint(equalTo: infoStack.widthAnchor).isActive = true
        }

        speakButton.image = NSImage(systemSymbolName: "speaker.wave.2.fill", accessibilityDescription: "发音")
        speakButton.focusRingType = .none
        speakButton.isBordered = false
        speakButton.imagePosition = .imageOnly
        speakButton.contentTintColor = .controlAccentColor
        speakButton.target = self
        speakButton.action = #selector(speakTapped)
        speakButton.toolTip = "播放发音"
        speakButton.translatesAutoresizingMaskIntoConstraints = false

        nextButton.title = "换一个"
        nextButton.bezelStyle = .rounded
        nextButton.controlSize = .regular
        nextButton.font = .systemFont(ofSize: 13, weight: .medium)
        nextButton.focusRingType = .none
        nextButton.target = self
        nextButton.action = #selector(nextTapped)

        openButton.title = "在网站中打开"
        openButton.bezelStyle = .rounded
        openButton.controlSize = .regular
        openButton.font = .systemFont(ofSize: 13, weight: .medium)
        openButton.focusRingType = .none
        openButton.target = self
        openButton.action = #selector(openTapped)

        let ipaRow = NSStackView(views: [usLabel, ukLabel])
        ipaRow.orientation = .horizontal
        ipaRow.spacing = 10
        ipaRow.alignment = .firstBaseline

        let titleRow = NSStackView(views: [wordLabel, speakButton])
        titleRow.orientation = .horizontal
        titleRow.spacing = 8
        titleRow.alignment = .centerY
        titleRow.setHuggingPriority(.defaultLow, for: .horizontal)
        wordLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        speakButton.widthAnchor.constraint(equalToConstant: 22).isActive = true
        speakButton.heightAnchor.constraint(equalToConstant: 22).isActive = true

        let divider = NSBox()
        divider.boxType = .separator

        idiomStack.orientation = .vertical
        idiomStack.alignment = .width
        idiomStack.spacing = 5
        idiomStack.detachesHiddenViews = true
        idiomStack.setViews([idiomDivider, idiomTitleLabel, idiomMeaningLabel, idiomSourceLabel], in: .top)
        idiomStack.setCustomSpacing(11, after: idiomTitleLabel)
        idiomStack.setCustomSpacing(7, after: idiomMeaningLabel)
        for v in [idiomDivider, idiomTitleLabel, idiomMeaningLabel, idiomSourceLabel] {
            v.widthAnchor.constraint(equalTo: idiomStack.widthAnchor).isActive = true
        }

        let buttonRow = NSStackView(views: [nextButton, openButton])
        buttonRow.orientation = .horizontal
        buttonRow.spacing = 8
        buttonRow.distribution = .fillEqually

        // 顺序：词义/例句/短语 → 分隔线 → 同步状态 → 按钮 → 每日成语（固定压在卡片最底部）
        let stack = NSStackView(views: [titleRow, ipaRow, meaningLabel, infoStack, divider, footerLabel, buttonRow, idiomStack])
        stack.orientation = .vertical
        stack.alignment = .leading
        stack.spacing = 9
        stack.setCustomSpacing(3, after: titleRow)
        stack.setCustomSpacing(12, after: meaningLabel)
        stack.setCustomSpacing(12, after: infoStack)
        stack.setCustomSpacing(10, after: divider)
        stack.setCustomSpacing(14, after: buttonRow)
        stack.translatesAutoresizingMaskIntoConstraints = false
        mainStack = stack

        titleRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        meaningLabel.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        infoStack.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        idiomStack.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        divider.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true
        buttonRow.widthAnchor.constraint(equalTo: stack.widthAnchor).isActive = true

        root.addSubview(stack)
        let inset: CGFloat = embedded ? 0 : 18
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: root.leadingAnchor, constant: inset),
            stack.trailingAnchor.constraint(equalTo: root.trailingAnchor, constant: -inset),
            stack.topAnchor.constraint(equalTo: root.topAnchor, constant: embedded ? 0 : 16),
            stack.bottomAnchor.constraint(equalTo: root.bottomAnchor, constant: embedded ? 0 : -14),
            root.widthAnchor.constraint(equalToConstant: width)
        ])

        self.view = glassHost
    }

    func render(_ word: Word, footer: String, nextTitle: String = "换一个", idiom: ChineseIdiom? = nil) {
        wordLabel.stringValue = word.w
        usLabel.stringValue = word.us.isEmpty ? "" : "美 \(word.us)"
        ukLabel.stringValue = word.uk.isEmpty ? "" : "英 \(word.uk)"
        meaningLabel.stringValue = word.m

        if let en = word.e, !en.isEmpty {
            let isSentence = en.hasSuffix(".") || en.hasSuffix("!") || en.hasSuffix("?")
            exampleEnLabel.stringValue = isSentence ? "“" + en + "”" : en
            exampleEnLabel.isHidden = false
        } else {
            exampleEnLabel.stringValue = ""
            exampleEnLabel.isHidden = true
        }
        if let cn = word.ec, !cn.isEmpty {
            exampleCnLabel.attributedStringValue = CardController.translationText(cn)
            exampleCnLabel.invalidateIntrinsicContentSize()
            cnRow.isHidden = false
        } else {
            exampleCnLabel.stringValue = ""
            cnRow.isHidden = true
        }
        let hasPhrase = !(word.p ?? "").isEmpty
        let hasExample = !(word.e ?? "").isEmpty
        infoDivider.isHidden = !(hasPhrase && hasExample)

        if let ph = word.p, !ph.isEmpty {
            let cnPart = (word.pc ?? "")
            phraseLabel.attributedStringValue = CardController.phraseText(ph, cnPart)
            phraseLabel.isHidden = false
        } else {
            phraseLabel.stringValue = ""
            phraseLabel.isHidden = true
        }

        footerLabel.stringValue = footer
        nextButton.title = nextTitle
        nextButton.attributedTitle = NSAttributedString(string: nextTitle, attributes: [
            .font: NSFont.systemFont(ofSize: 12.5, weight: .medium)
        ])

        if let idiom {
            idiomStack.isHidden = false
            idiomTitleLabel.attributedStringValue = CardController.idiomTitle(idiom.w)
            idiomTitleLabel.invalidateIntrinsicContentSize()
            idiomMeaningLabel.stringValue = idiom.m
            idiomMeaningLabel.isHidden = false
            if idiom.s.isEmpty {
                idiomSourceLabel.stringValue = ""
                idiomSourceLabel.isHidden = true
            } else {
                idiomSourceLabel.attributedStringValue = CardController.idiomSourceText(idiom.s)
                idiomSourceLabel.invalidateIntrinsicContentSize()
                idiomSourceLabel.isHidden = false
            }
            idiomDivider.isHidden = false
        } else {
            idiomStack.isHidden = true
        }

        view.layoutSubtreeIfNeeded()
    }

    /// 出处行：「出处」小标签 + 浅色正文
    static func idiomSourceText(_ src: String) -> NSAttributedString {
        let out = NSMutableAttributedString()
        out.append(NSAttributedString(string: "出处", attributes: [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
            .foregroundColor: NSColor.tertiaryLabelColor,
            .kern: 0.6
        ]))
        out.append(NSAttributedString(string: "  " + src, attributes: [
            .font: NSFont.systemFont(ofSize: 13.5, weight: .regular),
            .foregroundColor: NSColor.secondaryLabelColor
        ]))
        return out
    }

    /// 每日成语标题：「成语」小标签 + 加粗成语
    static func idiomTitle(_ w: String) -> NSAttributedString {
        let out = NSMutableAttributedString()
        out.append(NSAttributedString(string: "每日成语", attributes: [
            .font: NSFont.systemFont(ofSize: 11.5, weight: .semibold),
            .foregroundColor: NSColor.tertiaryLabelColor,
            .kern: 0.6
        ]))
        out.append(NSAttributedString(string: "  " + w, attributes: [
            .font: NSFont.systemFont(ofSize: 24, weight: .semibold),
            .foregroundColor: NSColor.labelColor
        ]))
        return out
    }

    /// 调试用：按纵向顺序给出每个区块的名称
    var debugStackOrder: [String] {
        let views: [NSView] = mainStack?.arrangedSubviews ?? []
        return views.map { v in
            if v === idiomStack { return "每日成语块" }
            if v === footerLabel { return "同步状态行" }
            if v is NSStackView {
                let sv = v as! NSStackView
                if sv.arrangedSubviews.contains(where: { $0 === nextButton }) { return "按钮行(下一个/打开网站)" }
                if sv === infoStack { return "例句/短语区" }
                if sv.arrangedSubviews.contains(where: { $0 === wordLabel }) { return "单词标题行" }
                return "其它栈"
            }
            if v is NSBox { return "分隔线" }
            if v === meaningLabel { return "释义" }
            return "其它"
        }
    }

    var fittingSize: NSSize {
        view.layoutSubtreeIfNeeded()
        return view.fittingSize
    }

    /// 嵌进 SwiftUI 时用的固定高度（离屏实测 384×400，取 400 留一点余量）
    static let preferredHeight: CGFloat = 400

    @objc private func speakTapped() { onSpeak?() }
    @objc private func nextTapped() { onNext?() }
    @objc private func openTapped() { onOpen?() }

    // MARK: 文案样式

    /// 例句中文翻译：小一号、更浅、整段缩进，视觉上从属于上面那句英文
    static func translationText(_ cn: String) -> NSAttributedString {
        return NSAttributedString(string: cn, attributes: [
            .font: NSFont.systemFont(ofSize: 13, weight: .regular),
            .foregroundColor: NSColor.tertiaryLabelColor
        ])
    }

    /// 短语：标签 + 加粗英文 + 浅色中文，和例句翻译明显区分
    static func phraseText(_ en: String, _ cn: String) -> NSAttributedString {
        let out = NSMutableAttributedString()
        out.append(NSAttributedString(string: "短语", attributes: [
            .font: NSFont.systemFont(ofSize: 10.5, weight: .semibold),
            .foregroundColor: NSColor.tertiaryLabelColor,
            .kern: 0.6
        ]))
        out.append(NSAttributedString(string: "  ", attributes: [
            .font: NSFont.systemFont(ofSize: 11)
        ]))
        out.append(NSAttributedString(string: en, attributes: [
            .font: NSFont.systemFont(ofSize: 14, weight: .semibold),
            .foregroundColor: NSColor.labelColor
        ]))
        if !cn.isEmpty {
            out.append(NSAttributedString(string: "  " + cn, attributes: [
                .font: NSFont.systemFont(ofSize: 13, weight: .regular),
                .foregroundColor: NSColor.secondaryLabelColor
            ]))
        }
        return out
    }
}

