//
//  MediaVault_V43.swift
//  calcul'ette
//
//  V43.3 (bêta) : coffre chiffré pour les vidéos hors ligne, les enregistrements caméra,
//  les miniatures, les index (titres) et le cache de pré-téléchargement.
//
//  - Chiffrement AES-256-GCM (CryptoKit, accéléré par le processeur de l'iPhone).
//  - Clé aléatoire de 256 bits créée au premier lancement, rangée dans le trousseau iOS
//    (« cet appareil uniquement » : jamais copiée dans une sauvegarde ni sur un autre iPhone).
//  - Les fichiers sur le disque n'ont plus de nom parlant (« 3f9a…c1.dat ») et leur contenu
//    est illisible sans la clé : quelqu'un qui parcourt les fichiers de l'app (Finder,
//    iMazing, Filza, sauvegarde…) ne voit que des données aléatoires.
//  - Lecture SANS fichier déchiffré sur le disque : `VaultPlayback` donne au lecteur un
//    `AVURLAsset` qui déchiffre à la volée, morceau par morceau (`AVAssetResourceLoader`).
//
//  Format d'un fichier vidéo chiffré (.dat) :
//      en-tête 32 octets : "CLV1" | version | type (0 = MP4, 1 = MOV) | 2 réservés |
//                          taille d'un bloc (UInt32 LE) | taille en clair (UInt64 LE) | 12 réservés
//      puis des blocs de 256 Ko chiffrés : nonce (12) | données chiffrées | tag (16)
//      Chaque bloc est authentifié avec son numéro (impossible de les intervertir).
//  Un morceau de téléchargement multi-connexions est une suite de blocs « bruts » (sans
//  en-tête) : le fichier final = en-tête + morceaux mis bout à bout, sans re-chiffrement.
//
//  Petits fichiers (index JSON, miniatures, cache) : "CLD1" | nonce | données | tag.
//

import AVFoundation
import CryptoKit
import Foundation
import Security
import UIKit

enum MediaVault {
    static let blockSize = 256 * 1024
    static let headerSize = 32
    static let blockOverhead = 28   // nonce 12 + tag 16
    private static let fileMagic = Data("CLV1".utf8)
    private static let dataMagic = Data("CLD1".utf8)

    enum Kind: UInt8 {
        case mp4 = 0
        case mov = 1

        var uti: String { self == .mov ? "com.apple.quicktime-movie" : "public.mpeg-4" }
    }

    enum VaultError: Error { case noKey, io, corrupted }

    // MARK: Clé (trousseau)

    private static let keyLock = NSLock()
    private static var cachedKey: SymmetricKey?
    private static let keyService = "com.anonymousdev-1.calcul-ette.vault"
    private static let keyAccount = "media-key-v1"

