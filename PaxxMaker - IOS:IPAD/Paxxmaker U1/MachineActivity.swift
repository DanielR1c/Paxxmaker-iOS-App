import Foundation

/// What the Snapmaker U1 is busy with right now, from its own state manager
/// (`machine_state_manager`: main_state + action_code, Snapmaker's Klipper,
/// klippy/extras/machine_state_manager.py). Fills the long "0 %" at the start
/// of a print — heating the chamber, checking the plate, feeding filament —
/// and names calibrations and filament loading done from the printer.
/// nil = nothing worth saying (idle, or simply printing).
enum MachineActivity {
    static func text(main: Int, action: Int) -> String? {
        if let a = actionText(action) { return a }
        return mainText(main)
    }

    private static func head(_ n: Int) -> String {
        lz(en: "head \(n)", de: "Kopf \(n)", fr: "tête \(n)", es: "cabezal \(n)", pt: "cabeça \(n)", it: "testina \(n)", zh: "喷头 \(n)", tr: "kafa \(n)", ru: "головка \(n)", pl: "głowica \(n)")
    }

    private static func actionText(_ a: Int) -> String? {
        switch a {
        case 1:
            return lz(en: "Homing", de: "Fährt Referenzpunkte an", fr: "Mise à l'origine", es: "Buscando origen", pt: "Indo para a origem", it: "Homing in corso", zh: "回原点中", tr: "Referans noktalarına gidiyor", ru: "Парковка в начало координат", pl: "Bazowanie osi")
        case 2:
            return lz(en: "Checking the build plate", de: "Prüft die Druckplatte", fr: "Vérifie le plateau", es: "Comprobando la placa", pt: "Verificando a placa", it: "Controlla il piatto", zh: "检测打印板", tr: "Baskı tablası kontrol ediliyor", ru: "Проверка печатной пластины", pl: "Sprawdzanie płyty")
        case 3:
            return lz(en: "Preheating the chamber", de: "Heizt den Bauraum vor", fr: "Préchauffe l'enceinte", es: "Precalentando la cámara", pt: "Pré-aquecendo a câmara", it: "Preriscalda la camera", zh: "腔体预热中", tr: "Hazne ön ısıtılıyor", ru: "Предварительный нагрев камеры", pl: "Wstępne grzanie komory")
        case 128:
            return lz(en: "Resuming after a power cut", de: "Setzt nach Stromausfall fort", fr: "Reprise après coupure de courant", es: "Reanudando tras un corte de luz", pt: "Retomando após queda de energia", it: "Ripresa dopo un'interruzione di corrente", zh: "断电后恢复中", tr: "Elektrik kesintisinden sonra devam ediliyor", ru: "Возобновление после отключения питания", pl: "Wznawianie po zaniku zasilania")
        case 130:
            return lz(en: "Resuming the print", de: "Setzt den Druck fort", fr: "Reprise de l'impression", es: "Reanudando la impresión", pt: "Retomando a impressão", it: "Ripresa della stampa", zh: "恢复打印中", tr: "Baskıya devam ediliyor", ru: "Возобновление печати", pl: "Wznawianie druku")
        case 131:
            return lz(en: "Refilling filament", de: "Füllt Filament nach", fr: "Réapprovisionne le filament", es: "Reponiendo filamento", pt: "Reabastecendo filamento", it: "Rifornisce il filamento", zh: "补充耗材中", tr: "Filament dolduruluyor", ru: "Дозаправка филамента", pl: "Uzupełnianie filamentu")
        case 132:
            return lz(en: "Checking the filament change", de: "Prüft den Filamentwechsel", fr: "Vérifie le changement de filament", es: "Comprobando el cambio de filamento", pt: "Verificando a troca de filamento", it: "Controlla il cambio filamento", zh: "检查换料中", tr: "Filament değişimi kontrol ediliyor", ru: "Проверка смены филамента", pl: "Sprawdzanie zmiany filamentu")
        case 133:
            return lz(en: "Feeding filament", de: "Führt Filament zu", fr: "Alimente le filament", es: "Alimentando filamento", pt: "Alimentando filamento", it: "Alimenta il filamento", zh: "自动送料中", tr: "Filament besleniyor", ru: "Подача филамента", pl: "Podawanie filamentu")
        case 134:
            return lz(en: "Priming the nozzle", de: "Extrudiert vor", fr: "Pré-extrusion", es: "Pre-extruyendo", pt: "Pré-extrudando", it: "Pre-estrusione", zh: "预挤出中", tr: "Nozul hazırlanıyor", ru: "Предварительная экструзия", pl: "Wstępna ekstruzja")
        case 135, 640:
            return lz(en: "Unloading filament", de: "Entlädt Filament", fr: "Décharge le filament", es: "Descargando filamento", pt: "Descarregando filamento", it: "Scarica il filamento", zh: "退料中", tr: "Filament çıkarılıyor", ru: "Выгрузка филамента", pl: "Wyładowywanie filamentu")
        case 136:
            return lz(en: "Checking the bed", de: "Prüft das Druckbett", fr: "Vérifie le plateau", es: "Comprobando la cama", pt: "Verificando a mesa", it: "Controlla il piano", zh: "检测热床", tr: "Tabla kontrol ediliyor", ru: "Проверка стола", pl: "Sprawdzanie stołu")
        case 192...195:
            return lz(en: "Clean the nozzle of \(head(a - 191))", de: "Düse von \(head(a - 191)) reinigen", fr: "Nettoyer la buse de la \(head(a - 191))", es: "Limpia la boquilla del \(head(a - 191))", pt: "Limpe o bico da \(head(a - 191))", it: "Pulisci l'ugello della \(head(a - 191))", zh: "请清洁\(head(a - 191))的喷嘴", tr: "Nozulu temizle – \(head(a - 191))", ru: "Очистите сопло – \(head(a - 191))", pl: "Wyczyść dyszę – \(head(a - 191))")
        case 196...199:
            return lz(en: "Measuring the offset of \(head(a - 195))", de: "Misst den Versatz von \(head(a - 195))", fr: "Mesure le décalage de la \(head(a - 195))", es: "Midiendo el desfase del \(head(a - 195))", pt: "Medindo o deslocamento da \(head(a - 195))", it: "Misura l'offset della \(head(a - 195))", zh: "测量\(head(a - 195))的偏移", tr: "Ofset ölçülüyor – \(head(a - 195))", ru: "Измерение смещения – \(head(a - 195))", pl: "Pomiar przesunięcia – \(head(a - 195))")
        case 200:
            return lz(en: "Cleaning the nozzle", de: "Reinigt die Düse", fr: "Nettoie la buse", es: "Limpiando la boquilla", pt: "Limpando o bico", it: "Pulisce l'ugello", zh: "清洁喷嘴中", tr: "Nozul temizleniyor", ru: "Очистка сопла", pl: "Czyszczenie dyszy")
        case 201:
            return lz(en: "Waiting for the nozzle to cool", de: "Wartet, bis die Düse abkühlt", fr: "Attend le refroidissement de la buse", es: "Esperando a que se enfríe la boquilla", pt: "Aguardando o bico esfriar", it: "Attende il raffreddamento dell'ugello", zh: "等待喷嘴冷却", tr: "Nozulun soğuması bekleniyor", ru: "Ожидание остывания сопла", pl: "Oczekiwanie na ostygnięcie dyszy")
        case 256:
            return lz(en: "Measuring the bed", de: "Vermisst das Druckbett", fr: "Mesure le plateau", es: "Midiendo la cama", pt: "Medindo a mesa", it: "Misura il piano", zh: "热床调平中", tr: "Tabla ölçülüyor", ru: "Измерение стола", pl: "Pomiar stołu")
        case 257:
            return lz(en: "Heating the bed", de: "Heizt das Druckbett", fr: "Chauffe le plateau", es: "Calentando la cama", pt: "Aquecendo a mesa", it: "Riscalda il piano", zh: "热床加热中", tr: "Tabla ısıtılıyor", ru: "Нагрев стола", pl: "Grzanie stołu")
        case 258:
            return lz(en: "Pre-scanning the bed", de: "Tastet das Druckbett vor", fr: "Pré-scan du plateau", es: "Preescaneando la cama", pt: "Pré-escaneando a mesa", it: "Pre-scansione del piano", zh: "热床预扫描中", tr: "Tabla ön taranıyor", ru: "Предварительное сканирование стола", pl: "Wstępne skanowanie stołu")
        case 320...323:
            return lz(en: "Calibrating the flow of \(head(a - 319))", de: "Kalibriert den Flow von \(head(a - 319))", fr: "Calibre le débit de la \(head(a - 319))", es: "Calibrando el flujo del \(head(a - 319))", pt: "Calibrando o fluxo da \(head(a - 319))", it: "Calibra il flusso della \(head(a - 319))", zh: "校准\(head(a - 319))的流量", tr: "Akış kalibre ediliyor – \(head(a - 319))", ru: "Калибровка потока – \(head(a - 319))", pl: "Kalibracja przepływu – \(head(a - 319))")
        case 384:
            return lz(en: "Measuring resonances (input shaper)", de: "Misst Resonanzen (Input Shaper)", fr: "Mesure les résonances (input shaper)", es: "Midiendo resonancias (input shaper)", pt: "Medindo ressonâncias (input shaper)", it: "Misura le risonanze (input shaper)", zh: "测量共振（输入整形）", tr: "Rezonanslar ölçülüyor (input shaper)", ru: "Измерение резонансов (input shaper)", pl: "Pomiar rezonansów (input shaper)")
        case 512...515:
            return lz(en: "Adjusting the bed screws", de: "Gleicht die Bettschrauben ab", fr: "Réglage des vis du plateau", es: "Ajustando los tornillos de la cama", pt: "Ajustando os parafusos da mesa", it: "Regola le viti del piano", zh: "调整热床螺丝", tr: "Tabla vidaları ayarlanıyor", ru: "Регулировка винтов стола", pl: "Regulacja śrub stołu")
        case 576:
            return lz(en: "Loading filament", de: "Lädt Filament", fr: "Charge le filament", es: "Cargando filamento", pt: "Carregando filamento", it: "Carica il filamento", zh: "进料中", tr: "Filament yükleniyor", ru: "Загрузка филамента", pl: "Ładowanie filamentu")
        case 704:
            return lz(en: "Loading filament by hand", de: "Filament wird von Hand geladen", fr: "Chargement manuel du filament", es: "Carga manual de filamento", pt: "Carregamento manual do filamento", it: "Caricamento manuale del filamento", zh: "手动进料中", tr: "Filament elle yükleniyor", ru: "Ручная загрузка филамента", pl: "Ręczne ładowanie filamentu")
        case 768...770:
            return lz(en: "Calibrating the parking position", de: "Kalibriert die Parkposition", fr: "Calibre la position de stationnement", es: "Calibrando la posición de aparcamiento", pt: "Calibrando a posição de estacionamento", it: "Calibra la posizione di parcheggio", zh: "校准停靠位置", tr: "Park konumu kalibre ediliyor", ru: "Калибровка положения парковки", pl: "Kalibracja pozycji parkowania")
        case 832:
            return lz(en: "Calibrating the home position", de: "Kalibriert den Referenzpunkt", fr: "Calibre le point d'origine", es: "Calibrando el punto de origen", pt: "Calibrando o ponto de origem", it: "Calibra il punto di origine", zh: "校准原点", tr: "Başlangıç konumu kalibre ediliyor", ru: "Калибровка исходной позиции", pl: "Kalibracja pozycji bazowej")
        default:
            return nil
        }
    }

