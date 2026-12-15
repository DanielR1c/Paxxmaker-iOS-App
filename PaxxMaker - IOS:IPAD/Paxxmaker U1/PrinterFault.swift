import Foundation

/// A fault the Snapmaker U1 reports in its own error list
/// (`exception_manager.exceptions`, Snapmaker's Klipper). The printer pauses
/// AFTER filing it, so on a pause the list says why: a tangled filament, a
/// feeding problem, spaghetti seen by the camera … Shown on its display as
/// `level-id-index-code`, e.g. 0002-0523-0001-0038 = head 2 tangled.
/// Catalogue taken from github.com/Snapmaker/u1-klipper (exception_manager.py
/// and the modules raising them).
struct PrinterFault: Equatable, Hashable {
    let id: Int        // module: 523 toolhead, 525 feeding, 532 camera …
    let index: Int     // head / channel (0-based) where it applies
    let code: Int
    let level: Int     // 1 notice, 2 stops the print, 3 fatal
    let message: String

    nonisolated init?(_ d: [String: Any]) {
        func int(_ k: String) -> Int? { (d[k] as? Int) ?? (d[k] as? Double).map(Int.init) }
        guard let id = int("id"), let code = int("code") else { return nil }
        self.id = id
        self.index = int("index") ?? 0
        self.code = code
        self.level = int("level") ?? 2
        self.message = d["message"] as? String ?? ""
    }

    /// From `exception_manager` status: the most serious entry first.
    /// The pause itself is often only in `print_stats.exception` (seen with a
    /// tangle on head 4: the list was empty, print_stats named 523-3-38), so
    /// that one counts too while the print is paused.
    static func list(from status: [String: Any]?, printStats: [String: Any]? = nil) -> [PrinterFault] {
        var raw = (status?["exceptions"] as? [[String: Any]]) ?? []
        if let ps = printStats, (ps["state"] as? String) == "paused",
           let ex = ps["exception"] as? [String: Any], !ex.isEmpty { raw.append(ex) }
        var out: [PrinterFault] = []
        for f in raw.compactMap(PrinterFault.init) where !out.contains(where: { $0.id == f.id && $0.index == f.index && $0.code == f.code }) {
            out.append(f)
        }
        return out.sorted { $0.level > $1.level }
    }

    /// As the printer's display shows it.
    var displayCode: String { String(format: "%04d-%04d-%04d-%04d", level, id, index, code) }

    /// Faults that are about the print itself (a G-code typo by an app is not).
    var concernsPrint: Bool { id != 529 }

    /// A head ran dry. The U1 may refill it by itself (same head from the
    /// feeder, or another head with the same material and colour), so this one
    /// alone does not mean a person is needed.
    var isRunout: Bool { id == 523 && code == 0 }

    /// Wording for the smart notifications — same as the Worker's pushes.
    /// Heads are 1-based here.
    static func refilledTitle(from: Int, to: Int) -> String {
        from == to
            ? lz(en: "Head \(from) refilled – printing on", de: "Kopf \(from) nachgeladen – Druck läuft weiter", fr: "Tête \(from) réapprovisionnée – impression en cours", es: "Cabezal \(from) repuesto – la impresión sigue", pt: "Cabeça \(from) reabastecida – impressão continua", it: "Testina \(from) rifornita – la stampa continua", zh: "喷头 \(from) 已补料 – 继续打印", tr: "Kafa \(from) dolduruldu – baskı sürüyor", ru: "Головка \(from) дозаправлена – печать продолжается", pl: "Głowica \(from) uzupełniona – druk trwa dalej")
            : lz(en: "Head \(from) empty – continuing with head \(to)", de: "Kopf \(from) leer – weiter mit Kopf \(to)", fr: "Tête \(from) vide – reprise avec la tête \(to)", es: "Cabezal \(from) vacío – sigue con el cabezal \(to)", pt: "Cabeça \(from) vazia – continua com a cabeça \(to)", it: "Testina \(from) vuota – continua con la testina \(to)", zh: "喷头 \(from) 耗材用尽 – 改用喷头 \(to) 继续", tr: "Kafa \(from) boş – kafa \(to) ile devam ediliyor", ru: "Головка \(from) пуста – продолжение с головкой \(to)", pl: "Głowica \(from) pusta – kontynuacja głowicą \(to)")
    }

