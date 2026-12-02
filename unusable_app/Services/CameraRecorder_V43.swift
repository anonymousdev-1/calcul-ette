//
//  CameraRecorder_V43.swift
//  unusable_app
//
//  V43 (bêta) :
//    - l'image reste DROITE quand on tourne l'iPhone (paysage) : orientation suivie par
//      l'accéléromètre (fonctionne même avec le verrou de rotation), chaque image est
//      redressée et placée dans un cadre fixe (fond flou si le format change) ;
//    - option « Inclure la vidéo regardée » : la vidéo en cours de lecture est incrustée
//      en direct dans l'enregistrement (incrustation ou mode « réaction ») ;
//    - liste des vidéos d'origine : chaque vidéo lue pendant l'enregistrement est notée
//      (plusieurs possibles avec les Shorties) avec le moment où elle a commencé.
//
//  V42 (bêta) : filmer pendant la lecture d'une vidéo (caméra avant, arrière ou les
//  deux en même temps — AVCaptureMultiCamSession, iPhone XS/XR et plus récents).
//    - `CameraRecorder`       : capture + écriture H.264/AAC (AVAssetWriter, une piste
//                               par caméra), son du micro optionnel mixé avec la lecture.
//    - `CameraRecordingStore` : bibliothèque privée « Mes enregistrements » (dans l'app,
//                               invisible dans Photos, exclue d'iCloud, protégée par le verrou).
//    - `RecordingComposer`    : lecture / export « deux caméras » en une seule vidéo
//                               (arrière plein écran + avant en incrustation).
//  L'enregistrement continue d'un Shortie à l'autre et s'arrête automatiquement quand
//  on quitte l'écran de lecture, quand l'app passe en arrière-plan ou se verrouille.
//

import AVFoundation
import CoreImage
import CoreMotion
import UIKit

extension Notification.Name {
    static let cameraRecorderStateChanged = Notification.Name("cameraRecorderStateChanged_V42")
    static let didUpdateCameraRecordings = Notification.Name("didUpdateCameraRecordings_V42")
}

// MARK: - Mode

enum CameraCaptureMode: String, CaseIterable, Codable {
    case front
    case back
    case both

    var title: String {
        switch self {
        case .front: return "Caméra avant"
        case .back: return "Caméra arrière"
        case .both: return "Les deux caméras"
        }
    }

    var shortTitle: String {
        switch self {
        case .front: return "Avant"
        case .back: return "Arrière"
        case .both: return "Les deux"
        }
    }

    var symbol: String {
        switch self {
        case .front: return "person.fill.viewfinder"
        case .back: return "camera.fill"
        case .both: return "rectangle.on.rectangle"
        }
    }

    /// Ordre des pistes : principale (arrière) puis incrustation (avant).
    var positions: [AVCaptureDevice.Position] {
        switch self {
        case .front: return [.front]
        case .back: return [.back]
        case .both: return [.back, .front]
        }
    }

    static var isMultiCamSupported: Bool { AVCaptureMultiCamSession.isMultiCamSupported }
}

// MARK: - V43 : vidéo regardée dans l'enregistrement

enum CameraCompositeMode: String, CaseIterable, Codable {
    /// Seulement la caméra (comme en V42).
    case off
    /// La caméra en grand, la vidéo regardée en incrustation (coin haut gauche).
    case inset
    /// La vidéo regardée en grand, la caméra en vignette (façon « réaction »).
    case reaction

    var title: String {
        switch self {
        case .off: return "Non, caméra seule"
        case .inset: return "Vidéo en incrustation"
        case .reaction: return "Vidéo en grand + caméra en vignette"
        }
    }

    var shortTitle: String {
        switch self {
        case .off: return "Non"
        case .inset: return "Incrustation"
        case .reaction: return "Réaction"
        }
    }

    var symbol: String {
        switch self {
        case .off: return "video"
        case .inset: return "pip"
        case .reaction: return "rectangle.inset.bottomright.filled"
        }
    }
}

extension AppSettings {
    private enum V43CameraKeys {
        static let cameraComposite = "v43.cameraComposite"
    }

    /// Inclure la vidéo en cours de lecture dans le rendu final de l'enregistrement.
    var cameraCompositeMode: CameraCompositeMode {
        get {
            let raw = UserDefaults.standard.string(forKey: V43CameraKeys.cameraComposite) ?? ""
            return CameraCompositeMode(rawValue: raw) ?? .off
        }
        set {
            UserDefaults.standard.set(newValue.rawValue, forKey: V43CameraKeys.cameraComposite)
            DispatchQueue.main.async {
                NotificationCenter.default.post(name: .didUpdateAppSettings, object: nil)
            }
        }
    }
}

// MARK: - Préférences V42

extension AppSettings {
    private enum V42Keys {
        static let cameraDefaultMode = "v42.cameraDefaultMode"
        static let cameraShowPreview = "v42.cameraShowPreview"
        static let cameraRecordAudio = "v42.cameraRecordAudio"
        static let cameraMirrorFront = "v42.cameraMirrorFront"
        static let cameraStopAtVideoEnd = "v42.cameraStopAtVideoEnd"
        static let cameraShowButton = "v42.cameraShowButton"
        static let cameraQuality = "v42.cameraQuality"
    }

    private func v42Bool(_ key: String, default def: Bool) -> Bool {
        if UserDefaults.standard.object(forKey: key) == nil { return def }
        return UserDefaults.standard.bool(forKey: key)
    }

    private func v42Set(_ value: Any, _ key: String) {
        UserDefaults.standard.set(value, forKey: key)
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .didUpdateAppSettings, object: nil)
        }
    }

    static let cameraQualityOptions: [Int] = [720, 1080]

    /// Caméra proposée en premier (avant par défaut, façon « réaction »).
    var cameraDefaultMode: CameraCaptureMode {
        get {
            let raw = UserDefaults.standard.string(forKey: V42Keys.cameraDefaultMode) ?? ""
            return CameraCaptureMode(rawValue: raw) ?? .front
        }
        set { v42Set(newValue.rawValue, V42Keys.cameraDefaultMode) }
    }

    /// Afficher le petit aperçu de la caméra pendant l'enregistrement.
    var cameraShowPreview: Bool {
        get { v42Bool(V42Keys.cameraShowPreview, default: true) }
        set { v42Set(newValue, V42Keys.cameraShowPreview) }
    }

    /// Enregistrer le son du micro.
    var cameraRecordAudio: Bool {
        get { v42Bool(V42Keys.cameraRecordAudio, default: true) }
        set { v42Set(newValue, V42Keys.cameraRecordAudio) }
    }

    /// Effet miroir sur la caméra avant (comme un selfie).
    var cameraMirrorFront: Bool {
        get { v42Bool(V42Keys.cameraMirrorFront, default: true) }
        set { v42Set(newValue, V42Keys.cameraMirrorFront) }
    }

    /// Arrêter l'enregistrement quand la vidéo se termine (lecteur).
    var cameraStopAtVideoEnd: Bool {
        get { v42Bool(V42Keys.cameraStopAtVideoEnd, default: true) }
        set { v42Set(newValue, V42Keys.cameraStopAtVideoEnd) }
    }

    /// Afficher le bouton caméra dans le lecteur et les Shorties.
    var cameraShowButton: Bool {
        get { v42Bool(V42Keys.cameraShowButton, default: true) }
        set { v42Set(newValue, V42Keys.cameraShowButton) }
    }

    /// Qualité d'enregistrement (une seule caméra). Les deux caméras : 720p max.
    var cameraQuality: Int {
        get {
            let v = UserDefaults.standard.integer(forKey: V42Keys.cameraQuality)
            return v > 0 ? v : 720
        }
        set { v42Set(newValue, V42Keys.cameraQuality) }
    }
}

// MARK: - Modèle

struct CameraRecording: Codable, Identifiable, Equatable {
    let id: String
    let createdAt: Date
    var duration: Double
    var mode: CameraCaptureMode
    /// Noms de fichiers dans le dossier des enregistrements (principale d'abord).
    var files: [String]
    var bytes: Int64
    var customTitle: String?
    var sourceVideoID: String?
    var sourceTitle: String?
    var sourceVideo: Video?
    /// V43 : toutes les vidéos lues pendant l'enregistrement (absent dans les fichiers V42).
    var sources: [RecordingSource]?
    /// V43 : mode d'incrustation utilisé (« off », « inset », « reaction »).
    var composite: String?

