//
//  NativeMediaResourceLoader_V30.swift
//  unusable_app
//
//  V30: 100% native media playback. The CDN refuses requests without
//  `Referer: https://www.pornhub.com/` (HTTP 410), and AVPlayer cannot set
//  custom headers itself. A custom URL scheme is therefore intercepted and
//  replayed through URLSession with the required headers.
//
//  Pattern from the public AVAssetResourceLoaderDelegate demo:
//  github.com/masture/AVAssetResourceLoaderDelegateDemo (MIT).
//

import AVFoundation
import Foundation

final class NativeMediaResourceLoader: NSObject, AVAssetResourceLoaderDelegate {
    static let scheme = "unusablemedia"

    private let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.0 Mobile/15E148 Safari/604.1"
    private let lock = NSLock()
    private var tasks: [String: URLSessionDataTask] = [:]
    private var requests: [String: AVAssetResourceLoadingRequest] = [:]

    /// Builds an AVPlayerItem whose network requests pass through this loader.
    static func playerItem(for sourceURL: URL) -> (AVPlayerItem, NativeMediaResourceLoader) {
        var components = URLComponents(url: sourceURL, resolvingAgainstBaseURL: false)
        components?.scheme = scheme
        guard let wrappedURL = components?.url else {
            return (AVPlayerItem(url: sourceURL), NativeMediaResourceLoader())
        }
        let asset = AVURLAsset(url: wrappedURL)
        let loader = NativeMediaResourceLoader()
        asset.resourceLoader.setDelegate(loader, queue: DispatchQueue(label: "unusable_app.media.loader"))
        return (AVPlayerItem(asset: asset), loader)
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        guard let wrappedURL = loadingRequest.request.url,
              var components = URLComponents(url: wrappedURL, resolvingAgainstBaseURL: false),
              components.scheme == NativeMediaResourceLoader.scheme else { return false }
        components.scheme = "https"
        guard let sourceURL = components.url else { return false }

        let key = wrappedURL.absoluteString
        lock.lock()
        tasks[key]?.cancel()
        requests[key] = loadingRequest
        lock.unlock()

        var request = URLRequest(url: sourceURL)
        request.setValue("https://www.pornhub.com/", forHTTPHeaderField: "Referer")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("video/*,*/*;q=0.8", forHTTPHeaderField: "Accept")

        if let dataRequest = loadingRequest.dataRequest,
           dataRequest.requestedLength > 0,
           dataRequest.requestedOffset > 0 {
            let start = dataRequest.requestedOffset
            let end = start + Int64(dataRequest.requestedLength) - 1
            request.setValue("bytes=\(start)-\(end)", forHTTPHeaderField: "Range")
        }

        let task = URLSession.shared.dataTask(with: request) { [weak self] data, response, error in
            guard let self = self else { return }
            self.lock.lock()
            self.tasks.removeValue(forKey: key)
            guard self.requests.removeValue(forKey: key) != nil else {
                self.lock.unlock()
                return
            }
            self.lock.unlock()

            if loadingRequest.isCancelled { return }
            if let error = error {
                loadingRequest.finishLoading(with: error)
                return
            }
            guard let data = data,
                  let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode) else {
                loadingRequest.finishLoading(with: NSError(domain: "NativeMediaResourceLoader",
                                                            code: 410,
                                                            userInfo: [NSLocalizedDescriptionKey: "Flux vidéo indisponible"]))
                return
            }

            if let info = loadingRequest.contentInformationRequest {
                info.contentType = http.mimeType ?? "video/mp4"
                info.isByteRangeAccessSupported = true
                info.contentLength = NativeMediaResourceLoader.totalLength(from: http, data: data)
            }
            loadingRequest.dataRequest?.respond(with: data)
            loadingRequest.finishLoading()
        }

        lock.lock()
        tasks[key] = task
        lock.unlock()
        task.resume()
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        didCancel loadingRequest: AVAssetResourceLoadingRequest) {
        guard let key = loadingRequest.request.url?.absoluteString else { return }
        lock.lock()
        requests.removeValue(forKey: key)
        let task = tasks.removeValue(forKey: key)
        lock.unlock()
        task?.cancel()
    }

    private static func totalLength(from response: HTTPURLResponse, data: Data) -> Int64 {
        if let range = response.allHeaderFields["Content-Range"] as? String,
           let totalString = range.split(separator: "/").last,
           let total = Int64(totalString.trimmingCharacters(in: .whitespaces)) {
            return total
        }
        let expected = response.expectedContentLength
        return expected > 0 ? expected : Int64(data.count)
    }
}
