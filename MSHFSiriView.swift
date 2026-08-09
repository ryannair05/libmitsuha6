import UIKit

/// Three-color renderer mirrored in path space around ``MSHFView/waveOffset``.
final public class MSHFSiriView: MSHFView {

    private let waveLayer = CAShapeLayer()
    private let reflectedWaveLayer = CAShapeLayer()
    private let subwaveLayer = CAShapeLayer()
    private let reflectedSubwaveLayer = CAShapeLayer()
    private let thirdWaveLayer = CAShapeLayer()
    private let reflectedThirdWaveLayer = CAShapeLayer()

    override public func initializeWaveLayers() {
        layer.sublayers = nil
        let layers = [waveLayer, reflectedWaveLayer, subwaveLayer,
                      reflectedSubwaveLayer, thirdWaveLayer,
                      reflectedThirdWaveLayer]
        for (index, shapeLayer) in layers.enumerated() {
            layout(shapeLayer)
            shapeLayer.zPosition = -CGFloat(index / 2)
            layer.addSublayer(shapeLayer)
        }
        resetWaveLayers()
    }

    override public func resetWaveLayers() {
        let path = createPath(points: points)
        let pairs = [(waveLayer, reflectedWaveLayer),
                     (subwaveLayer, reflectedSubwaveLayer),
                     (thirdWaveLayer, reflectedThirdWaveLayer)]
        for (normal, reflected) in pairs {
            layout(normal)
            layout(reflected)
            normal.transform = CATransform3DIdentity
            reflected.transform = CATransform3DIdentity
            normal.path = path
            reflected.path = reflectedPath(path)
        }
    }

    override public func updateWave(_ waveColor: CGColor, subwaveColor: CGColor) {
        updateWave(waveColor, subwaveColor: subwaveColor,
                   subSubwaveColor: subwaveColor)
    }

    override public func updateWave(_ waveColor: CGColor, subwaveColor: CGColor, subSubwaveColor: CGColor) {
        super.updateWave(waveColor, subwaveColor: subwaveColor, subSubwaveColor: subSubwaveColor)
        waveLayer.fillColor = waveColor
        reflectedWaveLayer.fillColor = waveColor
        subwaveLayer.fillColor = subwaveColor
        reflectedSubwaveLayer.fillColor = subwaveColor
        thirdWaveLayer.fillColor = subSubwaveColor
        reflectedThirdWaveLayer.fillColor = subSubwaveColor
        for shapeLayer in [waveLayer, reflectedWaveLayer, subwaveLayer,
                           reflectedSubwaveLayer, thirdWaveLayer,
                           reflectedThirdWaveLayer] {
            shapeLayer.compositingFilter = "screenBlendMode"
        }
    }

    override public func redraw() {
        updatePair(waveLayer, reflectedWaveLayer, points: points)
        updatePair(subwaveLayer, reflectedSubwaveLayer, points: mshfPoints250)
        updatePair(thirdWaveLayer, reflectedThirdWaveLayer, points: mshfPoints500)
    }

    override public func mshf_finalizePoints() {
        points[0].y = waveOffset
        points[numberOfPoints - 1] = CGPoint(x: bounds.width, y: waveOffset)
    }

    private func updatePair(_ normal: CAShapeLayer, _ reflected: CAShapeLayer,
                            points source: UnsafePointer<CGPoint>) {
        let path = createPath(points: source)
        let mirror = reflectedPath(path)
        mshf_setPath(path, for: normal, animationKey: "mshf.path")
        mshf_setPath(mirror, for: reflected, animationKey: "mshf.path")
    }

    /// A transformed layer's frame is derived and must not be used for layout.
    /// Keep every Siri color pair in the same view-local coordinate space.
    private func layout(_ shapeLayer: CAShapeLayer) {
        shapeLayer.bounds = CGRect(origin: .zero, size: bounds.size)
        shapeLayer.position = CGPoint(x: bounds.midX, y: bounds.midY)
        shapeLayer.contentsScale = contentScaleFactor
    }

    /// Mirrors view-local path coordinates around the configured baseline.
    private func reflectedPath(_ path: CGPath) -> CGPath {
        var transform = CGAffineTransform(
            a: 1, b: 0, c: 0, d: -1, tx: 0, ty: 2 * waveOffset
        )
        return path.copy(using: &transform) ?? path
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
        path.move(to: CGPoint(x: 0, y: waveOffset))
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
        path.addLine(to: CGPoint(x: bounds.width, y: waveOffset))
        path.closeSubpath()
        return path
    }
}