    /// Liste des vidéos d'origine (compatible avec les enregistrements V42 à source unique).
    var allSources: [RecordingSource] {
        if let list = sources, !list.isEmpty { return list }
        guard sourceVideoID != nil || sourceTitle != nil else { return [] }
        return [RecordingSource(videoID: sourceVideoID, title: sourceTitle, video: sourceVideo, offset: 0)]
    }

    static func == (a: CameraRecording, b: CameraRecording) -> Bool {
        a.id == b.id && a.customTitle == b.customTitle && a.bytes == b.bytes && a.files == b.files
    }

    private static let dateFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "fr_FR")
        f.dateFormat = "d MMM à HH:mm"
        return f
    }()

    var displayTitle: String {
        if let t = customTitle, !t.isEmpty { return t }
        return "Enregistrement du \(CameraRecording.dateFormatter.string(from: createdAt))"
    }

    var detailText: String {
        var parts = [mode.title, OfflineFormat.time(duration), OfflineFormat.bytes(bytes)]
        if mode == .both && files.count < 2 { parts[0] = "1 caméra" }
        return parts.joined(separator: " · ")
    }

    /// « ▶︎ Titre » ou « ▶︎ 3 vidéos d'origine ».
    var sourceSummary: String? {
        let list = allSources
        if list.isEmpty { return nil }
        if list.count == 1 { return list[0].title.map { "▶︎ \($0)" } ?? "▶︎ 1 vidéo d'origine" }
        return "▶︎ \(list.count) vidéos d'origine"
    }
}

/// Une vidéo lue pendant un enregistrement caméra.
struct RecordingSource: Codable {
    var videoID: String?
    var title: String?
    var video: Video?
    /// Moment (secondes depuis le début de l'enregistrement) où la vidéo a commencé.
    var offset: Double
}

// MARK: - Bibliothèque

final class CameraRecordingStore {
    static let shared = CameraRecordingStore()

    private(set) var recordings: [CameraRecording] = []
    let directory: URL
    private let thumbCache = NSCache<NSString, UIImage>()
    private var indexURL: URL { directory.appendingPathComponent("index.json") }

    private init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        directory = base.appendingPathComponent("Recordings_V42", isDirectory: true)
        try? FileManager.default.createDirectory(
            at: directory,
            withIntermediateDirectories: true,
            attributes: [.protectionKey: FileProtectionType.completeUnlessOpen]
        )
        var dir = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
        load()
        CameraRecordingStore.purgeTemporaryExports()
        DispatchQueue.main.asyncAfter(deadline: .now() + 4) { [weak self] in self?.secureStoredFiles() }
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification,
                                               object: nil, queue: .main) { [weak self] _ in
            self?.reloadIfLocked()
            self?.secureStoredFiles()
        }
    }

    /// Supprime les exports temporaires (partage / Photos) laissés par une session précédente.
    static func purgeTemporaryExports() {
        let tmp = FileManager.default.temporaryDirectory
        let files = (try? FileManager.default.contentsOfDirectory(at: tmp, includingPropertiesForKeys: nil)) ?? []
        for f in files where f.lastPathComponent.hasPrefix("calculette_") && ["mp4", "mov"].contains(f.pathExtension) {
            try? FileManager.default.removeItem(at: f)
        }
    }

    /// Espace libre sur l'appareil (octets).
    static func freeDiskBytes() -> Int64 {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        if let v = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
           let cap = v.volumeAvailableCapacityForImportantUsage {
            return cap
        }
        let attrs = try? FileManager.default.attributesOfFileSystem(forPath: NSHomeDirectory())
        return (attrs?[.systemFreeSize] as? NSNumber)?.int64Value ?? Int64.max
    }

    /// Chiffrement maximal une fois le fichier terminé (illisible tant que l'iPhone est verrouillé).
    static func protectCompletely(_ url: URL) {
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: url.path)
    }

    /// Index illisible pour l'instant (iPhone pas encore déverrouillé) : ne pas l'écraser.
    private var indexLocked = false
    private var securing = false
    private var secureFailed = Set<String>()
    private let vaultQueue = DispatchQueue(label: "calculette.recordings.vault", qos: .utility)

    private func load() {
        guard FileManager.default.fileExists(atPath: indexURL.path) else { return }
        guard let data = MediaVault.readSmallFile(indexURL),
              let list = try? JSONDecoder().decode([CameraRecording].self, from: data) else {
            indexLocked = true
            return
        }
        indexLocked = false
        // Ne garder que les enregistrements dont au moins un fichier existe encore
        recordings = list.compactMap { r in
            var r = r
            r.files = r.files.filter { FileManager.default.fileExists(atPath: fileURL($0).path) }
            return r.files.isEmpty ? nil : r
        }
    }

    /// Relit l'index s'il était verrouillé (appelé au retour au premier plan).
    func reloadIfLocked() {
        guard indexLocked else { return }
        load()
        if !indexLocked {
            DispatchQueue.main.async { NotificationCenter.default.post(name: .didUpdateCameraRecordings, object: nil) }
        }
    }

    private func persist() {
        guard !indexLocked else { return }
        if let data = try? JSONEncoder().encode(recordings) {
            // V43.3 : index chiffré (titres, vidéos d'origine…)
            let out = MediaVault.seal(data) ?? data
            try? out.write(to: indexURL, options: [.atomic, .completeFileProtectionUnlessOpen])
        }
        DispatchQueue.main.async {
            NotificationCenter.default.post(name: .didUpdateCameraRecordings, object: nil)
        }
    }

    func fileURL(_ name: String) -> URL { directory.appendingPathComponent(name) }

    func makeFileURL(id: String, tag: String) -> URL {
        // Nom neutre pendant la capture ; chiffré dès la fin de l'enregistrement.
        fileURL("\(MediaVault.opaqueName(for: "\(id)_\(tag)", tag: "cap")).mov")
    }

    // MARK: V43.3 — coffre chiffré

    /// Chiffre (en arrière-plan, un fichier à la fois) les enregistrements encore en clair.
    func secureStoredFiles() {
        guard Thread.isMainThread else {
            DispatchQueue.main.async { [weak self] in self?.secureStoredFiles() }
            return
        }
        guard !securing, !indexLocked, MediaVault.isAvailable else { return }
        if let raw = try? Data(contentsOf: indexURL), !MediaVault.isSealed(raw) { persist() }
        var target: (rid: String, name: String)?
        outer: for r in recordings {
            for f in r.files where !secureFailed.contains(f) {
                let u = fileURL(f)
                if FileManager.default.fileExists(atPath: u.path), !MediaVault.isVaultFile(u) {
                    target = (r.id, f)
                    break outer
                }
            }
        }
        guard let t = target else { return }
        let src = fileURL(t.name)
        let newName = MediaVault.opaqueName(for: t.name, tag: "rec") + ".dat"
        let dest = fileURL(newName)
        if CameraRecordingStore.freeDiskBytes() < CameraRecordingStore.fileSize(src) + 50 * 1024 * 1024 { return }
        securing = true
        var bg = UIBackgroundTaskIdentifier.invalid
        bg = UIApplication.shared.beginBackgroundTask(withName: "vault-rec") {
            UIApplication.shared.endBackgroundTask(bg)
            bg = .invalid
        }
        vaultQueue.async { [weak self] in
            let ok = (try? MediaVault.encryptFile(from: src, to: dest, kind: .mov)) != nil
            DispatchQueue.main.async {
                defer { if bg != .invalid { UIApplication.shared.endBackgroundTask(bg); bg = .invalid } }
                guard let self = self else { return }
                self.securing = false
                if ok, let i = self.recordings.firstIndex(where: { $0.id == t.rid }),
                   let j = self.recordings[i].files.firstIndex(of: t.name) {
                    CameraRecordingStore.protectCompletely(dest)
                    self.recordings[i].files[j] = newName
                    self.recordings[i].bytes = self.recordings[i].files.reduce(Int64(0)) {
                        $0 + CameraRecordingStore.fileSize(self.fileURL($1))
                    }
                    self.persist()
                    try? FileManager.default.removeItem(at: src)
                } else {
                    try? FileManager.default.removeItem(at: dest)
                    if !ok { self.secureFailed.insert(t.name) }
                }
                self.secureStoredFiles()
            }
        }
    }

    func urls(for r: CameraRecording) -> [URL] { r.files.map { fileURL($0) } }

    func recording(id: String) -> CameraRecording? { recordings.first { $0.id == id } }

    func add(_ r: CameraRecording) {
        recordings.insert(r, at: 0)
        persist()
        secureStoredFiles()
    }

    func rename(id: String, to title: String?) {
        guard let i = recordings.firstIndex(where: { $0.id == id }) else { return }
        let trimmed = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        recordings[i].customTitle = (trimmed?.isEmpty ?? true) ? nil : trimmed
        persist()
    }

    func delete(id: String) {
        guard let i = recordings.firstIndex(where: { $0.id == id }) else { return }
        let r = recordings.remove(at: i)
        for u in urls(for: r) { try? FileManager.default.removeItem(at: u) }
        try? FileManager.default.removeItem(at: RecordingComposer.exportCacheURL(for: r))
        thumbCache.removeObject(forKey: r.id as NSString)
        persist()
    }

    func deleteAll() {
        for r in recordings {
            for u in urls(for: r) { try? FileManager.default.removeItem(at: u) }
            try? FileManager.default.removeItem(at: RecordingComposer.exportCacheURL(for: r))
        }
        recordings.removeAll()
        thumbCache.removeAllObjects()
        persist()
    }

    var totalBytes: Int64 { recordings.reduce(0) { $0 + $1.bytes } }

    var summaryText: String {
        let n = recordings.count
        if n == 0 { return "Aucun enregistrement" }
        return "\(n) enregistrement\(n > 1 ? "s" : "") · \(OfflineFormat.bytes(totalBytes))"
    }

    static func fileSize(_ url: URL) -> Int64 {
        let attrs = try? FileManager.default.attributesOfItem(atPath: url.path)
        return (attrs?[.size] as? NSNumber)?.int64Value ?? 0
    }

    func thumbnail(for r: CameraRecording, completion: @escaping (UIImage?) -> Void) {
        if let img = thumbCache.object(forKey: r.id as NSString) {
            completion(img)
            return
        }
        guard let url = urls(for: r).first else { completion(nil); return }
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let gen = AVAssetImageGenerator(asset: VaultPlayback.asset(for: url))
            gen.appliesPreferredTrackTransform = true
            gen.maximumSize = CGSize(width: 320, height: 320)
            let t = CMTime(seconds: min(0.5, max(0, r.duration / 2)), preferredTimescale: 600)
            let img = (try? gen.copyCGImage(at: t, actualTime: nil)).map { UIImage(cgImage: $0) }
            DispatchQueue.main.async {
                if let img = img { self?.thumbCache.setObject(img, forKey: r.id as NSString) }
                completion(img)
            }
        }
    }
}

