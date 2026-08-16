import UIKit

private func colorFromPropertyList(value: String) -> CGColor? {
    let parts = value.components(separatedBy: ":")
    let hexPart = parts.first?.filter({ $0 != "#" && $0 != " " }).uppercased()

    var alpha: CGFloat = 1.0
    if parts.count > 1, let alphaString = parts.last, let alphaValue = Float(alphaString) {
        alpha = CGFloat(alphaValue)
    }

    guard let hexString = hexPart, let hex = Int(hexString, radix: 16) else { return nil }

    let red, green, blue: CGFloat
    switch hexString.count {
    case 3:
        (red, green, blue) = (
            CGFloat((hex & 0xF00) >> 8) / 15.0,
            CGFloat((hex & 0x0F0) >> 4) / 15.0,
            CGFloat(hex & 0x00F) / 15.0
        )
    case 6:
        (red, green, blue) = (
            CGFloat((hex & 0xFF0000) >> 16) / 255.0,
            CGFloat((hex & 0x00FF00) >> 8) / 255.0,
            CGFloat(hex & 0x0000FF) / 255.0
        )
    default:
        return nil
    }

    return CGColor(red: red, green: green, blue: blue, alpha: alpha)
}

/// Loads preferences and creates one configured Mitsuha renderer.
///
/// Create and use configurations on the main thread. Settings documented as
/// live are applied by ``reload()``; style-specific geometry requires creating
/// a new view with ``initializeView(withFrame:)``.
@objc(MSHFConfig) final public class MSHFConfig: NSObject {

    private static let preferencesDomain = "com.ryannair05.mitsuhasix"

    /// Whether the selected application configuration is enabled.
    @objc public private(set) var enabled = false
    /// Renderer identifier: 0 Jello, 1 Bar, 2 Line, 3 Dot, or 4 Siri.
    @objc public private(set) var style = 0
    /// Color mode: 0 artwork, 1 RGB, or 2 fixed color.
    @objc public private(set) var colorMode = 0
    /// Configured baseline Y coordinate in view-local points.
    @objc public private(set) var waveOffset: CGFloat = 0.0
    /// Additional baseline adjustment in points, applied during configuration.
    @objc public var waveOffsetOffset: CGFloat = 0.0
    /// The most recently created view, retained by this configuration.
    @objc public private(set) var view: MSHFView?
    private var application: String?
    private var dynamicColorAlpha: CGFloat = 0.7
    private var waveColor: CGColor?
    private var calculatedColor: CGColor?
    private var prefs: [String: Any]

    /// Creates a configuration from trusted local property-list values.
    ///
    /// - Parameter dict: Property-list keys and values for one renderer.
    @objc public init(dictionary dict: [String: Any]) {
        prefs = dict
        if let app = prefs["application"] as? String {
            application = app
        }
        super.init()
        setDictionary()
    }

    /// Loads keys beginning with `MSHF<Application>` from the preference domain.
    ///
    /// - Parameter name: Application suffix used to select keys.
    @objc public init(appName name: String) {
        application = name
        prefs = [:]
        super.init()
        parseConfig()
    }

    /// Creates and retains the renderer selected by ``style``.
    ///
    /// - Parameter frame: The view-local rendering rectangle in points.
    /// - Returns: A configured renderer view.
    /// - Important: Call this method on the main thread.
    @objc public func initializeView(withFrame frame: CGRect) -> MSHFView? {
        // The host owns hierarchy and constraint teardown. This configuration
        // only invalidates its retained renderer and its audio intent.
        view?.stop()
        view = nil

        let barSpacing = prefs["barSpacing"] as? CGFloat ?? 5
        let barCornerRadius = prefs["barCornerRadius"] as? CGFloat ?? 0
        let lineThickness = prefs["lineThickness"] as? CGFloat ?? 5

        view = switch style {
            case 1:
                MSHFBarView(frame: frame, barSpacing: barSpacing, barCornerRadius: barCornerRadius)
            case 2:
                MSHFLineView(frame: frame, lineThickness: lineThickness)
            case 3:
                MSHFDotView(frame: frame, barSpacing: barSpacing)
            case 4:
                MSHFSiriView(frame: frame)
            default:
                MSHFJelloView(frame: frame)
        }

        configureView()

        return view
    }

