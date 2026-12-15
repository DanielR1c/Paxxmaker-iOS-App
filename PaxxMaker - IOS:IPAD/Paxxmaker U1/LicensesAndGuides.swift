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

// MARK: - Open Source Licenses
struct OpenSourceLicensesView: View {
    private let libssh2License = """
    Copyright (C) 2004-2007 Sara Golemon <sarag@libssh2.org>
    Copyright (C) 2005-2006 Mikhail Gusarov <dottedmag@dottedmag.net>
    Copyright (C) 2006-2007 The Written Word, Inc.
    Copyright (C) 2007 Eli Fant <elifantu@mail.ru>
    Copyright (C) 2009-2023 Daniel Stenberg
    Copyright (C) 2008, 2009 Simon Josefsson
    Copyright (C) 2000 Markus Friedl
    Copyright (C) 2015 Microsoft Corp.
    All rights reserved.

    Redistribution and use in source and binary forms, with or without \
    modification, are permitted provided that the following conditions are met:

    1. Redistributions of source code must retain the above copyright notice, \
       this list of conditions and the following disclaimer.

    2. Redistributions in binary form must reproduce the above copyright notice, \
       this list of conditions and the following disclaimer in the documentation \
       and/or other materials provided with the distribution.

    3. Neither the name of the copyright holder nor the names of its contributors \
       may be used to endorse or promote products derived from this software \
       without specific prior written permission.

    THIS SOFTWARE IS PROVIDED BY THE COPYRIGHT HOLDERS AND CONTRIBUTORS "AS IS" \
    AND ANY EXPRESS OR IMPLIED WARRANTIES, INCLUDING, BUT NOT LIMITED TO, THE \
    IMPLIED WARRANTIES OF MERCHANTABILITY AND FITNESS FOR A PARTICULAR PURPOSE \
    ARE DISCLAIMED. IN NO EVENT SHALL THE COPYRIGHT HOLDER OR CONTRIBUTORS BE \
    LIABLE FOR ANY DIRECT, INDIRECT, INCIDENTAL, SPECIAL, EXEMPLARY, OR \
    CONSEQUENTIAL DAMAGES HOWEVER CAUSED AND ON ANY THEORY OF LIABILITY, WHETHER \
    IN CONTRACT, STRICT LIABILITY, OR TORT (INCLUDING NEGLIGENCE OR OTHERWISE) \
    ARISING IN ANY WAY OUT OF THE USE OF THIS SOFTWARE, EVEN IF ADVISED OF THE \
    POSSIBILITY OF SUCH DAMAGE.
    """

    // Standard GPL-3.0 notice as published by the FSF.
    private let gplNotice = """
    This program is free software: you can redistribute it and/or modify it \
    under the terms of the GNU General Public License as published by the Free \
    Software Foundation, either version 3 of the License, or (at your option) \
    any later version.

    This program is distributed in the hope that it will be useful, but \
    WITHOUT ANY WARRANTY; without even the implied warranty of \
    MERCHANTABILITY or FITNESS FOR A PARTICULAR PURPOSE. See the GNU General \
    Public License for more details.

    You should have received a copy of the GNU General Public License along \
    with this program. If not, see <https://www.gnu.org/licenses/>.
    """