// MARK: - Hôtes visibles (lecteur, Shorties)

protocol CameraRecorderHost: AnyObject {
    /// L'hôte le plus récent affiché à l'écran reçoit les couches d'aperçu.
    func cameraRecorderAdoptPreviews(_ layers: [AVCaptureDevice.Position: AVCaptureVideoPreviewLayer])
    /// V43 : l'hôte redevient l'écran principal (ex. retour aux Shorties) → il signale sa vidéo.
    func cameraRecorderDidBecomeTop()
}

private struct WeakCameraHost {
    weak var value: CameraRecorderHost?
}

// MARK: - Enregistreur

final class CameraRecorder: NSObject {
    static let shared = CameraRecorder()

    enum State: Equatable { case idle, starting, recording, stopping }

    private(set) var state: State = .idle {
        didSet {
            guard oldValue != state else { return }
            NotificationCenter.default.post(name: .cameraRecorderStateChanged, object: self)
        }
    }
    private(set) var mode: CameraCaptureMode = .front
    private(set) var startDate: Date?
    private(set) var previewLayers: [AVCaptureDevice.Position: AVCaptureVideoPreviewLayer] = [:]
    /// L'aperçu a été masqué temporairement par l'utilisateur (bouton œil).
    var previewHiddenByUser = false {
        didSet { NotificationCenter.default.post(name: .cameraRecorderStateChanged, object: self) }
    }
    /// `true` quand la session audio est en lecture + enregistrement (micro actif).
    private(set) var overridesAudioSession = false
    private(set) var lastSaved: CameraRecording?

    var isActive: Bool { state != .idle }
    var isRecording: Bool { state == .recording }
    var elapsed: TimeInterval { startDate.map { Date().timeIntervalSince($0) } ?? 0 }

    private var session: AVCaptureSession?
    private let sessionQueue = DispatchQueue(label: "calculette.camera.session")
    private let dataQueue = DispatchQueue(label: "calculette.camera.data")

    private final class Track {
        let position: AVCaptureDevice.Position
        let output: AVCaptureVideoDataOutput
        let url: URL
        var writer: AVAssetWriter?
        var videoInput: AVAssetWriterInput?
        var audioInput: AVAssetWriterInput?
        var adaptor: AVAssetWriterInputPixelBufferAdaptor?
        /// Cadre fixe de la vidéo (taille de la 1re image) ; les images tournées y sont redressées.
        var canvas: CGSize = .zero
        var lastPTS: CMTime?
        var composite: CameraCompositeMode = .off
        var failed = false

        init(position: AVCaptureDevice.Position, output: AVCaptureVideoDataOutput, url: URL) {
            self.position = position
            self.output = output
            self.url = url
        }
    }

    // Accédés uniquement sur `dataQueue`
    private var tracks: [Track] = []
    private var audioOutput: AVCaptureAudioDataOutput?
    private var audioSettings: [String: Any]?
    private var accepting = false
    private var dataTap: PlaybackFrameTap?

    private var recordingID = ""
    private var sourceID: String?
    private var sourceTitle: String?
    private var sourceVideo: Video?
    private var pendingStop = false

    // V43 : vidéos d'origine, incrustation, orientation
    private var sources: [RecordingSource] = []
    private var compositeMode: CameraCompositeMode = .off
    /// Lu sur `dataQueue` (objet thread-safe).
    private var playbackTap: PlaybackFrameTap?
    private lazy var frameRenderer = CameraFrameRenderer()
    private let motion = CMMotionManager()
    /// Orientation physique de l'iPhone (accéléromètre), indépendante du verrou de rotation.
    private(set) var deviceOrientation: UIDeviceOrientation = .portrait
    private var captureConnections: [AVCaptureConnection] = []
    /// Orientation de l'interface de l'écran hôte (pour l'aperçu).
    private var previewOrientation: AVCaptureVideoOrientation = .portrait

    private var hosts: [WeakCameraHost] = []
    private var autoStopWork: DispatchWorkItem?

