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

    static let storageKey = "app_language_v44"

    static var stored: AppLanguage {
        get { AppLanguage(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .system }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: storageKey) }
    }

    /// Langue réellement utilisée (« Système » → français si l'iPhone est en français, sinon anglais).
    var resolved: AppLanguage {
        guard self == .system else { return self }
        let first = Locale.preferredLanguages.first?.lowercased() ?? "fr"
        return first.hasPrefix("fr") ? .french : .english
    }

    /// Nom affiché (toujours dans sa propre langue, comme dans Réglages iOS).
    var nativeName: String {
        switch self {
        case .system: return "Système"
        case .french: return "Français"
        case .english: return "English"
        }
    }

    var code: String { resolved == .french ? "fr" : "en" }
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
        guard language == .english else { return }
        for line in LocalizationTables.english.split(separator: "\n", omittingEmptySubsequences: true) {
            let parts = line.split(separator: "\t", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2 else { continue }
            let key = Self.unescape(String(parts[0]))
            let value = Self.unescape(String(parts[1]))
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
            var out = ""
            var idx = 0
            let pieces = t.output.components(separatedBy: "%@")
            for (i, p) in pieces.enumerated() {
                out += p
                if i < pieces.count - 1 {
                    out += idx < values.count ? values[idx] : ""
                    idx += 1
                }
            }
            return out
        }
        return nil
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
    static let english = #"""
\n%@ disponibles sur l'iPhone	\n%@ available on the iPhone
  Membre  	  Member  
  🏆 Primé  	  🏆 Award-winning  
 (non pris en charge)	 (not supported)
 (recommandé)	 (recommended)
 Touchez ✓ pour valider.	 Tap ✓ to confirm.
 · données réduites	 · reduced data
 · par défaut	 · default
%@ Ko/s	%@ KB/s
%@ Mo	%@ MB
%@ Mo/s	%@ MB/s
%@ k vues	%@k views
%@ M vues	%@M views
%@ Mo	%@ MB
%@ Mo/s	%@ MB/s
%@ Go	%@ GB
%@ (tampon)	%@ (buffer)
%@ abonnés	%@ subscribers
%@ affichées	%@ shown
%@ bloqué · glisse ↓ pour revenir à 1×	%@ locked · swipe ↓ to return to 1×
%@ bloqué · rappuie + glisse ↓ pour 1×	%@ locked · press again + swipe ↓ for 1×
%@ bêta (%@)	%@ beta (%@)
%@ chiffres	%@ digits
%@ connexions	%@ connections
%@ en attente	%@ waiting
%@ en cours	%@ in progress
%@ en cours (%@)	%@ in progress (%@)
%@ en pause	%@ paused
%@ enregistrement%@ · %@	%@ recording%@ · %@
%@ seront libérés.	%@ will be freed.
%@ seront libérés. Action définitive.	%@ will be freed. This cannot be undone.
%@ sur %@ chiffres saisis	%@ of %@ digits entered
%@ verrouillé · toucher pour annuler	%@ locked · tap to cancel
%@ vidéo%@	%@ video%@
%@ vidéo%@ dans la liste · ne touche pas aux vidéos hors ligne	%@ video%@ in the list · offline videos are not affected
%@ vidéo%@ disponible%@ sans connexion.	%@ video%@ available%@ without a connection.
%@ vidéo%@ · %@ utilisés	%@ video%@ · %@ used
%@ vidéos	%@ videos
%@ vidéos lues pendant l'enregistrement, dans l'ordre. Touchez une vidéo pour ouvrir sa fiche.	%@ videos played during the recording, in order. Tap a video to open its page.
%@ vues	%@ views
%@ · %@ — Compte › Mes enregistrements	%@ · %@ — Account › My recordings
%@ · délai dépassé	%@ · timed out
%@ · glisser ↓ pour verrouiller	%@ · swipe ↓ to lock
%@ · nouvel essai dans %@ s	%@ · retrying in %@ s
%@ · touchez pour mettre en pause	%@ · tap to pause
%@ élément%@ · %@ seront libérés.	%@ item%@ · %@ will be freed.
%@ — touchez pour reprendre.	%@ — tap to resume.
%@ — échec après %@ essais, touchez pour reprendre.	%@ — failed after %@ attempts, tap to resume.
%@p · maintenir pour choisir la qualité	%@p · hold to choose the quality
1 (désactivé)	1 (off)
1 Go (max)	1 GB (max)
1 caméra	1 camera
100 % native iOS · 0 WebView	100% native iOS · 0 WebView
100 Mo	100 MB
1× · vitesse normale	1× · normal speed
250 Mo	250 MB
2× bloqué · rappuie + glisse ↓ pour 1×	2× locked · press again + swipe ↓ for 1×
2× · glisse ↓ pour bloquer	2× · swipe ↓ to lock
480p (Économie)	480p (Data saver)
500 Mo	500 MB
720p : bon compromis entre qualité et place (≈ 150–300 Mo pour 10 min).	720p: a good balance between quality and space (≈ 150–300 MB for 10 min).
Abonnements	Subscriptions
Abonné à %@	Subscribed to %@
Abonné ✓	Subscribed ✓
Abonnés	Subscribers
Accueil	Home
Accès refusé	Access denied
Accès à la caméra refusé. Autorisez-le dans Réglages › calcul'ette › Appareil photo.	Camera access denied. Allow it in Settings › calcul'ette › Camera.
Activer ou couper le son	Turn sound on or off
Additionner	Add
Adresse e-mail du compte	Account email address
Afficher l'aperçu	Show preview
Afficher ou masquer le mot de passe	Show or hide the password
Ajout impossible	Couldn't add
Ajout refusé par le serveur.	The server refused to add it.
Ajoute l'image de la vidéo en cours dans l'enregistrement final.	Adds the picture of the current video to the final recording.
Ajouter aux favoris	Add to favorites
Ajouter à une playlist	Add to a playlist
Ajouté aux favoris	Added to favorites
Ajouté aux vidéos enregistrées	Added to saved videos
Ajouté à « %@ »	Added to “%@”
Ajouté à « À regarder plus tard »	Added to “Watch later”
Alerte après le déverrouillage si le VPN est déconnecté	Alert after unlocking if the VPN is disconnected
Alerter si le VPN se coupe	Alert if the VPN drops
Annuler	Cancel
Annuler le téléchargement	Cancel download
Aperçu : affiché	Preview: shown
Aperçu : masqué	Preview: hidden
Aperçu de la caméra. Toucher pour agrandir, glisser pour déplacer.	Camera preview. Tap to enlarge, drag to move.
Apparence	Appearance
Après 1 minute	After 1 minute
Après 5 minutes	After 5 minutes
Après une coupure, une erreur ou la fermeture de l'app, le téléchargement reprend là où il s'est arrêté.	After a drop-out, an error or closing the app, the download resumes where it stopped.
Arrière	Back
Arrêter l'enregistrement	Stop recording
Arrêter l'enregistrement caméra	Stop camera recording
Arrêter à la fin de la vidéo	Stop at the end of the video
Assemblage impossible	Couldn't assemble the file
Astuce : maintenez le côté gauche ou droit de la vidéo pour passer en 2×, puis glissez vers le bas pour verrouiller.	Tip: hold the left or right side of the video for 2×, then swipe down to lock it.
Au moins %@ chiffres.	At least %@ digits.
Aucun Shortie disponible pour le moment.	No Shorties available right now.
Aucun VPN actif	No active VPN
Aucun VPN externe actif (Mullvad, NordVPN, Proton…). Votre connexion n'est pas protégée.	No external VPN active (Mullvad, NordVPN, Proton…). Your connection is not protected.
Aucun abonnement trouvé sur votre compte.	No subscriptions found on your account.
Aucun contenu dans cette section.	Nothing in this section.
Aucun enregistrement	No recordings
Aucun enregistrement.	No recordings.
Aucun flux trouvé	No stream found
Aucun profil trouvé.	No profile found.
Aucun résultat vidéo. Vérifiez la connexion ou changez de terme.	No video results. Check your connection or try another term.
Aucun tunnel VPN détecté · touchez pour revérifier	No VPN tunnel detected · tap to check again
Aucune connexion internet. Téléchargez des vidéos pour les regarder hors ligne.	No internet connection. Download videos to watch them offline.
Aucune donnée reçue	No data received
Aucune suggestion trouvée pour le moment.	No suggestions found right now.
Aucune tendance disponible pour le moment.	No trends available right now.
Aucune vidéo	No videos
Aucune vidéo dans cette playlist.	No videos in this playlist.
Aucune vidéo hors ligne	No offline videos
Aucune vidéo hors ligne.	No offline videos.
Aucune vidéo lancée récemment.\nUne vidéo n'est ajoutée à l'historique que lorsque vous lancez sa lecture.	No recently played videos.\nA video is added to the history only when you start playing it.
Aucune vidéo notée	No videos noted
Aucune vidéo notée pour cet enregistrement	No videos noted for this recording
Aucune vidéo trouvée pour ce profil.	No videos found for this profile.
Aussi dans cette vidéo · %@ compte%@	Also in this video · %@ account%@
Auto (720p recommandé)	Auto (720p recommended)
Automatique (selon la connexion)	Automatic (based on the connection)
Autoriser Face ID / Touch ID	Allow Face ID / Touch ID
Autorisez l'ajout de photos dans Réglages › calcul'ette › Photos.	Allow adding photos in Settings › calcul'ette › Photos.
Avancer de 1 min	Forward 1 min
Avancer de 10 s	Forward 10 s
Avant	Front
Bandeau « Vous êtes hors ligne »	“You're offline” banner
Barres rouges, « Reprendre » et « Continuer à regarder »	Red bars, “Resume” and “Continue watching”
Bleu iOS	iOS Blue
Bouton ou jeton d'abonnement introuvable pour ce profil.	Subscribe button or token not found for this profile.
Bouton 🎥 dans le lecteur	🎥 button in the player
Cache d'images vidé.	Image cache cleared.
Calcul du temps restant…	Calculating time remaining…
Caméra	Camera
Caméra %@ indisponible.	%@ camera unavailable.
Caméra %@ introuvable.	%@ camera not found.
Caméra arrière	Back camera
Caméra avant	Front camera
Caméra par défaut	Default camera
Caméra pendant la lecture	Camera during playback
Catégorie	Category
Catégorie : %@	Category: %@
Catégories : %@	Categories: %@
Ce membre est privé et n'accepte pas d'abonnements.	This member is private and doesn't accept subscriptions.
Cellulaire	Cellular
Cet enregistrement a été fait sans vidéo identifiée.	This recording was made without an identified video.
Cet iPhone ne peut pas filmer avec les deux caméras en ce moment.	This iPhone can't film with both cameras right now.
Changer de thème	Change theme
Chaque vidéo MP4 est découpée en morceaux téléchargés en parallèle. Si le serveur refuse, l'app repasse seule à une connexion et réduit le nombre si le serveur sature. S'applique aux prochains téléchargements.	Each MP4 video is split into pieces downloaded in parallel. If the server refuses, the app switches back to one connection by itself and lowers the number if the server is saturated. Applies to the next downloads.
Chargement de la playlist…	Loading playlist…
Chargement de vos playlists…	Loading your playlists…
Chargement des suggestions…	Loading suggestions…
Chargement des tendances…	Loading trends…
Chargement du profil complet…	Loading full profile…
Chargement…	Loading…
Chaînes	Channels
Chiffre %@	Digit %@
Chiffrement des fichiers	File encryption
Choisir un code	Choose a code
Cinq	Five
Clair	Light
Code actif · %@	Code on · %@
Code actuel	Current code
Code d'accès	Passcode
Code de vérification	Verification code
Code incorrect. Réessayez.	Wrong code. Try again.
Code invalide.	Invalid code.
Comme un selfie	Like a selfie
Compte	Account
Compte connecté : %@\nVos vidéos enregistrées localement seront conservées.	Signed-in account: %@\nYour locally saved videos will be kept.
Compte déconnecté.	Account signed out.
Comptes	Accounts
Confidentialité	Privacy
Confirmer le code	Confirm the code
Confirmez votre code actuel pour désactiver le verrouillage.	Confirm your current code to turn off the lock.
Connectez-vous avec l'adresse e-mail et le mot de passe de votre compte pour retrouver vos favoris, playlists, abonnements et historique.	Sign in with your account email and password to get back your favorites, playlists, subscriptions and history.
Connectez-vous pour accéder à cette section.	Sign in to access this section.
Connectez-vous à votre compte dans l'onglet Compte pour vous abonner à %@.	Sign in to your account in the Account tab to subscribe to %@.
Connectez-vous à votre compte pour vous abonner à %@.	Sign in to your account to subscribe to %@.
Connecté	Connected
Connecté avec succès.	Signed in successfully.
Connecté · %@	Connected · %@
Connexion	Sign in
Connexion en cours…	Signing in…
Connexion impossible à la caméra %@.	Couldn't connect to the %@ camera.
Connexion indisponible.\nVérifiez votre réseau et réessayez.	Connection unavailable.\nCheck your network and try again.
Connexion lente, le téléchargement continue…	Slow connection, the download continues…
Connexion perdue	Connection lost
Connexion requise	Sign-in required
Connexions par vidéo	Connections per video
Conserve votre code d'accès et votre compte	Keeps your passcode and your account
Continuer	Continue
Continuer à regarder	Continue watching
Copier	Copy
Copier le lien	Copy link
Couleur d'accentuation	Accent color
Coupe le son par défaut à l'ouverture du lecteur	Mutes sound by default when the player opens
Créateur	Creator
Création impossible	Couldn't create
Créer (Privée)	Create (Private)
Créer (Publique)	Create (Public)
Créez une playlist privée et ajoutez-y cette vidéo.	Create a private playlist and add this video to it.
D'accord, on vous en montrera moins.	OK, we'll show you less of this.
Dans cette vidéo · %@ compte%@	In this video · %@ account%@
Dans le rendu final : %@	In the final video: %@
De nouveau en ligne	Back online
Demande confirmation avant de télécharger hors Wi-Fi	Asks for confirmation before downloading without Wi-Fi
Deux	Two
Disponible hors ligne	Available offline
Disponible hors ligne ✓	Available offline ✓
Disponibles hors ligne	Available offline
Disponibles hors ligne · sans VPN	Available offline · no VPN
Diviser	Divide
Données %@	Data %@
Données mobiles	Mobile data
Durée %@	Duration %@
Durée min : %@ min	Min. duration: %@ min
Durée minimale	Minimum duration
Début	Start
Début à %@	Start at %@
Déchiffrement de la vidéo.	Decrypting the video.
Déchiffrement des deux caméras.	Decrypting both cameras.
Déchiffrement et assemblage des deux caméras.	Decrypting and combining both cameras.
Décodage : %@	Decoding: %@
Déconnecté	Disconnected
Déjà disponible dans Compte › Vidéos hors ligne	Already available in Account › Offline videos
Déjà disponible hors ligne	Already available offline
Démarre en 480p pour éviter les coupures	Starts in 480p to avoid interruptions
Démarre la vidéo dès l'ouverture du lecteur	Starts the video as soon as the player opens
Désabonné de %@	Unsubscribed from %@
Désactivé	Off
Désactivé : « Filmer » reste dans le menu (maintenir le centre)	Off: “Film” stays in the menu (hold the center)
Déverrouiller avec Face ID ou Touch ID	Unlock with Face ID or Touch ID
Déverrouiller l'application	Unlock the app
Effacer la progression de lecture	Clear playback progress
Effacer la saisie	Clear entry
Effacer le dernier chiffre	Delete the last digit
Effet miroir (caméra avant)	Mirror effect (front camera)
En attente	Waiting
En attente (lecture en cours)	Waiting (playback in progress)
En attente du réseau — reprise automatique	Waiting for the network — will resume automatically
En attente du réseau…	Waiting for the network…
En cours	In progress
En file d'attente	Queued
En pause pendant la lecture — reprise automatique	Paused during playback — will resume automatically
En pause · %@	Paused · %@
Enregistrement du %@	Recording of %@
Enregistrement en cours, %@	Recording in progress, %@
Enregistrement non sauvegardé	Recording not saved
Enregistrement sauvegardé	Recording saved
Enregistrements supprimés.	Recordings deleted.
Enregistrer	Save
Enregistrer dans Photos	Save to Photos
Enregistrer dans Photos ?	Save to Photos?
Enregistrer le son (micro)	Record sound (microphone)
Enregistré dans Photos	Saved to Photos
Entrez le code à 6 chiffres envoyé à %@.	Enter the 6-digit code sent to %@.
Erreur	Error
Erreur HTTP %@	HTTP error %@
Erreur de lecture du flux	Stream read error
Erreur réseau (%@)	Network error (%@)
Espace de stockage insuffisant pour filmer (moins de 500 Mo libres).	Not enough storage to film (less than 500 MB free).
Espace de stockage insuffisant — libérez de la place puis touchez pour reprendre.	Not enough storage — free up space then tap to resume.
Exiger le code	Require the code
Export impossible	Couldn't export
Expression précédente	Previous expression
Favori	Favorite
Favori impossible : %@	Couldn't add favorite: %@
Favori ✓	Favorite ✓
Favoris	Favorites
Fermer	Close
Fiche	Details
Fichier chiffré illisible	Unreadable encrypted file
Fichier introuvable — touchez pour retélécharger.	File not found — tap to download again.
Fichier téléchargé introuvable	Downloaded file not found
Filaire	Wired
Filmer : %@	Film: %@
Filmer avec les deux caméras en même temps n'est pas pris en charge sur cet iPhone (iPhone XS / XR ou plus récent).	Filming with both cameras at once isn't supported on this iPhone (iPhone XS / XR or newer).
Filmer pendant la lecture	Film during playback
Filmer pendant la lecture — la caméra s'allume seulement maintenant	Film during playback — the camera turns on only now
Filtres	Filters
Floute l'écran lorsque vous quittez l'application	Blurs the screen when you leave the app
Fluidifie le défilement des grilles	Makes grid scrolling smoother
Flux vidéo indisponible.	Video stream unavailable.
Garder cette vitesse pour tous les Shorties	Keep this speed for all Shorties
Gestes (lecteur et Shorties) : maintenez un côté de la vidéo → 2×. Sans lâcher, glissez vers le bas → 2× bloqué. Une fois bloqué, re-maintenir ne change rien ; re-maintenir puis glisser vers le bas → retour à 1×. Maintenez le centre → menu vitesse. Lecteur : double-tap à gauche/droite → −10 s / +10 s (cumulable), double-tap au centre → remplir l'écran. Shorties : glissez vers la gauche → profil du créateur.	Gestures (player and Shorties): hold one side of the video → 2×. Without letting go, swipe down → 2× locked. Once locked, holding again changes nothing; hold again then swipe down → back to 1×. Hold the center → speed menu. Player: double-tap left/right → −10 s / +10 s (adds up), double-tap the center → fill the screen. Shorties: swipe left → creator's profile.
HD : activé	HD: on
HD : désactivé	HD: off
HLS: aucun flux	HLS: no stream
Historique	History
Hors ligne	Offline
Hors ligne · aucune connexion nécessaire	Offline · no connection needed
Hors ligne · vos vidéos téléchargées	Offline · your downloaded videos
Huit	Eight
Identifiant de playlist invalide.	Invalid playlist ID.
Identifiants invalides.	Invalid credentials.
Image dans l'image (PiP)	Picture in Picture (PiP)
Impossible d'ouvrir la caméra %@.	Couldn't open the %@ camera.
Impossible de charger ce profil.\nTirez vers le bas pour réessayer.	Couldn't load this profile.\nPull down to try again.
Impossible de charger les Shorties.\nVérifiez votre connexion.	Couldn't load Shorties.\nCheck your connection.
Impossible de créer la playlist.	Couldn't create the playlist.
Impossible de joindre le serveur de connexion.	Couldn't reach the sign-in server.
Impossible de récupérer le flux vidéo. %@	Couldn't get the video stream. %@
Inclure la vidéo regardée	Include the watched video
Inclure la vidéo regardée : %@	Include the watched video: %@
Incrustation	Inset
Interrompu par iOS	Interrupted by iOS
Jeton de sécurité introuvable sur la page de connexion.	Security token not found on the sign-in page.
La caméra n'a pas pu démarrer.	The camera couldn't start.
La caméra s'allume seulement après ton choix.	The camera only turns on after you choose.
La liste « Enregistrées » est déjà vide.	The “Saved” list is already empty.
La requête d'authentification a échoué.	The authentication request failed.
La vidéo en cours de lecture est ajoutée en direct à votre enregistrement (tout reste dans l'app). S'applique au prochain enregistrement.	The video being played is added live to your recording (everything stays in the app). Applies to the next recording.
La vidéo n'a pas pu être ajoutée.	The video couldn't be added.
La vidéo n'a pas pu être préparée.	The video couldn't be prepared.
La vidéo sera copiée dans la photothèque de l'iPhone : elle ne sera plus protégée par le verrouillage de calcul'ette.	The video will be copied to the iPhone's photo library: it will no longer be protected by the calcul'ette lock.
La vidéo était trop courte ou la caméra a été interrompue.	The video was too short or the camera was interrupted.
Lancer les vidéos en sourdine	Start videos muted
Le fichier de cette vidéo est introuvable.	This video's file can't be found.
Le fichier est découpé en morceaux téléchargés en même temps (comme Prism / IDM). Plus rapide quand le serveur limite chaque connexion.	The file is split into pieces downloaded at the same time (like Prism / IDM). Faster when the server limits each connection.
Le fichier est introuvable.	The file can't be found.
Le mode connexion faible (Paramètres) force 480p.	Low-bandwidth mode (Settings) forces 480p.
Le serveur a refusé l'opération.	The server refused the operation.
Le serveur a refusé le favori.	The server refused the favorite.
Le serveur refuse le téléchargement par morceaux	The server refuses piece-by-piece downloading
Lecture automatique	Autoplay
Lecture hors ligne impossible. %@	Offline playback failed. %@
Lecture impossible	Playback failed
Lecture impossible. %@	Playback failed. %@
Lecture vidéo	Video playback
Les %@ vidéo%@ enregistrée%@ localement sur cet appareil seront retirées (vos favoris en ligne ne sont pas touchés).	The %@ video%@ saved%@ locally on this device will be removed (your online favorites are not affected).
Les deux	Both
Les deux caméras	Both cameras
Les deux caméras : non pris en charge sur cet iPhone	Both cameras: not supported on this iPhone
Les deux codes ne correspondent pas. Recommencez.	The two codes don't match. Start again.
Les mieux notées	Top rated
Les options de lecture et d'affichage reviendront à leurs valeurs par défaut. Votre code d'accès et votre compte resteront intacts.	Playback and display options will go back to their defaults. Your passcode and your account will stay intact.
Les plus vus	Most viewed
Les téléchargements continuent normalement.	Downloads continue normally.
Les vidéos téléchargées se lisent sans connexion depuis Compte › Vidéos hors ligne. Elles restent dans l'app (invisibles dans Photos), chiffrées (AES-256) sous des noms neutres, et protégées par le verrouillage. Téléchargements intelligents : ils continuent en arrière-plan, reprennent seuls après une coupure ou si l'app est fermée, et laissent la priorité à la vidéo que vous regardez (un seul à la fois en priorité basse, ou en pause si la connexion est faible). Multi-connexions : chaque vidéo est téléchargée en plusieurs morceaux à la fois pour aller plus vite.	Downloaded videos play without a connection from Account › Offline videos. They stay in the app (invisible in Photos), encrypted (AES-256) under neutral names, and protected by the lock. Smart downloads: they continue in the background, resume by themselves after a drop-out or if the app is closed, and give priority to the video you're watching (only one at a time at low priority, or paused if the connection is weak). Multi-connection: each video is downloaded in several pieces at once to go faster.
Libre	Free
Libre · %@ chiffres	Free · %@ digits
Libère %@	Frees %@
Libère la mémoire RAM et le cache disque	Frees RAM and disk cache
Lien copié	Link copied
Lien d'abonnement indisponible pour ce profil.	Subscribe link unavailable for this profile.
Lien de playlist indisponible.	Playlist link unavailable.
Lien expiré (HTTP %@)	Link expired (HTTP %@)
Lien expiré, nouveau lien demandé	Link expired, new link requested
Lire	Play
Lire depuis le début	Play from the start
Lire et filmer	Play and film
Lire hors ligne	Play offline
Lire la vidéo	Play the video
Longueur du code	Code length
Longueur libre : de %@ à %@ chiffres, puis touchez ✓. À l'ouverture, il faudra aussi toucher ✓.	Free length: from %@ to %@ digits, then tap ✓. When opening the app, you'll also need to tap ✓.
Masque même l'écran de saisie du code au lancement	Hides even the code screen at launch
Masquer dans le multitâche iOS	Hide in the iOS app switcher
Masquer ou afficher l'aperçu	Hide or show the preview
Mes enregistrements	My recordings
Mes vidéos hors ligne	My offline videos
Mettre en pause	Pause
Micro refusé : la vidéo sera enregistrée sans le son.	Microphone denied: the video will be recorded without sound.
Mieux notées	Top rated
Miniatures recommandées · défilement infini	Recommended thumbnails · infinite scrolling
Mode connexion faible	Low-bandwidth mode
Modifier le code d'accès	Change passcode
Modèles	Models
Mon compte	My account
Mot de passe	Password
Multiplier	Multiply
Ne rien changer	Change nothing
Neuf	Nine
Nom de la playlist	Playlist name
Non	No
Non connecté	Not signed in
Non pris en charge sur cet iPhone	Not supported on this iPhone
Non, caméra seule	No, camera only
Note	Rating
Note min : %@	Min. rating: %@
Note minimale	Minimum rating
Nouveau lien	New link
Nouveau lien…	New link…
Nouveautés du jour	New today
Nouvelle	New
Nouvelle playlist	New playlist
Ouverture…	Opening…
Ouvrir Réglages	Open Settings
Ouvrir directement sur la Calculatrice	Open directly on the Calculator
Ouvrir la fiche	Open details
Ouvrir la fiche de la vidéo	Open the video page
Ouvrir la vidéo	Open the video
Ouvrir le profil de %@	Open %@'s profile
Ouvrir les réglages VPN d'iOS	Open iOS VPN settings
Page vidéo : %@.	Video page: %@.
Page vidéo indisponible.	Video page unavailable.
Page vidéo ou jeton indisponible.	Video page or token unavailable.
Par défaut	Default
Paramètres	Settings
Partager	Share
Partager…	Share…
Pas de connexion	No connection
Pas de connexion internet	No internet connection
Pas intéressé	Not interested
Passer automatiquement au suivant	Autoplay next
Pendant %@ vidéos	For %@ videos
Pendant (ou juste avant) une vidéo, touchez le bouton 🎥 pour filmer avec la caméra avant, arrière ou les deux. La caméra ne s'allume que lorsque vous le demandez.	During (or just before) a video, tap the 🎥 button to film with the front, back or both cameras. The camera only turns on when you ask.
Pendant l'utilisation de l'app	While using the app
Pendant une lecture	During playback
Pendant « %@ »	During “%@”
Pertinence	Relevance
Petite fenêtre déplaçable pendant l'enregistrement	Small movable window while recording
Playlist rapide du compte	Account quick playlist
Plus long	Longest
Plus longues	Longest
Plus ou moins	Plus or minus
Plus récent	Newest
Plus vues	Most viewed
Populaires	Popular
Pour toi	For you
Pourcentage	Percent
Privé	Private
Profil de @%@	@%@'s profile
Progression de lecture effacée.	Playback progress cleared.
Propose vos vidéos téléchargées quand la connexion est perdue	Suggests your downloaded videos when the connection is lost
Proposé sur l'écran de code uniquement	Offered on the code screen only
Proposée en premier dans le menu 🎥. La caméra ne s'allume que lorsque vous touchez « Filmer ».	Offered first in the 🎥 menu. The camera only turns on when you tap “Film”.
Protéger l'ouverture de l'application	Protect opening the app
Pré-téléchargement	Pre-download
Pré-téléchargement (tampon)	Pre-download (buffer)
Préchargement des miniatures	Thumbnail preloading
Préférences réinitialisées.	Preferences reset.
Préparation des connexions…	Preparing connections…
Préparation du téléchargement…	Preparing download…
Préparation…	Preparing…
Prévenir en données mobiles	Warn on mobile data
Publiée le %@	Published on %@
Qualité : %@p	Quality: %@p
Qualité : 480p (connexion faible)	Quality: 480p (weak connection)
Qualité : Auto	Quality: Auto
Qualité d'enregistrement	Recording quality
Qualité des Shorties	Shorties quality
Qualité des téléchargements	Download quality
Qualité du téléchargement	Download quality
Qualité vidéo préférée	Preferred video quality
Quand vous lancez une vidéo, les téléchargements hors ligne laissent la priorité à la lecture puis reprennent seuls.	When you start a video, offline downloads give priority to playback and then resume by themselves.
Quantité maximale de vidéo téléchargée à l'avance et gardée sur l'appareil. Plus c'est grand, moins il y a de coupures sur une connexion lente.	Maximum amount of video downloaded in advance and kept on the device. The bigger it is, the fewer interruptions on a slow connection.
Quatre	Four
Rafraîchir la session	Refresh session
Rafraîchir les Shorties	Refresh Shorties
Ralenti pendant la lecture	Slowed during playback
Ralentir	Slow down
Rang	Rank
Recadrage 16:9 des bandes noires	16:9 crop of black bars
Recherche	Search
Rechercher vidéos, stars, chaînes…	Search videos, stars, channels…
Recherches suggérées	Suggested searches
Recommencer depuis le début	Start over from the beginning
Reconnectez-vous à internet pour reprendre ce téléchargement.	Reconnect to the internet to resume this download.
Reculer de 10 s	Back 10 s
Remplir l'écran	Fill the screen
Renommer	Rename
Reprend chaque vidéo à la dernière position (bouton Recommencer)	Resumes each video at the last position (Start over button)
Reprendre	Resume
Reprendre du début	Resume from the start
Reprendre là où je me suis arrêté	Resume where I left off
Reprendre à %@	Resume at %@
Reprise après fermeture de l'app…	Resuming after the app was closed…
Reprise automatique	Automatic resume
Reprise à %@ · Recommencer	Resuming at %@ · Start over
Reprise…	Resuming…
Retire les barres noires sur les miniatures 4:3	Removes black bars on 4:3 thumbnails
Retirer des favoris	Remove from favorites
Retiré des favoris	Removed from favorites
Retiré des vidéos enregistrées	Removed from saved videos
Retour	Back
Retours haptiques	Haptic feedback
Retélécharger	Download again
Revérifier	Check again
Rouge corail	Coral red
Réaction	Reaction
Récentes	Recent
Réessayer	Try again
Réglages	Settings
Réglages VPN	VPN settings
Réinitialiser	Reset
Réinitialiser les préférences	Reset preferences
Réinitialiser les préférences ?	Reset preferences?
Réponse inattendue du serveur de connexion.	Unexpected response from the sign-in server.
Réseau instable	Unstable network
Résultat	Result
S'abonner	Subscribe
S'applique à une seule caméra. Avec les deux caméras : 720p maximum.	Applies to a single camera. With both cameras: 720p maximum.
Saisie du code	Code entry
Saisissez d'abord votre code actuel.	First enter your current code.
Saisissez un code de %@ chiffres. Il sera validé automatiquement.	Enter a %@-digit code. It will be confirmed automatically.
Saisissez un terme ou passez sur « Comptes » pour explorer les stars, modèles et chaînes.	Enter a term or switch to “Accounts” to explore stars, models and channels.
Saisissez votre code pour ouvrir l'application.	Enter your code to open the app.
Saisissez votre code puis touchez ✓.	Enter your code then tap ✓.
Saisissez à nouveau vos %@ chiffres.	Enter your %@ digits again.
Saisissez à nouveau votre code puis touchez ✓.	Enter your code again then tap ✓.
Sauvegarde…	Saving…
Se connecter	Sign in
Se connecter à un compte	Sign in to an account
Se déconnecter	Sign out
Se déconnecter ?	Sign out?
Se déconnecter du compte	Sign out of the account
Se désabonner	Unsubscribe
Se reconnecter	Sign in again
Segments pré-téléchargés (max %@)	Pre-downloaded segments (max %@)
Sept	Seven
Serveur : HTTP %@	Server: HTTP %@
Serveur occupé (HTTP %@)	Server busy (HTTP %@)
Session et cookies synchronisés.	Session and cookies synced.
Session expirée — reconnectez-vous dans l'onglet Compte.	Session expired — sign in again in the Account tab.
Sombre	Dark
Son coupé	Sound off
Son du micro	Microphone sound
Son du micro : activé	Microphone sound: on
Son du micro : coupé	Microphone sound: off
Sortie vidéo indisponible (caméra %@).	Video output unavailable (%@ camera).
Soustraire	Subtract
Stars et modèles	Stars and models
Suit le réglage de l'appareil	Follows the device setting
Supprimer	Delete
Supprimer cet enregistrement ?	Delete this recording?
Supprimer le téléchargement	Delete download
Supprimer le téléchargement ?	Delete download?
Supprimer les vidéos enregistrées ?	Delete saved videos?
Supprimer tous les enregistrements	Delete all recordings
Supprimer tous les enregistrements ?	Delete all recordings?
Supprimer toutes les vidéos hors ligne	Delete all offline videos
Supprimer toutes les vidéos hors ligne ?	Delete all offline videos?
Sur la fiche d'une vidéo, touchez « Télécharger hors ligne » (maintenez pour choisir la qualité). Dans les Shorties : maintenez le centre de l'écran › « Télécharger hors ligne ».\n\nLes vidéos téléchargées se lisent sans connexion.	On a video's page, tap “Download offline” (hold to choose the quality). In Shorties: hold the center of the screen › “Download offline”.\n\nDownloaded videos play without a connection.
Système	System
Tags : %@	Tags: %@
Tampon vidéo vidé.	Video buffer cleared.
Tendances	Trending
Tendances du jour	Today's trends
Tester la Calculatrice leurre	Test the decoy Calculator
Touchez la vidéo pour ouvrir sa fiche.	Tap the video to open its page.
Touchez pour lire sans connexion · glissez vers la gauche pour supprimer · maintenez pour plus d'options.	Tap to play offline · swipe left to delete · hold for more options.
Touchez pour mettre en pause	Tap to pause
Touchez pour reprendre	Tap to resume
Toujours en mode clair	Always light mode
Toujours en mode sombre	Always dark mode
Tous	All
Tous les téléchargements sont suspendus pendant la lecture puis reprennent seuls.	All downloads are suspended during playback, then resume by themselves.
Tout effacer	Clear all
Tout mettre en pause	Pause all
Tout reprendre	Resume all
Tout supprimer	Delete all
Toutes	All
Tri : %@	Sort: %@
Trier par	Sort by
Trois	Three
Télécharge la suite de la vidéo à l'avance — idéal pour les connexions faibles	Downloads the rest of the video in advance — ideal for weak connections
Téléchargement HLS impossible sur cet appareil.	HLS download isn't possible on this device.
Téléchargement annulé	Download cancelled
Téléchargement déjà en cours	Download already in progress
Téléchargement interrompu — touchez pour reprendre.	Download interrupted — tap to resume.
Téléchargement lancé · Compte › Vidéos hors ligne	Download started · Account › Offline videos
Téléchargement lancé · retrouvez-le dans Compte › Vidéos hors ligne	Download started · find it in Account › Offline videos
Téléchargement supprimé	Download deleted
Téléchargements pendant une lecture	Downloads during playback
Téléchargement… %@	Downloading… %@
Télécharger	Download
Télécharger hors ligne	Download offline
Télécharger hors ligne (%@p)	Download offline (%@p)
Téléchargées · %@	Downloaded · %@
URL d'authentification invalide.	Invalid authentication URL.
URL de connexion invalide.	Invalid sign-in URL.
URL de favori invalide.	Invalid favorite URL.
URL invalide	Invalid URL
Un	One
Un seul téléchargement à la fois, en priorité basse, pendant la lecture.	Only one download at a time, at low priority, during playback.
Une seule connexion…	Single connection…
Uniquement les vidéos HD par défaut	HD videos only by default
Utilisez l'adresse e-mail de votre compte (et non le pseudo) pour vous connecter.	Use your account email address (not your username) to sign in.
VPN connecté	VPN connected
VPN connecté ✓	VPN connected ✓
VPN coupé	VPN dropped
VPN déconnecté	VPN disconnected
VPN déconnecté · vidéos hors ligne disponibles	VPN disconnected · offline videos available
VPN externe	External VPN
Validation à deux facteurs requise.	Two-factor verification required.
Valider	Confirm
Valider le code	Confirm the code
Verrouillage par code	Passcode lock
Verrouillage par code désactivé.	Passcode lock turned off.
Verrouiller maintenant	Lock now
Veuillez donner un titre à la playlist.	Please give the playlist a title.
Veuillez saisir l'adresse e-mail associée à votre compte (et non le pseudo).	Please enter the email address linked to your account (not your username).
Veuillez saisir le code reçu.	Please enter the code you received.
Veuillez saisir votre adresse e-mail et votre mot de passe.	Please enter your email address and password.
Vider la liste « Enregistrées »	Empty the “Saved” list
Vider le cache d'images	Clear image cache
Vider le tampon vidéo	Clear video buffer
Vidéo	Video
Vidéo ajoutée à la playlist	Video added to the playlist
Vidéo d'origine	Original video
Vidéo en grand + caméra en vignette	Large video + camera thumbnail
Vidéo en incrustation	Video inset
Vidéo hors ligne	Offline video
Vidéo indisponible	Video unavailable
Vidéo téléchargée	Video downloaded
Vidéos	Videos
Vidéos d'origine	Original videos
Vidéos du profil	Profile videos
Vidéos hors ligne	Offline videos
Vidéos hors ligne supprimées.	Offline videos deleted.
Vidéos hors ligne, enregistrements, miniatures et cache chiffrés (AES-256) avec une clé gardée dans le trousseau de cet iPhone. Noms de fichiers neutres : rien n'est lisible en fouillant les fichiers de l'app.	Offline videos, recordings, thumbnails and cache encrypted (AES-256) with a key kept in this iPhone's keychain. Neutral file names: nothing is readable by browsing the app's files.
Vidéos locales supprimées.	Local videos deleted.
Vidéos, stars, modèles, chaînes…	Videos, stars, models, channels…
Violet	Purple
Virgule décimale	Decimal point
Vitesse	Speed
Vitesse de lecture	Playback speed
Vitesse et options	Speed and options
Voir	View
Voir la fiche	View details
Voir la vidéo d'origine	View the original video
Voir le profil	View profile
Voir les vidéos d'origine (%@)	View the original videos (%@)
Voir mes vidéos hors ligne	View my offline videos
Vos vidéos enregistrées apparaîtront ici.\nConnectez-vous pour retrouver vos favoris du compte.	Your saved videos will appear here.\nSign in to get back your account favorites.
Vos vidéos enregistrées localement et votre code d'accès seront conservés.	Your locally saved videos and your passcode will be kept.
Vos vidéos enregistrées localement seront conservées.	Your locally saved videos will be kept.
Votre VPN externe vient de se déconnecter. Votre connexion n'est plus protégée.	Your external VPN just disconnected. Your connection is no longer protected.
Votre connexion passe de nouveau par le VPN.	Your connection goes through the VPN again.
Vous n'êtes pas en Wi-Fi. Télécharger quand même ?	You're not on Wi-Fi. Download anyway?
Vous n'êtes pas en Wi-Fi. Une vidéo en 720p pèse souvent 150 à 300 Mo. Télécharger quand même ?	You're not on Wi-Fi. A 720p video often weighs 150 to 300 MB. Download anyway?
Vous êtes hors ligne	You're offline
Vous êtes hors ligne — vos vidéos téléchargées restent disponibles.	You're offline — your downloaded videos are still available.
Vues	Views
Vérification…	Checking…
Vérifier à l'ouverture	Check at launch
Wi-Fi rapide : un seul téléchargement en priorité basse. Connexion faible, cellulaire ou vidéo qui charge : pause, reprise à la fin de la lecture.	Fast Wi-Fi: only one download at low priority. Weak connection, cellular or loading video: paused, resumed at the end of playback.
Zéro	Zero
arrière	back
calcul du temps restant…	calculating time remaining…
calcul'ette vérifie qu'un VPN externe est actif (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN…). La vérification se fait en arrière-plan dès l'ouverture, avant même le déverrouillage ; l'alerte s'affiche juste après le déverrouillage. Aucun message si le VPN est connecté.	calcul'ette checks that an external VPN is active (Mullvad, NordVPN, Proton VPN, Surfshark, ExpressVPN, CyberGhost, PIA, IVPN, Windscribe, WireGuard, OpenVPN…). The check runs in the background as soon as the app opens, even before unlocking; the alert appears right after unlocking. No message if the VPN is connected.
chaînes	channels
déjà	already
lecture en cours	playing
reste %@ min	%@ min left
reste %@ min %@ s	%@ min %@ s left
reste %@ s	%@ s left
reste %@ h %@	%@ h %@ left
reste plus d'un jour	more than a day left
vidéo	video
vidéos	videos
À chaque ouverture	Every time the app opens
À la une	Featured
À propos	About
À regarder plus tard	Watch later
Échec	Failed
Échec : %@	Failed: %@
Échec de la connexion.	Sign-in failed.
Échec de la vérification du code.	Code verification failed.
Échec du téléchargement	Download failed
Échec flux	Stream failed
Échec — Réessayer	Failed — Try again
Écriture impossible (espace de stockage ?) — touchez pour reprendre.	Couldn't write (storage space?) — tap to resume.
Égal	Equals
Émeraude	Emerald
État	Status
État du VPN	VPN status
État du compte	Account status
▶︎ %@ vidéos d'origine	▶︎ %@ original videos
▶︎ 1 vidéo d'origine	▶︎ 1 original video
🔒 La caméra et le micro ne s'allument JAMAIS tout seuls : uniquement quand vous touchez 🎥 « Filmer » (avant ou pendant une vidéo). Une pastille rouge REC reste visible tant qu'ils sont actifs, et l'enregistrement s'arrête automatiquement si vous quittez la vidéo, si l'app passe en arrière-plan ou se verrouille. Les vidéos restent dans l'app, chiffrées, hors iCloud, jamais envoyées sur Internet ni ajoutées à Photos sans votre accord.	🔒 The camera and microphone NEVER turn on by themselves: only when you tap 🎥 “Film” (before or during a video). A red REC dot stays visible while they're active, and recording stops automatically if you leave the video, if the app goes to the background or locks. Videos stay in the app, encrypted, out of iCloud, never sent over the Internet or added to Photos without your consent.
🔒 Privés : stockés uniquement dans l'app, chiffrés par iOS, jamais envoyés sur Internet ni ajoutés à Photos sans votre accord, et protégés par le verrouillage.	🔒 Private: stored only in the app, encrypted by iOS, never sent over the Internet or added to Photos without your consent, and protected by the lock.
Langue de l'interface	Interface language
Langue	Language
Traduire les titres des vidéos	Translate video titles
Les titres des vidéos sont traduits via Internet (Google Traduction). Le reste de l'interface est traduit localement, sans connexion.	Video titles are translated over the Internet (Google Translate). The rest of the interface is translated locally, without a connection.
Changer la langue	Change language
Appliquer	Apply
Langue appliquée.	Language applied.
Français	Français
Système (%@)	System (%@)
L'interface est traduite localement (aucune connexion nécessaire). Seuls les titres des vidéos peuvent être traduits via Internet si l'option est activée.	The interface is translated locally (no connection needed). Only video titles can be translated over the Internet if the option is turned on.
"""#
}
