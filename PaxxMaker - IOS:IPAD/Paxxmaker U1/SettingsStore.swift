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

class SettingsStore: ObservableObject {
    @AppStorage("has_completed_onboarding") var hasCompletedOnboarding: Bool = false
    @AppStorage("selected_printer_index") var selectedPrinterIndex: Int = 0

    @Published var printers: [PrinterConfig] = [] {
        didSet { savePrinters() }
    }
    @Published var customCommands: [CustomCommand] = [] {
        didSet { saveCustomCommands() }
    }
    @Published var customCommandGroups: [CustomCommandGroup] = [] {
        didSet { saveCustomCommandGroups() }
    }

    func displayTitle(for groupID: String) -> String {
        let group = customCommandGroups.first { $0.id == groupID }
        let t = group?.title.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return t.isEmpty ? lz(en: "My Commands", de: "Eigene Befehle", fr: "Mes commandes", es: "Mis comandos", pt: "Meus Comandos", it: "I miei comandi", zh: "我的命令", tr: "Komutlarım", ru: "Мои команды", pl: "Moje polecenia") : t
    }

    var printer1IP: String {
        get { printers.first?.ip ?? "http://192.168.178.70" }
        set {
            if printers.isEmpty {
                printers.append(PrinterConfig(name: "Snapmaker U1", ip: newValue, type: .snapmakerU1))
            } else {
                printers[0].ip = newValue
            }
        }
    }
    var printer1Name: String {
        get { printers.first?.name ?? "Snapmaker U1" }
        set {
            if printers.isEmpty {
                printers.append(PrinterConfig(name: newValue, ip: "http://192.168.178.70", type: .snapmakerU1))
            } else {
                printers[0].name = newValue
            }
        }
    }

    init() {
        loadPrinters()
        loadCustomCommands()
        loadCustomCommandGroups()
        if printers.isEmpty {
            printers = [PrinterConfig(name: "Snapmaker U1", ip: "http://192.168.178.70", type: .snapmakerU1)]
        }
    }

    func savePrinters() {
        if let data = try? JSONEncoder().encode(printers) {
            UserDefaults.standard.set(data, forKey: "printers_config")
            // Rolling backup for the recovery path in loadPrinters(). Only when
            // something is actually configured — an empty list is worth keeping
            // as the live state, but never as the copy we would fall back to.
            if !printers.isEmpty {
                UserDefaults.standard.set(data, forKey: "printers_config_backup")
            }
        }
        // Keep widget list in sync: remove entries for deleted printers
        let activeNames = Set(printers.map { $0.name })
        if let defaults = UserDefaults(suiteName: "group.paxxmaker.u1"),
           let raw = defaults.data(forKey: "w_all_printers"),
           var all = try? JSONDecoder().decode([PrinterWidgetEntryData].self, from: raw) {
            let before = all.count
            all.removeAll { !activeNames.contains($0.id) }
            if all.count != before, let encoded = try? JSONEncoder().encode(all) {
                defaults.set(encoded, forKey: "w_all_printers")
                WidgetCenter.shared.reloadAllTimelines()
            }
        }
    }

    func loadPrinters() {
        guard let data = UserDefaults.standard.data(forKey: "printers_config") else { return }
        if let decoded = try? JSONDecoder().decode([PrinterConfig].self, from: data) {
            printers = decoded
            return
        }
        // Second net: salvage entry by entry, so one damaged record can't take
        // the whole list with it the way a failing array decode used to.
        if let raw = try? JSONSerialization.jsonObject(with: data) as? [Any] {
            let rescued: [PrinterConfig] = raw.compactMap { item in
                guard let d = try? JSONSerialization.data(withJSONObject: item) else { return nil }
                return try? JSONDecoder().decode(PrinterConfig.self, from: d)
            }
            if !rescued.isEmpty { printers = rescued; return }
        }
        // Third net: the last list that decoded cleanly.
        if let backup = UserDefaults.standard.data(forKey: "printers_config_backup"),
           let decoded = try? JSONDecoder().decode([PrinterConfig].self, from: backup) {
            printers = decoded
        }
    }

    func saveCustomCommands() {
        if let data = try? JSONEncoder().encode(customCommands) {
            UserDefaults.standard.set(data, forKey: "custom_commands")
        }
    }

    func loadCustomCommands() {
        if let data = UserDefaults.standard.data(forKey: "custom_commands"),
           let decoded = try? JSONDecoder().decode([CustomCommand].self, from: data) {
            customCommands = decoded
            return
        }
        // First run: load examples so user sees the expected format
        customCommands = [
            CustomCommand(
                name: lz(en: "Example: Klipper Macro", de: "Beispiel: Klipper Makro", fr: "Exemple: Macro Klipper", es: "Ejemplo: Macro Klipper", pt: "Exemplo: Macro Klipper", it: "Esempio: Macro Klipper", zh: "示例：Klipper 宏", tr: "Örnek: Klipper makrosu", ru: "Пример: макрос Klipper", pl: "Przykład: makro Klipper"),
                gcode: "MY_MACRO PARAM=value",
                printerTarget: .both, colorHex: "8B5CF6", sfSymbol: "terminal.fill"),
            CustomCommand(
                name: lz(en: "Example: Console Command", de: "Beispiel: Konsolenbefehl", fr: "Exemple: Commande console", es: "Ejemplo: Comando consola", pt: "Exemplo: Comando de console", it: "Esempio: Comando console", zh: "示例：控制台命令", tr: "Örnek: Konsol komutu", ru: "Пример: команда консоли", pl: "Przykład: polecenie konsoli"),
                gcode: "M503",
                printerTarget: .both, colorHex: "14B8A6", sfSymbol: "chevron.right.2"),
        ]
    }

    func saveCustomCommandGroups() {
        if let data = try? JSONEncoder().encode(customCommandGroups) {
            UserDefaults.standard.set(data, forKey: "custom_command_groups")
        }
    }

    func loadCustomCommandGroups() {
        if let data = UserDefaults.standard.data(forKey: "custom_command_groups"),
           let decoded = try? JSONDecoder().decode([CustomCommandGroup].self, from: data),
           !decoded.isEmpty {
            customCommandGroups = decoded
            return
        }
        // Migrate legacy single-tile title
        let legacyTitle = UserDefaults.standard.string(forKey: "custom_tile_title") ?? ""
        customCommandGroups = [CustomCommandGroup(id: "default", title: legacyTitle)]
    }
}