    private override init() {
        super.init()
        let nc = NotificationCenter.default
        nc.addObserver(self, selector: #selector(onMustStop), name: UIApplication.didEnterBackgroundNotification, object: nil)
        nc.addObserver(self, selector: #selector(onMustStop), name: .didEngageAppLock, object: nil)
    }

    // MARK: Hôtes

    func isTopHost(_ host: CameraRecorderHost) -> Bool {
        hosts.last?.value === host
    }

    func hostDidAppear(_ host: CameraRecorderHost) {
        hosts.removeAll { $0.value == nil || $0.value === host }
        hosts.append(WeakCameraHost(value: host))
        autoStopWork?.cancel()
        if isActive, !previewLayers.isEmpty { host.cameraRecorderAdoptPreviews(previewLayers) }
    }

    func hostDidDisappear(_ host: CameraRecorderHost) {
        let wasTop = isTopHost(host)
        hosts.removeAll { $0.value == nil || $0.value === host }
        if wasTop, isActive, let top = hosts.last?.value {
            if !previewLayers.isEmpty { top.cameraRecorderAdoptPreviews(previewLayers) }
            top.cameraRecorderDidBecomeTop()
        }
        guard hosts.isEmpty, state == .recording || state == .starting else { return }
        autoStopWork?.cancel()
        let work = DispatchWorkItem { [weak self] in
            guard let self = self, self.hosts.isEmpty else { return }
            if self.state == .recording {
                self.stop()
            } else if self.state == .starting {
                self.pendingStop = true
            }
        }
        autoStopWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: work)
    }

    @objc private func onMustStop() {
        DispatchQueue.main.async {
            if self.state == .recording { self.stop() } else if self.state == .starting { self.pendingStop = true }
        }
    }

    @objc private func onSessionInterrupted(_ note: Notification) {
        onMustStop()
    }

    // MARK: Démarrage

    /// Démarre l'enregistrement. `completion(nil)` = succès, sinon message d'erreur (français).
    func start(mode requested: CameraCaptureMode,
               sourceID: String?,
               sourceTitle: String?,
               sourceVideo: Video?,
               player: AVPlayer? = nil,
               completion: @escaping (String?) -> Void) {
        guard state == .idle else { completion(nil); return }
        if CameraRecordingStore.freeDiskBytes() < CameraRecorder.minFreeBytesToStart {
            completion("Espace de stockage insuffisant pour filmer (moins de 500 Mo libres).")
            return
        }
        if requested == .both && !CameraCaptureMode.isMultiCamSupported {
            completion("Filmer avec les deux caméras en même temps n'est pas pris en charge sur cet iPhone (iPhone XS / XR ou plus récent).")
            return
        }
        state = .starting
        pendingStop = false
        previewHiddenByUser = false
        self.sourceID = sourceID
        self.sourceTitle = sourceTitle
        self.sourceVideo = sourceVideo
        sources = []
        if sourceID != nil || sourceTitle != nil {
            sources = [RecordingSource(videoID: sourceID, title: sourceTitle, video: sourceVideo, offset: 0)]
        }
        compositeMode = AppSettings.shared.cameraCompositeMode
        if compositeMode != .off {
            let tap = PlaybackFrameTap()
            tap.follow(player)
            playbackTap = tap
        } else {
            playbackTap = nil
        }
        startOrientationTracking()
        let wantAudio = AppSettings.shared.cameraRecordAudio
        requestAccess(audio: wantAudio) { [weak self] videoOK, audioOK in
            guard let self = self else { return }
            guard videoOK else {
                self.state = .idle
                self.endStartFailure()
                completion("Accès à la caméra refusé. Autorisez-le dans Réglages › calcul'ette › Appareil photo.")
                return
            }
            if wantAudio && !audioOK {
                completion("Micro refusé : la vidéo sera enregistrée sans le son.")
            }
            self.configureAndStart(mode: requested, audio: wantAudio && audioOK, completion: completion)
        }
    }

    private func requestAccess(audio: Bool, completion: @escaping (Bool, Bool) -> Void) {
        func ask(_ type: AVMediaType, _ done: @escaping (Bool) -> Void) {
            switch AVCaptureDevice.authorizationStatus(for: type) {
            case .authorized:
                done(true)
            case .notDetermined:
                AVCaptureDevice.requestAccess(for: type) { ok in
                    DispatchQueue.main.async { done(ok) }
                }
            default:
                done(false)
            }
        }
        ask(.video) { v in
            guard v, audio else { completion(v, false); return }
            ask(.audio) { a in completion(v, a) }
        }
    }

    private func configureAndStart(mode: CameraCaptureMode, audio: Bool, completion: @escaping (String?) -> Void) {
        let multi = mode == .both
        let session: AVCaptureSession = multi ? AVCaptureMultiCamSession() : AVCaptureSession()
        session.automaticallyConfiguresApplicationAudioSession = false

        var builtLayers: [AVCaptureDevice.Position: AVCaptureVideoPreviewLayer] = [:]
        if AppSettings.shared.cameraShowPreview {
            for p in mode.positions {
                let l = AVCaptureVideoPreviewLayer(sessionWithNoConnection: session)
                l.videoGravity = .resizeAspectFill
                builtLayers[p] = l
            }
        }
        let layers = builtLayers
        if audio { activateRecordAudioSession() }

        let id = UUID().uuidString
        let quality = AppSettings.shared.cameraQuality
        let mirror = AppSettings.shared.cameraMirrorFront
        let store = CameraRecordingStore.shared
        let captureOrientation = CameraRecorder.captureOrientation(for: deviceOrientation)
        let previewOrient = previewOrientation
        let tap = playbackTap
        let composite = compositeMode

        sessionQueue.async { [self] in
            var newTracks: [Track] = []
            var audioOut: AVCaptureAudioDataOutput?
            var error: String?
            var connections: [AVCaptureConnection] = []

            session.beginConfiguration()
            if !multi {
                let preset: AVCaptureSession.Preset = quality >= 1080 ? .hd1920x1080 : .hd1280x720
                if session.canSetSessionPreset(preset) { session.sessionPreset = preset }
            }

            for p in mode.positions {
                let name = p == .front ? "avant" : "arrière"
                guard let device = AVCaptureDevice.default(.builtInWideAngleCamera, for: .video, position: p) else {
                    error = "Caméra \(name) introuvable."
                    break
                }
                if multi { CameraRecorder.applyMultiCamFormat(device, targetWidth: 1280) }
                guard let input = try? AVCaptureDeviceInput(device: device), session.canAddInput(input) else {
                    error = "Impossible d'ouvrir la caméra \(name)."
                    break
                }
                session.addInputWithNoConnections(input)
                guard let port = input.ports.first(where: { $0.mediaType == .video }) else {
                    error = "Caméra \(name) indisponible."
                    break
                }

                let output = AVCaptureVideoDataOutput()
                output.alwaysDiscardsLateVideoFrames = true
                output.videoSettings = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA]
                output.setSampleBufferDelegate(self, queue: dataQueue)
                guard session.canAddOutput(output) else {
                    error = "Sortie vidéo indisponible (caméra \(name))."
                    break
                }
                session.addOutputWithNoConnections(output)
                let conn = AVCaptureConnection(inputPorts: [port], output: output)
                guard session.canAddConnection(conn) else {
                    error = "Connexion impossible à la caméra \(name)."
                    break
                }
                session.addConnection(conn)
                // V43 : l'image suit l'orientation physique → toujours droite.
                if conn.isVideoOrientationSupported { conn.videoOrientation = captureOrientation }
                connections.append(conn)
                if p == .front, conn.isVideoMirroringSupported {
                    conn.automaticallyAdjustsVideoMirroring = false
                    conn.isVideoMirrored = mirror
                }

                if let layer = layers[p] {
                    let pc = AVCaptureConnection(inputPort: port, videoPreviewLayer: layer)
                    if session.canAddConnection(pc) {
                        session.addConnection(pc)
                        if pc.isVideoOrientationSupported { pc.videoOrientation = previewOrient }
                        if p == .front, pc.isVideoMirroringSupported {
                            pc.automaticallyAdjustsVideoMirroring = false
                            pc.isVideoMirrored = true
                        }
                    }
                }
                let track = Track(position: p, output: output,
                                  url: store.makeFileURL(id: id, tag: p == .front ? "front" : "back"))
                // Incrustation de la vidéo regardée : seulement sur la piste principale.
                track.composite = (newTracks.isEmpty && tap != nil) ? composite : .off
                newTracks.append(track)
            }

            if error == nil, audio,
               let mic = AVCaptureDevice.default(for: .audio),
               let micInput = try? AVCaptureDeviceInput(device: mic),
               session.canAddInput(micInput) {
                session.addInputWithNoConnections(micInput)
                let ports = micInput.ports.filter { $0.mediaType == .audio }
                let port = ports.first(where: { $0.sourceDevicePosition == .unspecified }) ?? ports.first
                let out = AVCaptureAudioDataOutput()
                if let port = port, session.canAddOutput(out) {
                    session.addOutputWithNoConnections(out)
                    let ac = AVCaptureConnection(inputPorts: [port], output: out)
                    if session.canAddConnection(ac) {
                        session.addConnection(ac)
                        out.setSampleBufferDelegate(self, queue: dataQueue)
                        audioOut = out
                    }
                }
            }
            session.commitConfiguration()

            if error == nil, multi, let ms = session as? AVCaptureMultiCamSession, ms.hardwareCost > 1.0 {
                session.beginConfiguration()
                for input in session.inputs.compactMap({ $0 as? AVCaptureDeviceInput }) where input.device.hasMediaType(.video) {
                    CameraRecorder.applyMultiCamFormat(input.device, targetWidth: 640)
                }
                session.commitConfiguration()
                if ms.hardwareCost > 1.0 {
                    error = "Cet iPhone ne peut pas filmer avec les deux caméras en ce moment."
                }
            }

            if let error = error {
                DispatchQueue.main.async {
                    self.state = .idle
                    self.endStartFailure()
                    if audio { self.restorePlaybackAudioSession() }
                    completion(error)
                }
                return
            }

            let aSettings = audioOut?.recommendedAudioSettingsForAssetWriter(writingTo: .mov) as? [String: Any]
            dataQueue.sync {
                self.tracks = newTracks
                self.audioOutput = audioOut
                self.audioSettings = aSettings
                self.dataTap = tap
                self.accepting = true
            }
            self.captureConnections = connections
            session.startRunning()
            let running = session.isRunning

            DispatchQueue.main.async {
                guard running else {
                    self.dataQueue.async {
                        self.accepting = false
                        self.tracks = []
                        self.audioOutput = nil
                        self.dataTap = nil
                    }
                    self.sessionQueue.async { self.captureConnections = [] }
                    self.state = .idle
                    self.endStartFailure()
                    if audio { self.restorePlaybackAudioSession() }
                    completion("La caméra n'a pas pu démarrer.")
                    return
                }
                self.session = session
                self.mode = mode
                self.recordingID = id
                self.previewLayers = layers
                self.startDate = Date()
                let nc = NotificationCenter.default
                nc.addObserver(self, selector: #selector(self.onSessionInterrupted(_:)),
                               name: CameraRecorder.sessionInterrupted, object: session)
                nc.addObserver(self, selector: #selector(self.onSessionInterrupted(_:)),
                               name: CameraRecorder.sessionRuntimeError, object: session)
                self.state = .recording
                self.startWatchdog()
                // L'orientation a pu changer pendant le démarrage.
                self.applyCaptureOrientation()
                if let top = self.hosts.last?.value, !layers.isEmpty {
                    top.cameraRecorderAdoptPreviews(layers)
                }
                completion(nil)
                if self.pendingStop || self.hosts.isEmpty {
                    self.pendingStop = false
                    self.stop()
                }
            }
        }
    }