    private func configureView() {
        guard let view else {
            return
        }

        let fps = prefs["fps"] as? Int ?? Int(prefs["fps"] as? Float ?? 24)
        view.preferredFramesPerSecond = min(max(fps, 5), 60)
        if let numberOfPoints = prefs["numberOfPoints"] as? Int {
            view.numberOfPoints = numberOfPoints
        }
        view.waveOffset = waveOffset + waveOffsetOffset
        if let gain = prefs["gain"] as? Float {
            view.gain = gain
        }
        if let gain = prefs["limiter"] as? Float {
            view.limiter = gain
        }
        if let gain = prefs["sensitivity"] as? CGFloat {
            view.sensitivity = gain
        }
        if let enableFFT = prefs["enableFFT"] as? Bool {
            view.audioFeatureMode = enableFFT ? .spectrum : .waveform
        }
        if let keepsAudioCaptureWarm = prefs["keepsAudioCaptureWarm"] as? Bool {
            view.keepsAudioCaptureWarm = keepsAudioCaptureWarm
        }

        view.siriEnabled = colorMode == 1

        if let waveColor, colorMode == 2 {
            view.updateWave(waveColor, subwaveColor: waveColor)
        } else if colorMode == 1, let waveColor {
            view.updateWave(waveColor, subwaveColor: waveColor, subSubwaveColor: waveColor)
        } else if let calculatedColor {
            view.updateWave(calculatedColor, subwaveColor: calculatedColor)
        } else if let waveColor {
            view.updateWave(waveColor, subwaveColor: waveColor)
        }
    }

    private func getAverageColor(from image: UIImage, withAlpha alpha: CGFloat) -> CGColor {
        let size = CGSize(width: 1, height: 1)
        let renderer = UIGraphicsImageRenderer(size: size)

        let artwork = renderer.image { ctx in
            ctx.cgContext.interpolationQuality = .medium
            image.draw(in: CGRect(origin: .zero, size: size), blendMode: .copy, alpha: 1)
        }

        let data = UnsafeBufferPointer(start: CFDataGetBytePtr(artwork.cgImage?.dataProvider?.data), count: 4).map { CGFloat($0) }

        return CGColor(red: data[0] / 255.0, green: data[1] / 255.0, blue: data[2] / 255.0, alpha: alpha)
    }

    /// Updates the current view from artwork or restores configured colors.
    ///
    /// - Parameter image: Artwork used for average-color mode, or `nil` to
    ///   restore the configured fixed/RGB colors.
    /// - Important: Call this method on the main thread.
    @objc public func colorizeView(_ image: UIImage?) {
        guard let view else {
            return
        }

        if colorMode == 1 {
            let color = CGColor(red: 1, green: 0, blue: 0, alpha: dynamicColorAlpha)
            let scolor = CGColor(red: 0, green: 1, blue: 0, alpha: dynamicColorAlpha)
            let sscolor = CGColor(red: 0, green: 0, blue: 1, alpha: dynamicColorAlpha)

            view.updateWave(color, subwaveColor: scolor, subSubwaveColor: sscolor)
        } else if let image, colorMode == 0 {
            let color = getAverageColor(from: image, withAlpha: dynamicColorAlpha)
            calculatedColor = color
            view.updateWave(color, subwaveColor: color)
        } else if let waveColor {
            view.updateWave(waveColor, subwaveColor: waveColor)
        }
    }

    private func setDictionary() {
        enabled = prefs["enabled"] as? Bool ?? true

        style = prefs["style"] as? Int ?? 0
        colorMode = prefs["colorMode"] as? Int ?? 0
        if let colorAlpha = prefs["dynamicColorAlpha"] as? CGFloat {
            dynamicColorAlpha = colorAlpha
        }
        waveOffset = prefs["waveOffset"] as? CGFloat ?? 0
        if let hexString = prefs["waveColor"] as? String, let color = colorFromPropertyList(value: hexString) {
            waveColor = color
        } else {
            waveColor = CGColor(gray: 0.5, alpha: 0.5)
        }
    }

    private func parseConfig() {
        guard let name = self.application else {
            return
        }

        let prefPrefix = "MSHF" + name
        let dropCount = prefPrefix.count

        func mergePreferences<S: Sequence>(_ entries: S)
        where S.Element == (key: String, value: Any) {
            for (key, value) in entries {
                guard key.hasPrefix(prefPrefix), key.count > dropCount else {
                    continue
                }

                let removedKey = key.dropFirst(dropCount)
                let lowerCaseKey = removedKey.prefix(1).lowercased() + removedKey.dropFirst()
                prefs[lowerCaseKey] = value
            }
        }

        if NSHomeDirectory() == "/var/mobile",
           let defaults = UserDefaults(suiteName: Self.preferencesDomain) {
            mergePreferences(defaults.dictionaryRepresentation())
        } else {
            let MSHFPrefsFile = MSHFMitsuhaPreferencesPath()

            if let file = NSDictionary(contentsOfFile: MSHFPrefsFile) as? [String: Any] {
                mergePreferences(file)
            }
        }

        setDictionary()
    }

    /// Reloads preferences and applies settings supported as live updates.
    ///
    /// Repeated calls are safe. Calls made off main are forwarded to main, but
    /// callers should use the main thread when ordering matters.
    @objc public func reload() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in
                self?.reload()
            }
            return
        }
        parseConfig()
        configureView()
    }
}
