//
//  NativeImageLoader_V29.swift
//  unusable_app
//
//  V29: Native image loader with memory + disk cache and prefetching.
//  Zero external dependencies.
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
        cache.countLimit = 600
        cache.totalCostLimit = 150 * 1024 * 1024 // 150 Mo

        let configuration = URLSessionConfiguration.default
        configuration.urlCache = URLCache(memoryCapacity: 50 * 1024 * 1024,
                                          diskCapacity: 200 * 1024 * 1024,
                                          diskPath: "unusable_app_thumbnails")
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        configuration.timeoutIntervalForRequest = 12
        configuration.httpMaximumConnectionsPerHost = 6
        configuration.httpAdditionalHeaders = [
            "Referer": "https://www.pornhub.com/",
            "User-Agent": "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X)"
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
            var image: UIImage?
            defer {
                self?.lock.lock()
                let callbacks = self?.loadingTasks.removeValue(forKey: url) ?? []
                self?.lock.unlock()
                callbacks.forEach { $0(image) }
            }

            guard error == nil,
                  let data = data,
                  let httpResponse = response as? HTTPURLResponse,
                  (200...299).contains(httpResponse.statusCode),
                  let img = UIImage(data: data) else {
                return
            }

            image = img
            self?.cache.setObject(img, forKey: url as NSURL, cost: data.count)
        }
        task.resume()
    }

    /// Tries each candidate in order: the first thumbnail token may be expired
    /// or blocked while the alternate one still works.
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

    /// Warms the memory/disk cache so a cell does not wait for the network when it appears.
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

extension UIImageView {
    private struct AssociatedKeys {
        static var loaderURL = "nativeImageLoaderURL"
    }

    private var loaderURL: URL? {
        get { objc_getAssociatedObject(self, &AssociatedKeys.loaderURL) as? URL }
        set { objc_setAssociatedObject(self, &AssociatedKeys.loaderURL, newValue, .OBJC_ASSOCIATION_RETAIN_NONATOMIC) }
    }

    func setImage(with url: URL?, placeholder: UIImage? = nil, completion: ((UIImage?) -> Void)? = nil) {
        setImage(with: url.flatMap { [$0] } ?? [], placeholder: placeholder, completion: completion)
    }

    func setImage(with urls: [URL], placeholder: UIImage? = nil, completion: ((UIImage?) -> Void)? = nil) {
        self.image = placeholder
        guard let first = urls.first else {
            completion?(nil)
            return
        }

        loaderURL = first
        if let cached = urls.compactMap({ NativeImageLoader.shared.cachedImage(for: $0) }).first {
            self.image = cached
            completion?(cached)
            return
        }
        NativeImageLoader.shared.loadImage(with: urls) { [weak self] image in
            DispatchQueue.main.async {
                guard self?.loaderURL == first else { return }
                self?.image = image
                completion?(image)
            }
        }
    }

    func cancelImageLoad() {
        if let url = loaderURL {
            NativeImageLoader.shared.cancelLoad(for: url)
            loaderURL = nil
        }
    }
}
