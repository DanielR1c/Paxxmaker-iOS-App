import SwiftUI

// ProjectPrintView — the explanations behind "?" and "ⓘ", so the page itself stays clean.

extension ProjectPrintView {
    // MARK: help

    func helpSheet(_ topic: HelpTopic) -> some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(Array(helpTexts(topic).enumerated()), id: \.offset) { _, item in
                        HStack(alignment: .top, spacing: 12) {
                            Image(systemName: item.icon)
                                .font(.title3).foregroundStyle(Color.accentColor)
                                .frame(width: 28)
                            Text(item.text).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding()
            }
            .navigationTitle(topic == .colours
                             ? lz(en: "Colours and heads", de: "Farben und Köpfe", fr: "Couleurs et têtes", es: "Colores y cabezales", pt: "Cores e cabeças", it: "Colori e teste", zh: "颜色与喷头", tr: "Renkler ve kafalar", ru: "Цвета и головки", pl: "Kolory i głowice")
                             : lz(en: "Switched to the U1", de: "Auf den U1 umgestellt", fr: "Adapté à la U1", es: "Adaptado a la U1", pt: "Adaptado à U1", it: "Adattato alla U1", zh: "已改为 U1", tr: "U1'e geçirildi", ru: "Переведено на U1", pl: "Przestawiono na U1"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(lz(en: "Done", de: "Fertig", fr: "OK", es: "Listo", pt: "OK", it: "Fine", zh: "完成", tr: "Bitti", ru: "Готово", pl: "Gotowe")) { help = nil }
                }
            }
        }
    }

    func helpTexts(_ topic: HelpTopic) -> [(icon: String, text: String)] {
        switch topic {
        case .colours:
            var list: [(icon: String, text: String)] = [
                ("arrow.right", lz(en: "Left the colour in the project, right the head that prints it.",
                                   de: "Links die Farbe im Projekt, rechts der Kopf, der sie druckt.",
                                   fr: "À gauche la couleur du projet, à droite la tête qui l'imprime.",
                                   es: "A la izquierda el color del proyecto, a la derecha el cabezal que lo imprime.",
                                   pt: "À esquerda a cor do projeto, à direita a cabeça que a imprime.",
                                   it: "A sinistra il colore del progetto, a destra la testa che lo stampa.",
                                   zh: "左边是项目中的颜色，右边是打印它的喷头。", tr: "Solda projedeki renk, sağda onu basan kafa.", ru: "Слева — цвет в проекте, справа — головка, которая его печатает.", pl: "Po lewej kolor w projekcie, po prawej głowica, która go drukuje.")),
                ("hand.draw", lz(en: "Hold a head and drag it onto another colour to swap — or tap it to pick from a list.",
                                 de: "Halte einen Kopf gedrückt und zieh ihn auf eine andere Farbe, um zu tauschen — oder tippe ihn an und wähle aus der Liste.",
                                 fr: "Maintiens une tête et glisse-la sur une autre couleur pour échanger — ou touche-la pour choisir dans la liste.",
                                 es: "Mantén pulsado un cabezal y arrástralo sobre otro color para cambiar, o tócalo para elegir de la lista.",
                                 pt: "Segure uma cabeça e arraste-a para outra cor para trocar — ou toque nela para escolher da lista.",
                                 it: "Tieni premuta una testa e trascinala su un altro colore per scambiare — oppure toccala per scegliere dall'elenco.",
                                 zh: "按住喷头拖到其他颜色上即可交换——或点按从列表中选择。", tr: "Değiştirmek için bir kafayı basılı tut ve başka bir rengin üzerine sürükle — ya da listeden seçmek için ona dokun.", ru: "Удерживайте головку и перетащите её на другой цвет, чтобы поменять, — или нажмите на неё, чтобы выбрать из списка.", pl: "Przytrzymaj głowicę i przeciągnij ją na inny kolor, aby zamienić — albo stuknij ją, aby wybrać z listy.")),
                ("wand.and.sparkles", lz(en: "\"Assign heads by colour\" puts each colour on the head with the closest colour.",
                                         de: "„Köpfe nach Farbe zuordnen“ legt jede Farbe auf den Kopf mit der ähnlichsten Farbe.",
                                         fr: "« Associer les têtes par couleur » place chaque couleur sur la tête de couleur la plus proche.",
                                         es: "«Asignar cabezales por color» pone cada color en el cabezal con el color más parecido.",
                                         pt: "“Atribuir cabeças por cor” coloca cada cor na cabeça com a cor mais próxima.",
                                         it: "«Assegna le teste per colore» mette ogni colore sulla testa dal colore più vicino.",
                                         zh: "“按颜色分配喷头”会把每种颜色分配给颜色最接近的喷头。", tr: "\"Kafaları renge göre ata\", her rengi en yakın renkli kafaya yerleştirir.", ru: "\"Назначить головки по цвету\" ставит каждый цвет на головку с ближайшим цветом.", pl: "\"Przypisz głowice według koloru\" umieszcza każdy kolor na głowicy z najbliższym kolorem.")),
                ("slider.horizontal.3", lz(en: "The slider button on the right picks another filament profile or colour for that head.",
                                           de: "Mit dem Regler-Symbol rechts wählst du für den Kopf ein anderes Filamentprofil oder eine andere Farbe.",
                                           fr: "Le bouton à curseurs à droite choisit un autre profil de filament ou une autre couleur pour cette tête.",
                                           es: "El botón de reguladores a la derecha elige otro perfil de filamento u otro color para ese cabezal.",
                                           pt: "O botão de controles à direita escolhe outro perfil de filamento ou outra cor para essa cabeça.",
                                           it: "Il pulsante con i cursori a destra sceglie un altro profilo filamento o un altro colore per quella testa.",
                                           zh: "右侧的调节按钮可为该喷头选择其他耗材配置或颜色。", tr: "Sağdaki kaydırıcı düğmesi o kafa için başka bir filament profili veya renk seçer.", ru: "Кнопка-ползунок справа выбирает другой профиль филамента или цвет для этой головки.", pl: "Przycisk suwaka po prawej wybiera inny profil filamentu lub kolor dla tej głowicy.")),
                ("eye", lz(en: "The preview shows exactly the colours printed.",
                           de: "Die Vorschau zeigt genau die gedruckten Farben.",
                           fr: "L'aperçu montre exactement les couleurs imprimées.",
                           es: "La vista previa muestra exactamente los colores impresos.",
                           pt: "A pré-visualização mostra exatamente as cores impressas.",
                           it: "L'anteprima mostra esattamente i colori stampati.",
                           zh: "预览显示的就是实际打印的颜色。", tr: "Önizleme tam olarak basılan renkleri gösterir.", ru: "Предпросмотр показывает именно те цвета, что будут напечатаны.", pl: "Podgląd pokazuje dokładnie drukowane kolory."))]
            let hidden = slots - shown.count
            if hidden > 0 {
                list.append(("eye.slash", lz(en: hidden == 1 ? "The project carries 1 more colour that no part on this plate uses — it is not shown." : "The project carries \(hidden) more colours that no part on this plate uses — they are not shown.",
                                             de: hidden == 1 ? "Das Projekt enthält noch 1 Farbe, die auf dieser Platte kein Teil nutzt — sie wird nicht angezeigt." : "Das Projekt enthält noch \(hidden) Farben, die auf dieser Platte kein Teil nutzt — sie werden nicht angezeigt.",
                                             fr: hidden == 1 ? "Le projet contient encore 1 couleur qu'aucune pièce de ce plateau n'utilise — elle n'est pas affichée." : "Le projet contient encore \(hidden) couleurs qu'aucune pièce de ce plateau n'utilise — elles ne sont pas affichées.",
                                             es: hidden == 1 ? "El proyecto contiene 1 color más que ninguna pieza de esta placa usa; no se muestra." : "El proyecto contiene \(hidden) colores más que ninguna pieza de esta placa usa; no se muestran.",
                                             pt: hidden == 1 ? "O projeto contém mais 1 cor que nenhuma peça desta mesa usa — não é mostrada." : "O projeto contém mais \(hidden) cores que nenhuma peça desta mesa usa — não são mostradas.",
                                             it: hidden == 1 ? "Il progetto contiene ancora 1 colore che nessun pezzo di questo piatto usa — non viene mostrato." : "Il progetto contiene ancora \(hidden) colori che nessun pezzo di questo piatto usa — non vengono mostrati.",
                                             zh: "项目中还有 \(hidden) 种颜色在此打印板上没有零件使用——不予显示。",
                                             tr: "Projede bu tablada hiçbir parçanın kullanmadığı \(hidden) renk daha var — gösterilmiyor.",
                                             ru: hidden == 1 ? "В проекте есть ещё 1 цвет, который не использует ни одна деталь на этом столе, — он не показан." : "В проекте есть ещё цвета (\(hidden)), которые не использует ни одна деталь на этом столе, — они не показаны.",
                                             pl: hidden == 1 ? "Projekt zawiera jeszcze 1 kolor, którego nie używa żadna część na tej płycie — nie jest pokazany." : "Projekt zawiera jeszcze kolory (\(hidden)), których nie używa żadna część na tej płycie — nie są pokazane.")))
            }
            return list
        case .converted:
            guard let i = info else { return [] }
            // Where it came from: the printer, and the program when that says more.
            let app = (i.creator ?? "").components(separatedBy: "-").first?.replacingOccurrences(of: "_", with: " ") ?? ""
            let printerName = i.source_printer ?? ""
            let from = printerName.isEmpty || printerName.contains("U1") ? (app.isEmpty ? "?" : app) : (app.isEmpty ? printerName : "\(printerName) (\(app))")
            return [
                ("arrow.triangle.2.circlepath", lz(en: "This project comes from \(from). PaxxMaker switches it to Snapmaker Orca's U1 settings.",
                                                   de: "Dieses Projekt stammt aus \(from). PaxxMaker stellt es auf die U1-Einstellungen von Snapmaker Orca um.",
                                                   fr: "Ce projet provient de \(from). PaxxMaker l'adapte aux réglages U1 de Snapmaker Orca.",
                                                   es: "Este proyecto procede de \(from). PaxxMaker lo adapta a los ajustes U1 de Snapmaker Orca.",
                                                   pt: "Este projeto vem de \(from). O PaxxMaker adapta-o aos ajustes U1 do Snapmaker Orca.",
                                                   it: "Questo progetto proviene da \(from). PaxxMaker lo adatta alle impostazioni U1 di Snapmaker Orca.",
                                                   zh: "此项目来自 \(from)。PaxxMaker 会将其改为 Snapmaker Orca 的 U1 设置。", tr: "Bu proje \(from) kaynaklı. PaxxMaker onu Snapmaker Orca'nın U1 ayarlarına geçirir.", ru: "Этот проект из \(from). PaxxMaker переводит его на настройки U1 из Snapmaker Orca.", pl: "Ten projekt pochodzi z \(from). PaxxMaker przestawia go na ustawienia U1 ze Snapmaker Orca.")),
                ("checkmark.circle", lz(en: "Model, painting, colours, layer height and supports stay as the author set them.",
                                        de: "Modell, Bemalung, Farben, Schichthöhe und Stützen bleiben so, wie der Autor sie eingerichtet hat.",
                                        fr: "Modèle, peinture, couleurs, hauteur de couche et supports restent tels que l'auteur les a réglés.",
                                        es: "Modelo, pintura, colores, altura de capa y soportes quedan como los dejó el autor.",
                                        pt: "Modelo, pintura, cores, altura de camada e suportes ficam como o autor configurou.",
                                        it: "Modello, pittura, colori, altezza layer e supporti restano come li ha impostati l'autore.",
                                        zh: "模型、涂色、颜色、层高和支撑保持作者的设置。", tr: "Model, boyama, renkler, katman yüksekliği ve destekler yazarın ayarladığı gibi kalır.", ru: "Модель, раскраска, цвета, высота слоя и поддержки остаются такими, как их задал автор.", pl: "Model, malowanie, kolory, wysokość warstwy i podpory pozostają takie, jak ustawił autor.")),
                ("gauge.with.dots.needle.67percent", lz(en: "Speeds and the other print settings are the U1's own.",
                                                         de: "Geschwindigkeiten und die übrigen Druckeinstellungen sind die des U1.",
                                                         fr: "Les vitesses et les autres réglages sont ceux de la U1.",
                                                         es: "Las velocidades y los demás ajustes son los de la U1.",
                                                         pt: "As velocidades e os demais ajustes são os da U1.",
                                                         it: "Velocità e altre impostazioni sono quelle della U1.",
                                                         zh: "速度及其他打印设置使用 U1 自己的。", tr: "Hızlar ve diğer baskı ayarları U1'in kendi ayarlarıdır.", ru: "Скорости и прочие настройки печати — собственные настройки U1.", pl: "Prędkości i pozostałe ustawienia druku są własnymi ustawieniami U1.")),
                ("eye", lz(en: "Have a look at the preview before printing.",
                           de: "Sieh dir vor dem Druck die Vorschau an.",
                           fr: "Regarde l'aperçu avant d'imprimer.",
                           es: "Revisa la vista previa antes de imprimir.",
                           pt: "Veja a pré-visualização antes de imprimir.",
                           it: "Guarda l'anteprima prima di stampare.",
                           zh: "打印前请先查看预览。", tr: "Yazdırmadan önce önizlemeye bir göz at.", ru: "Посмотрите предпросмотр перед печатью.", pl: "Przed drukiem obejrzyj podgląd."))]
        }
    }
}
