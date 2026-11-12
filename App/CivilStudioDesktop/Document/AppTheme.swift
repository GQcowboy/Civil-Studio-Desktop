import SwiftUI
import AppKit

/// Light/dark theme for the window chrome (AutoCAD's "Color scheme") and the
/// model-space background, persisted in user defaults and shared by every
/// document window.
enum AppAppearance: String, CaseIterable, Identifiable {
    case system = "System", light = "Light", dark = "Dark"
    var id: String { rawValue }

    var nsAppearance: NSAppearance? {
        switch self {
        case .system: return nil
        case .light: return NSAppearance(named: .aqua)
        case .dark: return NSAppearance(named: .darkAqua)
        }
    }
}

enum ModelBackground: String, CaseIterable, Identifiable {
    case dark = "Dark", light = "Light", followAppearance = "Follow appearance"
    var id: String { rawValue }
}

/// What a two-finger scroll on a trackpad (or a Magic Mouse swipe) does in
/// model space: pan by default, pinch always zooms, and a notched mouse
/// wheel always zooms, as in AutoCAD. ⌘ flips the choice for one gesture.
enum ScrollWheelAction: String, CaseIterable, Identifiable {
    case pan = "Pan", zoom = "Zoom"
    var id: String { rawValue }
}

final class ThemeStore: ObservableObject {
    static let shared = ThemeStore()

    /// False while a headless capture overrides the theme, so a capture never
    /// rewrites the preferences the installed app reads.
    var persists = true

    @Published var appearance: AppAppearance {
        didSet { if persists { UserDefaults.standard.set(appearance.rawValue, forKey: "appearance") }; apply() }
    }
    @Published var modelBackground: ModelBackground {
        didSet { if persists { UserDefaults.standard.set(modelBackground.rawValue, forKey: "modelBackground") } }
    }
    @Published var scrollWheel: ScrollWheelAction {
        didSet { if persists { UserDefaults.standard.set(scrollWheel.rawValue, forKey: "trackpadScroll") } }
    }
    /// How much external references are faded toward the background (XDWGFADECTL, 0–0.9).
    @Published var xrefFade: Double {
        didSet { if persists { UserDefaults.standard.set(xrefFade, forKey: "xrefFade") } }
    }

    private init() {
        appearance = AppAppearance(rawValue: UserDefaults.standard.string(forKey: "appearance") ?? "") ?? .system
        modelBackground = ModelBackground(rawValue: UserDefaults.standard.string(forKey: "modelBackground") ?? "") ?? .dark
        scrollWheel = ScrollWheelAction(rawValue: UserDefaults.standard.string(forKey: "trackpadScroll") ?? "") ?? .pan
        xrefFade = UserDefaults.standard.object(forKey: "xrefFade") as? Double ?? 0.5
        // The saved theme has to be applied at launch too, not only when it changes:
        // property observers do not run in init, and NSApp does not exist yet.
        NotificationCenter.default.addObserver(forName: NSApplication.didFinishLaunchingNotification, object: nil, queue: .main) { [weak self] _ in self?.apply() }
        DispatchQueue.main.async { [weak self] in self?.apply() }
    }

    func apply() { NSApp?.appearance = appearance.nsAppearance }

    /// Whether model space is drawn on a dark background right now.
    var isModelDark: Bool {
        switch modelBackground {
        case .dark: return true
        case .light: return false
        case .followAppearance:
            let a = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua])
            return a == .darkAqua
        }
    }

    /// Paper colours while a plan sheet is drawn for PDF, whatever the model-space background.
    var plotCanvas: CanvasTheme?

    var canvas: CanvasTheme { plotCanvas ?? (isModelDark ? .dark : .light) }
}

/// Colours the AppKit canvases use, so entities and annotation stay legible
/// on either background (ACI 7 "white" flips to black on light, as AutoCAD does).
struct CanvasTheme {
    var isDark: Bool
    var background: NSColor
    var grid: NSColor
    var foreground: NSColor      // labels, scale bar, dynamic input
    var dim: NSColor             // secondary annotation
    var pointMarker: NSColor
    var profileBackground: NSColor

    static let dark = CanvasTheme(isDark: true, background: NSColor(calibratedWhite: 0.13, alpha: 1), grid: NSColor(calibratedWhite: 1, alpha: 0.06), foreground: .white, dim: NSColor(calibratedWhite: 0.7, alpha: 1), pointMarker: NSColor(calibratedRed: 1, green: 0.85, blue: 0.3, alpha: 1), profileBackground: NSColor(calibratedWhite: 0.11, alpha: 1))
    static let light = CanvasTheme(isDark: false, background: NSColor(calibratedWhite: 0.985, alpha: 1), grid: NSColor(calibratedWhite: 0, alpha: 0.07), foreground: NSColor(calibratedWhite: 0.1, alpha: 1), dim: NSColor(calibratedWhite: 0.35, alpha: 1), pointMarker: NSColor(calibratedRed: 0.75, green: 0.5, blue: 0, alpha: 1), profileBackground: NSColor(calibratedWhite: 0.97, alpha: 1))

    /// ACI colour adjusted for the background: 7 is the foreground colour,
    /// and the pure yellow/cyan of a dark scheme are darkened for light.
    func aci(_ index: Int) -> NSColor {
        if index == 7 || index == 0 { return foreground }
        if !isDark {
            switch index {
            case 2: return NSColor(calibratedRed: 0.72, green: 0.6, blue: 0, alpha: 1)
            case 4: return NSColor(calibratedRed: 0, green: 0.55, blue: 0.6, alpha: 1)
            case 8, 9: return NSColor(calibratedWhite: 0.45, alpha: 1)
            default: break
            }
        }
        return CodeColors.aci(index)
    }

    /// Label text colour for a given object colour (keeps contrast on light backgrounds).
    func label(_ c: NSColor) -> NSColor { isDark ? c : c.blended(withFraction: 0.35, of: .black) ?? c }
}
