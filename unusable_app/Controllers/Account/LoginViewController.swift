//
//  LoginViewController.swift
//  unusable_app
//
//  V28: Native login form - zero dependencies
//  The controller never dismisses itself: the delegate closes it only on success.
//

import UIKit

protocol LoginViewControllerDelegate: AnyObject {
    func loginDidSucceed()
    func loginDidCancel()
}

final class LoginViewController: UIViewController {
    weak var delegate: LoginViewControllerDelegate?

    private let scrollView = UIScrollView()
    private let contentView = UIView()

    private let iconView: UIImageView = {
        let iv = UIImageView(image: UIImage(systemName: "person.crop.circle.badge.checkmark"))
        iv.translatesAutoresizingMaskIntoConstraints = false
        iv.tintColor = .systemOrange
        iv.contentMode = .scaleAspectFit
        return iv
    }()

    private let titleLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.font = .systemFont(ofSize: 28, weight: .bold)
        l.text = "Connexion"
        l.textAlignment = .center
        l.textColor = .label
        l.adjustsFontForContentSizeCategory = true
        return l
    }()

    private let subtitleLabel: UILabel = {
        let l = UILabel()
        l.translatesAutoresizingMaskIntoConstraints = false
        l.font = .preferredFont(forTextStyle: .body)
        l.adjustsFontForContentSizeCategory = true
        l.text = "Connectez-vous pour accéder à vos favoris, playlists et historique."
        l.textAlignment = .center
        l.numberOfLines = 0
        l.textColor = .secondaryLabel
        return l
    }()

    private let identifierField: UITextField = {
        let tf = UITextField()
        tf.translatesAutoresizingMaskIntoConstraints = false
        tf.borderStyle = .roundedRect
        tf.keyboardType = .emailAddress
        tf.autocapitalizationType = .none
        tf.autocorrectionType = .no
        tf.textContentType = .username
        tf.placeholder = "Email ou pseudo"
        tf.font = .preferredFont(forTextStyle: .body)
        tf.adjustsFontForContentSizeCategory = true
        tf.returnKeyType = .next
        return tf
    }()

    private let passwordField: UITextField = {
        let tf = UITextField()
        tf.translatesAutoresizingMaskIntoConstraints = false
        tf.borderStyle = .roundedRect
        tf.isSecureTextEntry = true
        tf.textContentType = .password
        tf.autocapitalizationType = .none
        tf.autocorrectionType = .no
        tf.placeholder = "Mot de passe"
        tf.font = .preferredFont(forTextStyle: .body)
        tf.adjustsFontForContentSizeCategory = true
        tf.returnKeyType = .go
        return tf
    }()

    private let loginButton: UIButton = {
        var cfg = UIButton.Configuration.filled()
        cfg.title = "Se connecter"
        cfg.buttonSize = .large
        cfg.cornerStyle = .large
        cfg.baseBackgroundColor = .systemOrange
        cfg.baseForegroundColor = .white
        let b = UIButton(configuration: cfg)
        b.translatesAutoresizingMaskIntoConstraints = false
        return b
    }()

    private let webLoginButton: UIButton = {
        var cfg = UIButton.Configuration.plain()
        cfg.title = "Connexion via le site (captcha / 2FA)"
        cfg.baseForegroundColor = .systemOrange
        let b = UIButton(configuration: cfg)
        b.translatesAutoresizingMaskIntoConstraints = false
        return b
    }()

    private let cancelButton: UIButton = {
        let b = UIButton(type: .system)
        b.translatesAutoresizingMaskIntoConstraints = false
        b.setTitle("Annuler", for: .normal)
        b.setTitleColor(.secondaryLabel, for: .normal)
        return b
    }()

    private let activityIndicator = UIActivityIndicatorView(style: .large)

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemGroupedBackground
        modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            sheetPresentationController?.detents = [.large()]
            sheetPresentationController?.prefersGrabberVisible = true
            sheetPresentationController?.preferredCornerRadius = 24
        }
        setupViews()
        setupKeyboardObservers()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        identifierField.becomeFirstResponder()
    }

    private func setupViews() {
        view.addSubview(scrollView)
        scrollView.addSubview(contentView)
        scrollView.translatesAutoresizingMaskIntoConstraints = false
        contentView.translatesAutoresizingMaskIntoConstraints = false
        scrollView.keyboardDismissMode = .interactive

        contentView.addSubview(iconView)
        contentView.addSubview(titleLabel)
        contentView.addSubview(subtitleLabel)
        contentView.addSubview(identifierField)
        contentView.addSubview(passwordField)
        contentView.addSubview(loginButton)
        contentView.addSubview(webLoginButton)
        contentView.addSubview(cancelButton)
        contentView.addSubview(activityIndicator)
        activityIndicator.translatesAutoresizingMaskIntoConstraints = false
        activityIndicator.hidesWhenStopped = true

        NSLayoutConstraint.activate([
            scrollView.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor),
            scrollView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            scrollView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
            scrollView.bottomAnchor.constraint(equalTo: view.bottomAnchor),

            contentView.topAnchor.constraint(equalTo: scrollView.topAnchor),
            contentView.leadingAnchor.constraint(equalTo: scrollView.leadingAnchor),
            contentView.trailingAnchor.constraint(equalTo: scrollView.trailingAnchor),
            contentView.bottomAnchor.constraint(equalTo: scrollView.bottomAnchor),
            contentView.widthAnchor.constraint(equalTo: scrollView.widthAnchor),

            iconView.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 32),
            iconView.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            iconView.widthAnchor.constraint(equalToConstant: 72),
            iconView.heightAnchor.constraint(equalToConstant: 72),

            titleLabel.topAnchor.constraint(equalTo: iconView.bottomAnchor, constant: 20),
            titleLabel.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 32),
            titleLabel.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -32),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 8),
            subtitleLabel.leadingAnchor.constraint(equalTo: titleLabel.leadingAnchor),
            subtitleLabel.trailingAnchor.constraint(equalTo: titleLabel.trailingAnchor),

            identifierField.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 28),
            identifierField.leadingAnchor.constraint(equalTo: contentView.leadingAnchor, constant: 32),
            identifierField.trailingAnchor.constraint(equalTo: contentView.trailingAnchor, constant: -32),
            identifierField.heightAnchor.constraint(equalToConstant: 50),

            passwordField.topAnchor.constraint(equalTo: identifierField.bottomAnchor, constant: 14),
            passwordField.leadingAnchor.constraint(equalTo: identifierField.leadingAnchor),
            passwordField.trailingAnchor.constraint(equalTo: identifierField.trailingAnchor),
            passwordField.heightAnchor.constraint(equalToConstant: 50),

            loginButton.topAnchor.constraint(equalTo: passwordField.bottomAnchor, constant: 24),
            loginButton.leadingAnchor.constraint(equalTo: identifierField.leadingAnchor),
            loginButton.trailingAnchor.constraint(equalTo: identifierField.trailingAnchor),
            loginButton.heightAnchor.constraint(equalToConstant: 50),

            webLoginButton.topAnchor.constraint(equalTo: loginButton.bottomAnchor, constant: 12),
            webLoginButton.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),

            cancelButton.topAnchor.constraint(equalTo: webLoginButton.bottomAnchor, constant: 20),
            cancelButton.centerXAnchor.constraint(equalTo: contentView.centerXAnchor),
            cancelButton.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -40),

            activityIndicator.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            activityIndicator.centerYAnchor.constraint(equalTo: view.centerYAnchor)
        ])

        loginButton.addTarget(self, action: #selector(onLoginTap), for: .touchUpInside)
        webLoginButton.addTarget(self, action: #selector(onWebLoginTap), for: .touchUpInside)
        cancelButton.addTarget(self, action: #selector(onCancelTap), for: .touchUpInside)

        identifierField.delegate = self
        passwordField.delegate = self
    }

    private func setupKeyboardObservers() {
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillShow(_:)), name: UIResponder.keyboardWillShowNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboardWillHide(_:)), name: UIResponder.keyboardWillHideNotification, object: nil)
    }

    @objc private func keyboardWillShow(_ n: Notification) {
        guard let frame = n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
        scrollView.contentInset.bottom = frame.height + 20
        scrollView.verticalScrollIndicatorInsets.bottom = frame.height
    }

    @objc private func keyboardWillHide(_ n: Notification) {
        scrollView.contentInset.bottom = 0
        scrollView.verticalScrollIndicatorInsets.bottom = 0
    }

    @objc private func onLoginTap() {
        view.endEditing(true)
        guard let identifier = identifierField.text?.trimmingCharacters(in: .whitespacesAndNewlines), !identifier.isEmpty,
              let pass = passwordField.text, !pass.isEmpty else {
            showAlert("Veuillez remplir tous les champs.")
            return
        }
        setLoading(true)
        AccountSession.shared.login(identifier: identifier, password: pass) { [weak self] ok, msg in
            guard let self = self else { return }
            self.setLoading(false)
            if ok {
                self.delegate?.loginDidSucceed()
            } else {
                self.showAlert(msg.isEmpty ? "Échec de la connexion." : msg)
            }
        }
    }

    @objc private func onWebLoginTap() {
        view.endEditing(true)
        let web = WebViewController()
        web.url = AccountSession.shared.loginURL
        web.titleText = "Connexion"
        web.onClose = { [weak self] in
            AccountSession.shared.refreshLoginStateFromCookies { connected in
                guard connected else { return }
                DispatchQueue.main.async { self?.delegate?.loginDidSucceed() }
            }
        }
        web.modalPresentationStyle = .pageSheet
        if #available(iOS 15.0, *) {
            web.sheetPresentationController?.detents = [.large()]
            web.sheetPresentationController?.prefersGrabberVisible = true
        }
        present(web, animated: true)
    }

    @objc private func onCancelTap() {
        delegate?.loginDidCancel()
    }

    private func setLoading(_ loading: Bool) {
        loginButton.isEnabled = !loading
        identifierField.isEnabled = !loading
        passwordField.isEnabled = !loading
        webLoginButton.isEnabled = !loading
        if loading { activityIndicator.startAnimating() } else { activityIndicator.stopAnimating() }
    }

    private func showAlert(_ msg: String) {
        let a = UIAlertController(title: "Connexion", message: msg, preferredStyle: .alert)
        a.addAction(UIAlertAction(title: "OK", style: .default))
        present(a, animated: true)
    }
}

extension LoginViewController: UITextFieldDelegate {
    func textFieldShouldReturn(_ tf: UITextField) -> Bool {
        if tf == identifierField {
            passwordField.becomeFirstResponder()
        } else {
            onLoginTap()
        }
        return true
    }
}