    /// Choisit un format compatible multi-caméras proche de la largeur demandée (30 i/s).
    private static func applyMultiCamFormat(_ device: AVCaptureDevice, targetWidth: Int32) {
        let candidates = device.formats.filter { $0.isMultiCamSupported }
        func score(_ f: AVCaptureDevice.Format) -> Int32 {
            let d = CMVideoFormatDescriptionGetDimensions(f.formatDescription)
            let sub = CMFormatDescriptionGetMediaSubType(f.formatDescription)
            let pixelPenalty: Int32 = (sub == kCVPixelFormatType_420YpCbCr8BiPlanarVideoRange) ? 0 : 5000
            let fpsPenalty: Int32 = f.videoSupportedFrameRateRanges.contains { $0.maxFrameRate >= 30 } ? 0 : 10000
            return abs(d.width - targetWidth) + pixelPenalty + fpsPenalty
        }
        guard let best = candidates.min(by: { score($0) < score($1) }) else { return }
        do {
            try device.lockForConfiguration()
            device.activeFormat = best
            if best.videoSupportedFrameRateRanges.contains(where: { $0.maxFrameRate >= 30 && $0.minFrameRate <= 30 }) {
                device.activeVideoMinFrameDuration = CMTime(value: 1, timescale: 30)
                device.activeVideoMaxFrameDuration = CMTime(value: 1, timescale: 30)
            }
            device.unlockForConfiguration()
        } catch {}
    }

    // MARK: V43 — vidéos d'origine & incrustation

    /// Note la vidéo affichée (appelé par l'écran hôte quand la vidéo change).
    func noteSource(id: String?, title: String?, video: Video?) {
        guard state == .starting || state == .recording else { return }
        guard id != nil || title != nil else { return }
        if let last = sources.last {
            if let id = id, last.videoID == id { return }
            if id == nil, last.videoID == nil, last.title == title { return }
        }
        guard sources.count < 300 else { return }
        let offset = state == .recording ? elapsed : 0
        sources.append(RecordingSource(videoID: id, title: title, video: video, offset: offset))
        if sourceID == nil && sourceTitle == nil {
            sourceID = id
            sourceTitle = title
            sourceVideo = video
        }
    }

    /// Lecteur dont les images sont incrustées (suit automatiquement les changements de vidéo).
    func followPlayback(_ player: AVPlayer?) {
        guard isActive, let tap = playbackTap, let player = player else { return }
        tap.follow(player)
    }

    /// Nombre de vidéos lues depuis le début de l'enregistrement en cours.
    var currentSourceCount: Int { sources.count }

    // MARK: V43 — orientation (image toujours droite)

    /// Orientation de capture correspondant à l'orientation physique de l'appareil.
    static func captureOrientation(for d: UIDeviceOrientation) -> AVCaptureVideoOrientation {
        switch d {
        case .landscapeLeft: return .landscapeRight
        case .landscapeRight: return .landscapeLeft
        case .portraitUpsideDown: return .portraitUpsideDown
        default: return .portrait
        }
    }

    static func videoOrientation(for io: UIInterfaceOrientation) -> AVCaptureVideoOrientation {
        switch io {
        case .landscapeLeft: return .landscapeLeft
        case .landscapeRight: return .landscapeRight
        case .portraitUpsideDown: return .portraitUpsideDown
        default: return .portrait
        }
    }

    private static func currentInterfaceOrientation() -> UIInterfaceOrientation {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        let scene = scenes.first { $0.activationState == .foregroundActive } ?? scenes.first
        return scene?.interfaceOrientation ?? .portrait
    }

    private func startOrientationTracking() {
        let d = UIDevice.current.orientation
        if d.isPortrait || d.isLandscape {
            deviceOrientation = d
        } else {
            switch CameraRecorder.currentInterfaceOrientation() {
            case .landscapeLeft: deviceOrientation = .landscapeRight
            case .landscapeRight: deviceOrientation = .landscapeLeft
            case .portraitUpsideDown: deviceOrientation = .portraitUpsideDown
            default: deviceOrientation = .portrait
            }
        }
        if let a = motion.accelerometerData?.acceleration, let o = CameraRecorder.orientation(from: a) {
            deviceOrientation = o
        }
        guard motion.isAccelerometerAvailable, !motion.isAccelerometerActive else { return }
        motion.accelerometerUpdateInterval = 0.2
        motion.startAccelerometerUpdates(to: .main) { [weak self] data, _ in
            guard let self = self, let a = data?.acceleration,
                  let o = CameraRecorder.orientation(from: a), o != self.deviceOrientation else { return }
            self.deviceOrientation = o
            self.applyCaptureOrientation()
        }
    }

    private func stopOrientationTracking() {
        if motion.isAccelerometerActive { motion.stopAccelerometerUpdates() }
    }

    /// Seuils avec zone morte : à plat ou en diagonale, on garde l'orientation précédente.
    private static func orientation(from a: CMAcceleration) -> UIDeviceOrientation? {
        if abs(a.z) > 0.85 { return nil }
        if a.x >= 0.7 { return .landscapeRight }
        if a.x <= -0.7 { return .landscapeLeft }
        if a.y <= -0.7 { return .portrait }
        if a.y >= 0.7 { return .portraitUpsideDown }
        return nil
    }

    private func applyCaptureOrientation() {
        guard isActive else { return }
        let target = CameraRecorder.captureOrientation(for: deviceOrientation)
        sessionQueue.async {
            for c in self.captureConnections where c.isVideoOrientationSupported && c.videoOrientation != target {
                c.videoOrientation = target
            }
        }
    }

    /// L'écran hôte a tourné : l'aperçu suit l'interface (l'enregistrement, lui, suit l'iPhone).
    func setPreviewOrientation(_ io: UIInterfaceOrientation) {
        let o = CameraRecorder.videoOrientation(for: io)
        previewOrientation = o
        for l in previewLayers.values {
            if let c = l.connection, c.isVideoOrientationSupported, c.videoOrientation != o {
                c.videoOrientation = o
            }
        }
    }

    /// Nettoyage quand le démarrage échoue.
    private func endStartFailure() {
        stopOrientationTracking()
        playbackTap?.stop()
        playbackTap = nil
        sources = []
    }

    // MARK: Arrêt

