import SwiftUI
import WebKit
import Combine

// MARK: - Snapmaker Space in the app
//
// A plain browser on Snapmaker's model site. Nothing of the site is read or
// changed: the visitor browses and signs in as in Safari. The one thing the
// app does is take the file when a download starts — a 3MF project goes
// straight to the project view (sliced with the loaded filaments), an STL
// onto the plate.

enum SpaceSite {
    static let start = URL(string: "https://space.snapmaker.com")!
    /// What the slicer tab can open.
    static let wanted: Set<String> = ["3mf", "stl"]
}

/// The model sites the slicer opens in this browser. Snapmaker Space hands
/// over finished projects (3MF) and models; Printables only single STL files,
/// straight onto the plate — no ZIP archives, no 3MF projects.
enum BrowserSite: String {
    case space, printables, thingiverse

    var start: URL {
        switch self {
        case .space: return SpaceSite.start
        case .printables: return URL(string: "https://www.printables.com/model")!
        case .thingiverse: return URL(string: "https://www.thingiverse.com")!
        }
    }
    var name: String {
        switch self { case .space: "Snapmaker Space"; case .printables: "Printables"; case .thingiverse: "Thingiverse" }
    }
    var homeHost: String {
        switch self { case .space: "space.snapmaker.com"; case .printables: "www.printables.com"; case .thingiverse: "www.thingiverse.com" }
    }
    /// What the site may hand over at most; the slicer narrows it per visit
    /// (3MF projects only from the slicer's start page, with a U1).
    var wanted: Set<String> { self == .space ? SpaceSite.wanted : ["stl", "3mf"] }
    var hintKey: String {
        switch self { case .space: "space_hint_confirmed"; case .printables: "printables_hint_confirmed_3mf2"; case .thingiverse: "thingiverse_browser_hint_confirmed" }
    }

