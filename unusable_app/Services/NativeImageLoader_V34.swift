//
//  NativeImageLoader_V34.swift
//  unusable_app
//
//  V34: Native image loader with memory + disk cache, off-main-thread decoding,
//  safe associated-object pointer, and placeholder preservation on failure.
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
        cache.countLimit = 700
        cache.totalCostLimit = 160 * 1024 * 1024

        let configuration = URLSessionConfiguration.default
        configuration.urlCache = URLCache(memoryCapacity: 50 * 1024 * 1024,
                                          diskCapacity: 220 * 1024 * 1024,
                                          diskPath: "unusable_app_thumbnails")
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        configuration.timeoutIntervalForRequest = 12
        configuration.httpMaximumConnectionsPerHost = 6
        configuration.httpAdditionalHeaders = [
            "Referer": "https://www.pornhub.com/",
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

            let prepared: UIImage
            if #available(iOS 15.0, *), let ready = rawImage.preparingForDisplay() {
                prepared = ready
            } else {
                prepared = rawImage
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
        self.image = placeholder
        guard let first = urls.first else {
            loaderURL = nil
            completion?(nil)
            return
        }

        loaderURL = first
        if let cached = urls.compactMap({ NativeImageLoader.shared.cachedImage(for: $0) }).first {
            self.image = cached
            completion?(cached)
            return
        }
        NativeImageLoader.shared.loadImage(with: urls) { [weak self] loaded in
            DispatchQueue.main.async {
                guard let self = self, self.loaderURL == first else { return }
                if let loaded = loaded {
                    self.image = loaded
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