    var body: some View {
        List {
            Section {
                DisclosureGroup("GNU GPL v3.0") {
                    Text(gplNotice)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .padding(.vertical, 4)
                }
                Link(destination: URL(string: "https://www.gnu.org/licenses/gpl-3.0.html")!) {
                    Label(lz(en: "Full licence text", de: "Vollständiger Lizenztext", fr: "Texte complet de la licence", es: "Texto completo de la licencia", pt: "Texto completo da licença", it: "Testo completo della licenza", zh: "许可证全文", tr: "Tam lisans metni", ru: "Полный текст лицензии", pl: "Pełny tekst licencji"),
                          systemImage: "arrow.up.right.square")
                }
                Link(destination: URL(string: "https://github.com/Klipper3d/klipper")!) {
                    Label("Klipper — GPL-3.0", systemImage: "arrow.up.right.square")
                }
                Link(destination: URL(string: "https://github.com/Arksine/moonraker")!) {
                    Label("Moonraker — GPL-3.0", systemImage: "arrow.up.right.square")
                }
                Link(destination: URL(string: "https://github.com/paxx12-snapmaker-u1/SnapmakerU1-Extended-Firmware")!) {
                    Label("paxx12 (Snapmaker U1 Extended Firmware) — GPL-3.0", systemImage: "arrow.up.right.square")
                }
            } header: {
                Text(lz(en: "GNU General Public License v3.0", de: "GNU General Public License v3.0", fr: "Licence publique générale GNU v3.0", es: "Licencia Pública General GNU v3.0", pt: "Licença Pública Geral GNU v3.0", it: "Licenza Pubblica Generica GNU v3.0", zh: "GNU 通用公共许可证 v3.0", tr: "GNU General Public License v3.0", ru: "GNU General Public License v3.0", pl: "GNU General Public License v3.0"))
            } footer: {
                Text(lz(
                    en: "Klipper, Moonraker and the paxx12 Extended Firmware are licensed under the GPL-3.0. PaxxMaker talks to them over their network APIs and does not include or modify their source code.",
                    de: "Klipper, Moonraker und die paxx12 Extended Firmware stehen unter der GPL-3.0. PaxxMaker spricht über deren Netzwerk-Schnittstellen mit ihnen und enthält oder verändert deren Quellcode nicht.",
                    fr: "Klipper, Moonraker et le firmware étendu paxx12 sont sous licence GPL-3.0. PaxxMaker communique via leurs API réseau et n'inclut ni ne modifie leur code source.",
                    es: "Klipper, Moonraker y el firmware extendido paxx12 se licencian bajo GPL-3.0. PaxxMaker se comunica mediante sus API de red y no incluye ni modifica su código fuente.",
                    pt: "Klipper, Moonraker e o firmware estendido paxx12 são licenciados sob a GPL-3.0. O PaxxMaker se comunica por suas APIs de rede e não inclui nem modifica seu código-fonte.",
                    it: "Klipper, Moonraker e il firmware esteso paxx12 sono rilasciati con licenza GPL-3.0. PaxxMaker comunica tramite le loro API di rete e non include né modifica il loro codice sorgente.",
                    zh: "Klipper、Moonraker 与 paxx12 扩展固件均采用 GPL-3.0 许可。PaxxMaker 通过其网络 API 通信，不包含也不修改其源代码。", tr: "Klipper, Moonraker ve paxx12 Extended Firmware GPL-3.0 ile lisanslanmıştır. PaxxMaker onlarla ağ API'leri üzerinden konuşur ve kaynak kodlarını içermez veya değiştirmez.", ru: "Klipper, Moonraker и paxx12 Extended Firmware распространяются по лицензии GPL-3.0. PaxxMaker обращается к ним через их сетевые API и не включает и не изменяет их исходный код.", pl: "Klipper, Moonraker i paxx12 Extended Firmware są objęte licencją GPL-3.0. PaxxMaker komunikuje się z nimi przez ich sieciowe API i nie zawiera ani nie modyfikuje ich kodu źródłowego."))
            }
            Section {
                Link(destination: URL(string: "https://github.com/Donkie/Spoolman")!) {
                    Label("Spoolman — MIT", systemImage: "arrow.up.right.square")
                }
                Link(destination: URL(string: "https://github.com/QuinnDamerell/OctoPrint-OctoEverywhere")!) {
                    Label("OctoEverywhere — AGPL-3.0", systemImage: "arrow.up.right.square")
                }
            } header: {
                Text(lz(en: "Other projects", de: "Weitere Projekte", fr: "Autres projets", es: "Otros proyectos", pt: "Outros projetos", it: "Altri progetti", zh: "其他项目", tr: "Diğer projeler", ru: "Другие проекты", pl: "Inne projekty"))
            } footer: {
                Text(lz(
                    en: "Spoolman is MIT-licensed, OctoEverywhere is under the AGPL-3.0. PaxxMaker only uses their network APIs.",
                    de: "Spoolman steht unter der MIT-Lizenz, OctoEverywhere unter der AGPL-3.0. PaxxMaker nutzt ausschließlich deren Netzwerk-Schnittstellen.",
                    fr: "Spoolman est sous licence MIT, OctoEverywhere sous AGPL-3.0. PaxxMaker n'utilise que leurs API réseau.",
                    es: "Spoolman tiene licencia MIT y OctoEverywhere AGPL-3.0. PaxxMaker solo usa sus API de red.",
                    pt: "O Spoolman é licenciado sob MIT e o OctoEverywhere sob AGPL-3.0. O PaxxMaker usa apenas suas APIs de rede.",
                    it: "Spoolman è rilasciato con licenza MIT, OctoEverywhere con AGPL-3.0. PaxxMaker ne usa solo le API di rete.",
                    zh: "Spoolman 采用 MIT 许可，OctoEverywhere 采用 AGPL-3.0。PaxxMaker 仅使用它们的网络 API。", tr: "Spoolman MIT lisanslıdır, OctoEverywhere AGPL-3.0 altındadır. PaxxMaker yalnızca ağ API'lerini kullanır.", ru: "Spoolman распространяется по лицензии MIT, OctoEverywhere — по AGPL-3.0. PaxxMaker использует только их сетевые API.", pl: "Spoolman jest na licencji MIT, OctoEverywhere na AGPL-3.0. PaxxMaker używa tylko ich sieciowych API."))
            }
            Section {
                DisclosureGroup("libssh2") {
                    Text(libssh2License)
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .padding(.vertical, 4)
                }
            } header: {
                Text(lz(en: "Bundled libraries", de: "Enthaltene Bibliotheken", fr: "Bibliothèques incluses", es: "Bibliotecas incluidas", pt: "Bibliotecas incluídas", it: "Librerie incluse", zh: "内置库", tr: "Dahil edilen kütüphaneler", ru: "Встроенные библиотеки", pl: "Dołączone biblioteki"))
            } footer: {
                Text(lz(
                    en: "PaxxMaker communicates with Spoolman, OctoEverywhere and Moonraker/Klipper over their network APIs. Those run as separate software on your own devices and their code is not included in this app.",
                    de: "PaxxMaker kommuniziert mit Spoolman, OctoEverywhere und Moonraker/Klipper über deren Netzwerk-Schnittstellen. Diese laufen als eigenständige Software auf deinen eigenen Geräten; ihr Code ist nicht Teil dieser App.",
                    fr: "PaxxMaker communique avec Spoolman, OctoEverywhere et Moonraker/Klipper via leurs API réseau. Ces logiciels s'exécutent séparément sur vos propres appareils ; leur code n'est pas inclus dans cette app.",
                    es: "PaxxMaker se comunica con Spoolman, OctoEverywhere y Moonraker/Klipper a través de sus API de red. Se ejecutan como software independiente en tus propios dispositivos y su código no se incluye en esta app.",
                    pt: "O PaxxMaker se comunica com Spoolman, OctoEverywhere e Moonraker/Klipper por suas APIs de rede. Eles rodam como software separado nos seus próprios dispositivos e o código não está incluído neste app.",
                    it: "PaxxMaker comunica con Spoolman, OctoEverywhere e Moonraker/Klipper tramite le loro API di rete. Questi girano come software separato sui tuoi dispositivi e il loro codice non è incluso in questa app.",
                    zh: "PaxxMaker 通过网络 API 与 Spoolman、OctoEverywhere 和 Moonraker/Klipper 通信。它们作为独立软件运行在你自己的设备上，其代码不包含在本应用中。", tr: "PaxxMaker; Spoolman, OctoEverywhere ve Moonraker/Klipper ile ağ API'leri üzerinden iletişim kurar. Bunlar kendi cihazlarında ayrı yazılımlar olarak çalışır ve kodları bu uygulamaya dahil değildir.", ru: "PaxxMaker взаимодействует со Spoolman, OctoEverywhere и Moonraker/Klipper через их сетевые API. Они работают как отдельное ПО на ваших устройствах, и их код не входит в это приложение.", pl: "PaxxMaker komunikuje się ze Spoolman, OctoEverywhere i Moonraker/Klipper przez ich sieciowe API. Działają one jako osobne oprogramowanie na Twoich urządzeniach, a ich kod nie jest częścią tej aplikacji."))
            }
        }
        .navigationTitle(lz(en: "Licenses", de: "Lizenzen", fr: "Licences", es: "Licencias", pt: "Licenças", it: "Licenze", zh: "许可", tr: "Lisanslar", ru: "Лицензии", pl: "Licencje"))
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - OctoEverywhere Guide View
struct OctoEverywhereGuideView: View {
    @Environment(\.dismiss) var dismiss
    var printerType: PrinterConfig.PrinterType = .snapmakerU1

    var body: some View {
        NavigationView {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    VStack(spacing: 10) {
                        Image(systemName: "globe")
                            .font(.system(size: 44))
                            .foregroundColor(.orange)
                            .padding(20)
                            .background(Color.orange.opacity(0.1))
                            .clipShape(Circle())
                        Text(lz(en: "Connect with OctoEverywhere", de: "Mit OctoEverywhere verbinden", fr: "Connexion à OctoEverywhere", es: "Conectar con OctoEverywhere", pt: "Conectar com OctoEverywhere", it: "Connetti con OctoEverywhere", zh: "通过 OctoEverywhere 连接", tr: "OctoEverywhere ile bağlan", ru: "Подключиться через OctoEverywhere", pl: "Połącz z OctoEverywhere"))
                            .font(.title2).bold().multilineTextAlignment(.center)
                        Text(lz(en: "Access your printer from anywhere", de: "Greife von überall auf deinen Drucker zu", fr: "Accède à ton imprimante depuis n'importe où", es: "Accede a tu impresora desde cualquier lugar", pt: "Acesse sua impressora de qualquer lugar", it: "Accedi alla tua stampante da qualsiasi luogo", zh: "随时随地访问您的打印机", tr: "Yazıcına her yerden eriş", ru: "Доступ к принтеру из любого места", pl: "Dostęp do drukarki z dowolnego miejsca"))
                            .font(.subheadline).foregroundColor(.secondary).multilineTextAlignment(.center)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)

                    if printerType == .snapmakerU1 {
                        step(number: 1, icon: "gearshape.fill", color: .blue,
                             title: lz(en: "Enable Firmware Configuration", de: "Firmware-Konfiguration aktivieren", fr: "Activer la configuration firmware", es: "Activar configuración firmware", pt: "Ativar Configuração de Firmware", it: "Abilita Configurazione Firmware", zh: "启用固件配置", tr: "Yazılım Yapılandırmasını etkinleştir", ru: "Включите конфигурацию прошивки", pl: "Włącz konfigurację oprogramowania"),
                             text: lz(en: "Open PaxxMaker → Settings → under \"Advanced\" turn on \"Firmware Configuration\".", de: "Öffne PaxxMaker → Einstellungen → schalte unter \"Erweitert\" die \"Firmware-Konfiguration\" ein.", fr: "Ouvre PaxxMaker → Paramètres → sous \"Avancé\", active \"Configuration Firmware\".", es: "Abre PaxxMaker → Ajustes → en \"Avanzado\", activa \"Configuración Firmware\".", pt: "Abra o PaxxMaker → Configurações → em \"Avançado\", ative \"Configuração de Firmware\".", it: "Apri PaxxMaker → Impostazioni → in \"Avanzate\" attiva \"Configurazione Firmware\".", zh: "打开 PaxxMaker → 设置 → 在\"高级\"中启用\"固件配置\"。", tr: "PaxxMaker'ı aç → Ayarlar → \"Gelişmiş\" altında \"Yazılım Yapılandırması\"nı aç.", ru: "Откройте PaxxMaker → Настройки → в разделе \"Дополнительно\" включите \"Конфигурация прошивки\".", pl: "Otwórz PaxxMaker → Ustawienia → w sekcji \"Zaawansowane\" włącz \"Konfiguracja oprogramowania\"."))

                        step(number: 2, icon: "printer.fill", color: .blue,
                             title: lz(en: "Open Printer Configuration", de: "Drucker-Konfiguration öffnen", fr: "Ouvrir la configuration imprimante", es: "Abrir configuración impresora", pt: "Abrir Configuração da Impressora", it: "Apri Configurazione Stampante", zh: "打开打印机配置", tr: "Yazıcı yapılandırmasını aç", ru: "Откройте конфигурацию принтера", pl: "Otwórz konfigurację drukarki"),
                             text: lz(en: "Switch to the Printer tab → tap \"Config\" → select \"Cloud Access\".", de: "Wechsle zum Drucker-Tab → tippe auf \"Konfiguration\" → wähle \"Cloud Access\".", fr: "Passe à l'onglet Imprimante → appuie sur \"Config\" → sélectionne \"Cloud Access\".", es: "Cambia a la pestaña Impresora → pulsa \"Config\" → selecciona \"Cloud Access\".", pt: "Vá para a aba Impressora → toque em \"Configuração\" → selecione \"Cloud Access\".", it: "Vai alla scheda Stampante → tocca \"Configurazione\" → seleziona \"Cloud Access\".", zh: "切换到打印机标签页 → 点击\"配置\" → 选择\"Cloud Access\"。", tr: "Yazıcı sekmesine geç → \"Config\"e dokun → \"Cloud Access\"i seç.", ru: "Перейдите на вкладку принтера → нажмите \"Config\" → выберите \"Cloud Access\".", pl: "Przejdź do karty drukarki → stuknij \"Config\" → wybierz \"Cloud Access\"."))

                        step(number: 3, icon: "cloud.fill", color: .orange,
                             title: lz(en: "Activate OctoEverywhere", de: "OctoEverywhere aktivieren", fr: "Activer OctoEverywhere", es: "Activar OctoEverywhere", pt: "Ativar OctoEverywhere", it: "Attiva OctoEverywhere", zh: "激活 OctoEverywhere", tr: "OctoEverywhere'i etkinleştir", ru: "Включите OctoEverywhere", pl: "Włącz OctoEverywhere"),
                             text: lz(en: "Enable OctoEverywhere in the Cloud Access settings. You will receive a connection code.", de: "Aktiviere OctoEverywhere in den Cloud-Access-Einstellungen. Du erhältst einen Verbindungscode.", fr: "Active OctoEverywhere dans les paramètres Cloud Access. Tu recevras un code de connexion.", es: "Activa OctoEverywhere en los ajustes de Cloud Access. Recibirás un código de conexión.", pt: "Ative o OctoEverywhere nas configurações de Cloud Access. Você receberá um código de conexão.", it: "Abilita OctoEverywhere nelle impostazioni di Cloud Access. Riceverai un codice di connessione.", zh: "在 Cloud Access 设置中启用 OctoEverywhere。您将收到一个连接码。", tr: "Cloud Access ayarlarında OctoEverywhere'i etkinleştir. Bir bağlantı kodu alacaksın.", ru: "Включите OctoEverywhere в настройках Cloud Access. Вы получите код подключения.", pl: "Włącz OctoEverywhere w ustawieniach Cloud Access. Otrzymasz kod połączenia."))

                        step(number: 4, icon: "person.crop.circle.badge.checkmark", color: .orange,
                             title: lz(en: "Register at OctoEverywhere", de: "Bei OctoEverywhere registrieren", fr: "S'inscrire sur OctoEverywhere", es: "Registrarse en OctoEverywhere", pt: "Registrar-se no OctoEverywhere", it: "Registrati su OctoEverywhere", zh: "在 OctoEverywhere 注册", tr: "OctoEverywhere'e kaydol", ru: "Зарегистрируйтесь в OctoEverywhere", pl: "Zarejestruj się w OctoEverywhere"),
                             text: lz(en: "Go to octoeverywhere.com and sign in. Enter the connection code from step 3 to link your printer.", de: "Gehe zu octoeverywhere.com und melde dich an. Gib den Verbindungscode aus Schritt 3 ein, um deinen Drucker zu verknüpfen.", fr: "Va sur octoeverywhere.com et connecte-toi. Saisis le code de connexion de l'étape 3 pour lier ton imprimante.", es: "Ve a octoeverywhere.com e inicia sesión. Introduce el código de conexión del paso 3 para vincular tu impresora.", pt: "Acesse octoeverywhere.com e faça login. Insira o código de conexão da etapa 3 para vincular sua impressora.", it: "Vai su octoeverywhere.com e accedi. Inserisci il codice di connessione del passaggio 3 per collegare la tua stampante.", zh: "前往 octoeverywhere.com 并登录。输入第 3 步中的连接码以关联您的打印机。", tr: "octoeverywhere.com adresine git ve oturum aç. Yazıcını bağlamak için 3. adımdaki bağlantı kodunu gir.", ru: "Перейдите на octoeverywhere.com и войдите. Введите код подключения из шага 3, чтобы привязать принтер.", pl: "Wejdź na octoeverywhere.com i zaloguj się. Wpisz kod połączenia z kroku 3, aby połączyć drukarkę."))
                    }

                    let startStep = printerType == .snapmakerU1 ? 5 : 1
                    step(number: startStep, icon: "iphone", color: .orange,
                         title: lz(en: "Create App Connection", de: "App-Verbindung erstellen", fr: "Créer une connexion App", es: "Crear conexión App", pt: "Criar Conexão do App", it: "Crea Connessione App", zh: "创建应用连接", tr: "Uygulama bağlantısı oluştur", ru: "Создайте подключение приложения", pl: "Utwórz połączenie aplikacji"),
                         text: lz(en: "Open your printer in OctoEverywhere → tap \"iOS And Android Apps\" → enter an app name (e.g. \"PaxxMaker\") → select your printer → tap \"Create\".", de: "Öffne deinen Drucker in OctoEverywhere → tippe auf \"iOS And Android Apps\" → gib einen App-Namen ein (z.B. \"PaxxMaker\") → wähle deinen Drucker → tippe auf \"Create\".", fr: "Ouvre ton imprimante dans OctoEverywhere → appuie sur \"iOS And Android Apps\" → entre un nom (ex. \"PaxxMaker\") → sélectionne ton imprimante → appuie sur \"Create\".", es: "Abre tu impresora en OctoEverywhere → pulsa \"iOS And Android Apps\" → introduce un nombre (p.ej. \"PaxxMaker\") → selecciona tu impresora → pulsa \"Create\".", pt: "Abra sua impressora no OctoEverywhere → toque em \"iOS And Android Apps\" → digite um nome de app (ex.: \"PaxxMaker\") → selecione sua impressora → toque em \"Create\".", it: "Apri la tua stampante in OctoEverywhere → tocca \"iOS And Android Apps\" → inserisci un nome app (es. \"PaxxMaker\") → seleziona la tua stampante → tocca \"Create\".", zh: "在 OctoEverywhere 中打开您的打印机 → 点击 \"iOS And Android Apps\" → 输入应用名称（例如 \"PaxxMaker\"）→ 选择您的打印机 → 点击 \"Create\"。", tr: "Yazıcını OctoEverywhere'de aç → \"iOS And Android Apps\"e dokun → bir uygulama adı gir (örn. \"PaxxMaker\") → yazıcını seç → \"Create\"e dokun.", ru: "Откройте принтер в OctoEverywhere → нажмите \"iOS And Android Apps\" → введите название приложения (напр. \"PaxxMaker\") → выберите принтер → нажмите \"Create\".", pl: "Otwórz drukarkę w OctoEverywhere → stuknij \"iOS And Android Apps\" → wpisz nazwę aplikacji (np. \"PaxxMaker\") → wybierz drukarkę → stuknij \"Create\"."))

                    step(number: startStep + 1, icon: "doc.on.clipboard", color: .orange,
                         title: lz(en: "Copy URL", de: "URL kopieren", fr: "Copier l'URL", es: "Copiar URL", pt: "Copiar URL", it: "Copia URL", zh: "复制网址", tr: "URL'yi kopyala", ru: "Скопируйте URL", pl: "Skopiuj URL"),
                         text: lz(en: "OctoEverywhere generates a unique URL for this app connection. Copy it.", de: "OctoEverywhere generiert eine einzigartige URL für diese App-Verbindung. Kopiere sie.", fr: "OctoEverywhere génère une URL unique pour cette connexion. Copie-la.", es: "OctoEverywhere genera una URL única para esta conexión. Cópiala.", pt: "O OctoEverywhere gera uma URL exclusiva para esta conexão do app. Copie-a.", it: "OctoEverywhere genera un URL univoco per questa connessione app. Copialo.", zh: "OctoEverywhere 会为此应用连接生成一个唯一的网址。请复制它。", tr: "OctoEverywhere bu uygulama bağlantısı için benzersiz bir URL oluşturur. Onu kopyala.", ru: "OctoEverywhere создаёт уникальный URL для этого подключения. Скопируйте его.", pl: "OctoEverywhere generuje unikalny URL dla tego połączenia aplikacji. Skopiuj go."))

                    HStack {
                        Spacer()
                        VStack(alignment: .center, spacing: 4) {
                            Text(lz(en: "URL Format", de: "URL-Format", fr: "Format URL", es: "Formato URL", pt: "Formato da URL", it: "Formato URL", zh: "网址格式", tr: "URL biçimi", ru: "Формат URL", pl: "Format URL")).font(.caption2).foregroundColor(.secondary)
                            Text("https://xxxxx.octoeverywhere.com")
                                .font(.system(.caption, design: .monospaced))
                                .foregroundColor(.orange)
                        }
                        .padding(12)
                        .background(Color.orange.opacity(0.08))
                        .cornerRadius(10)
                        Spacer()
                    }

                    step(number: startStep + 2, icon: "checkmark.circle.fill", color: .green,
                         title: lz(en: "Enter in the App", de: "In der App eintragen", fr: "Saisir dans l'App", es: "Introducir en la App", pt: "Inserir no App", it: "Inserisci nell'App", zh: "在应用中输入", tr: "Uygulamaya gir", ru: "Введите в приложении", pl: "Wpisz w aplikacji"),
                         text: lz(en: "Open PaxxMaker → Settings → your printer → enable OctoEverywhere toggle → paste the URL and save.\n\nOptional: Find the API key in Moonraker under Settings → API Key.", de: "Öffne PaxxMaker → Einstellungen → deinen Drucker → aktiviere den OctoEverywhere-Schalter → füge die URL ein und speichere.\n\nOptional: Den API-Key findest du in Moonraker unter Einstellungen → API-Schlüssel.", fr: "Ouvre PaxxMaker → Paramètres → ton imprimante → active le commutateur OctoEverywhere → colle l'URL et enregistre.\n\nOptionnel : Trouve la clé API dans Moonraker sous Paramètres → Clé API.", es: "Abre PaxxMaker → Ajustes → tu impresora → activa el interruptor OctoEverywhere → pega la URL y guarda.\n\nOpcional: Encuentra la clave API en Moonraker en Ajustes → Clave API.", pt: "Abra o PaxxMaker → Configurações → sua impressora → ative a opção OctoEverywhere → cole a URL e salve.\n\nOpcional: Encontre a chave da API no Moonraker em Configurações → API Key.", it: "Apri PaxxMaker → Impostazioni → la tua stampante → attiva l'interruttore OctoEverywhere → incolla l'URL e salva.\n\nOpzionale: trova la chiave API in Moonraker in Impostazioni → API Key.", zh: "打开 PaxxMaker → 设置 → 您的打印机 → 启用 OctoEverywhere 开关 → 粘贴网址并保存。\n\n可选：在 Moonraker 的「设置 → API Key」中找到 API 密钥。", tr: "PaxxMaker'ı aç → Ayarlar → yazıcın → OctoEverywhere anahtarını aç → URL'yi yapıştır ve kaydet.\n\nİsteğe bağlı: API anahtarını Moonraker'da Ayarlar → API Key altında bulursun.", ru: "Откройте PaxxMaker → Настройки → ваш принтер → включите переключатель OctoEverywhere → вставьте URL и сохраните.\n\nНеобязательно: API-ключ находится в Moonraker в разделе Settings → API Key.", pl: "Otwórz PaxxMaker → Ustawienia → Twoja drukarka → włącz przełącznik OctoEverywhere → wklej URL i zapisz.\n\nOpcjonalnie: klucz API znajdziesz w Moonraker w Settings → API Key."))

                    Spacer(minLength: 20)
                }
                .padding(20)
            }
            .navigationTitle(lz(en: "OctoEverywhere Setup", de: "OctoEverywhere einrichten", fr: "Config. OctoEverywhere", es: "Configurar OctoEverywhere", pt: "Configuração do OctoEverywhere", it: "Configurazione OctoEverywhere", zh: "OctoEverywhere 设置", tr: "OctoEverywhere Kurulumu", ru: "Настройка OctoEverywhere", pl: "Konfiguracja OctoEverywhere"))
            .navigationBarTitleDisplayMode(.inline)
            .navigationBarItems(trailing: Button(lz(en: "Done", de: "Fertig", fr: "Terminé", es: "Listo", pt: "Concluído", it: "Fatto", zh: "完成", tr: "Bitti", ru: "Готово", pl: "Gotowe")) { dismiss() })
        }
    }

    @ViewBuilder
    func step(number: Int, icon: String, color: Color, title: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack {
                Circle().fill(color.opacity(0.15)).frame(width: 38, height: 38)
                Text("\(number)").font(.system(size: 15, weight: .bold)).foregroundColor(color)
            }
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 7) {
                    Image(systemName: icon).foregroundColor(color).font(.subheadline)
                    Text(title).font(.subheadline).bold()
                }
                Text(text).font(.subheadline).foregroundColor(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(14)
        .background(Color(.secondarySystemBackground))
        .cornerRadius(12)
    }
}