    var hint: String {
        switch self {
        case .thingiverse:
            // The same rules as on Printables; the site's name is the same in every language.
            return BrowserSite.printables.hint.replacingOccurrences(of: "Printables", with: "Thingiverse")
        case .space:
            return lz(en: "Tap \"Download 3MF\" on a model: the project opens right here in PaxxMaker and is sliced with your loaded filaments. Projects made for another printer are switched to the U1. Snapmaker asks you to sign in for downloads.",
                      de: "Tippe bei einem Modell auf „Download 3MF“: Das Projekt öffnet sich direkt in PaxxMaker und wird mit deinen geladenen Filamenten gesliced. Projekte für einen anderen Drucker werden auf den U1 umgestellt. Snapmaker verlangt für Downloads eine Anmeldung.",
                      fr: "Touche « Download 3MF » sur un modèle : le projet s'ouvre directement dans PaxxMaker et est découpé avec tes filaments chargés. Les projets faits pour une autre imprimante sont adaptés à la U1. Snapmaker demande une connexion pour les téléchargements.",
                      es: "Toca «Download 3MF» en un modelo: el proyecto se abre directamente en PaxxMaker y se lamina con tus filamentos cargados. Los proyectos hechos para otra impresora se adaptan a la U1. Snapmaker pide iniciar sesión para descargar.",
                      pt: "Toque em “Download 3MF” num modelo: o projeto abre direto no PaxxMaker e é fatiado com os filamentos carregados. Projetos feitos para outra impressora são adaptados à U1. A Snapmaker pede login para downloads.",
                      it: "Tocca «Download 3MF» su un modello: il progetto si apre direttamente in PaxxMaker e viene elaborato con i filamenti caricati. I progetti fatti per un'altra stampante vengono adattati alla U1. Snapmaker richiede l'accesso per i download.",
                      zh: "在模型页点按“Download 3MF”：项目会直接在 PaxxMaker 中打开，并用已装的耗材切片。为其他打印机制作的项目会改为 U1。Snapmaker 下载需要登录。",
                      tr: "Bir modelde \"Download 3MF\"ye dokun: proje doğrudan PaxxMaker'da açılır ve yüklü filamentlerinle dilimlenir. Başka bir yazıcı için yapılmış projeler U1'e geçirilir. Snapmaker indirmeler için oturum açmanı ister.",
                      ru: "Нажмите \"Download 3MF\" у модели: проект откроется прямо в PaxxMaker и будет нарезан с вашими заправленными филаментами. Проекты для другого принтера переводятся на U1. Для загрузки Snapmaker просит войти в аккаунт.",
                      pl: "Stuknij \"Download 3MF\" przy modelu: projekt otworzy się bezpośrednio w PaxxMaker i zostanie pocięty z załadowanymi filamentami. Projekty dla innej drukarki są przestawiane na U1. Snapmaker wymaga logowania do pobierania.")
        case .printables:
            return lz(en: "Open a model, tap \"Download\" and pick a single file. STL goes straight onto the print plate, and so does a 3MF that only holds the model. 3MF projects from OrcaSlicer or Bambu Studio are sliced as projects with a Snapmaker U1. PrusaSlicer projects land on the plate as shapes — their painting is not taken over, so check the colours. ZIP archives are not taken. Next time Printables opens on the same page.",
                      de: "Öffne ein Modell, tippe auf „Download“ und wähle eine einzelne Datei. STL landet direkt auf der Druckplatte, ebenso ein 3MF, das nur das Modell enthält. 3MF-Projekte aus OrcaSlicer oder Bambu Studio werden mit einem Snapmaker U1 als Projekt gesliced. PrusaSlicer-Projekte kommen als Form auf die Platte — ihre Bemalung wird nicht übernommen, also die Farben prüfen. ZIP-Archive werden nicht übernommen. Beim nächsten Öffnen startet Printables auf derselben Seite.",
                      fr: "Ouvre un modèle, touche « Download » et choisis un seul fichier. Un STL va directement sur le plateau, tout comme un 3MF qui ne contient que le modèle. Les projets 3MF d'OrcaSlicer ou Bambu Studio sont découpés comme projets avec une Snapmaker U1. Les projets PrusaSlicer arrivent sur le plateau comme formes — leur peinture n'est pas reprise, vérifie donc les couleurs. Les archives ZIP ne sont pas prises. À la prochaine ouverture, Printables revient sur la même page.",
                      es: "Abre un modelo, toca «Download» y elige un solo archivo. Un STL va directo a la placa, igual que un 3MF que solo contiene el modelo. Los proyectos 3MF de OrcaSlicer o Bambu Studio se laminan como proyecto con una Snapmaker U1. Los proyectos de PrusaSlicer llegan a la placa como formas: su pintura no se transfiere, así que revisa los colores. Los archivos ZIP no se toman. La próxima vez Printables se abre en la misma página.",
                      pt: "Abra um modelo, toque em “Download” e escolha um único arquivo. STL vai direto para a mesa, assim como um 3MF que só contém o modelo. Projetos 3MF do OrcaSlicer ou Bambu Studio são fatiados como projeto com uma Snapmaker U1. Projetos do PrusaSlicer chegam à mesa como formas — a pintura não é transferida, então confira as cores. Arquivos ZIP não são aceitos. Na próxima vez o Printables abre na mesma página.",
                      it: "Apri un modello, tocca «Download» e scegli un singolo file. Un STL va direttamente sul piano, come un 3MF che contiene solo il modello. I progetti 3MF di OrcaSlicer o Bambu Studio vengono elaborati come progetto con una Snapmaker U1. I progetti PrusaSlicer arrivano sul piano come forme — la pittura non viene ripresa, quindi controlla i colori. Gli archivi ZIP non vengono presi. La volta successiva Printables si riapre sulla stessa pagina.",
                      zh: "打开模型，点按“Download”并选择单个文件。STL 会直接放到打印板上，只含模型的 3MF 也一样。来自 OrcaSlicer 或 Bambu Studio 的 3MF 项目在 Snapmaker U1 上按项目切片。PrusaSlicer 项目会作为形状放到打印板上——其上色不会保留，请检查颜色。不接收 ZIP 压缩包。下次打开 Printables 会回到同一页面。",
                      tr: "Bir model aç, \"Download\"a dokun ve tek bir dosya seç. STL doğrudan baskı tablasına gider, yalnızca modeli içeren bir 3MF de öyle. OrcaSlicer veya Bambu Studio'dan 3MF projeleri Snapmaker U1 ile proje olarak dilimlenir. PrusaSlicer projeleri tablaya şekil olarak gelir — boyamaları aktarılmaz, bu yüzden renkleri kontrol et. ZIP arşivleri alınmaz. Bir sonraki açılışta Printables aynı sayfada açılır.",
                      ru: "Откройте модель, нажмите \"Download\" и выберите один файл. STL сразу попадает на стол, как и 3MF, содержащий только модель. Проекты 3MF из OrcaSlicer или Bambu Studio нарезаются как проект при Snapmaker U1. Проекты PrusaSlicer попадают на стол как формы — их раскраска не переносится, поэтому проверьте цвета. ZIP-архивы не принимаются. В следующий раз Printables откроется на той же странице.",
                      pl: "Otwórz model, stuknij \"Download\" i wybierz jeden plik. STL trafia od razu na stół, podobnie jak 3MF zawierający tylko model. Projekty 3MF z OrcaSlicer lub Bambu Studio są cięte jako projekt ze Snapmaker U1. Projekty PrusaSlicer trafiają na stół jako kształty — ich malowanie nie jest przenoszone, więc sprawdź kolory. Archiwa ZIP nie są przyjmowane. Przy następnym otwarciu Printables wróci na tę samą stronę.")
        }
    }

