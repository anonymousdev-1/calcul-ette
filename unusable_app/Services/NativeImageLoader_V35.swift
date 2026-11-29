//
//  NativeImageLoader_V35.swift
//  unusable_app
//
//  V35: High-sharpness native image loader with:
//    - Automatic top/bottom black letterbox detection & cropping (`bg:0:0:0` on 4:3 thumbs -> pure 16:9!)
//    - Off-main-thread CGImage decoding (`preparingForDisplay()`)
//    - 180 MB RAM + 250 MB disk cache with request coalescing
//    - Smooth 0.18s cross-dissolve transition on async network loads (instant from memory cache)
//

import UIKit
import Foundation

final class NativeImageLoader {
    static let shared = NativeImageLoader()

    private let cache = NSCache<NSURL, UIImage>()
    private let session: URLSession
    private var loadingTasks: [URL: [(UIImage?) -> Void]] = [:]
    private let lock = NSLock()

    private init() {
        cache.countLimit = 850
        cache.totalCostLimit = 180 * 1024 * 1024

        let configuration = URLSessionConfiguration.default
        configuration.urlCache = URLCache(memoryCapacity: 60 * 1024 * 1024,
                                          diskCapacity: 250 * 1024 * 1024,
                                          diskPath: "unusable_app_thumbnails_v35")
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        configuration.timeoutIntervalForRequest = 14
        configuration.httpMaximumConnectionsPerHost = 8
        configuration.httpAdditionalHeaders = [
            "Referer": "https://www.pornhub.com/",
            "Accept": "image/avif,image/webp,image/apng,image/*,*/*;q=0.8",
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.0 Mobile/15E148 Safari/604.1"
        ]
        session = URLSession(configuration: configuration)
    }

