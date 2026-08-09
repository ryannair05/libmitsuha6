import UIKit

/// Filled curved waveform renderer with optional timestamped trailing waves.
final public class MSHFJelloView: MSHFView {

    private let waveLayer = CAShapeLayer()
    private let subwaveLayer = CAShapeLayer()
    private var subSubwaveLayer: CAShapeLayer?

    override public func initializeWaveLayers() {
        layer.sublayers = nil
        subSubwaveLayer = nil

        waveLayer.frame = bounds
        subwaveLayer.frame = bounds
        waveLayer.contentsScale = contentScaleFactor
        subwaveLayer.contentsScale = contentScaleFactor
        waveLayer.zPosition = 0
        subwaveLayer.zPosition = -1
        waveLayer.compositingFilter = siriEnabled ? "screenBlendMode" : nil
        subwaveLayer.compositingFilter = siriEnabled ? "screenBlendMode" : nil
        layer.addSublayer(waveLayer)
        layer.addSublayer(subwaveLayer)

        if siriEnabled {
            let thirdLayer = CAShapeLayer()
            thirdLayer.frame = bounds
            thirdLayer.contentsScale = contentScaleFactor
            thirdLayer.zPosition = -2
            thirdLayer.compositingFilter = "screenBlendMode"
            layer.addSublayer(thirdLayer)
            subSubwaveLayer = thirdLayer
        }
        resetWaveLayers()
    }

    override public func resetWaveLayers() {
        waveLayer.frame = bounds
        subwaveLayer.frame = bounds
        subSubwaveLayer?.frame = bounds
        let path = createPath(points: points)
        waveLayer.path = path
        subwaveLayer.path = path
        subSubwaveLayer?.path = path
    }

    @objc override public func updateWave(_ waveColor: CGColor, subwaveColor: CGColor) {
        super.updateWave(waveColor, subwaveColor: subwaveColor)
        waveLayer.fillColor = waveColor
        subwaveLayer.fillColor = subwaveColor
        waveLayer.compositingFilter = nil
        subwaveLayer.compositingFilter = nil
        subSubwaveLayer?.compositingFilter = nil
    }

    @objc override public func updateWave(_ waveColor: CGColor, subwaveColor: CGColor, subSubwaveColor: CGColor) {
        super.updateWave(waveColor, subwaveColor: subwaveColor, subSubwaveColor: subSubwaveColor)
        waveLayer.fillColor = waveColor
        subwaveLayer.fillColor = subwaveColor
        subSubwaveLayer?.fillColor = subSubwaveColor
        waveLayer.compositingFilter = "screenBlendMode"
        subwaveLayer.compositingFilter = "screenBlendMode"
        subSubwaveLayer?.compositingFilter = "screenBlendMode"
    }

    override public func redraw() {
        mshf_setPath(createPath(points: points), for: waveLayer,
                     animationKey: "mshf.path")
        mshf_setPath(createPath(points: mshfPoints250), for: subwaveLayer,
                     animationKey: "mshf.path")
        if let subSubwaveLayer {
            mshf_setPath(createPath(points: mshfPoints500),
                         for: subSubwaveLayer,
                         animationKey: "mshf.path")
        }
    }

    override public func mshf_finalizePoints() {
        points[0].y = waveOffset
        points[numberOfPoints - 1] = CGPoint(x: bounds.width, y: waveOffset)
    }

    private func midPoint(_ p1: CGPoint, _ p2: CGPoint) -> CGPoint {
        CGPoint(x: (p1.x + p2.x) / 2, y: (p1.y + p2.y) / 2)
    }

    private func controlPoint(_ p1: CGPoint, _ p2: CGPoint) -> CGPoint {
        var control = midPoint(p1, p2)
        let delta = abs(p2.y - control.y)
        if p1.y < p2.y {
            control.y += delta
        } else if p1.y > p2.y {
            control.y -= delta
        }
        return control
    }

    private func createPath(points source: UnsafePointer<CGPoint>) -> CGPath {
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: bounds.height))
        var p1 = source[0]
        path.addLine(to: p1)
        if numberOfPoints > 1 {
            for index in 1..<numberOfPoints {
                let p2 = source[index]
                let middle = midPoint(p1, p2)
                path.addQuadCurve(to: middle, control: controlPoint(middle, p1))
                path.addQuadCurve(to: p2, control: controlPoint(middle, p2))
                p1 = p2
            }
        }
        path.addLine(to: CGPoint(x: bounds.width, y: bounds.height))
        return path
    }
}