    static var needsActionText: String {
        lz(en: "Action needed", de: "Eingriff nötig", fr: "Intervention requise", es: "Se requiere intervención", pt: "Intervenção necessária", it: "Intervento richiesto", zh: "需要处理", tr: "Müdahale gerekli", ru: "Требуется вмешательство", pl: "Wymagana interwencja")
    }

    /// "Head 2" on the U1 (four heads); the index is 0-based.
    private var head: String {
        lz(en: "head \(index + 1)", de: "Kopf \(index + 1)", fr: "tête \(index + 1)", es: "cabezal \(index + 1)",
           pt: "cabeça \(index + 1)", it: "testina \(index + 1)", zh: "喷头 \(index + 1)", tr: "kafa \(index + 1)", ru: "головка \(index + 1)", pl: "głowica \(index + 1)")
    }

    /// Short, translated title — "Filament tangled – head 2". Unknown faults
    /// keep the printer's own text and code, so none goes unnoticed.
    var title: String {
        switch (id, code) {
        case (523, 38):
            return lz(en: "Filament tangled – \(head)", de: "Filament verheddert – \(head)", fr: "Filament emmêlé – \(head)",
                      es: "Filamento enredado – \(head)", pt: "Filamento embaraçado – \(head)", it: "Filamento aggrovigliato – \(head)", zh: "耗材缠绕 – \(head)", tr: "Filament dolaştı – \(head)", ru: "Филамент запутался – \(head)", pl: "Filament splątany – \(head)")
        case (523, 0):
            return lz(en: "Filament runout – \(head)", de: "Filament leer – \(head)", fr: "Filament épuisé – \(head)",
                      es: "Filamento agotado – \(head)", pt: "Filamento esgotado – \(head)", it: "Filamento esaurito – \(head)", zh: "耗材用尽 – \(head)", tr: "Filament bitti – \(head)", ru: "Филамент закончился – \(head)", pl: "Koniec filamentu – \(head)")
        case (523, 48):
            return lz(en: "Toolhead contact fault – clean the pogo pins", de: "Kontaktfehler am Kopf – Pogo-Pins reinigen", fr: "Défaut de contact de la tête – nettoyer les pogo pins",
                      es: "Fallo de contacto del cabezal – limpia los pogo pins", pt: "Falha de contato da cabeça – limpe os pogo pins", it: "Errore di contatto della testina – pulisci i pogo pin", zh: "喷头接触故障 – 请清洁弹簧针", tr: "Kafa temas hatası – pogo pinlerini temizle", ru: "Ошибка контакта головки – очистите пого-пины", pl: "Błąd styku głowicy – wyczyść piny pogo")
        case (525, 13):
            return lz(en: "No filament at the feeder – \(head)", de: "Kein Filament an der Zuführung – \(head)", fr: "Pas de filament à l'alimentation – \(head)",
                      es: "Sin filamento en el alimentador – \(head)", pt: "Sem filamento no alimentador – \(head)", it: "Nessun filamento all'alimentatore – \(head)", zh: "送料器无耗材 – \(head)", tr: "Besleyicide filament yok – \(head)", ru: "Нет филамента в подающем узле – \(head)", pl: "Brak filamentu w podajniku – \(head)")
        case (525, 15):
            return lz(en: "Filament residue in the feeder – \(head)", de: "Filamentrest in der Zuführung – \(head)", fr: "Reste de filament dans l'alimentation – \(head)",
                      es: "Restos de filamento en el alimentador – \(head)", pt: "Resto de filamento no alimentador – \(head)", it: "Residuo di filamento nell'alimentatore – \(head)", zh: "送料器内有残留耗材 – \(head)", tr: "Besleyicide filament kalıntısı – \(head)", ru: "Остатки филамента в подающем узле – \(head)", pl: "Resztki filamentu w podajniku – \(head)")
        case (525, _):
            return lz(en: "Filament feed problem – \(head)", de: "Problem bei der Filamentzuführung – \(head)", fr: "Problème d'alimentation du filament – \(head)",
                      es: "Problema de alimentación de filamento – \(head)", pt: "Problema na alimentação do filamento – \(head)", it: "Problema di alimentazione del filamento – \(head)", zh: "送料异常 – \(head)", tr: "Filament besleme sorunu – \(head)", ru: "Проблема подачи филамента – \(head)", pl: "Problem z podawaniem filamentu – \(head)")
        case (532, 1):
            return lz(en: "Bed not clean", de: "Druckbett nicht sauber", fr: "Plateau pas propre", es: "Cama no limpia", pt: "Mesa não está limpa", it: "Piano non pulito", zh: "热床不干净", tr: "Tabla temiz değil", ru: "Стол загрязнён", pl: "Stół nie jest czysty")
        case (532, 2):
            return lz(en: "Spaghetti detected", de: "Spaghetti erkannt", fr: "Spaghetti détecté", es: "Espaguetis detectados", pt: "Espaguete detectado", it: "Spaghetti rilevati", zh: "检测到炒面", tr: "Spagetti algılandı", ru: "Обнаружены «спагетти»", pl: "Wykryto spaghetti")
        case (532, 3):
            return lz(en: "Residue on the bed detected", de: "Rückstände auf dem Bett erkannt", fr: "Résidus détectés sur le plateau", es: "Residuos detectados en la cama", pt: "Resíduos detectados na mesa", it: "Residui rilevati sul piano", zh: "检测到热床残留", tr: "Tablada kalıntı algılandı", ru: "Обнаружены остатки на столе", pl: "Wykryto resztki na stole")
        case (532, 4):
            return lz(en: "Dirty nozzle detected", de: "Verschmutzte Düse erkannt", fr: "Buse sale détectée", es: "Boquilla sucia detectada", pt: "Bico sujo detectado", it: "Ugello sporco rilevato", zh: "检测到喷嘴脏污", tr: "Kirli nozul algılandı", ru: "Обнаружено загрязнённое сопло", pl: "Wykryto brudną dyszę")
        case (530, 29):
            return lz(en: "Manual bed levelling required", de: "Manuelles Bett-Leveling nötig", fr: "Mise à niveau manuelle du plateau requise", es: "Se requiere nivelación manual de la cama", pt: "Nivelamento manual da mesa necessário", it: "Livellamento manuale del piano necessario", zh: "需要手动调平热床", tr: "Elle tabla seviyeleme gerekli", ru: "Требуется ручное выравнивание стола", pl: "Wymagane ręczne poziomowanie stołu")
        case (531, _):
            return lz(en: "Print file could not be read", de: "Druckdatei nicht lesbar", fr: "Fichier d'impression illisible", es: "No se pudo leer el archivo", pt: "Arquivo de impressão ilegível", it: "File di stampa illeggibile", zh: "无法读取打印文件", tr: "Baskı dosyası okunamadı", ru: "Не удалось прочитать файл печати", pl: "Nie można odczytać pliku druku")
        default:
            let what = message.isEmpty ? displayCode : "\(message) (\(displayCode))"
            return lz(en: "Printer fault: \(what)", de: "Druckerfehler: \(what)", fr: "Défaut imprimante : \(what)", es: "Fallo de la impresora: \(what)",
                      pt: "Falha da impressora: \(what)", it: "Errore stampante: \(what)", zh: "打印机故障：\(what)", tr: "Yazıcı hatası: \(what)", ru: "Ошибка принтера: \(what)", pl: "Błąd drukarki: \(what)")
        }
    }

    /// Fetch the printer's current list (U1 only; elsewhere the object is
    /// missing and the list is empty).
    static func fetch(baseURL: String, apiKey: String) async -> [PrinterFault] {
        guard let url = URL(string: "\(baseURL)/printer/objects/query?exception_manager&print_stats") else { return [] }
        var req = URLRequest(url: url, timeoutInterval: 6)
        if !apiKey.isEmpty { req.setValue(apiKey, forHTTPHeaderField: "X-Api-Key") }
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let o = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let all = (o["result"] as? [String: Any])?["status"] as? [String: Any]
        else { return [] }
        return list(from: all["exception_manager"] as? [String: Any], printStats: all["print_stats"] as? [String: Any]).filter(\.concernsPrint)
    }
}
