import UIKit

/// Three-color renderer mirrored in path space around ``MSHFView/waveOffset``.
final public class MSHFSiriView: MSHFView {

    private let waveLayer = CAShapeLayer()
    private let subwaveLayer = CAShapeLayer()
    private let thirdWaveLayer = CAShapeLayer()

    private var shapeLayers: [CAShapeLayer] {
        [waveLayer, subwaveLayer, thirdWaveLayer]
    }

    override public func initializeWaveLayers() {
        layer.sublayers = nil
        for (index, shapeLayer) in shapeLayers.enumerated() {
            shapeLayer.contentsScale = contentScaleFactor
            shapeLayer.zPosition = -CGFloat(index)
            shapeLayer.compositingFilter = "screenBlendMode"
            layer.addSublayer(shapeLayer)
        }
        waveLayer.fillColor = waveColor
        subwaveLayer.fillColor = subwaveColor
        thirdWaveLayer.fillColor = subSubwaveColor
        resetWaveLayers()
    }

    override public func resetWaveLayers() {
        let path = mshf_path(forPoints: points)
        for shapeLayer in shapeLayers {
            shapeLayer.frame = bounds
            shapeLayer.path = path
        }
    }

    override public func updateWave(_ waveColor: CGColor, subwaveColor: CGColor) {
        updateWave(waveColor, subwaveColor: subwaveColor,
                   subSubwaveColor: subwaveColor)
    }

    override public func updateWave(_ waveColor: CGColor, subwaveColor: CGColor, subSubwaveColor: CGColor) {
        super.updateWave(waveColor, subwaveColor: subwaveColor, subSubwaveColor: subSubwaveColor)
        waveLayer.fillColor = waveColor
        subwaveLayer.fillColor = subwaveColor
        thirdWaveLayer.fillColor = subSubwaveColor
    }

    override public func redraw() {
        mshf_update(waveLayer, trail: .now)
        mshf_update(subwaveLayer, trail: .recent)
        mshf_update(thirdWaveLayer, trail: .old)
    }

    override public func mshf_finalizePoints() {
        points[0].y = waveOffset
        points[numberOfPoints - 1] = CGPoint(x: bounds.width, y: waveOffset)
    }

    /// The wave and its mirror image, as two shapes in one path without copying.
    override public func mshf_path(forPoints source: UnsafePointer<CGPoint>) -> CGPath {
        let count = numberOfPoints
        let baseline = waveOffset
        let twoBaseline = 2 * baseline
        let width = bounds.width
        let path = CGMutablePath()

        path.move(to: CGPoint(x: 0, y: baseline))
        path.addLine(to: source[0])
        path.addWave(through: source, count: count)
        path.addLine(to: CGPoint(x: width, y: baseline))
        path.closeSubpath()

        path.move(to: CGPoint(x: 0, y: baseline))
        path.addLine(to: CGPoint(x: source[0].x, y: twoBaseline - source[0].y))
        for index in 1..<count {
            let start = CGPoint(x: source[index - 1].x, y: twoBaseline - source[index - 1].y)
            let end = CGPoint(x: source[index].x, y: twoBaseline - source[index].y)
            let middle = CGPoint(x: (start.x + end.x) * 0.5, y: (start.y + end.y) * 0.5)
            path.addQuadCurve(to: middle, control: CGPoint(x: (start.x + middle.x) * 0.5, y: start.y))
            path.addQuadCurve(to: end, control: CGPoint(x: (middle.x + end.x) * 0.5, y: end.y))
        }
        path.addLine(to: CGPoint(x: width, y: baseline))
        path.closeSubpath()
        return path
    }
}
