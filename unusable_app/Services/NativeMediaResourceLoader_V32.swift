//
//  NativeMediaResourceLoader_V32.swift
//  unusable_app
//
//  V32: 100% native media playback with the CDN headers AVPlayer cannot set.
//  The CDN answers HTTP 410 without `Referer` (verified under VPN 2026-11-29).
//  The signed HLS media playlist answers HTTP 471, so the direct MP4 returned
//  by /video/get_media is the reliable source (HTTP 206 with cookies + Referer).
//
//  V32 fix: requests are keyed by AVAssetResourceLoadingRequest identity, not
//  by URL. V31 cancelled every in-flight task sharing a URL, so AVPlayer's
//  content-information request could cancel its data request (or vice versa)
//  and never receive `finishLoading` — the black screen reported by the user.
//
//  Pattern: github.com/masture/AVAssetResourceLoaderDelegateDemo (MIT).
//

import AVFoundation
import Foundation

final class NativeMediaResourceLoader: NSObject, AVAssetResourceLoaderDelegate {
    static let scheme = "unusablemedia"

    private let userAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 16_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/16.0 Mobile/15E148 Safari/604.1"
    private let lock = NSLock()
    private var tasks: [ObjectIdentifier: URLSessionDataTask] = [:]
    private var requests: [ObjectIdentifier: AVAssetResourceLoadingRequest] = [:]

    /// Same cookie storage as ModernAPIService: get_media and the signed MP4
    /// belong to the same session.
    private let session: URLSession = {
        let config = URLSessionConfiguration.default
        config.httpCookieStorage = .shared
        config.httpShouldSetCookies = true
        config.httpMaximumConnectionsPerHost = 6
        config.timeoutIntervalForRequest = 30
        return URLSession(configuration: config)
    }()

    private var failureText: String?
    private var statusCode: Int?

    /// Last HTTP failure, surfaced in the native alert so a new incident is
    /// diagnosable without Xcode logs.
    var lastFailure: String? {
        lock.lock(); defer { lock.unlock() }
        return failureText
    }

    var lastHTTPStatus: Int? {
        lock.lock(); defer { lock.unlock() }
        return statusCode
    }

    static func playerItem(for sourceURL: URL) -> (AVPlayerItem, NativeMediaResourceLoader) {
        var components = URLComponents(url: sourceURL, resolvingAgainstBaseURL: false)
        components?.scheme = scheme
        guard let wrappedURL = components?.url else {
            return (AVPlayerItem(url: sourceURL), NativeMediaResourceLoader())
        }
        let asset = AVURLAsset(url: wrappedURL)
        let loader = NativeMediaResourceLoader()
        asset.resourceLoader.setDelegate(loader, queue: DispatchQueue(label: "unusable_app.media.loader.v32"))
        return (AVPlayerItem(asset: asset), loader)
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        shouldWaitForLoadingOfRequestedResource loadingRequest: AVAssetResourceLoadingRequest) -> Bool {
        guard let wrappedURL = loadingRequest.request.url,
              var components = URLComponents(url: wrappedURL, resolvingAgainstBaseURL: false),
              components.scheme == NativeMediaResourceLoader.scheme else { return false }
        components.scheme = "https"
        guard let sourceURL = components.url else { return false }

        // Identity key: two concurrent AVPlayer requests for the SAME url are
        // legitimate (metadata + data). V31 cancelled one of them.
        let key = ObjectIdentifier(loadingRequest)

        // Keep AVPlayer's own URLRequest (it carries the required `Range`).
        var request = loadingRequest.request
        request.url = sourceURL
        request.setValue("https://www.pornhub.com/", forHTTPHeaderField: "Referer")
        request.setValue(userAgent, forHTTPHeaderField: "User-Agent")
        request.setValue("video/*,*/*;q=0.8", forHTTPHeaderField: "Accept")

        if request.value(forHTTPHeaderField: "Range") == nil,
           let dataRequest = loadingRequest.dataRequest,
           dataRequest.requestedLength > 0 {
            let start = dataRequest.requestedOffset
            let cap = 2 * 1024 * 1024
            let length = min(dataRequest.requestedLength, cap)
            request.setValue("bytes=\(start)-\(start + Int64(length) - 1)", forHTTPHeaderField: "Range")
        }

        let task = session.dataTask(with: request) { [weak self] data, response, error in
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
                self.setFailure(error.localizedDescription, status: nil)
                loadingRequest.finishLoading(with: error)
                return
            }
            guard let data = data,
                  let http = response as? HTTPURLResponse,
                  (200...299).contains(http.statusCode) else {
                let status = (response as? HTTPURLResponse)?.statusCode ?? -1
                let snippet = data.flatMap { String(data: $0.prefix(120), encoding: .utf8) } ?? ""
                let message = "HTTP \(status)\(snippet.isEmpty ? "" : " · \(snippet)")"
                self.setFailure(message, status: status)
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
        requests[key] = loadingRequest
        tasks[key] = task
        lock.unlock()
        task.resume()
        return true
    }

    func resourceLoader(_ resourceLoader: AVAssetResourceLoader,
                        didCancel loadingRequest: AVAssetResourceLoadingRequest) {
        let key = ObjectIdentifier(loadingRequest)
        lock.lock()
        requests.removeValue(forKey: key)
        let task = tasks.removeValue(forKey: key)
        lock.unlock()
        task?.cancel()
    }

    private func setFailure(_ text: String, status: Int?) {
        lock.lock()
        failureText = text
        statusCode = status
        lock.unlock()
    }

    private static func totalLength(from response: HTTPURLResponse, data: Data) -> Int64 {
        for (key, value) in response.allHeaderFields {
            guard let text = value as? String,
                  String(describing: key).lowercased() == "content-range",
                  let total = text.split(separator: "/").last else { continue }
            let cleaned = total.trimmingCharacters(in: .whitespaces)
            if let parsed = Int64(cleaned) { return parsed }
        }
        let expected = response.expectedContentLength
        return expected > 0 ? expected : Int64(data.count)
    }
}
