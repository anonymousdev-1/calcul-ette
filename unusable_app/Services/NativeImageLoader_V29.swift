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
        cache.countLimit = 300
        cache.totalCostLimit = 100 * 1024 * 1024 // 100 Mo

        let configuration = URLSessionConfiguration.default
        configuration.urlCache = URLCache(memoryCapacity: 50 * 1024 * 1024,
                                          diskCapacity: 200 * 1024 * 1024,
                                          diskPath: "unusable_app_thumbnails")
        configuration.requestCachePolicy = .returnCacheDataElseLoad
        configuration.timeoutIntervalForRequest = 20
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
        self.image = placeholder
        guard let url = url else {
            completion?(nil)
            return
        }

        loaderURL = url
        if let cached = NativeImageLoader.shared.cachedImage(for: url) {
            self.image = cached
            completion?(cached)
            return
        }
        NativeImageLoader.shared.loadImage(with: url) { [weak self] image in
            DispatchQueue.main.async {
                guard self?.loaderURL == url else { return }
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
