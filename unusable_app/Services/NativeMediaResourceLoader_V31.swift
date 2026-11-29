//
//  NativeMediaResourceLoader_V31.swift
//  unusable_app
//
//  V31: 100% native media playback with the CDN headers AVPlayer cannot set.
//  The CDN answers HTTP 410 without `Referer` (verified under VPN 2026-11-29).
//
//  V31 fix: keep AVPlayer's own URLRequest (it carries the required `Range`
//  header). V30 rebuilt the request from scratch, so the first MP4 request had
//  no Range and URLSession downloaded the whole 188 MB file before answering —
//  the player stayed black. Range is now always bounded to 2 MB chunks.
//
//  Pattern: github.com/masture/AVAssetResourceLoaderDelegateDemo (MIT).
//

import AVFoundation
import Foundation

final class NativeMediaResourceLoader: NSObject, AVAssetResourceLoaderDelegate {
    static let scheme = "unusablemedia"

    private let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.0 Mobile/15E148 Safari/604.1"
    private let lock = NSLock()
    private var tasks: [String: URLSessionDataTask] = [:]
    private var requests: [String: AVAssetResourceLoadingRequest] = [:]

    /// Last HTTP failure, surfaced in the native alert so a new incident is
    /// diagnosable without Xcode logs.
    var lastFailure: String?

    static func playerItem(for sourceURL: URL) -> (AVPlayerItem, NativeMediaResourceLoader) {
        var components = URLComponents(url: sourceURL, resolvingAgainstBaseURL: false)
        components?.scheme = scheme
        guard let wrappedURL = components?.url else {
            return (AVPlayerItem(url: sourceURL), NativeMediaResourceLoader())
        }
        let asset = AVURLAsset(url: wrappedURL)
        let loader = NativeMediaResourceLoader()
        asset.resourceLoader.setDelegate(loader, queue: DispatchQueue(label: "unusable_app.media.loader.v31"))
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

        // Keep AVPlayer's headers (notably Range) instead of rebuilding a bare request.
        var request = loadingRequest.request
        request.url = sourceURL
        request.setValue("https://www.pornhub.com/", forHTTPHeaderField: "Referer")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("video/*,*/*;q=0.8", forHTTPHeaderField: "Accept")

        if request.value(forHTTPHeaderField: "Range") == nil,
           let dataRequest = loadingRequest.dataRequest,
           dataRequest.requestedLength > 0 {
            let start = dataRequest.requestedOffset
            // requestedOffset is Int64, requestedLength is Int on iOS.
            let requested = dataRequest.requestedLength
            let cap = 2 * 1024 * 1024
            let length = requested < cap ? requested : cap
            request.setValue("bytes=\(start)-\(start + Int64(length) - 1)", forHTTPHeaderField: "Range")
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
                self.lastFailure = error.localizedDescription
                loadingRequest.finishLoading(with: error)
                return
            }
            guard let data = data,
                  let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode) else {
                let status = (response as? HTTPURLResponse)?.statusCode ?? -1
                let message = "HTTP \(status)"
                self.lastFailure = message
                loadingRequest.finishLoading(with: NSError(domain: "NativeMediaResourceLoader",
                                                            code: status,
                                                            userInfo: [NSLocalizedDescriptionKey: message]))
                return
            }

            if let info = loadingRequest.contentInformationRequest {
                info.contentType = http.mimeType ?? "video/mp4"
                info.isByteRangeAccessSupported = true
                info.contentLength = Self.totalLength(from: http, data: data)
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
        let fields = response.allHeaderFields
        let rangeHeader = fields["Content-Range"] as? String
            ?? fields["content-range"] as? String
        if let range = rangeHeader,
           let totalString = range.split(separator: "/").last,
           let total = Int64(totalString.trimmingCharacters(in: .whitespaces)) {
            return total
        }
        let expected = response.expectedContentLength
        return expected > 0 ? expected : Int64(data.count)
    }
}