    func stop() {
        guard state == .recording else { return }
        state = .stopping
        watchdog?.invalidate()
        watchdog = nil
        let duration = elapsed
        let id = recordingID
        let mode = self.mode
        let session = self.session
        let srcID = sourceID, srcTitle = sourceTitle, srcVideo = sourceVideo
        let srcList = sources
        let compositeUsed = playbackTap != nil ? compositeMode : .off
        stopOrientationTracking()
        NotificationCenter.default.removeObserver(self, name: CameraRecorder.sessionInterrupted, object: nil)
        NotificationCenter.default.removeObserver(self, name: CameraRecorder.sessionRuntimeError, object: nil)

        dataQueue.async {
            self.accepting = false
            let tracks = self.tracks
            let group = DispatchGroup()
            for t in tracks {
                if let w = t.writer, w.status == .writing {
                    t.videoInput?.markAsFinished()
                    t.audioInput?.markAsFinished()
                    group.enter()
                    w.finishWriting { group.leave() }
                } else {
                    t.writer?.cancelWriting()
                    try? FileManager.default.removeItem(at: t.url)
                }
            }
            group.notify(queue: .main) {
                self.sessionQueue.async {
                    session?.stopRunning()
                    self.captureConnections = []
                }
                self.dataQueue.async {
                    self.tracks = []
                    self.audioOutput = nil
                    self.audioSettings = nil
                    self.dataTap = nil
                }
                self.playbackTap?.stop()
                self.playbackTap = nil

                let done = tracks.filter { $0.writer?.status == .completed }
                let ordered = done.filter { $0.position == .back } + done.filter { $0.position != .back }
                for t in tracks where t.writer?.status == .failed {
                    try? FileManager.default.removeItem(at: t.url)
                }

                var saved: CameraRecording?
                if !ordered.isEmpty {
                    for t in ordered { CameraRecordingStore.protectCompletely(t.url) }
                    let bytes = ordered.reduce(Int64(0)) { $0 + CameraRecordingStore.fileSize($1.url) }
                    let rec = CameraRecording(
                        id: id,
                        createdAt: Date().addingTimeInterval(-duration),
                        duration: duration,
                        mode: mode,
                        files: ordered.map { $0.url.lastPathComponent },
                        bytes: bytes,
                        customTitle: nil,
                        sourceVideoID: srcID,
                        sourceTitle: srcTitle,
                        sourceVideo: srcVideo,
                        sources: srcList.isEmpty ? nil : srcList,
                        composite: compositeUsed == .off ? nil : compositeUsed.rawValue
                    )
                    CameraRecordingStore.shared.add(rec)
                    saved = rec
                }

                for l in self.previewLayers.values { l.removeFromSuperlayer() }
                self.previewLayers = [:]
                self.session = nil
                self.startDate = nil
                if self.overridesAudioSession { self.restorePlaybackAudioSession() }
                self.lastSaved = saved
                self.state = .idle
                self.announce(saved)
            }
        }
    }

    private func announce(_ rec: CameraRecording?) {
        guard let rec = rec else {
            TopBannerCenter.shared.show(
                id: "camera-recording",
                style: .warning,
                title: "Enregistrement non sauvegardé",
                message: "La vidéo était trop courte ou la caméra a été interrompue.",
                actions: [],
                autoHide: 4
            )
            return
        }
        ThemeManager.shared.notificationHaptic(.success)
        TopBannerCenter.shared.show(
            id: "camera-recording",
            style: .success,
            title: "Enregistrement sauvegardé",
            message: "\(rec.mode.title) · \(OfflineFormat.time(rec.duration)) — Compte › Mes enregistrements",
            actions: [
                TopBannerCenter.Action(title: "Voir") {
                    CameraRecordingsViewController.presentFromTop()
                }
            ],
            autoHide: 5
        )
    }

    // MARK: Session audio

    private func activateRecordAudioSession() {
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .mixWithOthers, .allowBluetoothA2DP])
        try? s.setActive(true)
        overridesAudioSession = true
    }

    private func restorePlaybackAudioSession() {
        overridesAudioSession = false
        let s = AVAudioSession.sharedInstance()
        try? s.setCategory(.playback, mode: .moviePlayback)
        try? s.setActive(true)
    }

    /// Garde-fous : espace disque minimal et durée maximale d'un enregistrement.
    static let minFreeBytesToStart: Int64 = 500 * 1024 * 1024
    static let minFreeBytesWhileRecording: Int64 = 250 * 1024 * 1024
    static let maxDuration: TimeInterval = 60 * 60

    private var watchdog: Timer?

    private func startWatchdog() {
        watchdog?.invalidate()
        let t = Timer(timeInterval: 10, repeats: true) { [weak self] _ in
            guard let self = self, self.state == .recording else { return }
            if CameraRecordingStore.freeDiskBytes() < CameraRecorder.minFreeBytesWhileRecording {
                self.stop()
            } else if self.elapsed >= CameraRecorder.maxDuration {
                self.stop()
            }
        }
        RunLoop.main.add(t, forMode: .common)
        watchdog = t
    }

    private static let sessionInterrupted = Notification.Name("AVCaptureSessionWasInterruptedNotification")
    private static let sessionRuntimeError = Notification.Name("AVCaptureSessionRuntimeErrorNotification")

    private static let fallbackAudioSettings: [String: Any] = [
        AVFormatIDKey: kAudioFormatMPEG4AAC,
        AVNumberOfChannelsKey: 1,
        AVSampleRateKey: 44100,
        AVEncoderBitRateKey: 96000
    ]
}

// MARK: - Écriture des images (dataQueue)

extension CameraRecorder: AVCaptureVideoDataOutputSampleBufferDelegate, AVCaptureAudioDataOutputSampleBufferDelegate {
    func captureOutput(_ output: AVCaptureOutput, didOutput sampleBuffer: CMSampleBuffer, from connection: AVCaptureConnection) {
        guard accepting else { return }
        if let ao = audioOutput, output === ao {
            for t in tracks {
                guard let w = t.writer, w.status == .writing,
                      let ai = t.audioInput, ai.isReadyForMoreMediaData else { continue }
                ai.append(sampleBuffer)
            }
            return
        }
        guard let t = tracks.first(where: { $0.output === output }), !t.failed else { return }
        if t.writer == nil { startWriter(t, with: sampleBuffer) }
        guard let w = t.writer, let vi = t.videoInput, let adaptor = t.adaptor else { return }
        if w.status == .failed {
            t.failed = true
            return
        }
        guard w.status == .writing, vi.isReadyForMoreMediaData,
              let pb = CMSampleBufferGetImageBuffer(sampleBuffer) else { return }
        let pts = CMSampleBufferGetPresentationTimeStamp(sampleBuffer)
        if let last = t.lastPTS, CMTimeCompare(pts, last) <= 0 { return }

        let overlay: CVPixelBuffer? = (t.composite != .off) ? dataTap?.latestFrame() : nil
        let sameSize = CVPixelBufferGetWidth(pb) == Int(t.canvas.width)
            && CVPixelBufferGetHeight(pb) == Int(t.canvas.height)
        let frame: CVPixelBuffer?
        if sameSize && overlay == nil {
            frame = pb
        } else {
            frame = frameRenderer.render(camera: pb, canvas: t.canvas, overlay: overlay,
                                         mode: t.composite, pool: adaptor.pixelBufferPool)
        }
        if let frame = frame, adaptor.append(frame, withPresentationTime: pts) {
            t.lastPTS = pts
        }
    }

    private func startWriter(_ t: Track, with sb: CMSampleBuffer) {
        guard let pb = CMSampleBufferGetImageBuffer(sb) else { return }
        let w = CVPixelBufferGetWidth(pb)
        let h = CVPixelBufferGetHeight(pb)
        try? FileManager.default.removeItem(at: t.url)
        guard let writer = try? AVAssetWriter(outputURL: t.url, fileType: .mov) else {
            t.failed = true
            return
        }
        let bitrate = max(2_500_000, w * h * 5)
        let vs: [String: Any] = [
            AVVideoCodecKey: AVVideoCodecType.h264,
            AVVideoWidthKey: w,
            AVVideoHeightKey: h,
            AVVideoCompressionPropertiesKey: [
                AVVideoAverageBitRateKey: bitrate,
                AVVideoExpectedSourceFrameRateKey: 30,
                AVVideoMaxKeyFrameIntervalKey: 60
            ]
        ]
        let vi = AVAssetWriterInput(mediaType: .video, outputSettings: vs)
        vi.expectsMediaDataInRealTime = true
        guard writer.canAdd(vi) else {
            t.failed = true
            return
        }
        writer.add(vi)
        let adaptor = AVAssetWriterInputPixelBufferAdaptor(
            assetWriterInput: vi,
            sourcePixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                kCVPixelBufferWidthKey as String: w,
                kCVPixelBufferHeightKey as String: h,
                kCVPixelBufferIOSurfacePropertiesKey as String: [String: Any]()
            ]
        )
        t.canvas = CGSize(width: w, height: h)
        if audioOutput != nil {
            let settings = audioSettings ?? CameraRecorder.fallbackAudioSettings
            if writer.canApply(outputSettings: settings, forMediaType: .audio) {
                let ai = AVAssetWriterInput(mediaType: .audio, outputSettings: settings)
                ai.expectsMediaDataInRealTime = true
                if writer.canAdd(ai) {
                    writer.add(ai)
                    t.audioInput = ai
                }
            }
        }
        guard writer.startWriting() else {
            t.failed = true
            return
        }
        writer.startSession(atSourceTime: CMSampleBufferGetPresentationTimeStamp(sb))
        t.writer = writer
        t.videoInput = vi
        t.adaptor = adaptor
    }
}