    func wrongFile(_ name: String, accepted: Set<String>) -> String {
        switch self {
        case .space:
            return lz(en: "\(name) is not a file PaxxMaker can open here. Choose \"Download 3MF\" on the model's page.",
                      de: "\(name) kann PaxxMaker hier nicht öffnen. Wähle auf der Modellseite „Download 3MF“.",
                      fr: "PaxxMaker ne peut pas ouvrir \(name) ici. Choisis « Download 3MF » sur la page du modèle.",
                      es: "PaxxMaker no puede abrir \(name) aquí. Elige «Download 3MF» en la página del modelo.",
                      pt: "O PaxxMaker não consegue abrir \(name) aqui. Escolha “Download 3MF” na página do modelo.",
                      it: "PaxxMaker non può aprire \(name) qui. Scegli «Download 3MF» nella pagina del modello.",
                      zh: "PaxxMaker 无法在此打开 \(name)。请在模型页面选择“Download 3MF”。", tr: "\(name), PaxxMaker'ın burada açabileceği bir dosya değil. Modelin sayfasında \"Download 3MF\"yi seç.", ru: "\(name) — это не тот файл, который PaxxMaker может здесь открыть. Выберите \"Download 3MF\" на странице модели.", pl: "\(name) to nie plik, który PaxxMaker może tu otworzyć. Wybierz \"Download 3MF\" na stronie modelu.")
        case .printables, .thingiverse:
            if accepted.contains("3mf") {
                return lz(en: "\(name) cannot be opened here — only single STL files and 3MF projects. On the model's page, open \"Download\" and pick one file.",
                          de: "\(name) kann hier nicht geöffnet werden — nur einzelne STL-Dateien und 3MF-Projekte. Öffne auf der Modellseite „Download“ und wähle eine Datei.",
                          fr: "\(name) ne peut pas être ouvert ici — seulement des fichiers STL individuels et des projets 3MF. Sur la page du modèle, ouvre « Download » et choisis un fichier.",
                          es: "\(name) no se puede abrir aquí: solo archivos STL individuales y proyectos 3MF. En la página del modelo, abre «Download» y elige un archivo.",
                          pt: "\(name) não pode ser aberto aqui — só arquivos STL individuais e projetos 3MF. Na página do modelo, abra “Download” e escolha um arquivo.",
                          it: "\(name) non si può aprire qui — solo singoli file STL e progetti 3MF. Nella pagina del modello apri «Download» e scegli un file.",
                          zh: "此处无法打开 \(name)——仅支持单个 STL 文件和 3MF 项目。请在模型页面打开“Download”并选择一个文件。",
                          tr: "\(name) burada açılamaz — yalnızca tek STL dosyaları ve 3MF projeleri. Modelin sayfasında \"Download\"ı aç ve bir dosya seç.",
                          ru: "\(name) здесь не открыть — только отдельные STL-файлы и проекты 3MF. На странице модели откройте \"Download\" и выберите один файл.",
                          pl: "\(name) nie można tu otworzyć — tylko pojedyncze pliki STL i projekty 3MF. Na stronie modelu otwórz \"Download\" i wybierz jeden plik.")
            }
            return lz(en: "\(name) is not an STL file. Here only single STL files go onto the plate — 3MF projects open from the slicer's start page with a Snapmaker U1.",
                      de: "\(name) ist keine STL-Datei. Hier kommen nur einzelne STL-Dateien auf die Platte — 3MF-Projekte öffnen sich über die Slicer-Startseite mit einem Snapmaker U1.",
                      fr: "\(name) n'est pas un fichier STL. Ici, seuls des fichiers STL individuels vont sur le plateau — les projets 3MF s'ouvrent depuis la page d'accueil du slicer avec une Snapmaker U1.",
                      es: "\(name) no es un archivo STL. Aquí solo van a la placa archivos STL individuales; los proyectos 3MF se abren desde la página inicial del slicer con una Snapmaker U1.",
                      pt: "\(name) não é um arquivo STL. Aqui só arquivos STL individuais vão para a mesa — projetos 3MF abrem pela página inicial do slicer com uma Snapmaker U1.",
                      it: "\(name) non è un file STL. Qui vanno sul piano solo singoli file STL — i progetti 3MF si aprono dalla pagina iniziale dello slicer con una Snapmaker U1.",
                      zh: "\(name) 不是 STL 文件。此处只能将单个 STL 文件放到打印板上——3MF 项目需在切片首页配合 Snapmaker U1 打开。",
                      tr: "\(name) bir STL dosyası değil. Burada tablaya yalnızca tek STL dosyaları gelir — 3MF projeleri, Snapmaker U1 ile dilimleyici başlangıç sayfasından açılır.",
                      ru: "\(name) — не STL-файл. Здесь на стол попадают только отдельные STL-файлы — проекты 3MF открываются со стартовой страницы слайсера при Snapmaker U1.",
                      pl: "\(name) nie jest plikiem STL. Tutaj na stół trafiają tylko pojedyncze pliki STL — projekty 3MF otwierają się ze strony startowej slicera ze Snapmaker U1.")
        }
    }
}