    /// Clé du coffre (créée au premier appel). nil si le trousseau est inaccessible
    /// (iPhone jamais déverrouillé depuis le démarrage) : on réessaie plus tard.
    static func key() -> SymmetricKey? {
        keyLock.lock()
        defer { keyLock.unlock() }
        if let k = cachedKey { return k }
        let query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keyService,
            kSecAttrAccount as String: keyAccount,
            kSecReturnData as String: true,
            kSecMatchLimit as String: kSecMatchLimitOne
        ]
        var item: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &item)
        if status == errSecSuccess, let data = item as? Data, data.count == 32 {
            cachedKey = SymmetricKey(data: data)
            return cachedKey
        }
        guard status == errSecItemNotFound else { return nil }
        let fresh = SymmetricKey(size: .bits256)
        let raw = fresh.withUnsafeBytes { Data($0) }
        let add: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: keyService,
            kSecAttrAccount as String: keyAccount,
            kSecValueData as String: raw,
            kSecAttrAccessible as String: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        ]
        guard SecItemAdd(add as CFDictionary, nil) == errSecSuccess else { return nil }
        cachedKey = fresh
        return fresh
    }

    static var isAvailable: Bool { key() != nil }

    /// Nom de fichier opaque et stable pour un identifiant (ne révèle rien sans la clé).
    static func opaqueName(for id: String, tag: String) -> String {
        let material = (key()?.withUnsafeBytes { Data($0) } ?? Data("calculette".utf8))
        let mac = HMAC<SHA256>.authenticationCode(for: Data("\(tag)|\(id)".utf8), using: SymmetricKey(data: material))
        return Data(mac).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    // MARK: Petits fichiers

    static func seal(_ plain: Data) -> Data? {
        guard let k = key(), let box = try? AES.GCM.seal(plain, using: k), let combined = box.combined else { return nil }
        return dataMagic + combined
    }

    static func isSealed(_ data: Data) -> Bool {
        data.count > 4 && data.prefix(4) == dataMagic
    }

    static func open(_ data: Data) -> Data? {
        guard isSealed(data), let k = key(),
              let box = try? AES.GCM.SealedBox(combined: data.dropFirst(4)) else { return nil }
        return try? AES.GCM.open(box, using: k)
    }

    /// Lit un petit fichier chiffré (ou en clair s'il date d'avant le coffre).
    static func readSmallFile(_ url: URL) -> Data? {
        guard let d = try? Data(contentsOf: url) else { return nil }
        if isSealed(d) { return open(d) }
        return d
    }

    @discardableResult
    static func writeSmallFile(_ plain: Data, to url: URL) -> Bool {
        let out = seal(plain) ?? plain
        return (try? out.write(to: url, options: .atomic)) != nil
    }

    // MARK: Fichiers vidéo

    static func isVaultFile(_ url: URL) -> Bool {
        guard let h = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? h.close() }
        let d = (try? h.read(upToCount: 4)) ?? nil
        return d == fileMagic
    }

    /// Taille chiffrée d'une suite de blocs bruts pour `plain` octets en clair.
    static func rawSize(plain: Int64) -> Int64 {
        guard plain > 0 else { return 0 }
        let blocks = (plain + Int64(blockSize) - 1) / Int64(blockSize)
        return plain + blocks * Int64(blockOverhead)
    }

    static func fileSize(plain: Int64) -> Int64 { Int64(headerSize) + rawSize(plain: plain) }

    static func header(kind: Kind, plainSize: Int64) -> Data {
        var h = Data(capacity: headerSize)
        h.append(fileMagic)
        h.append(1)                // version
        h.append(kind.rawValue)
        h.append(contentsOf: [0, 0])
        var bs = UInt32(blockSize).littleEndian
        h.append(Data(bytes: &bs, count: 4))
        var ps = UInt64(plainSize).littleEndian
        h.append(Data(bytes: &ps, count: 8))
        h.append(Data(count: headerSize - h.count))
        return h
    }

    private static func aad(_ index: Int64) -> Data {
        var i = UInt64(index).littleEndian
        return Data(bytes: &i, count: 8)
    }

    /// Chiffre `src` en blocs bruts (sans en-tête), le premier bloc portant le numéro `firstBlock`.
    static func encryptRaw(from src: URL, to dst: URL, firstBlock: Int64, prefix: Data? = nil) throws {
        guard let k = key() else { throw VaultError.noKey }
        let fm = FileManager.default
        try? fm.removeItem(at: dst)
        guard fm.createFile(atPath: dst.path, contents: prefix) else { throw VaultError.io }
        let input = try FileHandle(forReadingFrom: src)
        let output = try FileHandle(forWritingTo: dst)
        defer { try? input.close(); try? output.close() }
        try output.seekToEnd()
        var index = firstBlock
        while true {
            let done: Bool = try autoreleasepool {
                guard let chunk = try input.read(upToCount: blockSize), !chunk.isEmpty else { return true }
                let box = try AES.GCM.seal(chunk, using: k, authenticating: aad(index))
                guard let combined = box.combined else { throw VaultError.corrupted }
                try output.write(contentsOf: combined)
                index += 1
                return false
            }
            if done { break }
        }
        try? output.synchronize()
    }

    /// Chiffre un fichier complet (en-tête + blocs). Ne supprime pas la source.
    static func encryptFile(from src: URL, to dst: URL, kind: Kind) throws {
        let fm = FileManager.default
        let size = (try fm.attributesOfItem(atPath: src.path)[.size] as? NSNumber)?.int64Value ?? 0
        try encryptRaw(from: src, to: dst, firstBlock: 0, prefix: header(kind: kind, plainSize: size))
        let finalSize = (try fm.attributesOfItem(atPath: dst.path)[.size] as? NSNumber)?.int64Value ?? -1
        guard finalSize == fileSize(plain: size) else { throw VaultError.corrupted }
    }

    /// Déchiffre vers un fichier temporaire en clair (partage / Photos uniquement, supprimé après).
    static func decryptToTemporary(_ url: URL, name: String) throws -> URL {
        let reader = try VaultReader(url: url)
        let ext = reader.kind == .mov ? "mov" : "mp4"
        let out = FileManager.default.temporaryDirectory.appendingPathComponent("calculette_\(name).\(ext)")
        let fm = FileManager.default
        try? fm.removeItem(at: out)
        guard fm.createFile(atPath: out.path, contents: nil) else { throw VaultError.io }
        let h = try FileHandle(forWritingTo: out)
        defer { try? h.close() }
        var offset: Int64 = 0
        while offset < reader.plainSize {
            let ok: Bool = try autoreleasepool {
                guard let d = reader.read(offset: offset, length: 4 * 1024 * 1024), !d.isEmpty else { return false }
                try h.write(contentsOf: d)
                offset += Int64(d.count)
                return true
            }
            if !ok { throw VaultError.corrupted }
        }
        return out
    }
}

