import UIKit

private func colorFromPropertyList(_ value: String) -> CGColor? {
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
    /// The color of what is playing, for the artwork color mode. Until there is one,
    /// and in every other mode, the waves have the configured color.
    @objc public var artworkColor: UIColor? {
        didSet {
            applyColors()
        }
    }
    /// Whose keys to read. A configuration made from a dictionary has none.
    private let application: String?
    private var dynamicColorAlpha: CGFloat = 0.7
    private var waveColor = CGColor(gray: 0.5, alpha: 0.5)
    private var prefs: [String: Any]

    /// Creates a configuration from trusted local property-list values.
    ///
    /// - Parameter dict: Property-list keys and values for one renderer.
    @objc public init(dictionary dict: [String: Any]) {
        application = nil
        prefs = dict
        super.init()
        readSettings()
    }

    /// Loads keys beginning with `MSHF<Application>` from the preference domain.
    ///
    /// - Parameter name: Application suffix used to select keys.
    @objc public init(appName name: String) {
        application = name
        prefs = [:]
        super.init()
        loadPreferences()
    }

    /// Creates and retains the renderer selected by ``style``.
    ///
    /// - Parameter frame: The view-local rendering rectangle in points.
    /// - Returns: A configured renderer view.
    /// - Important: Call this method on the main thread.
    @objc public func initializeView(withFrame frame: CGRect) -> MSHFView {
        // The host owns hierarchy and constraint teardown. This configuration
        // only invalidates its retained renderer and its audio intent.
        view?.stop()

        let barSpacing = number("barSpacing", 5)
        let newView = switch style {
            case 1:
                MSHFBarView(frame: frame, barSpacing: barSpacing, barCornerRadius: number("barCornerRadius", 0))
            case 2:
                MSHFLineView(frame: frame, lineThickness: number("lineThickness", 5))
            case 3:
                MSHFDotView(frame: frame, barSpacing: barSpacing)
            case 4:
                MSHFSiriView(frame: frame)
            default:
                MSHFJelloView(frame: frame)
        }
        view = newView
        configureView()
        return newView
    }

    /// A saved number, whether it was written as a whole one or not. One that no
    /// setting can have, such as infinity, would crash whatever shows the waves.
    private func number(_ key: String, _ initial: Double) -> Double {
        guard let value = (prefs[key] as? NSNumber)?.doubleValue, abs(value) < 1e6 else {
            return initial
        }
        return value
    }

    private func configureView() {
        guard let view else {
            return
        }
        // The view limits these to what it can show.
        view.preferredFramesPerSecond = Int(number("fps", 30))
        view.numberOfPoints = Int(number("numberOfPoints", 8))
        view.waveOffset = waveOffset + waveOffsetOffset
        view.gain = Float(number("gain", 50))
        view.limiter = Float(number("limiter", 0))
        view.sensitivity = number("sensitivity", 1)
        view.audioFeatureMode = number("enableFFT", 0) != 0 ? .spectrum : .waveform
        view.keepsAudioCaptureWarm = number("keepsAudioCaptureWarm", 0) != 0
        view.siriEnabled = colorMode == 1
        applyColors()
    }

    private func applyColors() {
        guard let view else {
            return
        }
        if colorMode == 1 {
            view.updateWave(
                CGColor(red: 1, green: 0, blue: 0, alpha: dynamicColorAlpha),
                subwaveColor: CGColor(red: 0, green: 1, blue: 0, alpha: dynamicColorAlpha),
                subSubwaveColor: CGColor(red: 0, green: 0, blue: 1, alpha: dynamicColorAlpha))
            return
        }
        let artwork = colorMode == 0 ? artworkColor?.withAlphaComponent(dynamicColorAlpha) : nil
        let color = artwork?.cgColor ?? waveColor
        view.updateWave(color, subwaveColor: color)
    }

    private func readSettings() {
        enabled = number("enabled", 1) != 0
        style = Int(number("style", 0))
        colorMode = Int(number("colorMode", 0))
        dynamicColorAlpha = number("dynamicColorAlpha", 0.7)
        waveOffset = number("waveOffset", 0)
        waveColor = (prefs["waveColor"] as? String).flatMap(colorFromPropertyList)
            ?? CGColor(gray: 0.5, alpha: 0.5)
    }

    /// Starts over, so that a removed preference returns to its default.
    private func loadPreferences() {
        guard let application else {
            return
        }
        // SpringBoard asks for the domain. An app can't see that, and reads the copy
        // that Settings writes for it.
        let saved = NSHomeDirectory() == "/var/mobile"
            ? UserDefaults.standard.persistentDomain(forName: Self.preferencesDomain)
            : NSDictionary(contentsOfFile: MSHFSharedPreferencesPath) as? [String: Any]
        let prefix = "MSHF" + application
        prefs = [:]
        for (key, value) in saved ?? [:] where key.hasPrefix(prefix) {
            let name = key.dropFirst(prefix.count)
            prefs[name.prefix(1).lowercased() + name.dropFirst()] = value
        }
        readSettings()
    }

    /// Reloads preferences and applies settings supported as live updates.
    ///
    /// - Important: Call this method on the main thread.
    @objc public func reload() {
        loadPreferences()
        configureView()
    }
}