// MARK: - V43 : images de la vidéo regardée

/// Récupère les images de la vidéo en cours de lecture (AVPlayerItemVideoOutput), y compris
/// quand on passe d'un Shortie à l'autre. `latestFrame()` est appelé depuis la file caméra.
final class PlaybackFrameTap {
    private let lock = NSLock()
    private var output: AVPlayerItemVideoOutput?
    private weak var item: AVPlayerItem?
    private weak var player: AVPlayer?
    private var lastBuffer: CVPixelBuffer?
    private var observation: NSKeyValueObservation?

    /// Thread principal.
    func follow(_ newPlayer: AVPlayer?) {
        if let p = newPlayer, p === player, observation != nil { return }
        observation?.invalidate()
        observation = nil
        player = newPlayer
        guard let p = newPlayer else {
            attach(nil)
            return
        }
        observation = p.observe(\.currentItem, options: [.initial, .new]) { [weak self] observed, _ in
            let current = observed.currentItem
            if Thread.isMainThread {
                self?.attach(current)
            } else {
                DispatchQueue.main.async { self?.attach(current) }
            }
        }
    }

    func stop() {
        observation?.invalidate()
        observation = nil
        player = nil
        attach(nil)
        lock.lock()
        lastBuffer = nil
        lock.unlock()
    }

    private func attach(_ newItem: AVPlayerItem?) {
        lock.lock()
        let oldItem = item
        let oldOutput = output
        lock.unlock()
        if newItem === oldItem, newItem != nil { return }
        if let o = oldOutput, let it = oldItem, it.outputs.contains(o) { it.remove(o) }
        var newOutput: AVPlayerItemVideoOutput?
        if let it = newItem {
            let o = AVPlayerItemVideoOutput(pixelBufferAttributes: [
                kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA
            ])
            o.suppressesPlayerRendering = false
            it.add(o)
            newOutput = o
        }
        lock.lock()
        item = newItem
        output = newOutput
        lock.unlock()
    }

    /// Dernière image affichée (la précédente est conservée si la vidéo est en pause / charge).
    func latestFrame() -> CVPixelBuffer? {
        lock.lock()
        defer { lock.unlock() }
        if let o = output {
            let t = o.itemTime(forHostTime: CACurrentMediaTime())
            if t.isValid, o.hasNewPixelBuffer(forItemTime: t),
               let pb = o.copyPixelBuffer(forItemTime: t, itemTimeForDisplay: nil) {
                lastBuffer = pb
            }
        }
        return lastBuffer
    }
}

// MARK: - V43 : rendu des images (redressement + incrustation)

/// Compose chaque image dans le cadre fixe de l'enregistrement (Core Image, GPU).
final class CameraFrameRenderer {
    private let context = CIContext(options: [.cacheIntermediates: false])
    private let colorSpace = CGColorSpaceCreateDeviceRGB()

    func render(camera: CVPixelBuffer, canvas: CGSize, overlay: CVPixelBuffer?,
                mode: CameraCompositeMode, pool: CVPixelBufferPool?) -> CVPixelBuffer? {
        guard let pool = pool, canvas.width > 0, canvas.height > 0 else { return nil }
        var out: CVPixelBuffer?
        guard CVPixelBufferPoolCreatePixelBuffer(kCFAllocatorDefault, pool, &out) == kCVReturnSuccess,
              let dst = out else { return nil }
        let rect = CGRect(origin: .zero, size: canvas)
        let cam = CIImage(cvPixelBuffer: camera)
        let margin = (min(canvas.width, canvas.height) * 0.04).rounded()

        var image: CIImage
        if let ov = overlay, mode == .reaction {
            // Vidéo regardée en grand, caméra en vignette (bas droite).
            let video = CIImage(cvPixelBuffer: ov)
            image = Self.fitWithBlur(video, in: rect)
            let size = Self.insetSize(aspect: cam.extent.width / max(1, cam.extent.height), canvas: canvas, areaRatio: 0.09)
            let r = CGRect(x: canvas.width - margin - size.width, y: margin, width: size.width, height: size.height)
            image = Self.rounded(Self.fill(cam, into: r), rect: r, radius: margin * 0.8).composited(over: image)
        } else {
            // Caméra en grand (redressée si l'iPhone a tourné).
            let sameAspect = abs(cam.extent.width / max(1, cam.extent.height) - canvas.width / canvas.height) < 0.02
            image = sameAspect ? Self.fill(cam, into: rect) : Self.fitWithBlur(cam, in: rect)
            if let ov = overlay, mode == .inset {
                let video = CIImage(cvPixelBuffer: ov)
                let size = Self.insetSize(aspect: video.extent.width / max(1, video.extent.height), canvas: canvas, areaRatio: 0.12)
                let r = CGRect(x: margin, y: canvas.height - margin * 2.5 - size.height, width: size.width, height: size.height)
                image = Self.rounded(Self.fill(video, into: r), rect: r, radius: margin * 0.6).composited(over: image)
            }
        }
        context.render(image.cropped(to: rect), to: dst, bounds: rect, colorSpace: colorSpace)
        return dst
    }

    private static func insetSize(aspect: CGFloat, canvas: CGSize, areaRatio: CGFloat) -> CGSize {
        let a = max(0.3, min(3.0, aspect.isFinite ? aspect : 16.0 / 9.0))
        let area = canvas.width * canvas.height * areaRatio
        var w = (area * a).squareRoot()
        var h = w / a
        let maxW = canvas.width * 0.6, maxH = canvas.height * 0.45
        if w > maxW { w = maxW; h = w / a }
        if h > maxH { h = maxH; w = h * a }
        // Dimensions paires (évite les bords flous)
        return CGSize(width: (w / 2).rounded() * 2, height: (h / 2).rounded() * 2)
    }

    /// Remplit `rect` (recadrage centré).
    private static func fill(_ img: CIImage, into rect: CGRect) -> CIImage {
        let e = img.extent
        guard e.width > 0, e.height > 0 else { return img }
        let scale = max(rect.width / e.width, rect.height / e.height)
        let scaled = img.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale)))
        let dx = rect.midX - e.width * scale / 2
        let dy = rect.midY - e.height * scale / 2
        return scaled.transformed(by: CGAffineTransform(translationX: dx, y: dy)).cropped(to: rect)
    }

    /// Tient entièrement dans `rect`.
    private static func fit(_ img: CIImage, into rect: CGRect) -> CIImage {
        let e = img.extent
        guard e.width > 0, e.height > 0 else { return img }
        let scale = min(rect.width / e.width, rect.height / e.height)
        let scaled = img.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY)
            .concatenating(CGAffineTransform(scaleX: scale, y: scale)))
        let dx = rect.midX - e.width * scale / 2
        let dy = rect.midY - e.height * scale / 2
        return scaled.transformed(by: CGAffineTransform(translationX: dx, y: dy))
    }

    /// Image entière + même image floutée et assombrie en fond (pas de bandes noires).
    private static func fitWithBlur(_ img: CIImage, in rect: CGRect) -> CIImage {
        let small = CGRect(x: 0, y: 0, width: max(2, rect.width / 6), height: max(2, rect.height / 6))
        let bg = fill(img, into: small)
            .clampedToExtent()
            .applyingGaussianBlur(sigma: 5)
            .cropped(to: small)
            .applyingFilter("CIColorControls", parameters: [
                kCIInputBrightnessKey: -0.18,
                kCIInputSaturationKey: 1.15
            ])
            .transformed(by: CGAffineTransform(scaleX: rect.width / small.width, y: rect.height / small.height))
            .transformed(by: CGAffineTransform(translationX: rect.minX, y: rect.minY))
            .cropped(to: rect)
        let base = CIImage(color: CIColor(red: 0, green: 0, blue: 0)).cropped(to: rect)
        return fit(img, into: rect).composited(over: bg.composited(over: base))
    }

    /// Coins arrondis + fin liseré blanc.
    private static func rounded(_ img: CIImage, rect: CGRect, radius: CGFloat) -> CIImage {
        guard let mask = CIFilter(name: "CIRoundedRectangleGenerator", parameters: [
            "inputExtent": CIVector(cgRect: rect),
            "inputRadius": radius,
            "inputColor": CIColor(red: 1, green: 1, blue: 1)
        ])?.outputImage else { return img }
        let clipped = img.applyingFilter("CIBlendWithMask", parameters: [
            kCIInputBackgroundImageKey: CIImage.empty(),
            kCIInputMaskImageKey: mask
        ])
        let border = rect.insetBy(dx: -3, dy: -3)
        guard let frame = CIFilter(name: "CIRoundedRectangleGenerator", parameters: [
            "inputExtent": CIVector(cgRect: border),
            "inputRadius": radius + 3,
            "inputColor": CIColor(red: 1, green: 1, blue: 1, alpha: 0.85)
        ])?.outputImage else { return clipped }
        return clipped.composited(over: frame)
    }
}