    /// The main state, when no single action is named.
    private static func mainText(_ m: Int) -> String? {
        switch m {
        case 2:
            return lz(en: "XYZ offset calibration", de: "XYZ-Versatz-Kalibrierung", fr: "Calibration du décalage XYZ", es: "Calibración del desfase XYZ", pt: "Calibração do deslocamento XYZ", it: "Calibrazione offset XYZ", zh: "XYZ 偏移校准", tr: "XYZ ofset kalibrasyonu", ru: "Калибровка смещения XYZ", pl: "Kalibracja przesunięcia XYZ")
        case 3:
            return lz(en: "Bed leveling", de: "Bett-Vermessung", fr: "Nivellement du plateau", es: "Nivelación de la cama", pt: "Nivelamento da mesa", it: "Livellamento del piano", zh: "热床调平", tr: "Tabla seviyeleme", ru: "Выравнивание стола", pl: "Poziomowanie stołu")
        case 4:
            return lz(en: "Flow calibration", de: "Flow-Kalibrierung", fr: "Calibration du débit", es: "Calibración del flujo", pt: "Calibração do fluxo", it: "Calibrazione del flusso", zh: "流量校准", tr: "Akış kalibrasyonu", ru: "Калибровка потока", pl: "Kalibracja przepływu")
        case 5:
            return lz(en: "Input shaper calibration", de: "Input-Shaper-Kalibrierung", fr: "Calibration input shaper", es: "Calibración del input shaper", pt: "Calibração do input shaper", it: "Calibrazione input shaper", zh: "输入整形校准", tr: "Input shaper kalibrasyonu", ru: "Калибровка input shaper", pl: "Kalibracja input shaper")
        case 6:
            return lz(en: "Firmware update running", de: "Firmware-Update läuft", fr: "Mise à jour du firmware en cours", es: "Actualización de firmware en curso", pt: "Atualização de firmware em andamento", it: "Aggiornamento firmware in corso", zh: "固件更新中", tr: "Yazılım güncellemesi sürüyor", ru: "Идёт обновление прошивки", pl: "Trwa aktualizacja oprogramowania")
        case 7:
            return lz(en: "Printer reports a problem", de: "Drucker meldet eine Störung", fr: "L'imprimante signale un problème", es: "La impresora informa de un problema", pt: "A impressora relata um problema", it: "La stampante segnala un problema", zh: "打印机报告异常", tr: "Yazıcı bir sorun bildiriyor", ru: "Принтер сообщает о проблеме", pl: "Drukarka zgłasza problem")
        case 8:
            return lz(en: "Adjusting the bed screws", de: "Gleicht die Bettschrauben ab", fr: "Réglage des vis du plateau", es: "Ajustando los tornillos de la cama", pt: "Ajustando os parafusos da mesa", it: "Regola le viti del piano", zh: "调整热床螺丝", tr: "Tabla vidaları ayarlanıyor", ru: "Регулировка винтов стола", pl: "Regulacja śrub stołu")
        case 9, 11:
            return lz(en: "Loading filament", de: "Lädt Filament", fr: "Charge le filament", es: "Cargando filamento", pt: "Carregando filamento", it: "Carica il filamento", zh: "进料中", tr: "Filament yükleniyor", ru: "Загрузка филамента", pl: "Ładowanie filamentu")
        case 10:
            return lz(en: "Unloading filament", de: "Entlädt Filament", fr: "Décharge le filament", es: "Descargando filamento", pt: "Descarregando filamento", it: "Scarica il filamento", zh: "退料中", tr: "Filament çıkarılıyor", ru: "Выгрузка филамента", pl: "Wyładowywanie filamentu")
        case 12:
            return lz(en: "Calibrating the parking position", de: "Kalibriert die Parkposition", fr: "Calibre la position de stationnement", es: "Calibrando la posición de aparcamiento", pt: "Calibrando a posição de estacionamento", it: "Calibra la posizione di parcheggio", zh: "校准停靠位置", tr: "Park konumu kalibre ediliyor", ru: "Калибровка положения парковки", pl: "Kalibracja pozycji parkowania")
        case 13:
            return lz(en: "Calibrating the home position", de: "Kalibriert den Referenzpunkt", fr: "Calibre le point d'origine", es: "Calibrando el punto de origen", pt: "Calibrando o ponto de origem", it: "Calibra il punto di origine", zh: "校准原点", tr: "Başlangıç konumu kalibre ediliyor", ru: "Калибровка исходной позиции", pl: "Kalibracja pozycji bazowej")
        default:
            return nil      // 0 idle, 1 printing: the tile says that already
        }
    }
}
