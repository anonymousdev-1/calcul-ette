//
//  Localization_V43.swift
//  unusable_app
//
//  V4.4 (bêta) : langue de l'interface, traduite LOCALEMENT (aucune connexion).
//
//  - Le texte source de l'app est le français. Un dictionnaire embarqué (ci-dessous) donne
//    la traduction de chaque texte de l'interface, y compris les textes à trous
//    (« %@ vidéos », « reste %@ min »…) et les textes composés (« A · B »).
//  - Les composants UIKit (libellés, boutons, barres, alertes, menus, champs…) passent par
//    `Localizer.translate` au moment où l'app leur donne un texte : rien à modifier écran
//    par écran, et les titres des vidéos (inconnus du dictionnaire) restent intacts.
//  - Option séparée : traduire les titres des vidéos via Internet (Google Traduction),
//    désactivée par défaut.
//

import ObjectiveC
import UIKit

// MARK: - Langue

enum AppLanguage: String, CaseIterable {
    case system
    case french = "fr"
    case english = "en"
    case german = "de"
    case spanish = "es"
    case italian = "it"
    case portuguese = "pt"
    case dutch = "nl"
    case polish = "pl"
    case russian = "ru"
    case ukrainian = "uk"
    case turkish = "tr"
    case arabic = "ar"
    case chinese = "zh"
    case japanese = "ja"
    case korean = "ko"

    static let storageKey = "app_language_v44"

    static var stored: AppLanguage {
        get { AppLanguage(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .system }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: storageKey) }
    }

    /// Langue réellement utilisée (« Système » → langue de l'iPhone si elle est disponible, sinon anglais).
    var resolved: AppLanguage {
        guard self == .system else { return self }
        for pref in Locale.preferredLanguages {
            let p = String(pref.lowercased().prefix(2))
            if let l = AppLanguage(rawValue: p) { return l }
        }
        return .english
    }

    /// Nom affiché (toujours dans sa propre langue, comme dans Réglages iOS).
    var nativeName: String {
        switch self {
        case .system: return "Système"
        case .french: return "Français"
        case .english: return "English"
        case .german: return "Deutsch"
        case .spanish: return "Español"
        case .italian: return "Italiano"
        case .portuguese: return "Português"
        case .dutch: return "Nederlands"
        case .polish: return "Polski"
        case .russian: return "Русский"
        case .ukrainian: return "Українська"
        case .turkish: return "Türkçe"
        case .arabic: return "العربية"
        case .chinese: return "中文（简体）"
        case .japanese: return "日本語"
        case .korean: return "한국어"
        }
    }

    /// Code de langue (titres traduits, tables).
    var code: String { resolved.rawValue == "zh" ? "zh-CN" : resolved.rawValue }

    /// Langues où le pluriel français « s » s'écrit aussi en ajoutant « s ».
    var usesSuffixS: Bool { [.english, .spanish, .portuguese, .french].contains(resolved) }
}

// MARK: - Traducteur local

final class Localizer {
    static let shared = Localizer()

    private struct Template {
        let regex: NSRegularExpression
        let output: String
        let weight: Int
        /// Peu de texte fixe (« %@ vidéo%@ ») : les trous doivent être courts et chiffrés,
        /// pour ne jamais toucher un titre de vidéo qui contiendrait ce mot.
        let strict: Bool
    }

    private let lock = NSLock()
    private var loadedFor: AppLanguage?
    private var exact: [String: String] = [:]
    private var templatesByPrefix: [String: [Template]] = [:]
    private var templatesAnyStart: [Template] = []
    private let cache = NSCache<NSString, NSString>()
    private(set) var language: AppLanguage = AppLanguage.stored.resolved

    private init() {
        cache.countLimit = 4000
    }

    var isActive: Bool { language != .french }

    func reloadLanguage() {
        lock.lock()
        language = AppLanguage.stored.resolved
        cache.removeAllObjects()
        lock.unlock()
    }

    private func ensureLoaded() {
        guard loadedFor != language else { return }
        loadedFor = language
        exact = [:]
        templatesByPrefix = [:]
        templatesAnyStart = []
        guard language != .french, let table = LocalizationTables.values[language.rawValue] else { return }
        let keys = LocalizationTables.keys.components(separatedBy: "\n")
        let values = table.components(separatedBy: "\n")
        for (i, rawKey) in keys.enumerated() where i < values.count {
            let key = Self.unescape(rawKey)
            let value = Self.unescape(values[i])
            guard !key.isEmpty, !value.isEmpty, key != value else { continue }
            if key.contains("%@") {
                addTemplate(key: key, value: value)
            } else {
                exact[key] = value
            }
        }
        for k in templatesByPrefix.keys { templatesByPrefix[k]?.sort { $0.weight > $1.weight } }
        templatesAnyStart.sort { $0.weight > $1.weight }
    }

    private static func unescape(_ s: String) -> String {
        guard s.contains("\\") else { return s }
        var out = ""
        var it = s.makeIterator()
        while let c = it.next() {
            if c == "\\", let n = it.next() {
                switch n {
                case "n": out.append("\n")
                case "t": out.append("\t")
                default: out.append(n)
                }
            } else {
                out.append(c)
            }
        }
        return out
    }

    private func addTemplate(key: String, value: String) {
        let pieces = key.components(separatedBy: "%@")
        let pattern = "^" + pieces.map { NSRegularExpression.escapedPattern(for: $0) }.joined(separator: "(.*?)") + "$"
        guard let re = try? NSRegularExpression(pattern: pattern, options: [.dotMatchesLineSeparators]) else { return }
        let weight = pieces.reduce(0) { $0 + $1.count }
        let t = Template(regex: re, output: value, weight: weight, strict: weight < 10 && !key.contains(":") && !key.contains("«"))
        if let first = pieces.first, first.count >= 2 {
            templatesByPrefix[String(first.prefix(2)), default: []].append(t)
        } else {
            templatesAnyStart.append(t)
        }
    }

    /// Traduit un texte de l'interface (inchangé s'il est inconnu : titres de vidéos, noms…).
    func translate(_ s: String) -> String {
        guard isActive, !s.isEmpty else { return s }
        let key = s as NSString
        if let hit = cache.object(forKey: key) { return hit as String }
        lock.lock()
        ensureLoaded()
        let result = lookup(s, depth: 0) ?? composite(s) ?? s
        lock.unlock()
        cache.setObject(result as NSString, forKey: key)
        return result
    }

    private func lookup(_ s: String, depth: Int) -> String? {
        if let v = exact[s] { return v }
        // Espaces autour (libellés « pilule »)
        let trimmed = s.trimmingCharacters(in: .whitespaces)
        if trimmed != s, !trimmed.isEmpty, let v = exact[trimmed] {
            return s.replacingOccurrences(of: trimmed, with: v)
        }
        guard depth < 2, s.count < 600 else { return nil }
        var candidates: [Template] = []
        if s.count >= 2, let list = templatesByPrefix[String(s.prefix(2))] { candidates += list }
        candidates += templatesAnyStart
        let ns = s as NSString
        for t in candidates {
            guard let m = t.regex.firstMatch(in: s, options: [], range: NSRange(location: 0, length: ns.length)) else { continue }
            var values: [String] = []
            var acceptable = true
            for i in 1..<m.numberOfRanges {
                let r = m.range(at: i)
                let v = r.location == NSNotFound ? "" : ns.substring(with: r)
                if t.strict {
                    let short = v.count <= 16
                    let numeric = v.isEmpty || v.rangeOfCharacter(from: .decimalDigits) != nil || ["s", "e", "es"].contains(v)
                    if !(short && numeric) { acceptable = false; break }
                }
                values.append(lookup(v, depth: depth + 1) ?? v)
            }
            guard acceptable else { continue }
            // Marques de pluriel / féminin françaises (« vidéo%@ » → « s ») : gardées seulement
            // dans les langues qui forment aussi le pluriel avec « s ».
            let suffixS = language.usesSuffixS
            values = values.map { v in
                switch v {
                case "s", "es": return suffixS ? "s" : ""
                case "e": return ""
                default: return v
                }
            }
            return Self.fill(t.output, values)
        }
        return nil
    }

    /// Remplit « %@ » (dans l'ordre) et « %2$@ » (position explicite).
    private static func fill(_ format: String, _ values: [String]) -> String {
        var out = ""
        var seq = 0
        let chars = Array(format)
        var i = 0
        while i < chars.count {
            if chars[i] == "%" {
                if i + 1 < chars.count, chars[i + 1] == "@" {
                    out += seq < values.count ? values[seq] : ""
                    seq += 1
                    i += 2
                    continue
                }
                var j = i + 1
                var num = 0
                while j < chars.count, let d = chars[j].wholeNumberValue { num = num * 10 + d; j += 1 }
                if j > i + 1, j + 1 < chars.count, chars[j] == "$", chars[j + 1] == "@" {
                    out += (num >= 1 && num <= values.count) ? values[num - 1] : ""
                    i = j + 2
                    continue
                }
            }
            out.append(chars[i])
            i += 1
        }
        return out
    }

    /// « Partie A · Partie B » ou plusieurs lignes : chaque morceau est traduit séparément.
    private func composite(_ s: String) -> String? {
        for sep in ["\n", " · ", " — ", " › "] where s.contains(sep) {
            let parts = s.components(separatedBy: sep)
            var changed = false
            let out = parts.map { p -> String in
                if let v = lookup(p, depth: 0) { changed = true; return v }
                if let v = composite(p) { changed = true; return v }
                return p
            }
            if changed { return out.joined(separator: sep) }
        }
        return nil
    }

    func translate(_ s: String?) -> String? {
        guard let s = s else { return nil }
        return translate(s)
    }

    func translate(_ a: NSAttributedString?) -> NSAttributedString? {
        guard isActive, let a = a, a.length > 0 else { return a }
        let src = a.string
        let dst = translate(src)
        guard dst != src else { return a }
        // Attributs du premier caractère (les textes de l'app sont presque toujours uniformes)
        let attrs = a.attributes(at: 0, effectiveRange: nil)
        return NSAttributedString(string: dst, attributes: attrs)
    }
}

// MARK: - Branchement sur UIKit

enum LocalizationSwizzler {
    private static var installed = false

    static func installIfNeeded() {
        Localizer.shared.reloadLanguage()
        guard Localizer.shared.isActive, !installed else { return }
        installed = true

        swap(UILabel.self, #selector(setter: UILabel.text), #selector(UILabel.l10n_setText(_:)))
        swap(UILabel.self, #selector(setter: UILabel.attributedText), #selector(UILabel.l10n_setAttributedText(_:)))
        swap(UIButton.self, #selector(UIButton.setTitle(_:for:)), #selector(UIButton.l10n_setTitle(_:for:)))
        swap(UIBarButtonItem.self, #selector(setter: UIBarItem.title), #selector(UIBarItem.l10n_setTitle(_:)))
        swap(UITabBarItem.self, #selector(setter: UIBarItem.title), #selector(UIBarItem.l10n_setTitle(_:)))
        swap(UITabBar.self, #selector(UITabBar.setItems(_:animated:)), #selector(UITabBar.l10n_setItems(_:animated:)))
        swap(UINavigationItem.self, #selector(setter: UINavigationItem.title), #selector(UINavigationItem.l10n_setTitle(_:)))
        swap(UINavigationItem.self, #selector(setter: UINavigationItem.backButtonTitle), #selector(UINavigationItem.l10n_setBackButtonTitle(_:)))
        swap(UIViewController.self, #selector(setter: UIViewController.title), #selector(UIViewController.l10n_setTitle(_:)))
        swap(UITextField.self, #selector(setter: UITextField.placeholder), #selector(UITextField.l10n_setPlaceholder(_:)))
        swap(UISearchBar.self, #selector(setter: UISearchBar.placeholder), #selector(UISearchBar.l10n_setPlaceholder(_:)))
        swap(UISegmentedControl.self, #selector(UISegmentedControl.setTitle(_:forSegmentAt:)), #selector(UISegmentedControl.l10n_setTitle(_:forSegmentAt:)))
        swap(UISegmentedControl.self, #selector(UISegmentedControl.insertSegment(withTitle:at:animated:)), #selector(UISegmentedControl.l10n_insertSegment(withTitle:at:animated:)))
        swap(UISegmentedControl.self, #selector(UIView.didMoveToWindow), #selector(UISegmentedControl.l10n_didMoveToWindow))
        swap(UIAlertController.self, #selector(UIViewController.viewWillAppear(_:)), #selector(UIAlertController.l10n_viewWillAppear(_:)))

        swapClass(UIAlertAction.self, NSSelectorFromString("actionWithTitle:style:handler:"),
                  #selector(UIAlertAction.l10n_action(title:style:handler:)))
        swapClass(UIAction.self, NSSelectorFromString("actionWithTitle:image:identifier:handler:"),
                  #selector(UIAction.l10n_action(title:image:identifier:handler:)))
        swapClass(UIMenu.self, NSSelectorFromString("menuWithTitle:image:identifier:options:children:"),
                  #selector(UIMenu.l10n_menu(title:image:identifier:options:children:)))
        swapClass(UIContextualAction.self, NSSelectorFromString("contextualActionWithStyle:title:handler:"),
                  #selector(UIContextualAction.l10n_contextual(style:title:handler:)))
        installButtonConfiguration()
    }

    private static func swap(_ cls: AnyClass, _ original: Selector, _ replacement: Selector) {
        guard let a0 = class_getInstanceMethod(cls, original),
              let b0 = class_getInstanceMethod(cls, replacement) else { return }
        // Les deux méthodes peuvent être héritées : on les rattache d'abord à la classe visée
        // (sinon l'échange toucherait aussi les classes sœurs).
        class_addMethod(cls, replacement, method_getImplementation(b0), method_getTypeEncoding(b0))
        guard let b = class_getInstanceMethod(cls, replacement) else { return }
        if class_addMethod(cls, original, method_getImplementation(b), method_getTypeEncoding(a0)) {
            class_replaceMethod(cls, replacement, method_getImplementation(a0), method_getTypeEncoding(a0))
        } else if let a = class_getInstanceMethod(cls, original) {
            method_exchangeImplementations(a, b)
        }
    }

    private static func swapClass(_ cls: AnyClass, _ original: Selector, _ replacement: Selector) {
        guard let meta = object_getClass(cls),
              let a = class_getClassMethod(cls, original),
              let b = class_getClassMethod(cls, replacement) else { return }
        if class_addMethod(meta, original, method_getImplementation(b), method_getTypeEncoding(b)) {
            class_replaceMethod(meta, replacement, method_getImplementation(a), method_getTypeEncoding(a))
        } else {
            method_exchangeImplementations(a, b)
        }
    }

    /// `UIButton.Configuration` (titre / sous-titre) : remplacé via un bloc, sans dépendre du pont Swift.
    private static func installButtonConfiguration() {
        let sel = NSSelectorFromString("setConfiguration:")
        guard let m = class_getInstanceMethod(UIButton.self, sel) else { return }
        typealias Fn = @convention(c) (AnyObject, Selector, AnyObject?) -> Void
        let original = unsafeBitCast(method_getImplementation(m), to: Fn.self)
        let block: @convention(block) (AnyObject, AnyObject?) -> Void = { button, cfg in
            var value = cfg
            if Localizer.shared.isActive, let obj = cfg as? NSObject, let copy = obj.copy() as? NSObject {
                if copy.responds(to: NSSelectorFromString("title")), let t = copy.value(forKey: "title") as? String {
                    let tt = Localizer.shared.translate(t)
                    if tt != t { copy.setValue(tt, forKey: "title") }
                }
                if copy.responds(to: NSSelectorFromString("subtitle")), let t = copy.value(forKey: "subtitle") as? String {
                    let tt = Localizer.shared.translate(t)
                    if tt != t { copy.setValue(tt, forKey: "subtitle") }
                }
                value = copy
            }
            original(button, sel, value)
        }
        method_setImplementation(m, imp_implementationWithBlock(block))
    }
}

extension UILabel {
    @objc func l10n_setText(_ t: String?) { l10n_setText(Localizer.shared.translate(t)) }
    @objc func l10n_setAttributedText(_ t: NSAttributedString?) { l10n_setAttributedText(Localizer.shared.translate(t)) }
}

extension UITabBar {
    @objc func l10n_setItems(_ items: [UITabBarItem]?, animated: Bool) {
        if Localizer.shared.isActive {
            for item in items ?? [] {
                if let t = item.title { let tt = Localizer.shared.translate(t); if tt != t { item.title = tt } }
            }
        }
        l10n_setItems(items, animated: animated)
    }
}

extension UIButton {
    @objc func l10n_setTitle(_ t: String?, for state: UIControl.State) { l10n_setTitle(Localizer.shared.translate(t), for: state) }
}

extension UIBarItem {
    @objc func l10n_setTitle(_ t: String?) { l10n_setTitle(Localizer.shared.translate(t)) }
}

extension UINavigationItem {
    @objc func l10n_setTitle(_ t: String?) { l10n_setTitle(Localizer.shared.translate(t)) }
    @objc func l10n_setBackButtonTitle(_ t: String?) { l10n_setBackButtonTitle(Localizer.shared.translate(t)) }
}

extension UIViewController {
    @objc func l10n_setTitle(_ t: String?) { l10n_setTitle(Localizer.shared.translate(t)) }
}

extension UITextField {
    @objc func l10n_setPlaceholder(_ t: String?) { l10n_setPlaceholder(Localizer.shared.translate(t)) }
}

extension UISearchBar {
    @objc func l10n_setPlaceholder(_ t: String?) { l10n_setPlaceholder(Localizer.shared.translate(t)) }
}

extension UISegmentedControl {
    @objc func l10n_setTitle(_ t: String?, forSegmentAt i: Int) { l10n_setTitle(Localizer.shared.translate(t), forSegmentAt: i) }
    @objc func l10n_insertSegment(withTitle t: String?, at i: Int, animated: Bool) {
        l10n_insertSegment(withTitle: Localizer.shared.translate(t), at: i, animated: animated)
    }
    @objc func l10n_didMoveToWindow() {
        l10n_didMoveToWindow()
        guard window != nil, Localizer.shared.isActive else { return }
        for i in 0..<numberOfSegments {
            if let t = titleForSegment(at: i) {
                let tt = Localizer.shared.translate(t)
                if tt != t { setTitle(tt, forSegmentAt: i) }
            }
        }
    }
}

extension UIAlertController {
    @objc func l10n_viewWillAppear(_ animated: Bool) {
        if Localizer.shared.isActive {
            if let t = title { let tt = Localizer.shared.translate(t); if tt != t { title = tt } }
            if let m = message { let mm = Localizer.shared.translate(m); if mm != m { message = mm } }
        }
        l10n_viewWillAppear(animated)
    }
}

extension UIAlertAction {
    @objc class func l10n_action(title: String?, style: UIAlertAction.Style, handler: ((UIAlertAction) -> Void)?) -> UIAlertAction {
        l10n_action(title: Localizer.shared.translate(title), style: style, handler: handler)
    }
}

extension UIAction {
    @objc class func l10n_action(title: String, image: UIImage?, identifier: UIAction.Identifier?,
                                 handler: @escaping UIActionHandler) -> UIAction {
        l10n_action(title: Localizer.shared.translate(title), image: image, identifier: identifier, handler: handler)
    }
}

extension UIMenu {
    @objc class func l10n_menu(title: String, image: UIImage?, identifier: UIMenu.Identifier?,
                               options: UIMenu.Options, children: [UIMenuElement]) -> UIMenu {
        l10n_menu(title: Localizer.shared.translate(title), image: image, identifier: identifier, options: options, children: children)
    }
}

extension UIContextualAction {
    @objc class func l10n_contextual(style: UIContextualAction.Style, title: String?,
                                     handler: @escaping UIContextualAction.Handler) -> UIContextualAction {
        l10n_contextual(style: style, title: Localizer.shared.translate(title), handler: handler)
    }
}

// MARK: - Titres des vidéos (option, via Internet)

final class TitleTranslator {
    static let shared = TitleTranslator()
    static let enabledKey = "translate_video_titles_v44"

    static var isEnabled: Bool {
        get { UserDefaults.standard.bool(forKey: enabledKey) }
        set { UserDefaults.standard.set(newValue, forKey: enabledKey) }
    }

    private let cache = NSCache<NSString, NSString>()
    private var inFlight: [String: [(String) -> Void]] = [:]
    private let session: URLSession = {
        let c = URLSessionConfiguration.ephemeral
        c.timeoutIntervalForRequest = 8
        c.httpMaximumConnectionsPerHost = 4
        return URLSession(configuration: c)
    }()

    /// Affiche le titre (traduit si disponible), puis le remplace par la traduction dès qu'elle arrive.
    func apply(_ original: String, to label: UILabel) {
        label.text = original
        guard Self.isEnabled, !original.isEmpty else { return }
        let lang = AppLanguage.stored.code
        let key = "\(lang)|\(original)" as NSString
        if let hit = cache.object(forKey: key) {
            label.text = hit as String
            return
        }
        translate(original, to: lang) { [weak label] translated in
            guard let label = label, label.text == original else { return }
            label.text = translated
        }
    }

    private func translate(_ text: String, to lang: String, completion: @escaping (String) -> Void) {
        let id = "\(lang)|\(text)"
        if inFlight[id] != nil { inFlight[id]?.append(completion); return }
        inFlight[id] = [completion]
        var comps = URLComponents(string: "https://translate.googleapis.com/translate_a/single")!
        comps.queryItems = [
            URLQueryItem(name: "client", value: "gtx"),
            URLQueryItem(name: "sl", value: "auto"),
            URLQueryItem(name: "tl", value: lang),
            URLQueryItem(name: "dt", value: "t"),
            URLQueryItem(name: "q", value: String(text.prefix(400)))
        ]
        guard let url = comps.url else { return }
        session.dataTask(with: url) { [weak self] data, _, _ in
            var result = text
            if let data = data,
               let json = try? JSONSerialization.jsonObject(with: data) as? [Any],
               let sentences = json.first as? [Any] {
                let joined = sentences.compactMap { ($0 as? [Any])?.first as? String }.joined()
                if !joined.isEmpty { result = joined }
            }
            DispatchQueue.main.async {
                guard let self = self else { return }
                self.cache.setObject(result as NSString, forKey: id as NSString)
                let waiters = self.inFlight.removeValue(forKey: id) ?? []
                waiters.forEach { $0(result) }
            }
        }.resume()
    }
}

// MARK: - Données

enum LocalizationTables {
    /// Textes sources (français), un par ligne. Les tables ci-dessous suivent le même ordre.
    static let keys = #"""
\n%@ disponibles sur l'iPhone
  Membre  
  🏆 Primé  
 (non pris en charge)
 (recommandé)
 Touchez ✓ pour valider.
 · données réduites
 · par défaut
%@ Ko/s
%@ Mo
%@ Mo/s
%@ k vues
%@ M vues
%@ Mo
%@ Mo/s
%@ Go
%@ (tampon)
%@ abonnés
%@ affichées
%@ bloqué · glisse ↓ pour revenir à 1×
%@ bloqué · rappuie + glisse ↓ pour 1×
%@ bêta (%@)
%@ chiffres
%@ connexions
%@ en attente
%@ en cours
%@ en cours (%@)
%@ en pause
%@ enregistrement%@ · %@
%@ seront libérés.
%@ seront libérés. Action définitive.
%@ sur %@ chiffres saisis
%@ verrouillé · toucher pour annuler
%@ vidéo%@
%@ vidéo%@ dans la liste · ne touche pas aux vidéos hors ligne
%@ vidéo%@ disponible%@ sans connexion.
%@ vidéo%@ · %@ utilisés
%@ vidéos
%@ vidéos lues pendant l'enregistrement, dans l'ordre. Touchez une vidéo pour ouvrir sa fiche.
%@ vues
%@ · %@ — Compte › Mes enregistrements
%@ · délai dépassé
%@ · glisser ↓ pour verrouiller
%@ · nouvel essai dans %@ s
%@ · touchez pour mettre en pause
%@ élément%@ · %@ seront libérés.
%@ — touchez pour reprendre.
%@ — échec après %@ essais, touchez pour reprendre.
%@p · maintenir pour choisir la qualité
1 (désactivé)
1 Go (max)
1 caméra
100 % native iOS · 0 WebView
100 Mo
1× · vitesse normale
250 Mo
2× bloqué · rappuie + glisse ↓ pour 1×
2× · glisse ↓ pour bloquer
480p (Économie)
500 Mo
720p : bon compromis entre qualité et place (≈ 150–300 Mo pour 10 min).
Abonnements
Abonné à %@
Abonné ✓
Abonnés
Accueil
Accès refusé
Accès à la caméra refusé. Autorisez-le dans Réglages › calcul'ette › Appareil photo.
Activer ou couper le son
Additionner
Adresse e-mail du compte
Afficher l'aperçu
Afficher ou masquer le mot de passe
Ajout impossible
Ajout refusé par le serveur.
Ajoute l'image de la vidéo en cours dans l'enregistrement final.
Ajouter aux favoris
Ajouter à une playlist
Ajouté aux favoris
Ajouté aux vidéos enregistrées
Ajouté à « %@ »
Ajouté à « À regarder plus tard »
Alerte après le déverrouillage si le VPN est déconnecté
Alerter si le VPN se coupe
Annuler
Annuler le téléchargement
Aperçu : affiché
Aperçu : masqué
Aperçu de la caméra. Toucher pour agrandir, glisser pour déplacer.
Apparence
Après 1 minute
Après 5 minutes
Après une coupure, une erreur ou la fermeture de l'app, le téléchargement reprend là où il s'est arrêté.
Arrière
Arrêter l'enregistrement
Arrêter l'enregistrement caméra
Arrêter à la fin de la vidéo
Assemblage impossible
Astuce : maintenez le côté gauche ou droit de la vidéo pour passer en 2×, puis glissez vers le bas pour verrouiller.
Au moins %@ chiffres.
Aucun Shortie disponible pour le moment.
Aucun VPN actif
Aucun VPN externe actif (Mullvad, NordVPN, Proton…). Votre connexion n'est pas protégée.
Aucun abonnement trouvé sur votre compte.
Aucun contenu dans cette section.
Aucun enregistrement
Aucun enregistrement.
Aucun flux trouvé
Aucun profil trouvé.
Aucun résultat vidéo. Vérifiez la connexion ou changez de terme.
Aucun tunnel VPN détecté · touchez pour revérifier
Aucune connexion internet. Téléchargez des vidéos pour les regarder hors ligne.
Aucune donnée reçue
Aucune suggestion trouvée pour le moment.
Aucune tendance disponible pour le moment.
Aucune vidéo
Aucune vidéo dans cette playlist.
Aucune vidéo hors ligne
Aucune vidéo hors ligne.
Aucune vidéo lancée récemment.\nUne vidéo n'est ajoutée à l'historique que lorsque vous lancez sa lecture.
Aucune vidéo notée
Aucune vidéo notée pour cet enregistrement
Aucune vidéo trouvée pour ce profil.
Aussi dans cette vidéo · %@ compte%@
Auto (720p recommandé)
Automatique (selon la connexion)
Autoriser Face ID / Touch ID
Autorisez l'ajout de photos dans Réglages › calcul'ette › Photos.
Avancer de 1 min
Avancer de 10 s
Avant
Bandeau « Vous êtes hors ligne »
Barres rouges, « Reprendre » et « Continuer à regarder »
Bleu iOS
Bouton ou jeton d'abonnement introuvable pour ce profil.
Bouton 🎥 dans le lecteur
Cache d'images vidé.
Calcul du temps restant…
Caméra
Caméra %@ indisponible.
Caméra %@ introuvable.
Caméra arrière
Caméra avant
Caméra par défaut
Caméra pendant la lecture
Catégorie
Catégorie : %@
Catégories : %@
Ce membre est privé et n'accepte pas d'abonnements.
Cellulaire
Cet enregistrement a été fait sans vidéo identifiée.
Cet iPhone ne peut pas filmer avec les deux caméras en ce moment.
Changer de thème
Chaque vidéo MP4 est découpée en morceaux téléchargés en parallèle. Si le serveur refuse, l'app repasse seule à une connexion et réduit le nombre si le serveur sature. S'applique aux prochains téléchargements.
Chargement de la playlist…
Chargement de vos playlists…
Chargement des suggestions…
Chargement des tendances…
Chargement du profil complet…
Chargement…
Chaînes
Chiffre %@
Chiffrement des fichiers
Choisir un code
Cinq
Clair
Code actif · %@
Code actuel
Code d'accès
Code de vérification
Code incorrect. Réessayez.
Code invalide.
Comme un selfie
Compte
Compte connecté : %@\nVos vidéos enregistrées localement seront conservées.
Compte déconnecté.
Comptes
Confidentialité
Confirmer le code
Confirmez votre code actuel pour désactiver le verrouillage.
Connectez-vous avec l'adresse e-mail et le mot de passe de votre compte pour retrouver vos favoris, playlists, abonnements et historique.
Connectez-vous pour accéder à cette section.
Connectez-vous à votre compte dans l'onglet Compte pour vous abonner à %@.
Connectez-vous à votre compte pour vous abonner à %@.
Connecté
Connecté avec succès.
Connecté · %@
Connexion
Connexion en cours…
Connexion impossible à la caméra %@.
Connexion indisponible.\nVérifiez votre réseau et réessayez.
Connexion lente, le téléchargement continue…
Connexion perdue
Connexion requise
Connexions par vidéo
Conserve votre code d'accès et votre compte
Continuer
Continuer à regarder
Copier
Copier le lien
Couleur d'accentuation
Coupe le son par défaut à l'ouverture du lecteur
Créateur
Création impossible
Créer (Privée)
Créer (Publique)
Créez une playlist privée et ajoutez-y cette vidéo.
D'accord, on vous en montrera moins.
Dans cette vidéo · %@ compte%@
Dans le rendu final : %@
De nouveau en ligne
Demande confirmation avant de télécharger hors Wi-Fi
Deux
Disponible hors ligne
Disponible hors ligne ✓
Disponibles hors ligne
Disponibles hors ligne · sans VPN
Diviser
Données %@
Données mobiles
Durée %@
Durée min : %@ min
Durée minimale
Début
Début à %@
Déchiffrement de la vidéo.
Déchiffrement des deux caméras.
Déchiffrement et assemblage des deux caméras.
Décodage : %@
Déconnecté
Déjà disponible dans Compte › Vidéos hors ligne
Déjà disponible hors ligne
Démarre en 480p pour éviter les coupures
Démarre la vidéo dès l'ouverture du lecteur
Désabonné de %@
Désactivé
Désactivé : « Filmer » reste dans le menu (maintenir le centre)
Déverrouiller avec Face ID ou Touch ID
Déverrouiller l'application
Effacer la progression de lecture
Effacer la saisie
Effacer le dernier chiffre
Effet miroir (caméra avant)
En attente
En attente (lecture en cours)
En attente du réseau — reprise automatique
En attente du réseau…
En cours
En file d'attente
En pause pendant la lecture — reprise automatique
En pause · %@
Enregistrement du %@
Enregistrement en cours, %@
Enregistrement non sauvegardé
Enregistrement sauvegardé
Enregistrements supprimés.
Enregistrer
Enregistrer dans Photos
Enregistrer dans Photos ?
Enregistrer le son (micro)
Enregistré dans Photos
Entrez le code à 6 chiffres envoyé à %@.
Erreur
Erreur HTTP %@
Erreur de lecture du flux
Erreur réseau (%@)
Espace de stockage insuffisant pour filmer (moins de 500 Mo libres).
Espace de stockage insuffisant — libérez de la place puis touchez pour reprendre.
Exiger le code
Export impossible
Expression précédente
Favori
Favori impossible : %@
Favori ✓
Favoris
Fermer
Fiche
Fichier chiffré illisible
Fichier introuvable — touchez pour retélécharger.
Fichier téléchargé introuvable
Filaire
Filmer : %@
Filmer avec les deux caméras en même temps n'est pas pris en charge sur cet iPhone (iPhone XS / XR ou plus récent).
Filmer pendant la lecture
Filmer pendant la lecture — la caméra s'allume seulement maintenant
Filtres
Floute l'écran lorsque vous quittez l'application
Fluidifie le défilement des grilles
Flux vidéo indisponible.
Garder cette vitesse pour tous les Shorties
Gestes (lecteur et Shorties) : maintenez un côté de la vidéo → 2×. Sans lâcher, glissez vers le bas → 2× bloqué. Une fois bloqué, re-maintenir ne change rien ; re-maintenir puis glisser vers le bas → retour à 1×. Maintenez le centre → menu vitesse. Lecteur : double-tap à gauche/droite → −10 s / +10 s (cumulable), double-tap au centre → remplir l'écran. Shorties : glissez vers la gauche → profil du créateur.
HD : activé
HD : désactivé
HLS: aucun flux
Historique
Hors ligne
Hors ligne · aucune connexion nécessaire
Hors ligne · vos vidéos téléchargées
Huit
Identifiant de playlist invalide.
Identifiants invalides.
Image dans l'image (PiP)
Impossible d'ouvrir la caméra %@.
Impossible de charger ce profil.\nTirez vers le bas pour réessayer.
Impossible de charger les Shorties.\nVérifiez votre connexion.
Impossible de créer la playlist.
Impossible de joindre le serveur de connexion.
Impossible de récupérer le flux vidéo. %@
Inclure la vidéo regardée
Inclure la vidéo regardée : %@
Incrustation
Interrompu par iOS
Jeton de sécurité introuvable sur la page de connexion.
La caméra n'a pas pu démarrer.
La caméra s'allume seulement après ton choix.
La liste « Enregistrées » est déjà vide.
La requête d'authentification a échoué.
La vidéo en cours de lecture est ajoutée en direct à votre enregistrement (tout reste dans l'app). S'applique au prochain enregistrement.
La vidéo n'a pas pu être ajoutée.
La vidéo n'a pas pu être préparée.
La vidéo sera copiée dans la photothèque de l'iPhone : elle ne sera plus protégée par le verrouillage de calcul'ette.
La vidéo était trop courte ou la caméra a été interrompue.
Lancer les vidéos en sourdine
Le fichier de cette vidéo est introuvable.
Le fichier est découpé en morceaux téléchargés en même temps (comme Prism / IDM). Plus rapide quand le serveur limite chaque connexion.
Le fichier est introuvable.
Le mode connexion faible (Paramètres) force 480p.
Le serveur a refusé l'opération.
Le serveur a refusé le favori.
Le serveur refuse le téléchargement par morceaux
Lecture automatique
Lecture hors ligne impossible. %@
Lecture impossible
Lecture impossible. %@
Lecture vidéo
Les %@ vidéo%@ enregistrée%@ localement sur cet appareil seront retirées (vos favoris en ligne ne sont pas touchés).
Les deux
Les deux caméras
Les deux caméras : non pris en charge sur cet iPhone
Les deux codes ne correspondent pas. Recommencez.
Les mieux notées
Les options de lecture et d'affichage reviendront à leurs valeurs par défaut. Votre code d'accès et votre compte resteront intacts.
Les plus vus
Les téléchargements continuent normalement.
Les vidéos téléchargées se lisent sans connexion depuis Compte › Vidéos hors ligne. Elles restent dans l'app (invisibles dans Photos), chiffrées (AES-256) sous des noms neutres, et protégées par le verrouillage. Téléchargements intelligents : ils continuent en arrière-plan, reprennent seuls après une coupure ou si l'app est fermée, et laissent la priorité à la vidéo que vous regardez (un seul à la fois en priorité basse, ou en pause si la connexion est faible). Multi-connexions : chaque vidéo est téléchargée en plusieurs morceaux à la fois pour aller plus vite.
Libre
Libre · %@ chiffres
Libère %@
Libère la mémoire RAM et le cache disque
Lien copié
Lien d'abonnement indisponible pour ce profil.
Lien de playlist indisponible.
Lien expiré (HTTP %@)
Lien expiré, nouveau lien demandé
Lire
Lire depuis le début
Lire et filmer
Lire hors ligne
Lire la vidéo
Longueur du code
Longueur libre : de %@ à %@ chiffres, puis touchez ✓. À l'ouverture, il faudra aussi toucher ✓.
Masque même l'écran de saisie du code au lancement
Masquer dans le multitâche iOS
Masquer ou afficher l'aperçu
Mes enregistrements
Mes vidéos hors ligne
Mettre en pause
Micro refusé : la vidéo sera enregistrée sans le son.
Mieux notées
Miniatures recommandées · défilement infini
Mode connexion faible
Modifier le code d'accès
Modèles
Mon compte
Mot de passe
Multiplier
Ne rien changer
Neuf
Nom de la playlist
Non
Non connecté
Non pris en charge sur cet iPhone
Non, caméra seule
Note
Note min : %@
Note minimale
Nouveau lien
Nouveau lien…
Nouveautés du jour
Nouvelle
Nouvelle playlist
Ouverture…
Ouvrir Réglages
Ouvrir directement sur la Calculatrice
Ouvrir la fiche
Ouvrir la fiche de la vidéo
Ouvrir la vidéo
Ouvrir le profil de %@
Ouvrir les réglages VPN d'iOS
Page vidéo : %@.
Page vidéo indisponible.
Page vidéo ou jeton indisponible.
Par défaut
Paramètres
Partager
Partager…
Pas de connexion
Pas de connexion internet
Pas intéressé
Passer automatiquement au suivant
Pendant %@ vidéos
Pendant (ou juste avant) une vidéo, touchez le bouton 🎥 pour filmer avec la caméra avant, arrière ou les deux. La caméra ne s'allume que lorsque vous le demandez.
Pendant l'utilisation de l'app
Pendant une lecture
Pendant « %@ »
Pertinence
Petite fenêtre déplaçable pendant l'enregistrement
Playlist rapide du compte
Plus long
Plus longues
Plus ou moins
Plus récent
Plus vues
Populaires
Pour toi
Pourcentage
Privé
Profil de @%@
Progression de lecture effacée.
Propose vos vidéos téléchargées quand la connexion est perdue
Proposé sur l'écran de code uniquement
Proposée en premier dans le menu 🎥. La caméra ne s'allume que lorsque vous touchez « Filmer ».
Protéger l'ouverture de l'application
Pré-téléchargement
Pré-téléchargement (tampon)
Préchargement des miniatures
Préférences réinitialisées.
Préparation des connexions…
Préparation du téléchargement…
Préparation…
Prévenir en données mobiles
Publiée le %@
Qualité : %@p
Qualité : 480p (connexion faible)
Qualité : Auto
Qualité d'enregistrement
Qualité des Shorties
Qualité des téléchargements
Qualité du téléchargement
Qualité vidéo préférée
Quand vous lancez une vidéo, les téléchargements hors ligne laissent la priorité à la lecture puis reprennent seuls.
Quantité maximale de vidéo téléchargée à l'avance et gardée sur l'appareil. Plus c'est grand, moins il y a de coupures sur une connexion lente.
Quatre
Rafraîchir la session
Rafraîchir les Shorties
Ralenti pendant la lecture
Ralentir
Rang
Recadrage 16:9 des bandes noires
Recherche
Rechercher vidéos, stars, chaînes…
Recherches suggérées
Recommencer depuis le début
Reconnectez-vous à internet pour reprendre ce téléchargement.
Reculer de 10 s
Remplir l'écran
Renommer
Reprend chaque vidéo à la dernière position (bouton Recommencer)
Reprendre
Reprendre du début
Reprendre là où je me suis arrêté
Reprendre à %@
Reprise après fermeture de l'app…
Reprise automatique
Reprise à %@ · Recommencer
Reprise…
Retire les barres noires sur les miniatures 4:3
Retirer des favoris
Retiré des favoris
Retiré des vidéos enregistrées
Retour
Retours haptiques
Retélécharger
Revérifier
Rouge corail
Réaction
Récentes
Réessayer
Réglages
Réglages VPN
Réinitialiser
Réinitialiser les préférences
Réinitialiser les préférences ?
Réponse inattendue du serveur de connexion.
Réseau instable
Résultat
S'abonner
S'applique à une seule caméra. Avec les deux caméras : 720p maximum.
Saisie du code
Saisissez d'abord votre code actuel.
Saisissez un code de %@ chiffres. Il sera validé automatiquement.
Saisissez un terme ou passez sur « Comptes » pour explorer les stars, modèles et chaînes.
Saisissez votre code pour ouvrir l'application.
Saisissez votre code puis touchez ✓.
Saisissez à nouveau vos %@ chiffres.
Saisissez à nouveau votre code puis touchez ✓.
Sauvegarde…
Se connecter
Se connecter à un compte
Se déconnecter
Se déconnecter ?
Se déconnecter du compte
Se désabonner
Se reconnecter
Segments pré-téléchargés (max %@)
Sept
Serveur : HTTP %@
Serveur occupé (HTTP %@)
Session et cookies synchronisés.
Session expirée — reconnectez-vous dans l'onglet Compte.
Sombre
Son coupé
Son du micro
Son du micro : activé
Son du micro : coupé
Sortie vidéo indisponible (caméra %@).
Soustraire
Stars et modèles
Suit le réglage de l'appareil
Supprimer
Supprimer cet enregistrement ?
Supprimer le téléchargement
Supprimer le téléchargement ?
Supprimer les vidéos enregistrées ?
Supprimer tous les enregistrements
Supprimer tous les enregistrements ?
Supprimer toutes les vidéos hors ligne
Supprimer toutes les vidéos hors ligne ?
Sur la fiche d'une vidéo, touchez « Télécharger hors ligne » (maintenez pour choisir la qualité). Dans les Shorties : maintenez le centre de l'écran › « Télécharger hors ligne ».\n\nLes vidéos téléchargées se lisent sans connexion.
Système
Tags : %@
Tampon vidéo vidé.
Tendances
Tendances du jour
Tester la Calculatrice leurre
Touchez la vidéo pour ouvrir sa fiche.
Touchez pour lire sans connexion · glissez vers la gauche pour supprimer · maintenez pour plus d'options.
Touchez pour mettre en pause
Touchez pour reprendre
Toujours en mode clair
Toujours en mode sombre
Tous
Tous les téléchargements sont suspendus pendant la lecture puis reprennent seuls.
Tout effacer
Tout mettre en pause
Tout reprendre
Tout supprimer
Toutes
Tri : %@
Trier par
Trois
Télécharge la suite de la vidéo à l'avance — idéal pour les connexions faibles
Téléchargement HLS impossible sur cet appareil.
Téléchargement annulé
Téléchargement déjà en cours
Téléchargement interrompu — touchez pour reprendre.
Téléchargement lancé · Compte › Vidéos hors ligne
Téléchargement lancé · retrouvez-le dans Compte › Vidéos hors ligne
Téléchargement supprimé
Téléchargements pendant une lecture
Téléchargement… %@
Télécharger
Télécharger hors ligne
Télécharger hors ligne (%@p)
Téléchargées · %@
URL d'authentification invalide.
URL de connexion invalide.
URL de favori invalide.
URL invalide
Un
Un seul téléchargement à la fois, en priorité basse, pendant la lecture.
Une seule connexion…
Uniquement les vidéos HD par défaut
Utilisez l'adresse e-mail de votre compte (et non le pseudo) pour vous connecter.
VPN connecté
VPN connecté ✓
VPN coupé
VPN déconnecté
VPN déconnecté · vidéos hors ligne disponibles
VPN externe
Validation à deux facteurs requise.
Valider
Valider le code
Verrouillage par code
Verrouillage par code désactivé.
Verrouiller maintenant
Veuillez donner un titre à la playlist.
Veuillez saisir l'adresse e-mail associée à votre compte (et non le pseudo).
Veuillez saisir le code reçu.
Veuillez saisir votre adresse e-mail et votre mot de passe.
Vider la liste « Enregistrées »
Vider le cache d'images
Vider le tampon vidéo
Vidéo
Vidéo ajoutée à la playlist
Vidéo d'origine
Vidéo en grand + caméra en vignette
Vidéo en incrustation
Vidéo hors ligne
Vidéo indisponible
Vidéo téléchargée
Vidéos
Vidéos d'origine
Vidéos du profil
Vidéos hors ligne
Vidéos hors ligne supprimées.
Vidéos hors ligne, enregistrements, miniatures et cache chiffrés (AES-256) avec une clé gardée dans le trousseau de cet iPhone. Noms de fichiers neutres : rien n'est lisible en fouillant les fichiers de l'app.
Vidéos locales supprimées.
Vidéos, stars, modèles, chaînes…
Violet
Virgule décimale
Vitesse
Vitesse de lecture
Vitesse et options
Voir
Voir la fiche
Voir la vidéo d'origine
Voir le profil
Voir les vidéos d'origine (%@)
Voir mes vidéos hors ligne
Vos vidéos enregistrées apparaîtront ici.\nConnectez-vous pour retrouver vos favoris du compte.
Vos vidéos enregistrées localement et votre code d'accès seront conservés.
Vos vidéos enregistrées localement seront conservées.
Votre VPN externe vient de se déconnecter. Votre connexion n'est plus protégée.
Votre connexion passe de nouveau par le VPN.
Vous n'êtes pas en Wi-Fi. Télécharger quand même ?
Vous n'êtes pas en Wi-Fi. Une vidéo en 720p pèse souvent 150 à 300 Mo. Télécharger quand même ?
Vous êtes hors ligne
Vous êtes hors ligne — vos vidéos téléchargées restent disponibles.
Vues
Vérification…
Vérifier à l'ouverture
Wi-Fi rapide : un seul téléchargement en priorité basse. Connexion faible, cellulaire ou vidéo qui charge : pause, reprise à la fin de la lecture.
Zéro
arrière
calcul du temps restant…
calcul'ette vérifie qu'un VPN externe est actif (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN…). La vérification se fait en arrière-plan dès l'ouverture, avant même le déverrouillage ; l'alerte s'affiche juste après le déverrouillage. Aucun message si le VPN est connecté.
chaînes
déjà
lecture en cours
reste %@ min
reste %@ min %@ s
reste %@ s
reste %@ h %@
reste plus d'un jour
vidéo
vidéos
À chaque ouverture
À la une
À propos
À regarder plus tard
Échec
Échec : %@
Échec de la connexion.
Échec de la vérification du code.
Échec du téléchargement
Échec flux
Échec — Réessayer
Écriture impossible (espace de stockage ?) — touchez pour reprendre.
Égal
Émeraude
État
État du VPN
État du compte
▶︎ %@ vidéos d'origine
▶︎ 1 vidéo d'origine
🔒 La caméra et le micro ne s'allument JAMAIS tout seuls : uniquement quand vous touchez 🎥 « Filmer » (avant ou pendant une vidéo). Une pastille rouge REC reste visible tant qu'ils sont actifs, et l'enregistrement s'arrête automatiquement si vous quittez la vidéo, si l'app passe en arrière-plan ou se verrouille. Les vidéos restent dans l'app, chiffrées, hors iCloud, jamais envoyées sur Internet ni ajoutées à Photos sans votre accord.
🔒 Privés : stockés uniquement dans l'app, chiffrés par iOS, jamais envoyés sur Internet ni ajoutés à Photos sans votre accord, et protégés par le verrouillage.
Langue de l'interface
Langue
Traduire les titres des vidéos
Les titres des vidéos sont traduits via Internet (Google Traduction). Le reste de l'interface est traduit localement, sans connexion.
Changer la langue
Appliquer
Langue appliquée.
Français
Système (%@)
L'interface est traduite localement (aucune connexion nécessaire). Seuls les titres des vidéos peuvent être traduits via Internet si l'option est activée.
Auto
Normal
Pause
Playlist
Playlists
Suggestions
Version
Top
Shorties
Shortie
Stars
"""#

    static let values: [String: String] = [
        "en": #"""
\n%@ available on the iPhone
  Member  
  🏆 Award-winning  
 (not supported)
 (recommended)
 Tap ✓ to confirm.
 · reduced data
 · default
%@ KB/s
%@ MB
%@ MB/s
%@k views
%@M views
%@ MB
%@ MB/s
%@ GB
%@ (buffer)
%@ subscribers
%@ shown
%@ locked · swipe ↓ to return to 1×
%@ locked · press again + swipe ↓ for 1×
%@ beta (%@)
%@ digits
%@ connections
%@ waiting
%@ in progress
%@ in progress (%@)
%@ paused
%@ recording%@ · %@
%@ will be freed.
%@ will be freed. This cannot be undone.
%@ of %@ digits entered
%@ locked · tap to cancel
%@ video%@
%@ video%@ in the list · offline videos are not affected
%@ video%@ available without a connection.
%@ video%@ · %@ used
%@ videos
%@ videos played during the recording, in order. Tap a video to open its page.
%@ views
%@ · %@ — Account › My recordings
%@ · timed out
%@ · swipe ↓ to lock
%@ · retrying in %@ s
%@ · tap to pause
%@ item%@ · %@ will be freed.
%@ — tap to resume.
%@ — failed after %@ attempts, tap to resume.
%@p · hold to choose the quality
1 (off)
1 GB (max)
1 camera
100% native iOS · 0 WebView
100 MB
1× · normal speed
250 MB
2× locked · press again + swipe ↓ for 1×
2× · swipe ↓ to lock
480p (Data saver)
500 MB
720p: a good balance between quality and space (≈ 150–300 MB for 10 min).
Subscriptions
Subscribed to %@
Subscribed ✓
Subscribers
Home
Access denied
Camera access denied. Allow it in Settings › calcul'ette › Camera.
Turn sound on or off
Add
Account email address
Show preview
Show or hide the password
Couldn't add
The server refused to add it.
Adds the picture of the current video to the final recording.
Add to favorites
Add to a playlist
Added to favorites
Added to saved videos
Added to “%@”
Added to “Watch later”
Alert after unlocking if the VPN is disconnected
Alert if the VPN drops
Cancel
Cancel download
Preview: shown
Preview: hidden
Camera preview. Tap to enlarge, drag to move.
Appearance
After 1 minute
After 5 minutes
After a drop-out, an error or closing the app, the download resumes where it stopped.
Back
Stop recording
Stop camera recording
Stop at the end of the video
Couldn't assemble the file
Tip: hold the left or right side of the video for 2×, then swipe down to lock it.
At least %@ digits.
No Shorties available right now.
No active VPN
No external VPN active (Mullvad, NordVPN, Proton…). Your connection is not protected.
No subscriptions found on your account.
Nothing in this section.
No recordings
No recordings.
No stream found
No profile found.
No video results. Check your connection or try another term.
No VPN tunnel detected · tap to check again
No internet connection. Download videos to watch them offline.
No data received
No suggestions found right now.
No trends available right now.
No videos
No videos in this playlist.
No offline videos
No offline videos.
No recently played videos.\nA video is added to the history only when you start playing it.
No videos noted
No videos noted for this recording
No videos found for this profile.
Also in this video · %@ account%@
Auto (720p recommended)
Automatic (based on the connection)
Allow Face ID / Touch ID
Allow adding photos in Settings › calcul'ette › Photos.
Forward 1 min
Forward 10 s
Front
“You're offline” banner
Red bars, “Resume” and “Continue watching”
iOS Blue
Subscribe button or token not found for this profile.
🎥 button in the player
Image cache cleared.
Calculating time remaining…
Camera
%@ camera unavailable.
%@ camera not found.
Back camera
Front camera
Default camera
Camera during playback
Category
Category: %@
Categories: %@
This member is private and doesn't accept subscriptions.
Cellular
This recording was made without an identified video.
This iPhone can't film with both cameras right now.
Change theme
Each MP4 video is split into pieces downloaded in parallel. If the server refuses, the app switches back to one connection by itself and lowers the number if the server is saturated. Applies to the next downloads.
Loading playlist…
Loading your playlists…
Loading suggestions…
Loading trends…
Loading full profile…
Loading…
Channels
Digit %@
File encryption
Choose a code
Five
Light
Code on · %@
Current code
Passcode
Verification code
Wrong code. Try again.
Invalid code.
Like a selfie
Account
Signed-in account: %@\nYour locally saved videos will be kept.
Account signed out.
Accounts
Privacy
Confirm the code
Confirm your current code to turn off the lock.
Sign in with your account email and password to get back your favorites, playlists, subscriptions and history.
Sign in to access this section.
Sign in to your account in the Account tab to subscribe to %@.
Sign in to your account to subscribe to %@.
Connected
Signed in successfully.
Connected · %@
Sign in
Signing in…
Couldn't connect to the %@ camera.
Connection unavailable.\nCheck your network and try again.
Slow connection, the download continues…
Connection lost
Sign-in required
Connections per video
Keeps your passcode and your account
Continue
Continue watching
Copy
Copy link
Accent color
Mutes sound by default when the player opens
Creator
Couldn't create
Create (Private)
Create (Public)
Create a private playlist and add this video to it.
OK, we'll show you less of this.
In this video · %@ account%@
In the final video: %@
Back online
Asks for confirmation before downloading without Wi-Fi
Two
Available offline
Available offline ✓
Available offline
Available offline · no VPN
Divide
Data %@
Mobile data
Duration %@
Min. duration: %@ min
Minimum duration
Start
Start at %@
Decrypting the video.
Decrypting both cameras.
Decrypting and combining both cameras.
Decoding: %@
Disconnected
Already available in Account › Offline videos
Already available offline
Starts in 480p to avoid interruptions
Starts the video as soon as the player opens
Unsubscribed from %@
Off
Off: “Film” stays in the menu (hold the center)
Unlock with Face ID or Touch ID
Unlock the app
Clear playback progress
Clear entry
Delete the last digit
Mirror effect (front camera)
Waiting
Waiting (playback in progress)
Waiting for the network — will resume automatically
Waiting for the network…
In progress
Queued
Paused during playback — will resume automatically
Paused · %@
Recording of %@
Recording in progress, %@
Recording not saved
Recording saved
Recordings deleted.
Save
Save to Photos
Save to Photos?
Record sound (microphone)
Saved to Photos
Enter the 6-digit code sent to %@.
Error
HTTP error %@
Stream read error
Network error (%@)
Not enough storage to film (less than 500 MB free).
Not enough storage — free up space then tap to resume.
Require the code
Couldn't export
Previous expression
Favorite
Couldn't add favorite: %@
Favorite ✓
Favorites
Close
Details
Unreadable encrypted file
File not found — tap to download again.
Downloaded file not found
Wired
Film: %@
Filming with both cameras at once isn't supported on this iPhone (iPhone XS / XR or newer).
Film during playback
Film during playback — the camera turns on only now
Filters
Blurs the screen when you leave the app
Makes grid scrolling smoother
Video stream unavailable.
Keep this speed for all Shorties
Gestures (player and Shorties): hold one side of the video → 2×. Without letting go, swipe down → 2× locked. Once locked, holding again changes nothing; hold again then swipe down → back to 1×. Hold the center → speed menu. Player: double-tap left/right → −10 s / +10 s (adds up), double-tap the center → fill the screen. Shorties: swipe left → creator's profile.
HD: on
HD: off
HLS: no stream
History
Offline
Offline · no connection needed
Offline · your downloaded videos
Eight
Invalid playlist ID.
Invalid credentials.
Picture in Picture (PiP)
Couldn't open the %@ camera.
Couldn't load this profile.\nPull down to try again.
Couldn't load Shorties.\nCheck your connection.
Couldn't create the playlist.
Couldn't reach the sign-in server.
Couldn't get the video stream. %@
Include the watched video
Include the watched video: %@
Inset
Interrupted by iOS
Security token not found on the sign-in page.
The camera couldn't start.
The camera only turns on after you choose.
The “Saved” list is already empty.
The authentication request failed.
The video being played is added live to your recording (everything stays in the app). Applies to the next recording.
The video couldn't be added.
The video couldn't be prepared.
The video will be copied to the iPhone's photo library: it will no longer be protected by the calcul'ette lock.
The video was too short or the camera was interrupted.
Start videos muted
This video's file can't be found.
The file is split into pieces downloaded at the same time (like Prism / IDM). Faster when the server limits each connection.
The file can't be found.
Low-bandwidth mode (Settings) forces 480p.
The server refused the operation.
The server refused the favorite.
The server refuses piece-by-piece downloading
Autoplay
Offline playback failed. %@
Playback failed
Playback failed. %@
Video playback
The %@ video%@ saved locally on this device will be removed (your online favorites are not affected).
Both
Both cameras
Both cameras: not supported on this iPhone
The two codes don't match. Start again.
Top rated
Playback and display options will go back to their defaults. Your passcode and your account will stay intact.
Most viewed
Downloads continue normally.
Downloaded videos play without a connection from Account › Offline videos. They stay in the app (invisible in Photos), encrypted (AES-256) under neutral names, and protected by the lock. Smart downloads: they continue in the background, resume by themselves after a drop-out or if the app is closed, and give priority to the video you're watching (only one at a time at low priority, or paused if the connection is weak). Multi-connection: each video is downloaded in several pieces at once to go faster.
Free
Free · %@ digits
Frees %@
Frees RAM and disk cache
Link copied
Subscribe link unavailable for this profile.
Playlist link unavailable.
Link expired (HTTP %@)
Link expired, new link requested
Play
Play from the start
Play and film
Play offline
Play the video
Code length
Free length: from %@ to %@ digits, then tap ✓. When opening the app, you'll also need to tap ✓.
Hides even the code screen at launch
Hide in the iOS app switcher
Hide or show the preview
My recordings
My offline videos
Pause
Microphone denied: the video will be recorded without sound.
Top rated
Recommended thumbnails · infinite scrolling
Low-bandwidth mode
Change passcode
Models
My account
Password
Multiply
Change nothing
Nine
Playlist name
No
Not signed in
Not supported on this iPhone
No, camera only
Rating
Min. rating: %@
Minimum rating
New link
New link…
New today
New
New playlist
Opening…
Open Settings
Open directly on the Calculator
Open details
Open the video page
Open the video
Open %@'s profile
Open iOS VPN settings
Video page: %@.
Video page unavailable.
Video page or token unavailable.
Default
Settings
Share
Share…
No connection
No internet connection
Not interested
Autoplay next
For %@ videos
During (or just before) a video, tap the 🎥 button to film with the front, back or both cameras. The camera only turns on when you ask.
While using the app
During playback
During “%@”
Relevance
Small movable window while recording
Account quick playlist
Longest
Longest
Plus or minus
Newest
Most viewed
Popular
For you
Percent
Private
@%@'s profile
Playback progress cleared.
Suggests your downloaded videos when the connection is lost
Offered on the code screen only
Offered first in the 🎥 menu. The camera only turns on when you tap “Film”.
Protect opening the app
Pre-download
Pre-download (buffer)
Thumbnail preloading
Preferences reset.
Preparing connections…
Preparing download…
Preparing…
Warn on mobile data
Published on %@
Quality: %@p
Quality: 480p (weak connection)
Quality: Auto
Recording quality
Shorties quality
Download quality
Download quality
Preferred video quality
When you start a video, offline downloads give priority to playback and then resume by themselves.
Maximum amount of video downloaded in advance and kept on the device. The bigger it is, the fewer interruptions on a slow connection.
Four
Refresh session
Refresh Shorties
Slowed during playback
Slow down
Rank
16:9 crop of black bars
Search
Search videos, stars, channels…
Suggested searches
Start over from the beginning
Reconnect to the internet to resume this download.
Back 10 s
Fill the screen
Rename
Resumes each video at the last position (Start over button)
Resume
Resume from the start
Resume where I left off
Resume at %@
Resuming after the app was closed…
Automatic resume
Resuming at %@ · Start over
Resuming…
Removes black bars on 4:3 thumbnails
Remove from favorites
Removed from favorites
Removed from saved videos
Back
Haptic feedback
Download again
Check again
Coral red
Reaction
Recent
Try again
Settings
VPN settings
Reset
Reset preferences
Reset preferences?
Unexpected response from the sign-in server.
Unstable network
Result
Subscribe
Applies to a single camera. With both cameras: 720p maximum.
Code entry
First enter your current code.
Enter a %@-digit code. It will be confirmed automatically.
Enter a term or switch to “Accounts” to explore stars, models and channels.
Enter your code to open the app.
Enter your code then tap ✓.
Enter your %@ digits again.
Enter your code again then tap ✓.
Saving…
Sign in
Sign in to an account
Sign out
Sign out?
Sign out of the account
Unsubscribe
Sign in again
Pre-downloaded segments (max %@)
Seven
Server: HTTP %@
Server busy (HTTP %@)
Session and cookies synced.
Session expired — sign in again in the Account tab.
Dark
Sound off
Microphone sound
Microphone sound: on
Microphone sound: off
Video output unavailable (%@ camera).
Subtract
Stars and models
Follows the device setting
Delete
Delete this recording?
Delete download
Delete download?
Delete saved videos?
Delete all recordings
Delete all recordings?
Delete all offline videos
Delete all offline videos?
On a video's page, tap “Download offline” (hold to choose the quality). In Shorties: hold the center of the screen › “Download offline”.\n\nDownloaded videos play without a connection.
System
Tags: %@
Video buffer cleared.
Trending
Today's trends
Test the decoy Calculator
Tap the video to open its page.
Tap to play offline · swipe left to delete · hold for more options.
Tap to pause
Tap to resume
Always light mode
Always dark mode
All
All downloads are suspended during playback, then resume by themselves.
Clear all
Pause all
Resume all
Delete all
All
Sort: %@
Sort by
Three
Downloads the rest of the video in advance — ideal for weak connections
HLS download isn't possible on this device.
Download cancelled
Download already in progress
Download interrupted — tap to resume.
Download started · Account › Offline videos
Download started · find it in Account › Offline videos
Download deleted
Downloads during playback
Downloading… %@
Download
Download offline
Download offline (%@p)
Downloaded · %@
Invalid authentication URL.
Invalid sign-in URL.
Invalid favorite URL.
Invalid URL
One
Only one download at a time, at low priority, during playback.
Single connection…
HD videos only by default
Use your account email address (not your username) to sign in.
VPN connected
VPN connected ✓
VPN dropped
VPN disconnected
VPN disconnected · offline videos available
External VPN
Two-factor verification required.
Confirm
Confirm the code
Passcode lock
Passcode lock turned off.
Lock now
Please give the playlist a title.
Please enter the email address linked to your account (not your username).
Please enter the code you received.
Please enter your email address and password.
Empty the “Saved” list
Clear image cache
Clear video buffer
Video
Video added to the playlist
Original video
Large video + camera thumbnail
Video inset
Offline video
Video unavailable
Video downloaded
Videos
Original videos
Profile videos
Offline videos
Offline videos deleted.
Offline videos, recordings, thumbnails and cache encrypted (AES-256) with a key kept in this iPhone's keychain. Neutral file names: nothing is readable by browsing the app's files.
Local videos deleted.
Videos, stars, models, channels…
Purple
Decimal point
Speed
Playback speed
Speed and options
View
View details
View the original video
View profile
View the original videos (%@)
View my offline videos
Your saved videos will appear here.\nSign in to get back your account favorites.
Your locally saved videos and your passcode will be kept.
Your locally saved videos will be kept.
Your external VPN just disconnected. Your connection is no longer protected.
Your connection goes through the VPN again.
You're not on Wi-Fi. Download anyway?
You're not on Wi-Fi. A 720p video often weighs 150 to 300 MB. Download anyway?
You're offline
You're offline — your downloaded videos are still available.
Views
Checking…
Check at launch
Fast Wi-Fi: only one download at low priority. Weak connection, cellular or loading video: paused, resumed at the end of playback.
Zero
back
calculating time remaining…
calcul'ette checks that an external VPN is active (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN…). The check runs in the background as soon as the app opens, even before unlocking; the alert appears right after unlocking. No message if the VPN is connected.
channels
already
playing
%@ min left
%@ min %@ s left
%@ s left
%@ h %@ left
more than a day left
video
videos
Every time the app opens
Featured
About
Watch later
Failed
Failed: %@
Sign-in failed.
Code verification failed.
Download failed
Stream failed
Failed — Try again
Couldn't write (storage space?) — tap to resume.
Equals
Emerald
Status
VPN status
Account status
▶︎ %@ original videos
▶︎ 1 original video
🔒 The camera and microphone NEVER turn on by themselves: only when you tap 🎥 “Film” (before or during a video). A red REC dot stays visible while they're active, and recording stops automatically if you leave the video, if the app goes to the background or locks. Videos stay in the app, encrypted, out of iCloud, never sent over the Internet or added to Photos without your consent.
🔒 Private: stored only in the app, encrypted by iOS, never sent over the Internet or added to Photos without your consent, and protected by the lock.
Interface language
Language
Translate video titles
Video titles are translated over the Internet (Google Translate). The rest of the interface is translated locally, without a connection.
Change language
Apply
Language applied.
Français
System (%@)
The interface is translated locally (no connection needed). Only video titles can be translated over the Internet if the option is turned on.
Auto
Normal
Pause
Playlist
Playlists
Suggestions
Version
Top
Shorties
Shortie
Stars
"""#,
        "de": #"""
\n%@ verfügbar auf dem iPhone
  Mitglied  
  🏆 Preisgekrönt  
 (nicht unterstützt)
 (empfohlen)
 Tippen Sie zur Bestätigung auf ✓.
 · reduzierte Daten
 · Standard
%@ KB/s
%@ MB
%@ MB/s
%@k Aufrufe
%@M. Aufrufe
%@ MB
%@ MB/s
%@ GB
%@ (Puffer)
%@ Abonnenten
%@ angezeigt
%@ gesperrt · Wischen Sie mit ↓, um zu 1× zurückzukehren
%@ gesperrt · erneut drücken + 1× ↓ wischen
%@ Beta (%@)
%@ Ziffern
%@ Verbindungen
%@ wartet
%@ in Bearbeitung
%@ in Bearbeitung (%@)
%@ pausierte
%@ Aufnahme%@ · %@
%@ wird freigegeben.
%@ wird freigegeben. Dies kann nicht rückgängig gemacht werden.
%@ von %@ Ziffern eingegeben
%@ gesperrt · Zum Abbrechen tippen
%@Video%@
%@ Video%@ in der Liste · Offline-Videos sind nicht betroffen
%@Video%@ verfügbar%@ ohne Verbindung.
%@ Video%@ · %@ verwendet
%@ Videos
%@ Videos, die während der Aufnahme abgespielt wurden, in der Reihenfolge. Tippen Sie auf ein Video, um dessen Seite zu öffnen.
%@ Aufrufe
%@ · %@ – Konto › Meine Aufnahmen
%@ · Zeitüberschreitung
%@ · Wischen Sie zum Sperren mit ↓
%@ · Wiederholung in %@ s
%@ · Zum Anhalten tippen
%@ Artikel%@ · %@ wird freigegeben.
%@ – tippen Sie, um fortzufahren.
%@ – nach %@ Versuchen fehlgeschlagen, tippen Sie zum Fortfahren.
%@p · gedrückt halten, um die Qualität auszuwählen
1 (aus)
1 GB (maximal)
1 Kamera
100 % natives iOS · 0 WebView
100 MB
1× · normale Geschwindigkeit
250 MB
2× gesperrt · erneut drücken + 1× über ↓ streichen
2× · Wischen Sie zum Sperren mit ↓
480p (Datensparmodus)
500 MB
720p: ein gutes Gleichgewicht zwischen Qualität und Speicherplatz (≈ 150–300 MB für 10 Minuten).
Abonnements
Abonniert für %@
Abonniert ✓
Abonnenten
Zuhause
Zugriff verweigert
Kamerazugriff verweigert. Erlauben Sie es in den Einstellungen › calcul'ette › Kamera.
Schalten Sie den Ton ein oder aus
Hinzufügen
E-Mail-Adresse des Kontos
Vorschau anzeigen
Passwort ein- oder ausblenden
Konnte nicht hinzugefügt werden
Der Server weigerte sich, es hinzuzufügen.
Fügt das Bild des aktuellen Videos zur endgültigen Aufnahme hinzu.
Zu Favoriten hinzufügen
Zu einer Playlist hinzufügen
Zu den Favoriten hinzugefügt
Zu den gespeicherten Videos hinzugefügt
Hinzugefügt zu „%@“
Zu „Später ansehen“ hinzugefügt
Warnung nach dem Entsperren, wenn die VPN-Verbindung getrennt wird
Benachrichtigen Sie, wenn das VPN ausfällt
Abbrechen
Download abbrechen
Vorschau: angezeigt
Vorschau: ausgeblendet
Kameravorschau. Zum Vergrößern tippen, zum Verschieben ziehen.
Aussehen
Nach 1 Minute
Nach 5 Minuten
Nach einem Abbruch, einem Fehler oder dem Schließen der App wird der Download dort fortgesetzt, wo er gestoppt wurde.
Hinten
Stoppen Sie die Aufnahme
Stoppen Sie die Kameraaufzeichnung
Stoppen Sie am Ende des Videos
Die Datei konnte nicht assembliert werden
Tipp: Halten Sie die linke oder rechte Seite des Videos 2x gedrückt und wischen Sie dann nach unten, um es zu sperren.
Mindestens %@ Ziffern.
Derzeit ist kein Shorties verfügbar.
Kein aktives VPN
Kein externes VPN aktiv (Mullvad, NordVPN, Proton…). Ihre Verbindung ist nicht geschützt.
Für Ihr Konto wurden keine Abonnements gefunden.
Nichts in diesem Abschnitt.
Keine Aufnahmen
Keine Aufnahmen.
Kein Stream gefunden
Kein Profil gefunden.
Keine Videoergebnisse. Überprüfen Sie Ihre Verbindung oder versuchen Sie es mit einem anderen Begriff.
Kein VPN-Tunnel erkannt · Tippen Sie, um die Überprüfung erneut durchzuführen
Keine Internetverbindung. Laden Sie Videos herunter, um sie offline anzusehen.
Keine Daten empfangen
Im Moment wurden keine Vorschläge gefunden.
Derzeit sind keine Trends verfügbar.
Keine Videos
Keine Videos in dieser Playlist.
Keine Offline-Videos
Keine Offline-Videos.
Keine kürzlich abgespielten Videos.\nEin Video wird dem Verlauf erst hinzugefügt, wenn Sie mit der Wiedergabe beginnen.
Keine Videos notiert
Für diese Aufnahme sind keine Videos vorhanden
Für dieses Profil wurden keine Videos gefunden.
Auch in diesem Video · %@Konto%@
Automatisch (720p empfohlen)
Automatisch (basierend auf der Verbindung)
Erlauben Face ID / Touch ID
Erlauben Sie das Hinzufügen von Fotos in den Einstellungen › calcul'ette › Fotos.
1 Minute vorwärts
10 s vorwärts
Vorne
„Du bist offline“-Banner
Rote Balken, „Fortsetzen“ und „Weiter ansehen“
iOS Blau
Für dieses Profil wurde weder die Schaltfläche „Abonnieren“ noch das Token gefunden.
🎥-Taste im Player
Bildcache geleert.
Verbleibende Zeit berechnen…
Kamera
%@ Kamera nicht verfügbar.
%@ Kamera nicht gefunden.
Rückkamera
Frontkamera
Standardkamera
Kamera während der Wiedergabe
Kategorie
Kategorie: %@
Kategorien: %@
Dieses Mitglied ist privat und akzeptiert keine Abonnements.
Mobilfunk
Diese Aufnahme wurde ohne identifiziertes Video erstellt.
Dieses iPhone kann derzeit nicht mit beiden Kameras filmen.
Thema ändern
Jedes MP4-Video wird in parallel heruntergeladene Teile aufgeteilt. Lehnt der Server ab, schaltet die App selbstständig auf eine Verbindung zurück und senkt die Anzahl, wenn der Server ausgelastet ist. Gilt für die nächsten Downloads.
Playlist wird geladen…
Deine Playlists werden geladen…
Vorschläge werden geladen…
Trends werden geladen…
Vollständiges Profil wird geladen…
Laden…
Kanäle
Ziffer %@
Dateiverschlüsselung
Wählen Sie einen Code
Fünf
Licht (Thema)
Code auf · %@
Aktueller Code
Passcode
Bestätigungscode
Falscher Code. Versuchen Sie es erneut.
Ungültiger Code.
Wie ein Selfie
Konto
Angemeldetes Konto: %@\nIhre lokal gespeicherten Videos bleiben erhalten.
Konto abgemeldet.
Konten
Privatsphäre
Bestätigen Sie den Code
Bestätigen Sie Ihren aktuellen Code, um die Sperre zu deaktivieren.
Melden Sie sich mit der E-Mail-Adresse und dem Passwort Ihres Kontos an, um Ihre Favoriten, Playlists, Abonnements und Ihren Verlauf wiederherzustellen.
Melden Sie sich an, um auf diesen Abschnitt zuzugreifen.
Melden Sie sich auf der Registerkarte „Konto“ bei Ihrem Konto an, um %@ zu abonnieren.
Melden Sie sich bei Ihrem Konto an, um %@ zu abonnieren.
Verbunden
Erfolgreich angemeldet.
Verbunden · %@
Melden Sie sich an
Anmelden…
Es konnte keine Verbindung zur Kamera %@ hergestellt werden.
Verbindung nicht verfügbar.\nÜberprüfen Sie Ihr Netzwerk und versuchen Sie es erneut.
Langsame Verbindung, der Download wird fortgesetzt…
Verbindung verloren
Anmeldung erforderlich
Verbindungen pro Video
Behält Ihren Passcode und Ihr Konto
Weiter
Schauen Sie weiter
Kopieren
Link kopieren
Akzentfarbe
Schaltet den Ton standardmäßig stumm, wenn der Player geöffnet wird
Schöpfer
Konnte nicht erstellt werden
Erstellen (privat)
Erstellen (öffentlich)
Erstellen Sie eine private Playlist und fügen Sie dieses Video hinzu.
OK, wir zeigen Ihnen weniger davon.
In diesem Video · %@Konto%@
Im letzten Video: %@
Wieder online
Bittet vor dem Herunterladen ohne WLAN um Bestätigung
Zwei
Offline verfügbar
Offline verfügbar ✓
Offline verfügbar
Offline verfügbar · kein VPN
Teilen
Daten %@
Mobile Daten
Dauer %@
Min. Dauer: %@ Min
Mindestdauer
Starten
Beginnen Sie bei %@
Entschlüsseln des Videos.
Entschlüsselung beider Kameras.
Entschlüsseln und Kombinieren beider Kameras.
Dekodierung: %@
Nicht verbunden
Bereits verfügbar im Konto › Offline-Videos
Bereits offline verfügbar
Beginnt in 480p, um Unterbrechungen zu vermeiden
Startet das Video, sobald der Player geöffnet wird
Von %@ abgemeldet
Aus
Aus: „Film“ bleibt im Menü (mitte gedrückt halten)
Mit Face ID oder Touch ID entsperren
Entsperren Sie die App
Wiedergabefortschritt löschen
Eintrag löschen
Löschen Sie die letzte Ziffer
Spiegeleffekt (Frontkamera)
Warten
Warten (Wiedergabe läuft)
Warten auf das Netzwerk – wird automatisch fortgesetzt
Warten auf das Netzwerk…
In Bearbeitung
In der Warteschlange
Während der Wiedergabe angehalten – wird automatisch fortgesetzt
Angehalten · %@
Aufnahme von %@
Aufnahme läuft, %@
Aufnahme nicht gespeichert
Aufnahme gespeichert
Aufnahmen gelöscht.
Speichern
Unter Fotos speichern
In Fotos speichern?
Ton aufnehmen (Mikrofon)
Unter Fotos gespeichert
Geben Sie den 6-stelligen Code ein, der an %@ gesendet wurde.
Fehler
HTTP-Fehler %@
Stream-Lesefehler
Netzwerkfehler (%@)
Nicht genügend Speicherplatz zum Filmen (weniger als 500 MB frei).
Nicht genügend Speicherplatz – geben Sie Speicherplatz frei und tippen Sie dann auf, um fortzufahren.
Erfordern Sie den Code
Konnte nicht exportiert werden
Vorheriger Ausdruck
Favorit
Favorit konnte nicht hinzugefügt werden: %@
Favorit ✓
Favoriten
Schließen
Details
Unlesbare verschlüsselte Datei
Datei nicht gefunden – tippen Sie, um sie erneut herunterzuladen.
Heruntergeladene Datei nicht gefunden
Verkabelt
Film: %@
Das gleichzeitige Filmen mit beiden Kameras wird auf diesem iPhone (iPhone XS / XR oder neuer) nicht unterstützt.
Film während der Wiedergabe
Film während der Wiedergabe – die Kamera schaltet sich erst jetzt ein
Filter
Der Bildschirm wird unscharf, wenn Sie die App verlassen
Macht das Scrollen im Raster flüssiger
Videostream nicht verfügbar.
Behalten Sie diese Geschwindigkeit für alle bei Shorties
Gesten (Player und Shorties): Halten Sie eine Seite des Videos → 2×. Ohne loszulassen nach unten wischen → 2× gesperrt. Sobald die Sperre gesperrt ist, ändert sich durch erneutes Halten nichts. erneut gedrückt halten und dann nach unten wischen → zurück zu 1×. Halten Sie die Mitte gedrückt → Geschwindigkeitsmenü. Spieler: Doppeltippen Sie links/rechts → −10 s / +10 s (summiert sich), tippen Sie zweimal auf die Mitte → füllen Sie den Bildschirm aus. Shorties: nach links wischen → Profil des Erstellers.
HD: an
HD: aus
HLS: kein Stream
Geschichte
Offline
Offline · keine Verbindung erforderlich
Offline · Ihre heruntergeladenen Videos
Acht
Ungültige Playlist-ID.
Ungültige Anmeldeinformationen.
Bild in Bild (PiP)
Die Kamera %@ konnte nicht geöffnet werden.
Dieses Profil konnte nicht geladen werden.\nZiehen Sie nach unten, um es erneut zu versuchen.
Shorties konnte nicht geladen werden.\nÜberprüfen Sie Ihre Verbindung.
Die Playlist konnte nicht erstellt werden.
Der Anmeldeserver konnte nicht erreicht werden.
Der Videostream konnte nicht abgerufen werden. %@
Fügen Sie das angesehene Video hinzu
Fügen Sie das angesehene Video hinzu: %@
Einschub
Unterbrochen durch iOS
Sicherheitstoken wurde auf der Anmeldeseite nicht gefunden.
Die Kamera konnte nicht gestartet werden.
Die Kamera schaltet sich erst ein, nachdem Sie dies ausgewählt haben.
Die Liste „Gespeichert“ ist bereits leer.
Die Authentifizierungsanforderung ist fehlgeschlagen.
Das abgespielte Video wird live zu Ihrer Aufnahme hinzugefügt (alles bleibt in der App). Gilt für die nächste Aufnahme.
Das Video konnte nicht hinzugefügt werden.
Das Video konnte nicht vorbereitet werden.
Das Video wird in die Fotobibliothek des iPhones kopiert: Es ist nicht mehr durch die calcul'ette-Sperre geschützt.
Das Video war zu kurz oder die Kamera wurde unterbrochen.
Starten Sie Videos stummgeschaltet
Die Datei dieses Videos kann nicht gefunden werden.
Die Datei wird in Teile aufgeteilt, die gleichzeitig heruntergeladen werden (wie Prism/IDM). Schneller, wenn der Server jede Verbindung begrenzt.
Die Datei kann nicht gefunden werden.
Der Modus mit geringer Bandbreite (Einstellungen) erzwingt 480p.
Der Server hat den Vorgang abgelehnt.
Der Aufschläger lehnte den Favoriten ab.
Der Server verweigert das abschnittsweise Herunterladen
Autoplay
Die Offline-Wiedergabe ist fehlgeschlagen. %@
Die Wiedergabe ist fehlgeschlagen
Die Wiedergabe ist fehlgeschlagen. %@
Videowiedergabe
Das lokal auf diesem Gerät gespeicherte %@Video%@%@ wird entfernt (Ihre Online-Favoriten sind davon nicht betroffen).
Beides
Beide Kameras
Beide Kameras: werden auf diesem iPhone nicht unterstützt
Die beiden Codes stimmen nicht überein. Beginnen Sie erneut.
Bestbewertet
Die Wiedergabe- und Anzeigeoptionen werden auf ihre Standardeinstellungen zurückgesetzt. Ihr Passcode und Ihr Konto bleiben erhalten.
Am häufigsten angesehen
Die Downloads werden normal fortgesetzt.
Heruntergeladene Videos werden ohne Verbindung zum Konto abgespielt. › Offline-Videos. Sie bleiben in der App (in Fotos unsichtbar), unter neutralen Namen verschlüsselt (AES-256) und durch die Sperre geschützt. Intelligente Downloads: Sie laufen im Hintergrund weiter, werden nach einem Abbruch oder wenn die App geschlossen wird, von selbst fortgesetzt und geben dem Video, das Sie gerade ansehen, Vorrang (jeweils nur eines mit niedriger Priorität oder pausiert, wenn die Verbindung schwach ist). Mehrfachverbindung: Jedes Video wird in mehreren Teilen gleichzeitig heruntergeladen, um die Geschwindigkeit zu erhöhen.
Kostenlos
Frei · %@ Ziffern
Gibt %@ frei
Gibt RAM und Festplatten-Cache frei
Link kopiert
Der Abo-Link ist für dieses Profil nicht verfügbar.
Playlist-Link nicht verfügbar.
Link abgelaufen (HTTP %@)
Link abgelaufen, neuer Link angefordert
Spielen
Spielen Sie von Anfang an
Spielen und filmen
Offline spielen
Spielen Sie das Video ab
Codelänge
Freie Länge: von %@ bis %@ Ziffern, dann tippen Sie auf ✓. Beim Öffnen der App müssen Sie außerdem auf ✓ tippen.
Versteckt sogar den Codebildschirm beim Start
Im iOS-App-Umschalter ausblenden
Vorschau ein- oder ausblenden
Meine Aufnahmen
Meine Offline-Videos
Pause
Mikrofon verweigert: Das Video wird ohne Ton aufgenommen.
Bestbewertet
Empfohlene Miniaturansichten · Unendliches Scrollen
Modus mit geringer Bandbreite
Passcode ändern
Modelle
Mein Konto
Passwort
Multiplizieren
Ändere nichts
Neun
Name der Wiedergabeliste
Nein
Nicht angemeldet
Wird auf diesem iPhone nicht unterstützt
Nein, nur Kamera
Bewertung
Min. Bewertung: %@
Mindestbewertung
Neuer Link
Neuer Link…
Heute neu
Neu
Neue Playlist
Eröffnung…
Öffnen Sie Einstellungen
Direkt auf dem Rechner öffnen
Details öffnen
Öffnen Sie die Videoseite
Öffnen Sie das Video
Öffnen Sie das Profil von %@
Öffnen Sie die iOS-VPN-Einstellungen
Videoseite: %@.
Videoseite nicht verfügbar.
Videoseite oder Token nicht verfügbar.
Standard
Einstellungen
Teilen
Teilen…
Keine Verbindung
Keine Internetverbindung
Kein Interesse
Als nächstes Autoplay
Für %@ Videos
Tippen Sie während (oder kurz vor) eines Videos auf die Schaltfläche 🎥, um mit der Vorder-, Rück- oder beiden Kameras zu filmen. Die Kamera schaltet sich nur ein, wenn Sie danach fragen.
Während der Nutzung der App
Während der Wiedergabe
Während „%@“
Relevanz
Kleines bewegliches Fenster während der Aufnahme
Schnelle Playlist für Ihr Konto
Am längsten
Am längsten
Plus oder Minus
Neueste
Am häufigsten angesehen
Beliebt
Für dich
Prozent
Privat
@%@s Profil
Wiedergabefortschritt gelöscht.
Schlägt Ihre heruntergeladenen Videos vor, wenn die Verbindung unterbrochen wird
Wird nur auf dem Codebildschirm angeboten
Wird zuerst im 🎥-Menü angeboten. Die Kamera schaltet sich erst ein, wenn Sie auf „Film“ tippen.
Schützen Sie das Öffnen der App
Vorab herunterladen
Vorab-Download (Puffer)
Vorabladen von Miniaturansichten
Einstellungen zurückgesetzt.
Verbindungen vorbereiten…
Download wird vorbereitet…
Vorbereiten…
Warnung vor mobilen Daten
Veröffentlicht am %@
Qualität: %@S
Qualität: 480p (schwache Verbindung)
Qualität: Automatisch
Aufnahmequalität
Shorties Qualität
Download-Qualität
Download-Qualität
Bevorzugte Videoqualität
Wenn Sie ein Video starten, geben Offline-Downloads der Wiedergabe Vorrang und werden dann von selbst fortgesetzt.
Maximale Menge an Videos, die im Voraus heruntergeladen und auf dem Gerät gespeichert werden. Je größer es ist, desto weniger Unterbrechungen gibt es bei einer langsamen Verbindung.
Vier
Sitzung aktualisieren
Aktualisieren Shorties
Verlangsamt während der Wiedergabe
Machen Sie langsamer
Rang
16:9-Ausschnitt aus schwarzen Balken
Suchen
Suchen Sie nach Videos, Stars, Kanälen ...
Vorgeschlagene Suchanfragen
Beginnen Sie noch einmal von vorne
Stellen Sie erneut eine Verbindung zum Internet her, um den Download fortzusetzen.
10 s zurück
Füllen Sie den Bildschirm
Umbenennen
Setzt jedes Video an der letzten Position fort (Schaltfläche „Neu starten“)
Lebenslauf
Von Anfang an fortfahren
Machen Sie dort weiter, wo ich aufgehört habe
Fortsetzen bei %@
Wird fortgesetzt, nachdem die App geschlossen wurde…
Automatischer Lebenslauf
Fortsetzung bei %@ · Beginnen Sie von vorne
Fortsetzung...
Entfernt schwarze Balken auf 4:3-Miniaturansichten
Aus Favoriten entfernen
Aus den Favoriten entfernt
Aus gespeicherten Videos entfernt
Geh zurück
Haptisches Feedback
Nochmals herunterladen
Überprüfen Sie es noch einmal
Korallenrot
Reaktion
Neu
Versuchen Sie es erneut
Einstellungen
VPN-Einstellungen
Zurücksetzen
Einstellungen zurücksetzen
Einstellungen zurücksetzen?
Unerwartete Antwort vom Anmeldeserver.
Instabiles Netzwerk
Ergebnis
Abonnieren
Gilt für eine einzelne Kamera. Bei beiden Kameras: maximal 720p.
Code-Eingabe
Geben Sie zunächst Ihren aktuellen Code ein.
Geben Sie einen %@-stelligen Code ein. Es wird automatisch bestätigt.
Geben Sie einen Begriff ein oder wechseln Sie zu „Konten“, um Stars, Models und Kanäle zu erkunden.
Geben Sie Ihren Code ein, um die App zu öffnen.
Geben Sie Ihren Code ein und tippen Sie dann auf ✓.
Geben Sie Ihre %@-Ziffern erneut ein.
Geben Sie Ihren Code erneut ein und tippen Sie dann auf ✓.
Sparen…
Melden Sie sich an
Melden Sie sich bei einem Konto an
Abmelden
Abmelden?
Melden Sie sich vom Konto ab
Abmelden
Melden Sie sich erneut an
Vorab heruntergeladene Segmente (max. %@)
Sieben
Server: HTTP %@
Server ausgelastet (HTTP %@)
Sitzung und Cookies synchronisiert.
Sitzung abgelaufen – melden Sie sich auf der Registerkarte „Konto“ erneut an.
Dunkel (Thema)
Ton aus
Mikrofonton
Mikrofonton: ein
Mikrofonton: aus
Videoausgabe nicht verfügbar (%@ Kamera).
Subtrahieren
Stars und Models
Folgt der Geräteeinstellung
Löschen
Diese Aufnahme löschen?
Download löschen
Download löschen?
Gespeicherte Videos löschen?
Alle Aufnahmen löschen
Alle Aufnahmen löschen?
Löschen Sie alle Offline-Videos
Alle Offline-Videos löschen?
Tippen Sie auf der Seite eines Videos auf „Offline herunterladen“ (halten Sie gedrückt, um die Qualität auszuwählen). In Shorties: Halten Sie die Mitte des Bildschirms gedrückt › „Offline herunterladen“.\n\nHeruntergeladene Videos werden ohne Verbindung abgespielt.
System
Schlagworte: %@
Videopuffer gelöscht.
Im Trend
Die aktuellen Trends
Testen Sie den Lockrechner
Tippen Sie auf das Video, um seine Seite zu öffnen.
Tippen Sie, um offline abzuspielen. Streichen Sie nach links, um zu löschen. Halten Sie die Taste gedrückt, um weitere Optionen anzuzeigen.
Zum Anhalten tippen
Tippen Sie, um fortzufahren
Immer Lichtmodus
Immer dunkler Modus
Alle
Alle Downloads werden während der Wiedergabe angehalten und dann von selbst fortgesetzt.
Alles löschen
Alles pausieren
Alles fortsetzen
Alles löschen
Alle
Sortieren: %@
Sortieren nach
Drei
Lädt den Rest des Videos im Voraus herunter – ideal für schwache Verbindungen
Der Download von HLS ist auf diesem Gerät nicht möglich.
Download abgebrochen
Download läuft bereits
Download unterbrochen – tippen Sie, um fortzufahren.
Download gestartet · Konto › Offline-Videos
Der Download wurde gestartet. Finden Sie ihn unter „Konto“ > „Offline-Videos“.
Download gelöscht
Downloads während der Wiedergabe
Herunterladen… %@
Herunterladen
Offline herunterladen
Offline herunterladen (%@p)
Heruntergeladen · %@
Ungültige Authentifizierungs-URL.
Ungültige Anmelde-URL.
Ungültige Lieblings-URL.
Ungültige URL
Eins
Während der Wiedergabe kann jeweils nur ein Download mit niedriger Priorität durchgeführt werden.
Einzelverbindung…
Standardmäßig nur HD-Videos
Verwenden Sie zum Anmelden die E-Mail-Adresse Ihres Kontos (nicht Ihren Benutzernamen).
VPN verbunden
VPN verbunden ✓
VPN wurde unterbrochen
VPN getrennt
VPN getrennt · Offline-Videos verfügbar
Externes VPN
Zwei-Faktor-Verifizierung erforderlich.
Bestätigen
Bestätigen Sie den Code
Passcode-Sperre
Passcode-Sperre deaktiviert.
Jetzt sperren
Bitte geben Sie der Playlist einen Titel.
Bitte geben Sie die mit Ihrem Konto verknüpfte E-Mail-Adresse ein (nicht Ihren Benutzernamen).
Bitte geben Sie den Code ein, den Sie erhalten haben.
Bitte geben Sie Ihre E-Mail-Adresse und Ihr Passwort ein.
Leeren Sie die Liste „Gespeichert“.
Bildcache löschen
Videopuffer löschen
Video
Video zur Playlist hinzugefügt
Originalvideo
Große Video- und Kamera-Miniaturansicht
Videoeinschub
Offline-Video
Video nicht verfügbar
Video heruntergeladen
Videos
Originalvideos
Profilvideos
Offline-Videos
Offline-Videos gelöscht.
Offline-Videos, Aufzeichnungen, Miniaturansichten und Cache verschlüsselt (AES-256) mit einem Schlüssel, der im Schlüsselbund dieses iPhones aufbewahrt wird. Neutrale Dateinamen: Beim Durchsuchen der Dateien der App ist nichts lesbar.
Lokale Videos gelöscht.
Videos, Stars, Models, Kanäle…
Lila
Dezimalpunkt
Geschwindigkeit
Wiedergabegeschwindigkeit
Geschwindigkeit und Optionen
Ansicht
Details anzeigen
Sehen Sie sich das Originalvideo an
Profil ansehen
Sehen Sie sich die Originalvideos an (%@)
Sehen Sie sich meine Offline-Videos an
Ihre gespeicherten Videos werden hier angezeigt.\nMelden Sie sich an, um Ihre Kontofavoriten wiederherzustellen.
Ihre lokal gespeicherten Videos und Ihr Passcode bleiben erhalten.
Ihre lokal gespeicherten Videos bleiben erhalten.
Ihr externes VPN wurde gerade getrennt. Ihre Verbindung ist nicht mehr geschützt.
Ihre Verbindung läuft wieder über das VPN.
Sie nutzen kein WLAN. Trotzdem herunterladen?
Sie nutzen kein WLAN. Ein 720p-Video wiegt oft 150 bis 300 MB. Trotzdem herunterladen?
Du bist offline
Sie sind offline – Ihre heruntergeladenen Videos sind weiterhin verfügbar.
Ansichten
Überprüfen…
Überprüfen Sie es beim Start
Schnelles WLAN: nur ein Download mit niedriger Priorität. Schwache Verbindung, Mobilfunk oder Video wird geladen: Angehalten, am Ende der Wiedergabe fortgesetzt.
Null
hinten
Berechnen der verbleibenden Zeit…
calcul'ette prüft, ob ein externes VPN aktiv ist (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN…). Die Prüfung läuft im Hintergrund ab, sobald die App geöffnet wird, also bereits vor dem Entsperren; Die Warnung erscheint direkt nach dem Entsperren. Keine Meldung, wenn das VPN verbunden ist.
Kanäle
schon
spielen
Noch %@ Min. übrig
Noch %@ Minuten, noch %@
%@ ist übrig
%@ Std. %@ übrig
mehr als ein Tag übrig
Video
Videos
Jedes Mal, wenn die App geöffnet wird
Hervorgehoben
Über
Später ansehen
Fehlgeschlagen
Fehlgeschlagen: %@
Die Anmeldung ist fehlgeschlagen.
Die Codeüberprüfung ist fehlgeschlagen.
Der Download ist fehlgeschlagen
Der Stream ist fehlgeschlagen
Fehlgeschlagen – Versuchen Sie es erneut
Konnte nicht schreiben (Speicherplatz?) – tippen Sie, um fortzufahren.
Gleich
Smaragd
Status
VPN-Status
Kontostatus
▶︎ %@ Originalvideos
▶︎ 1 Originalvideo
🔒 Die Kamera und das Mikrofon schalten sich NIEMALS von selbst ein: nur, wenn Sie auf 🎥 „Filmen“ tippen (vor oder während eines Videos). Ein roter REC-Punkt bleibt sichtbar, während sie aktiv sind, und die Aufnahme stoppt automatisch, wenn Sie das Video verlassen, wenn die App in den Hintergrund wechselt oder gesperrt wird. Videos bleiben in der App, verschlüsselt, außerhalb von iCloud, werden niemals ohne Ihre Zustimmung über das Internet gesendet oder zu Fotos hinzugefügt.
🔒 Privat: Nur in der App gespeichert, von iOS verschlüsselt, niemals ohne Ihre Zustimmung über das Internet gesendet oder zu Fotos hinzugefügt und durch die Sperre geschützt.
Schnittstellensprache
Sprache
Übersetzen Sie Videotitel
Videotitel werden über das Internet übersetzt (Google Translate). Der Rest der Schnittstelle wird lokal übersetzt, ohne Verbindung.
Sprache ändern
Bewerben
Angewendete Sprache.
Französisch
System (%@)
Die Schnittstelle wird lokal übersetzt (keine Verbindung erforderlich). Wenn die Option aktiviert ist, können nur Videotitel über das Internet übersetzt werden.
Automatisch
Normal
Pause
Wiedergabeliste
Wiedergabelisten
Vorschläge
Version
Top
Shorties
Shortie
Sterne
"""#,
        "es": #"""
\n%@ disponible en el iPhone
  Miembro  
  🏆 Premiado  
 (no compatible)
 (recomendado)
 Toque ✓ para confirmar.
 · datos reducidos
 · predeterminado
%@ KB/s
%@ MB
%@ MB/s
%@k vistas
%@M vistas
%@ MB
%@ MB/s
%@ GB
%@ (búfer)
%@ suscriptores
%@ mostrado
%@ bloqueado · desliza ↓ para volver a 1×
%@ bloqueado · presiona nuevamente + desliza ↓ por 1×
%@ beta (%@)
%@ dígitos
%@ conexiones
%@ esperando
%@ en progreso
%@ en curso (%@)
%@ en pausa
%@ grabación%@ · %@
%@ será liberado.
%@ será liberado. Esto no se puede deshacer.
%@ de %@ dígitos ingresados
%@ bloqueado · toca para cancelar
%@ vídeo%@
%@ vídeo%@ en la lista · los vídeos sin conexión no se ven afectados
%@ vídeo%@ disponible%@ sin conexión.
%@ vídeo%@ · %@ usado
%@ vídeos
%@ vídeos reproducidos durante la grabación, en orden. Toca un vídeo para abrir su página.
%@ vistas
%@ · %@ — Cuenta › Mis grabaciones
%@ · tiempo de espera agotado
%@ · desliza ↓ para bloquear
%@ · reintentando en %@ s
%@ · toque para pausar
Se liberará %@ elemento%@ · %@.
%@: toca para reanudar.
%@: falló después de %@ intentos, toca para reanudar.
%@p · mantén pulsado para elegir la calidad
1 (apagado)
1 GB (máx.)
1 cámara
iOS 100% nativo · 0 WebView
100 MB
1× · velocidad normal
250 MB
2× bloqueado · presione nuevamente + deslice ↓ para 1×
2× · desliza ↓ para bloquear
480p (ahorro de datos)
500 MB
720p: un buen equilibrio entre calidad y espacio (≈ 150-300 MB durante 10 min).
Suscripciones
Suscrito a %@
Suscrito ✓
Suscriptores
Inicio
Acceso denegado
Acceso a la cámara denegado. Permitirlo en Configuración › calcul'ette › Cámara.
Activar o desactivar el sonido
Añadir
Dirección de correo electrónico de la cuenta
Mostrar vista previa
Mostrar u ocultar la contraseña
No se pudo agregar
El servidor se negó a agregarlo.
Agrega la imagen del video actual a la grabación final.
Añadir a favoritos
Agregar a una lista de reproducción
Añadido a favoritos
Agregado a videos guardados
Agregado a "%@"
Agregado a "Ver más tarde"
Alerta después del desbloqueo si la VPN está desconectada
Alerta si la VPN se cae
Cancelar
Cancelar descarga
Vista previa: mostrado
Vista previa: oculta
Vista previa de la cámara. Toque para ampliar, arrastre para mover.
Apariencia
Después de 1 minuto
Después de 5 minutos
Después de una caída, un error o el cierre de la aplicación, la descarga se reanuda donde se detuvo.
Trasero
Dejar de grabar
Detener la grabación de la cámara
Deténgase al final del vídeo.
No se pudo ensamblar el archivo
Consejo: mantén presionado el lado izquierdo o derecho del video 2 veces y luego deslízalo hacia abajo para bloquearlo.
Al menos %@ dígitos.
No hay Shorties disponible en este momento.
Sin VPN activa
No hay ninguna VPN externa activa (Mullvad, NordVPN, Proton…). Tu conexión no está protegida.
No se encontraron suscripciones en su cuenta.
Nada en esta sección.
Sin grabaciones
Sin grabaciones.
No se encontró ninguna transmisión
No se encontró ningún perfil.
No hay resultados de vídeo. Comprueba tu conexión o prueba con otro término.
No se detectó ningún túnel VPN · toque para verificar nuevamente
Sin conexión a Internet. Descarga vídeos para verlos sin conexión.
No se recibieron datos
No se encontraron sugerencias en este momento.
No hay tendencias disponibles en este momento.
Sin vídeos
No hay vídeos en esta lista de reproducción.
Sin vídeos sin conexión
Sin vídeos sin conexión.
No hay vídeos reproducidos recientemente.\nUn video se agrega al historial solo cuando comienzas a reproducirlo.
No se han observado vídeos
No hay vídeos destacados para esta grabación.
No se encontraron vídeos para este perfil.
También en este vídeo · %@ cuenta%@
Automático (se recomienda 720p)
Automático (según la conexión)
Permitir Face ID / Touch ID
Permitir agregar fotos en Configuración › calcul'ette › Fotos.
Adelante 1 minuto
Adelante 10 s
Frente
Banner "Estás desconectado"
Barras rojas, "Reanudar" y "Continuar viendo"
iOS azul
Botón o token de suscripción no encontrado para este perfil.
🎥 botón en el reproductor
Caché de imágenes borrado.
Calculando el tiempo restante...
Cámara
%@ cámara no disponible.
%@ cámara no encontrada.
Cámara trasera
Cámara frontal
Cámara predeterminada
Cámara durante la reproducción
Categoría
Categoría: %@
Categorías: %@
Este miembro es privado y no acepta suscripciones.
Celular
Esta grabación se realizó sin un video identificado.
Este iPhone no puede filmar con ambas cámaras en este momento.
Cambiar tema
Cada MP4 vídeo se divide en partes descargadas en paralelo. Si el servidor se niega, la aplicación vuelve a una conexión por sí sola y reduce el número si el servidor está saturado. Aplica para las próximas descargas.
Cargando lista de reproducción…
Cargando tus listas de reproducción…
Cargando sugerencias…
Cargando tendencias…
Cargando perfil completo…
Cargando…
Canales
Dígito %@
Cifrado de archivos
Elige un código
Cinco
Luz (tema)
Código en · %@
Código actual
Código de acceso
Código de verificación
Código incorrecto. Intentar otra vez.
Código no válido.
Como una selfie
Cuenta
Cuenta iniciada: %@\nSe conservarán sus videos guardados localmente.
Cuenta cerrada.
Cuentas
Privacidad
Confirma el código
Confirme su código actual para desactivar el bloqueo.
Inicie sesión con el correo electrónico y la contraseña de su cuenta para recuperar sus favoritos, listas de reproducción, suscripciones e historial.
Inicia sesión para acceder a esta sección.
Inicie sesión en su cuenta en la pestaña Cuenta para suscribirse a %@.
Inicie sesión en su cuenta para suscribirse a %@.
Conectado
Iniciaste sesión exitosamente.
Conectado · %@
Iniciar sesión
Iniciando sesión…
No se pudo conectar a la cámara %@.
Conexión no disponible.\nVerifique su red e inténtelo nuevamente.
Conexión lenta, la descarga continúa…
Conexión perdida
Es necesario iniciar sesión
Conexiones por video
Mantiene su contraseña y su cuenta
Continuar
Seguir viendo
Copiar
Copiar enlace
Color de acento
Silencia el sonido de forma predeterminada cuando se abre el reproductor.
Creador
No se pudo crear
Crear (Privado)
Crear (público)
Crea una lista de reproducción privada y agrégale este vídeo.
Bien, te mostraremos menos de esto.
En este vídeo · %@ cuenta%@
En el vídeo final: %@
De nuevo en línea
Pide confirmación antes de descargar sin Wi-Fi
Dos
Disponible sin conexión
Disponible sin conexión ✓
Disponible sin conexión
Disponible sin conexión · sin VPN
Dividir
Datos %@
Datos móviles
Duración %@
Mín. duración: %@ minutos
Duración mínima
Empezar
Empezar en %@
Descifrando el vídeo.
Descifrando ambas cámaras.
Descifrando y combinando ambas cámaras.
Decodificación: %@
Desconectado
Ya disponible en Cuenta › Vídeos sin conexión
Ya disponible sin conexión
Comienza en 480p para evitar interrupciones.
Comienza el vídeo tan pronto como se abre el reproductor.
Cancelar suscripción de %@
Apagado
Apagado: “Película” permanece en el menú (mantenga presionado el centro)
Desbloquear con Face ID o Touch ID
Desbloquear la aplicación
Borrar el progreso de la reproducción
Borrar entrada
Eliminar el último dígito
Efecto espejo (cámara frontal)
Esperando
Esperando (reproducción en curso)
Esperando la red: se reanudará automáticamente
Esperando la red...
En progreso
En cola
En pausa durante la reproducción: se reanudará automáticamente
En pausa · %@
Grabación de %@
Grabación en curso, %@
Grabación no guardada
Grabación guardada
Grabaciones eliminadas.
Guardar
Guardar en Fotos
¿Guardar en Fotos?
Grabar sonido (micrófono)
Guardado en fotos
Ingrese el código de 6 dígitos enviado a %@.
Error
Error HTTP %@
Error de lectura de secuencia
Error de red (%@)
No hay suficiente almacenamiento para filmar (menos de 500 MB libres).
No hay suficiente almacenamiento: libera espacio y luego toca para reanudar.
Requerir el código
No se pudo exportar
Expresión anterior
Favorito
No se pudo agregar favorito: %@
Favorito ✓
Favoritos
Cerrar
Detalles
Archivo cifrado ilegible
Archivo no encontrado: toque para descargar nuevamente.
Archivo descargado no encontrado
Cableado
Película: %@
No se admite filmar con ambas cámaras a la vez en este iPhone (iPhone XS/XR o posterior).
Película durante la reproducción
Película durante la reproducción: la cámara se enciende recién ahora
Filtros
La pantalla se vuelve borrosa al salir de la aplicación.
Hace que el desplazamiento por la cuadrícula sea más fluido
Transmisión de vídeo no disponible.
Mantenga esta velocidad para todos Shorties
Gestos (jugador y Shorties): mantén presionado un lado del video → 2×. Sin soltarte, desliza hacia abajo → 2× bloqueado. Una vez bloqueado, mantener presionado nuevamente no cambia nada; mantén presionado nuevamente y luego desliza hacia abajo → regresa a 1×. Mantenga presionado el menú central → velocidad. Reproductor: toque dos veces izquierda/derecha → −10 s / +10 s (suma), toque dos veces el centro → llene la pantalla. Shorties: desliza hacia la izquierda → perfil del creador.
HD: encendido
HD: apagado
HLS: sin transmisión
Historia
Sin conexión
Sin conexión · no se necesita conexión
Sin conexión · tus vídeos descargados
Ocho
ID de lista de reproducción no válido.
Credenciales no válidas.
Imagen en imagen (PiP)
No se pudo abrir la cámara %@.
No se pudo cargar este perfil.\nTire hacia abajo para intentarlo de nuevo.
No se pudo cargar Shorties.\nComprueba tu conexión.
No se pudo crear la lista de reproducción.
No se pudo acceder al servidor de inicio de sesión.
No se pudo obtener la transmisión del video. %@
Incluir el vídeo visto
Incluya el vídeo visto: %@
Recuadro
Interrumpido por iOS
Token de seguridad no encontrado en la página de inicio de sesión.
La cámara no pudo iniciarse.
La cámara solo se enciende después de que usted elija.
La lista "Guardados" ya está vacía.
La solicitud de autenticación falló.
El vídeo que se está reproduciendo se agrega en vivo a tu grabación (todo permanece en la aplicación). Se aplica a la siguiente grabación.
No se pudo agregar el video.
No se pudo preparar el vídeo.
El vídeo se copiará a la biblioteca de fotos del iPhone: ya no estará protegido por el bloqueo calcul'ette.
El vídeo fue demasiado corto o la cámara fue interrumpida.
Iniciar vídeos silenciados
No se puede encontrar el archivo de este vídeo.
El archivo se divide en partes descargadas al mismo tiempo (como Prism/IDM). Más rápido cuando el servidor limita cada conexión.
No se puede encontrar el archivo.
El modo de ancho de banda bajo (Configuración) fuerza 480p.
El servidor rechazó la operación.
El servidor rechazó el favorito.
El servidor rechaza la descarga pieza por pieza
Reproducción automática
La reproducción sin conexión falló. %@
Error de reproducción
La reproducción falló. %@
Reproducción de vídeo
El %@ vídeo%@ guardado%@ localmente en este dispositivo se eliminará (tus favoritos en línea no se verán afectados).
Ambos
Ambas cámaras
Ambas cámaras: no compatibles con este iPhone
Los dos códigos no coinciden. Empezar de nuevo.
Mejor valorados
Las opciones de reproducción y visualización volverán a sus valores predeterminados. Su contraseña y su cuenta permanecerán intactas.
Lo más visto
Las descargas continúan normalmente.
Los videos descargados se reproducen sin conexión desde Cuenta › Videos sin conexión. Permanecen en la aplicación (invisibles en Fotos), cifrados (AES-256) con nombres neutrales y protegidos por el candado. Descargas inteligentes: continúan en segundo plano, se reanudan solas después de una caída o si se cierra la aplicación y dan prioridad al vídeo que estás viendo (solo uno a la vez con prioridad baja, o en pausa si la conexión es débil). Multiconexión: cada vídeo se descarga en varios trozos a la vez para ir más rápido.
Gratis
Gratis · %@ dígitos
Libera %@
Libera RAM y caché de disco
Enlace copiado
El enlace de suscripción no está disponible para este perfil.
El enlace de la lista de reproducción no está disponible.
Enlace caducado (HTTP %@)
Enlace caducado, se solicita un nuevo enlace
Jugar
Juega desde el principio
Jugar y filmar
Juega sin conexión
Reproduce el vídeo
Longitud del código
Longitud libre: de %@ a %@ dígitos, luego toque ✓. Al abrir la aplicación, también deberás tocar ✓.
Oculta incluso la pantalla de código al iniciar
Ocultarse en el selector de aplicaciones de iOS
Ocultar o mostrar la vista previa
Mis grabaciones
Mis vídeos sin conexión
Pausa
Micrófono denegado: el vídeo se grabará sin sonido.
Mejor valorados
Miniaturas recomendadas · desplazamiento infinito
Modo de ancho de banda bajo
Cambiar contraseña
Modelos
Mi cuenta
Contraseña
Multiplicar
No cambiar nada
Nueve
Nombre de la lista de reproducción
No
No iniciado sesión
No es compatible con este iPhone
No, solo cámara
Calificación
Mín. calificación: %@
Calificación mínima
Nuevo enlace
Nuevo enlace…
Nuevo hoy
Nuevo
Nueva lista de reproducción
Abriendo…
Abrir configuración
Abrir directamente en la Calculadora
Abrir detalles
Abre la página del vídeo
Abre el vídeo
Abrir el perfil de %@
Abra la configuración de VPN de iOS
Página de vídeo: %@.
La página del vídeo no está disponible.
La página de vídeo o el token no están disponibles.
Predeterminado
Configuración
Compartir
Comparte…
Sin conexión
Sin conexión a internet
No interesado
Reproducción automática siguiente
Para %@ vídeos
Durante (o justo antes) un video, toque el botón 🎥 para filmar con la cámara frontal, trasera o ambas. La cámara solo se enciende cuando lo pides.
Mientras usa la aplicación
Durante la reproducción
Durante “%@”
Relevancia
Pequeña ventana móvil durante la grabación.
Lista de reproducción rápida de la cuenta
Más largo
Más largo
Más o menos
Lo más nuevo
Lo más visto
Populares
Para ti
Porcentaje
Privado
Perfil de @%@
Se borró el progreso de la reproducción.
Sugiere tus videos descargados cuando se pierde la conexión.
Ofrecido solo en la pantalla de código
Ofrecido primero en el menú 🎥. La cámara solo se enciende cuando tocas "Película".
Proteger la apertura de la aplicación
Predescarga
Descarga previa (búfer)
Precarga de miniaturas
Restablecer preferencias.
Preparando conexiones…
Preparando descarga…
Preparando…
Avisar sobre datos móviles
Publicado el %@
Calidad: %@p
Calidad: 480p (conexión débil)
Calidad: Automático
Calidad de grabación
Shorties calidad
Calidad de descarga
Calidad de descarga
Calidad de vídeo preferida
Cuando inicias un vídeo, las descargas sin conexión dan prioridad a la reproducción y luego se reanudan por sí solas.
Cantidad máxima de video descargado por adelantado y guardado en el dispositivo. Cuanto mayor sea, menos interrupciones habrá en una conexión lenta.
Cuatro
Actualizar sesión
Actualizar Shorties
Ralentizado durante la reproducción
Más despacio
Rango
Recorte 16:9 de barras negras
Buscar
Busca vídeos, estrellas, canales…
Búsquedas sugeridas
Empezar desde el principio
Vuelva a conectarse a Internet para reanudar esta descarga.
Atrás 10 s
Llena la pantalla
Cambiar nombre
Reanuda cada vídeo en la última posición (botón Comenzar de nuevo)
Currículum
Reanudar desde el principio
Continuar donde lo dejé
Reanudar en %@
Reanudando después de que se cerró la aplicación...
Currículum automático
Reanudar en %@ · Empezar de nuevo
Reanudando...
Elimina barras negras en miniaturas 4:3
Quitar de favoritos
Eliminado de favoritos
Eliminado de videos guardados
Volver
Retroalimentación háptica
Descargar de nuevo
Comprobar de nuevo
Rojo coral
Reacción
Reciente
Inténtalo de nuevo
Configuración
Configuración de VPN
Reiniciar
Restablecer preferencias
¿Restablecer preferencias?
Respuesta inesperada del servidor de inicio de sesión.
Red inestable
Resultado
Suscríbete
Aplica para una sola cámara. Con ambas cámaras: 720p máximo.
Entrada de código
Primero ingrese su código actual.
Ingrese un código de %@ dígitos. Se confirmará automáticamente.
Ingrese un término o cambie a "Cuentas" para explorar estrellas, modelos y canales.
Ingrese su código para abrir la aplicación.
Ingrese su código y luego toque ✓.
Ingrese sus %@ dígitos nuevamente.
Ingrese su código nuevamente y luego toque ✓.
Guardando…
Iniciar sesión
Iniciar sesión en una cuenta
Cerrar sesión
¿Cerrar sesión?
Cerrar sesión en la cuenta
Darse de baja
Iniciar sesión nuevamente
Segmentos predescargados (máx. %@)
Siete
Servidor: HTTP %@
Servidor ocupado (HTTP %@)
Sesión y cookies sincronizadas.
La sesión expiró: inicie sesión nuevamente en la pestaña Cuenta.
Oscuro (tema)
Sonido apagado
Sonido del micrófono
Sonido del micrófono: activado
Sonido del micrófono: apagado
Salida de vídeo no disponible (cámara %@).
Restar
Estrellas y modelos
Sigue la configuración del dispositivo
Eliminar
¿Eliminar esta grabación?
Eliminar descarga
¿Eliminar descarga?
¿Eliminar vídeos guardados?
Eliminar todas las grabaciones
¿Eliminar todas las grabaciones?
Eliminar todos los videos sin conexión
¿Eliminar todos los videos sin conexión?
En la página de un video, toque "Descargar sin conexión" (mantenga presionado para elegir la calidad). En Shorties: mantén presionado el centro de la pantalla › “Descargar sin conexión”.\n\nLos vídeos descargados se reproducen sin conexión.
Sistema
Etiquetas: %@
Búfer de vídeo borrado.
Tendencia
Las tendencias de hoy
Pruebe la calculadora del señuelo
Toca el vídeo para abrir su página.
Toque para jugar sin conexión · deslice hacia la izquierda para eliminar · mantenga presionado para ver más opciones.
Toca para pausar
Toca para reanudar
Modo siempre ligero
Modo siempre oscuro
Todos
Todas las descargas se suspenden durante la reproducción y luego se reanudan por sí solas.
Borrar todo
Pausar todo
Reanudar todo
Eliminar todo
Todos
Ordenar: %@
Ordenar por
Tres
Descarga el resto del vídeo por adelantado: ideal para conexiones débiles
La descarga de HLS no es posible en este dispositivo.
Descarga cancelada
Descarga ya en progreso
Descarga interrumpida: toque para reanudar.
Descarga iniciada · Cuenta › Vídeos sin conexión
Descarga iniciada · encuéntrala en Cuenta › Videos sin conexión
Descargar eliminado
Descargas durante la reproducción
Descargando... %@
Descargar
Descargar sin conexión
Descargar sin conexión (%@p)
Descargado · %@
URL de autenticación no válida.
URL de inicio de sesión no válida.
URL favorita no válida.
URL no válida
Uno
Sólo una descarga a la vez, con prioridad baja, durante la reproducción.
Conexión única…
Vídeos HD solo por defecto
Utilice la dirección de correo electrónico de su cuenta (no su nombre de usuario) para iniciar sesión.
VPN conectada
VPN conectada ✓
VPN caída
VPN desconectada
VPN desconectada · vídeos sin conexión disponibles
VPN externa
Se requiere verificación de dos factores.
Confirmar
Confirma el código
Bloqueo con contraseña
Bloqueo con contraseña desactivado.
Bloquear ahora
Por favor, dale un título a la lista de reproducción.
Ingrese la dirección de correo electrónico vinculada a su cuenta (no su nombre de usuario).
Por favor ingresa el código que recibiste.
Por favor ingrese su dirección de correo electrónico y contraseña.
Vaciar la lista "Guardados"
Borrar caché de imágenes
Borrar buffer de video
Vídeo
Vídeo añadido a la lista de reproducción.
Vídeo original
Video grande + miniatura de cámara
Inserto de video
Vídeo sin conexión
Vídeo no disponible
Vídeo descargado
Vídeos
Vídeos originales
Vídeos de perfil
Vídeos sin conexión
Vídeos sin conexión eliminados.
Vídeos, grabaciones, miniaturas y caché sin conexión cifrados (AES-256) con una clave guardada en el llavero de este iPhone. Nombres de archivos neutros: nada se puede leer al explorar los archivos de la aplicación.
Vídeos locales eliminados.
Vídeos, estrellas, modelos, canales…
Púrpura
Punto decimal
Velocidad
Velocidad de reproducción
Velocidad y opciones
Ver
Ver detalles
Ver el vídeo original
Ver perfil
Ver los vídeos originales (%@)
Ver mis videos sin conexión
Tus videos guardados aparecerán aquí.\nInicia sesión para recuperar los favoritos de tu cuenta.
Se conservarán sus videos guardados localmente y su contraseña.
Se conservarán sus videos guardados localmente.
Tu VPN externa acaba de desconectarse. Tu conexión ya no está protegida.
Tu conexión vuelve a pasar por la VPN.
No estás conectado a Wi-Fi. ¿Descargar de todos modos?
No estás conectado a Wi-Fi. Un vídeo de 720p suele pesar entre 150 y 300 MB. ¿Descargar de todos modos?
Estás desconectado
Estás desconectado: tus videos descargados todavía están disponibles.
Vistas
Comprobando…
Comprobar en el lanzamiento
Wi-Fi rápido: solo una descarga con prioridad baja. Conexión débil, celular o cargando video: pausado, reanudado al final de la reproducción.
Cero
trasero
calculando el tiempo restante...
calcul'ette comprueba que una VPN externa esté activa (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN…). La verificación se ejecuta en segundo plano tan pronto como se abre la aplicación, incluso antes de desbloquearla; la alerta aparece justo después del desbloqueo. No hay mensaje si la VPN está conectada.
canales
ya
jugando
Quedan %@ minutos
Quedan %@ minutos: %@ s
%@ queda
%@ queda %@
queda más de un día
vídeo
vídeos
Cada vez que se abre la aplicación
Destacado
Acerca de
Ver más tarde
Fallido
Error: %@
Error al iniciar sesión.
La verificación del código falló.
Descarga fallida
La transmisión falló
Error: inténtalo de nuevo
No se pudo escribir (¿espacio de almacenamiento?): toque para reanudar.
Igual
Esmeralda
Estado
Estado de VPN
Estado de la cuenta
▶︎ %@ vídeos originales
▶︎ 1 vídeo original
🔒 La cámara y el micrófono NUNCA se encienden solos: solo cuando tocas 🎥 “Película” (antes o durante un video). Un punto REC rojo permanece visible mientras están activos y la grabación se detiene automáticamente si abandonas el video, si la aplicación pasa a segundo plano o se bloquea. Los videos permanecen en la aplicación, cifrados, fuera de iCloud, nunca se envían a través de Internet ni se agregan a Fotos sin su consentimiento.
🔒 Privado: almacenado solo en la aplicación, cifrado por iOS, nunca enviado a través de Internet ni agregado a Fotos sin su consentimiento y protegido por candado.
Idioma de la interfaz
Idioma
Traducir títulos de vídeos
Los títulos de los vídeos se traducen a través de Internet (Google Translate). El resto de la interfaz se traduce localmente, sin conexión.
Cambiar idioma
Aplicar
Lenguaje aplicado.
Francés
Sistema (%@)
La interfaz se traduce localmente (no se necesita conexión). Sólo los títulos de los vídeos se pueden traducir a través de Internet si la opción está activada.
Automático
Normales
Pausa
Lista de reproducción
Listas de reproducción
Sugerencias
Versión
Arriba
Shorties
Shortie
Estrellas
"""#,
        "it": #"""
\n%@ disponibile su iPhone
  Membro  
  🏆 Pluripremiato  
 (non supportato)
 (consigliato)
 Tocca ✓ per confermare.
 · dati ridotti
 · predefinito
%@ KB/s
%@ MB
%@ MB/s
%@k visualizzazioni
%@M visualizzazioni
%@ MB
%@ MB/s
%@ GB
%@ (buffer)
%@ abbonati
%@ mostrato
%@ bloccato · scorrere ↓ per tornare a 1×
%@ bloccato · premere nuovamente + scorrere ↓ per 1×
%@ versione beta (%@)
%@ cifre
%@ connessioni
%@ in attesa
%@ in corso
%@ in corso (%@)
%@ in pausa
%@ registrazione%@ · %@
%@ verrà liberato.
%@ verrà liberato. Questa operazione non può essere annullata.
%@ di %@ cifre immesse
%@ bloccato · tocca per annullare
%@video%@
%@ video%@ nell'elenco · i video offline non sono interessati
%@ video%@ disponibile%@ senza connessione.
%@ video%@ · %@ utilizzato
%@ video
%@ video riprodotti durante la registrazione, in ordine. Tocca un video per aprire la relativa pagina.
%@ visualizzazioni
%@ · %@ — Account › Le mie registrazioni
%@ · scaduto
%@ · scorri ↓ per bloccare
%@ · nuovo tentativo tra %@ s
%@ · tocca per mettere in pausa
%@ elemento%@ · %@ verrà liberato.
%@: tocca per riprendere.
%@: errore dopo %@ tentativi, tocca per riprendere.
%@p · tieni premuto per scegliere la qualità
1 (spento)
1 GB (massimo)
1 fotocamera
iOS nativo al 100% · 0 WebView
100 MB
1× · velocità normale
250 MB
bloccato 2× · premere nuovamente + scorrere ↓ per 1×
2× · scorrere ↓ per bloccare
480p (risparmio dati)
500 MB
720p: un buon equilibrio tra qualità e spazio (≈ 150–300 MB per 10 minuti).
Abbonamenti
Iscritto a %@
Iscritto ✓
Abbonati
Casa
Accesso negato
Accesso alla telecamera negato. Consentilo in Impostazioni › calcul'ette › Fotocamera.
Attiva o disattiva l'audio
Aggiungi
Indirizzo e-mail dell'account
Mostra anteprima
Mostra o nascondi la password
Impossibile aggiungere
Il server ha rifiutato di aggiungerlo.
Aggiunge l'immagine del video corrente alla registrazione finale.
Aggiungi ai preferiti
Aggiungi a una playlist
Aggiunto ai preferiti
Aggiunto ai video salvati
Aggiunto a "%@"
Aggiunto a “Guarda più tardi”
Avviso dopo lo sblocco se la VPN è disconnessa
Avvisa se la VPN cade
Annulla
Annulla il download
Anteprima: mostrata
Anteprima: nascosta
Anteprima della fotocamera. Tocca per ingrandire, trascina per spostare.
Aspetto
Dopo 1 minuto
Dopo 5 minuti
Dopo un abbandono, un errore o la chiusura dell'app, il download riprende dal punto in cui si era interrotto.
Posteriore
Interrompi la registrazione
Interrompe la registrazione della videocamera
Fermati alla fine del video
Impossibile assemblare il file
Suggerimento: tieni premuto il lato sinistro o destro del video per 2×, quindi scorri verso il basso per bloccarlo.
Almeno %@ cifre.
Nessun Shorties disponibile al momento.
Nessuna VPN attiva
Nessuna VPN esterna attiva (Mullvad, NordVPN, Proton…). La tua connessione non è protetta.
Nessun abbonamento trovato nel tuo account.
Niente in questa sezione.
Nessuna registrazione
Nessuna registrazione.
Nessun flusso trovato
Nessun profilo trovato.
Nessun risultato video. Controlla la connessione o prova un altro termine.
Nessun tunnel VPN rilevato · toccare per verificare nuovamente
Nessuna connessione Internet. Scarica video per guardarli offline.
Nessun dato ricevuto
Nessun suggerimento trovato in questo momento.
Nessuna tendenza disponibile al momento.
Nessun video
Nessun video in questa playlist.
Nessun video offline
Nessun video offline.
Nessun video riprodotto di recente.\nUn video viene aggiunto alla cronologia solo quando inizi a riprodurlo.
Nessun video annotato
Nessun video annotato per questa registrazione
Nessun video trovato per questo profilo.
Anche in questo video · %@ account%@
Automatico (consigliato 720p)
Automatico (in base alla connessione)
Consenti Face ID / Touch ID
Consenti l'aggiunta di foto in Impostazioni › calcul'ette › Foto.
Avanti 1 minuto
Avanti 10 secondi
Fronte
Banner "Sei offline".
Barre rosse, “Riprendi” e “Continua a guardare”
iOS Blu
Pulsante o token Iscriviti non trovato per questo profilo.
🎥 pulsante nel lettore
Cache delle immagini cancellata.
Calcolo del tempo rimanente…
Fotocamera
%@ fotocamera non disponibile.
%@ fotocamera non trovata.
Fotocamera posteriore
Fotocamera frontale
Fotocamera predefinita
Fotocamera durante la riproduzione
Categoria
Categoria: %@
Categorie: %@
Questo membro è privato e non accetta abbonamenti.
Cellulare
Questa registrazione è stata effettuata senza un video identificato.
Al momento questo iPhone non può filmare con entrambe le fotocamere.
Cambia tema
Ogni video MP4 è suddiviso in parti scaricate in parallelo. Se il server rifiuta, l'app torna da sola a una connessione e abbassa il numero se il server è saturo. Si applica ai prossimi download.
Caricamento playlist…
Caricamento delle tue playlist…
Caricamento suggerimenti…
Caricamento tendenze…
Caricamento profilo completo…
Caricamento…
Canali
Cifra %@
Crittografia dei file
Scegli un codice
Cinque
Luce (tema)
Codice su · %@
Codice attuale
Codice di accesso
Codice di verifica
Codice sbagliato. Riprova.
Codice non valido.
Come un selfie
Conto
Account registrato: %@\nI tuoi video salvati localmente verranno conservati.
Account disconnesso.
Conti
Privacy
Conferma il codice
Conferma il tuo codice attuale per disattivare il blocco.
Accedi con l'e-mail e la password del tuo account per recuperare i tuoi preferiti, playlist, abbonamenti e cronologia.
Registrati per accedere a questa sezione.
Accedi al tuo account nella scheda Account per iscriverti a %@.
Accedi al tuo account per iscriverti a %@.
Connesso
Accesso effettuato con successo.
Connesso · %@
Accedi
Accesso…
Impossibile connettersi alla fotocamera %@.
Connessione non disponibile.\nControlla la tua rete e riprova.
Connessione lenta, il download continua...
Connessione persa
È richiesto l'accesso
Connessioni per video
Conserva il tuo passcode e il tuo account
Continua
Continua a guardare
Copia
Copia collegamento
Colore accento
Disattiva l'audio per impostazione predefinita all'apertura del lettore
Creatore
Impossibile creare
Crea (privato)
Crea (pubblico)
Crea una playlist privata e aggiungici questo video.
OK, ti mostreremo meno di questo.
In questo video · %@ account%@
Nel video finale: %@
Di nuovo in linea
Chiede conferma prima di scaricare senza Wi-Fi
Due
Disponibile offline
Disponibile offline ✓
Disponibile offline
Disponibile offline · nessuna VPN
Dividere
Dati %@
Dati mobili
Durata %@
Minimo durata: %@ min
Durata minima
Inizia
Inizia alle %@
Decifrare il video.
Decifrare entrambe le fotocamere.
Decifrare e combinare entrambe le fotocamere.
Decodifica: %@
Disconnesso
Già disponibile in Account › Video offline
Già disponibile offline
Inizia a 480p per evitare interruzioni
Avvia il video non appena si apre il lettore
Annullata l'iscrizione a %@
Spento
Spento: “Film” rimane nel menu (tieni premuto il centro)
Sblocca con Face ID o Touch ID
Sblocca l'app
Cancella l'avanzamento della riproduzione
Cancella immissione
Elimina l'ultima cifra
Effetto specchio (fotocamera frontale)
In attesa
In attesa (riproduzione in corso)
In attesa della rete: riprenderà automaticamente
In attesa della rete...
In corso
In coda
In pausa durante la riproduzione: riprenderà automaticamente
In pausa · %@
Registrazione di %@
Registrazione in corso, %@
Registrazione non salvata
Registrazione salvata
Registrazioni cancellate.
Salva
Salva in Foto
Salvare in Foto?
Registra l'audio (microfono)
Salvato in Foto
Inserisci il codice di 6 cifre inviato a %@.
Errore
Errore HTTP %@
Errore di lettura del flusso
Errore di rete (%@)
Spazio di archiviazione insufficiente per filmare (meno di 500 MB liberi).
Spazio di archiviazione insufficiente: libera spazio, quindi tocca per riprendere.
Richiedi il codice
Impossibile esportare
Espressione precedente
Preferito
Impossibile aggiungere preferito: %@
Preferito ✓
Preferiti
Chiudi
Dettagli
File crittografato illeggibile
File non trovato: tocca per scaricarlo di nuovo.
File scaricato non trovato
Cablato
Pellicola: %@
Le riprese con entrambe le fotocamere contemporaneamente non sono supportate su questo iPhone (iPhone XS/XR o successivo).
Film durante la riproduzione
Film durante la riproduzione: la fotocamera si accende solo adesso
Filtri
Sfoca lo schermo quando esci dall'app
Rende lo scorrimento della griglia più fluido
Flusso video non disponibile.
Mantieni questa velocità per tutti Shorties
Gesti (lettore e Shorties): tieni un lato del video → 2×. Senza lasciare andare, scorri verso il basso → 2× bloccato. Una volta bloccato, tenerlo premuto nuovamente non cambia nulla; tieni premuto di nuovo quindi scorri verso il basso → torna a 1×. Tieni premuto il tasto centrale → menu rapido. Giocatore: tocca due volte sinistra/destra → −10 s / +10 s (somma), tocca due volte il centro → riempi lo schermo. Shorties: scorri verso sinistra → profilo dell'autore.
HD: acceso
HD: spento
HLS: nessun flusso
Storia
Non in linea
Offline · nessuna connessione necessaria
Offline · i tuoi video scaricati
Otto
ID playlist non valido.
Credenziali non valide.
Immagine nell'immagine (PiP)
Impossibile aprire la fotocamera %@.
Impossibile caricare questo profilo.\nTirare verso il basso per riprovare.
Impossibile caricare Shorties.\nControlla la tua connessione.
Impossibile creare la playlist.
Impossibile raggiungere il server di accesso.
Impossibile ottenere lo streaming video. %@
Includi il video guardato
Includi il video guardato: %@
Inserto
Interrotto da iOS
Token di sicurezza non trovato nella pagina di accesso.
Impossibile avviare la fotocamera.
La fotocamera si accende solo dopo la tua scelta.
L'elenco "Salvati" è già vuoto.
La richiesta di autenticazione non è riuscita.
Il video riprodotto viene aggiunto in tempo reale alla tua registrazione (tutto rimane nell'app). Si applica alla registrazione successiva.
Impossibile aggiungere il video.
Non è stato possibile preparare il video.
Il video verrà copiato nella libreria foto dell'iPhone: non sarà più protetto dal blocco calcul'ette.
Il video era troppo breve o la telecamera era interrotta.
Avvia i video disattivati
Impossibile trovare il file di questo video.
Il file viene suddiviso in parti scaricate contemporaneamente (come Prism/IDM). Più veloce quando il server limita ogni connessione.
Impossibile trovare il file.
La modalità a larghezza di banda ridotta (Impostazioni) impone 480p.
Il server ha rifiutato l'operazione.
Il server ha rifiutato il preferito.
Il server rifiuta il download pezzo per pezzo
Riproduzione automatica
La riproduzione offline non è riuscita. %@
La riproduzione non è riuscita
La riproduzione non è riuscita. %@
Riproduzione video
Il %@ video%@ salvato%@ localmente su questo dispositivo verrà rimosso (i tuoi preferiti online non saranno interessati).
Entrambi
Entrambe le fotocamere
Entrambe le fotocamere: non supportate su questo iPhone
I due codici non corrispondono. Ricominciare.
I più votati
Le opzioni di riproduzione e visualizzazione torneranno ai valori predefiniti. Il tuo passcode e il tuo account rimarranno intatti.
I più visti
I download continuano normalmente.
I video scaricati vengono riprodotti senza connessione dall'Account › Video offline. Rimangono nell'app (invisibili in Foto), crittografati (AES-256) con nomi neutri e protetti dal lucchetto. Download intelligenti: continuano in background, riprendono da soli dopo un'interruzione o se l'app viene chiusa, e danno priorità al video che stai guardando (solo uno alla volta a bassa priorità, o in pausa se la connessione è debole). Connessione multipla: ogni video viene scaricato in più parti contemporaneamente per andare più veloce.
Gratuito
Libero · %@ cifre
Libera %@
Libera RAM e cache del disco
Collegamento copiato
Link di iscrizione non disponibile per questo profilo.
Collegamento alla playlist non disponibile.
Collegamento scaduto (HTTP %@)
Collegamento scaduto, nuovo collegamento richiesto
Gioca
Gioca dall'inizio
Gioca e filma
Gioca offline
Riproduci il video
Lunghezza del codice
Lunghezza libera: da %@ a %@ cifre, quindi toccare ✓. Quando apri l'app, dovrai anche toccare ✓.
Nasconde anche la schermata del codice al momento del lancio
Nasconditi nel commutatore dell'app iOS
Nascondi o mostra l'anteprima
Le mie registrazioni
I miei video offline
Pausa
Microfono negato: il video verrà registrato senza audio.
I più votati
Miniature consigliate · scorrimento infinito
Modalità a larghezza di banda ridotta
Cambia codice di accesso
Modelli
Il mio conto
Parola d'ordine
Moltiplicare
Non cambiare nulla
Nove
Nome della playlist
No
Non ho effettuato l'accesso
Non supportato su questo iPhone
No, solo fotocamera
Valutazione
Minimo valutazione: %@
Voto minimo
Nuovo collegamento
Nuovo collegamento...
Nuovo oggi
Nuovo
Nuova playlist
Apertura…
Apri Impostazioni
Apri direttamente sulla Calcolatrice
Apri i dettagli
Apri la pagina del video
Apri il filmato
Apri il profilo di %@
Apri le impostazioni VPN iOS
Pagina video: %@.
Pagina video non disponibile.
Pagina video o token non disponibile.
Predefinito
Impostazioni
Condividi
Condividi…
Nessuna connessione
Nessuna connessione Internet
Non interessato
Riproduzione automatica successiva
Per %@ video
Durante (o subito prima) un video, tocca il pulsante 🎥 per filmare con la fotocamera anteriore, posteriore o entrambe. La fotocamera si accende solo quando lo chiedi.
Durante l'utilizzo dell'app
Durante la riproduzione
Durante "%@"
Rilevanza
Piccola finestra mobile durante la registrazione
Playlist rapida dell'account
Il più lungo
Il più lungo
Più o meno
Più recente
I più visti
Popolare
Per te
Percentuale
Privato
Il profilo di @%@
L'avanzamento della riproduzione è stato cancellato.
Suggerisce i video scaricati quando la connessione viene persa
Offerto solo nella schermata del codice
Offerto per primo nel menù 🎥. La fotocamera si accende solo quando tocchi "Film".
Proteggi l'apertura dell'app
Pre-scaricamento
Pre-download (buffer)
Precaricamento delle miniature
Ripristino delle preferenze.
Preparazione delle connessioni…
Preparazione download…
Preparazione…
Avvisa sui dati mobili
Pubblicato il %@
Qualità: %@p
Qualità: 480p (connessione debole)
Qualità: automatica
Qualità di registrazione
Shorties qualità
Scarica la qualità
Scarica la qualità
Qualità video preferita
Quando avvii un video, i download offline danno la priorità alla riproduzione e poi riprendono da soli.
Quantità massima di video scaricata in anticipo e conservata sul dispositivo. Più è grande, minori saranno le interruzioni su una connessione lenta.
Quattro
Aggiorna sessione
Aggiorna Shorties
Rallentato durante la riproduzione
Rallenta
Rango
Ritaglio 16:9 di barre nere
Cerca
Cerca video, star, canali...
Ricerche suggerite
Ricominciare dall'inizio
Riconnettiti a Internet per riprendere il download.
Indietro di 10 secondi
Riempi lo schermo
Rinominare
Riprende ogni video dall'ultima posizione (pulsante Ricomincia)
Riprendi
Riprendere dall'inizio
Riprendi da dove avevo interrotto
Riprendi alle %@
Ripresa dopo la chiusura dell'app…
Riprendi automatico
Ripresa alle %@ · Ricomincia da capo
Riprendendo...
Rimuove le barre nere sulle miniature 4:3
Rimuovi dai preferiti
Rimosso dai preferiti
Rimosso dai video salvati
Torna indietro
Feedback tattile
Scarica di nuovo
Controlla di nuovo
Rosso corallo
Reazione
Recente
Riprova
Impostazioni
Impostazioni VPN
Ripristina
Reimposta le preferenze
Reimpostare le preferenze?
Risposta imprevista dal server di accesso.
Rete instabile
Risultato
Iscriviti
Si applica a una singola fotocamera. Con entrambe le fotocamere: massimo 720p.
Inserimento del codice
Per prima cosa inserisci il tuo codice attuale.
Inserisci un codice di %@ cifre. Verrà confermato automaticamente.
Inserisci un termine o passa a "Account" per esplorare star, modelli e canali.
Inserisci il tuo codice per aprire l'app.
Inserisci il tuo codice quindi tocca ✓.
Inserisci nuovamente le tue %@ cifre.
Inserisci nuovamente il codice, quindi tocca ✓.
Salvataggio…
Accedi
Accedi a un account
Esci
Uscire?
Esci dall'account
Annulla l'iscrizione
Accedi di nuovo
Segmenti pre-scaricati (max %@)
Sette
Server: HTTP %@
Server occupato (HTTP %@)
Sessione e cookie sincronizzati.
Sessione scaduta: accedi nuovamente nella scheda Account.
Scuro (tema)
Suono disattivato
Suono del microfono
Suono del microfono: attivo
Suono del microfono: spento
Uscita video non disponibile (%@ telecamera).
Sottrarre
Stelle e modelle
Segue l'impostazione del dispositivo
Elimina
Eliminare questa registrazione?
Elimina download
Eliminare il download?
Eliminare i video salvati?
Elimina tutte le registrazioni
Eliminare tutte le registrazioni?
Elimina tutti i video offline
Eliminare tutti i video offline?
Nella pagina di un video, tocca "Scarica offline" (tieni premuto per scegliere la qualità). In Shorties: tieni premuto il centro dello schermo › “Scarica offline”.\n\nI video scaricati vengono riprodotti senza connessione.
Sistema
Tag: %@
Buffer video cancellato.
Tendenza
Le tendenze di oggi
Prova il calcolatore dell'esca
Tocca il video per aprire la relativa pagina.
Tocca per giocare offline · scorri verso sinistra per eliminare · tieni premuto per ulteriori opzioni.
Tocca per mettere in pausa
Tocca per riprendere
Modalità sempre luminosa
Modalità sempre oscura
Tutto
Tutti i download vengono sospesi durante la riproduzione, quindi riprendono da soli.
Cancella tutto
Metti tutto in pausa
Riprendi tutto
Elimina tutto
Tutto
Ordina: %@
Ordina per
Tre
Scarica il resto del video in anticipo: ideale per connessioni deboli
Il download di HLS non è possibile su questo dispositivo.
Download annullato
Download già in corso
Download interrotto: tocca per riprendere.
Download avviato · Account › Video offline
Download avviato · lo trovi in Account › Video offline
Download eliminato
Download durante la riproduzione
Download in corso... %@
Scarica
Scarica offline
Scarica offline (%@p)
Scaricato · %@
URL di autenticazione non valido.
URL di accesso non valido.
URL preferito non valido.
URL non valido
Uno
Un solo download alla volta, a bassa priorità, durante la riproduzione.
Connessione singola...
Solo video HD per impostazione predefinita
Utilizza l'indirizzo email del tuo account (non il tuo nome utente) per accedere.
VPN connessa
VPN connessa ✓
VPN interrotta
VPN disconnessa
VPN disconnessa · video offline disponibili
VPN esterna
È richiesta la verifica a due fattori.
Conferma
Conferma il codice
Blocco con codice
Blocco con codice disattivato.
Blocca adesso
Dai un titolo alla playlist.
Inserisci l'indirizzo email collegato al tuo account (non il tuo nome utente).
Inserisci il codice che hai ricevuto.
Inserisci il tuo indirizzo email e la password.
Svuota l'elenco "Salvati".
Cancella la cache delle immagini
Cancella buffer video
Video
Video aggiunto alla playlist
Video originale
Video grande + miniatura della fotocamera
Inserto video
Video offline
Video non disponibile
Video scaricato
Video
Video originali
Video del profilo
Video offline
Video offline eliminati.
Video offline, registrazioni, miniature e cache crittografati (AES-256) con una chiave conservata nel portachiavi di questo iPhone. Nomi dei file neutri: nulla è leggibile sfogliando i file dell'app.
Video locali eliminati.
Video, star, modelle, canali...
Viola
Punto decimale
Velocità
Velocità di riproduzione
Velocità e opzioni
Visualizza
Visualizza i dettagli
Guarda il video originale
Visualizza profilo
Visualizza i video originali (%@)
Guarda i miei video offline
I tuoi video salvati verranno visualizzati qui.\nAccedi per ripristinare i preferiti del tuo account.
I tuoi video salvati localmente e il tuo passcode verranno conservati.
I tuoi video salvati localmente verranno conservati.
La tua VPN esterna si è appena disconnessa. La tua connessione non è più protetta.
La tua connessione passa nuovamente attraverso la VPN.
Non sei connesso al Wi-Fi. Scaricarlo comunque?
Non sei connesso al Wi-Fi. Un video a 720p pesa spesso dai 150 ai 300 MB. Scaricarlo comunque?
Sei offline
Sei offline: i video scaricati sono ancora disponibili.
Viste
Controllo…
Controllo al lancio
Wi-Fi veloce: solo un download a bassa priorità. Connessione debole, cellulare o caricamento video: messo in pausa, ripreso al termine della riproduzione.
Zero
posteriore
calcolo del tempo rimanente...
calcul'ette verifica che sia attiva una VPN esterna (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN…). Il controllo viene eseguito in background non appena l'app si apre, anche prima dello sblocco; l'avviso appare subito dopo lo sblocco. Nessun messaggio se la VPN è connessa.
canali
già
giocando
%@ minuti rimasti
Mancano %@ minuti e %@
Restano %@
%@ h %@ rimaste
manca più di un giorno
video
video
Ogni volta che si apre l'app
In primo piano
Circa
Guarda più tardi
Fallito
Non riuscito: %@
Accesso non riuscito.
La verifica del codice non è riuscita.
Download non riuscito
Lo streaming non è riuscito
Non riuscito: riprova
Impossibile scrivere (spazio di archiviazione?): tocca per riprendere.
Uguali
Smeraldo
Stato
Stato della VPN
Stato dell'account
▶︎ %@ video originali
▶︎ 1 video originale
🔒 La fotocamera e il microfono non si accendono MAI da soli: solo quando tocchi 🎥 "Film" (prima o durante un video). Un punto REC rosso rimane visibile mentre sono attivi e la registrazione si interrompe automaticamente se esci dal video, se l'app va in background o si blocca. I video rimangono nell'app, crittografati, fuori da iCloud, mai inviati su Internet o aggiunti a Foto senza il tuo consenso.
🔒 Privato: archiviato solo nell'app, crittografato da iOS, mai inviato su Internet o aggiunto a Foto senza il tuo consenso e protetto dal blocco.
Linguaggio dell'interfaccia
Lingua
Traduci i titoli dei video
I titoli dei video vengono tradotti su Internet (Google Translate). Il resto dell'interfaccia è tradotto localmente, senza connessione.
Cambia lingua
Applicare
Lingua applicata.
Francese
Sistema (%@)
L'interfaccia è tradotta localmente (non è necessaria alcuna connessione). Solo i titoli video possono essere tradotti su Internet se l'opzione è attivata.
Automatico
Normale
Pausa
Playlist
Playlist
Suggerimenti
Versione
In alto
Shorties
Shortie
Stelle
"""#,
        "pt": #"""
\n%@ disponível no iPhone
  Membro  
  🏆 Premiado  
 (não suportado)
 (recomendado)
 Toque em ✓ para confirmar.
 · dados reduzidos
 · padrão
%@ KB/s
%@ MB
%@ MB/s
%@mil visualizações
%@M de visualizações
%@ MB
%@ MB/s
%@ GB
%@ (buffer)
%@ assinantes
%@ mostrado
%@ bloqueado · deslize ↓ para retornar a 1×
%@ bloqueado · pressione novamente + deslize ↓ por 1×
%@ beta (%@)
%@ dígitos
%@ conexões
%@ esperando
%@ em andamento
%@ em andamento (%@)
%@ pausado
%@ gravação%@ · %@
%@ será liberado.
%@ será liberado. Isto não pode ser desfeito.
%@ de %@ dígitos inseridos
%@ bloqueado · toque para cancelar
%@ vídeo%@
%@ vídeo%@ na lista · vídeos off-line não são afetados
%@ vídeo%@ disponível%@ sem conexão.
%@ vídeo%@ · %@ usado
%@ vídeos
%@ vídeos reproduzidos durante a gravação, em ordem. Toque em um vídeo para abrir sua página.
%@ visualizações
%@ · %@ — Conta › Minhas gravações
%@ · expirou
%@ · deslize ↓ para bloquear
%@ · tentando novamente em %@ s
%@ · toque para pausar
%@ item%@ · %@ será liberado.
%@ — toque para continuar.
%@ — falhou após %@ tentativas, toque para retomar.
%@p · segure para escolher a qualidade
1 (desligado)
1GB (máx.)
1 câmera
iOS 100% nativo · 0 WebView
100 MB
1× · velocidade normal
250 MB
2× bloqueado · pressione novamente + deslize ↓ por 1×
2× · deslize ↓ para bloquear
480p (economia de dados)
500 MB
720p: um bom equilíbrio entre qualidade e espaço (≈ 150–300 MB por 10 min).
Assinaturas
Inscrito em %@
Inscrito ✓
Assinantes
Página inicial
Acesso negado
Acesso à câmera negado. Permita em Configurações › calcul'ette › Câmera.
Ativar ou desativar o som
Adicionar
Endereço de e-mail da conta
Mostrar visualização
Mostrar ou ocultar a senha
Não foi possível adicionar
O servidor se recusou a adicioná-lo.
Adiciona a imagem do vídeo atual à gravação final.
Adicionar aos favoritos
Adicionar a uma lista de reprodução
Adicionado aos favoritos
Adicionado aos vídeos salvos
Adicionado a “%@”
Adicionado a “Assistir mais tarde”
Alerta após desbloquear se a VPN estiver desconectada
Alertar se a VPN cair
Cancelar
Cancelar download
Visualização: mostrada
Visualização: oculta
Visualização da câmera. Toque para ampliar, arraste para mover.
Aparência
Depois de 1 minuto
Depois de 5 minutos
Após uma desistência, erro ou fechamento do aplicativo, o download é retomado de onde parou.
Traseira
Pare de gravar
Pare a gravação da câmera
Pare no final do vídeo
Não foi possível montar o arquivo
Dica: segure o lado esquerdo ou direito do vídeo por 2× e deslize para baixo para bloqueá-lo.
Pelo menos %@ dígitos.
Nenhum Shorties disponível no momento.
Nenhuma VPN ativa
Nenhuma VPN externa ativa (Mullvad, NordVPN, Proton…). Sua conexão não está protegida.
Nenhuma assinatura encontrada em sua conta.
Nada nesta seção.
Sem gravações
Sem gravações.
Nenhum fluxo encontrado
Nenhum perfil encontrado.
Nenhum resultado de vídeo. Verifique sua conexão ou tente outro termo.
Nenhum túnel VPN detectado · toque para verificar novamente
Sem conexão com a internet. Baixe vídeos para assisti-los offline.
Nenhum dado recebido
Nenhuma sugestão encontrada no momento.
Nenhuma tendência disponível no momento.
Nenhum vídeo
Não há vídeos nesta playlist.
Nenhum vídeo off-line
Sem vídeos off-line.
Nenhum vídeo reproduzido recentemente.\nUm vídeo é adicionado ao histórico somente quando você começa a reproduzi-lo.
Nenhum vídeo anotado
Nenhum vídeo anotado para esta gravação
Nenhum vídeo encontrado para este perfil.
Também neste vídeo · %@ conta%@
Automático (720p recomendado)
Automático (com base na conexão)
Permitir Face ID/Touch ID
Permitir adicionar fotos em Configurações › calcul'ette › Fotos.
Avançar 1 minuto
Avançar 10 s
Frente
Banner “Você está off-line”
Barras vermelhas, “Retomar” e “Continuar assistindo”
iOS Azul
Botão de inscrição ou token não encontrado para este perfil.
🎥 botão no player
Cache de imagens limpo.
Calculando o tempo restante…
Câmera
%@ câmera indisponível.
%@ câmera não encontrada.
Câmera traseira
Câmera frontal
Câmera padrão
Câmera durante a reprodução
Categoria
Categoria: %@
Categorias: %@
Este membro é privado e não aceita assinaturas.
Celular
Esta gravação foi feita sem vídeo identificado.
Este iPhone não pode filmar com ambas as câmeras no momento.
Alterar tema
Cada vídeo MP4 é dividido em partes baixadas em paralelo. Se o servidor recusar, o aplicativo volta para uma conexão sozinho e diminui o número se o servidor estiver saturado. Aplica-se aos próximos downloads.
Carregando lista de reprodução…
Carregando suas playlists…
Carregando sugestões…
Carregando tendências…
Carregando perfil completo…
Carregando…
Canais
Dígito %@
Criptografia de arquivo
Escolha um código
Cinco
Luz (tema)
Código em · %@
Código atual
Senha
Código de verificação
Código errado. Tente novamente.
Código inválido.
Como uma selfie
Conta
Conta conectada: %@\nSeus vídeos salvos localmente serão mantidos.
Conta desconectada.
Contas
Privacidade
Confirme o código
Confirme seu código atual para desligar o bloqueio.
Faça login com o e-mail e a senha da sua conta para recuperar seus favoritos, playlists, assinaturas e histórico.
Faça login para acessar esta seção.
Faça login em sua conta na guia Conta para assinar %@.
Faça login em sua conta para assinar %@.
Conectado
Login realizado com sucesso.
Conectado · %@
Faça login
Fazendo login…
Não foi possível conectar-se à câmera %@.
Conexão indisponível.\nVerifique sua rede e tente novamente.
Conexão lenta, o download continua…
Conexão perdida
É necessário fazer login
Conexões por vídeo
Mantém sua senha e sua conta
Continuar
Continuar assistindo
Copiar
Copiar link
Cor de destaque
Silencia o som por padrão quando o player abre
Criador
Não foi possível criar
Criar (Privado)
Criar (Público)
Crie uma lista de reprodução privada e adicione este vídeo a ela.
OK, mostraremos menos disso.
Neste vídeo · %@ conta%@
No vídeo final: %@
De volta on-line
Pede confirmação antes de baixar sem Wi-Fi
Dois
Disponível off-line
Disponível off-line ✓
Disponível off-line
Disponível off-line · sem VPN
Dividir
Dados %@
Dados móveis
Duração %@
Min. duração: %@ min
Duração mínima
Começar
Comece em %@
Descriptografando o vídeo.
Descriptografando ambas as câmeras.
Descriptografando e combinando ambas as câmeras.
Decodificação: %@
Desconectado
Já disponível em Conta › Vídeos off-line
Já disponível off-line
Começa em 480p para evitar interrupções
Inicia o vídeo assim que o player abre
Inscrição cancelada em %@
Desligado
Desligado: “Filme” permanece no menu (mantenha pressionado o centro)
Desbloqueie com Face ID ou Touch ID
Desbloqueie o aplicativo
Apagar o progresso da reprodução
Limpar entrada
Exclua o último dígito
Efeito espelho (câmera frontal)
Esperando
Aguardando (reprodução em andamento)
Aguardando a rede — será retomado automaticamente
Esperando pela rede…
Em andamento
Na fila
Pausado durante a reprodução — será retomado automaticamente
Pausado · %@
Gravação de %@
Gravação em andamento, %@
Gravação não salva
Gravação salva
Gravações excluídas.
Salvar
Salvar em fotos
Salvar em fotos?
Gravar som (microfone)
Salvo em fotos
Insira o código de 6 dígitos enviado para %@.
Erro
Erro HTTP %@
Erro de leitura de fluxo
Erro de rede (%@)
Armazenamento insuficiente para filmar (menos de 500 MB livres).
Armazenamento insuficiente – libere espaço e toque para retomar.
Exigir o código
Não foi possível exportar
Expressão anterior
Favorito
Não foi possível adicionar favorito: %@
Favorito ✓
Favoritos
Fechar
Detalhes
Arquivo criptografado ilegível
Arquivo não encontrado — toque para baixar novamente.
Arquivo baixado não encontrado
Com fio
Filme: %@
Filmar com as duas câmeras ao mesmo tempo não é compatível com este iPhone (iPhone XS/XR ou mais recente).
Filme durante a reprodução
Filme durante a reprodução — a câmera só liga agora
Filtros
Desfoca a tela quando você sai do aplicativo
Torna a rolagem da grade mais suave
Stream de vídeo indisponível.
Mantenha esta velocidade para todos Shorties
Gestos (player e Shorties): segure um lado do vídeo → 2×. Sem soltar, deslize para baixo → 2× bloqueado. Uma vez bloqueado, segurar novamente não muda nada; segure novamente e deslize para baixo → de volta para 1×. Segure o centro → menu rápido. Jogador: toque duas vezes para a esquerda/direita → −10 s / +10 s (soma), toque duas vezes no centro → preencha a tela. Shorties: deslize para a esquerda → perfil do criador.
Alta definição: ativado
HD: desligado
HLS: sem transmissão
História
Off-line
Off-line · sem necessidade de conexão
Off-line · seus vídeos baixados
Oito
ID da lista de reprodução inválido.
Credenciais inválidas.
Imagem em imagem (PiP)
Não foi possível abrir a câmera %@.
Não foi possível carregar este perfil.\nPuxe para baixo para tentar novamente.
Não foi possível carregar Shorties.\nVerifique sua conexão.
Não foi possível criar a lista de reprodução.
Não foi possível acessar o servidor de login.
Não foi possível obter o stream de vídeo. %@
Incluir o vídeo assistido
Incluir o vídeo assistido: %@
Inserção
Interrompido pelo iOS
Token de segurança não encontrado na página de login.
A câmera não pôde iniciar.
A câmera só liga depois que você escolhe.
A lista “Salvos” já está vazia.
A solicitação de autenticação falhou.
O vídeo reproduzido é adicionado ao vivo à sua gravação (tudo permanece no aplicativo). Aplica-se à próxima gravação.
Não foi possível adicionar o vídeo.
O vídeo não pôde ser preparado.
O vídeo será copiado para a biblioteca de fotos do iPhone: não estará mais protegido pelo bloqueio calcul'ette.
O vídeo era muito curto ou a câmera foi interrompida.
Iniciar vídeos silenciados
O arquivo deste vídeo não foi encontrado.
O arquivo é dividido em partes baixadas ao mesmo tempo (como Prism/IDM). Mais rápido quando o servidor limita cada conexão.
O arquivo não pode ser encontrado.
O modo de baixa largura de banda (Configurações) força 480p.
O servidor recusou a operação.
O servidor recusou o favorito.
O servidor recusa o download peça por peça
Reprodução automática
Falha na reprodução off-line. %@
Falha na reprodução
Falha na reprodução. %@
Reprodução de vídeo
O %@ vídeo%@ salvo localmente%@ neste dispositivo será removido (seus favoritos on-line não serão afetados).
Ambos
Ambas as câmeras
Ambas as câmeras: não suportadas neste iPhone
Os dois códigos não coincidem. Comece de novo.
Melhor avaliado
As opções de reprodução e exibição voltarão aos padrões. Sua senha e sua conta permanecerão intactas.
Mais vistos
Os downloads continuam normalmente.
Os vídeos baixados são reproduzidos sem conexão em Conta › Vídeos off-line. Eles permanecem no aplicativo (invisíveis em Fotos), criptografados (AES-256) sob nomes neutros e protegidos pelo cadeado. Downloads inteligentes: eles continuam em segundo plano, são retomados sozinhos após uma interrupção ou se o aplicativo for fechado e dão prioridade ao vídeo que você está assistindo (apenas um de cada vez em baixa prioridade ou pausados ​​se a conexão estiver fraca). Multiconexão: cada vídeo é baixado em vários pedaços ao mesmo tempo para ser mais rápido.
Grátis
Grátis · %@ dígitos
Libera %@
Libera RAM e cache de disco
Link copiado
Link de inscrição indisponível para este perfil.
Link da lista de reprodução indisponível.
O link expirou (HTTP %@)
Link expirou, novo link solicitado
Jogar
Jogue desde o início
Brincar e filmar
Jogue off-line
Reproduza o vídeo
Comprimento do código
Comprimento livre: de %@ a %@ dígitos e toque em ✓. Ao abrir o aplicativo, você também precisará tocar em ✓.
Oculta até a tela de código no lançamento
Ocultar no alternador de aplicativos iOS
Ocultar ou mostrar a visualização
Minhas gravações
Meus vídeos off-line
Pausa
Microfone negado: o vídeo será gravado sem som.
Melhor avaliado
Miniaturas recomendadas · rolagem infinita
Modo de baixa largura de banda
Alterar senha
Modelos
Minha conta
Senha
Multiplicar
Não mude nada
Nove
Nome da lista de reprodução
Não
Não conectado
Não compatível com este iPhone
Não, apenas câmera
Avaliação
Min. classificação: %@
Classificação mínima
Novo link
Nova ligação…
Novidade hoje
Novo
Nova lista de reprodução
Abrindo…
Abra Configurações
Abra diretamente na Calculadora
Abrir detalhes
Abra a página do vídeo
Abra o vídeo
Abra o perfil de %@
Abra as configurações de VPN do iOS
Página de vídeo: %@.
Página de vídeo indisponível.
Página de vídeo ou token indisponível.
Padrão
Configurações
Compartilhar
Compartilhe…
Sem conexão
Sem conexão com a internet
Não estou interessado
Reprodução automática a seguir
Para %@ vídeos
Durante (ou pouco antes) de um vídeo, toque no botão 🎥 para filmar com a câmera frontal, traseira ou ambas. A câmera só liga quando você pede.
Ao usar o aplicativo
Durante a reprodução
Durante “%@”
Relevância
Pequena janela móvel durante a gravação
Playlist rápida da conta
Mais longo
Mais longo
Mais ou menos
Mais recente
Mais vistos
Populares
Para você
Porcentagem
Privado
Perfil de @%@
Progresso da reprodução apagado.
Sugere seus vídeos baixados quando a conexão é perdida
Oferecido apenas na tela de código
Oferecido primeiro no menu 🎥. A câmera só liga quando você toca em “Filme”.
Proteja a abertura do aplicativo
Pré-download
Pré-download (buffer)
Pré-carregamento de miniaturas
Preferências redefinidas.
Preparando conexões…
Preparando download…
Preparando…
Alertar sobre dados móveis
Publicado em %@
Qualidade: %@p
Qualidade: 480p (conexão fraca)
Qualidade: Automático
Qualidade de gravação
Shorties qualidade
Qualidade de download
Qualidade de download
Qualidade de vídeo preferida
Quando você inicia um vídeo, os downloads off-line dão prioridade à reprodução e depois são retomados sozinhos.
Quantidade máxima de vídeo baixado antecipadamente e mantido no dispositivo. Quanto maior, menos interrupções em uma conexão lenta.
Quatro
Atualizar sessão
Atualizar Shorties
Lentidão durante a reprodução
Desacelere
Classificação
Corte 16:9 de barras pretas
Pesquisar
Pesquise vídeos, estrelas, canais…
Pesquisas sugeridas
Recomeçar desde o início
Reconecte-se à Internet para retomar o download.
Voltar 10s
Preencha a tela
Renomear
Retoma cada vídeo na última posição (botão Reiniciar)
Currículo
Retomar desde o início
Retomar de onde parei
Retomar em %@
Retomando depois que o aplicativo foi fechado…
Currículo automático
Retomando em %@ · Recomeçar
Retomando…
Remove barras pretas em miniaturas 4:3
Remover dos favoritos
Removido dos favoritos
Removido dos vídeos salvos
Volte
Feedback tátil
Baixe novamente
Verifique novamente
Vermelho coral
Reação
Recente
Tente novamente
Configurações
Configurações de VPN
Redefinir
Redefinir preferências
Redefinir preferências?
Resposta inesperada do servidor de entrada.
Rede instável
Resultado
Inscrever-se
Aplica-se a uma única câmera. Com ambas as câmeras: máximo de 720p.
Entrada de código
Primeiro insira seu código atual.
Insira um código de %@ dígitos. Será confirmado automaticamente.
Insira um termo ou mude para “Contas” para explorar estrelas, modelos e canais.
Digite seu código para abrir o aplicativo.
Digite seu código e toque em ✓.
Insira seus %@ dígitos novamente.
Digite seu código novamente e toque em ✓.
Salvando…
Faça login
Faça login em uma conta
Sair
Sair?
Sair da conta
Cancelar inscrição
Faça login novamente
Segmentos pré-baixados (máx. %@)
Sete
Servidor: HTTP %@
Servidor ocupado (HTTP %@)
Sessão e cookies sincronizados.
Sessão expirada – faça login novamente na guia Conta.
Escuro (tema)
Som desligado
Som do microfone
Som do microfone: ligado
Som do microfone: desligado
Saída de vídeo indisponível (%@ câmera).
Subtrair
Estrelas e modelos
Segue a configuração do dispositivo
Excluir
Excluir esta gravação?
Excluir download
Excluir download?
Excluir vídeos salvos?
Exclua todas as gravações
Excluir todas as gravações?
Exclua todos os vídeos off-line
Excluir todos os vídeos off-line?
Na página de um vídeo, toque em “Baixar offline” (mantenha pressionado para escolher a qualidade). Em Shorties: segure o centro da tela › “Baixar off-line”.\n\nOs vídeos baixados são reproduzidos sem conexão.
Sistema
Tags: %@
Buffer de vídeo limpo.
Tendências
Tendências de hoje
Teste a calculadora isca
Toque no vídeo para abrir sua página.
Toque para jogar off-line · deslize para a esquerda para excluir · segure para obter mais opções.
Toque para pausar
Toque para retomar
Modo sempre claro
Modo sempre escuro
Todos
Todos os downloads são suspensos durante a reprodução e depois retomados sozinhos.
Limpar tudo
Pausar tudo
Retomar tudo
Excluir tudo
Todos
Classificar: %@
Classificar por
Três
Baixa o restante do vídeo com antecedência – ideal para conexões fracas
O download de HLS não é possível neste dispositivo.
Download cancelado
Download já em andamento
Download interrompido — toque para retomar.
Download iniciado · Conta › Vídeos off-line
Download iniciado · encontre-o em Conta › Vídeos off-line
Download excluído
Downloads durante a reprodução
Baixando… %@
Baixar
Baixar off-line
Baixar off-line (%@p)
Baixado · %@
URL de autenticação inválida.
URL de login inválido.
URL favorito inválido.
URL inválido
Um
Apenas um download por vez, em baixa prioridade, durante a reprodução.
Conexão única…
Vídeos HD apenas por padrão
Use o endereço de e-mail da sua conta (não o seu nome de usuário) para fazer login.
VPN conectada
VPN conectada ✓
VPN caiu
VPN desconectada
VPN desconectada · vídeos off-line disponíveis
VPN externa
Verificação de dois fatores necessária.
Confirmar
Confirme o código
Bloqueio por senha
Bloqueio por senha desativado.
Bloquear agora
Por favor, dê um título à lista de reprodução.
Por favor, insira o endereço de e-mail vinculado à sua conta (não o seu nome de usuário).
Por favor, insira o código que você recebeu.
Por favor, digite seu endereço de e-mail e senha.
Esvazie a lista “Salvos”
Limpar cache de imagens
Limpar buffer de vídeo
Vídeo
Vídeo adicionado à playlist
Vídeo original
Vídeo grande + miniatura da câmera
Inserção de vídeo
Vídeo off-line
Vídeo indisponível
Vídeo baixado
Vídeos
Vídeos originais
Vídeos de perfil
Vídeos off-line
Vídeos off-line excluídos.
Vídeos offline, gravações, miniaturas e cache criptografados (AES-256) com uma chave guardada no chaveiro deste iPhone. Nomes de arquivos neutros: nada pode ser lido navegando nos arquivos do aplicativo.
Vídeos locais excluídos.
Vídeos, estrelas, modelos, canais…
Roxo
Ponto decimal
Velocidade
Velocidade de reprodução
Velocidade e opções
Ver
Ver detalhes
Veja o vídeo original
Ver perfil
Veja os vídeos originais (%@)
Ver meus vídeos off-line
Seus vídeos salvos aparecerão aqui.\nFaça login para recuperar os favoritos da sua conta.
Seus vídeos salvos localmente e sua senha serão mantidos.
Seus vídeos salvos localmente serão mantidos.
Sua VPN externa acabou de ser desconectada. Sua conexão não está mais protegida.
Sua conexão passa pela VPN novamente.
Você não está no Wi-Fi. Baixar mesmo assim?
Você não está no Wi-Fi. Um vídeo 720p geralmente pesa de 150 a 300 MB. Baixar mesmo assim?
Você está off-line
Você está off-line. Seus vídeos baixados ainda estão disponíveis.
Visualizações
Verificando…
Confira no lançamento
Wi-Fi rápido: apenas um download em baixa prioridade. Conexão fraca, celular ou carregamento de vídeo: pausado, retomado no final da reprodução.
Zero
traseira
calculando o tempo restante…
calcul'ette verifica se uma VPN externa está ativa (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN…). A verificação é executada em segundo plano assim que o app é aberto, antes mesmo do desbloqueio; o alerta aparece logo após o desbloqueio. Nenhuma mensagem se a VPN estiver conectada.
canais
já
jogando
Faltam %@ minutos
%@ min %@ s restantes
Faltam %@
Faltam %@ horas %@
falta mais de um dia
vídeo
vídeos
Cada vez que o aplicativo abre
Destaque
Sobre
Assistir mais tarde
Falha
Falha: %@
Falha no login.
A verificação do código falhou.
Falha no download
Falha na transmissão
Falha — Tente novamente
Não foi possível escrever (espaço de armazenamento?) — toque para continuar.
Igual
Esmeralda
Estado
Estado da VPN
Status da conta
▶︎ %@ vídeos originais
▶︎ 1 vídeo original
🔒 A câmera e o microfone NUNCA ligam sozinhos: somente quando você toca em 🎥 “Filme” (antes ou durante um vídeo). Um ponto REC vermelho permanece visível enquanto eles estão ativos e a gravação é interrompida automaticamente se você sair do vídeo, se o aplicativo for para segundo plano ou for bloqueado. Os vídeos ficam no aplicativo, criptografados, fora do iCloud, nunca são enviados pela Internet ou adicionados ao Fotos sem o seu consentimento.
🔒 Privado: armazenado apenas no aplicativo, criptografado pelo iOS, nunca enviado pela Internet ou adicionado às Fotos sem o seu consentimento e protegido pelo cadeado.
Idioma da interface
Idioma
Traduzir títulos de vídeos
Os títulos dos vídeos são traduzidos pela Internet (Google Translate). O resto da interface é traduzido localmente, sem conexão.
Alterar idioma
Aplicar
Linguagem aplicada.
Francês
Sistema (%@)
A interface é traduzida localmente (sem necessidade de conexão). Somente títulos de vídeos podem ser traduzidos pela Internet se a opção estiver ativada.
Automático
Normais
Pausa
Lista de reprodução
Listas de reprodução
Sugestões
Versão
Superior
Shorties
Shortie
Estrelas
"""#,
        "nl": #"""
\n%@ beschikbaar op de iPhone
  Lid  
  🏆 Bekroond  
 (niet ondersteund)
 (aanbevolen)
 Tik op ✓ om te bevestigen.
 · verminderde gegevens
 · standaard
%@ KB/s
%@ MB
%@ MB/s
%@k weergaven
%@M weergaven
%@ MB
%@ MB/s
%@ GB
%@ (buffer)
%@ abonnees
%@ getoond
%@ vergrendeld · veeg ↓ om terug te keren naar 1×
%@ vergrendeld · druk opnieuw + veeg ↓ 1×
%@ bèta (%@)
%@ cijfers
%@ verbindingen
%@ wachten
%@ in uitvoering
%@ in uitvoering (%@)
%@ is onderbroken
%@ opname%@ · %@
%@ wordt vrijgelaten.
%@ wordt vrijgelaten. Dit kan niet ongedaan worden gemaakt.
%@ van %@ cijfers ingevoerd
%@ vergrendeld · tik om te annuleren
%@ video%@
%@ video%@ in de lijst · offline video's worden niet beïnvloed
%@ video%@ beschikbaar%@ zonder verbinding.
%@ video%@ · %@ gebruikt
%@ video's
%@ video's afgespeeld tijdens de opname, in volgorde. Tik op een video om de bijbehorende pagina te openen.
%@ weergaven
%@ · %@ — Account › Mijn opnamen
%@ · time-out
%@ · veeg ↓ om te vergrendelen
%@ · opnieuw proberen over %@ s
%@ · tik om te pauzeren
%@ item%@ · %@ wordt vrijgegeven.
%@ — tik om te hervatten.
%@ — mislukt na %@ pogingen, tik om te hervatten.
%@p · houd ingedrukt om de kwaliteit te kiezen
1 (uit)
1 GB (max.)
1 camera
100% native iOS · 0 WebView
100 MB
1× · normale snelheid
250 MB
2× vergrendeld · nogmaals drukken + veeg ↓ 1×
2× · veeg ↓ om te vergrendelen
480p (gegevensbesparing)
500 MB
720p: een goede balans tussen kwaliteit en ruimte (≈ 150–300 MB gedurende 10 min.).
Abonnementen
Geabonneerd op %@
Geabonneerd ✓
Abonnees
Thuis
Toegang geweigerd
Cameratoegang geweigerd. Sta dit toe via Instellingen › calcul'ette › Camera.
Zet het geluid aan of uit
Toevoegen
E-mailadres van account
Voorbeeld weergeven
Toon of verberg het wachtwoord
Kan niet toevoegen
De server weigerde het toe te voegen.
Voegt de afbeelding van de huidige video toe aan de uiteindelijke opname.
Toevoegen aan favorieten
Toevoegen aan een afspeellijst
Toegevoegd aan favorieten
Toegevoegd aan opgeslagen video's
Toegevoegd aan “%@”
Toegevoegd aan “Later bekijken”
Waarschuw na het ontgrendelen als de VPN-verbinding is verbroken
Waarschuw als de VPN wegvalt
Annuleer
Downloaden annuleren
Voorbeeld: getoond
Voorbeeld: verborgen
Cameravoorbeeld. Tik om te vergroten, sleep om te verplaatsen.
Uiterlijk
Na 1 minuut
Na 5 minuten
Na een uitval, een fout of het afsluiten van de app gaat de download verder waar deze gestopt was.
Achterkant
Stop met opnemen
Camera-opname stoppen
Stop aan het einde van de video
Kan het bestand niet samenstellen
Tip: houd de linker- of rechterkant van de video 2× vast en veeg vervolgens naar beneden om deze te vergrendelen.
Minimaal %@ ​​cijfers.
Momenteel geen Shorties beschikbaar.
Geen actieve VPN
Geen externe VPN actief (Mullvad, NordVPN, Proton…). Uw verbinding is niet beveiligd.
Er zijn geen abonnementen gevonden in uw account.
Niets in deze sectie.
Geen opnames
Geen opnames.
Geen stroom gevonden
Geen profiel gevonden.
Geen videoresultaten. Controleer uw verbinding of probeer een andere term.
Geen VPN-tunnel gedetecteerd · tik om opnieuw te controleren
Geen internetverbinding. Download video's om ze offline te bekijken.
Geen gegevens ontvangen
Er zijn momenteel geen suggesties gevonden.
Er zijn momenteel geen trends beschikbaar.
Geen video's
Geen video's in deze afspeellijst.
Geen offline video's
Geen offline video's.
Geen recent afgespeelde video's.\nEen video wordt pas aan de geschiedenis toegevoegd wanneer u deze begint af te spelen.
Geen video's opgemerkt
Er zijn geen video's genoteerd voor deze opname
Er zijn geen video's gevonden voor dit profiel.
Ook in deze video · %@ account%@
Automatisch (720p aanbevolen)
Automatisch (gebaseerd op de verbinding)
Toestaan Face ID / Touch ID
Sta het toevoegen van foto's toe in Instellingen › calcul'ette › Foto's.
1 minuut vooruit
10 seconden vooruit
Voorkant
Banner met de tekst 'Je bent offline'
Rode balken, “Hervatten” en “Doorgaan met kijken”
iOS-blauw
Abonneerknop of token niet gevonden voor dit profiel.
🎥-knop in de speler
Afbeeldingscache gewist.
Resterende tijd berekenen…
Camera
%@ camera niet beschikbaar.
%@ camera niet gevonden.
Achtercamera
Camera aan de voorkant
Standaardcamera
Camera tijdens afspelen
Categorie
Categorie: %@
Categorieën: %@
Dit lid is privé en accepteert geen abonnementen.
Mobiel
Deze opname is gemaakt zonder een geïdentificeerde video.
Deze iPhone kan momenteel niet met beide camera's filmen.
Verander thema
Elke MP4 video wordt opgesplitst in stukken die parallel worden gedownload. Als de server weigert, schakelt de app vanzelf terug naar één verbinding en verlaagt het aantal als de server verzadigd is. Geldt voor de volgende downloads.
Afspeellijst laden…
Je afspeellijsten laden…
Suggesties laden…
Trends laden…
Volledig profiel laden…
Laden...
Kanalen
Cijfer %@
Bestandsversleuteling
Kies een code
Vijf
Licht (thema)
Codeer op · %@
Huidige code
Toegangscode
Verificatiecode
Verkeerde code. Probeer het opnieuw.
Ongeldige code.
Zoals een selfie
Rekening
Ingelogd account: %@\nJe lokaal opgeslagen video's blijven behouden.
Account uitgelogd.
Rekeningen
Privacy
Bevestig de code
Bevestig uw huidige code om het slot uit te schakelen.
Meld u aan met het e-mailadres en wachtwoord van uw account om uw favorieten, afspeellijsten, abonnementen en geschiedenis terug te krijgen.
Meld u aan om toegang te krijgen tot deze sectie.
Meld u aan bij uw account op het tabblad Account om u te abonneren op %@.
Meld u aan bij uw account om u te abonneren op %@.
Verbonden
Succesvol ingelogd.
Verbonden · %@
Log in
Inloggen…
Kan geen verbinding maken met de %@-camera.
Verbinding niet beschikbaar.\nControleer uw netwerk en probeer het opnieuw.
Trage verbinding, het downloaden gaat door…
Verbinding verbroken
Inloggen vereist
Verbindingen per video
Behoudt uw toegangscode en uw account
Ga door
Blijf kijken
Kopieer
Kopieer link
Accentkleur
Dempt standaard het geluid wanneer de speler wordt geopend
Schepper
Kan niet maken
Maken (privé)
Maken (openbaar)
Maak een privéafspeellijst en voeg deze video eraan toe.
Oké, we laten je hier minder van zien.
In deze video · %@ account%@
In de laatste video: %@
Terug online
Vraagt om bevestiging alvorens te downloaden zonder Wi-Fi
Twee
Offline beschikbaar
Offline beschikbaar ✓
Offline beschikbaar
Offline beschikbaar · geen VPN
Verdeel
Gegevens %@
Mobiele gegevens
Duur %@
Min. duur: %@ min
Minimale duur
Begin
Begin om %@
De video ontsleutelen.
Beide camera's ontsleutelen.
Het decoderen en combineren van beide camera's.
Decodering: %@
Verbinding verbroken
Al beschikbaar in Account › Offline video's
Offline al beschikbaar
Start in 480p om onderbrekingen te voorkomen
Start de video zodra de speler wordt geopend
Afgemeld van %@
Uit
Uit: “Film” blijft in het menu (midden vasthouden)
Ontgrendel met Face ID of Touch ID
Ontgrendel de app
Wis de voortgang van het afspelen
Duidelijke invoer
Verwijder het laatste cijfer
Spiegeleffect (camera aan de voorkant)
Wachten
Wachten (afspelen bezig)
Wachten op het netwerk — wordt automatisch hervat
Wachten op het netwerk…
In uitvoering
In de wachtrij
Gepauzeerd tijdens afspelen — wordt automatisch hervat
Onderbroken · %@
Opname van %@
Opname bezig, %@
Opname niet opgeslagen
Opname opgeslagen
Opnames verwijderd.
Opslaan
Opslaan in Foto's
Opslaan in foto's?
Geluid opnemen (microfoon)
Opgeslagen in Foto's
Voer de zescijferige code in die naar %@ is verzonden.
Fout
HTTP-fout %@
Stream-leesfout
Netwerkfout (%@)
Niet genoeg opslagruimte om te filmen (minder dan 500 MB vrij).
Onvoldoende opslagruimte: maak ruimte vrij en tik vervolgens om door te gaan.
Vraag de code aan
Kan niet exporteren
Vorige uitdrukking
Favoriet
Kan favoriet niet toevoegen: %@
Favoriet ✓
Favorieten
Sluiten
Details
Onleesbaar gecodeerd bestand
Bestand niet gevonden: tik om opnieuw te downloaden.
Gedownload bestand niet gevonden
Bedraad
Film: %@
Filmen met beide camera's tegelijk wordt niet ondersteund op deze iPhone (iPhone XS/XR of nieuwer).
Filmen tijdens het afspelen
Film tijdens het afspelen: de camera wordt nu pas ingeschakeld
Filters
Vervaagt het scherm wanneer u de app verlaat
Maakt het scrollen van het raster soepeler
Videostream niet beschikbaar.
Houd deze snelheid aan voor iedereen Shorties
Gebaren (speler en Shorties): houd één kant van de video vast → 2×. Veeg zonder los te laten naar beneden → 2× vergrendeld. Eenmaal vergrendeld verandert het opnieuw vasthouden niets; houd nogmaals ingedrukt en veeg omlaag → terug naar 1×. Houd het middelste → snelheidsmenu ingedrukt. Speler: dubbeltik op links/rechts → −10 s / +10 s (opgeteld), dubbeltik op het midden → vul het scherm. Shorties: veeg naar links → profiel van de maker.
HD: aan
HD: uit
HLS: geen stream
Geschiedenis
Offline
Offline · geen verbinding nodig
Offline · uw gedownloade video's
Acht
Ongeldige afspeellijst-ID.
Ongeldige inloggegevens.
Beeld-in-beeld (PiP)
Kan de camera van %@ niet openen.
Kan dit profiel niet laden.\nTrek naar beneden om het opnieuw te proberen.
Kan Shorties niet laden.\nControleer uw verbinding.
Kan de afspeellijst niet maken.
Kan de inlogserver niet bereiken.
Kan de videostream niet ophalen. %@
Voeg de bekeken video toe
Voeg de bekeken video toe: %@
Inzet
Onderbroken door iOS
Beveiligingstoken niet gevonden op de inlogpagina.
De camera kon niet starten.
De camera gaat pas aan nadat jij dat hebt gekozen.
De lijst “Opgeslagen” is al leeg.
Het authenticatieverzoek is mislukt.
De afgespeelde video wordt live toegevoegd aan je opname (alles blijft in de app). Geldt voor de volgende opname.
De video kan niet worden toegevoegd.
De video kon niet worden voorbereid.
De video wordt gekopieerd naar de fotobibliotheek van de iPhone: deze wordt niet langer beveiligd door het calcul'ette-slot.
De video was te kort of de camera werd onderbroken.
Start video's gedempt
Het bestand van deze video kan niet worden gevonden.
Het bestand wordt in stukken gesplitst die tegelijkertijd worden gedownload (zoals Prism / IDM). Sneller wanneer de server elke verbinding beperkt.
Het bestand kan niet worden gevonden.
Modus met lage bandbreedte (Instellingen) dwingt 480p af.
De server weigerde de bewerking.
De server weigerde de favoriet.
De server weigert stuk voor stuk downloaden
Automatisch afspelen
Offline afspelen mislukt. %@
Afspelen mislukt
Afspelen mislukt. %@
Video afspelen
De %@ video%@ die lokaal op dit apparaat is opgeslagen%@ wordt verwijderd (uw online favorieten worden niet beïnvloed).
Beide
Beide camera's
Beide camera's: niet ondersteund op deze iPhone
De twee codes komen niet overeen. Begin opnieuw.
Hoogst gewaardeerd
De afspeel- en weergaveopties keren terug naar hun standaardwaarden. Uw toegangscode en uw account blijven intact.
Meest bekeken
Downloads gaan normaal door.
Gedownloade video's worden zonder verbinding afgespeeld via Account › Offline video's. Ze blijven in de app (onzichtbaar in Foto's), gecodeerd (AES-256) onder neutrale namen en beschermd door het slot. Slimme downloads: ze gaan door op de achtergrond, worden vanzelf hervat na een onderbreking of als de app wordt gesloten, en geven voorrang aan de video die je bekijkt (slechts één tegelijk met lage prioriteit, of gepauzeerd als de verbinding zwak is). Multi-verbinding: elke video wordt in meerdere delen tegelijk gedownload om sneller te gaan.
Gratis
Gratis · %@ cijfers
Bevrijdt %@
Maakt RAM en schijfcache vrij
Link gekopieerd
Abonneerlink is niet beschikbaar voor dit profiel.
Link naar afspeellijst niet beschikbaar.
Link verlopen (HTTP %@)
Link verlopen, nieuwe link aangevraagd
Spelen
Speel vanaf het begin
Spelen en filmen
Speel offline
Speel de video af
Codelengte
Vrije lengte: van %@ tot %@ cijfers, tik vervolgens op ✓. Wanneer je de app opent, moet je ook op ✓ tikken.
Verbergt zelfs het codescherm bij het opstarten
Verbergen in de iOS-app-switcher
Verberg of toon het voorbeeld
Mijn opnames
Mijn offline video's
Pauze
Microfoon geweigerd: de video wordt zonder geluid opgenomen.
Hoogst gewaardeerd
Aanbevolen miniaturen · oneindig scrollen
Modus met lage bandbreedte
Wachtwoord wijzigen
Modellen
Mijn rekening
Wachtwoord
Vermenigvuldig
Verander niets
Negen
Naam van afspeellijst
Nee
Niet aangemeld
Niet ondersteund op deze iPhone
Nee, alleen camera
Beoordeling
Min. beoordeling: %@
Minimale beoordeling
Nieuwe koppeling
Nieuwe koppeling…
Nieuw vandaag
Nieuw
Nieuwe afspeellijst
Openen…
Instellingen openen
Open direct op de rekenmachine
Details openen
Open de videopagina
Open de video
Open het profiel van %@
Open iOS VPN-instellingen
Videopagina: %@.
Videopagina niet beschikbaar.
Videopagina of token niet beschikbaar.
Standaard
Instellingen
Deel
Deel…
Geen verbinding
Geen internetverbinding
Niet geïnteresseerd
Volgende automatisch afspelen
Voor %@ video's
Tijdens (of vlak voor) een video tik je op de 🎥-knop om te filmen met de camera aan de voorkant, achterkant of beide. De camera gaat alleen aan als je erom vraagt.
Tijdens het gebruik van de app
Tijdens het afspelen
Tijdens “%@”
Relevantie
Klein beweegbaar venster tijdens het opnemen
Account snelle afspeellijst
Langste
Langste
Plus of min
Nieuwste
Meest bekeken
Populair
Voor jou
Procent
Privé
@%@'s profiel
Afspeelvoortgang gewist.
Stelt uw gedownloade video's voor wanneer de verbinding is verbroken
Alleen aangeboden op het codescherm
Als eerste aangeboden in het 🎥 menu. De camera gaat alleen aan als je op ‘Film’ tikt.
Bescherm het openen van de app
Vooraf downloaden
Vooraf downloaden (buffer)
Miniatuur vooraf laden
Voorkeuren opnieuw ingesteld.
Verbindingen voorbereiden…
Downloaden voorbereiden…
Voorbereiden…
Waarschuw voor mobiele data
Gepubliceerd op %@
Kwaliteit: %@p
Kwaliteit: 480p (zwakke verbinding)
Kwaliteit: automatisch
Opnamekwaliteit
Shorties kwaliteit
Downloadkwaliteit
Downloadkwaliteit
Voorkeur videokwaliteit
Wanneer u een video start, geven offline downloads voorrang aan het afspelen en worden ze vervolgens vanzelf hervat.
Maximale hoeveelheid video die vooraf is gedownload en op het apparaat wordt bewaard. Hoe groter deze is, hoe minder onderbrekingen bij een langzame verbinding.
Vier
Sessie vernieuwen
Vernieuwen Shorties
Vertraagd tijdens het afspelen
Vertragen
Rang
16:9-uitsnede van zwarte balken
Zoeken
Zoek video's, sterren, kanalen...
Voorgestelde zoekopdrachten
Begin opnieuw vanaf het begin
Maak opnieuw verbinding met internet om deze download te hervatten.
Terug 10 sec
Vul het scherm
Hernoemen
Hervat elke video op de laatste positie (knop Opnieuw beginnen)
Hervatten
Hervat vanaf het begin
Ga verder waar ik was gebleven
Hervatten op %@
Hervatten nadat de app was gesloten...
Automatisch hervatten
Hervat om %@ · Begin opnieuw
Hervatten…
Verwijdert zwarte balken op 4:3-thumbnails
Verwijderen uit favorieten
Verwijderd uit favorieten
Verwijderd uit opgeslagen video's
Ga terug
Haptische feedback
Opnieuw downloaden
Controleer opnieuw
Koraal rood
Reactie
Recent
Probeer het opnieuw
Instellingen
VPN-instellingen
Opnieuw instellen
Voorkeuren opnieuw instellen
Voorkeuren opnieuw instellen?
Onverwachte reactie van de aanmeldingsserver.
Onstabiel netwerk
Resultaat
Abonneer je
Geldt voor één camera. Met beide camera's: maximaal 720p.
Code-invoer
Voer eerst uw huidige code in.
Voer een code van %@ cijfers in. Het wordt automatisch bevestigd.
Voer een term in of ga naar 'Accounts' om sterren, modellen en kanalen te verkennen.
Voer uw code in om de app te openen.
Voer uw code in en tik vervolgens op ✓.
Voer uw %@ cijfers opnieuw in.
Voer uw code opnieuw in en tik vervolgens op ✓.
Opslaan…
Log in
Log in op een account
Meld u af
Uitloggen?
Meld u af bij het account
Afmelden
Meld u opnieuw aan
Vooraf gedownloade segmenten (max. %@)
Zeven
Server: HTTP %@
Server bezet (HTTP %@)
Sessie en cookies gesynchroniseerd.
Sessie verlopen: meld u opnieuw aan op het tabblad Account.
Donker (thema)
Geluid uit
Microfoon geluid
Microfoongeluid: aan
Microfoongeluid: uit
Video-uitvoer niet beschikbaar (%@ camera).
Aftrekken
Sterren en modellen
Volgt de apparaatinstelling
Verwijderen
Deze opname verwijderen?
Downloaden verwijderen
Downloaden verwijderen?
Opgeslagen video's verwijderen?
Verwijder alle opnames
Alle opnames verwijderen?
Verwijder alle offline video's
Alle offline video's verwijderen?
Tik op de pagina van een video op 'Offline downloaden' (houd ingedrukt om de kwaliteit te kiezen). In Shorties: houd het midden van het scherm vast › “Offline downloaden”.\n\nGedownloade video's worden zonder verbinding afgespeeld.
Systeem
Labels: %@
Videobuffer gewist.
Populair
De trends van vandaag
Test de lokaascalculator
Tik op de video om de pagina te openen.
Tik om offline te spelen · veeg naar links om te verwijderen · houd vast voor meer opties.
Tik om te pauzeren
Tik om te hervatten
Altijd lichte modus
Altijd donkere modus
Allemaal
Alle downloads worden tijdens het afspelen opgeschort en vervolgens vanzelf hervat.
Alles wissen
Pauzeer alles
Hervat alles
Alles verwijderen
Allemaal
Sorteren: %@
Sorteer op
Drie
Downloadt de rest van de video vooraf — ideaal voor zwakke verbindingen
HLS downloaden is niet mogelijk op dit apparaat.
Downloaden geannuleerd
Het downloaden is al bezig
Download onderbroken: tik om te hervatten.
Download gestart · Account › Offline video's
Downloaden gestart · vind het in Account › Offline video's
Downloaden verwijderd
Downloads tijdens het afspelen
Downloaden... %@
Downloaden
Offline downloaden
Offline downloaden (%@p)
Gedownload · %@
Ongeldige authenticatie-URL.
Ongeldige inlog-URL.
Ongeldige favoriete URL.
Ongeldige URL
Eén
Slechts één download tegelijk, met lage prioriteit, tijdens het afspelen.
Enkele verbinding…
Standaard alleen HD-video's
Gebruik het e-mailadres van uw account (niet uw gebruikersnaam) om u aan te melden.
VPN verbonden
VPN verbonden ✓
VPN is gevallen
VPN-verbinding verbroken
VPN-verbinding verbroken · offline video's beschikbaar
Externe VPN
Tweefactorauthenticatie vereist.
Bevestig
Bevestig de code
Wachtwoordslot
Wachtwoordvergrendeling uitgeschakeld.
Vergrendel nu
Geef de afspeellijst een titel.
Voer het e-mailadres in dat aan uw account is gekoppeld (niet uw gebruikersnaam).
Voer de code in die u heeft ontvangen.
Voer uw e-mailadres en wachtwoord in.
Maak de lijst “Opgeslagen” leeg
Wis de afbeeldingscache
Duidelijke videobuffer
Video
Video toegevoegd aan de afspeellijst
Origineel filmpje
Grote video- en cameraminiatuur
Video-inzet
Offlinevideo
Video niet beschikbaar
Video gedownload
Video's
Originele video's
Profielvideo's
Offline video's
Offline video's verwijderd.
Offline video's, opnamen, thumbnails en cache gecodeerd (AES-256) met een sleutel bewaard in de sleutelhanger van deze iPhone. Neutrale bestandsnamen: niets is leesbaar door door de bestanden van de app te bladeren.
Lokale video's verwijderd.
Video's, sterren, modellen, kanalen...
Paars
Decimale punt
Snelheid
Afspeelsnelheid
Snelheid en opties
Bekijk
Bekijk details
Bekijk de originele video
Bekijk profiel
Bekijk de originele video's (%@)
Bekijk mijn offline video's
Je opgeslagen video's worden hier weergegeven.\nMeld u aan om uw accountfavorieten terug te krijgen.
Uw lokaal opgeslagen video's en uw toegangscode blijven behouden.
Je lokaal opgeslagen video's blijven behouden.
Uw externe VPN heeft zojuist de verbinding verbroken. Uw verbinding is niet langer beveiligd.
Je verbinding verloopt opnieuw via de VPN.
Je hebt geen wifi. Toch downloaden?
Je hebt geen wifi. Een 720p-video weegt vaak 150 tot 300 MB. Toch downloaden?
Je bent offline
Je bent offline: je gedownloade video's zijn nog steeds beschikbaar.
Bekeken
Controleren…
Controleer bij de lancering
Snelle wifi: slechts één download met lage prioriteit. Zwakke verbinding, mobiel of video wordt geladen: gepauzeerd, hervat aan het einde van het afspelen.
Nul
achterkant
resterende tijd berekenen...
calcul'ette controleert of een externe VPN actief is (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN...). De controle wordt op de achtergrond uitgevoerd zodra de app wordt geopend, zelfs vóór het ontgrendelen; de waarschuwing verschijnt direct na het ontgrendelen. Geen bericht als de VPN is verbonden.
kanalen
al
spelen
Nog %@ min. te gaan
%@ min %@ s resterend
Er zijn nog %@ over
%@ u %@ over
nog ruim een dag
filmpje
video's
Elke keer dat de app wordt geopend
Uitgelicht
Over
Bekijk later
Mislukt
Mislukt: %@
Inloggen is mislukt.
Codeverificatie mislukt.
Downloaden mislukt
Streamen is mislukt
Mislukt — Probeer het opnieuw
Kon niet schrijven (opslagruimte?) - tik om door te gaan.
Gelijk aan
Smaragd
Status
VPN-status
Accountstatus
▶︎ %@ originele video's
▶︎ 1 originele video
🔒 De camera en microfoon gaan NOOIT vanzelf aan: alleen als je op 🎥 “Film” tikt (voor of tijdens een video). Een rode REC-punt blijft zichtbaar terwijl ze actief zijn, en de opname stopt automatisch als je de video verlaat, als de app naar de achtergrond gaat of vergrendelt. Video's blijven in de app, gecodeerd, buiten iCloud, worden nooit zonder uw toestemming via internet verzonden of aan Foto's toegevoegd.
🔒 Privé: alleen opgeslagen in de app, gecodeerd door iOS, nooit zonder uw toestemming via internet verzonden of aan Foto's toegevoegd, en beschermd door het slot.
Interfacetaal
Taal
Vertaal videotitels
Videotitels worden via internet vertaald (Google Translate). De rest van de interface wordt lokaal vertaald, zonder verbinding.
Taal wijzigen
Toepassen
Taal toegepast.
Frans
Systeem (%@)
De interface wordt lokaal vertaald (geen verbinding nodig). Alleen videotitels kunnen via internet worden vertaald als de optie is ingeschakeld.
Automatisch
Normaal
Pauze
Afspeellijst
Afspeellijsten
Suggesties
Versie
Boven
Shorties
Shortie
Sterren
"""#,
        "pl": #"""
\n%@ dostępny na iPhonie
  Członek  
  🏆 Wielokrotnie nagradzany  
 (nieobsługiwane)
 (zalecane)
 Dotknij ✓, aby potwierdzić.
 · zmniejszone dane
 · domyślny
%@ KB/s
%@ MB
%@ MB/s
%@tys. wyświetleń
%@M wyświetleń
%@ MB
%@ MB/s
%@ GB
%@ (bufor)
%@ subskrybentów
Pokazano %@
%@ zablokowane · przesuń ↓, aby powrócić do 1×
%@ zablokowane · naciśnij ponownie + przesuń ↓ 1×
%@ wersja beta (%@)
%@ cyfr
%@ połączeń
%@ czekam
%@ w toku
%@ w toku (%@)
%@ wstrzymał
%@ nagranie%@ · %@
%@ zostanie zwolniony.
%@ zostanie zwolniony. Tego nie można cofnąć.
Wprowadzono %@ z %@ cyfr
%@ zablokowane · dotknij, aby anulować
%@ wideo%@
%@ wideo%@ na liście · nie ma to wpływu na filmy offline
%@ wideo%@ dostępne%@ bez połączenia.
Wykorzystano %@ wideo%@ · %@
%@ filmy
Filmy odtwarzane podczas nagrywania (w kolejności: %@). Kliknij film, aby otworzyć jego stronę.
%@ wyświetleń
%@ · %@ — Konto › Moje nagrania
%@ · przekroczono limit czasu
%@ · przesuń ↓, aby zablokować
%@ · ponowna próba za %@ s
%@ · dotknij, aby wstrzymać
%@ element%@ · %@ zostanie zwolniony.
%@ — dotknij, aby wznowić.
%@ — nie powiodło się po %@ próbach, dotknij, aby wznowić.
%@p · przytrzymaj, aby wybrać jakość
1 (wyłączone)
1 GB (maks.)
1 kamera
100% natywny iOS · 0 WebView
100 MB
1× · normalna prędkość
250 MB
2× zablokowane · naciśnij ponownie + przesuń ↓, aby 1×
2× · przesuń ↓, aby zablokować
480p (Oszczędzanie danych)
500 MB
720p: dobra równowaga między jakością a przestrzenią (≈ 150–300 MB przez 10 minut).
Subskrypcje
Zasubskrybowano %@
Subskrybowano ✓
Abonenci
Dom
Odmowa dostępu
Odmowa dostępu do aparatu. Zezwól na to w Ustawieniach › calcul'ette › Aparat.
Włącz lub wyłącz dźwięk
Dodaj
Adres e-mail konta
Pokaż podgląd
Pokaż lub ukryj hasło
Nie udało się dodać
Serwer odmówił dodania tego.
Dodaje obraz bieżącego wideo do końcowego nagrania.
Dodaj do ulubionych
Dodaj do listy odtwarzania
Dodano do ulubionych
Dodano do zapisanych filmów
Dodano do „%@”
Dodano do „Obejrzyj później”
Powiadomienie po odblokowaniu, jeśli VPN zostanie rozłączony
Ostrzegaj, jeśli VPN spadnie
Anuluj
Anuluj pobieranie
Podgląd: pokazano
Podgląd: ukryty
Podgląd kamery. Stuknij, aby powiększyć, przeciągnij, aby przenieść.
Wygląd
Po 1 minucie
Po 5 minutach
Po porzuceniu, błędzie lub zamknięciu aplikacji pobieranie zostanie wznowione w miejscu, w którym zostało zatrzymane.
Tył
Zatrzymaj nagrywanie
Zatrzymaj nagrywanie z kamery
Zatrzymaj się na końcu filmu
Nie udało się złożyć pliku
Wskazówka: przytrzymaj lewą lub prawą stronę filmu 2×, a następnie przesuń w dół, aby go zablokować.
Co najmniej %@ cyfr.
Obecnie nie jest dostępny żaden Shorties.
Brak aktywnej sieci VPN
Brak aktywnej zewnętrznej sieci VPN (Mullvad, NordVPN, Proton…). Twoje połączenie nie jest chronione.
Na Twoim koncie nie znaleziono żadnych subskrypcji.
Nic w tej sekcji.
Brak nagrań
Brak nagrań.
Nie znaleziono strumienia
Nie znaleziono profilu.
Brak wyników wideo. Sprawdź połączenie lub wypróbuj inny termin.
Nie wykryto tunelu VPN · dotknij, aby sprawdzić ponownie
Brak połączenia z Internetem. Pobierz filmy, aby oglądać je offline.
Nie otrzymano żadnych danych
W tej chwili nie znaleziono żadnych sugestii.
W tej chwili nie są dostępne żadne trendy.
Brak filmów
Brak filmów na tej liście odtwarzania.
Brak filmów offline
Brak filmów offline.
Brak ostatnio odtwarzanych filmów.\nFilm zostanie dodany do historii dopiero wtedy, gdy zaczniesz go odtwarzać.
Nie zanotowano żadnych filmów
Dla tego nagrania nie zapisano żadnych filmów
Nie znaleziono filmów dla tego profilu.
Również w tym filmie · %@konto%@
Automatycznie (zalecane 720p)
Automatyczny (w zależności od połączenia)
Zezwalaj na Face ID / Touch ID
Zezwól na dodawanie zdjęć w Ustawieniach › calcul'ette › Zdjęcia.
Do przodu 1 min
Do przodu 10 s
Przód
Baner „Jesteś offline”.
Czerwone paski, „Wznów” i „Kontynuuj oglądanie”
Niebieski iOS
Nie znaleziono przycisku subskrypcji lub tokena dla tego profilu.
przycisk 🎥 w odtwarzaczu
Pamięć podręczna obrazów została wyczyszczona.
Obliczanie pozostałego czasu…
Kamera
Kamera %@ niedostępna.
Nie znaleziono kamery %@.
Tylny aparat
Przedni aparat
Domyślny aparat
Kamera podczas odtwarzania
Kategoria
Kategoria: %@
Kategorie: %@
Ten członek jest prywatny i nie akceptuje subskrypcji.
Komórkowy
To nagranie zostało wykonane bez zidentyfikowanego materiału wideo.
Ten iPhone nie może obecnie nagrywać filmów obydwoma aparatami.
Zmień motyw
Każdy film MP4 jest podzielony na części pobierane równolegle. Jeśli serwer odmówi, aplikacja sama przełączy się z powrotem na jedno połączenie i zmniejszy jego liczbę w przypadku zapełnienia serwera. Dotyczy kolejnych pobrań.
Ładowanie playlisty…
Ładuję Twoje playlisty…
Ładowanie sugestii…
Ładowanie trendów…
Ładowanie pełnego profilu…
Ładowanie…
Kanały
Cyfra %@
Szyfrowanie plików
Wybierz kod
Pięć
Światło (motyw)
Kod włączony · %@
Aktualny kod
Hasło
Kod weryfikacyjny
Zły kod. Spróbuj ponownie.
Nieprawidłowy kod.
Jak selfie
Konto
Zalogowane konto: %@\nTwoje lokalnie zapisane filmy zostaną zachowane.
Konto wylogowane.
Konta
Prywatność
Potwierdź kod
Potwierdź swój aktualny kod, aby wyłączyć blokadę.
Zaloguj się za pomocą adresu e-mail i hasła do swojego konta, aby odzyskać ulubione, playlisty, subskrypcje i historię.
Zaloguj się, aby uzyskać dostęp do tej sekcji.
Zaloguj się na swoje konto w zakładce Konto, aby subskrybować usługę %@.
Zaloguj się na swoje konto, aby subskrybować usługę %@.
Połączono
Zalogowano się pomyślnie.
Połączono · %@
Zaloguj się
Logowanie…
Nie można połączyć się z kamerą %@.
Połączenie niedostępne.\nSprawdź swoją sieć i spróbuj ponownie.
Wolne połączenie, pobieranie trwa…
Połączenie utracone
Wymagane logowanie
Połączenia na wideo
Przechowuje Twoje hasło i Twoje konto
Kontynuuj
Kontynuuj oglądanie
Kopiuj
Skopiuj link
Kolor akcentujący
Domyślnie wycisza dźwięk po otwarciu odtwarzacza
Twórca
Nie udało się utworzyć
Utwórz (prywatny)
Utwórz (publiczne)
Utwórz prywatną playlistę i dodaj do niej ten film.
OK, pokażemy Ci mniej tego.
W tym filmie · %@konto%@
W ostatnim filmie: %@
Powrót do Internetu
Prosi o potwierdzenie przed pobraniem bez Wi-Fi
Dwa
Dostępne w trybie offline
Dostępne w trybie offline ✓
Dostępne w trybie offline
Dostępne w trybie offline · brak VPN
Podziel
Dane %@
Dane mobilne
Czas trwania %@
Min. czas trwania: %@ min
Minimalny czas trwania
Zacznij
Zacznij od %@
Odszyfrowywanie wideo.
Odszyfrowanie obu kamer.
Odszyfrowanie i połączenie obu kamer.
Dekodowanie: %@
Rozłączony
Już dostępne w Koncie › Filmy offline
Już dostępny offline
Rozpoczyna się w rozdzielczości 480p, aby uniknąć przerw
Uruchamia wideo natychmiast po otwarciu odtwarzacza
Anulowano subskrypcję od %@
Wyłączone
Wył.: „Film” pozostaje w menu (przytrzymaj środek)
Odblokuj za pomocą Face ID lub Touch ID
Odblokuj aplikację
Usuń postęp odtwarzania
Wyczyść wpis
Usuń ostatnią cyfrę
Efekt lustra (przedni aparat)
Czekam
Oczekiwanie (odtwarzanie w toku)
Oczekiwanie na sieć — zostanie wznowione automatycznie
Czekam na sieć…
W toku
W kolejce
Wstrzymane podczas odtwarzania — zostanie wznowione automatycznie
Wstrzymano · %@
Nagranie %@
Trwa nagrywanie, %@
Nagranie nie zostało zapisane
Nagranie zapisane
Nagrania usunięte.
Zapisz
Zapisz w Zdjęciach
Zapisać w Zdjęciach?
Nagraj dźwięk (mikrofon)
Zapisano w Zdjęciach
Wprowadź 6-cyfrowy kod wysłany na adres %@.
Błąd
Błąd HTTP %@
Błąd odczytu strumienia
Błąd sieci (%@)
Za mało miejsca na film (mniej niż 500 MB wolnego miejsca).
Za mało miejsca — zwolnij miejsce, a następnie dotknij, aby wznowić.
Wymagaj kodu
Nie udało się wyeksportować
Poprzednie wyrażenie
Ulubiony
Nie można dodać ulubionego: %@
Ulubiony ✓
Ulubione
Zamknij
Szczegóły
Nieczytelny zaszyfrowany plik
Nie znaleziono pliku — dotknij, aby pobrać ponownie.
Nie znaleziono pobranego pliku
Przewodowy
Film: %@
Filmowanie obydwoma aparatami jednocześnie nie jest obsługiwane na tym iPhonie (iPhone XS / XR lub nowszy).
Film podczas odtwarzania
Film w trakcie odtwarzania — aparat włącza się dopiero teraz
Filtry
Rozmywa ekran po wyjściu z aplikacji
Sprawia, że przewijanie siatki jest płynniejsze
Strumień wideo niedostępny.
Utrzymuj tę prędkość dla wszystkich Shorties
Gesty (odtwarzacz i Shorties): przytrzymaj jedną stronę wideo → 2×. Nie puszczając, przesuń w dół → 2× zablokowane. Po zablokowaniu, ponowne przytrzymanie niczego nie zmienia; przytrzymaj ponownie, a następnie przesuń w dół → z powrotem do 1×. Przytrzymaj środek → menu prędkości. Gracz: kliknij dwukrotnie w lewo/prawo → −10 s / +10 s (sumuje), kliknij dwukrotnie środek → wypełnij ekran. Shorties: przesuń w lewo → profil twórcy.
HD: włączone
HD: wyłączone
HLS: brak strumienia
Historia
Nieaktywny
Offline · nie wymaga połączenia
Offline · pobrane filmy
Osiem
Nieprawidłowy identyfikator listy odtwarzania.
Nieprawidłowe dane uwierzytelniające.
Obraz w obrazie (PiP)
Nie można otworzyć kamery %@.
Nie udało się wczytać tego profilu.\nPociągnij w dół, aby spróbować ponownie.
Nie można załadować Shorties.\nSprawdź swoje połączenie.
Nie udało się utworzyć playlisty.
Nie udało się połączyć z serwerem logowania.
Nie udało się uzyskać strumienia wideo. %@
Dołącz obejrzany film
Dołącz obejrzany film: %@
Wstawka
Przerwane przez iOS
Na stronie logowania nie znaleziono tokenu zabezpieczającego.
Nie można uruchomić aparatu.
Kamera włącza się dopiero po dokonaniu wyboru.
Lista „Zapisane” jest już pusta.
Żądanie uwierzytelnienia nie powiodło się.
Odtwarzany film jest dodawany na żywo do Twojego nagrania (wszystko pozostaje w aplikacji). Dotyczy następnego nagrania.
Nie udało się dodać filmu.
Nie udało się przygotować filmu.
Film zostanie skopiowany do biblioteki zdjęć iPhone'a: ​​nie będzie już chroniony blokadą calcul'ette.
Film był za krótki lub praca kamery została przerwana.
Rozpocznij wyciszenie filmów
Nie można znaleźć pliku tego filmu.
Plik jest dzielony na części pobierane w tym samym czasie (jak Prism / IDM). Szybciej, gdy serwer ogranicza każde połączenie.
Nie można znaleźć pliku.
Tryb niskiej przepustowości (Ustawienia) wymusza 480p.
Serwer odmówił wykonania operacji.
Kelner odmówił ulubionemu.
Serwer odmawia pobierania fragmentów
Autoodtwarzanie
Odtwarzanie offline nie powiodło się. %@
Odtwarzanie nie powiodło się
Odtwarzanie nie powiodło się. %@
Odtwarzanie wideo
%@Film%@ zapisany%@ lokalnie na tym urządzeniu zostanie usunięty (nie ma to wpływu na Twoje ulubione online).
Obydwa
Obydwa aparaty
Obydwa aparaty: nieobsługiwane w tym iPhonie
Te dwa kody nie pasują do siebie. Zacznij od nowa.
Najwyżej oceniane
Opcje odtwarzania i wyświetlania powrócą do ustawień domyślnych. Twoje hasło i Twoje konto pozostaną nienaruszone.
Najczęściej oglądane
Pobieranie jest kontynuowane normalnie.
Pobrane filmy odtwarzają się bez połączenia z Kontem › Filmy offline. Pozostają w aplikacji (niewidoczne w Zdjęciach), szyfrowane (AES-256) pod neutralnymi nazwami i chronione blokadą. Inteligentne pobieranie: jest kontynuowane w tle, samoczynnie wznawiane po przerwaniu pobierania lub zamknięciu aplikacji i daje pierwszeństwo oglądanemu filmowi (tylko jednorazowo z niskim priorytetem lub wstrzymywane, jeśli połączenie jest słabe). Wiele połączeń: każdy film jest pobierany w kilku fragmentach jednocześnie, aby działać szybciej.
Bezpłatny
Wolny · %@ cyfr
Uwalnia %@
Zwalnia pamięć RAM i pamięć podręczną dysku
Link skopiowany
Link do subskrypcji niedostępny dla tego profilu.
Link do playlisty jest niedostępny.
Link wygasł (HTTP %@)
Link wygasł, zażądano nowego linku
Zagraj
Graj od początku
Graj i filmuj
Graj offline
Odtwórz wideo
Długość kodu
Długość dowolna: od %@ do %@ cyfr, następnie dotknij ✓. Otwierając aplikację, musisz także dotknąć ✓.
Ukrywa nawet ekran kodu podczas uruchamiania
Ukryj w przełączniku aplikacji na iOS
Ukryj lub pokaż podgląd
Moje nagrania
Moje filmy offline
Pauza
Odmowa mikrofonu: wideo zostanie nagrane bez dźwięku.
Najwyżej oceniane
Zalecane miniatury · nieskończone przewijanie
Tryb niskiej przepustowości
Zmień hasło
Modele
Moje konto
Hasło
Pomnóż
Nic nie zmieniaj
Dziewięć
Nazwa playlisty
Nie
Nie zalogowany
Nieobsługiwane na tym iPhonie
Nie, tylko aparat
Ocena
Min. ocena: %@
Minimalna ocena
Nowe łącze
Nowe połączenie…
Nowość dzisiaj
Nowy
Nowa playlista
Otwieranie…
Otwórz Ustawienia
Otwórz bezpośrednio w kalkulatorze
Otwórz szczegóły
Otwórz stronę wideo
Otwórz wideo
Otwórz profil %@
Otwórz ustawienia VPN na iOS
Strona wideo: %@.
Strona wideo niedostępna.
Strona wideo lub token są niedostępne.
Domyślne
Ustawienia
Udostępnij
Udostępnij…
Brak połączenia
Brak połączenia z Internetem
Nie jestem zainteresowany
Następnie gra automatyczna
Dla %@ filmów
W trakcie (lub tuż przed) filmem dotknij przycisku 🎥, aby filmować przednią, tylną lub obiema kamerami. Kamera włącza się tylko wtedy, gdy o to poprosisz.
Podczas korzystania z aplikacji
Podczas odtwarzania
Podczas „%@”
Trafność
Małe ruchome okienko podczas nagrywania
Szybka playlista konta
Najdłuższy
Najdłuższy
Plus lub minus
Najnowszy
Najczęściej oglądane
Popularne
Dla ciebie
Procent
Prywatny
Profil @%@
Postęp odtwarzania został usunięty.
Sugeruje pobrane filmy w przypadku utraty połączenia
Oferowane wyłącznie na ekranie kodu
Oferowane jako pierwsze w menu 🎥. Aparat włącza się dopiero po dotknięciu „Film”.
Chroń otwieranie aplikacji
Pobierz wstępnie
Pobranie wstępne (bufor)
Wstępne ładowanie miniatur
Preferencje zresetowane.
Przygotowuję połączenia…
Przygotowuję pobieranie…
Przygotowanie…
Ostrzegaj o komórkowej transmisji danych
Opublikowano w dniu %@
Jakość: %@str
Jakość: 480p (słabe połączenie)
Jakość: automatyczna
Jakość nagrywania
Jakość
Jakość pobierania
Jakość pobierania
Preferowana jakość wideo
Gdy rozpoczynasz odtwarzanie wideo, pobieranie w trybie offline daje pierwszeństwo odtwarzaniu, a następnie samoistnie wznawia.
Maksymalna ilość plików wideo pobranych wcześniej i przechowywanych na urządzeniu. Im jest większy, tym mniej zakłóceń na wolnym łączu.
Cztery
Odśwież sesję
Odśwież Shorties
Zwolnione podczas odtwarzania
Zwolnij
Ranga
Przycięcie czarnych pasków w formacie 16:9
Szukaj
Szukaj filmów, gwiazd, kanałów…
Sugerowane wyszukiwania
Zacznij od początku
Aby wznowić pobieranie, połącz się ponownie z Internetem.
Wstecz 10 s
Wypełnij ekran
Zmień nazwę
Wznawia każdy film od ostatniej pozycji (przycisk Zacznij od początku)
Wznów
Wznów od początku
Wznów tam, gdzie skończyłem
Wznów o %@
Wznawianie po zamknięciu aplikacji…
Automatyczne wznowienie
Wznawianie o %@ · Zacznij od nowa
Wznawianie…
Usuwa czarne paski z miniatur 4:3
Usuń z ulubionych
Usunięto z ulubionych
Usunięto z zapisanych filmów
Wróć
Opinia dotykowa
Pobierz ponownie
Sprawdź ponownie
Koralowa czerwień
Reakcja
Najnowsze
Spróbuj ponownie
Ustawienia
Ustawienia VPN
Zresetuj
Zresetuj preferencje
Zresetować preferencje?
Nieoczekiwana odpowiedź z serwera logowania.
Niestabilna sieć
Wynik
Subskrybuj
Dotyczy pojedynczego aparatu. Z obiema kamerami: maksymalnie 720p.
Wpis kodu
Najpierw wpisz swój aktualny kod.
Wprowadź %@-cyfrowy kod. Zostanie to potwierdzone automatycznie.
Wpisz termin lub przejdź do „Konta”, aby przeglądać gwiazdy, modele i kanały.
Wpisz swój kod, aby otworzyć aplikację.
Wpisz swój kod, a następnie dotknij ✓.
Wprowadź ponownie cyfry %@.
Wprowadź swój kod ponownie, a następnie dotknij ✓.
Zapisuję…
Zaloguj się
Zaloguj się na konto
Wyloguj się
Wylogować się?
Wyloguj się z konta
Zrezygnuj z subskrypcji
Zaloguj się ponownie
Wstępnie pobrane segmenty (maks. %@)
Siedem
Serwer: HTTP %@
Serwer zajęty (HTTP %@)
Sesja i pliki cookie zsynchronizowane.
Sesja wygasła — zaloguj się ponownie w zakładce Konto.
Ciemny (motyw)
Wyłącz dźwięk
Dźwięk mikrofonu
Dźwięk mikrofonu: włączony
Dźwięk mikrofonu: wyłączony
Wyjście wideo niedostępne (kamera %@).
Odejmij
Gwiazdy i modele
Podąża za ustawieniami urządzenia
Usuń
Usunąć to nagranie?
Usuń pobieranie
Usunąć pobieranie?
Usunąć zapisane filmy?
Usuń wszystkie nagrania
Usunąć wszystkie nagrania?
Usuń wszystkie filmy offline
Usunąć wszystkie filmy offline?
Na stronie filmu kliknij „Pobierz offline” (przytrzymaj, aby wybrać jakość). W Shorties: przytrzymaj środek ekranu › „Pobierz offline”.\n\nPobrane filmy odtwarzają się bez połączenia.
Systemu
Tagi: %@
Bufor wideo został wyczyszczony.
Trendy
Dzisiejsze trendy
Przetestuj kalkulator wabika
Kliknij film, aby otworzyć jego stronę.
Stuknij, aby grać w trybie offline · przesuń w lewo, aby usunąć · przytrzymaj, aby uzyskać więcej opcji.
Kliknij, aby wstrzymać
Kliknij, aby wznowić
Zawsze tryb jasny
Zawsze tryb ciemny
Wszystko
Wszystkie pobieranie zostaje zawieszone podczas odtwarzania, a następnie samoczynnie wznowione.
Wyczyść wszystko
Wstrzymaj wszystko
Wznów wszystko
Usuń wszystko
Wszystko
Sortuj: %@
Sortuj według
Trzy
Pobiera resztę filmu z wyprzedzeniem — idealne rozwiązanie w przypadku słabych połączeń
Pobieranie aplikacji HLS nie jest możliwe na tym urządzeniu.
Pobieranie anulowane
Pobieranie już trwa
Pobieranie przerwane — dotknij, aby wznowić.
Rozpoczęto pobieranie · Konto › Filmy offline
Pobieranie rozpoczęte · znajdź je w Koncie › Filmy offline
Pobierz usunięte
Pobieranie podczas odtwarzania
Pobieram… %@
Pobierz
Pobierz offline
Pobierz offline (%@p)
Pobrano · %@
Nieprawidłowy adres URL uwierzytelniania.
Nieprawidłowy adres URL logowania.
Nieprawidłowy ulubiony adres URL.
Nieprawidłowy adres URL
Jeden
Tylko jedno pobieranie na raz, z niskim priorytetem, podczas odtwarzania.
Pojedyncze połączenie…
Domyślnie tylko filmy HD
Aby się zalogować, użyj adresu e-mail swojego konta (nie nazwy użytkownika).
Połączono z VPN
Połączenie VPN ✓
VPN spadł
VPN rozłączony
VPN rozłączony · dostępne filmy offline
Zewnętrzna sieć VPN
Wymagana weryfikacja dwuczynnikowa.
Potwierdź
Potwierdź kod
Blokada hasłem
Blokada hasłem wyłączona.
Zablokuj teraz
Podaj tytuł playlisty.
Wprowadź adres e-mail powiązany z Twoim kontem (nie nazwę użytkownika).
Wpisz otrzymany kod.
Proszę podać swój adres e-mail i hasło.
Opróżnij listę „Zapisanych”.
Wyczyść pamięć podręczną obrazów
Wyczyść bufor wideo
Wideo
Film dodany do playlisty
Oryginalne wideo
Duży film + miniatura kamery
Wstawka wideo
Wideo w trybie offline
Film niedostępny
Film pobrany
Filmy
Oryginalne filmy
Filmy profilowe
Filmy offline
Usunięto filmy offline.
Filmy, nagrania, miniatury i pamięć podręczna zaszyfrowane w trybie offline (AES-256) za pomocą klucza przechowywanego w pęku kluczy tego iPhone'a. Neutralne nazwy plików: przeglądanie plików aplikacji nic nie da się odczytać.
Lokalne filmy wideo zostały usunięte.
Filmy, gwiazdy, modele, kanały…
Fioletowy
Punkt dziesiętny
Prędkość
Szybkość odtwarzania
Szybkość i opcje
Zobacz
Zobacz szczegóły
Zobacz oryginalny film
Zobacz profil
Zobacz oryginalne filmy (%@)
Obejrzyj moje filmy offline
Tutaj pojawią się Twoje zapisane filmy.\nZaloguj się, aby odzyskać ulubione konta.
Twoje lokalnie zapisane filmy i hasło zostaną zachowane.
Twoje lokalnie zapisane filmy zostaną zachowane.
Twoja zewnętrzna sieć VPN właśnie się rozłączyła. Twoje połączenie nie jest już chronione.
Twoje połączenie ponownie przechodzi przez VPN.
Nie masz połączenia Wi-Fi. Pobrać mimo to?
Nie masz połączenia Wi-Fi. Film 720p często waży od 150 do 300 MB. Pobrać mimo to?
Jesteś offline
Jesteś offline — pobrane filmy są nadal dostępne.
Widoki
Sprawdzam…
Sprawdź przy uruchomieniu
Szybkie Wi-Fi: tylko jedno pobranie z niskim priorytetem. Słabe połączenie, komórkowe lub ładowanie wideo: wstrzymane, wznowione po zakończeniu odtwarzania.
Zero
tył
obliczanie pozostałego czasu…
calcul'ette sprawdza, czy zewnętrzna sieć VPN jest aktywna (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN…). Kontrola działa w tle zaraz po otwarciu aplikacji, nawet przed odblokowaniem; alert pojawia się zaraz po odblokowaniu. Brak komunikatu, jeśli VPN jest podłączony.
kanały
już
grać
Pozostało %@ min
Pozostało %@ min %@ s
Pozostało %@
Pozostało %@ godz. %@
pozostał ponad dzień
wideo
filmy
Za każdym razem, gdy aplikacja się otwiera
Polecane
O
Obejrzyj później
Nie udało się
Niepowodzenie: %@
Logowanie nie powiodło się.
Weryfikacja kodu nie powiodła się.
Pobieranie nie powiodło się
Transmisja nie powiodła się
Nie udało się — spróbuj ponownie
Nie można zapisać (miejsce w pamięci?) — dotknij, aby wznowić.
Równe
Szmaragd
Stan
Stan VPN
Stan konta
▶︎ %@ oryginalne filmy
▶︎ 1 oryginalny film
🔒 Kamera i mikrofon NIGDY nie włączają się same: tylko po dotknięciu 🎥 „Film” (przed filmem lub w jego trakcie). Czerwona kropka REC pozostaje widoczna, gdy są one aktywne, a nagrywanie zatrzymuje się automatycznie, jeśli opuścisz wideo, aplikacja przejdzie w tło lub się zablokuje. Filmy pozostają w aplikacji, zaszyfrowane, poza iCloud, nigdy nie są wysyłane przez Internet ani dodawane do Zdjęć bez Twojej zgody.
🔒 Prywatne: przechowywane tylko w aplikacji, szyfrowane przez iOS, nigdy nie wysyłane przez Internet ani nie dodawane do Zdjęć bez Twojej zgody i chronione blokadą.
Język interfejsu
Język
Tłumacz tytuły filmów
Tytuły filmów są tłumaczone przez Internet (Tłumacz Google). Pozostała część interfejsu jest tłumaczona lokalnie, bez połączenia.
Zmień język
Zastosuj
Zastosowano język.
Francuski
Systemowe (%@)
Interfejs jest tłumaczony lokalnie (nie wymaga połączenia). Tylko tytuły wideo mogą być tłumaczone przez Internet, jeśli opcja jest włączona.
Automat
Normalne
Pauza
Lista odtwarzania
Listy odtwarzania
Sugestie
Wersja
Góra
Shorties
Shortie
Gwiazdy
"""#,
        "ru": #"""
\n%@ доступен на iPhone
  Член  
  🏆 Отмеченный наградами  
 (не поддерживается)
 (рекомендуется)
 Нажмите ✓ для подтверждения.
 · уменьшенные данные
 · по умолчанию
%@ KB/s
%@ MB
%@ MB/s
%@ тыс. просмотров
%@миллионов просмотров
%@ MB
%@ MB/s
%@ GB
%@ (буфер)
%@ подписчиков
%@ показано
%@ заблокирован · проведите пальцем по ↓, чтобы вернуться к 1×
%@ заблокирован · нажмите еще раз + проведите по ↓ 1×
%@ бета (%@)
%@ цифр
%@ соединений
%@ ждёт
%@ в разработке
%@ в разработке (%@)
%@ приостановлено
%@ запись%@ · %@
%@ будет освобожден.
%@ будет освобожден. Это невозможно отменить.
Введено %@ из %@ цифр
%@ заблокирован · нажмите, чтобы отменить
%@ видео%@
%@ видео%@ в списке · офлайн-видео не затрагивается
%@ видео%@ доступно%@ без подключения.
%@ видео%@ · использовано %@
%@ видео
%@ видео, воспроизводимых во время записи, по порядку. Коснитесь видео, чтобы открыть его страницу.
%@ просмотров
%@ · %@ — Аккаунт › Мои записи
%@ · истекло время ожидания
%@ · проведите ↓, чтобы заблокировать
%@ · повторная попытка через %@ с.
%@ · нажмите, чтобы приостановить
%@ элемент%@ · %@ будет освобожден.
%@ — нажмите, чтобы возобновить.
%@ — неудачно после %@ попыток. Нажмите, чтобы возобновить.
%@p · удерживайте, чтобы выбрать качество
1 (выкл.)
1 ГБ (макс.)
1 камера
100% нативная версия iOS · 0 WebView
100 MB
1× · нормальная скорость
250 MB
2× заблокировано · нажмите еще раз + проведите по экрану ↓, чтобы 1×
2× · проведите пальцем по ↓, чтобы заблокировать
480p (экономия данных)
500 MB
720p: хороший баланс качества и места (≈ 150–300 МБ на 10 мин).
Подписки
Подписан на %@
Подписался ✓
Подписчики
Главная
Доступ запрещен
Доступ к камере запрещен. Разрешите это в Настройки › calcul'ette › Камера.
Включить или выключить звук
Добавить
Адрес электронной почты аккаунта
Показать предварительный просмотр
Показать или скрыть пароль
Не удалось добавить
Сервер отказался его добавить.
Добавляет изображение текущего видео к окончательной записи.
Добавить в избранное
Добавить в плейлист
Добавлено в избранное
Добавлено в сохраненные видео.
Добавлено в «%@»
Добавлено в «Посмотреть позже»
Оповещение после разблокировки, если VPN отключен
Оповещение, если VPN отключится
Отмена
Отменить загрузку
Предварительный просмотр: показано
Предварительный просмотр: скрыто
Предварительный просмотр камеры. Нажмите, чтобы увеличить, перетащите, чтобы переместить.
Внешний вид
Через 1 минуту
Через 5 минут
После прерывания, ошибки или закрытия приложения загрузка возобновляется с того места, где она была остановлена.
Задний
Остановить запись
Остановить запись камеры
Остановитесь в конце видео
Не удалось собрать файл
Совет: удерживайте левую или правую сторону видео в два раза больше, затем проведите пальцем вниз, чтобы заблокировать его.
Минимум %@ цифр.
На данный момент Shorties нет в наличии.
Нет активного VPN
Внешний VPN не активен (Mullvad, NordVPN, Proton…). Ваше соединение не защищено.
В вашем аккаунте не обнаружено подписок.
В этом разделе ничего нет.
Нет записей
Никаких записей.
Поток не найден
Профиль не найден.
Нет результатов видео. Проверьте подключение или попробуйте другой термин.
VPN-туннель не обнаружен · нажмите, чтобы проверить еще раз
Нет подключения к Интернету. Загрузите видео, чтобы смотреть их офлайн.
Данные не получены
На данный момент предложений не найдено.
На данный момент трендов нет.
Нет видео
В этом плейлисте нет видео.
Нет офлайн-видео
Нет офлайн-видео.
Нет недавно воспроизведенных видео.\nВидео добавляется в историю только тогда, когда вы начинаете его воспроизводить.
Видео не отмечено
Для этой записи не отмечено видео
Для этого профиля видео не найдено.
Также в этом видео · %@аккаунт%@
Авто (рекомендуется 720p)
Автоматически (в зависимости от соединения)
Разрешить Face ID / Touch ID
Разрешите добавление фотографий в Настройки › calcul'ette › Фотографии.
Вперед на 1 мин.
Вперед 10 с
Фронт
Баннер «Вы офлайн»
Красные полосы: «Возобновить» и «Продолжить просмотр».
iOS Синий
Кнопка подписки или токен не найдены для этого профиля.
🎥 кнопка в плеере
Кэш изображений очищен.
Вычисление оставшегося времени…
Камера
%@ камера недоступна.
%@ камера не найдена.
Задняя камера
Фронтальная камера
Камера по умолчанию
Камера во время воспроизведения
Категория
Категория: %@
Категории: %@
Этот участник является частным и не принимает подписки.
Сотовая связь
Эта запись была сделана без идентифицированного видео.
Этот iPhone сейчас не может снимать обеими камерами.
Изменить тему
Каждое видео MP4 разделено на части, загружаемые параллельно. Если сервер отказывает, приложение само переключается обратно на одно соединение и уменьшает количество, если сервер перегружен. Применяется к следующим загрузкам.
Загрузка плейлиста…
Загрузка плейлистов…
Загрузка предложений…
Загрузка тенденций…
Загрузка полного профиля…
Загрузка…
Каналы
Цифра %@
Шифрование файлов
Выберите код
Пять
Свет (тема)
Код на · %@
Текущий код
Код доступа
Код подтверждения
Неправильный код. Попробуйте еще раз.
Неверный код.
Как селфи
Аккаунт
Вошедший аккаунт: %@\nВаши локально сохраненные видео будут сохранены.
Аккаунт вышел из аккаунта.
Счета
Конфиденциальность
Подтвердите код
Подтвердите свой текущий код, чтобы отключить блокировку.
Войдите в систему, используя адрес электронной почты и пароль своей учетной записи, чтобы получить доступ к избранному, плейлистам, подпискам и истории.
Войдите, чтобы получить доступ к этому разделу.
Войдите в свою учетную запись на вкладке «Учетная запись», чтобы подписаться на %@.
Войдите в свою учетную запись, чтобы подписаться на %@.
Подключено
Вы вошли в систему успешно.
Подключено · %@
Войти
Вход в систему…
Не удалось подключиться к камере %@.
Соединение недоступно.\nПроверьте свою сеть и повторите попытку.
Медленное соединение, загрузка продолжается…
Соединение потеряно
Требуется вход
Соединений на видео
Сохраняет ваш пароль и вашу учетную запись
Продолжить
Продолжить просмотр
Копировать
Копировать ссылку
Акцентный цвет
Отключает звук по умолчанию при открытии плеера
Создатель
Не удалось создать
Создать (Частный)
Создать (публичный)
Создайте личный плейлист и добавьте в него это видео.
Хорошо, мы покажем вам это меньше.
В этом видео · %@аккаунт%@
В финальном видео: %@
Вернуться в онлайн
Запрашивает подтверждение перед загрузкой без Wi-Fi.
Два
Доступно офлайн
Доступно офлайн ✓
Доступно офлайн
Доступно офлайн · без VPN
Разделить
Данные %@
Мобильные данные
Продолжительность %@
Мин. продолжительность: %@ мин.
Минимальная продолжительность
Старт
Начать с %@
Расшифровка видео.
Расшифровка обеих камер.
Расшифровка и объединение обеих камер.
Декодирование: %@
Отключено
Уже доступно в Аккаунте › Офлайн-видео
Уже доступно офлайн
Запускается в разрешении 480p, чтобы избежать прерываний
Запускает видео сразу после открытия плеера
Отменил подписку на %@
Выкл.
Выкл.: «Фильм» остается в меню (удерживайте центр)
Разблокируйте с помощью Face ID или Touch ID
Разблокировать приложение
Стереть прогресс воспроизведения
Очистить запись
Удалить последнюю цифру
Зеркальный эффект (передняя камера)
Ожидание
Ожидание (идет воспроизведение)
Ожидание сети — возобновится автоматически
Ожидание сети…
В процессе
В очереди
Приостановлено во время воспроизведения — возобновится автоматически
Приостановлено · %@
Запись %@
Идет запись, %@
Запись не сохранена
Запись сохранена.
Записи удалены.
Сохранить
Сохранить в фотографии
Сохранить в фотографии?
Запись звука (микрофон)
Сохранено в фотографиях
Введите 6-значный код, отправленный на номер %@.
Ошибка
Ошибка HTTP %@
Ошибка чтения потока
Ошибка сети (%@)
Недостаточно места для видео (менее 500 МБ свободно).
Недостаточно места. Освободите место и нажмите, чтобы продолжить.
Требовать код
Не удалось экспортировать
Предыдущее выражение
Любимый
Не удалось добавить в избранное: %@
Любимое ✓
Избранное
Закрыть
Подробности
Нечитаемый зашифрованный файл
Файл не найден — нажмите, чтобы загрузить еще раз.
Загруженный файл не найден
Проводной
Фильм: %@
Съемка на обе камеры одновременно не поддерживается на этом iPhone (iPhone XS/XR или новее).
Фильм во время воспроизведения
Фильм во время воспроизведения — камера включается только сейчас
Фильтры
Размывает экран, когда выходишь из приложения
Делает прокрутку сетки более плавной
Видеопоток недоступен.
Держите эту скорость все время Shorties
Жесты (плеер и Shorties): удерживайте одну сторону видео → 2×. Не отпуская, проведите пальцем вниз → 2× заблокировано. После блокировки повторное удерживание ничего не меняет; удерживайте еще раз, затем проведите пальцем вниз → назад к 1×. Удерживайте центр → меню скорости. Игрок: дважды нажмите влево/вправо → −10 с / +10 с (суммируется), дважды коснитесь центра → заполните экран. Shorties: смахните влево → профиль автора.
HD: включено
HD: выкл.
HLS: нет потока
История
Оффлайн
Оффлайн · подключение не требуется
Офлайн · загруженные вами видео
Восемь
Неверный идентификатор плейлиста.
Неверные учетные данные.
Картинка в картинке (PiP)
Не удалось открыть камеру %@.
Не удалось загрузить этот профиль.\nПотяните вниз, чтобы повторить попытку.
Не удалось загрузить Shorties.\nПроверьте свое соединение.
Не удалось создать плейлист.
Не удалось связаться с сервером входа.
Не удалось получить видеопоток. %@
Включить просмотренное видео
Включить просмотренное видео: %@
Вставка
Прервано iOS
Токен безопасности не найден на странице входа.
Камера не могла запуститься.
Камера включается только после вашего выбора.
Список «Сохраненные» уже пуст.
Запрос аутентификации не выполнен.
Воспроизводимое видео добавляется в вашу запись в реальном времени (все остается в приложении). Применяется к следующей записи.
Видео не удалось добавить.
Видео не удалось подготовить.
Видео будет скопировано в библиотеку фотографий iPhone: оно больше не будет защищено блокировкой calcul'ette.
Видео было слишком коротким или работа камеры была прервана.
Начать видео с отключенным звуком
Файл этого видео не найден.
Файл разбит на загружаемые одновременно части (как Prism/IDM). Быстрее, когда сервер ограничивает каждое соединение.
Файл не найден.
Режим низкой пропускной способности (Настройки) обеспечивает разрешение 480p.
Сервер отказался выполнить операцию.
Сервер отказал фавориту.
Сервер отказывается скачивать по частям
Автозапуск
Офлайн-воспроизведение не удалось. %@
Воспроизведение не удалось
Воспроизведение не удалось. %@
Воспроизведение видео
%@ Видео,%@ сохраненное%@ локально на этом устройстве, будет удалено (ваше избранное в Интернете это не повлияет).
Оба
Обе камеры
Обе камеры: не поддерживаются на этом iPhone.
Два кода не совпадают. Начни заново.
Лучшие по рейтингу
Параметры воспроизведения и отображения вернутся к значениям по умолчанию. Ваш пароль и ваша учетная запись останутся нетронутыми.
Самые просматриваемые
Загрузки продолжаются нормально.
Загруженные видео воспроизводятся без подключения из Аккаунта › Видео в автономном режиме. Они остаются в приложении (невидимые в фотографиях), зашифрованы (AES-256) под нейтральными именами и защищены блокировкой. Умные загрузки: они продолжаются в фоновом режиме, возобновляются самостоятельно после отключения или закрытия приложения и отдают приоритет видео, которое вы смотрите (только по одному с низким приоритетом или приостанавливаются, если соединение слабое). Мультиподключение: каждое видео загружается сразу по несколько частей, чтобы идти быстрее.
Бесплатно
Бесплатно · %@ цифр
Бесплатно %@
Освобождает оперативную память и кэш диска
Ссылка скопирована
Ссылка на подписку недоступна для этого профиля.
Ссылка на плейлист недоступна.
Срок действия ссылки истек (HTTP %@)
Срок действия ссылки истек, запрошена новая ссылка
Играть
Играйте с самого начала
Играть и снимать
Играть оффлайн
Воспроизвести видео
Длина кода
Свободная длина: от %@ до %@ цифр, затем нажмите ✓. При открытии приложения вам также нужно будет нажать ✓.
Скрывает даже экран кода при запуске
Скрыть в переключателе приложений iOS
Скрыть или показать предварительный просмотр
Мои записи
Мои оффлайн видео
Пауза
Микрофон отключен: видео будет записываться без звука.
Лучшие по рейтингу
Рекомендуемые миниатюры · бесконечная прокрутка
Режим низкой пропускной способности
Изменить пароль
Модели
Мой аккаунт
Пароль
Умножить
Ничего не менять
Девять
Название плейлиста
Нет
Не авторизован
Не поддерживается на этом iPhone
Нет, только камера
Рейтинг
Мин. рейтинг: %@
Минимальный рейтинг
Новая ссылка
Новая ссылка…
Новое сегодня
Новый
Новый плейлист
Открытие…
Открыть настройки
Открыть прямо на калькуляторе
Открыть детали
Откройте страницу видео
Откройте видео
Открыть профиль %@
Откройте настройки iOS VPN
Страница видео: %@.
Страница видео недоступна.
Страница видео или токен недоступны.
По умолчанию
Настройки
Поделиться
Поделиться…
Нет связи
Нет подключения к Интернету
Не интересно
Автовоспроизведение дальше
Для %@ видео
Во время видео (или непосредственно перед ним) нажмите кнопку 🎥, чтобы снимать видео передней, задней или обеими камерами. Камера включается только тогда, когда вы просите.
Во время использования приложения
Во время воспроизведения
Во время «%@»
Актуальность
Небольшое подвижное окошко во время записи
Быстрый плейлист аккаунта
Самый длинный
Самый длинный
Плюс или минус
Новейший
Самые просматриваемые
Популярный
Для тебя
Процент
Частный
Профиль @%@
Ход воспроизведения очищен.
Предлагает загруженные видео при потере соединения.
Предлагается только на экране кода
Предлагается первым в 🎥 меню. Камера включается только при нажатии «Снимать».
Защитите открытие приложения
Предварительная загрузка
Предварительная загрузка (буфер)
Предварительная загрузка миниатюр
Настройки сброшены.
Подготовка соединений…
Подготовка загрузки…
Подготовка…
Предупреждать о мобильных данных
Опубликовано %@
Качество: %@р
Качество: 480p (слабая связь)
Качество: Авто
Качество записи
Shorties качество
Качество загрузки
Качество загрузки
Предпочтительное качество видео
Когда вы запускаете видео, автономная загрузка отдает приоритет воспроизведению, а затем возобновляется сама собой.
Максимальный объем видео, заранее загруженного и сохраненного на устройстве. Чем он больше, тем меньше прерываний на медленном соединении.
Четыре
Обновить сеанс
Обновить Shorties
Замедлено во время воспроизведения
Помедленнее
Ранг
Обрезка черных полос 16:9
Поиск
Поиск видео, звезд, каналов…
Предлагаемые поисковые запросы
Начни сначала
Повторно подключитесь к Интернету, чтобы возобновить загрузку.
Назад 10 с
Заполните экран
Переименовать
Возобновляет каждое видео с последней позиции (кнопка «Начать сначала»)
Резюме
Возобновить с самого начала
Возобновить с того места, где я остановился
Возобновить работу в %@
Возобновление после закрытия приложения…
Автоматическое резюме
Возобновление в %@ · Начать заново
Возобновление…
Удаляет черные полосы на миниатюрах формата 4:3.
Удалить из избранного
Удалено из избранного
Удалено из сохраненных видео.
Вернуться назад
Тактильная обратная связь
Загрузите еще раз
Проверьте еще раз
Кораллово-красный
Реакция
Недавние
Попробуйте еще раз
Настройки
Настройки VPN
Сброс
Сбросить настройки
Сбросить настройки?
Неожиданный ответ от сервера входа.
Нестабильная сеть
Результат
Подписаться
Применяется к одной камере. С обеими камерами: максимум 720p.
Ввод кода
Сначала введите текущий код.
Введите %@-значный код. Это будет подтверждено автоматически.
Введите термин или переключитесь на «Аккаунты», чтобы просмотреть звезд, моделей и каналы.
Введите свой код, чтобы открыть приложение.
Введите свой код, затем нажмите ✓.
Введите цифры %@ еще раз.
Введите свой код еще раз, затем нажмите ✓.
Сохранение…
Войти
Войдите в учетную запись
Выйти
Выйти?
Выйти из аккаунта
Отписаться
Войдите снова
Предварительно загруженные сегменты (максимум %@)
Семь
Сервер: HTTP %@
Сервер занят (HTTP %@)
Сеанс и файлы cookie синхронизированы.
Срок действия сеанса истек — войдите снова во вкладке «Аккаунт».
Темный (тема)
Звук выключен
Звук микрофона
Звук микрофона: включен
Звук микрофона: выключен
Видеовыход недоступен (камера %@).
Вычесть
Звезды и модели
Соответствует настройке устройства
Удалить
Удалить эту запись?
Удалить загрузку
Удалить загрузку?
Удалить сохраненные видео?
Удалить все записи
Удалить все записи?
Удалить все офлайн-видео
Удалить все офлайн-видео?
На странице видео нажмите «Скачать офлайн» (удерживайте, чтобы выбрать качество). В Shorties: удерживайте центр экрана › «Загрузить в автономном режиме».\n\nЗагруженные видео воспроизводятся без подключения.
Система
Теги: %@
Видеобуфер очищен.
Тенденции
Сегодняшние тенденции
Проверьте калькулятор приманки
Коснитесь видео, чтобы открыть его страницу.
Нажмите, чтобы играть в автономном режиме · проведите пальцем влево, чтобы удалить · удерживайте, чтобы увидеть дополнительные параметры.
Нажмите, чтобы приостановить
Нажмите, чтобы возобновить
Всегда светлый режим
Всегда темный режим
Все
Все загрузки приостанавливаются во время воспроизведения, а затем возобновляются сами собой.
Очистить все
Приостановить все
Возобновить все
Удалить все
Все
Сортировать: %@
Сортировать по
Три
Заранее загружает остальную часть видео — идеально для слабого соединения.
Загрузка HLS на этом устройстве невозможна.
Загрузка отменена
Загрузка уже идет
Загрузка прервана — нажмите, чтобы возобновить.
Загрузка началась · Аккаунт › Офлайн-видео
Загрузка началась · найти его в Аккаунте › Офлайн-видео
Загрузка удалена
Загрузки во время воспроизведения
Загрузка… %@
Скачать
Скачать оффлайн
Скачать офлайн (%@p)
Загружено · %@
Неверный URL-адрес аутентификации.
Неверный URL-адрес для входа.
Неверный избранный URL.
Неверный URL-адрес
Один
Только одна загрузка за раз, с низким приоритетом, во время воспроизведения.
Одно подключение…
HD-видео только по умолчанию
Для входа используйте адрес электронной почты своей учетной записи (а не имя пользователя).
VPN подключено
VPN подключен ✓
VPN отключен
VPN отключен
VPN отключен · доступны офлайн-видео
Внешний VPN
Требуется двухфакторная верификация.
Подтвердить
Подтвердите код
Блокировка паролем
Блокировка паролем отключена.
Заблокировать сейчас
Пожалуйста, дайте название плейлисту.
Пожалуйста, введите адрес электронной почты, связанный с вашей учетной записью (а не ваше имя пользователя).
Пожалуйста, введите полученный код.
Пожалуйста, введите свой адрес электронной почты и пароль.
Очистить список «Сохраненные»
Очистить кеш изображений
Очистить видеобуфер
Видео
Видео добавлено в плейлист
Оригинальное видео
Большой значок видео + камеры
Видео-вставка
Оффлайн видео
Видео недоступно
Видео скачано
Видео
Оригинальные видео
Видео профиля
Оффлайн видео
Офлайн-видео удалены.
Автономные видео, записи, миниатюры и кэш зашифрованы (AES-256) с помощью ключа, хранящегося в связке ключей этого iPhone. Нейтральные имена файлов: ничего не читается при просмотре файлов приложения.
Локальные видео удалены.
Видео, звезды, модели, каналы…
Фиолетовый
Десятичная точка
Скорость
Скорость воспроизведения
Скорость и возможности
Посмотреть
Посмотреть детали
Посмотреть оригинальное видео
Посмотреть профиль
Посмотреть оригинальные видео (%@)
Посмотреть мои офлайн-видео
Здесь появятся сохраненные вами видео.\nВойдите, чтобы вернуть избранное в свой аккаунт.
Ваши локально сохраненные видео и ваш пароль будут сохранены.
Ваши локально сохраненные видео будут сохранены.
Ваш внешний VPN только что отключился. Ваше соединение больше не защищено.
Ваше соединение снова осуществляется через VPN.
Вы не подключены к Wi-Fi. Все равно скачать?
Вы не подключены к Wi-Fi. Видео 720p часто весит от 150 до 300 МБ. Все равно скачать?
Вы оффлайн
Вы не в сети — загруженные вами видео по-прежнему доступны.
Просмотры
Проверка…
Проверьте при запуске
Быстрый Wi-Fi: только одна загрузка с низким приоритетом. Слабое соединение, сотовая связь или загрузка видео: пауза, возобновление в конце воспроизведения.
Ноль
задний
расчет оставшегося времени…
calcul'ette проверяет, активен ли внешний VPN (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN…). Проверка запускается в фоновом режиме, как только приложение открывается, даже до его разблокировки; предупреждение появляется сразу после разблокировки. Нет сообщения, если VPN подключен.
каналы
уже
играя
осталось %@ мин.
Осталось %@ мин. %@ с.
%@ осталось
%@ ч. осталось %@
осталось больше суток
видео
видео
Каждый раз, когда приложение открывается
Рекомендуемые
О
Посмотреть позже
Не удалось
Не удалось: %@
Не удалось войти в систему.
Проверка кода не удалась.
Загрузка не удалась
Трансляция не удалась
Не удалось — попробуйте еще раз
Не удалось написать (место для хранения данных?) — нажмите, чтобы продолжить.
Равно
Изумрудный
Статус
Статус VPN
Статус аккаунта
▶︎ %@ оригинальных видео
▶︎ 1 оригинальное видео
🔒 Камера и микрофон НИКОГДА не включаются сами по себе: только при нажатии 🎥 «Снимать» (до или во время видео). Красная точка REC остается видимой, пока они активны, и запись автоматически останавливается, если вы выходите из видео, если приложение переходит в фоновый режим или блокируется. Видео остаются в приложении в зашифрованном виде, вне iCloud, никогда не отправляются через Интернет и не добавляются в «Фото» без вашего согласия.
🔒 Частное: хранится только в приложении, зашифровано iOS, никогда не отправляется через Интернет и не добавляется в фотографии без вашего согласия и защищено блокировкой.
Язык интерфейса
Язык
Перевести названия видео
Названия видео переведены через Интернет (Google Translate). Остальной интерфейс транслируется локально, без подключения.
Изменить язык
Применить
Язык применен.
Франсэ
Система (%@)
Интерфейс переводится локально (подключение не требуется). Если эта опция включена, через Интернет можно переводить только заголовки видео.
Авто
Нормальный
Пауза
Плейлист
Плейлисты
Предложения
Версия
Топ
Shorties
Shortie
Звезды
"""#,
        "uk": #"""
\n%@ доступний на iPhone
  Член  
  🏆 Удостоєний нагород  
 (не підтримується)
 (рекомендовано)
 Натисніть ✓, щоб підтвердити.
 · зменшені дані
 · за замовчуванням
%@ KB/s
%@ MB
%@ MB/s
%@k переглядів
%@M переглядів
%@ MB
%@ MB/s
%@ GB
%@ (буфер)
%@ передплатників
Показано %@
%@ заблоковано · проведіть ↓, щоб повернутися до 1×
%@ заблоковано · натисніть знову + проведіть ↓ для 1×
%@ бета (%@)
%@ цифр
%@ підключень
%@ очікує
Виконується %@
Виконується %@ (%@)
%@ призупинено
%@ запис%@ · %@
%@ буде звільнено.
%@ буде звільнено. Це неможливо скасувати.
Введено %@ з %@ цифр
%@ заблоковано · торкніться, щоб скасувати
%@ відео%@
%@ відео%@ у списку · офлайн-відео не впливає
%@ відео%@ доступне%@ без підключення.
%@ відео%@ · %@ використано
%@ відео
%@ відео, відтворених під час запису, по порядку. Торкніться відео, щоб відкрити його сторінку.
Переглядів: %@
%@ · %@ — Обліковий запис › Мої записи
%@ · минув час очікування
%@ · проведіть ↓, щоб заблокувати
%@ · повторна спроба через %@ с
%@ · торкніться, щоб призупинити
%@ елемент%@ · %@ буде звільнено.
%@ — торкніться, щоб продовжити.
%@ — не вдалося після %@ спроб, торкніться, щоб продовжити.
%@p · утримуйте, щоб вибрати якість
1 (вимкнено)
1 Гб (макс.)
1 камера
100% рідна iOS · 0 WebView
100 MB
1× · нормальна швидкість
250 MB
2× заблоковано · натисніть знову + проведіть ↓ для 1×
2× · проведіть ↓, щоб заблокувати
480p (заощадження даних)
500 MB
720p: хороший баланс між якістю та простором (≈ 150–300 МБ на 10 хв).
Підписки
Підписано на %@
Підписався ✓
Підписники
Додому
Доступ заборонено
Доступ до камери заборонено. Дозвольте це в налаштуваннях › calcul'ette › Камера.
Увімкніть або вимкніть звук
Додати
Електронна адреса облікового запису
Показати попередній перегляд
Показати або приховати пароль
Не вдалося додати
Сервер відмовився його додати.
Додає зображення поточного відео до остаточного запису.
Додати в обране
Додати до списку відтворення
Додано до обраних
Додано до збережених відео
Додано до “%@”
Додано до «Переглянути пізніше»
Сповіщення після розблокування, якщо VPN відключено
Сповіщати, якщо VPN переривається
Скасувати
Скасувати завантаження
Попередній перегляд: показано
Попередній перегляд: приховано
Попередній перегляд камери. Торкніться, щоб збільшити, перетягніть, щоб перемістити.
Зовнішній вигляд
Через 1 хв
Через 5 хв
Після випадання, помилки або закриття програми завантаження відновлюється там, де воно було зупинено.
Задня
Зупинити запис
Зупинити запис камери
Зупиніться в кінці відео
Не вдалося зібрати файл
Порада: утримуйте ліву або праву сторону відео 2×, а потім проведіть пальцем униз, щоб заблокувати його.
Принаймні %@ цифр.
Зараз немає Shorties.
Немає активного VPN
Немає активних зовнішніх VPN (Mullvad, NordVPN, Proton…). Ваше з'єднання не захищено.
У вашому обліковому записі не знайдено підписок.
У цьому розділі нічого немає.
Немає записів
Немає записів.
Потік не знайдено
Профіль не знайдено.
Немає результатів відео. Перевірте підключення або спробуйте інший термін.
Тунель VPN не виявлено · натисніть, щоб перевірити знову
Немає підключення до Інтернету. Завантажуйте відео, щоб переглядати їх офлайн.
Немає даних
Зараз не знайдено пропозицій.
Зараз немає доступних трендів.
Немає відео
У цьому списку відтворення немає відео.
Немає офлайн-відео
Немає офлайн-відео.
Немає нещодавно відтворених відео.\nВідео додається в історію лише тоді, коли ви починаєте його відтворювати.
Відео не помічено
Немає відео для цього запису
Для цього профілю не знайдено відео.
Також у цьому відео · %@ обліковий запис%@
Авто (рекомендовано 720p)
Автоматично (на основі підключення)
Дозволити Face ID / Touch ID
Дозвольте додавати фотографії в налаштуваннях › calcul'ette › фотографії.
Вперед на 1 хв
Вперед 10 с
Фронт
Банер «Ви поза мережею».
Червоні смуги, «Продовжити» та «Продовжити перегляд»
iOS Blue
Для цього профілю не знайдено кнопку або маркер підписки.
🎥 кнопка в плеєрі
Кеш зображень очищено.
Розрахунок часу, що залишився…
Камера
Камера %@ недоступна.
Камера %@ не знайдена.
Задня камера
Фронтальна камера
Камера за замовчуванням
Камера під час відтворення
Категорія
Категорія: %@
Категорії: %@
Цей учасник є приватним і не приймає підписки.
Стільниковий
Цей запис зроблено без ідентифікованого відео.
Цей iPhone зараз не може знімати обома камерами.
Змінити тему
Кожне MP4 відео розбивається на частини, які завантажуються паралельно. Якщо сервер відмовляється, програма сама повертається до одного підключення та зменшує кількість, якщо сервер насичений. Застосовується до наступних завантажень.
Завантаження списку відтворення…
Завантаження списків відтворення…
Завантаження пропозицій…
Завантаження тенденцій…
Завантаження повного профілю…
Завантаження…
Канали
Цифра %@
Шифрування файлів
Виберіть код
П'ять
Світло (тема)
Код на · %@
Поточний код
Пароль
Код підтвердження
Неправильний код. Спробуйте знову.
Невірний код.
Як селфі
Обліковий запис
Ви ввійшли в обліковий запис: %@\nВаші локально збережені відео будуть збережені.
Ви вийшли з облікового запису.
Облікові записи
Конфіденційність
Підтвердьте код
Щоб вимкнути блокування, підтвердьте поточний код.
Увійдіть, використовуючи адресу електронної пошти та пароль свого облікового запису, щоб повернути свої улюблені, списки відтворення, підписки та історію.
Увійдіть, щоб отримати доступ до цього розділу.
Увійдіть у свій обліковий запис на вкладці «Обліковий запис», щоб підписатися на %@.
Увійдіть до свого облікового запису, щоб підписатися на %@.
Підключено
Успішно ввійшли.
Підключено · %@
Увійдіть
Вхід…
Не вдалося підключитися до камери %@.
Підключення недоступне.\nПеревірте мережу та повторіть спробу.
Повільне з’єднання, завантаження триває…
З'єднання втрачено
Потрібен вхід
Підключення до відео
Зберігає ваш пароль і обліковий запис
Продовжити
Продовжити перегляд
Копія
Копіювати посилання
Акцентний колір
За умовчанням вимикає звук, коли відкривається плеєр
Творець
Не вдалося створити
Створити (приватне)
Створити (загальнодоступний)
Створіть приватний список відтворення та додайте до нього це відео.
Добре, ми будемо показувати вам менше цього.
У цьому відео · %@ обліковий запис%@
У останньому відео: %@
Знову онлайн
Запитує підтвердження перед завантаженням без Wi-Fi
Два
Доступний офлайн
Доступно офлайн ✓
Доступний офлайн
Доступно офлайн · без VPN
Розділити
Дані %@
Мобільні дані
Тривалість %@
Мін. тривалість: %@ хв
Мінімальна тривалість
Старт
Початок о %@
Розшифровка відео.
Розшифровка обох камер.
Розшифровка та об'єднання обох камер.
Декодування: %@
Відключено
Уже доступно в обліковому записі › Офлайн-відео
Уже доступний офлайн
Починається з роздільною здатністю 480p, щоб уникнути перерв
Запускає відео, щойно відкривається плеєр
Скасовано підписку на %@
Вимкнено
Вимкнено: «Фільм» залишається в меню (утримуйте центр)
Розблокувати за допомогою Face ID або Touch ID
Розблокуйте програму
Стерти прогрес відтворення
Очистити запис
Видалити останню цифру
Дзеркальний ефект (фронтальна камера)
Очікування
Очікування (відтворення триває)
Очікування мережі — відновиться автоматично
Очікування мережі…
В роботі
У черзі
Призупинено під час відтворення — відновиться автоматично
Призупинено · %@
Запис %@
Триває запис, %@
Запис не збережено
Запис збережено
Записи видалено.
Зберегти
Зберегти до фотографій
Зберегти у фото?
Запис звуку (мікрофон)
Збережено у фото
Введіть 6-значний код, надісланий на номер %@.
Помилка
Помилка HTTP %@
Помилка читання потоку
Помилка мережі (%@)
Недостатньо місця для зйомки (вільно менше 500 МБ).
Недостатньо пам’яті — звільніть місце та торкніться, щоб продовжити.
Вимагати код
Не вдалося експортувати
Попередній вираз
Улюблений
Не вдалося додати до вибраного: %@
Улюблений ✓
Вибране
Закрити
Подробиці
Нечитабельний зашифрований файл
Файл не знайдено — натисніть, щоб завантажити знову.
Завантажений файл не знайдено
Провідний
Фільм: %@
Зйомка обома камерами одночасно не підтримується на цьому iPhone (iPhone XS / XR або новіше).
Фільм під час відтворення
Фільм під час відтворення — камера включається тільки зараз
Фільтри
Розмиває екран, коли ви виходите з програми
Робить прокручування сітки більш плавним
Відеопотік недоступний.
Зберігайте цю швидкість для всіх Shorties
Жести (програвач і Shorties): тримайте одну сторону відео → 2×. Не відпускаючи, проведіть пальцем вниз → 2× заблоковано. Після блокування повторне утримання нічого не змінює; утримуйте ще раз, а потім проведіть пальцем вниз → назад до 1×. Утримуйте центр → меню швидкості. Гравець: двічі торкніться ліворуч/праворуч → −10 с / +10 с (додається), двічі торкніться центру → заповніть екран. Shorties: проведіть ліворуч → профіль творця.
HD: увімкнено
HD: вимкнено
HLS: немає потоку
Історія
Офлайн
Офлайн · підключення не потрібне
Офлайн · завантажені відео
Вісім
Недійсний ідентифікатор списку відтворення.
Недійсні облікові дані.
Картинка в картинці (PiP)
Не вдалося відкрити камеру %@.
Не вдалося завантажити цей профіль.\nПотягніть вниз, щоб повторити спробу.
Не вдалося завантажити Shorties.\nПеревірте підключення.
Не вдалося створити список відтворення.
Не вдалося підключитися до сервера входу.
Не вдалося отримати відеопотік. %@
Включити переглянуте відео
Включити переглянуте відео: %@
Врізка
Перервано iOS
Маркер безпеки не знайдено на сторінці входу.
Не вдалося запустити камеру.
Камера вмикається лише після вибору.
Список «Збережено» вже порожній.
Запит на автентифікацію не виконано.
Відео, яке відтворюється, додається до вашого запису в реальному часі (все залишається в додатку). Застосовується до наступного запису.
Не вдалося додати відео.
Не вдалося підготувати відео.
Відео буде скопійовано в бібліотеку фотографій iPhone: воно більше не буде захищене блокуванням calcul'ette.
Відео було занадто коротким, або камера переривалася.
Почати відео без звуку
Не вдається знайти файл цього відео.
Файл розбивається на частини, які завантажуються одночасно (наприклад, Prism / IDM). Швидше, коли сервер обмежує кожне з’єднання.
Файл не знайдено.
Режим низької пропускної здатності (Налаштування) примусово вмикає 480p.
Сервер відмовив у виконанні операції.
Сервер відмовив фавориту.
Сервер відмовляється від поштучного завантаження
Автовідтворення
Помилка офлайн-відтворення. %@
Помилка відтворення
Помилка відтворення. %@
Відтворення відео
%@Відео%@, збережене%@ локально на цьому пристрої, буде видалено (це не вплине на ваші онлайн-вибрані).
Обидва
Обидві камери
Обидві камери: не підтримуються на цьому iPhone
Два коди не збігаються. Почніть знову.
Найвищий рейтинг
Параметри відтворення та відображення повернуться до стандартних значень. Ваш пароль і обліковий запис залишаться недоторканими.
Найпопулярніші
Завантаження тривають у звичайному режимі.
Завантажені відео відтворюються без з’єднання з облікового запису › Офлайн-відео. Вони залишаються в програмі (невидимі у Photos), зашифровані (AES-256) під нейтральними іменами та захищені замком. Інтелектуальні завантаження: вони тривають у фоновому режимі, відновлюються самостійно після вимкнення чи закриття програми та надають пріоритет відео, яке ви переглядаєте (лише по одному за низьким пріоритетом або призупиняється, якщо з’єднання слабке). Мультиз'єднання: кожне відео завантажується відразу кількома частинами, щоб швидше.
Безкоштовно
Безкоштовно · %@ цифр
Звільняє %@
Звільняє оперативну пам'ять і дисковий кеш
Посилання скопійовано
Посилання для підписки недоступне для цього профілю.
Посилання на список відтворення недоступне.
Термін дії посилання закінчився (HTTP %@)
Термін дії посилання закінчився, запит на нове посилання
Грати
Грайте з самого початку
Грати і знімати
Грати офлайн
Відтворити відео
Довжина коду
Вільна довжина: від %@ до %@ цифр, потім натисніть ✓. Відкриваючи програму, вам також потрібно торкнутися ✓.
Приховує навіть екран коду під час запуску
Сховати в перемикачі програм iOS
Сховати або показати попередній перегляд
Мої записи
Мої офлайн відео
Пауза
Відмовлено в мікрофоні: відео буде записане без звуку.
Найвищий рейтинг
Рекомендовані мініатюри · нескінченна прокрутка
Режим низької пропускної здатності
Змінити пароль
Моделі
Мій рахунок
Пароль
Помножити
Нічого не змінювати
Дев'ять
Назва списку відтворення
Немає
Ви не ввійшли
Не підтримується на цьому iPhone
Ні, тільки камера
Рейтинг
Мін. рейтинг: %@
Мінімальний рейтинг
Нове посилання
Нове посилання…
Нове сьогодні
Новий
Новий список відтворення
Відкриття…
Відкрийте налаштування
Відкрийте безпосередньо в калькуляторі
Відкрити деталі
Відкрийте сторінку відео
Відкрийте відео
Відкрийте профіль %@
Відкрийте налаштування iOS VPN
Сторінка відео: %@.
Сторінка відео недоступна.
Сторінка відео або маркер недоступні.
За замовчуванням
Налаштування
Поділіться
Поділитися…
Немає зв'язку
Немає підключення до Інтернету
Не цікавить
Далі автовідтворення
Для %@ відео
Під час (або безпосередньо перед) відео торкніться кнопки 🎥, щоб знімати за допомогою передньої, задньої або обох камер. Камера вмикається лише тоді, коли ви запитуєте.
Під час використання програми
Під час відтворення
Під час “%@”
Актуальність
Невелике рухоме вікно під час запису
Швидкий плейлист облікового запису
Найдовший
Найдовший
Плюс-мінус
Найновіший
Найпопулярніші
Популярний
Для тебе
Відсоток
Приватний
профіль @%@
Хід відтворення стерто.
Пропонує завантажені відео, коли з’єднання втрачено
Пропонується лише на екрані коду
Пропонується першим у 🎥 меню. Камера вмикається лише тоді, коли ви натискаєте «Фільм».
Захистити відкриття програми
Попереднє завантаження
Попереднє завантаження (буфер)
Попереднє завантаження мініатюр
Скидання налаштувань.
Підготовка підключень…
Підготовка завантаження…
Підготовка…
Попереджати про мобільні дані
Опубліковано %@
Якість: %@стор
Якість: 480p (слабке з'єднання)
Якість: Авто
Якість запису
Shorties якість
Якість завантаження
Якість завантаження
Бажана якість відео
Коли ви починаєте відео, офлайн-завантаження надають пріоритет відтворенню, а потім відновлюються самостійно.
Максимальний обсяг відео, завантажений заздалегідь і збережений на пристрої. Чим він більший, тим менше переривань при повільному з'єднанні.
Чотири
Оновити сеанс
Оновити Shorties
Сповільнюється під час відтворення
Сповільнити
Ранг
16:9 кадрування чорних смуг
Пошук
Пошук відео, зірок, каналів…
Пропоновані пошуки
Почніть спочатку з початку
Повторно підключіться до Інтернету, щоб відновити це завантаження.
Назад 10 с
Заповнити весь екран
Перейменувати
Відновлення кожного відео з останньої позиції (кнопка «Почати спочатку»)
Резюме
Відновити з самого початку
Відновити там, де я зупинився
Відновити в %@
Відновлення після закриття програми…
Автоматичне резюме
Відновлення о %@ · Почніть спочатку
Відновлення...
Усуває чорні смуги на мініатюрах 4:3
Видалити з вибраного
Видалено з вибраного
Видалено зі збережених відео
Іди назад
Тактильний зворотний зв'язок
Завантажте знову
Перевірте ще раз
Коралово-червоний
Реакція
Останні
Спробуйте знову
Налаштування
Налаштування VPN
Скинути
Скинути налаштування
Скинути налаштування?
Неочікувана відповідь від сервера входу.
Нестабільна мережа
Результат
Підпишіться
Застосовується до однієї камери. З обома камерами: максимум 720p.
Введення коду
Спочатку введіть поточний код.
Введіть %@-значний код. Це буде підтверджено автоматично.
Введіть термін або перейдіть до «Облікових записів», щоб досліджувати зірок, моделей і канали.
Введіть свій код, щоб відкрити програму.
Введіть свій код і натисніть ✓.
Введіть свої %@ цифри ще раз.
Введіть код ще раз і торкніться ✓.
Збереження…
Увійдіть
Увійдіть в обліковий запис
Вийти
Вийти?
Вийти з облікового запису
Відписатися
Увійдіть знову
Попередньо завантажені сегменти (макс. %@)
Сім
Сервер: HTTP %@
Сервер зайнятий (HTTP %@)
Сеанс і файли cookie синхронізовано.
Сеанс закінчився — увійдіть ще раз на вкладці Обліковий запис.
Темний (тема)
Звук вимкнено
Звук мікрофона
Звук мікрофона: увімк
Звук мікрофона: вимкнено
Відеовихід недоступний (%@ камера).
Відняти
Зірки та моделі
Слідкує за налаштуваннями пристрою
Видалити
Видалити цей запис?
Видалити завантаження
Видалити завантаження?
Видалити збережені відео?
Видалити всі записи
Видалити всі записи?
Видалити всі офлайн-відео
Видалити всі офлайн-відео?
На сторінці відео натисніть «Завантажити офлайн» (утримуйте, щоб вибрати якість). У Shorties: утримуйте центр екрана › «Завантажити офлайн».\n\nЗавантажені відео відтворюються без підключення.
Система
Теги: %@
Буфер відео очищено.
В тренді
Сучасні тренди
Перевірте калькулятор приманки
Торкніться відео, щоб відкрити його сторінку.
Торкніться, щоб грати офлайн · проведіть пальцем ліворуч, щоб видалити · утримуйте, щоб отримати додаткові параметри.
Торкніться, щоб призупинити
Торкніться, щоб відновити
Завжди легкий режим
Завжди темний режим
Все
Усі завантаження призупиняються під час відтворення, а потім відновлюються самостійно.
Очистити все
Призупинити все
Відновити все
Видалити все
Все
Сортувати: %@
Сортувати за
Три
Завантажує решту відео заздалегідь — ідеально підходить для слабких з’єднань
HLS завантаження неможливе на цьому пристрої.
Завантаження скасовано
Завантаження вже триває
Завантаження перервано — торкніться, щоб продовжити.
Завантаження розпочато · Обліковий запис › Офлайн-відео
Завантаження розпочато · знайдіть його в обліковому записі › Офлайн-відео
Завантаження видалено
Завантаження під час відтворення
Завантаження… %@
Завантажити
Завантажити офлайн
Завантажити офлайн (%@p)
Завантажено · %@
Недійсна URL-адреса автентифікації.
Недійсна URL-адреса входу.
Недійсна URL-адреса вибраного.
Недійсний URL
Один
Лише одне завантаження за раз, із низьким пріоритетом, під час відтворення.
Єдине підключення…
Лише HD відео за замовчуванням
Для входу використовуйте електронну адресу свого облікового запису (а не ім’я користувача).
VPN підключено
VPN підключено ✓
VPN перервано
VPN відключено
VPN відключено · доступні офлайн-відео
Зовнішній VPN
Необхідна двофакторна перевірка.
Підтвердити
Підтвердьте код
Блокування паролем
Блокування паролем вимкнено.
Заблокуйте зараз
Будь ласка, дайте назву списку відтворення.
Введіть адресу електронної пошти, пов’язану з вашим обліковим записом (а не ім’я користувача).
Будь ласка, введіть отриманий код.
Будь ласка, введіть адресу електронної пошти та пароль.
Очистіть список «Збережені».
Очистити кеш зображень
Очистити буфер відео
Відео
Відео додано до списку відтворення
Оригінальне відео
Велике відео + мініатюра камери
Відео вставка
Офлайн відео
Відео недоступне
Відео завантажено
Відео
Оригінальні відео
Профільне відео
Офлайн відео
Офлайн-відео видалено.
Офлайн-відео, записи, мініатюри та кеш зашифровано (AES-256) за допомогою ключа, який зберігається в брелоку цього iPhone. Нейтральні імена файлів: нічого не читається під час перегляду файлів програми.
Місцеві відео видалено.
Відео, зірки, моделі, канали…
Фіолетовий
Десяткова точка
Швидкість
Швидкість відтворення
Швидкість і параметри
Переглянути
Переглянути деталі
Переглянути оригінальне відео
Переглянути профіль
Переглянути оригінальні відео (%@)
Переглянути мої офлайн-відео
Тут з’являться ваші збережені відео.\nУвійдіть, щоб повернутися до вибраного облікового запису.
Ваші локально збережені відео та ваш пароль буде збережено.
Ваші локально збережені відео будуть збережені.
Ваш зовнішній VPN щойно від’єднався. Ваше з'єднання більше не захищене.
Ваше з’єднання знову відбувається через VPN.
Ви не підключені до Wi-Fi. Все одно завантажити?
Ви не підключені до Wi-Fi. Відео 720p часто важить від 150 до 300 Мб. Все одно завантажити?
Ви офлайн
Ви офлайн — завантажені відео все ще доступні.
Перегляди
Перевірка…
Перевірте при запуску
Швидкий Wi-Fi: лише одне завантаження з низьким пріоритетом. Слабке з’єднання, стільниковий зв’язок або завантаження відео: призупинено, відновлено в кінці відтворення.
Нуль
задній
розрахунок часу, що залишився...
calcul'ette перевіряє, чи активна зовнішня VPN (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN…). Перевірка виконується у фоновому режимі, щойно програма відкривається, навіть до розблокування; сповіщення з'являється одразу після розблокування. Немає повідомлення, якщо VPN підключено.
канали
вже
граючи
Залишилося %@ хв
Залишилося %@ хв %@ с
Залишилося %@
Залишилося %@ год %@
залишилось більше доби
відео
відео
Щоразу, коли програма відкривається
Рекомендовані
Про
Дивитися пізніше
Не вдалося
Помилка: %@
Помилка входу.
Не вдалося перевірити код.
Помилка завантаження
Потік не вдалося
Не вдалося — спробуйте ще раз
Не вдалося записати (місце для зберігання?) — торкніться, щоб продовжити.
Дорівнює
Смарагдовий
Статус
Статус VPN
Статус рахунку
▶︎ %@ оригінальних відео
▶︎ 1 оригінальне відео
🔒 Камера та мікрофон НІКОЛИ не вмикаються самі по собі: лише коли ви натискаєте 🎥 «Фільм» (перед або під час відео). Червона крапка REC залишається видимою, поки вони активні, а запис припиняється автоматично, якщо ви залишаєте відео, якщо програма переходить у фоновий режим або блокується. Відео залишаються в програмі, зашифровані, поза iCloud, ніколи не надсилаються через Інтернет і не додаються до фотографій без вашої згоди.
🔒 Приватне: зберігається лише в програмі, зашифровано iOS, ніколи не надсилається через Інтернет і не додається до фотографій без вашої згоди та захищено замком.
Мова інтерфейсу
Мова
Перекласти назви відео
Назви відео перекладаються через Інтернет (Google Translate). Решта інтерфейсу перекладається локально, без підключення.
Змінити мову
Застосувати
Мова застосована.
Français
Система (%@)
Інтерфейс перекладається локально (підключення не потрібне). Якщо цю опцію ввімкнено, через Інтернет можна перекладати лише заголовки відео.
Авто
Нормальний
Пауза
Список відтворення
Списки відтворення
Пропозиції
Версія
Топ
Shorties
Shortie
Зірки
"""#,
        "tr": #"""
\n%@ iPhone'da mevcut
  Üye  
  🏆 Ödüllü  
 (desteklenmiyor)
 (önerilir)
 Onaylamak için ✓'ye dokunun.
 · azaltılmış veriler
 · varsayılan
%@ KB/s
%@ MB
%@ MB/s
%@k görüntüleme
%@M görüntüleme
%@ MB
%@ MB/s
%@ GB
%@ (arabellek)
%@ abone
%@ gösterildi
%@ kilitli · 1×'e dönmek için ↓ kaydırın
%@ kilitli · tekrar basın + 1× boyunca ↓ kaydırın
%@ beta (%@)
%@ rakam
%@ bağlantı
%@ bekliyor
%@ devam ediyor
%@ devam ediyor (%@)
%@ duraklatıldı
%@ kayıt%@ · %@
%@ serbest bırakılacak.
%@ serbest bırakılacak. Bu geri alınamaz.
%2$@ basamaktan %1$@ tanesi girildi
%@ kilitli · iptal etmek için dokunun
%@ video%@
Listedeki %@ video%@ · çevrimdışı videolar etkilenmez
Bağlantı olmadan %@ video%@ kullanılabilir%@.
%@ video%@ · %@ kullanıldı
%@ video
Kayıt sırasında sırayla %@ video oynatıldı. Sayfasını açmak için bir videoya dokunun.
%@ görüntüleme
%@ · %@ — Hesap › Kayıtlarım
%@ · zaman aşımına uğradı
%@ · kilitlemek için ↓ kaydırın
%@ · %@ saniye içinde yeniden deneniyor
%@ · duraklatmak için dokunun
%@ öğe%@ · %@ serbest bırakılacak.
%@ — devam etmek için dokunun.
%@ — %@ denemeden sonra başarısız oldu, devam etmek için dokunun.
%@p · kaliteyi seçmek için basılı tutun
1 (kapalı)
1 GB (maks.)
1 kamera
%100 yerel iOS · 0 WebView
100 MB
1× · normal hız
250 MB
2× kilitli · tekrar basın + 1× için ↓ kaydırın
2× · kilitlemek için ↓ kaydırın
480p (Veri tasarrufu)
500 MB
720p: kalite ve alan arasında iyi bir denge (10 dakika boyunca ≈ 150–300 MB).
Abonelikler
%@ abonesi olundu
Abone olundu ✓
Aboneler
Ana sayfa
Erişim reddedildi
Kamera erişimi reddedildi. Buna Ayarlar › calcul'ette › Kamera bölümünden izin verin.
Sesi aç veya kapat
Ekle
Hesap e-posta adresi
Önizlemeyi göster
Şifreyi göster veya gizle
Eklenemedi
Sunucu eklemeyi reddetti.
Geçerli videonun resmini son kayda ekler.
Favorilere ekle
Çalma listesine ekle
Favorilere eklendi
Kaydedilen videolara eklendi
“%@” öğesine eklendi
"Sonra izle" listesine eklendi
VPN bağlantısı kesilirse kilit açıldıktan sonra uyarı
VPN düşerse uyar
İptal
İndirmeyi iptal et
Önizleme: gösterildi
Önizleme: gizli
Kamera önizlemesi. Büyütmek için dokunun, taşımak için sürükleyin.
Görünüm
1 dakika sonra
5 dakika sonra
Bir kesinti, bir hata veya uygulamanın kapatılmasından sonra indirme işlemi kaldığı yerden devam eder.
Arka
Kaydı durdur
Kamera kaydını durdur
Videonun sonunda dur
Dosya birleştirilemedi
İpucu: Videonun sol veya sağ tarafını 2× basılı tutun, ardından kilitlemek için aşağı kaydırın.
En az %@ rakam.
Şu anda Shorties mevcut değil.
Etkin VPN yok
Aktif harici VPN yok (Mullvad, NordVPN, Proton…). Bağlantınız korunmuyor.
Hesabınızda abonelik bulunamadı.
Bu bölümde hiçbir şey yok.
Kayıt yok
Kayıt yok.
Akış bulunamadı
Profil bulunamadı.
Video sonucu yok. Bağlantınızı kontrol edin veya başka bir terim deneyin.
VPN tüneli algılanmadı · tekrar kontrol etmek için dokunun
İnternet bağlantısı yok. Çevrimdışı izlemek için videoları indirin.
Veri alınmadı
Şu anda hiçbir öneri bulunamadı.
Şu anda mevcut trend yok.
Video yok
Bu oynatma listesinde video yok.
Çevrimdışı video yok
Çevrimdışı video yok.
Yakın zamanda oynatılan video yok.\nBir video yalnızca oynatmaya başladığınızda geçmişe eklenir.
Hiçbir video belirtilmedi
Bu kayıt için herhangi bir video belirtilmedi
Bu profil için video bulunamadı.
Bu videoda ayrıca · %@ hesap%@
Otomatik (720p önerilir)
Otomatik (bağlantıya göre)
Face ID / Touch ID'e izin ver
Ayarlar › calcul'ette › Fotoğraflar'a giderek fotoğraf eklemeye izin verin.
1 dakika ileri sar
10 saniye ileri
Ön
"Çevrimdışısınız" banner'ı
Kırmızı çubuklar, "Devam Et" ve "İzlemeye devam et"
iOS Mavi
Bu profil için abone ol düğmesi veya belirteci bulunamadı.
🎥 oynatıcıdaki düğme
Resim önbelleği temizlendi.
Kalan süre hesaplanıyor…
Kamera
%@ kamera kullanılamıyor.
%@ kamera bulunamadı.
Arka kamera
Ön kamera
Varsayılan kamera
Oynatma sırasında kamera
Kategori
Kategori: %@
Kategoriler: %@
Bu üye özeldir ve abonelik kabul etmemektedir.
Hücresel
Bu kayıt, kimliği belirlenen bir video olmadan yapılmıştır.
Bu iPhone şu anda her iki kamerayla da çekim yapamıyor.
Temayı değiştir
Her MP4 video paralel olarak indirilen parçalara bölünür. Sunucu reddederse uygulama kendi başına tek bağlantıya geri döner ve sunucu doygunluğa ulaşmışsa sayıyı düşürür. Sonraki indirmeler için geçerlidir.
Oynatma listesi yükleniyor…
Çalma listeleriniz yükleniyor…
Öneriler yükleniyor…
Trendler yükleniyor…
Tam profil yükleniyor…
Yükleniyor…
Kanallar
%@ rakamı
Dosya şifreleme
Bir kod seçin
Beş
Işık (tema)
Kod açık · %@
Geçerli kod
Şifre
Doğrulama kodu
Yanlış kod. Tekrar deneyin.
Geçersiz kod.
Bir selfie gibi
Hesap
Oturum açılmış hesap: %@\nYerel olarak kaydedilen videolarınız saklanacaktır.
Hesap oturumu kapatıldı.
Hesaplar
Gizlilik
Kodu onayla
Kilidi kapatmak için mevcut kodunuzu onaylayın.
Favorilerinizi, çalma listelerinizi, aboneliklerinizi ve geçmişinizi geri almak için hesap e-postanız ve şifrenizle oturum açın.
Bu bölüme erişmek için oturum açın.
%@'e abone olmak için Hesap sekmesinde hesabınızda oturum açın.
%@'e abone olmak için hesabınızda oturum açın.
Bağlı
Başarıyla oturum açıldı.
Bağlandı · %@
Oturum aç
Oturum açılıyor…
%@ kamerasına bağlanılamadı.
Bağlantı kullanılamıyor.\nAğınızı kontrol edip tekrar deneyin.
Bağlantı yavaş, indirme işlemi devam ediyor…
Bağlantı kesildi
Oturum açmanız gerekiyor
Video başına bağlantı
Şifrenizi ve hesabınızı korur
Devam et
İzlemeye devam et
Kopyala
Bağlantıyı kopyala
Vurgu rengi
Oynatıcı açıldığında sesi varsayılan olarak kapatır
Yaratıcı
Oluşturulamadı
Oluştur (Özel)
Oluştur (Genel)
Özel bir oynatma listesi oluşturun ve bu videoyu buna ekleyin.
Tamam, size bundan daha azını göstereceğiz.
Bu videoda · %@ hesap%@
Son videoda: %@
Tekrar çevrimiçi
Wi-Fi olmadan indirmeden önce onay ister
Iki
Çevrimdışı kullanılabilir
Çevrimdışı kullanılabilir ✓
Çevrimdışı kullanılabilir
Çevrimdışı kullanılabilir · VPN yok
Böl
Veri %@
Mobil veri
Süre %@
Min. süre: %@ dk.
Minimum süre
Başlat
%@'da başlayın
Videonun şifresi çözülüyor.
Her iki kameranın şifresi çözülüyor.
Her iki kameranın şifresi çözülüyor ve birleşiyor.
Kod çözme: %@
Bağlantı kesildi
Zaten Hesap'ta mevcut › Çevrimdışı videolar
Zaten çevrimdışı kullanılabilir
Kesintileri önlemek için 480p'de başlar
Oynatıcı açılır açılmaz videoyu başlatır
%@ aboneliğinden çıkıldı
Kapalı
Kapalı: “Film” menüde kalır (ortayı basılı tutun)
Face ID veya Touch ID ile kilidi açın
Uygulamanın kilidini açın
Oynatma ilerlemesini sil
Girişi temizle
Son rakamı sil
Ayna efekti (ön kamera)
Bekliyor
Bekliyor (oynatma devam ediyor)
Ağ bekleniyor — otomatik olarak devam edecek
Ağ bekleniyor…
Devam ediyor
Sıraya alındı
Oynatma sırasında duraklatıldı — otomatik olarak devam edecek
Duraklatıldı · %@
%@ kaydı
Kayıt devam ediyor, %@
Kayıt kaydedilmedi
Kayıt kaydedildi
Kayıtlar silindi.
Kaydet
Fotoğraflara Kaydet
Fotoğraflar'a kaydedilsin mi?
Ses kaydetme (mikrofon)
Fotoğraflar'a kaydedildi
%@'a gönderilen 6 haneli kodu girin.
Hata
HTTP hatası %@
Akış okuma hatası
Ağ hatası (%@)
Film çekmek için yeterli depolama alanı yok (500 MB'tan az boş alan).
Yeterli depolama alanı yok; yer açın ve devam etmek için dokunun.
Kodu gerektir
Dışa aktarılamadı
Önceki ifade
Favori
Favori eklenemedi: %@
Favori ✓
Favoriler
Kapat
Ayrıntılar
Okunamayan şifreli dosya
Dosya bulunamadı — tekrar indirmek için dokunun.
İndirilen dosya bulunamadı
Kablolu
Film: %@
Her iki kamerayla aynı anda çekim yapmak bu iPhone'da (iPhone XS / XR veya daha yenisi) desteklenmiyor.
Oynatma sırasında film
Oynatma sırasında film — fotoğraf makinesi yalnızca şimdi açılıyor
Filtreler
Uygulamadan çıktığınızda ekranı bulanıklaştırıyor
Izgara kaydırmayı daha düzgün hale getirir
Video akışı kullanılamıyor.
Bu hızı herkes için koruyun Shorties
Hareketler (oynatıcı ve Shorties): videonun bir tarafını tutun → 2×. Bırakmadan aşağı kaydırın → 2× kilitli. Kilitlendikten sonra tekrar basılı tutmak hiçbir şeyi değiştirmez; tekrar basılı tutun, ardından aşağı kaydırın → 1×'e geri dönün. Orta → hız menüsünü basılı tutun. Oynatıcı: sola/sağa iki kez dokunun → −10 sn / +10 sn (toplanır), ortaya iki kez dokunun → ekranı doldurun. Shorties: sola kaydırın → yaratıcının profili.
HD: açık
HD: kapalı
HLS: akış yok
Tarih
Çevrimdışı
Çevrimdışı · bağlantıya gerek yok
Çevrimdışı · indirdiğiniz videolar
Sekiz
Geçersiz oynatma listesi kimliği.
Geçersiz kimlik bilgileri.
Resim İçinde Resim (PiP)
%@ kamerası açılamadı.
Bu profil yüklenemedi.\nTekrar denemek için aşağı çekin.
Shorties yüklenemedi.\nBağlantınızı kontrol edin.
Çalma listesi oluşturulamadı.
Oturum açma sunucusuna ulaşılamadı.
Video akışı alınamadı. %@
İzlenen videoyu dahil et
İzlenen videoyu ekleyin: %@
Ek
IOS tarafından kesintiye uğradı
Oturum açma sayfasında güvenlik belirteci bulunamadı.
Kamera başlatılamadı.
Kamera yalnızca siz seçim yaptıktan sonra açılır.
“Kaydedilenler” listesi zaten boş.
Kimlik doğrulama isteği başarısız oldu.
Oynatılan video, kaydınıza canlı olarak eklenir (her şey uygulamada kalır). Sonraki kayıt için geçerlidir.
Video eklenemedi.
Video hazırlanamadı.
Video iPhone'un fotoğraf kitaplığına kopyalanacak: artık calcul'ette kilidiyle korunmayacaktır.
Video çok kısaydı veya kamera kesintiye uğradı.
Videoları sessize alarak başlat
Bu videonun dosyası bulunamıyor.
Dosya aynı anda indirilen parçalara bölünür (Prism / IDM gibi). Sunucu her bağlantıyı sınırladığında daha hızlıdır.
Dosya bulunamıyor.
Düşük bant genişliği modu (Ayarlar) 480p'yi zorlar.
Sunucu işlemi reddetti.
Sunucu favoriyi reddetti.
Sunucu parça parça indirmeyi reddediyor
Otomatik oynatma
Çevrimdışı oynatma başarısız oldu. %@
Oynatma başarısız oldu
Oynatma başarısız oldu. %@
Video oynatma
Bu cihaza yerel olarak kaydedilen %@video%@kaldırılacak%@ (çevrimiçi favorileriniz etkilenmeyecektir).
Her ikisi de
Her iki kamera
Her iki kamera da: bu iPhone'da desteklenmiyor
İki kod eşleşmiyor. Tekrar başla.
En çok oy alan
Oynatma ve görüntüleme seçenekleri varsayılan değerlerine geri dönecektir. Şifreniz ve hesabınız bozulmadan kalacaktır.
En çok görüntülenen
İndirmeler normal şekilde devam ediyor.
İndirilen videolar, Hesap › Çevrimdışı videolar seçeneğinden bağlantı olmadan oynatılır. Uygulamada kalırlar (Fotoğraflarda görünmez), tarafsız adlar altında şifrelenirler (AES-256) ve kilitle korunurlar. Akıllı indirmeler: arka planda devam eder, bir kesinti sonrasında veya uygulama kapatıldığında kendi kendine devam eder ve izlediğiniz videoya öncelik verir (her seferinde yalnızca bir tane düşük öncelikli olarak veya bağlantı zayıfsa duraklatılır). Çoklu bağlantı: Daha hızlı ilerlemek için her video aynı anda birkaç parça halinde indirilir.
Ücretsiz
Ücretsiz · %@ hane
%@'i serbest bırakır
RAM ve disk önbelleğini boşaltır
Bağlantı kopyalandı
Bu profil için abone olma bağlantısı mevcut değil.
Oynatma listesi bağlantısı mevcut değil.
Bağlantının süresi doldu (HTTP %@)
Bağlantının süresi doldu, yeni bağlantı istendi
Oyna
Baştan itibaren oyna
Oyna ve film çek
Çevrimdışı oyna
Videoyu oynat
Kod uzunluğu
Serbest uzunluk: %@ ile %@ hane arasında, ardından ✓'ye dokunun. Uygulamayı açarken ayrıca ✓ simgesine de dokunmanız gerekir.
Başlangıçta kod ekranını bile gizler
IOS uygulama değiştiricide gizle
Önizlemeyi gizle veya göster
Kayıtlarım
Çevrimdışı videolarım
Duraklat
Mikrofon reddedildi: video sessiz olarak kaydedilecek.
En çok oy alan
Önerilen küçük resimler · sonsuz kaydırma
Düşük bant genişliği modu
Şifreyi değiştir
Modeller
Hesabım
Şifre
Çarp
Hiçbir şeyi değiştirme
Dokuz
Oynatma listesi adı
Hayır
Oturum açılmadı
Bu iPhone'da desteklenmiyor
Hayır, yalnızca kamera
Derecelendirme
Min. derecelendirme: %@
Minimum derecelendirme
Yeni bağlantı
Yeni bağlantı…
Bugün yeni
Yeni
Yeni oynatma listesi
Açılıyor…
Ayarları Aç
Doğrudan Hesap Makinesinde açın
Ayrıntıları aç
Video sayfasını aç
Videoyu aç
%@ adlı kişinin profilini aç
İOS VPN ayarlarını aç
Video sayfası: %@.
Video sayfası kullanılamıyor.
Video sayfası veya jeton kullanılamıyor.
Varsayılan
Ayarlar
Paylaş
Paylaş…
Bağlantı yok
İnternet bağlantısı yok
İlgilenmiyorum
Sonraki otomatik oynatma
%@ video için
Bir video sırasında (veya hemen öncesinde), ön, arka veya her iki kamerayla çekim yapmak için 🎥 düğmesine dokunun. Kamera yalnızca siz istediğinizde açılır.
Uygulamayı kullanırken
Oynatma sırasında
“%@” sırasında
Alaka düzeyi
Kayıt sırasında küçük hareketli pencere
Hesabın hızlı oynatma listesi
En uzun
En uzun
Artı veya eksi
En yeni
En çok görüntülenen
Popüler
Senin için
Yüzde
Özel
@%@'in profili
Oynatma ilerlemesi temizlendi.
Bağlantı kesildiğinde indirdiğiniz videoları önerir
Yalnızca kod ekranında sunulur
🎥 menüsünde ilk olarak sunulmaktadır. Kamera yalnızca “Film” öğesine dokunduğunuzda açılır.
Uygulamayı açmayı koruyun
Ön indirme
Ön indirme (arabellek)
Küçük resim önyüklemesi
Tercihler sıfırlandı.
Bağlantılar hazırlanıyor…
İndirmeye hazırlanıyor…
Hazırlanıyor…
Mobil veride uyar
%@ tarihinde yayınlandı
Kalite: %@p
Kalite: 480p (zayıf bağlantı)
Kalite: Otomatik
Kayıt kalitesi
Shorties kalite
İndirme kalitesi
İndirme kalitesi
Tercih edilen video kalitesi
Bir videoyu başlattığınızda, çevrimdışı indirmeler oynatmaya öncelik verir ve ardından kendiliğinden devam ettirilir.
Önceden indirilen ve cihazda saklanan maksimum video miktarı. Ne kadar büyük olursa, yavaş bir bağlantıda o kadar az kesinti olur.
Dört
Oturumu yenile
Yenile Shorties
Oynatma sırasında yavaşladı
Yavaşla
Sıra
16:9 oranında siyah çubuklar kırpıntısı
Ara
Videoları, yıldızları, kanalları arayın…
Önerilen aramalar
En baştan başla
Bu indirme işlemine devam etmek için internete yeniden bağlanın.
10 saniye geri
Ekranı doldur
Yeniden adlandır
Her videoyu son konumdan sürdürür (Baştan başlat düğmesi)
Devam et
Baştan devam et
Kaldığım yerden devam ediyorum
%@ itibarıyla devam ettir
Uygulama kapatıldıktan sonra devam ettiriliyor…
Otomatik devam etme
%@ itibarıyla devam ediliyor · Yeniden başla
Sürdürülüyor…
4:3 küçük resimlerdeki siyah çubukları kaldırır
Favorilerden kaldır
Favorilerden kaldırıldı
Kaydedilen videolardan kaldırıldı
Geri dön
Dokunsal geribildirim
Tekrar indir
Tekrar kontrol et
Mercan kırmızısı
Tepki
Son
Tekrar dene
Ayarlar
VPN ayarları
Sıfırla
Tercihleri sıfırla
Tercihler sıfırlansın mı?
Oturum açma sunucusundan beklenmeyen yanıt.
Kararsız ağ
Sonuç
Abone ol
Tek bir kamera için geçerlidir. Her iki kamerayla: Maksimum 720p.
Kod girişi
Öncelikle mevcut kodunuzu girin.
%@ haneli bir kod girin. Otomatik olarak onaylanacaktır.
Yıldızları, modelleri ve kanalları keşfetmek için bir terim girin veya "Hesaplar"a geçin.
Uygulamayı açmak için kodunuzu girin.
Kodunuzu girin ve ardından ✓ öğesine dokunun.
%@ rakamınızı tekrar girin.
Kodunuzu tekrar girin ve ✓ öğesine dokunun.
Kaydediliyor…
Oturum aç
Bir hesapta oturum açın
Oturumu kapat
Oturum kapatılsın mı?
Hesaptan çıkış yapın
Abonelikten çık
Tekrar oturum açın
Önceden indirilen segmentler (maks. %@)
Yedi
Sunucu: HTTP %@
Sunucu meşgul (HTTP %@)
Oturum ve çerezler senkronize edildi.
Oturumun süresi doldu; Hesap sekmesinde tekrar oturum açın.
Koyu (tema)
Ses kapalı
Mikrofon sesi
Mikrofon sesi: açık
Mikrofon sesi: kapalı
Video çıkışı kullanılamıyor (%@ kamera).
Çıkar
Yıldızlar ve modeller
Cihaz ayarını takip eder
Sil
Bu kayıt silinsin mi?
İndirmeyi sil
İndirme silinsin mi?
Kaydedilen videolar silinsin mi?
Tüm kayıtları sil
Tüm kayıtlar silinsin mi?
Tüm çevrimdışı videoları sil
Tüm çevrimdışı videolar silinsin mi?
Bir video sayfasında “Çevrimdışı indir”e dokunun (kaliteyi seçmek için basılı tutun). Shorties'de: ekranın ortasını tutun › “Çevrimdışı indir”.\n\nİndirilen videolar bağlantı olmadan oynatılır.
Sistem
Etiketler: %@
Video arabelleği temizlendi.
Trend olan
Bugünün trendleri
Tuzak Hesaplayıcıyı test edin
Sayfasını açmak için videoya dokunun.
Çevrimdışı oynamak için dokunun, silmek için sola kaydırın, daha fazla seçenek için basılı tutun.
Duraklatmak için dokunun
Devam etmek için dokunun
Her zaman ışık modu
Her zaman karanlık mod
Hepsi
Tüm indirmeler oynatma sırasında askıya alınır ve daha sonra kendiliğinden devam ettirilir.
Tümünü temizle
Tümünü duraklat
Tümünü devam ettir
Tümünü sil
Hepsi
Sırala: %@
Sırala
Üç
Videonun geri kalanını önceden indirir; zayıf bağlantılar için idealdir
Bu cihazda HLS indirme mümkün değil.
İndirme iptal edildi
İndirme işlemi zaten devam ediyor
İndirme işlemi kesintiye uğradı; devam etmek için dokunun.
İndirme başladı · Hesap › Çevrimdışı videolar
İndirme işlemi başladı · Hesap'ta bulun › Çevrimdışı videolar
İndirilenler silindi
Oynatma sırasında indirilenler
İndiriliyor… %@
İndir
Çevrimdışı indir
Çevrimdışı indir (%@p)
İndirildi · %@
Geçersiz kimlik doğrulama URL'si.
Geçersiz oturum açma URL'si.
Geçersiz favori URL.
Geçersiz URL
Bir
Oynatma sırasında aynı anda yalnızca bir indirme, düşük öncelikli.
Tek bağlantı…
Yalnızca varsayılan olarak HD videolar
Oturum açmak için hesap e-posta adresinizi (kullanıcı adınızı değil) kullanın.
VPN bağlandı
VPN bağlandı ✓
VPN düştü
VPN bağlantısı kesildi
VPN bağlantısı kesildi · çevrimdışı videolar mevcut
Harici VPN
İki faktörlü doğrulama gerekli.
Onayla
Kodu onayla
Şifre kilidi
Parola kilidi kapatıldı.
Şimdi kilitle
Lütfen oynatma listesine bir başlık verin.
Lütfen hesabınıza bağlı e-posta adresinizi girin (kullanıcı adınızı değil).
Lütfen aldığınız kodu giriniz.
Lütfen e-posta adresinizi ve şifrenizi girin.
“Kaydedilenler” listesini boşaltın
Resim önbelleğini temizle
Video arabelleğini temizle
Video
Video oynatma listesine eklendi
Orijinal video
Büyük video + kamera küçük resmi
Video eki
Çevrimdışı video
Video kullanılamıyor
Video indirildi
Videolar
Orijinal videolar
Profil videoları
Çevrimdışı videolar
Çevrimdışı videolar silindi.
Çevrimdışı videolar, kayıtlar, küçük resimler ve önbellek, bu iPhone'un anahtarlığında saklanan bir anahtarla şifrelenir (AES-256). Tarafsız dosya adları: Uygulamanın dosyalarına göz atıldığında hiçbir şey okunamaz.
Yerel videolar silindi.
Videolar, yıldızlar, modeller, kanallar…
Mor
Ondalık nokta
Hız
Oynatma hızı
Hız ve seçenekler
Görüntüle
Ayrıntıları görüntüle
Orijinal videoyu görüntüle
Profili görüntüle
Orijinal videoları görüntüleyin (%@)
Çevrimdışı videolarımı görüntüle
Kaydedilen videolarınız burada görünecek.\nHesabınızın favorilerini geri almak için oturum açın.
Yerel olarak kayıtlı videolarınız ve şifreniz saklanacaktır.
Yerel olarak kaydedilen videolarınız saklanacaktır.
Harici VPN'nizin bağlantısı yeni kesildi. Bağlantınız artık korunmuyor.
Bağlantınız tekrar VPN üzerinden geçiyor.
Wi-Fi'a bağlı değilsiniz. Yine de indirilsin mi?
Wi-Fi'a bağlı değilsiniz. 720p videonun ağırlığı genellikle 150 ila 300 MB arasındadır. Yine de indirilsin mi?
Çevrimdışısınız
Çevrimdışısınız; indirdiğiniz videolar hâlâ kullanılabilir durumda.
Görünümler
Kontrol ediliyor…
Başlatma sırasında kontrol edin
Hızlı Wi-Fi: Düşük öncelikli yalnızca bir indirme. Zayıf bağlantı, hücresel veya video yükleniyor: duraklatıldı, oynatmanın sonunda devam ettirildi.
Sıfır
arka
kalan süre hesaplanıyor...
calcul'ette harici bir VPN'in etkin olup olmadığını kontrol eder (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN…). Kontrol, uygulama açılır açılmaz, hatta kilit açılmadan önce arka planda çalışır; uyarı, kilit açıldıktan hemen sonra görünür. VPN bağlıysa mesaj yok.
kanallar
zaten
oynuyor
%@ dakika kaldı
%@ dakika %@ sn kaldı
%@ kaldı
%@ sa %@ kaldı
bir günden fazla süre kaldı
video
videolar
Uygulama her açıldığında
Öne Çıkanlar
Hakkında
Daha sonra izle
Başarısız
Başarısız oldu: %@
Oturum açma başarısız oldu.
Kod doğrulaması başarısız oldu.
İndirme başarısız oldu
Akış başarısız oldu
Başarısız oldu — Tekrar deneyin
Yazılamadı (depolama alanı?) — devam etmek için dokunun.
Eşittir
Zümrüt
Durum
VPN durumu
Hesap durumu
▶︎ %@ orijinal video
︎ 1 orijinal video
🔒 Kamera ve mikrofon ASLA kendiliğinden açılmaz: yalnızca 🎥 “Film” seçeneğine dokunduğunuzda (videodan önce veya video sırasında). Kırmızı bir REC noktası aktif oldukları sürece görünür kalır ve videodan ayrılırsanız, uygulama arka plana giderse veya kilitlenirse kayıt otomatik olarak durdurulur. Videolar uygulamada kalır, şifrelenir, iCloud'un dışında kalır, izniniz olmadan asla İnternet üzerinden gönderilmez veya Fotoğraflar'a eklenmez.
🔒 Özel: yalnızca uygulamada saklanır, iOS tarafından şifrelenir, izniniz olmadan asla İnternet üzerinden gönderilmez veya Fotoğraflar'a eklenmez ve kilitle korunur.
Arayüz dili
Dil
Video başlıklarını çevirin
Video başlıkları İnternet üzerinden çevrilir (Google Translate). Arayüzün geri kalanı bağlantı olmadan yerel olarak çevrilir.
Dili değiştir
Uygula
Dil uygulandı.
Fransızca
Sistem (%@)
Arayüz yerel olarak çevrilmiştir (bağlantıya gerek yoktur). Bu seçenek açıksa yalnızca video başlıkları İnternet üzerinden çevrilebilir.
Otomatik
Normal
Duraklat
Çalma listesi
Çalma listeleri
Öneriler
Sürüm
Üst
Shorties
Shortie
Yıldızlar
"""#,
        "ar": #"""
\n%@ متاح على iPhone
  عضو  
  🏆 حائز على جائزة  
 (غير معتمد)
 (مستحسن)
 اضغط ✓ للتأكيد.
 · انخفاض البيانات
 · الافتراضي
%@ KB/s
%@ MB
%@ MB/s
%@ألف مشاهدة
%@مليون مشاهدة
%@ MB
%@ MB/s
%@ GB
%@ (مخزن مؤقت)
%@ مشتركين
%@ معروض
%@ مقفل · اسحب ↓ للعودة إلى 1×
%@ مقفل · اضغط مرة أخرى + اسحب ↓ لمدة 1×
%@ بيتا (%@)
%@ رقم
%@ اتصالات
%@ في انتظار
%@ قيد التقدم
%@ قيد التقدم (%@)
%@ متوقف مؤقتًا
%@ التسجيل%@ · %@
سيتم تحرير %@.
سيتم تحرير %@. لا يمكن التراجع عن هذا.
تم إدخال %@ من %@ رقم
%@ مقفل · انقر للإلغاء
%@ فيديو%@
%@ فيديو%@ في القائمة · لا تتأثر مقاطع الفيديو غير المتصلة بالإنترنت
%@ فيديو%@ متاح%@ بدون اتصال.
%@ فيديو%@ · %@ مستخدم
%@ فيديو
%@ مقاطع الفيديو التي تم تشغيلها أثناء التسجيل بالترتيب. اضغط على مقطع فيديو لفتح صفحته.
%@ مشاهدات
%@ · %@ — الحساب › تسجيلاتي
%@ · انتهت المهلة
%@ · اسحب ↓ للقفل
%@ · إعادة المحاولة خلال %@ ثانية
%@ · اضغط للإيقاف المؤقت
%@ عنصر%@ · سيتم تحرير %@.
%@ — انقر للاستئناف.
%@ — فشل بعد %@ من المحاولات، انقر للاستئناف.
%@ع · اضغط باستمرار لاختيار الجودة
1 (إيقاف)
1 جيجابايت (كحد أقصى)
1 كاميرا
نظام iOS أصلي 100% · 0 WebView
100 MB
1× · السرعة العادية
250 MB
2× مغلق · اضغط مرة أخرى + اسحب ↓ لمدة 1×
2× · اسحب ↓ للقفل
480 بكسل (موفر البيانات)
500 MB
720 بكسل: توازن جيد بين الجودة والمساحة (≈ 150–300 ميجابايت لمدة 10 دقائق).
الاشتراكات
مشترك في %@
تم الاشتراك ✓
المشتركين
الصفحة الرئيسية
تم رفض الوصول
تم رفض الوصول إلى الكاميرا. اسمح بذلك في الإعدادات › calcul'ette › الكاميرا.
تشغيل الصوت أو إيقافه
أضف
عنوان البريد الإلكتروني للحساب
إظهار المعاينة
إظهار أو إخفاء كلمة المرور
لا يمكن الإضافة
رفض الخادم إضافتها.
لإضافة صورة الفيديو الحالي إلى التسجيل النهائي.
أضف إلى المفضلة
أضف إلى قائمة التشغيل
تمت إضافتها إلى المفضلة
تمت إضافته إلى مقاطع الفيديو المحفوظة
تمت الإضافة إلى "%@"
تمت الإضافة إلى "المشاهدة لاحقًا"
تنبيه بعد إلغاء القفل إذا تم قطع اتصال VPN
تنبيه في حالة انقطاع VPN
إلغاء
إلغاء التنزيل
المعاينة: معروضة
المعاينة: مخفية
معاينة الكاميرا. انقر للتكبير، اسحب للتحرك.
المظهر
بعد 1 دقيقة
بعد 5 دقائق
بعد الانقطاع أو حدوث خطأ أو إغلاق التطبيق، يتم استئناف التنزيل من حيث توقف.
خلفي
توقف عن التسجيل
إيقاف تسجيل الكاميرا
توقف عند نهاية الفيديو
تعذر تجميع الملف
نصيحة: اضغط مع الاستمرار على الجانب الأيسر أو الأيمن من الفيديو لمدة 2×، ثم اسحب لأسفل لقفله.
%@ رقمًا على الأقل.
لا يوجد Shorties متاح الآن.
لا يوجد VPN نشط
لا توجد شبكة VPN خارجية نشطة (Mullvad، NordVPN، Proton...). اتصالك غير محمي.
لم يتم العثور على أي اشتراكات في حسابك.
لا شيء في هذا القسم.
لا توجد تسجيلات
لا توجد تسجيلات.
لم يتم العثور على تيار
لم يتم العثور على ملف تعريف.
لا توجد نتائج الفيديو. تحقق من اتصالك أو حاول استخدام مصطلح آخر.
لم يتم اكتشاف نفق VPN · انقر للتحقق مرة أخرى
لا يوجد اتصال بالإنترنت. قم بتنزيل مقاطع الفيديو لمشاهدتها في وضع عدم الاتصال.
لم يتم تلقي أي بيانات
لم يتم العثور على أي اقتراحات الآن.
لا توجد اتجاهات متاحة الآن.
لا توجد مقاطع فيديو
لا توجد مقاطع فيديو في قائمة التشغيل هذه.
لا توجد مقاطع فيديو بلا إنترنت
لا توجد مقاطع فيديو بلا إنترنت.
لم يتم تشغيل أي مقاطع فيديو مؤخرًا.\nتتم إضافة مقطع فيديو إلى السجل فقط عند بدء تشغيله.
لم يتم ملاحظة أي مقاطع فيديو
لم يتم ملاحظة أي مقاطع فيديو لهذا التسجيل
لم يتم العثور على مقاطع فيديو لهذا الملف الشخصي.
في هذا الفيديو أيضًا · حساب %@%@
تلقائي (يوصى بدقة 720 بكسل)
تلقائي (على أساس الاتصال)
السماح Face ID / Touch ID
السماح بإضافة الصور في الإعدادات › calcul'ette › الصور.
إلى الأمام 1 دقيقة
إلى الأمام 10 ثانية
الجبهة
شعار "أنت غير متصل بالإنترنت".
الأشرطة الحمراء و"استئناف" و"مواصلة المشاهدة"
دائرة الرقابة الداخلية الأزرق
لم يتم العثور على زر الاشتراك أو الرمز المميز لهذا الملف الشخصي.
🎥 الزر الموجود في المشغل
تم مسح ذاكرة التخزين المؤقت للصورة.
جارٍ حساب الوقت المتبقي…
الكاميرا
%@ الكاميرا غير متاحة.
%@ لم يتم العثور على الكاميرا.
الكاميرا الخلفية
الكاميرا الأمامية
الكاميرا الافتراضية
الكاميرا أثناء التشغيل
الفئة
الفئة: %@
الفئات: %@
هذا العضو خاص ولا يقبل الاشتراكات.
الخلوية
تم إجراء هذا التسجيل بدون مقطع فيديو محدد.
لا يستطيع جهاز iPhone هذا التصوير باستخدام كلتا الكاميرتين في الوقت الحالي.
تغيير الموضوع
يتم تقسيم كل MP4 مقطع فيديو إلى أجزاء يتم تنزيلها بالتوازي. إذا رفض الخادم، يعود التطبيق إلى اتصال واحد بمفرده ويخفض الرقم إذا كان الخادم مشبعًا. ينطبق على التنزيلات القادمة.
جارٍ تحميل قائمة التشغيل…
جارٍ تحميل قوائم التشغيل...
جارٍ تحميل الاقتراحات…
جارٍ تحميل الاتجاهات…
جارٍ تحميل الملف الشخصي الكامل…
جارٍ التحميل…
القنوات
الرقم %@
تشفير الملفات
اختر رمزًا
خمسة
الضوء (الموضوع)
الرمز على · %@
الرمز الحالي
رمز المرور
رمز التحقق
رمز خاطئ. حاول ثانية.
رمز غير صالح.
مثل صورة شخصية
الحساب
حساب مسجل الدخول: %@\nسيتم الاحتفاظ بمقاطع الفيديو المحفوظة محليًا.
تم تسجيل الخروج من الحساب.
الحسابات
الخصوصية
قم بتأكيد الرمز
قم بتأكيد الرمز الحالي الخاص بك لإيقاف القفل.
قم بتسجيل الدخول باستخدام البريد الإلكتروني وكلمة المرور لحسابك لاستعادة المفضلة وقوائم التشغيل والاشتراكات والسجل.
قم بتسجيل الدخول للوصول إلى هذا القسم.
قم بتسجيل الدخول إلى حسابك في علامة التبويب "الحساب" للاشتراك في %@.
قم بتسجيل الدخول إلى حسابك للاشتراك في %@.
متصل
تم تسجيل الدخول بنجاح.
متصل · %@
تسجيل الدخول
تسجيل الدخول...
تعذر الاتصال بالكاميرا %@.
الاتصال غير متاح.\nتحقق من شبكتك وحاول مرة أخرى.
الاتصال بطيء، التنزيل مستمر...
تم فقدان الاتصال
تسجيل الدخول مطلوب
اتصالات لكل فيديو
يحافظ على رمز المرور الخاص بك وحسابك
متابعة
مواصلة المشاهدة
نسخ
انسخ الرابط
لون مميز
كتم الصوت بشكل افتراضي عند فتح المشغل
الخالق
تعذر الإنشاء
إنشاء (خاص)
إنشاء (عام)
أنشئ قائمة تشغيل خاصة وأضف هذا الفيديو إليها.
حسنًا، سنعرض لك القليل من هذا.
في هذا الفيديو · حساب واحد (%@)%@
في الفيديو الأخير: %@
العودة على الانترنت
يطلب التأكيد قبل التنزيل بدون شبكة Wi-Fi
اثنان
متاح حاليا
متاح حاليا ✓
متاح حاليا
متاح حاليا · لا يوجد VPN
قسمة
البيانات %@
بيانات الجوال
المدة %@
دقيقة. المدة: %@ دقيقة
الحد الأدنى للمدة
ابدأ
البدء في %@
فك تشفير الفيديو.
فك تشفير كلتا الكاميرتين.
فك التشفير والجمع بين الكاميرتين.
فك التشفير: %@
غير متصل
متوفر بالفعل في الحساب › مقاطع الفيديو بلا اتصال
متاحة حاليا حاليا
يبدأ بدقة 480 بكسل لتجنب الانقطاعات
يبدأ تشغيل الفيديو بمجرد فتح المشغل
تم إلغاء الاشتراك من %@
إيقاف
إيقاف: يبقى "فيلم" في القائمة (اضغط مع الاستمرار على المنتصف)
افتح القفل بـ Face ID أو Touch ID
فتح التطبيق
محو التقدم في التشغيل
دخول واضح
احذف الرقم الأخير
تأثير المرآة (الكاميرا الأمامية)
في انتظار
في انتظار (التشغيل قيد التقدم)
في انتظار الشبكة — سيتم استئنافها تلقائيًا
في انتظار الشبكة...
قيد التقدم
في قائمة الانتظار
تم الإيقاف مؤقتًا أثناء التشغيل — سيتم استئنافه تلقائيًا
متوقف مؤقتًا · %@
تسجيل %@
التسجيل قيد التقدم، %@
لم يتم حفظ التسجيل
تم حفظ التسجيل
تم حذف التسجيلات.
حفظ
حفظ في الصور
هل تريد الحفظ في الصور؟
تسجيل الصوت (الميكروفون)
تم الحفظ في الصور
أدخل الرمز المكون من 6 أرقام المرسل إلى %@.
خطأ
خطأ HTTP %@
خطأ في قراءة الدفق
خطأ في الشبكة (%@)
مساحة التخزين غير كافية للتصوير (أقل من 500 ميجابايت مجانًا).
مساحة التخزين غير كافية - قم بإخلاء مساحة ثم انقر للاستئناف.
تتطلب الرمز
لا يمكن التصدير
التعبير السابق
المفضلة
لا يمكن إضافة المفضلة: %@
المفضلة ✓
المفضلة
إغلاق
التفاصيل
ملف مشفر غير قابل للقراءة
لم يتم العثور على الملف — انقر للتنزيل مرة أخرى.
لم يتم العثور على الملف الذي تم تنزيله
سلكي
الفيلم: %@
التصوير باستخدام الكاميرتين في وقت واحد غير مدعوم على جهاز iPhone هذا (iPhone XS / XR أو الأحدث).
الفيلم أثناء التشغيل
تصوير الفيلم أثناء التشغيل — يتم تشغيل الكاميرا الآن فقط
المرشحات
يطمس الشاشة عند مغادرة التطبيق
يجعل تمرير الشبكة أكثر سلاسة
دفق الفيديو غير متاح.
حافظ على هذه السرعة للجميع Shorties
الإيماءات (المشغل وShorties): أمسك جانبًا واحدًا من الفيديو → 2×. بدون ترك أي شيء، اسحب لأسفل → 2× مغلق. بمجرد القفل، فإن الضغط مرة أخرى لا يغير شيئًا؛ استمر في الضغط مرة أخرى ثم اسحب لأسفل → العودة إلى 1 ×. اضغط على المركز → قائمة السرعة. اللاعب: اضغط مرتين على اليسار/اليمين ← −10 ثانية / +10 ثانية (للإضافة)، اضغط مرتين على المركز ← املأ الشاشة. Shorties: اسحب لليسار ← الملف الشخصي للمنشئ.
عالية الدقة: على
عالية الدقة: إيقاف
HLS: لا يوجد دفق
التاريخ
غير متصل
غير متصل · لا حاجة للاتصال
غير متصل · مقاطع الفيديو التي تم تنزيلها
ثمانية
معرف قائمة التشغيل غير صالح.
بيانات اعتماد غير صالحة.
صورة داخل صورة (PiP)
لا يمكن فتح الكاميرا %@.
تعذر تحميل هذا الملف الشخصي.\nاسحب لأسفل للمحاولة مرة أخرى.
تعذر تحميل Shorties.\nتحقق من اتصالك.
تعذر إنشاء قائمة التشغيل.
تعذر الوصول إلى خادم تسجيل الدخول.
تعذر الحصول على دفق الفيديو. %@
قم بتضمين الفيديو الذي تمت مشاهدته
تضمين الفيديو الذي تمت مشاهدته: %@
أقحم
تمت مقاطعته بواسطة iOS
لم يتم العثور على رمز الأمان في صفحة تسجيل الدخول.
تعذر تشغيل الكاميرا.
يتم تشغيل الكاميرا فقط بعد اختيارك.
القائمة "المحفوظة" فارغة بالفعل.
فشل طلب المصادقة.
تتم إضافة الفيديو الذي يتم تشغيله مباشرة إلى التسجيل الخاص بك (يبقى كل شيء في التطبيق). ينطبق على التسجيل التالي.
لا يمكن إضافة الفيديو.
لا يمكن إعداد الفيديو.
سيتم نسخ الفيديو إلى مكتبة صور iPhone: ولن يكون محميًا بقفل calcul'ette.
كان الفيديو قصيرًا جدًا أو تم مقاطعة الكاميرا.
ابدأ تشغيل مقاطع الفيديو مع كتم الصوت
لا يمكن العثور على ملف هذا الفيديو.
يتم تقسيم الملف إلى أجزاء يتم تنزيلها في نفس الوقت (مثل Prism/IDM). أسرع عندما يحد الخادم من كل اتصال.
لا يمكن العثور على الملف.
وضع النطاق الترددي المنخفض (الإعدادات) يفرض 480 بكسل.
رفض الخادم العملية.
رفض الخادم المفضل.
يرفض الخادم التنزيل قطعة قطعة
التشغيل التلقائي
فشل التشغيل دون اتصال. %@
فشل التشغيل
فشل التشغيل. %@
تشغيل الفيديو
ستتم إزالة %@ الفيديو%@ المحفوظ%@ محليًا على هذا الجهاز (لن تتأثر المفضلة عبر الإنترنت).
كلاهما
كلا الكاميرات
كلتا الكاميرتين: غير مدعومتين على هذا iPhone
الرمزان غير متطابقين. ابدأ مرة أخرى.
أعلى تصنيف
ستعود خيارات التشغيل والعرض إلى إعداداتها الافتراضية. سيظل رمز المرور الخاص بك وحسابك سليمين.
الأكثر مشاهدة
تستمر التنزيلات بشكل طبيعي.
يتم تشغيل مقاطع الفيديو التي تم تنزيلها بدون اتصال من الحساب › مقاطع الفيديو غير المتصلة بالإنترنت. وتظل في التطبيق (غير مرئية في الصور)، ومشفرة (AES-256) بأسماء محايدة، ومحمية بالقفل. التنزيلات الذكية: تستمر في الخلفية، وتستأنف من تلقاء نفسها بعد الانقطاع عن التطبيق أو في حالة إغلاق التطبيق، وتعطي الأولوية للفيديو الذي تشاهده (فيديو واحد فقط في كل مرة بأولوية منخفضة، أو تتوقف مؤقتًا إذا كان الاتصال ضعيفًا). اتصال متعدد: يتم تنزيل كل مقطع فيديو على عدة أجزاء مرة واحدة ليصبح أسرع.
مجاني
مجاني · %@ رقم
حر %@
يحرر ذاكرة الوصول العشوائي وذاكرة التخزين المؤقت على القرص
تم نسخ الرابط
رابط الاشتراك غير متاح لهذا الملف الشخصي.
رابط قائمة التشغيل غير متاح.
انتهت صلاحية الرابط (HTTP %@)
انتهت صلاحية الرابط، وطلب رابط جديد
العب
العب من البداية
اللعب والسينما
العب دون اتصال بالإنترنت
تشغيل الفيديو
طول الكود
الطول الحر: من %@ إلى %@ رقم، ثم اضغط على ✓. عند فتح التطبيق، ستحتاج أيضًا إلى الضغط على ✓.
يخفي حتى شاشة التعليمات البرمجية عند الإطلاق
إخفاء في مبدل تطبيق iOS
إخفاء أو إظهار المعاينة
تسجيلاتي
مقاطع الفيديو الخاصة بي دون اتصال بالإنترنت
وقفة
تم رفض الميكروفون: سيتم تسجيل الفيديو بدون صوت.
أعلى تصنيف
الصور المصغرة الموصى بها · التمرير اللانهائي
وضع النطاق الترددي المنخفض
تغيير رمز المرور
نماذج
حسابي
كلمة المرور
اضرب
لا تغير شيئا
تسعة
اسم قائمة التشغيل
لا
لم يتم تسجيل الدخول
غير مدعوم على هذا iPhone
لا، الكاميرا فقط
التقييم
دقيقة. التقييم: %@
الحد الأدنى للتقييم
رابط جديد
رابط جديد…
جديد اليوم
جديد
قائمة تشغيل جديدة
الافتتاح…
افتح الإعدادات
افتح مباشرة على الآلة الحاسبة
افتح التفاصيل
افتح صفحة الفيديو
افتح الفيديو
افتح الملف الشخصي لـ %@.
افتح إعدادات iOS VPN
صفحة الفيديو: %@.
صفحة الفيديو غير متاحة.
صفحة الفيديو أو الرمز المميز غير متاحين.
الافتراضي
الإعدادات
شارك
مشاركة…
لا يوجد اتصال
لا يوجد اتصال بالإنترنت
غير مهتم
التشغيل التلقائي التالي
بالنسبة إلى %@ مقطع فيديو
أثناء (أو قبل) مقطع فيديو، اضغط على الزر 🎥 للتصوير باستخدام الكاميرا الأمامية أو الخلفية أو كلتيهما. يتم تشغيل الكاميرا فقط عندما تطلب ذلك.
أثناء استخدام التطبيق
أثناء التشغيل
خلال "%@"
الصلة
نافذة صغيرة متحركة أثناء التسجيل
قائمة التشغيل السريعة للحساب
الأطول
الأطول
زائد أو ناقص
الأحدث
الأكثر مشاهدة
شعبية
بالنسبة لك
نسبة مئوية
خاص
الملف الشخصي لـ@%@.
تم مسح تقدم التشغيل.
يقترح مقاطع الفيديو التي تم تنزيلها عند فقدان الاتصال
عرضت على شاشة الكود فقط
يُعرض أولاً في قائمة 🎥. يتم تشغيل الكاميرا فقط عند النقر على "فيلم".
حماية فتح التطبيق
التحميل المسبق
التنزيل المسبق (المخزن المؤقت)
التحميل المسبق للصور المصغرة
إعادة تعيين التفضيلات.
جارٍ تحضير الاتصالات…
جارٍ التحضير للتنزيل…
جارٍ التحضير…
تحذير على بيانات الجوال
تم النشر بتاريخ %@
الجودة: %@ص
الجودة: 480p (اتصال ضعيف)
الجودة: تلقائية
جودة التسجيل
Shorties الجودة
جودة التنزيل
جودة التنزيل
جودة الفيديو المفضلة
عند بدء تشغيل مقطع فيديو، تعطي التنزيلات دون اتصال بالإنترنت الأولوية للتشغيل ثم استئنافه من تلقاء نفسه.
الحد الأقصى لمقدار الفيديو الذي تم تنزيله مسبقًا والاحتفاظ به على الجهاز. كلما كان حجمه أكبر، قلت الانقطاعات في الاتصال البطيء.
أربعة
تحديث الجلسة
تحديث Shorties
تباطأ أثناء التشغيل
ابطئ
رتبة
16:9 محصول من القضبان السوداء
بحث
ابحث عن مقاطع الفيديو والنجوم والقنوات ...
عمليات البحث المقترحة
ابدأ من جديد من البداية
أعد الاتصال بالإنترنت لاستئناف هذا التنزيل.
العودة 10 ثانية
ملء الشاشة
إعادة تسمية
استئناف كل فيديو في الموضع الأخير (زر البدء من جديد)
استئناف
استئناف من البداية
استئناف حيث توقفت
استئناف في %@
يتم الاستئناف بعد إغلاق التطبيق…
السيرة الذاتية التلقائية
الاستئناف عند %@ · البدء من جديد
جارٍ الاستئناف…
إزالة الأشرطة السوداء في الصور المصغرة بنسبة 4:3
إزالة من المفضلة
تمت الإزالة من المفضلة
تمت إزالتها من مقاطع الفيديو المحفوظة
ارجع
ردود الفعل اللمسية
قم بالتنزيل مرة أخرى
تحقق مرة أخرى
أحمر مرجاني
رد فعل
الأخيرة
حاول مرة أخرى
الإعدادات
إعدادات VPN
إعادة تعيين
إعادة تعيين التفضيلات
هل تريد إعادة ضبط التفضيلات؟
استجابة غير متوقعة من خادم تسجيل الدخول.
شبكة غير مستقرة
النتيجة
اشترك
ينطبق على كاميرا واحدة. مع كلتا الكاميرتين: 720 بكسل كحد أقصى.
إدخال الرمز
أدخل الرمز الحالي الخاص بك أولاً.
أدخل رمزًا مكونًا من %@ رقم. سيتم تأكيده تلقائيا.
أدخل مصطلحًا أو قم بالتبديل إلى "الحسابات" لاستكشاف النجوم والعارضات والقنوات.
أدخل الرمز الخاص بك لفتح التطبيق.
أدخل الرمز الخاص بك ثم اضغط على ✓.
أدخل أرقامك الـ %@ مرة أخرى.
أدخل الرمز الخاص بك مرة أخرى ثم اضغط على ✓.
جارٍ الحفظ…
تسجيل الدخول
تسجيل الدخول إلى حساب
تسجيل الخروج
تسجيل الخروج؟
تسجيل الخروج من الحساب
إلغاء الاشتراك
قم بتسجيل الدخول مرة أخرى
المقاطع التي تم تنزيلها مسبقًا (الحد الأقصى %@)
سبعة
الخادم: HTTP %@
الخادم مشغول (HTTP %@)
تمت مزامنة الجلسة وملفات تعريف الارتباط.
انتهت صلاحية الجلسة - قم بتسجيل الدخول مرة أخرى في علامة التبويب "الحساب".
الظلام (الموضوع)
الصوت معطل
صوت الميكروفون
صوت الميكروفون: تشغيل
صوت الميكروفون: مغلق
إخراج الفيديو غير متاح (%@ الكاميرا).
اطرح
نجوم ونماذج
يتبع إعداد الجهاز
حذف
هل تريد حذف هذا التسجيل؟
حذف التحميل
هل تريد حذف التنزيل؟
هل تريد حذف مقاطع الفيديو المحفوظة؟
حذف كافة التسجيلات
هل تريد حذف جميع التسجيلات؟
حذف جميع مقاطع الفيديو غير المتصلة بالإنترنت
هل تريد حذف جميع مقاطع الفيديو بلا إنترنت؟
في صفحة الفيديو، انقر على "التنزيل بلا إنترنت" (اضغط مع الاستمرار لاختيار الجودة). في Shorties: اضغط مع الاستمرار على منتصف الشاشة › "التنزيل دون اتصال بالإنترنت".\n\nيتم تشغيل مقاطع الفيديو التي تم تنزيلها دون اتصال.
النظام
العلامات: %@
تم مسح المخزن المؤقت للفيديو.
تتجه
اتجاهات اليوم
اختبر الآلة الحاسبة الخادعة
اضغط على الفيديو لفتح صفحته.
انقر للعب في وضع عدم الاتصال · اسحب لليسار للحذف · اضغط مع الاستمرار لمزيد من الخيارات.
انقر للإيقاف المؤقت
انقر للاستئناف
وضع الضوء دائمًا
الوضع المظلم دائمًا
الكل
يتم تعليق جميع التنزيلات أثناء التشغيل، ثم يتم استئنافها من تلقاء نفسها.
مسح الكل
وقفة الكل
استئناف الكل
احذف الكل
الكل
فرز: %@
الترتيب حسب
ثلاثة
قم بتنزيل بقية الفيديو مسبقًا - وهو مثالي للاتصالات الضعيفة
HLS التنزيل غير ممكن على هذا الجهاز.
تم إلغاء التنزيل
التنزيل قيد التقدم بالفعل
تمت مقاطعة التنزيل — انقر للاستئناف.
بدأ التنزيل · الحساب › مقاطع الفيديو غير المتصلة بالإنترنت
بدأ التنزيل · يمكنك العثور عليه في الحساب › مقاطع الفيديو غير المتصلة بالإنترنت
تم حذف التنزيل
التنزيلات أثناء التشغيل
جارٍ التنزيل… %@
تحميل
تحميل حاليا
التنزيل بلا اتصال (%@ص)
تم التنزيل · %@
عنوان URL للمصادقة غير صالح.
عنوان URL لتسجيل الدخول غير صالح.
عنوان URL المفضل غير صالح.
عنوان URL غير صالح
واحد
تنزيل واحد فقط في كل مرة، بأولوية منخفضة، أثناء التشغيل.
اتصال واحد…
مقاطع الفيديو عالية الدقة فقط بشكل افتراضي
استخدم عنوان البريد الإلكتروني لحسابك (وليس اسم المستخدم الخاص بك) لتسجيل الدخول.
اتصال VPN
VPN متصل ✓
انخفض VPN
تم قطع اتصال VPN
تم قطع اتصال VPN · تتوفر مقاطع فيديو غير متصلة بالإنترنت
VPN خارجي
مطلوب التحقق الثنائي.
تأكيد
قم بتأكيد الرمز
قفل رمز المرور
تم إيقاف قفل رمز المرور.
قفل الآن
يرجى إعطاء قائمة التشغيل عنوانا.
الرجاء إدخال عنوان البريد الإلكتروني المرتبط بحسابك (وليس اسم المستخدم الخاص بك).
الرجاء إدخال الرمز الذي تلقيته.
الرجاء إدخال عنوان البريد الإلكتروني وكلمة المرور.
إفراغ القائمة "المحفوظة".
مسح ذاكرة التخزين المؤقت للصورة
مسح المخزن المؤقت للفيديو
فيديو
تمت إضافة الفيديو إلى قائمة التشغيل
الفيديو الأصلي
فيديو كبير + صورة مصغرة للكاميرا
أقحم الفيديو
فيديو دون اتصال
الفيديو غير متاح
تم تنزيل الفيديو
فيديوهات
مقاطع الفيديو الأصلية
مقاطع الفيديو الشخصية
مقاطع فيديو بلا إنترنت
تم حذف مقاطع الفيديو بلا اتصال.
يتم تشفير مقاطع الفيديو والتسجيلات والصور المصغرة وذاكرة التخزين المؤقت غير المتصلة بالإنترنت (AES-256) باستخدام مفتاح محفوظ في سلسلة مفاتيح iPhone هذه. أسماء ملفات محايدة: لا شيء يمكن قراءته من خلال تصفح ملفات التطبيق.
تم حذف مقاطع الفيديو المحلية.
فيديوهات، نجوم، عارضات أزياء، قنوات...
أرجواني
النقطة العشرية
السرعة
سرعة التشغيل
السرعة والخيارات
عرض
عرض التفاصيل
شاهد الفيديو الأصلي
عرض الملف الشخصي
عرض مقاطع الفيديو الأصلية (%@)
عرض مقاطع الفيديو الخاصة بي دون اتصال بالإنترنت
ستظهر مقاطع الفيديو المحفوظة هنا.\nقم بتسجيل الدخول لاستعادة المفضلة لحسابك.
سيتم الاحتفاظ بمقاطع الفيديو المحفوظة محليًا ورمز المرور الخاص بك.
سيتم الاحتفاظ بمقاطع الفيديو المحفوظة محليًا.
تم قطع اتصال VPN الخارجي الخاص بك للتو. اتصالك لم يعد محميًا.
سيمر اتصالك عبر VPN مرة أخرى.
أنت لست متصلاً بشبكة Wi-Fi. هل تريد التنزيل على أي حال؟
أنت لست متصلاً بشبكة Wi-Fi. غالبًا ما يتراوح حجم الفيديو بدقة 720 بكسل ما بين 150 إلى 300 ميجابايت. هل تريد التنزيل على أي حال؟
أنت غير متصل بالإنترنت
أنت غير متصل بالإنترنت، ولا تزال مقاطع الفيديو التي تم تنزيلها متاحة.
وجهات النظر
جارٍ التحقق…
تحقق عند الإطلاق
شبكة Wi-Fi سريعة: تنزيل واحد فقط بأولوية منخفضة. اتصال ضعيف أو شبكة خلوية أو تحميل فيديو: متوقف مؤقتًا، ويتم استئنافه في نهاية التشغيل.
صفر
خلفي
حساب الوقت المتبقي...
calcul'ette يتحقق من أن شبكة VPN خارجية نشطة (Mullvad، NordVPN، Proton VPN، Surfshark، ExpressVPN، CyberGhost، PIA، IVPN، Windscribe، WireGuard، OpenVPN...). يتم تشغيل الفحص في الخلفية بمجرد فتح التطبيق، حتى قبل إلغاء القفل؛ يظهر التنبيه مباشرة بعد فتح القفل. لا توجد رسالة إذا كان VPN متصلاً.
القنوات
بالفعل
اللعب
%@ دقيقة متبقية
%@ دقيقة %@ ثانية متبقية
%@ متبقي
%@ ح %@ يسار
بقي أكثر من يوم
فيديو
أشرطة الفيديو
في كل مرة يفتح التطبيق
مميز
حول
شاهد لاحقا
فشل
فشل: %@
فشل تسجيل الدخول.
فشل التحقق من الرمز.
فشل التنزيل
فشل الدفق
فشل - حاول مرة أخرى
لا أستطيع الكتابة (مساحة التخزين؟) — انقر للاستئناف.
يساوي
الزمرد
الحالة
حالة VPN
حالة الحساب
◀︎ %@ مقاطع فيديو أصلية
◀︎ 1 فيديو أصلي
🔒 لا يتم تشغيل الكاميرا والميكروفون من تلقاء أنفسهم أبدًا: فقط عند النقر على 🎥 "فيلم" (قبل الفيديو أو أثناءه). تظل نقطة REC الحمراء مرئية أثناء نشاطها، ويتوقف التسجيل تلقائيًا إذا تركت الفيديو، أو إذا انتقل التطبيق إلى الخلفية أو تم قفله. تبقى مقاطع الفيديو في التطبيق، مشفرة، خارج iCloud، ولا يتم إرسالها مطلقًا عبر الإنترنت أو إضافتها إلى الصور دون موافقتك.
🔒 خاص: يتم تخزينه فقط في التطبيق، ويتم تشفيره بواسطة iOS، ولا يتم إرساله مطلقًا عبر الإنترنت أو إضافته إلى الصور دون موافقتك، ومحمي بالقفل.
لغة الواجهة
اللغة
ترجمة عناوين الفيديو
تتم ترجمة عناوين الفيديو عبر الإنترنت (ترجمة جوجل). تتم ترجمة بقية الواجهة محليًا، دون اتصال.
تغيير اللغة
تطبيق
اللغة المطبقة.
الفرنسية
النظام (%@)
تتم ترجمة الواجهة محليًا (لا حاجة للاتصال). يمكن فقط ترجمة عناوين الفيديو عبر الإنترنت إذا تم تشغيل هذا الخيار.
تلقائي
عادي
وقفة
قائمة التشغيل
قوائم التشغيل
اقتراحات
الإصدار
أعلى
Shorties
Shortie
النجوم
"""#,
        "zh": #"""
\n%@ 在 iPhone 上可用
  会员  
  🏆 获奖  
 （不支持）
 （推荐）
 点击 ✓ 确认。
 · 减少数据
 · 默认
%@ KB/s
%@ MB
%@ MB/s
%@k 次观看
%@M 次观看
%@ MB
%@ MB/s
%@ GB
%@（缓冲区）
%@ 个订阅者
显示%@
%@已锁定 · 滑动 ↓ 返回 1×
%@已锁定 · 再按一次 + 滑动 ↓ 1×
%@ 测试版 (%@)
%@ 位数字
%@ 个连接
%@等待
%@正在进行中
%@ 正在进行 (%@)
%@已暂停
%@录音%@ · %@
%@ 将被释放。
%@ 将被释放。此操作无法撤消。
输入了 %@ 个数字，共 %@ 个数字
%@已锁定·点按即可取消
%@视频%@
列表中的%@视频%@ · 离线视频不受影响
无需连接即可%@观看视频%@。%@
使用了 %@ 个视频%@ · %@
%@ 个视频
录制期间按顺序播放了 %@ 个视频。点击视频即可打开其页面。
%@ 次观看
%@ · %@ — 帐户 › 我的录音
%@ · 超时
%@ · 滑动 ↓ 锁定
%@ · %@ 秒后重试
%@ · 点按即可暂停
%@ 项%@ · %@ 将被释放。
%@ — 点按即可继续。
%@ — 尝试 %@ 次后失败，点按即可恢复。
%@p · 按住选择质量
1（关闭）
1 GB（最大）
1台相机
100% 原生 iOS · 0 WebView
100 MB
1×·正常速度
250 MB
2× 锁定 · 再按 + 滑动 ↓ 1×
2×·滑动↓锁定
480p（数据节省）
500 MB
720p：质量和空间之间的良好平衡（约 150–300 MB，持续 10 分钟）。
订阅
订阅了%@
已订阅 ✓
订阅者
首页
访问被拒绝
相机访问被拒绝。在设置 › calcul'ette › 相机中允许它。
打开或关闭声音
添加
帐户电子邮件地址
显示预览
显示或隐藏密码
无法添加
服务器拒绝添加它。
将当前视频的图片添加到最终录制中。
添加到收藏夹
添加到播放列表
已添加至收藏夹
添加到保存的视频
添加到“%@”
添加到“稍后观看”
解锁后VPN断线提醒
VPN 掉线时发出警报
取消
取消下载
预览：显示
预览：隐藏
相机预览。点击放大，拖动移动。
外观
1分钟后
5分钟后
发生退出、错误或关闭应用程序后，下载会从停止处继续。
后部
停止录音
停止摄像头录制
停在视频末尾
无法组装文件
提示：按住视频左侧或右侧2×，然后向下滑动即可锁定。
至少 %@ 位。
目前没有可用的Shorties。
没有活动的 VPN
没有活动的外部 VPN（Mullvad、NordVPN、Proton...）。您的连接不受保护。
在您的帐户中找不到订阅。
本节中没有任何内容。
没有录音
没有录音。
未找到流
未找到个人资料。
没有视频结果。检查您的连接或尝试其他术语。
未检测到 VPN 隧道 · 点击再次检查
没有互联网连接。下载视频以离线观看。
没有收到数据
目前没有找到建议。
目前没有可用的趋势。
没有视频
此播放列表中没有视频。
没有离线视频
没有离线视频。
没有最近播放的视频。\n仅当您开始播放视频时，视频才会添加到历史记录中。
没有注明视频
没有记录此录音的视频
找不到该个人资料的视频。
也在该视频中 · %@ 帐户%@
自动（推荐 720p）
自动（基于连接）
允许 Face ID / Touch ID
允许在设置 › calcul'ette › 照片中添加照片。
前进1分钟
前进 10 秒
正面
“您已离线”横幅
红条、“继续”和“继续观看”
iOS 蓝色
找不到此配置文件的订阅按钮或令牌。
播放器中的🎥 按钮
图像缓存已清除。
正在计算剩余时间...
相机
%@相机不可用。
未找到 %@ 相机。
后置摄像头
前置摄像头
默认相机
播放期间的相机
类别
类别：%@
类别：%@
该会员是私人会员，不接受订阅。
蜂窝网络
这段录音是在没有识别视频的情况下录制的。
这款 iPhone 目前无法使用两个摄像头进行拍摄。
更改主题
每个 MP4 视频都被分成并行下载的片段。如果服务器拒绝，应用程序会自行切换回一个连接，并在服务器饱和时降低连接数。适用于下次下载。
正在加载播放列表...
正在加载您的播放列表...
正在加载建议...
加载趋势...
正在加载完整资料...
加载中...
渠道
数字 %@
文件加密
选择代码
五
光（主题）
代码在 · %@
当前代码
密码
验证码
代码错误。再试一次。
代码无效。
就像自拍一样
账户
登录帐户：%@\n您本地保存的视频将被保留。
帐户已退出。
账户
隐私
确认代码
确认您当前的密码以关闭锁。
使用您的帐户电子邮件和密码登录，以取回您的收藏夹、播放列表、订阅和历史记录。
登录以访问此部分。
在“帐户”选项卡中登录您的帐户以订阅 %@。
登录您的帐户以订阅 %@。
已连接
登录成功。
已连接·%@
登录
正在登录...
无法连接到 %@ 相机。
连接不可用。\n检查您的网络并重试。
连接速度慢，下载继续...
连接丢失
需要登录
每个视频的连接数
保留您的密码和帐户
继续
继续观看
复制
复制链接
强调色
播放器打开时默认静音
创作者
无法创建
创建（私人）
创建（公共）
创建私人播放列表并将该视频添加到其中。
好的，我们将向您展示更少的内容。
在此视频中 · %@ 帐户%@
在最终视频中：%@
重新上线
在没有 Wi-Fi 的情况下下载前要求确认
两个
离线可用
离线可用 ✓
离线可用
离线可用 · 无需 VPN
划分
数据%@
移动数据
持续时间%@
分钟。持续时间：%@ 分钟
最短持续时间
开始
从%@开始
解密视频。
解密两个摄像头。
解密并组合两个相机。
解码：%@
已断开连接
已在帐户中使用 › 离线视频
已经可以离线使用
以 480p 开始以避免中断
播放器一打开就开始播放视频
取消订阅 %@
关闭
关闭：“电影”保留在菜单中（按住中心）
使用 Face ID 或 Touch ID 解锁
解锁应用程序
删除播放进度
清除条目
删除最后一位数字
镜面效果（前置摄像头）
等待
等待（播放中）
等待网络 — 将自动恢复
等待网络...
进行中
排队
播放期间暂停 — 将自动恢复
已暂停·%@
录制%@
正在录制，%@
录音未保存
录音已保存
录音已删除。
保存
保存到照片
保存到照片？
录制声音（麦克风）
保存到照片
输入发送至 %@ 的 6 位数代码。
错误
HTTP 错误%@
流读取错误
网络错误 (%@)
没有足够的存储空间来拍摄（可用空间少于 500 MB）。
存储空间不足 - 释放空间，然后点击即可恢复。
需要代码
无法导出
以前的表达
最爱
无法添加收藏夹：%@
收藏 ✓
收藏夹
关闭
详情
加密文件无法读取
未找到文件 — 点击即可再次下载。
找不到下载的文件
有线
电影：%@
此 iPhone（iPhone XS / XR 或更新版本）不支持同时使用两个摄像头进行拍摄。
播放期间拍摄影片
播放期间拍摄 — 相机现在才打开
过滤器
当您离开应用程序时屏幕变得模糊
使网格滚动更加平滑
视频流不可用。
所有人都保持这个速度Shorties
手势（播放器和 Shorties）：按住视频的一侧 → 2×。不松手，向下滑动 → 2× 锁定。一旦锁定，再次按住不会改变；再次按住，然后向下滑动 → 返回 1×。按住中心→速度菜单。玩家：双击左/右 → −10 s / +10 s（相加），双击中心 → 填满屏幕。 Shorties：向左滑动 → 创建者的个人资料。
高清：开
高清：关闭
HLS：无流
历史
离线
离线·无需连接
离线·您下载的视频
八
播放列表 ID 无效。
凭证无效。
画中画 (PiP)
无法打开 %@ 相机。
无法加载此配置文件。\n拉下来再试一次。
无法加载Shorties。\n检查您的连接。
无法创建播放列表。
无法访问登录服务器。
无法获取视频流。 %@
包含观看过的视频
包括观看的视频：%@
插图
被 iOS 中断
在登录页面上找不到安全令牌。
相机无法启动。
相机仅在您选择后才会打开。
“已保存”列表已经为空。
身份验证请求失败。
正在播放的视频会实时添加到您的录音中（所有内容都保留在应用程序中）。适用于下一次录音。
无法添加视频。
无法准备视频。
视频将被复制到 iPhone 的照片库：它将不再受 calcul'ette 锁的保护。
视频太短或摄像机被中断。
开始视频静音
找不到该视频的文件。
该文件被分成同时下载的多个部分（如 Prism / IDM）。当服务器限制每个连接时速度更快。
找不到该文件。
低带宽模式（设置）强制 480p。
服务器拒绝该操作。
服务器拒绝了最喜欢的。
服务器拒绝分段下载
自动播放
离线播放失败。 %@
播放失败
播放失败。 %@
视频播放
此设备上本地保存的%@视频%@将被删除（您的在线收藏夹不受影响）。%@
两者都
两台相机
两个摄像头：此 iPhone 不支持
两个代码不匹配。重新开始。
评价最高
播放和显示选项将恢复为默认值。您的密码和帐户将保持不变。
观看次数最多的
下载继续正常进行。
下载的视频无需通过帐户连接即可播放 › 离线视频。它们保留在应用程序中（在照片中不可见），以中性名称加密 (AES-256)，并受锁保护。智能下载：它们在后台继续，在退出后或应用程序关闭后自行恢复，并优先播放您正在观看的视频（一次仅播放一个，优先级较低，如果连接较弱则暂停）。多连接：每个视频一次下载为多个片段，以加快下载速度。
免费
免费 · %@ 位
释放%@
释放 RAM 和磁盘缓存
链接已复制
此个人资料的订阅链接不可用。
播放列表链接不可用。
链接已过期（HTTP %@）
链接已过期，请求新链接
玩
从头开始玩
玩耍和电影
离线玩
播放视频
代码长度
自由长度：从 %@ 到 %@ 位，然后点按 ✓。打开应用程序时，您还需要点击 ✓。
甚至在启动时隐藏代码屏幕
隐藏在 iOS 应用程序切换器中
隐藏或显示预览
我的录音
我的离线视频
暂停
麦克风被拒绝：录制的视频将没有声音。
评价最高
推荐缩略图·无限滚动
低带宽模式
更改密码
型号
我的帐户
密码
乘法
什么都不改变
九
播放列表名称
否
未登录
此 iPhone 不支持
不，只有相机
评级
分钟。评级：%@
最低评级
新链接
新链接...
今天新
新
新播放列表
开幕…
打开设置
直接在计算器上打开
打开详情
打开视频页面
打开视频
打开%@的个人资料
打开 iOS VPN 设置
视频页面：%@。
视频页面不可用。
视频页面或令牌不可用。
默认
设置
分享
分享...
无连接
没有互联网连接
不感兴趣
自动播放下一个
对于 %@ 个视频
在视频期间（或之前），点击 🎥 按钮可使用前置、后置或两个摄像头进行拍摄。相机仅在您要求时才会打开。
使用应用程序时
播放期间
在“%@”期间
相关性
录音时可移动的小窗口
帐户快速播放列表
最长
最长
加或减
最新
观看次数最多的
热门
为你
百分比
私人
@%@的个人资料
播放进度清零。
连接断开时建议您下载的视频
仅在代码屏幕上提供
首先在🎥菜单中提供。仅当您点击“拍摄”时相机才会打开。
保护打开应用程序
预下载
预下载（缓冲区）
缩略图预加载
偏好设置重置。
正在准备连接...
正在准备下载...
正在准备……
移动数据警告
发布于 %@
质量：%@p
质量：480p（弱连接）
质量：汽车
录音质量
Shorties 质量
下载质量
下载质量
首选视频质量
当您启动视频时，离线下载会优先播放，然后自行恢复。
提前下载并保存在设备上的最大视频量。它越大，慢速连接造成的中断就越少。
四
刷新会话
刷新Shorties
播放时速度减慢
慢下来
排名
16:9 黑条裁剪
搜索
搜索视频、明星、频道...
建议的搜索
从头开始
重新连接到互联网以恢复此下载。
后10秒
填满屏幕
重命名
在最后位置恢复每个视频（重新开始按钮）
简历
从头开始
从我上次停下的地方继续
于 %@ 继续
应用程序关闭后恢复...
自动恢复
%@ 继续 · 重新开始
正在恢复…
删除 4:3 缩略图上的黑条
从收藏夹中删除
已从收藏夹中删除
已从保存的视频中删除
返回
触觉反馈
再次下载
再次检查
珊瑚红
反应
最近
再试一次
设置
VPN 设置
重置
重置偏好设置
重置偏好设置？
登录服务器出现意外响应。
网络不稳定
结果
订阅
适用于单台相机。使用两台摄像头：最高 720p。
代码输入
首先输入您当前的代码。
输入 %@ 位代码。它将自动确认。
输入术语或切换到“帐户”以探索明星、模特和频道。
输入您的代码以打开应用程序。
输入您的代码，然后点击 ✓。
再次输入您的 %@ 位数字。
再次输入您的代码，然后点击 ✓。
正在保存...
登录
登录帐户
退出
退出？
退出帐户
退订
重新登录
预下载片段（最多 %@）
七
服务器：HTTP %@
服务器繁忙（HTTP %@）
会话和 cookie 已同步。
会话已过期 — 在“帐户”选项卡中重新登录。
黑暗（主题）
声音关闭
麦克风声音
麦克风声音：开
麦克风声音：关闭
视频输出不可用（%@ 摄像头）。
减去
明星和模特
遵循设备设置
删除
删除这段录音吗？
删除下载
删除下载？
删除保存的视频？
删除所有录音
删除所有录音？
删除所有离线视频
删除所有离线视频？
在视频页面上，点击“离线下载”（按住可选择质量）。在 Shorties 中：按住屏幕中央 › “离线下载”。\n\n下载的视频无需连接即可播放。
系统
标签：%@
视频缓冲区已清除。
流行趋势
当今的趋势
测试诱饵计算器
点击视频以打开其页面。
点击可离线播放·向左滑动可删除·按住可查看更多选项。
点击暂停
点击恢复
常亮模式
始终黑暗模式
全部
所有下载在播放期间都会暂停，然后自行恢复。
全部清除
全部暂停
恢复全部
全部删除
全部
排序：%@
排序依据
三
提前下载视频的其余部分 - 非常适合弱连接
HLS 无法在此设备上下载。
下载已取消
下载已在进行中
下载中断 — 点击即可恢复。
下载已开始 · 帐户 › 离线视频
已开始下载 · 在帐户中找到它 › 离线视频
下载已删除
播放期间下载
正在下载...%@
下载
离线下载
离线下载 (%@p)
已下载·%@
验证 URL 无效。
登录 URL 无效。
收藏夹 URL 无效。
无效网址
一
播放期间一次仅以低优先级下载一项。
单连接...
默认情况下仅播放高清视频
使用您的帐户电子邮件地址（而不是您的用户名）登录。
VPN已连接
VPN 连接 ✓
VPN 掉线
VPN 已断开
VPN已断开·可离线观看视频
外部VPN
需要进行两因素验证。
确认
确认代码
密码锁
密码锁已关闭。
立即锁定
请给播放列表一个标题。
请输入与您的帐户关联的电子邮件地址（不是您的用户名）。
请输入您收到的代码。
请输入您的电子邮件地址和密码。
清空“已保存”列表
清除图像缓存
清除视频缓冲区
视频
视频已添加到播放列表
原创视频
大视频+相机缩略图
视频插图
离线视频
视频不可用
视频已下载
视频
原创视频
简介视频
离线视频
离线视频已删除。
离线视频、录音、缩略图和缓存均使用此 iPhone 钥匙串中保存的密钥进行加密 (AES-256)。中性文件名：浏览应用程序的文件无法读取任何内容。
本地视频已删除。
视频、明星、模特、频道……
紫色
小数点
速度
播放速度
速度和选项
查看
查看详情
查看原视频
查看个人资料
查看原始视频 (%@)
查看我的离线视频
您保存的视频将显示在此处。\n登录以取回您的帐户收藏夹。
您本地保存的视频和密码将被保留。
您本地保存的视频将被保留。
您的外部 VPN 刚刚断开连接。您的连接不再受到保护。
您的连接再次通过 VPN。
您没有使用 Wi-Fi。还下载吗？
您没有使用 Wi-Fi。 720p 视频的大小通常为 150 到 300 MB。还下载吗？
你离线了
您处于离线状态 - 您下载的视频仍然可用。
意见
正在检查...
启动时检查
快速 Wi-Fi：仅以低优先级下载一次。连接弱、蜂窝网络或正在加载视频：暂停、播放结束时恢复。
零
后部
计算剩余时间...
calcul'ette 检查外部 VPN 是否处于活动状态（Mullvad、NordVPN、Proton VPN、Surfshark、ExpressVPN、CyberGhost、PIA、IVPN、Windscribe、WireGuard、OpenVPN...）。应用程序一打开，甚至在解锁之前，检查就会在后台运行；解锁后立即出现警报。如果连接了 VPN，则不会显示任何消息。
渠道
已经
玩
还剩 %@ 分钟
还剩 %@ 分钟 %@ 秒
还剩 %@ 秒
还剩 %@ 小时 %@
还剩一天多
视频
视频
每次打开应用程序时
精选
关于
稍后观看
失败
失败：%@
登录失败。
代码验证失败。
下载失败
串流失败
失败 - 再试一次
无法写入（存储空间？） — 点击即可恢复。
等于
祖母绿
状态
VPN状态
账户状态
▶︎ %@个原创视频
▶︎ 1个原创视频
🔒 摄像头和麦克风永远不会自行打开：仅当您点击 🎥“电影”（在视频之前或期间）时。红色 REC 点在活动时保持可见，如果您离开视频、应用程序进入后台或锁定，录制会自动停止。视频保留在应用程序中，经过加密，不在 iCloud 中，未经您的同意，绝不会通过互联网发送或添加到照片中。
🔒 私人：仅存储在应用程序中，由 iOS 加密，未经您的同意绝不会通过互联网发送或添加到照片中，并受锁保护。
界面语言
语言
翻译视频标题
视频标题通过互联网进行翻译（谷歌翻译）。接口的其余部分在本地进行翻译，无需连接。
更改语言
申请
应用语言。
法国人
系统 (%@)
接口在本地进行翻译（无需连接）。如果打开该选项，则只能通过 Internet 翻译视频标题。
汽车
正常
暂停
播放列表
播放列表
建议
版本
顶部
Shorties
Shortie
星星
"""#,
        "ja": #"""
\n%@ は iPhone で利用可能です
  メンバー  
  🏆受賞歴のある  
 (サポートされていません)
 (推奨)
 ✓ をタップして確認します。
 · データの削減
 · デフォルト
%@ KB/s
%@ MB
%@ MB/s
%@k 回の再生回数
%@M 回の再生回数
%@ MB
%@ MB/s
%@ GB
%@ (バッファ)
%@ 人の購読者
%@ を表示
%@ がロックされています · ↓にスワイプして 1x に戻ります
%@ がロックされています · もう一度押して、↓を 1 回スワイプします
%@ ベータ版 (%@)
%@ 桁
%@ 個の接続
%@ が待っています
%@ が進行中です
%@ が進行中 (%@)
%@ が一時停止されました
%@ 録音%@ · %@
%@ は解放されます。
%@ は解放されます。これを元に戻すことはできません。
%2$@ 桁中 %1$@ 桁が入力されました
%@ がロックされています · タップしてキャンセルします
%@ビデオ%@
リスト内の %@ 動画%@ · オフライン動画は影響を受けません
接続なしでも%@ビデオ%@を利用できます%@。
%@ ビデオ%@ · %@ を使用
%@ 本の動画
%@ 個のビデオが録画中に順番に再生されました。ビデオをタップしてページを開きます。
%@ 回のビュー
%@ · %@ — アカウント › 私の録音
%@ · タイムアウトしました
%@ · ↓にスワイプしてロックします
%@ · %@ 秒後に再試行します
%@ · タップして一時停止します
%@ アイテム%@ · %@ が解放されます。
%@ — タップして再開します。
%@ - %@ 回の試行後に失敗しました。タップして再開します。
%@p · 長押しして品質を選択します
1 (オフ)
1 GB (最大)
1台のカメラ
100% ネイティブ iOS · 0 WebView
100 MB
1倍・通常速度
250 MB
2 回ロック · もう一度押し + ↓ にスワイプして 1 回
2×・↓にスワイプしてロックします
480p (データセーバー)
500 MB
720p: 品質と容量のバランスが取れています (10 分間で約 150 ～ 300 MB)。
定期購入
%@ を購読しました
購読済み ✓
購読者
ホーム
アクセスが拒否されました
カメラへのアクセスが拒否されました。 [設定] › calcul'ette › カメラで許可します。
サウンドをオンまたはオフにする
追加
アカウントのメールアドレス
プレビューを表示
パスワードを表示または非表示にする
追加できませんでした
サーバーは追加を拒否しました。
現在のビデオの画像を最終録画に追加します。
お気に入りに追加
プレイリストに追加する
お気に入りに追加されました
保存されたビデオに追加されました
「%@」に追加されました
「後で見る」に追加しました
VPN が切断された場合はロック解除後にアラートを表示
VPN が切断された場合に警告する
キャンセル
ダウンロードをキャンセルする
プレビュー: 表示
プレビュー: 非表示
カメラのプレビュー。タップすると拡大、ドラッグすると移動します。
外観
1分後
5分後
ドロップアウト、エラー、またはアプリの終了後、ダウンロードは停止したところから再開されます。
リア
録音を停止する
カメラの録画を停止する
動画の最後で停止
ファイルをアセンブルできませんでした
ヒント: ビデオの左側または右側を 2 倍長押しし、下にスワイプしてロックします。
少なくとも %@ 桁。
現在利用可能な Shorties はありません。
アクティブな VPN がありません
アクティブな外部 VPN (Mullvad、NordVPN、Proton…) がありません。接続は保護されていません。
アカウントにサブスクリプションが見つかりません。
このセクションには何もありません。
録音なし
録音はありません。
ストリームが見つかりません
プロフィールが見つかりませんでした。
ビデオ結果はありません。接続を確認するか、別の用語を試してください。
VPN トンネルが検出されませんでした · タップして再度確認してください
インターネット接続がありません。ビデオをダウンロードしてオフラインで視聴します。
データを受信しませんでした
現在提案は見つかりません。
現在利用できるトレンドはありません。
動画はありません
このプレイリストには動画がありません。
オフラインビデオはありません
オフラインビデオはありません。
最近再生した動画はありません。\nビデオは再生を開始したときにのみ履歴に追加されます。
注目されたビデオはありません
この録画に記録されたビデオはありません
このプロフィールの動画は見つかりませんでした。
この動画にも含まれています · %@ アカウント%@
自動 (720p 推奨)
自動 (接続に基づく)
Face ID / Touch ID を許可する
[設定] › calcul'ette › [写真] で写真の追加を許可します。
1分進む
10秒進む
フロント
「オフラインです」バナー
赤いバー、「再開」と「視聴を続ける」
iOS ブルー
このプロファイルの購読ボタンまたはトークンが見つかりません。
プレーヤーの🎥ボタン
画像キャッシュがクリアされました。
残り時間を計算中…
カメラ
%@ カメラが利用できません。
%@ カメラが見つかりません。
バックカメラ
フロントカメラ
デフォルトのカメラ
再生中のカメラ
カテゴリ
カテゴリ: %@
カテゴリ: %@
このメンバーは非公開であり、購読を受け付けていません。
携帯電話
この録画は特定のビデオなしで行われました。
この iPhone は現在、両方のカメラで撮影することができません。
テーマの変更
各 MP4 ビデオは、並行してダウンロードされる部分に分割されます。サーバーが拒否した場合、アプリは自動的に 1 つの接続に戻り、サーバーが飽和している場合は接続数を減らします。次回のダウンロードに適用されます。
プレイリストを読み込み中…
プレイリストをロードしています…
提案を読み込んでいます…
トレンドを読み込んでいます…
完全なプロフィールを読み込み中…
読み込み中…
チャンネル
数字 %@
ファイルの暗号化
コードを選択してください
5
光（テーマ）
コード · %@
現在のコード
パスコード
認証コード
コードが間違っています。もう一度やり直してください。
無効なコードです。
セルフィーのように
アカウント
サインインしているアカウント: %@\nローカルに保存されたビデオは保持されます。
アカウントがサインアウトしました。
アカウント
プライバシー
コードを確認してください
現在のコードを確認してロックをオフにします。
アカウントの電子メールとパスワードを使用してサインインすると、お気に入り、プレイリスト、サブスクリプション、履歴を取り戻すことができます。
このセクションにアクセスするにはサインインしてください。
[アカウント] タブでアカウントにサインインして、%@ を購読します。
アカウントにサインインして、%@ を購読します。
接続済み
正常にサインインしました。
接続済み · %@
サインイン
サインイン中…
%@ カメラに接続できませんでした。
接続できません。\nネットワークを確認して、もう一度試してください。
接続が遅いため、ダウンロードが続行されます…
接続が失われました
サインインが必要です
ビデオごとの接続数
パスコードとアカウントを保持します
続ける
視聴を続ける
コピー
リンクをコピー
アクセントカラー
プレーヤーを開いたときにデフォルトでサウンドをミュートします
クリエイター
作成できませんでした
作成（プライベート）
作成(パブリック)
プライベート プレイリストを作成し、このビデオをそれに追加します。
OK、これについてはあまり紹介しません。
この動画では · %@ アカウント%@
最後のビデオ: %@
オンラインに戻る
Wi-Fi なしでダウンロードする前に確認を求めます
2
オフラインで利用可能
オフラインでも利用可能 ✓
オフラインで利用可能
オフラインで利用可能・VPNなし
分ける
データ %@
モバイルデータ
期間%@
分。継続時間: %@ 分
最小期間
スタート
%@ から開始
ビデオを復号化します。
両方のカメラを復号化しています。
両方のカメラを復号化して結合します。
デコード: %@
切断されました
アカウントですでに利用可能 › オフラインビデオ
すでにオフラインで利用可能
中断を避けるために 480p で開始します
プレーヤーが開くとすぐにビデオが開始されます
%@ からの購読を解除しました
オフ
オフ：「フィルム」はメニューに残ります（中央を長押し）
Face ID または Touch ID でロックを解除します
アプリのロックを解除する
再生の進行状況を消去する
エントリをクリアする
最後の桁を削除
ミラー効果（フロントカメラ）
待っています
待機中（再生中）
ネットワークを待機中 — 自動的に再開されます
ネットワークを待っています…
進行中
キューに入れられました
再生中に一時停止 - 自動的に再開します
一時停止中 · %@
%@の記録
録音中です、%@
録音が保存されませんでした
録音が保存されました
録音が削除されました。
保存
写真に保存
写真に保存しますか?
音声を録音する（マイク）
写真に保存しました
%@ に送信された 6 桁のコードを入力してください。
エラー
HTTP エラー %@
ストリーム読み取りエラー
ネットワークエラー (%@)
撮影するのに十分なストレージがありません (空き容量が 500 MB 未満)。
ストレージが不十分です - スペースを解放してから、タップして再開してください。
コードを要求する
エクスポートできませんでした
前の式
お気に入り
お気に入りを追加できませんでした: %@
お気に入り ✓
お気に入り
閉じる
詳細
読めない暗号化ファイル
ファイルが見つかりません — タップして再度ダウンロードします。
ダウンロードしたファイルが見つかりません
有線
映画: %@
この iPhone (iPhone XS / XR 以降) では、両方のカメラで同時に撮影することはできません。
再生中のフィルム
再生中のフィルム — カメラは今だけオンになります
フィルター
アプリを終了すると画面がぼやける
グリッドのスクロールをよりスムーズにします
ビデオ ストリームが利用できません。
すべてのShortiesに対してこの速度を維持してください
ジェスチャー (プレーヤーと Shorties): ビデオの片側を長押し → 2 回。手を放さずに下にスワイプ→2回ロックします。一度ロックされると、再度押し続けても何も変わりません。もう一度長押ししてから下にスワイプ→1倍に戻ります。中央を長押し→スピードメニュー。プレイヤー: 左/右をダブルタップ → -10 秒 / +10 秒 (加算)、中央をダブルタップ → 画面いっぱいに。 Shorties: 左にスワイプ → 作成者のプロフィール。
HD: オン
HD: オフ
HLS: ストリームなし
歴史
オフライン
オフライン - 接続は必要ありません
オフライン · ダウンロードしたビデオ
8
プレイリストIDが無効です。
無効な資格情報です。
ピクチャー・イン・ピクチャー (PiP)
%@ カメラを開けませんでした。
このプロファイルを読み込めませんでした。\n下に引き下げて再試行してください。
Shortiesをロードできませんでした。\n接続を確認してください。
プレイリストを作成できませんでした。
サインイン サーバーにアクセスできませんでした。
ビデオ ストリームを取得できませんでした。 %@
視聴したビデオを含める
視聴したビデオを含めます: %@
挿入図
IOSによって中断されました
サインイン ページにセキュリティ トークンが見つかりません。
カメラを起動できませんでした。
カメラは選択した後でのみオンになります。
「保存済み」リストはすでに空です。
認証リクエストが失敗しました。
再生中のビデオは録画にライブで追加されます (すべてがアプリ内に残ります)。次回の録画に適用されます。
動画を追加できませんでした。
ビデオを準備できませんでした。
ビデオは iPhone の写真ライブラリにコピーされます。calcul'ette ロックによる保護は解除されます。
ビデオが短すぎるか、カメラが中断されました。
ビデオをミュートして開始する
このビデオのファイルが見つかりません。
ファイルは同時にダウンロードされる部分に分割されます (Prism / IDM など)。サーバーが各接続を制限すると高速になります。
ファイルが見つかりません。
低帯域幅モード (設定) では、480p が強制されます。
サーバーが操作を拒否しました。
サーバーはお気に入りを拒否しました。
サーバーは部分ごとのダウンロードを拒否します
自動再生
オフライン再生に失敗しました。 %@
再生に失敗しました
再生に失敗しました。 %@
ビデオの再生
このデバイスにローカルに保存されている%@動画%@%@は削除されます (オンラインのお気に入りは影響を受けません)。
両方
両方のカメラ
両方のカメラ: この iPhone ではサポートされていません
2 つのコードが一致しません。もう一度始めてください。
最高評価
再生および表示オプションはデフォルトに戻ります。パスコードとアカウントはそのまま残ります。
最も閲覧された
ダウンロードは通常どおり続行されます。
ダウンロードしたビデオは、アカウント › オフライン ビデオから接続なしで再生されます。これらはアプリ内に保持され (写真には表示されません)、中立的な名前で暗号化され (AES-256)、ロックで保護されます。スマート ダウンロード: バックグラウンドで続行され、ドロップアウト後またはアプリが閉じられた場合に自動的に再開され、視聴中のビデオが優先されます (優先順位が低く、一度に 1 つだけ、または接続が弱い場合は一時停止されます)。マルチ接続: 高速化するために、各ビデオは一度に複数の部分に分けてダウンロードされます。
無料
無料 · %@ 桁
%@を解放します
RAMとディスクキャッシュを解放します
リンクがコピーされました
このプロファイルでは購読リンクを使用できません。
プレイリストのリンクは利用できません。
リンクの有効期限が切れました (HTTP %@)
リンクの有効期限が切れました。新しいリンクが要求されました
遊ぶ
最初からプレイする
遊んだり映画を撮ったり
オフラインでプレイする
ビデオを再生する
コード長
自由長: %@ 桁から %@ 桁までを選択し、✓ をタップします。アプリを開くときに、「✓」をタップする必要もあります。
起動時にコード画面も非表示にします
IOSアプリスイッチャーに隠す
プレビューを表示または非表示にする
私の録音
私のオフラインビデオ
一時停止
マイクが拒否されました: ビデオは音声なしで録画されます。
最高評価
おすすめサムネイル・無限スクロール
低帯域幅モード
パスコードを変更する
モデル
私のアカウント
パスワード
乗算する
何も変更しない
ナイン
プレイリスト名
いいえ
サインインしていません
このiPhoneではサポートされていません
いいえ、カメラのみです
評価
分。評価: %@
最低評価
新しいリンク
新しいリンク…
今日の新しい
新しい
新しいプレイリスト
オープニング…
設定を開く
電卓で直接開く
詳細を開く
動画ページを開く
ビデオを開く
%@ のプロフィールを開く
IOS VPN設定を開く
動画ページ: %@。
ビデオページは利用できません。
ビデオ ページまたはトークンが利用できません。
デフォルト
設定
シェアする
シェア…
接続がありません
インターネット接続がありません
興味がない
次に自動再生
%@ 動画の場合
ビデオの再生中 (または直前)、🎥 ボタンをタップして、前面、背面、または両方のカメラで撮影します。あなたが尋ねたときだけカメラがオンになります。
アプリ使用中
再生中
「%@」中
関連性
録画中の小さな可動ウィンドウ
アカウントのクイックプレイリスト
最長
最長
プラスかマイナスか
最新の
最も閲覧された
人気のある
あなたのために
パーセント
プライベート
@%@ さんのプロフィール
再生の進行状況がクリアされました。
接続が失われたときにダウンロードしたビデオを提案します
コード画面のみで提供されます
🎥メニューの最初に提供されます。 「フィルム」をタップした場合にのみカメラがオンになります。
アプリを開いたときの保護
事前ダウンロード
事前ダウンロード（バッファ）
サムネイルのプリロード
環境設定がリセットされました。
接続を準備しています…
ダウンロードを準備しています…
準備中…
モバイルデータ通信に関する警告
%@ に公開
品質: %@p
品質: 480p (弱い接続)
品質: 自動
録音品質
Shorties品質
ダウンロード品質
ダウンロード品質
好みのビデオ品質
ビデオを開始すると、オフライン ダウンロードでは再生が優先され、その後自動的に再開されます。
事前にダウンロードしてデバイスに保存するビデオの最大量。大きいほど、低速接続時の中断が少なくなります。
4
リフレッシュセッション
リフレッシュ Shorties
再生中に速度が遅くなる
速度を落としてください
ランク
黒バーの 16:9 クロップ
検索
ビデオ、スター、チャンネルを検索…
提案された検索
最初からやり直す
このダウンロードを再開するには、インターネットに再接続します。
10秒戻る
画面いっぱいに表示
名前の変更
各ビデオを最後の位置から再開します ([やり直し] ボタン)
再開
最初から再開する
中断したところから再開
%@ から再開
アプリを閉じた後に再開します…
自動再開
%@ から再開 · 最初からやり直します
再開中…
4:3 サムネイルの黒帯を除去します
お気に入りから削除
お気に入りから削除されました
保存されたビデオから削除されました
戻る
触覚フィードバック
再度ダウンロードする
もう一度確認してください
コーラルレッド
反応
最近の
もう一度試してください
設定
VPN設定
リセット
設定をリセットする
設定をリセットしますか?
サインイン サーバーからの予期しない応答。
不安定なネットワーク
結果
購読する
単一のカメラに適用されます。両方のカメラの場合: 最大 720p。
コード入力
まず現在のコードを入力します。
%@ 桁のコードを入力してください。自動的に確認されます。
用語を入力するか、「アカウント」に切り替えて、スター、モデル、チャンネルを調べてください。
コードを入力してアプリを開きます。
コードを入力し、「✓」をタップします。
%@ 桁をもう一度入力してください。
コードをもう一度入力し、「✓」をタップします。
保存中…
サインイン
アカウントにサインインする
サインアウト
サインアウトしますか?
アカウントからサインアウトする
購読を解除する
再度サインインしてください
事前にダウンロードされたセグメント (最大 %@)
セブン
サーバー: HTTP %@
サーバーがビジー状態 (HTTP %@)
セッションと Cookie が同期されました。
セッションの有効期限が切れました - [アカウント] タブで再度サインインします。
ダーク（テーマ）
サウンドオフ
マイクの音
マイク音：オン
マイク音：オフ
ビデオ出力は利用できません (%@ カメラ)。
減算
スターとモデル
デバイスの設定に従います
削除
この録音を削除しますか?
ダウンロードの削除
ダウンロードを削除しますか?
保存した動画を削除しますか?
すべての録音を削除する
すべての録音を削除しますか?
すべてのオフラインビデオを削除する
オフラインビデオをすべて削除しますか?
動画のページで、「オフラインでダウンロード」をタップします（長押しして品質を選択します）。 Shorties の場合: 画面の中央を長押し › 「オフラインでダウンロード」。\n\nダウンロードしたビデオは接続なしで再生されます。
システム
タグ: %@
ビデオバッファがクリアされました。
トレンド
今日のトレンド
おとり計算機をテストする
ビデオをタップしてページを開きます。
タップしてオフラインで再生します。左にスワイプして削除します。長押しするとその他のオプションが表示されます。
タップして一時停止します
タップして再開
常時点灯モード
常にダークモード
すべて
すべてのダウンロードは再生中に一時停止され、その後自動的に再開されます。
すべてクリア
すべて一時停止する
すべて再開
すべて削除
すべて
並べ替え: %@
並べ替え順
3
ビデオの残りの部分を事前にダウンロードします - 弱い接続に最適です
このデバイスでは HLS をダウンロードできません。
ダウンロードがキャンセルされました
ダウンロードはすでに進行中です
ダウンロードが中断されました — 再開するにはタップしてください。
ダウンロードが開始されました · アカウント › オフラインビデオ
ダウンロードが開始されました · アカウントで見つけます › オフラインビデオ
ダウンロードが削除されました
再生中のダウンロード
ダウンロード中… %@
ダウンロード
オフラインでダウンロード
オフラインでダウンロード (%@p)
ダウンロード済み · %@
認証 URL が無効です。
サインイン URL が無効です。
お気に入りの URL が無効です。
無効な URL
1 つ
再生中は、優先度が低く、一度に 1 つのダウンロードのみが行われます。
単一接続…
デフォルトでは HD ビデオのみ
(ユーザー名ではなく) アカウントの電子メール アドレスを使用してサインインします。
VPN接続済み
VPN接続済み ✓
VPN がドロップされました
VPNが切断されました
VPN が切断されました · オフラインビデオが利用可能
外部VPN
2要素認証が必要です。
確認する
コードを確認してください
パスコードロック
パスコードロックがオフになりました。
今すぐロックする
プレイリストにタイトルを付けてください。
アカウントにリンクされているメール アドレスを入力してください (ユーザー名ではありません)。
受け取ったコードを入力してください。
メールアドレスとパスワードを入力してください。
「保存済み」リストを空にする
画像キャッシュをクリアする
ビデオバッファをクリアする
ビデオ
動画がプレイリストに追加されました
オリジナルビデオ
大きなビデオ + カメラのサムネイル
ビデオ挿入
オフラインビデオ
ビデオが利用できません
ダウンロードされたビデオ
動画
オリジナルビデオ
プロフィールビデオ
オフラインビデオ
オフライン動画が削除されました。
オフライン ビデオ、録画、サムネイル、キャッシュは、この iPhone のキーチェーンに保持されているキーを使用して暗号化されています (AES-256)。中立的なファイル名: アプリのファイルを参照しても何も読み取ることができません。
ローカルビデオが削除されました。
ビデオ、スター、モデル、チャンネル…
紫
小数点
速度
再生速度
速度とオプション
見る
詳細を見る
元のビデオを見る
プロフィールを見る
元のビデオを表示 (%@)
私のオフラインビデオを見る
保存したビデオがここに表示されます。\nサインインしてアカウントのお気に入りを取り戻します。
ローカルに保存されたビデオとパスコードは保持されます。
ローカルに保存されたビデオは保持されます。
外部 VPN が切断されました。接続は保護されなくなりました。
接続は再び VPN を経由します。
Wi-Fi に接続していません。とにかくダウンロードしますか？
Wi-Fi に接続していません。 720p ビデオの重さは 150 ～ 300 MB になることがよくあります。とにかくダウンロードしますか？
オフラインです
あなたはオフラインです - ダウンロードしたビデオはまだ利用できます。
ビュー
確認中…
起動時にチェックする
高速 Wi-Fi: 優先度の低い 1 つのダウンロードのみ。接続が弱い、携帯電話またはビデオの読み込み中: 一時停止され、再生の最後に再開されます。
ゼロ
後部
残り時間を計算中…
calcul'ette は、外部 VPN (Mullvad、NordVPN、Proton VPN、Surfshark、ExpressVPN、CyberGhost、PIA、IVPN、Windscribe、WireGuard、OpenVPN…) がアクティブであることを確認します。チェックは、ロックを解除する前であっても、アプリが開くとすぐにバックグラウンドで実行されます。ロックを解除した直後にアラートが表示されます。 VPN が接続されている場合はメッセージは表示されません。
チャンネル
すでに
遊んでいる
残り %@ 分
残り %@ 分 %@ 秒
残り %@ 秒
残り %@ 時間 %@
残り1日以上
ビデオ
ビデオ
アプリを開くたびに
注目の
について
後で見る
失敗しました
失敗しました: %@
サインインに失敗しました。
コードの検証に失敗しました。
ダウンロードに失敗しました
ストリームが失敗しました
失敗しました - 再試行してください
書き込みできませんでした (ストレージ スペース?) — タップして再開します。
等しい
エメラルド
ステータス
VPN ステータス
アカウントのステータス
▶︎ オリジナル動画 %@ 件
▶︎ オリジナル動画 1本
🔒 カメラとマイクが自動的にオンになることはありません。🎥「フィルム」をタップしたときのみ (ビデオの前または最中に)。アクティブな間は赤い REC ドットが表示され、ビデオから離れるか、アプリがバックグラウンドに移行するかロックされると、録画は自動的に停止します。ビデオはアプリ内に暗号化されて iCloud の外に保存され、ユーザーの同意なしにインターネット経由で送信されたり、写真に追加されたりすることはありません。
🔒 プライベート: アプリ内にのみ保存され、iOS によって暗号化され、同意なしにインターネット経由で送信されたり、写真に追加されたりすることはなく、ロックによって保護されます。
インターフェース言語
言語
動画のタイトルを翻訳する
ビデオのタイトルはインターネット (Google 翻訳) 経由で翻訳されます。インターフェイスの残りの部分は、接続せずにローカルに変換されます。
言語を変更する
申し込む
言語が適用されました。
フランセ
システム (%@)
インターフェイスはローカルに変換されます (接続は必要ありません)。このオプションがオンになっている場合、インターネット経由で翻訳できるのはビデオ タイトルのみです。
自動
ノーマル
一時停止
プレイリスト
プレイリスト
提案
バージョン
トップへ
Shorties
Shortie
星
"""#,
        "ko": #"""
\niPhone에서 %@ 사용 가능
  회원  
  🏆 수상 경력  
 (지원되지 않음)
 (권장)
 ✓를 눌러 확인하세요.
 · 데이터 감소
 · 기본값
%@ KB/s
%@ MB
%@ MB/s
%@회 조회수
%@조회수 백만 회
%@ MB
%@ MB/s
%@ GB
%@(버퍼)
%@ subscribers
%@ 표시됨
%@ 잠김 · 1×로 돌아가려면 ↓로 스와이프하세요.
%@ 잠김 · 다시 누르기 + 1× 스와이프 ↓
%@ 베타 (%@)
%@자리
%@ 연결
%@ 대기 중
%@ 진행 중
%@ 진행 중(%@)
%@ 일시중지됨
%@ 녹음%@ · %@
%@이(가) 해제됩니다.
%@이(가) 해제됩니다. 이 작업은 취소할 수 없습니다.
%2$@자리 중 %1$@자리 입력됨
%@ 잠김 · 취소하려면 탭하세요
%@ 동영상%@
목록에 있는 %@개의 동영상%@ · 오프라인 동영상은 영향을 받지 않습니다.
연결 없이도 %@동영상%@을 사용할 수 있습니다%@.
%@ 동영상%@ · %@ 사용됨
%@ 동영상
녹화 중에 %@개의 동영상이 순서대로 재생되었습니다. 비디오를 탭하여 해당 페이지를 엽니다.
조회수 %@회
%@ · %@ — 계정 › 내 녹음
%@ · 시간 초과됨
%@ · 잠그려면 ↓로 스와이프하세요.
%@ · %@초 후에 재시도 중
%@ · 일시중지하려면 탭하세요.
%@ 항목%@ · %@이(가) 해제됩니다.
%@ — 재개하려면 탭하세요.
%@ — %@회 시도 후 실패했습니다. 다시 시작하려면 탭하세요.
%@p · 품질을 선택하려면 길게 누르세요.
1(꺼짐)
1GB(최대)
카메라 1대
100% 네이티브 iOS · 0 WebView
100 MB
1× · 정상 속도
250 MB
2× 잠김 · 다시 누르기 + 1× 스와이프 ↓
2× · ↓로 스와이프하여 잠그기
480p(데이터 세이버)
500 MB
720p: 품질과 공간 간의 적절한 균형(10분 동안 150~300MB).
구독
%@을(를) 구독했습니다
구독 ✓
구독자
홈
액세스가 거부되었습니다.
카메라 액세스가 거부되었습니다. 설정 › calcul'ette › 카메라에서 허용하세요.
소리 켜기 또는 끄기
추가
계정 이메일 주소
미리보기 표시
비밀번호 표시 또는 숨기기
추가할 수 없습니다.
서버가 추가를 거부했습니다.
현재 영상의 사진을 최종 녹화물에 추가합니다.
즐겨찾기에 추가
재생목록에 추가
즐겨찾기에 추가됨
저장된 동영상에 추가됨
“%@”에 추가됨
'나중에 보기'에 추가됨
VPN 연결이 끊어진 경우 잠금 해제 후 경고
VPN이 중단되면 경고
취소
다운로드 취소
미리보기: 표시됨
미리보기: 숨김
카메라 미리보기. 확대하려면 탭하고 이동하려면 드래그하세요.
외관
1분 후
5분 후
중단, 오류 또는 앱 종료 후 다운로드가 중지된 위치에서 다시 시작됩니다.
후면
녹음 중지
카메라 녹화 중지
영상이 끝나면 멈춰주세요
파일을 조립할 수 없습니다.
팁: 비디오의 왼쪽 또는 오른쪽을 2×로 누른 다음 아래로 스와이프하여 잠급니다.
최소 %@자리입니다.
지금은 Shorties을(를) 사용할 수 없습니다.
활성 VPN 없음
외부 VPN이 활성화되어 있지 않습니다(Mullvad, NordVPN, Proton…). 연결이 보호되지 않습니다.
귀하의 계정에서 구독을 찾을 수 없습니다.
이 섹션에는 아무것도 없습니다.
녹음 없음
녹음이 없습니다.
스트림을 찾을 수 없습니다.
프로필을 찾을 수 없습니다.
동영상 검색결과가 없습니다. 연결을 확인하거나 다른 용어를 사용해 보세요.
VPN 터널이 감지되지 않았습니다. 다시 확인하려면 탭하세요.
인터넷에 연결되어 있지 않습니다. 비디오를 다운로드하여 오프라인으로 시청하세요.
데이터가 수신되지 않았습니다.
지금은 제안사항을 찾을 수 없습니다.
현재 사용 가능한 트렌드가 없습니다.
동영상 없음
이 재생목록에는 동영상이 없습니다.
오프라인 동영상 없음
오프라인 동영상이 없습니다.
최근 재생한 동영상이 없습니다.\n동영상은 재생을 시작할 때만 기록에 추가됩니다.
언급된 동영상 없음
이 녹화에 대해 언급된 동영상이 없습니다.
이 프로필에 대한 동영상을 찾을 수 없습니다.
또한 이 동영상에는 · %@ 계정%@이 포함되어 있습니다.
자동(720p 권장)
자동(연결 기준)
Face ID / Touch ID 허용
설정 › calcul'ette › 사진에서 사진 추가를 허용합니다.
1분 앞으로
10초 앞으로
전면
'오프라인 상태입니다' 배너
빨간색 막대, '재개' 및 '계속 시청'
iOS 블루
이 프로필에 대한 구독 버튼 또는 토큰을 찾을 수 없습니다.
🎥 플레이어의 버튼
이미지 캐시가 삭제되었습니다.
남은 시간을 계산하는 중…
카메라
%@ 카메라를 사용할 수 없습니다.
%@ 카메라를 찾을 수 없습니다.
후면 카메라
전면 카메라
기본 카메라
재생 중 카메라
카테고리
카테고리: %@
카테고리: %@
이 회원은 비공개 회원이며 구독을 허용하지 않습니다.
셀룰러
이 녹화는 신원 확인된 영상 없이 이루어졌습니다.
이 아이폰은 현재 두 카메라로 촬영할 수 없습니다.
테마 변경
각 MP4 비디오는 병렬로 다운로드되는 조각으로 분할됩니다. 서버가 거부하면 앱은 자체적으로 하나의 연결로 다시 전환하고 서버가 포화되면 연결 수를 낮춥니다. 다음 다운로드에 적용됩니다.
재생목록 로드 중…
재생목록 로드 중…
제안 로드 중…
트렌드 로드 중…
전체 프로필 로드 중…
로드 중…
채널
숫자 %@
파일 암호화
코드를 선택하세요
5개
빛(테마)
코드: · %@
현재 코드
비밀번호
인증코드
코드가 잘못되었습니다. 다시 시도해 보세요.
코드가 잘못되었습니다.
셀카처럼
계정
로그인된 계정: %@\n로컬에 저장된 비디오는 보관됩니다.
계정이 로그아웃되었습니다.
계정
개인정보 보호
코드를 확인하세요
잠금을 해제하려면 현재 코드를 확인하세요.
즐겨찾기, 재생 목록, 구독 및 기록을 다시 얻으려면 계정 이메일과 비밀번호로 로그인하세요.
이 섹션에 액세스하려면 로그인하세요.
%@을(를) 구독하려면 계정 탭에서 귀하의 계정에 로그인하세요.
%@을(를) 구독하려면 계정에 로그인하세요.
연결됨
로그인되었습니다.
연결됨 · %@
로그인
로그인 중…
%@ 카메라에 연결할 수 없습니다.
연결할 수 없습니다.\n네트워크를 확인하고 다시 시도하세요.
연결이 느려지고 다운로드가 계속됩니다…
연결 끊김
로그인이 필요합니다
비디오당 연결
귀하의 비밀번호와 계정을 유지합니다
계속
계속 시청
복사
링크 복사
악센트 색상
플레이어가 열릴 때 기본적으로 소리를 음소거합니다.
크리에이터
만들 수 없습니다.
만들기(비공개)
만들기(공개)
비공개 재생목록을 만들고 이 동영상을 추가하세요.
알겠습니다. 간략하게 보여드리겠습니다.
이 동영상의 내용 · %@ 계정%@
최종 동영상: %@
온라인으로 돌아오다
Wi-Fi 없이 다운로드하기 전에 확인을 요청합니다.
2개
오프라인으로 이용 가능
오프라인 사용 가능 ✓
오프라인으로 이용 가능
오프라인으로 사용 가능 · VPN 없음
나누기
데이터 %@
모바일 데이터
기간 %@
최소 지속 시간: %@분
최소 기간
시작
%@에 시작
영상을 해독합니다.
두 카메라의 암호를 해독합니다.
두 카메라의 암호를 해독하고 결합합니다.
디코딩: %@
연결이 끊김
계정 › 오프라인 동영상에서 이미 사용 가능
이미 오프라인에서 사용 가능
방해를 피하기 위해 480p로 시작합니다.
플레이어가 열리자마자 비디오를 시작합니다
%@ 구독 취소됨
끄기
끄기: "영화"가 메뉴에 유지됩니다(가운데를 누르세요).
Face ID 또는 Touch ID로 잠금 해제
앱 잠금 해제
재생 진행 상황 삭제
항목 지우기
마지막 숫자 삭제
거울효과(전면카메라)
대기 중
대기 중(재생 진행 중)
네트워크 대기 중 - 자동으로 재개됩니다.
네트워크를 기다리는 중…
진행 중
대기 중
재생 중 일시 중지됨 - 자동으로 다시 시작됩니다.
일시중지됨 · %@
%@ 녹음
녹음 진행 중, %@
녹음이 저장되지 않았습니다.
녹음이 저장되었습니다
녹음이 삭제되었습니다.
저장
사진에 저장
포토에 저장하시겠습니까?
소리 녹음(마이크)
포토에 저장됨
%@(으)로 전송된 6자리 코드를 입력하세요.
오류
HTTP 오류 %@
스트림 읽기 오류
네트워크 오류(%@)
촬영할 저장 공간이 부족합니다(500MB 미만의 여유 공간).
저장 공간이 부족합니다. 여유 공간을 확보한 후 다시 시작하려면 탭하세요.
코드가 필요합니다
내보낼 수 없습니다.
이전 표현
즐겨찾기
즐겨찾기를 추가할 수 없습니다: %@
즐겨찾기 ✓
즐겨찾기
닫기
세부정보
읽을 수 없는 암호화된 파일
파일을 찾을 수 없습니다. 다시 다운로드하려면 탭하세요.
다운로드한 파일을 찾을 수 없습니다
유선
영화: %@
이 iPhone(iPhone XS/XR 이상)에서는 두 카메라를 동시에 사용하여 촬영하는 기능이 지원되지 않습니다.
재생 중인 영화
재생 중 필름 — 카메라는 지금만 켜집니다.
필터
앱을 종료하면 화면이 흐려집니다.
그리드 스크롤을 더 부드럽게 만듭니다.
비디오 스트림을 사용할 수 없습니다.
모든 사람에게 이 속도를 유지하세요. Shorties
제스처(플레이어 및 Shorties): 동영상의 한쪽 면을 잡습니다 → 2×. 놓지 않은 채 아래로 스와이프 → 2× 잠김. 잠긴 후에 다시 눌러도 아무 것도 변경되지 않습니다. 다시 길게 누른 다음 아래로 스와이프 → 다시 1×로 돌아갑니다. 중앙 → 속도 메뉴를 누르세요. 플레이어: 왼쪽/오른쪽 두 번 탭 → −10 s / +10 s(합산), 중앙을 두 번 탭 → 화면 채우기. Shorties: 왼쪽으로 스와이프 → 작성자 프로필.
HD: 켜짐
HD: 꺼짐
HLS: 스트림 없음
역사
오프라인
오프라인 · 연결 필요 없음
오프라인 · 다운로드한 동영상
여덟
재생목록 ID가 잘못되었습니다.
자격 증명이 잘못되었습니다.
PiP(화면 속 화면)
%@ 카메라를 열 수 없습니다.
이 프로필을 로드할 수 없습니다.\n아래로 당겨 다시 시도해 보세요.
Shorties을(를) 로드할 수 없습니다.\n연결을 확인하세요.
재생목록을 만들 수 없습니다.
로그인 서버에 연결할 수 없습니다.
비디오 스트림을 가져올 수 없습니다. %@
시청한 동영상 포함
시청한 동영상 포함: %@
삽입
IOS에 의해 중단됨
로그인 페이지에서 보안 토큰을 찾을 수 없습니다.
카메라를 시작할 수 없습니다.
선택한 후에만 카메라가 켜집니다.
"저장됨" 목록이 이미 비어 있습니다.
인증 요청에 실패했습니다.
재생 중인 비디오는 녹화물에 실시간으로 추가됩니다(모든 내용은 앱에 유지됩니다). 다음 녹화에 적용됩니다.
동영상을 추가할 수 없습니다.
영상을 준비하지 못했습니다.
비디오는 iPhone의 사진 라이브러리에 복사되며 더 이상 calcul'ette 잠금으로 보호되지 않습니다.
영상이 너무 짧거나 카메라가 중단되었습니다.
음소거된 동영상 시작
이 동영상의 파일을 찾을 수 없습니다.
파일은 동시에 다운로드된 조각으로 분할됩니다(예: Prism/IDM). 서버가 각 연결을 제한하면 더 빨라집니다.
파일을 찾을 수 없습니다.
낮은 대역폭 모드(설정)는 480p를 강제합니다.
서버가 작업을 거부했습니다.
서버가 즐겨찾기를 거부했습니다.
서버가 개별 다운로드를 거부합니다.
자동재생
오프라인 재생에 실패했습니다. %@
재생 실패
재생에 실패했습니다. %@
비디오 재생
이 기기에 로컬로 저장된 %@동영상%@은%@ 삭제됩니다(온라인 즐겨찾기는 영향을 받지 않습니다).
둘 다
두 카메라 모두
두 카메라 모두: 이 iPhone에서는 지원되지 않습니다.
두 코드가 일치하지 않습니다. 다시 시작하세요.
최고 평점
재생 및 디스플레이 옵션이 기본값으로 돌아갑니다. 귀하의 비밀번호와 계정은 그대로 유지됩니다.
가장 많이 본
다운로드는 정상적으로 계속됩니다.
다운로드한 동영상은 계정 › 오프라인 동영상에 연결하지 않고도 재생됩니다. 앱에 남아 있고(사진에 표시되지 않음) 중립 이름으로 암호화되어(AES-256) 잠금 장치로 보호됩니다. 스마트 다운로드: 백그라운드에서 계속되고, 앱이 종료되거나 앱이 닫힌 경우 자동으로 다시 시작되며, 시청 중인 비디오에 우선 순위를 부여합니다(낮은 우선 순위에서는 한 번에 하나만, 연결이 약한 경우 일시 중지됨). 다중 연결: 각 비디오는 더 빠르게 진행하기 위해 한 번에 여러 조각으로 다운로드됩니다.
무료
무료 · %@ 자리
%@ 해제
RAM 및 디스크 캐시를 확보합니다.
링크가 복사되었습니다
이 프로필에는 구독 링크를 사용할 수 없습니다.
재생목록 링크를 사용할 수 없습니다.
링크가 만료되었습니다(HTTP %@).
링크가 만료되었습니다. 새 링크가 요청되었습니다.
플레이
처음부터 플레이하세요
연극과 영화
오프라인으로 플레이
비디오 재생
코드 길이
무료 길이: %@부터 %@자리까지, 그런 다음 ✓를 탭하세요. 앱을 열 때 ✓도 탭해야 합니다.
실행 시 코드 화면도 숨깁니다.
IOS 앱 전환기에서 숨기기
미리보기 숨기기 또는 표시
내 녹음
내 오프라인 동영상
일시중지
마이크 거부됨: 동영상이 소리 없이 녹화됩니다.
최고 평점
추천 썸네일 · 무한 스크롤
낮은 대역폭 모드
비밀번호 변경
모델
내 계정
비밀번호
곱하기
아무것도 바꾸지 마세요
나인
재생목록 이름
아니요
로그인되지 않음
이 iPhone에서는 지원되지 않습니다.
아니요, 카메라만 해당됩니다.
등급
최소 평가: %@
최소 등급
새 링크
새로운 링크…
오늘의 새로운
새로운
새 재생목록
여는 중…
설정 열기
계산기에서 직접 열기
세부정보 열기
비디오 페이지 열기
영상을 열어보세요
%@의 프로필 열기
IOS VPN 설정 열기
비디오 페이지: %@.
비디오 페이지를 사용할 수 없습니다.
비디오 페이지 또는 토큰을 사용할 수 없습니다.
기본값
설정
공유
공유…
연결되지 않음
인터넷에 연결되어 있지 않음
관심 없음
다음 자동 재생
%@ 동영상의 경우
동영상 재생 중(또는 직전)에 🎥 버튼을 탭하면 전면, 후면 또는 두 카메라 모두로 촬영할 수 있습니다. 카메라는 사용자가 요청할 때만 켜집니다.
앱을 사용하는 동안
재생 중
“%@” 동안
관련성
녹음하는 동안 움직일 수 있는 작은 창
계정 빠른 재생목록
가장 긴
가장 긴
플러스 또는 마이너스
최신
가장 많이 본
인기
당신을 위해
퍼센트
비공개
@%@의 프로필
재생 진행 상황이 지워졌습니다.
연결이 끊어지면 다운로드한 동영상을 제안합니다.
코드 화면에서만 제공
🎥 메뉴에서 먼저 제공됩니다. 카메라는 "영화"를 탭할 때만 켜집니다.
앱 열기 보호
사전 다운로드
사전 다운로드(버퍼)
썸네일 사전 로드
환경설정이 재설정되었습니다.
연결 준비 중…
다운로드 준비 중…
준비 중…
모바일 데이터에 대해 경고
%@에 게시됨
품질: %@p
품질: 480p(연결이 약함)
품질: 자동
녹음 품질
Shorties 품질
다운로드 품질
다운로드 품질
선호하는 비디오 품질
비디오를 시작하면 오프라인 다운로드가 재생에 우선순위를 부여한 후 자동으로 다시 시작됩니다.
미리 다운로드하여 기기에 보관할 수 있는 최대 동영상 양입니다. 크기가 클수록 느린 연결로 인한 중단이 줄어듭니다.
4개
세션 새로 고침
새로고침 Shorties
재생 중 속도가 느려짐
천천히
순위
16:9 검정 막대 자르기
검색
동영상, 스타, 채널 검색…
추천 검색어
처음부터 다시 시작하세요
다운로드를 재개하려면 인터넷에 다시 연결하세요.
10초 뒤로
화면을 가득 채우세요
이름 바꾸기
마지막 위치에서 각 비디오를 다시 시작합니다(다시 시작 버튼).
이력서
처음부터 다시 시작
중단한 부분부터 다시 시작
%@에 재개
앱 종료 후 재개 중…
자동 이력서
%@에 재개 · 다시 시작
재개 중…
4:3 축소판에서 검은색 막대를 제거합니다.
즐겨찾기에서 제거
즐겨찾기에서 삭제됨
저장된 동영상에서 삭제되었습니다.
돌아가기
햅틱 피드백
다시 다운로드
다시 확인하세요
산호빛 레드
반응
최근
다시 시도하세요
설정
VPN 설정
재설정
환경설정 재설정
환경설정을 재설정하시겠습니까?
로그인 서버에서 예기치 않은 응답이 발생했습니다.
불안정한 네트워크
결과
구독
단일 카메라에 적용됩니다. 두 카메라 모두 사용 시: 최대 720p.
코드 입력
먼저 현재 코드를 입력하세요.
%@자리 코드를 입력하세요. 자동으로 확인됩니다.
스타, 모델, 채널을 탐색하려면 용어를 입력하거나 '계정'으로 전환하세요.
코드를 입력하여 앱을 엽니다.
코드를 입력한 후 ✓를 탭하세요.
%@자리 숫자를 다시 입력하세요.
코드를 다시 입력한 후 ✓를 탭하세요.
저장 중…
로그인
계정에 로그인
로그아웃
로그아웃하시겠습니까?
계정에서 로그아웃
구독 취소
다시 로그인
사전 다운로드된 세그먼트(최대 %@개)
세븐
서버: HTTP %@
서버 사용 중(HTTP %@)
세션과 쿠키가 동기화되었습니다.
세션이 만료되었습니다. 계정 탭에서 다시 로그인하세요.
어두운(테마)
소리 끄기
마이크 소리
마이크 소리: 켜짐
마이크 소리: 꺼짐
비디오 출력을 사용할 수 없습니다(%@ 카메라).
빼기
스타와 모델
장치 설정을 따릅니다.
삭제
이 녹음을 삭제하시겠습니까?
다운로드 삭제
다운로드를 삭제하시겠습니까?
저장된 동영상을 삭제하시겠습니까?
모든 녹음 삭제
모든 녹음을 삭제하시겠습니까?
모든 오프라인 동영상 삭제
오프라인 동영상을 모두 삭제하시겠습니까?
동영상 페이지에서 '오프라인 다운로드'를 탭하세요(품질을 선택하려면 길게 누르세요). Shorties에서: 화면 중앙을 길게 누르세요. › "오프라인 다운로드".\n\n다운로드한 동영상은 연결 없이 재생됩니다.
시스템
태그: %@
비디오 버퍼가 지워졌습니다.
인기 급상승
오늘날의 트렌드
미끼 계산기 테스트
비디오를 탭하여 해당 페이지를 엽니다.
오프라인으로 재생하려면 탭하세요. 삭제하려면 왼쪽으로 스와이프하세요. 더 많은 옵션을 보려면 길게 누르세요.
일시중지하려면 탭하세요.
재개하려면 탭하세요.
항상 밝은 모드
항상 어두운 모드
모두
재생 중에는 모든 다운로드가 일시 중지된 후 자동으로 다시 시작됩니다.
모두 지우기
모두 일시중지
모두 재개
모두 삭제
모두
정렬: %@
정렬 기준
세
나머지 비디오를 미리 다운로드합니다. 연결이 약한 경우에 적합합니다.
이 기기에서는 HLS 다운로드가 불가능합니다.
다운로드가 취소되었습니다.
이미 다운로드가 진행 중입니다.
다운로드가 중단되었습니다. 다시 시작하려면 탭하세요.
다운로드 시작됨 · 계정 › 오프라인 동영상
다운로드 시작됨 · 계정에서 찾으세요 › 오프라인 동영상
다운로드가 삭제되었습니다.
재생 중 다운로드
다운로드 중… %@
다운로드
오프라인으로 다운로드
오프라인으로 다운로드(%@p)
다운로드됨 · %@
인증 URL이 잘못되었습니다.
로그인 URL이 잘못되었습니다.
즐겨찾기 URL이 잘못되었습니다.
잘못된 URL
하나
재생 중에는 낮은 우선순위로 한 번에 하나만 다운로드할 수 있습니다.
단일 연결…
기본적으로 HD 비디오만
로그인하려면 계정 이메일 주소(사용자 이름 아님)를 사용하세요.
VPN 연결됨
VPN 연결됨 ✓
VPN이 끊어졌습니다.
VPN 연결이 끊어졌습니다.
VPN 연결 끊김 · 오프라인 동영상 사용 가능
외부 VPN
2단계 검증이 필요합니다.
확인
코드를 확인하세요
비밀번호 잠금
비밀번호 잠금이 꺼졌습니다.
지금 잠그세요
재생목록에 제목을 지정하세요.
귀하의 계정에 연결된 이메일 주소(사용자 이름 아님)를 입력하세요.
받은 코드를 입력하세요.
이메일 주소와 비밀번호를 입력해주세요.
"저장된" 목록 비우기
이미지 캐시 지우기
비디오 버퍼 지우기
비디오
재생목록에 동영상이 추가되었습니다.
원본 영상
대형 비디오 + 카메라 썸네일
비디오 삽입
오프라인 비디오
영상을 볼 수 없습니다
동영상이 다운로드됨
비디오
원본 동영상
프로필 동영상
오프라인 동영상
오프라인 동영상이 삭제되었습니다.
오프라인 비디오, 녹화물, 썸네일 및 캐시는 이 iPhone의 키체인에 보관된 키로 암호화됩니다(AES-256). 중립 파일 이름: 앱의 파일을 찾아보면 아무것도 읽을 수 없습니다.
로컬 동영상이 삭제되었습니다.
동영상, 스타, 모델, 채널…
보라색
소수점
속도
재생 속도
속도 및 옵션
보기
세부정보 보기
원본 영상 보기
프로필 보기
원본 동영상 보기(%@)
내 오프라인 동영상 보기
저장된 동영상이 여기에 표시됩니다.\n계정 즐겨찾기를 다시 받으려면 로그인하세요.
로컬에 저장된 동영상과 비밀번호는 그대로 유지됩니다.
로컬에 저장된 비디오는 보관됩니다.
외부 VPN 연결이 방금 끊어졌습니다. 귀하의 연결은 더 이상 보호되지 않습니다.
연결이 VPN을 다시 통과합니다.
Wi-Fi를 사용할 수 없습니다. 그래도 다운로드하시겠습니까?
Wi-Fi를 사용할 수 없습니다. 720p 비디오의 무게는 대개 150~300MB입니다. 그래도 다운로드하시겠습니까?
오프라인 상태입니다
오프라인 상태입니다. 다운로드한 동영상을 계속 볼 수 있습니다.
조회수
확인 중…
출시 시 확인
고속 Wi-Fi: 낮은 우선순위에서는 한 번만 다운로드됩니다. 약한 연결, 셀룰러 또는 비디오 로드 중: 일시 중지되고 재생이 끝나면 다시 시작됩니다.
제로
후방
남은 시간 계산 중…
calcul'ette은 외부 VPN(Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN…)이 활성화되어 있는지 확인합니다. 잠금 해제 전이라도 앱이 열리자마자 백그라운드에서 확인이 실행됩니다. 잠금 해제 직후에 경고가 나타납니다. VPN이 연결되어 있으면 메시지가 표시되지 않습니다.
채널
이미
연주하다
%@분 남음
%@분 %@초 남음
%@초 남음
%@시간 %@ 남음
하루 이상 남았습니다
비디오
비디오
앱이 열릴 때마다
추천
소개
나중에 시청하기
실패
실패: %@
로그인에 실패했습니다.
코드 확인에 실패했습니다.
다운로드 실패
스트리밍 실패
실패 — 다시 시도
쓸 수 없습니다(저장 공간?). 다시 시작하려면 탭하세요.
같음
에메랄드
상태
VPN 상태
계정 상태
▶︎ 원본 동영상 %@개
▶︎ 원본 영상 1개
🔒 카메라와 마이크는 절대로 자동으로 켜지지 않습니다. 🎥 "영화"(동영상 재생 전 또는 도중)를 탭할 때만 켜집니다. 빨간색 REC 점이 활성화된 동안 계속 표시되며, 동영상에서 나가거나 앱이 백그라운드로 전환되거나 잠기면 녹화가 자동으로 중지됩니다. 비디오는 암호화되어 iCloud 외부에 보관되며, 귀하의 동의 없이는 절대 인터넷을 통해 전송되거나 사진에 추가되지 않습니다.
🔒 비공개: 앱에만 저장되고 iOS로 암호화되며 동의 없이는 인터넷을 통해 전송되거나 사진에 추가되지 않으며 잠금으로 보호됩니다.
인터페이스 언어
언어
동영상 제목 번역
동영상 제목은 인터넷(Google 번역)을 통해 번역됩니다. 인터페이스의 나머지 부분은 연결 없이 로컬로 변환됩니다.
언어 변경
적용
언어가 적용되었습니다.
프랑세즈
시스템(%@)
인터페이스는 로컬로 변환됩니다(연결이 필요하지 않음). 옵션이 켜져 있으면 비디오 타이틀만 인터넷을 통해 번역될 수 있습니다.
자동
보통
일시중지
재생목록
재생목록
제안
버전
탑
Shorties
Shortie
별
"""#
    ]
}