struct SpaceBrowserView: View {
    var site: BrowserSite = .space
    /// A downloaded file the slicer can open (in the temporary folder).
    var onFile: (URL) -> Void
    @Environment(\.dismiss) private var dismiss
    @AppStorage("app_language") private var appLanguage: String = "en"
    @StateObject private var model: SpaceBrowserModel
    /// The hint is read once and confirmed — then it stays away.
    @AppStorage private var hintConfirmed: Bool

    /// accept: what this visit takes (nil = all the site offers).
    init(site: BrowserSite = .space, accept: Set<String>? = nil, onFile: @escaping (URL) -> Void) {
        self.site = site
        self.onFile = onFile
        let m = SpaceBrowserModel.forSite(site)
        m.accepted = accept.map { $0.intersection(site.wanted) } ?? site.wanted
        _model = StateObject(wrappedValue: m)
        _hintConfirmed = AppStorage(wrappedValue: false, site.hintKey)
    }

    var body: some View {
        // As in Safari: the page fills the screen, no title bar. Below it a
        // floating bar that shrinks to the address while scrolling down and
        // comes back when scrolling up (or on a tap). The web view ends above
        // that bar, so the site's own bottom bar ("Download 3MF") stays free.
        SpaceWebView(model: model)
            .ignoresSafeArea(edges: .top)
            .safeAreaInset(edge: .top, spacing: 0) {
                // The status bar sits on the page's own colour, not on black.
                Color.clear.frame(height: 0)
                    .background { model.pageColour.opacity(0.94).ignoresSafeArea(edges: .top) }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) { chrome }
            .background(model.pageColour.ignoresSafeArea())
            .animation(.snappy(duration: 0.25), value: model.barsCollapsed)
            // Status bar text readable on the page (light page → dark text).
            .preferredColorScheme(model.pageIsDark ? .dark : .light)
            .onChange(of: model.finished) { _, url in
                guard let url else { return }
                model.finished = nil
                onFile(url)
                dismiss()
            }
            .sheet(isPresented: Binding(get: { model.popup != nil }, set: { if !$0 { model.popup = nil } })) {
                if let w = model.popup {
                    NavigationStack {
                        PopupWebView(webView: w)
                            .ignoresSafeArea(edges: .bottom)
                            .navigationTitle(w.url?.host ?? "")
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbar {
                                ToolbarItem(placement: .cancellationAction) {
                                    Button(lz(en: "Close", de: "Schließen", fr: "Fermer", es: "Cerrar", pt: "Fechar", it: "Chiudi", zh: "关闭", tr: "Kapat", ru: "Закрыть", pl: "Zamknij")) { model.popup = nil }
                                }
                            }
                    }
                }
            }
            .alert(lz(en: "Download", de: "Download", fr: "Téléchargement", es: "Descarga", pt: "Download", it: "Download", zh: "下载", tr: "İndir", ru: "Загрузка", pl: "Pobieranie"),
                   isPresented: Binding(get: { model.message != nil }, set: { if !$0 { model.message = nil } })) {
                Button("OK", role: .cancel) {}
            } message: { Text(model.message ?? "") }
    }

    private var siteName: String {
        model.host.isEmpty || model.host == site.homeHost ? site.name : model.host
    }