// MARK: - Lecture aléatoire d'un fichier chiffré

final class VaultReader {
    let url: URL
    let kind: MediaVault.Kind
    let plainSize: Int64
    private let blockSize: Int
    private let handle: FileHandle
    private let lock = NSLock()
    private var cacheIndex: Int64 = -1
    private var cacheData = Data()

    init(url: URL) throws {
        let h = try FileHandle(forReadingFrom: url)
        guard let head = try? h.read(upToCount: MediaVault.headerSize), head.count == MediaVault.headerSize,
              head.prefix(4) == Data("CLV1".utf8) else {
            try? h.close()
            throw MediaVault.VaultError.corrupted
        }
        let bytes = [UInt8](head)
        var bs: UInt32 = 0
        var ps: UInt64 = 0
        for i in 0..<4 { bs |= UInt32(bytes[8 + i]) << (8 * UInt32(i)) }
        for i in 0..<8 { ps |= UInt64(bytes[12 + i]) << (8 * UInt64(i)) }
        guard bs > 0 else {
            try? h.close()
            throw MediaVault.VaultError.corrupted
        }
        self.url = url
        self.handle = h
        self.kind = MediaVault.Kind(rawValue: bytes[5]) ?? .mp4
        self.blockSize = Int(bs)
        self.plainSize = Int64(ps)
    }

    deinit { try? handle.close() }

    private func block(_ index: Int64) -> Data? {
        if index == cacheIndex { return cacheData }
        guard let k = MediaVault.key() else { return nil }
        let start = index * Int64(blockSize)
        guard start < plainSize else { return nil }
        let plainLen = Int(min(Int64(blockSize), plainSize - start))
        let offset = Int64(MediaVault.headerSize) + index * Int64(blockSize + MediaVault.blockOverhead)
        do {
            try handle.seek(toOffset: UInt64(offset))
            guard let rec = try handle.read(upToCount: plainLen + MediaVault.blockOverhead),
                  rec.count == plainLen + MediaVault.blockOverhead else { return nil }
            let box = try AES.GCM.SealedBox(combined: rec)
            var i = UInt64(index).littleEndian
            let plain = try AES.GCM.open(box, using: k, authenticating: Data(bytes: &i, count: 8))
            cacheIndex = index
            cacheData = plain
            return plain
        } catch {
            return nil
        }
    }

