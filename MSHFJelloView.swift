import UIKit

private let extendedSRGBColorSpace = CGColorSpace(name: CGColorSpace.extendedSRGB)!

/// Exact Porter-Duff source-over composite of `top` over `bottom` in extended sRGB, so
/// one static layer below the wavy strip matches the two overlapping fills (including P3).
private func compositeOver(_ top: CGColor?, _ bottom: CGColor?) -> CGColor? {
    guard let top else { return bottom }
    guard let bottom else { return top }
    guard
        let t = top.converted(to: extendedSRGBColorSpace, intent: .defaultIntent, options: nil),
        let b = bottom.converted(to: extendedSRGBColorSpace, intent: .defaultIntent, options: nil),
        let tc = t.components, tc.count >= 4,
        let bc = b.components, bc.count >= 4
    else {
        return top
    }
    let a1 = tc[3]
    let a2 = bc[3]
    let invA1 = 1 - a1
    let aOut = a1 + a2 * invA1
    guard aOut > 0.0001 else {
        return CGColor(colorSpace: extendedSRGBColorSpace, components: [0, 0, 0, 0])
    }
    let r = (tc[0] * a1 + bc[0] * a2 * invA1) / aOut
    let g = (tc[1] * a1 + bc[1] * a2 * invA1) / aOut
    let bl = (tc[2] * a1 + bc[2] * a2 * invA1) / aOut
    return CGColor(colorSpace: extendedSRGBColorSpace, components: [r, g, bl, aOut])
}

/// Filled curved waveform renderer with optional timestamped trailing waves.
///
/// Only the wavy strip down to `stripBottom` is rasterized by shape layers.
/// Everything below `stripBottom` is a static solid layer so Core Animation
/// never re-rasterizes it or invalidates backdrop blurs beneath it.
final public class MSHFJelloView: MSHFView {

    private let waveLayer = CAShapeLayer()
    private let subwaveLayer = CAShapeLayer()
    private var subSubwaveLayer: CAShapeLayer?
    private let baseLayer = CALayer()
    private var subBaseLayer: CALayer?
    private var subSubBaseLayer: CALayer?
    private var stripBottom: CGFloat = 0

    override public func initializeWaveLayers() {
        layer.sublayers = nil
        subSubwaveLayer = nil
        subBaseLayer = nil
        subSubBaseLayer = nil

        waveLayer.contentsScale = contentScaleFactor
        subwaveLayer.contentsScale = contentScaleFactor
        waveLayer.zPosition = 0
        subwaveLayer.zPosition = -1
        waveLayer.fillColor = waveColor
        subwaveLayer.fillColor = subwaveColor
        waveLayer.compositingFilter = siriEnabled ? "screenBlendMode" : nil
        subwaveLayer.compositingFilter = siriEnabled ? "screenBlendMode" : nil

        baseLayer.zPosition = siriEnabled ? 0 : -2
        baseLayer.compositingFilter = siriEnabled ? "screenBlendMode" : nil

        layer.addSublayer(baseLayer)
        layer.addSublayer(waveLayer)
        layer.addSublayer(subwaveLayer)

        if siriEnabled {
            let thirdLayer = CAShapeLayer()
            thirdLayer.contentsScale = contentScaleFactor
            thirdLayer.zPosition = -2
            thirdLayer.fillColor = subSubwaveColor
            thirdLayer.compositingFilter = "screenBlendMode"
            layer.addSublayer(thirdLayer)
            subSubwaveLayer = thirdLayer

            let secondBase = CALayer()
            secondBase.zPosition = -1
            secondBase.compositingFilter = "screenBlendMode"
            layer.addSublayer(secondBase)
            subBaseLayer = secondBase

            let thirdBase = CALayer()
            thirdBase.zPosition = -2
            thirdBase.compositingFilter = "screenBlendMode"
            layer.addSublayer(thirdBase)
            subSubBaseLayer = thirdBase
        }
        applyBaseColors()
        resetWaveLayers()
    }

    private func updateStripGeometry() {
        let w = bounds.width
        stripBottom = mshf_reach

        let stripFrame = CGRect(x: 0, y: 0, width: w, height: max(stripBottom, 1))
        waveLayer.frame = stripFrame
        subwaveLayer.frame = stripFrame
        subSubwaveLayer?.frame = stripFrame

        let baseHeight = max(bounds.height - stripBottom, 0)
        let baseFrame = CGRect(x: 0, y: stripBottom, width: w, height: baseHeight)
        let hideBase = baseHeight <= 0
        baseLayer.frame = baseFrame
        baseLayer.isHidden = hideBase
        subBaseLayer?.frame = baseFrame
        subBaseLayer?.isHidden = hideBase
        subSubBaseLayer?.frame = baseFrame
        subSubBaseLayer?.isHidden = hideBase
    }

    private func applyBaseColors() {
        if subBaseLayer != nil {
            baseLayer.backgroundColor = waveColor
            subBaseLayer?.backgroundColor = subwaveColor
            subSubBaseLayer?.backgroundColor = subSubwaveColor
        } else {
            baseLayer.backgroundColor = compositeOver(waveColor, subwaveColor)
        }
    }

    override public func resetWaveLayers() {
        updateStripGeometry()
        let path = mshf_path(forPoints: points)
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
        baseLayer.compositingFilter = nil
        subBaseLayer?.compositingFilter = nil
        subSubBaseLayer?.compositingFilter = nil
        applyBaseColors()
    }

    @objc override public func updateWave(_ waveColor: CGColor, subwaveColor: CGColor, subSubwaveColor: CGColor) {
        super.updateWave(waveColor, subwaveColor: subwaveColor, subSubwaveColor: subSubwaveColor)
        waveLayer.fillColor = waveColor
        subwaveLayer.fillColor = subwaveColor
        subSubwaveLayer?.fillColor = subSubwaveColor
        waveLayer.compositingFilter = "screenBlendMode"
        subwaveLayer.compositingFilter = "screenBlendMode"
        subSubwaveLayer?.compositingFilter = "screenBlendMode"
        baseLayer.compositingFilter = "screenBlendMode"
        subBaseLayer?.compositingFilter = "screenBlendMode"
        subSubBaseLayer?.compositingFilter = "screenBlendMode"
        applyBaseColors()
    }

    override public func redraw() {
        if stripBottom != mshf_reach {
            updateStripGeometry()
            // Every trail's path has to reach the new bottom.
            mshf_redrawAllTrails()
        }
        mshf_update(waveLayer, trail: .now)
        mshf_update(subwaveLayer, trail: .recent)
        if let subSubwaveLayer {
            mshf_update(subSubwaveLayer, trail: .old)
        }
    }

    override public func mshf_finalizePoints() {
        points[0].y = waveOffset
        points[numberOfPoints - 1] = CGPoint(x: bounds.width, y: waveOffset)
    }

    override public func mshf_path(forPoints source: UnsafePointer<CGPoint>) -> CGPath {
        let bottom = stripBottom
        let path = CGMutablePath()
        path.move(to: CGPoint(x: 0, y: bottom))
        path.addLine(to: source[0])
        path.addWave(through: source, count: numberOfPoints)
        path.addLine(to: CGPoint(x: bounds.width, y: bottom))
        path.closeSubpath()
        return path
    }
}