    /// The hint or download card, then the bar.
    private var chrome: some View {
        VStack(spacing: 8) {
            footer
            if model.barsCollapsed {
                Button { model.barsCollapsed = false } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "lock.fill").font(.system(size: 9))
                        Text(siteName).font(.caption.weight(.medium))
                    }
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 14).padding(.vertical, 5)
                    .modifier(BarGlass(interactive: true))
                }
                .buttonStyle(.plain)
                .accessibilityHint(lz(en: "Shows the browser controls", de: "Zeigt die Browser-Tasten", fr: "Affiche les commandes", es: "Muestra los controles", pt: "Mostra os controles", it: "Mostra i comandi", zh: "显示浏览器按钮", tr: "Tarayıcı kontrollerini gösterir", ru: "Показывает элементы управления браузера", pl: "Pokazuje przyciski przeglądarki"))
                .transition(.opacity.combined(with: .scale(scale: 0.8, anchor: .bottom)))
            } else {
                bar.transition(.opacity.combined(with: .scale(scale: 0.9, anchor: .bottom)))
            }
        }
        .padding(.horizontal, 12)
        .padding(.top, 6)
        .padding(.bottom, model.barsCollapsed ? 0 : 4)
    }

    private var bar: some View {
        HStack(spacing: 4) {
            Button { dismiss() } label: { Image(systemName: "xmark").frame(width: 40, height: 40) }
                .accessibilityLabel(lz(en: "Close", de: "Schließen", fr: "Fermer", es: "Cerrar", pt: "Fechar", it: "Chiudi", zh: "关闭", tr: "Kapat", ru: "Закрыть", pl: "Zamknij"))
            Button { model.webView.goBack() } label: { Image(systemName: "chevron.backward").frame(width: 40, height: 40) }
                .disabled(!model.canGoBack)
            Button { model.webView.goForward() } label: { Image(systemName: "chevron.forward").frame(width: 40, height: 40) }
                .disabled(!model.canGoForward)
            HStack(spacing: 4) {
                Image(systemName: "lock.fill").font(.system(size: 10)).foregroundStyle(.secondary)
                Text(siteName).font(.subheadline.weight(.medium)).lineLimit(1).truncationMode(.middle)
            }
            .frame(maxWidth: .infinity)
            Button { model.loading ? model.webView.stopLoading() : model.reload() } label: {
                Image(systemName: model.loading ? "xmark.circle" : "arrow.clockwise").frame(width: 40, height: 40)
            }
        }
        .font(.system(size: 17, weight: .medium))
        .padding(.horizontal, 6)
        .frame(maxWidth: 560)
        .modifier(BarGlass(interactive: false))
        // Loading: a thin line along the bar's lower edge, as in Safari.
        .overlay(alignment: .bottom) {
            if model.loading {
                ProgressView(value: model.progress).progressViewStyle(.linear)
                    .scaleEffect(x: 1, y: 0.6).padding(.horizontal, 22).offset(y: -1)
            }
        }
    }

    /// The hint what to do here — or the download in progress.
    @ViewBuilder private var footer: some View {
        Group {
            if let name = model.downloading {
                VStack(alignment: .leading, spacing: 6) {
                    Text(lz(en: "Loading \(name)…", de: "\(name) wird geladen…", fr: "Chargement de \(name)…", es: "Cargando \(name)…", pt: "Carregando \(name)…", it: "Caricamento di \(name)…", zh: "正在下载 \(name)…", tr: "\(name) yükleniyor…", ru: "Загрузка \(name)…", pl: "Wczytywanie \(name)…"))
                        .font(.footnote.weight(.semibold)).lineLimit(1)
                    ProgressView(value: model.downloadProgress)
                }
            } else if !hintConfirmed {
                VStack(alignment: .leading, spacing: 10) {
                    HStack(alignment: .top, spacing: 10) {
                        Image(systemName: "arrow.down.circle.fill").foregroundStyle(.blue)
                        Text(site.hint)
                            .font(.footnote)
                    }
                    Button { withAnimation { hintConfirmed = true } } label: {
                        Text(lz(en: "Got it", de: "Verstanden", fr: "Compris", es: "Entendido", pt: "Entendi", it: "Ho capito", zh: "知道了", tr: "Anladım", ru: "Понятно", pl: "Rozumiem"))
                            .font(.footnote.weight(.semibold)).frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent).controlSize(.small)
                }
            }
        }
        .padding(12)
        .frame(maxWidth: 560)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .opacity(model.downloading != nil || !hintConfirmed ? 1 : 0)
        .frame(height: model.downloading != nil || !hintConfirmed ? nil : 0)
    }
}

/// Liquid glass from iOS 26, frosted material before.
private struct BarGlass: ViewModifier {
    var interactive: Bool
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(interactive ? .regular.interactive() : .regular, in: .capsule)
        } else {
            content.background(.regularMaterial, in: Capsule())
        }
    }
}