// MARK: - Lecture / export « deux caméras »

enum RecordingComposer {
    struct Prepared {
        let asset: AVAsset
        let video: AVVideoComposition?
        /// Copies déchiffrées temporaires à supprimer après usage.
        let temps: [URL]
    }

    /// Copies lisibles par AVFoundation (fichiers chiffrés → copie temporaire déchiffrée).
    private static func plainFiles(for r: CameraRecording) -> (urls: [URL], temps: [URL]) {
        var urls: [URL] = []
        var temps: [URL] = []
        for u in CameraRecordingStore.shared.urls(for: r) {
            if MediaVault.isVaultFile(u) {
                guard let t = try? MediaVault.decryptToTemporary(u, name: "tmp_" + String(UUID().uuidString.prefix(8))) else { continue }
                CameraRecordingStore.protectCompletely(t)
                urls.append(t)
                temps.append(t)
            } else {
                urls.append(u)
            }
        }
        return (urls, temps)
    }

    static func removeTemps(_ temps: [URL]) {
        for t in temps { try? FileManager.default.removeItem(at: t) }
    }

    /// V43.3 : prépare la lecture. Une caméra → déchiffrement à la volée (rien en clair sur
    /// le disque). Deux caméras → copies temporaires déchiffrées (supprimées à la fermeture).
    static func prepare(for r: CameraRecording, completion: @escaping (Prepared?) -> Void) {
        let urls = CameraRecordingStore.shared.urls(for: r)
        guard let first = urls.first else { completion(nil); return }
        if urls.count < 2 {
            completion(Prepared(asset: VaultPlayback.asset(for: first), video: nil, temps: []))
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let plain = plainFiles(for: r)
            let c = composition(urls: plain.urls)
            DispatchQueue.main.async {
                guard let c = c else { removeTemps(plain.temps); completion(nil); return }
                completion(Prepared(asset: c.asset, video: c.video, temps: plain.temps))
            }
        }
    }

    /// Asset prêt à lire. Deux caméras → composition arrière plein écran + avant en incrustation.
    static func composition(urls: [URL]) -> (asset: AVAsset, video: AVVideoComposition?)? {
        guard let first = urls.first else { return nil }
        let main = AVURLAsset(url: first)
        guard urls.count >= 2 else { return (main, nil) }
        let pip = AVURLAsset(url: urls[1])
        guard let mv = main.tracks(withMediaType: .video).first,
              let pv = pip.tracks(withMediaType: .video).first else { return (main, nil) }

        let comp = AVMutableComposition()
        let dur = CMTimeMinimum(mv.timeRange.duration, pv.timeRange.duration)
        guard dur.seconds > 0,
              let ct1 = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid),
              let ct2 = comp.addMutableTrack(withMediaType: .video, preferredTrackID: kCMPersistentTrackID_Invalid) else {
            return (main, nil)
        }
        do {
            try ct1.insertTimeRange(CMTimeRange(start: mv.timeRange.start, duration: dur), of: mv, at: .zero)
            try ct2.insertTimeRange(CMTimeRange(start: pv.timeRange.start, duration: dur), of: pv, at: .zero)
        } catch {
            return (main, nil)
        }
        if let at = main.tracks(withMediaType: .audio).first ?? pip.tracks(withMediaType: .audio).first,
           let ca = comp.addMutableTrack(withMediaType: .audio, preferredTrackID: kCMPersistentTrackID_Invalid) {
            let ad = CMTimeMinimum(dur, at.timeRange.duration)
            try? ca.insertTimeRange(CMTimeRange(start: at.timeRange.start, duration: ad), of: at, at: .zero)
        }

        let ms = mv.naturalSize.applying(mv.preferredTransform)
        let renderSize = CGSize(width: abs(ms.width), height: abs(ms.height))
        let ps = pv.naturalSize.applying(pv.preferredTransform)
        let pipSize = CGSize(width: abs(ps.width), height: abs(ps.height))
        let scale = (renderSize.width * 0.32) / max(1, pipSize.width)
        let margin = renderSize.width * 0.04
        let tx = renderSize.width - pipSize.width * scale - margin
        let ty = margin * 2.5

        let l2 = AVMutableVideoCompositionLayerInstruction(assetTrack: ct2)
        l2.setTransform(pv.preferredTransform
            .concatenating(CGAffineTransform(scaleX: scale, y: scale))
            .concatenating(CGAffineTransform(translationX: tx, y: ty)), at: .zero)
        let l1 = AVMutableVideoCompositionLayerInstruction(assetTrack: ct1)
        l1.setTransform(mv.preferredTransform, at: .zero)

        let ins = AVMutableVideoCompositionInstruction()
        ins.timeRange = CMTimeRange(start: .zero, duration: dur)
        ins.layerInstructions = [l2, l1]
        let vc = AVMutableVideoComposition()
        vc.renderSize = renderSize
        vc.frameDuration = CMTime(value: 1, timescale: 30)
        vc.instructions = [ins]
        return (comp, vc)
    }

    static func exportCacheURL(for r: CameraRecording) -> URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("calculette_\(r.id).mp4")
    }

    /// Fichier unique partageable (copie temporaire en clair, à supprimer par l'appelant) :
    /// le fichier d'origine déchiffré (1 caméra) ou un export combiné (2 caméras).
    static func exportableURL(for r: CameraRecording, completion: @escaping (URL?) -> Void) {
        let out = exportCacheURL(for: r)
        if FileManager.default.fileExists(atPath: out.path) {
            completion(out)
            return
        }
        DispatchQueue.global(qos: .userInitiated).async {
            let plain = plainFiles(for: r)
            let finishSingle: () -> Void = {
                // Une caméra (ou assemblage impossible) : on partage la première vidéo.
                guard let first = plain.urls.first else {
                    DispatchQueue.main.async { completion(nil) }
                    return
                }
                if plain.temps.contains(first) {
                    removeTemps(plain.temps.filter { $0 != first })
                    DispatchQueue.main.async { completion(first) }
                } else {
                    // Ancien fichier pas encore chiffré : copie temporaire pour ne jamais exposer l'original.
                    let copy = FileManager.default.temporaryDirectory
                        .appendingPathComponent("calculette_\(r.id).\(first.pathExtension.isEmpty ? "mov" : first.pathExtension)")
                    try? FileManager.default.removeItem(at: copy)
                    let ok = (try? FileManager.default.copyItem(at: first, to: copy)) != nil
                    removeTemps(plain.temps)
                    DispatchQueue.main.async { completion(ok ? copy : nil) }
                }
            }
            guard plain.urls.count >= 2, let c = composition(urls: plain.urls), let vc = c.video,
                  let ex = AVAssetExportSession(asset: c.asset, presetName: AVAssetExportPresetHighestQuality) else {
                finishSingle()
                return
            }
            ex.outputURL = out
            ex.outputFileType = .mp4
            ex.videoComposition = vc
            ex.shouldOptimizeForNetworkUse = true
            ex.exportAsynchronously {
                if ex.status == .completed {
                    removeTemps(plain.temps)
                    DispatchQueue.main.async { completion(out) }
                } else {
                    try? FileManager.default.removeItem(at: out)
                    finishSingle()
                }
            }
        }
    }
}
