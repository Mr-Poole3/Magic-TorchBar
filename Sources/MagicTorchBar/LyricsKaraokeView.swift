import AppKit
import QuartzCore

final class LyricsKaraokeView: NSView {
    private let containerLayer = CALayer()
    private let baseTextLayer = CATextLayer()
    private let highlightTextLayer = CATextLayer()
    private let maskGradientLayer = CAGradientLayer()

    private let lyricFont = NSFont.systemFont(ofSize: 13.5, weight: .medium)
    private var currentText = ""
    private var currentLineKey = ""
    private var currentProgress: CGFloat = 0
    private var measuredTextWidth: CGFloat = 0

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        setupLayers()
    }

    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setupLayers()
    }

    private func setupLayers() {
        wantsLayer = true
        layer?.masksToBounds = true

        let scale: CGFloat = 2.0

        configureTextLayer(baseTextLayer, color: NSColor.white.withAlphaComponent(0.50).cgColor, scale: scale)
        configureTextLayer(highlightTextLayer, color: NSColor.white.cgColor, scale: scale)

        maskGradientLayer.startPoint = CGPoint(x: 0.0, y: 0.5)
        maskGradientLayer.endPoint = CGPoint(x: 1.0, y: 0.5)
        maskGradientLayer.colors = [
            NSColor.white.cgColor,
            NSColor.white.cgColor,
            NSColor.clear.cgColor,
            NSColor.clear.cgColor
        ]
        maskGradientLayer.locations = [0, 0, 0, 1]
        highlightTextLayer.mask = maskGradientLayer

        containerLayer.addSublayer(baseTextLayer)
        containerLayer.addSublayer(highlightTextLayer)
        layer?.addSublayer(containerLayer)
    }

    private func configureTextLayer(_ textLayer: CATextLayer, color: CGColor, scale: CGFloat) {
        textLayer.font = lyricFont
        textLayer.fontSize = lyricFont.pointSize
        textLayer.foregroundColor = color
        textLayer.contentsScale = scale
        textLayer.alignmentMode = .center
        textLayer.truncationMode = .none
        textLayer.isWrapped = false
    }

    override func layout() {
        super.layout()
        updateLayoutAndProgress(animated: false)
    }

    func update(text: String, progress: CGFloat, lineKey: String) {
        let lineChanged = (lineKey != currentLineKey || text != currentText)
        currentText = text
        currentLineKey = lineKey
        currentProgress = min(max(progress, 0), 1)

        guard lineChanged else {
            updateLayoutAndProgress(animated: false)
            return
        }

        // 文字、布局放进同一个事务一次提交：分开提交会先渲染出「新文字 + 上一句的位置/高亮」的错位帧。
        // 换句不做交叉淡化（CATransition 会让上下句叠在一起），只让新句自己淡入。
        let attrs: [NSAttributedString.Key: Any] = [.font: lyricFont]
        measuredTextWidth = max(ceil((text as NSString).size(withAttributes: attrs).width) + 2, 1)

        CATransaction.begin()
        CATransaction.setDisableActions(true)
        baseTextLayer.string = text
        highlightTextLayer.string = text
        updateLayoutAndProgress(animated: false)
        CATransaction.commit()

        let fadeIn = CABasicAnimation(keyPath: "opacity")
        fadeIn.fromValue = 0.0
        fadeIn.toValue = 1.0
        fadeIn.duration = 0.12
        containerLayer.add(fadeIn, forKey: "lineFadeIn")
    }

    private func updateLayoutAndProgress(animated: Bool) {
        let viewWidth = bounds.width
        let viewHeight = bounds.height
        guard viewWidth > 0, viewHeight > 0 else { return }

        let textHeight: CGFloat = ceil(lyricFont.ascender - lyricFont.descender + 2)
        let y = floor((viewHeight - textHeight) / 2.0)

        let horizontalPadding: CGFloat = 8
        let availableWidth = max(viewWidth - horizontalPadding * 2, 1)
        let needsPanning = measuredTextWidth > availableWidth
        let layerWidth = max(measuredTextWidth, 1)

        let containerX: CGFloat
        if needsPanning {
            let maxOffset = measuredTextWidth - availableWidth
            let panStart: CGFloat = 0.20
            let panEnd: CGFloat = 0.85
            let panRatio: CGFloat
            if currentProgress <= panStart {
                panRatio = 0
            } else if currentProgress >= panEnd {
                panRatio = 1
            } else {
                panRatio = (currentProgress - panStart) / (panEnd - panStart)
            }
            containerX = horizontalPadding - maxOffset * panRatio
        } else {
            containerX = floor((viewWidth - layerWidth) / 2.0)
        }

        let feather: CGFloat = min(0.12, max(0.03, 12.0 / layerWidth))
        let edge = currentProgress * (1.0 + 2.0 * feather) - feather
        let stop1 = min(max(edge - feather, 0.0), 1.0)
        let stop2 = min(max(edge + feather, 0.0), 1.0)

        CATransaction.begin()
        CATransaction.setDisableActions(!animated)

        containerLayer.frame = CGRect(x: containerX, y: 0, width: layerWidth, height: viewHeight)
        let textFrame = CGRect(x: 0, y: y, width: layerWidth, height: textHeight)
        baseTextLayer.alignmentMode = .left
        highlightTextLayer.alignmentMode = .left
        baseTextLayer.frame = textFrame
        highlightTextLayer.frame = textFrame
        maskGradientLayer.frame = CGRect(origin: .zero, size: textFrame.size)
        maskGradientLayer.locations = [
            0.0 as NSNumber,
            stop1 as NSNumber,
            stop2 as NSNumber,
            1.0 as NSNumber
        ]

        CATransaction.commit()
    }
}