private struct PopupWebView: UIViewRepresentable {
    let webView: WKWebView
    func makeUIView(context: Context) -> WKWebView { webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
}

private struct SpaceWebView: UIViewRepresentable {
    let model: SpaceBrowserModel
    func makeUIView(context: Context) -> WKWebView { model.webView }
    func updateUIView(_ view: WKWebView, context: Context) {}
}

/// The web view and what happens in it: page state for the toolbar, and
/// every way a site can start a download.
final class SpaceBrowserModel: NSObject, ObservableObject, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate, WKScriptMessageHandler {
    let webView: WKWebView
    @Published var canGoBack = false
    @Published var canGoForward = false
    @Published var loading = false
    @Published var progress = 0.0
    @Published var host = ""
    /// Name of the file being downloaded.
    @Published var downloading: String? = nil
    @Published var downloadProgress = 0.0
    /// A finished download the slicer can open.
    @Published var finished: URL? = nil
    @Published var message: String? = nil
    /// Scrolled down: the bar is just the address.
    @Published var barsCollapsed = false
    /// The page's background colour, for the status bar and around the bar.
    @Published var pageColour = Color(.systemBackground)
    @Published var pageIsDark = false
    /// A sign-in window the page opened (see createWebViewWith).
    @Published var popup: WKWebView? = nil
    private var lastY: CGFloat = 0

    let site: BrowserSite
    /// What this visit hands to the slicer.
    var accepted: Set<String> = []
    private var watchers: [NSKeyValueObservation] = []
    private var progressWatch: NSKeyValueObservation? = nil
    private var target: URL? = nil

    /// Printables stays alive while the app runs: opened again, it is on the
    /// same page (with its history), so the next part of a model is one tap
    /// away. Snapmaker Space starts fresh each time, as before.
    @MainActor private static var kept: [BrowserSite: SpaceBrowserModel] = [:]
    @MainActor static func forSite(_ site: BrowserSite) -> SpaceBrowserModel {
        guard site != .space else { return SpaceBrowserModel(site: site) }
        if let m = kept[site] { m.downloading = nil; m.finished = nil; m.message = nil; return m }
        let m = SpaceBrowserModel(site: site); kept[site] = m; return m
    }

    init(site: BrowserSite = .space) {
        self.site = site
        self.accepted = site.wanted
        let cfg = WKWebViewConfiguration()
        cfg.websiteDataStore = .default()          // the sign-in is kept, as in a browser
        // Videos (Thingiverse's ads above all) play in the page and only on a
        // tap — on the iPhone they otherwise took over the whole screen.
        cfg.allowsInlineMediaPlayback = true
        cfg.mediaTypesRequiringUserActionForPlayback = .all
        cfg.userContentController.addUserScript(WKUserScript(source: Self.blobScript, injectionTime: .atDocumentStart, forMainFrameOnly: false))
        let relay = MessageRelay()
        cfg.userContentController.add(relay, name: "paxxDownload")
        webView = WKWebView(frame: .zero, configuration: cfg)
        super.init()
        relay.target = self
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        watchers = [
            webView.observe(\.canGoBack, options: [.initial, .new]) { [weak self] v, _ in self?.onMain { $0.canGoBack = v.canGoBack } },
            webView.observe(\.canGoForward, options: [.initial, .new]) { [weak self] v, _ in self?.onMain { $0.canGoForward = v.canGoForward } },
            webView.observe(\.isLoading, options: [.initial, .new]) { [weak self] v, _ in self?.onMain { $0.loading = v.isLoading } },
            webView.observe(\.estimatedProgress, options: [.new]) { [weak self] v, _ in self?.onMain { $0.progress = v.estimatedProgress } },
            webView.observe(\.url, options: [.initial, .new]) { [weak self] v, _ in self?.onMain { $0.host = v.url?.host ?? ""; $0.barsCollapsed = false } },
            webView.observe(\.underPageBackgroundColor, options: [.new]) { [weak self] v, _ in self?.onMain { $0.takeColour(v) } },
            webView.scrollView.observe(\.contentOffset, options: [.new]) { [weak self] sv, _ in self?.scrolled(sv) },
        ]
        webView.load(URLRequest(url: startURL))
    }

    /// Development builds can open a test page instead (`debug_space_url`).
    private var startURL: URL {
        #if DEBUG
        if site == .space, let s = UserDefaults.standard.string(forKey: "debug_space_url"), let u = URL(string: s) { return u }
        #endif
        return site.start
    }

    private func onMain(_ change: @escaping (SpaceBrowserModel) -> Void) {
        DispatchQueue.main.async { [weak self] in if let self { change(self) } }
    }

    /// Down by the finger: the bar shrinks. Up, at the top or at the end: it is back.
    private func scrolled(_ sv: UIScrollView) {
        let y = sv.contentOffset.y + sv.adjustedContentInset.top
        let d = y - lastY
        lastY = y
        guard sv.isTracking || sv.isDecelerating else { return }
        let atEnd = sv.contentOffset.y + sv.bounds.height >= sv.contentSize.height + sv.adjustedContentInset.bottom - 24
        var collapse = barsCollapsed
        if y < 30 || atEnd { collapse = false }
        else if d > 6 { collapse = true }
        else if d < -8 { collapse = false }
        if collapse != barsCollapsed { barsCollapsed = collapse }
    }