    func loadImage(with url: URL, completion: @escaping (UIImage?) -> Void) {
        if let cached = cache.object(forKey: url as NSURL) {
            completion(cached)
            return
        }

        lock.lock()
        if let callbacks = loadingTasks[url] {
            loadingTasks[url] = callbacks + [completion]
            lock.unlock()
            return
        }
        loadingTasks[url] = [completion]
        lock.unlock()

        let task = session.dataTask(with: url) { [weak self] data, response, error in
            var decodedImage: UIImage?
            defer {
                self?.lock.lock()
                let callbacks = self?.loadingTasks.removeValue(forKey: url) ?? []
                self?.lock.unlock()
                callbacks.forEach { $0(decodedImage) }
            }

            guard error == nil,
                  let data = data,
                  let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode),
                  let rawImage = UIImage(data: data) else {
                return
            }

            // V35: Automatically crop baked-in `bg:0:0:0` black letterbox bars from 4:3 (`320x240`) thumbnails
            let unletterboxed = Self.trimBlackLetterboxIfNeeded(rawImage)

            let prepared: UIImage
            if #available(iOS 15.0, *), let ready = unletterboxed.preparingForDisplay() {
                prepared = ready
            } else {
                prepared = unletterboxed
            }
            decodedImage = prepared
            self?.cache.setObject(prepared, forKey: url as NSURL, cost: data.count)
        }
        task.resume()
    }

    func loadImage(with urls: [URL], completion: @escaping (UIImage?) -> Void) {
        guard let first = urls.first else {
            completion(nil)
            return
        }
        loadImage(with: first) { [weak self] image in
            guard let self = self else {
                completion(image)
                return
            }
            if let image = image {
                completion(image)
            } else {
                self.loadImage(with: Array(urls.dropFirst()), completion: completion)
            }
        }
    }

    func prefetch(with url: URL) {
        loadImage(with: url) { _ in }
    }

    func cachedImage(for url: URL) -> UIImage? {
        cache.object(forKey: url as NSURL)
    }

    func cancelLoad(for url: URL) {
        lock.lock()
        loadingTasks.removeValue(forKey: url)
        lock.unlock()
    }

    // MARK: - Smart Black-Bar Letterbox Trimmer (`320x240` -> `320x180` 16:9)

    private static func trimBlackLetterboxIfNeeded(_ image: UIImage) -> UIImage {
        guard let cg = image.cgImage else { return image }
        let width = cg.width
        let height = cg.height
        // Only check non-square landscape images narrower than ~16:10 (e.g. 4:3 = 1.333)
        guard width >= 160, height >= 120 else { return image }
        let ratio = Double(width) / Double(height)
        guard ratio > 1.15 && ratio < 1.58 else { return image }

        let bytesPerPixel = 4
        let bytesPerRow = width * bytesPerPixel
        var pixels = [UInt8](repeating: 0, count: height * bytesPerRow)
        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: &pixels,
            width: width,
            height: height,
            bitsPerComponent: 8,
            bytesPerRow: bytesPerRow,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return image
        }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: width, height: height))

        let maxTrim = height / 5 // Up to 20% top and 20% bottom (30px on 240px = 12.5%)
        let stepX = max(1, width / 24)

        func rowIsBlack(_ y: Int) -> Bool {
            let rowStart = y * bytesPerRow
            var brightSamples = 0
            var x = stepX
            while x < width - stepX {
                let idx = rowStart + x * bytesPerPixel
                let r = Int(pixels[idx])
                let g = Int(pixels[idx + 1])
                let b = Int(pixels[idx + 2])
                if r > 16 || g > 16 || b > 16 {
                    brightSamples += 1
                    if brightSamples >= 2 { return false }
                }
                x += stepX
            }
            return true
        }

        var topInset = 0
        while topInset < maxTrim && rowIsBlack(topInset) {
            topInset += 1
        }
        var bottomInset = 0
        while bottomInset < maxTrim && rowIsBlack(height - 1 - bottomInset) {
            bottomInset += 1
        }

        // Require symmetric top & bottom letterbox bars (>= 8px each, within 6px symmetry) to never crop dark scenes
        guard topInset >= 8, bottomInset >= 8, abs(topInset - bottomInset) <= 6 else { return image }
        let newHeight = height - topInset - bottomInset
        guard newHeight >= Int(Double(width) * 0.48) else { return image }

        let cropRect = CGRect(x: 0, y: topInset, width: width, height: newHeight)
        guard let cropped = cg.cropping(to: cropRect) else { return image }
        return UIImage(cgImage: cropped, scale: image.scale, orientation: image.imageOrientation)
    }
}

private var nativeImageLoaderAssociatedKey: UInt8 = 0

extension UIImageView {
    private var loaderURL: URL? {
        get { objc_getAssociatedObject(self, &nativeImageLoaderAssociatedKey) as? URL }
        set { objc_setAssociatedObject(self, &nativeImageLoaderAssociatedKey, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }

    func setImage(with url: URL?, placeholder: UIImage? = nil, completion: ((UIImage?) -> Void)? = nil) {
        setImage(with: url.flatMap { [$0] } ?? [], placeholder: placeholder, completion: completion)
    }

    func setImage(with urls: [URL], placeholder: UIImage? = nil, completion: ((UIImage?) -> Void)? = nil) {
        guard let first = urls.first else {
            loaderURL = nil
            self.image = placeholder
            completion?(nil)
            return
        }

        loaderURL = first
        if let cached = urls.compactMap({ NativeImageLoader.shared.cachedImage(for: $0) }).first {
            self.image = cached
            completion?(cached)
            return
        }

        self.image = placeholder
        NativeImageLoader.shared.loadImage(with: urls) { [weak self] loaded in
            DispatchQueue.main.async {
                guard let self = self, self.loaderURL == first else { return }
                if let loaded = loaded {
                    UIView.transition(with: self,
                                      duration: 0.18,
                                      options: [.transitionCrossDissolve, .allowUserInteraction],
                                      animations: { self.image = loaded })
                } else if let placeholder = placeholder {
                    self.image = placeholder
                }
                completion?(loaded)
            }
        }
    }

    func cancelImageLoad() {
        loaderURL = nil
    }
}
