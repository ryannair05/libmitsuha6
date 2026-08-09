import UIKit

/// Polyline renderer with optional timestamped 250/500 ms trailing lines.
final public class MSHFLineView: MSHFView {

    internal var lineThickness: CGFloat = 5 {
        didSet {
            waveLayer.lineWidth = lineThickness
            subwaveLayer?.lineWidth = lineThickness
            subSubwaveLayer?.lineWidth = lineThickness
        }
    }

    private let waveLayer = CAShapeLayer()
    private var subwaveLayer: CAShapeLayer?
    private var subSubwaveLayer: CAShapeLayer?

    convenience init(frame: CGRect, lineThickness: CGFloat) {
        self.init(frame: frame)
        self.lineThickness = lineThickness
    }

    override public func initializeWaveLayers() {
        layer.sublayers = nil
        subwaveLayer = nil
        subSubwaveLayer = nil
        let clear = CGColor(gray: 0, alpha: 0)

        waveLayer.frame = bounds
        waveLayer.contentsScale = contentScaleFactor
        waveLayer.zPosition = 0
        waveLayer.lineWidth = lineThickness
        waveLayer.fillColor = clear
        waveLayer.compositingFilter = siriEnabled ? "screenBlendMode" : nil
        layer.addSublayer(waveLayer)

        if siriEnabled {
            let second = CAShapeLayer()
            let third = CAShapeLayer()
            second.frame = bounds
            third.frame = bounds
            second.contentsScale = contentScaleFactor
            third.contentsScale = contentScaleFactor
            second.zPosition = -1
            third.zPosition = -2
            second.lineWidth = lineThickness
            third.lineWidth = lineThickness
            second.fillColor = clear
            third.fillColor = clear
            second.compositingFilter = "screenBlendMode"
            third.compositingFilter = "screenBlendMode"
            layer.addSublayer(second)
            layer.addSublayer(third)
            subwaveLayer = second
            subSubwaveLayer = third
        }
        resetWaveLayers()
    }

    override public func resetWaveLayers() {
        waveLayer.frame = bounds
        subwaveLayer?.frame = bounds
        subSubwaveLayer?.frame = bounds
        let path = createPath(points: points)
        waveLayer.path = path
        subwaveLayer?.path = path
        subSubwaveLayer?.path = path
    }

    @objc override public func updateWave(_ waveColor: CGColor, subwaveColor: CGColor) {
        super.updateWave(waveColor, subwaveColor: subwaveColor)
        waveLayer.strokeColor = waveColor
        waveLayer.compositingFilter = nil
        subwaveLayer?.compositingFilter = nil
        subSubwaveLayer?.compositingFilter = nil
    }

    @objc override public func updateWave(_ waveColor: CGColor, subwaveColor: CGColor, subSubwaveColor: CGColor) {
        super.updateWave(waveColor, subwaveColor: subwaveColor, subSubwaveColor: subSubwaveColor)
        waveLayer.strokeColor = waveColor
        subwaveLayer?.strokeColor = subwaveColor
        subSubwaveLayer?.strokeColor = subSubwaveColor
        waveLayer.compositingFilter = "screenBlendMode"
        subwaveLayer?.compositingFilter = "screenBlendMode"
        subSubwaveLayer?.compositingFilter = "screenBlendMode"
    }

    override public func redraw() {
        mshf_setPath(createPath(points: points), for: waveLayer,
                     animationKey: "mshf.path")
        if let subwaveLayer {
            mshf_setPath(createPath(points: mshfPoints250),
                         for: subwaveLayer, animationKey: "mshf.path")
        }
        if let subSubwaveLayer {
            mshf_setPath(createPath(points: mshfPoints500),
                         for: subSubwaveLayer,
                         animationKey: "mshf.path")
        }
    }

    override public func mshf_finalizePoints() {
        points[numberOfPoints - 1] = CGPoint(x: bounds.width, y: waveOffset)
    }

    private func createPath(points source: UnsafePointer<CGPoint>) -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: waveOffset))
        if numberOfPoints > 1 {
            for index in 1..<numberOfPoints {
                path.addLine(to: source[index])
            }
        }
        return path
    }
}