    private func takeColour(_ v: WKWebView) {
        // The page's background, not its theme colour: Space's theme colour is
        // its blue, which would turn the status bar and the bar's surroundings blue.
        let ui = v.underPageBackgroundColor ?? .systemBackground
        var r: CGFloat = 1, g: CGFloat = 1, b: CGFloat = 1, a: CGFloat = 1
        ui.resolvedColor(with: v.traitCollection).getRed(&r, green: &g, blue: &b, alpha: &a)
        pageColour = Color(ui)
        pageIsDark = (0.299 * r + 0.587 * g + 0.114 * b) < 0.5
    }

    func reload() {
        if webView.url == nil { webView.load(URLRequest(url: startURL)) } else { webView.reload() }
    }

    // MARK: navigation

    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction, preferences: WKWebpagePreferences,
                 decisionHandler: @escaping (WKNavigationActionPolicy, WKWebpagePreferences) -> Void) {
        if action.shouldPerformDownload { decisionHandler(.download, preferences); return }
        if let url = action.request.url, let scheme = url.scheme?.lowercased(),
           !["http", "https", "about", "blob", "data"].contains(scheme) {
            // "Open in Snapmaker Orca" and the like: a link for a desktop
            // program, carrying the file's address. The file is what we want.
            decisionHandler(.cancel, preferences)
            if let file = Self.fileAddress(in: url, wanted: site.wanted) { webView.startDownload(using: URLRequest(url: file)) { [weak self] d in d.delegate = self } }
            return
        }
        decisionHandler(.allow, preferences)
    }

    /// The web address of a model file inside a desktop program's link
    /// (`…://open?file=https%3A%2F%2F…%2Fmodel.3mf`).
    static func fileAddress(in link: URL, wanted: Set<String> = SpaceSite.wanted) -> URL? {
        var candidates: [String] = []
        if let items = URLComponents(url: link, resolvingAgainstBaseURL: false)?.queryItems {
            candidates += items.compactMap(\.value)
        }
        let whole = link.absoluteString.removingPercentEncoding ?? link.absoluteString
        if let r = whole.range(of: "https://", options: .backwards) ?? whole.range(of: "http://", options: .backwards) { candidates.append(String(whole[r.lowerBound...])) }
        for c in candidates {
            guard let u = URL(string: c) ?? URL(string: c.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""),
                  Self.allowed(u), wanted.contains(u.pathExtension.lowercased()) else { continue }
            return u
        }
        return nil
    }

    private static func allowed(_ u: URL) -> Bool {
        #if DEBUG
        if u.scheme?.lowercased() == "http", u.host == "127.0.0.1" { return true }
        #endif
        return u.scheme?.lowercased() == "https"
    }

    func webView(_ webView: WKWebView, decidePolicyFor response: WKNavigationResponse,
                 decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void) {
        let http = response.response as? HTTPURLResponse
        let disposition = (http?.value(forHTTPHeaderField: "Content-Disposition") ?? "").lowercased()
        let ext = (response.response.suggestedFilename.map { ($0 as NSString).pathExtension } ?? response.response.url?.pathExtension ?? "").lowercased()
        if disposition.contains("attachment") || site.wanted.contains(ext) || !response.canShowMIMEType {
            decisionHandler(.download)
        } else {
            decisionHandler(.allow)
        }
    }

