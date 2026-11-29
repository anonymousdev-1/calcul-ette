//
//  NativeImageLoader.swift
//  unusable_app
//
//  V28: Native replacement for SDWebImage - zero dependencies
//

import UIKit
import Foundation

final class NativeImageLoader {
    static let shared = NativeImageLoader()
    
    private let cache = NSCache<NSURL, UIImage>()
    private let session = URLSession.shared
    private var loadingTasks: [URL: [(UIImage?) -> Void]] = [:]
    private let lock = NSLock()
    
    private init() {
        cache.countLimit = 100
        cache.totalCostLimit = 50 * 1024 * 1024 // 50MB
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