    /// Octets en clair `[offset, offset+length)` (tronqué à la fin du fichier).
    func read(offset: Int64, length: Int) -> Data? {
        lock.lock()
        defer { lock.unlock() }
        guard offset >= 0, offset < plainSize, length > 0 else { return Data() }
        let end = min(plainSize, offset + Int64(length))
        var out = Data(capacity: Int(end - offset))
        var pos = offset
        while pos < end {
            let idx = pos / Int64(blockSize)
            guard let b = block(idx) else { return nil }
            let inBlock = Int(pos - idx * Int64(blockSize))
            let take = min(b.count - inBlock, Int(end - pos))
            guard take > 0 else { return nil }
            out.append(b.subdata(in: inBlock..<(inBlock + take)))
            pos += Int64(take)
        }
        return out
    }
}

// MARK: - Lecture vidéo sans fichier déchiffré

/// Donne au lecteur un asset qui déchiffre à la volée.
enum VaultPlayback {
    static let scheme = "calcvault"
    private static var loaderKey: UInt8 = 0

    /// Asset lisible pour un fichier local : chiffré → déchiffrement à la volée ; sinon tel quel.
    static func asset(for url: URL) -> AVURLAsset {
        guard url.isFileURL, MediaVault.isVaultFile(url), let reader = try? VaultReader(url: url),
              var comps = URLComponents(url: url, resolvingAgainstBaseURL: false) else {
            return AVURLAsset(url: url)
        }
        comps.scheme = scheme
        let ext = reader.kind == .mov ? "mov" : "mp4"
        comps.path = "/" + UUID().uuidString + "." + ext
        guard let custom = comps.url else { return AVURLAsset(url: url) }
        let asset = AVURLAsset(url: custom)
        let loader = VaultResourceLoader(reader: reader)
        asset.resourceLoader.setDelegate(loader, queue: loader.delegateQueue)
        // L'asset garde son délégué en vie (le resourceLoader ne le retient pas).
        objc_setAssociatedObject(asset, &loaderKey, loader, .OBJC_ASSOCIATION_RETAIN_NONATOMIC)
        return asset
    }
}

final class VaultResourceLoader: NSObject, AVAssetResourceLoaderDelegate {
    let delegateQueue = DispatchQueue(label: "calculette.vault.loader")
    private let ioQueue = DispatchQueue(label: "calculette.vault.io", qos: .userInitiated)
    private let reader: VaultReader
    /// Données servies par demande avant de laisser le lecteur en redemander (mémoire bornée).
    private let maxPerRequest: Int64 = 8 * 1024 * 1024
    private let piece = 512 * 1024

    init(reader: VaultReader) {
        self.reader = reader
        super.init()
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        ioQueue.async { [weak self] in self?.serve(loadingRequest) }
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader, didCancel loadingRequest: AVAssetResourceLoadingRequest) {}

    private func serve(_ req: AVAssetResourceLoadingRequest) {
        if req.isCancelled || req.isFinished { return }
        if let info = req.contentInformationRequest {
            info.contentType = reader.kind.uti
            info.contentLength = reader.plainSize
            info.isByteRangeAccessSupported = true
        }
        guard let dr = req.dataRequest else {
            req.finishLoading()
            return
        }
        let start = dr.currentOffset != 0 ? dr.currentOffset : dr.requestedOffset
        var end = dr.requestsAllDataToEndOfResource ? reader.plainSize : dr.requestedOffset + Int64(dr.requestedLength)
        end = min(end, reader.plainSize)
        if dr.requestsAllDataToEndOfResource { end = min(end, start + maxPerRequest) }
        var pos = start
        while pos < end {
            if req.isCancelled { return }
            let n = Int(min(Int64(piece), end - pos))
            guard let d = autoreleasepool(invoking: { reader.read(offset: pos, length: n) }), !d.isEmpty else {
                req.finishLoading(with: NSError(domain: "MediaVault", code: 1,
                                                userInfo: [NSLocalizedDescriptionKey: "Fichier chiffré illisible"]))
                return
            }
            dr.respond(with: d)
            pos += Int64(d.count)
        }
        if !req.isCancelled { req.finishLoading() }
    }
}