    func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) { download.delegate = self }
    func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) { download.delegate = self }

    /// A link that wants a new window opens in this one — except a sign-in
    /// window (Apple, Google, …): that one needs a real window of its own,
    /// because it reports back to the page that opened it and then closes.
    /// Loaded in place, "Sign in with Apple" lost its way back.
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        let host = action.request.url?.host?.lowercased() ?? ""
        let scripted = windowFeatures.width != nil || windowFeatures.height != nil
        if Self.isSignInHost(host) || scripted || host.isEmpty {
            let w = WKWebView(frame: .zero, configuration: configuration)
            w.navigationDelegate = self
            w.uiDelegate = self
            onMain { $0.popup = w }
            return w
        }
        if action.targetFrame == nil { webView.load(action.request) }
        return nil
    }

    /// The sign-in window closed itself (window.close()).
    func webViewDidClose(_ webView: WKWebView) {
        onMain { if $0.popup === webView { $0.popup = nil } }
    }

    static func isSignInHost(_ host: String) -> Bool {
        let hosts = ["appleid.apple.com", "idmsa.apple.com", "accounts.google.com", "www.facebook.com", "m.facebook.com",
                     "login.microsoftonline.com", "github.com", "discord.com", "x.com", "api.twitter.com"]
        return hosts.contains { host == $0 || host.hasSuffix("." + $0) }
    }

    // MARK: downloads made by the page itself

    /// Many sites fetch the file in a script and "click" a link to the data
    /// they hold in memory (blob:). The web view never reports that as a
    /// download — so the page hands the data over itself.
    private static let blobScript = """
    (function () {
      if (window.__paxxDownload) { return; }
      window.__paxxDownload = true;
      function send(a) {
        var href = a && a.href ? String(a.href) : '';
        if (!/^(blob:|data:)/.test(href)) { return false; }
        var name = a.download || 'model.3mf';
        fetch(href).then(function (r) { return r.blob(); }).then(function (b) {
          var fr = new FileReader();
          fr.onload = function () {
            var s = String(fr.result), i = s.indexOf(',');
            window.webkit.messageHandlers.paxxDownload.postMessage({ name: name, data: i < 0 ? '' : s.slice(i + 1) });
          };
          fr.readAsDataURL(b);
        });
        return true;
      }
      var click = HTMLAnchorElement.prototype.click;
      HTMLAnchorElement.prototype.click = function () { if (send(this)) { return; } return click.apply(this, arguments); };
      var dispatch = HTMLAnchorElement.prototype.dispatchEvent;
      HTMLAnchorElement.prototype.dispatchEvent = function (e) {
        if (e && e.type === 'click' && send(this)) { return true; }
        return dispatch.apply(this, arguments);
      };
      document.addEventListener('click', function (e) {
        var a = e.target && e.target.closest ? e.target.closest('a[href]') : null;
        if (a && send(a)) { e.preventDefault(); e.stopPropagation(); }
      }, true);
    })();
    """

    /// The web view keeps its message handler alive — this one does not keep the model.
    private final class MessageRelay: NSObject, WKScriptMessageHandler {
        weak var target: SpaceBrowserModel?
        func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
            target?.userContentController(c, didReceive: message)
        }
    }

    func userContentController(_ c: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "paxxDownload", let body = message.body as? [String: Any],
              let b64 = body["data"] as? String, let data = Data(base64Encoded: b64), !data.isEmpty else { return }
        var name = (body["name"] as? String ?? "").replacingOccurrences(of: "/", with: "_")
        if name.isEmpty { name = "model.3mf" }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("space-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        guard (try? data.write(to: url)) != nil else { return }
        deliver(url)
    }

    // MARK: download

    func download(_ download: WKDownload, decideDestinationUsing response: URLResponse, suggestedFilename: String,
                  completionHandler: @escaping (URL?) -> Void) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("space-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = suggestedFilename.isEmpty ? "model.3mf" : suggestedFilename
        let url = dir.appendingPathComponent(name)
        target = url
        onMain { $0.downloading = name; $0.downloadProgress = 0 }
        progressWatch = download.progress.observe(\.fractionCompleted, options: [.new]) { [weak self] p, _ in
            self?.onMain { $0.downloadProgress = p.fractionCompleted }
        }
        completionHandler(url)
    }

    func downloadDidFinish(_ download: WKDownload) {
        progressWatch = nil
        guard let url = target else { return }
        target = nil
        deliver(url)
    }

    /// A file that arrived: to the slicer when it can open it.
    private func deliver(_ file: URL) {
        var url = file
        var ext = url.pathExtension.lowercased()
        // A file without a proper name: a zip archive here is a 3MF (Space only —
        // on Printables a zip is the "all files" archive, which is not taken).
        if site == .space, !site.wanted.contains(ext), let h = try? FileHandle(forReadingFrom: url) {
            let head = h.readData(ofLength: 2); try? h.close()
            if head == Data([0x50, 0x4B]), ext != "zip" {
                let renamed = url.deletingPathExtension().appendingPathExtension("3mf")
                if (try? FileManager.default.moveItem(at: url, to: renamed)) != nil { url = renamed; ext = "3mf" }
            }
        }
        let name = url.lastPathComponent
        onMain {
            $0.downloading = nil
            if $0.accepted.contains(ext) {
                $0.finished = url
            } else {
                try? FileManager.default.removeItem(at: url)
                $0.message = $0.site.wrongFile(name, accepted: $0.accepted)
            }
        }
    }

    func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        progressWatch = nil
        target = nil
        let text = error.localizedDescription
        onMain {
            $0.downloading = nil
            $0.message = lz(en: "The download did not finish: \(text)", de: "Der Download wurde nicht fertig: \(text)", fr: "Le téléchargement n'a pas abouti : \(text)", es: "La descarga no terminó: \(text)", pt: "O download não terminou: \(text)", it: "Il download non è stato completato: \(text)", zh: "下载未完成：\(text)", tr: "İndirme tamamlanmadı: \(text)", ru: "Загрузка не завершилась: \(text)", pl: "Pobieranie nie zakończyło się: \(text)")
        }
    }
}
