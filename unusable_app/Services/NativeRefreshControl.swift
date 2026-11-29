//
//  NativeRefreshControl.swift
//  unusable_app
//
//  V28: Native replacement for CCBottomRefreshControl - uses UIRefreshControl
//

import UIKit

extension UIRefreshControl {
    static func nativeTopRefresh(target: Any, action: Selector, tintColor: UIColor = .systemOrange) -> UIRefreshControl {
        let refresh = UIRefreshControl()
        refresh.tintColor = tintColor
        refresh.addTarget(target, action: action, for: .valueChanged)
        return refresh
    }
}

final class NativeBottomRefreshControl: UIControl {
    private let indicator = UIActivityIndicatorView(style: .medium)
    private let label = UILabel()
    private var isRefreshing = false
    private weak var scrollView: UIScrollView?
    private var originalInset: UIEdgeInsets = .zero
    
    var isLoading: Bool { isRefreshing }
    // Note: ne pas appeler cette propriété `tintColor` : UIControl définit déjà
    // `tintColor` comme `UIColor?`, ce qui empêche une redéfinition non optionnelle.
    var accentColor: UIColor = .systemOrange {
        didSet { indicator.color = accentColor; label.textColor = accentColor }
    }
    
    override init(frame: CGRect) {
        super.init(frame: frame)
        setup()
    }
    
    required init?(coder: NSCoder) {
        super.init(coder: coder)
        setup()
    }
    
    private func setup() {
        addSubview(indicator)
        addSubview(label)
        
        indicator.translatesAutoresizingMaskIntoConstraints = false
        label.translatesAutoresizingMaskIntoConstraints = false
        label.font = .systemFont(ofSize: 12)
        label.text = "Pull up to load more"
        label.textAlignment = .center
        
        NSLayoutConstraint.activate([
            indicator.centerXAnchor.constraint(equalTo: centerXAnchor, constant: -50),
            indicator.centerYAnchor.constraint(equalTo: centerYAnchor),
            label.leadingAnchor.constraint(equalTo: indicator.trailingAnchor, constant: 8),
            label.centerYAnchor.constraint(equalTo: centerYAnchor),
            heightAnchor.constraint(equalToConstant: 44)
        ])
        
        indicator.color = accentColor
        label.textColor = accentColor
    }
    
    func attach(to scrollView: UIScrollView) {
        self.scrollView = scrollView
        originalInset = scrollView.contentInset
        scrollView.addSubview(self)
        translatesAutoresizingMaskIntoConstraints = false
        NSLayoutConstraint.activate([
            leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),
            heightAnchor.constraint(equalToConstant: 44)
        ])
    }
    
    func beginRefreshing() {
        guard !isRefreshing else { return }
        isRefreshing = true
        indicator.startAnimating()
        label.text = "Loading..."
        UIView.animate(withDuration: 0.2) {
            self.scrollView?.contentInset.bottom += 44
        }
        sendActions(for: .valueChanged)
    }
    
    func endRefreshing() {
        guard isRefreshing else { return }
        isRefreshing = false
        indicator.stopAnimating()
        label.text = "Pull up to load more"
        UIView.animate(withDuration: 0.2) {
            self.scrollView?.contentInset = self.originalInset
        }
    }
}