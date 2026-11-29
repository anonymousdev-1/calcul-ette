//
//  WebViewController.swift
//  unusable_app
//
//  V28: Generic WKWebView controller - zero dependencies
//

import UIKit
import WebKit

final class WebViewController: UIViewController, WKNavigationDelegate {
    var url: String!
    var titleText: String = "Chargement..."
    
    private let webView = WKWebView()
    private let progressView = UIProgressView(progressViewStyle: .bar)
    private var observation: NSKeyValueObservation?
    
    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        title = titleText
        setupWebView()
        loadURL()
    }
    
    override func viewWillDisappear(_ animated: Bool) {
        super.viewWillDisappear(animated)
        observation?.invalidate()
    }
    
    private func setupWebView() {
        webView.navigationDelegate = self
        webView.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(webView)
        
        progressView.translatesAutoresizingMaskIntoConstraints = false
        progressView.progressTintColor = .systemOrange
        progressView.trackTintColor = .clear
        view.addSubview(progressView)
        
        NSLayoutConstraint.activate([
            progressView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            progressView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            progressView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            progressView.heightAnchor.constraint(equalToConstant: 2),
            
            webView.topAnchor.constraint(equalTo: progressView.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor)
        ])
        
        observation = webView.observe(\.estimatedProgress, options: .new) { [weak self] _, _ in
            self?.progressView.setProgress(Float(self?.webView.estimatedProgress ?? 0), animated: true)
            self?.progressView.isHidden = (self?.webView.estimatedProgress ?? 0) >= 1.0
        }
    }
    
    private func loadURL() {
        guard let u = URL(string: url) else { return }
        let req = URLRequest(url: u)
        webView.load(req)
    }
    
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        title = webView.title ?? titleText
        progressView.setProgress(1.0, animated: true)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.progressView.isHidden = true
        }
    }
    
    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        progressView.isHidden = true
        let alert = UIAlertController(title: "Erreur", message: error.localizedDescription, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default))
        present(alert, animated: true)
    }
}