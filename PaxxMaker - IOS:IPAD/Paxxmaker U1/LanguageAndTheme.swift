import SwiftUI
import WebKit
import Combine
import Darwin
import CoreNFC
import UserNotifications
import WidgetKit
import ActivityKit
import StoreKit
import WatchConnectivity
import AVKit
import AVFoundation
import Security
#if canImport(CSSH)
import CSSH
#endif

// MARK: - Language
class LanguageStore: ObservableObject {
    @Published var current: String {
        didSet { LanguageStore.publish(current) }
    }
    init() {
        current = UserDefaults.standard.string(forKey: "app_language") ?? LanguageStore.deviceLanguage
        LanguageStore.publish(current, reloadWidgets: false)
    }

    static let supported = ["en", "de", "fr", "es", "pt", "it", "zh", "tr", "ru", "pl"]

    /// First start: the device's language when the app has it — any region
    /// counts (Spanish from Argentina → "es", Portuguese from Brazil → "pt").
    static var deviceLanguage: String {
        for id in Locale.preferredLanguages {
            if let code = Locale(identifier: id).language.languageCode?.identifier, supported.contains(code) { return code }
        }
        return "en"
    }

    // Widgets live in a separate process and can only see the shared app group,
    // so mirror the chosen language there (they'd otherwise fall back to the
    // system language and disagree with the app).
    static func publish(_ code: String, reloadWidgets: Bool = true) {
        UserDefaults.standard.set(code, forKey: "app_language")
        UserDefaults(suiteName: "group.paxxmaker.u1")?.set(code, forKey: "app_language")
        if reloadWidgets { WidgetCenter.shared.reloadAllTimelines() }
        // The Watch has its OWN app group container — writing the key above
        // never reaches it. Ship the change over the link instead of waiting
        // for the Watch to ask (which needs the phone to be reachable).
        // transferUserInfo queues and is delivered even if the Watch app is
        // closed; updateApplicationContext would overwrite the pending payload.
        if WCSession.isSupported(), WCSession.default.activationState == .activated {
            WCSession.default.transferUserInfo(["lang": code])
        }
        // The Worker stores the language per device and phrases the push
        // notifications with it, so it has to be told about the change too.
        CloudflarePushService.shared.refreshRegistrations()
    }
}

// MARK: - Theme
struct AppTheme {
    let key: String
    let color: Color
    let label: String
}

let appThemes: [AppTheme] = [
    AppTheme(key: "blue",   color: .blue,                              label: "Blue"),
    AppTheme(key: "indigo", color: .indigo,                            label: "Indigo"),
    AppTheme(key: "purple", color: .purple,                            label: "Purple"),
    AppTheme(key: "pink",   color: .pink,                              label: "Pink"),
    AppTheme(key: "red",    color: .red,                               label: "Red"),
    AppTheme(key: "orange", color: .orange,                            label: "Orange"),
    AppTheme(key: "yellow", color: Color(hue: 0.13, saturation: 0.9, brightness: 0.95), label: "Yellow"),
    AppTheme(key: "green",  color: .green,                             label: "Green"),
    AppTheme(key: "teal",   color: .teal,                              label: "Teal"),
    AppTheme(key: "mint",   color: .mint,                              label: "Mint"),
]


func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .medium) {
    UIImpactFeedbackGenerator(style: style).impactOccurred()
}
func hapticNotification(_ type: UINotificationFeedbackGenerator.FeedbackType) {
    UINotificationFeedbackGenerator().notificationOccurred(type)
}

func appTintColor() -> Color {
    let key = UserDefaults.standard.string(forKey: "app_theme_color") ?? "blue"
    return appThemes.first { $0.key == key }?.color ?? .blue
}

/// The slicer tab's name. On a phone with five tabs the long name ran into
/// "Settings" next to it — there it is just "Slicer".
func slicerTabTitle(short: Bool) -> String {
    short ? lz(en: "Slicer", de: "Slicer", fr: "Slicer", es: "Slicer", pt: "Slicer", it: "Slicer", zh: "切片", tr: "Dilimleyici", ru: "Слайсер", pl: "Slicer")
          : lz(en: "PaxxMaker Slicer", de: "PaxxMaker-Slicer", fr: "PaxxMaker Slicer", es: "PaxxMaker Slicer", pt: "PaxxMaker Slicer", it: "PaxxMaker Slicer", zh: "PaxxMaker 切片", tr: "PaxxMaker Dilimleyici", ru: "PaxxMaker Slicer", pl: "PaxxMaker Slicer")
}

func lz(en: String, de: String, fr: String, es: String, pt: String? = nil, it: String? = nil, zh: String? = nil,
        tr: String? = nil, ru: String? = nil, pl: String? = nil) -> String {
    switch UserDefaults.standard.string(forKey: "app_language") ?? "en" {
    case "de": return de
    case "fr": return fr
    case "es": return es
    case "pt": return pt ?? en
    case "it": return it ?? en
    case "zh": return zh ?? en
    case "tr": return tr ?? en
    case "ru": return ru ?? en
    case "pl": return pl ?? en
    default:   return en
    }
}
