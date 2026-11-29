//
//  PasscodeEntryViewController_V37.swift
//  unusable_app
//
//  V36: Native Apple-HIG passcode gate & setup controller:
//    - `.unlock`: Shown on app launch when a passcode is active. Entering the
//      right code unlocks the app; entering ANY wrong code seamlessly switches
//      into `AppleCalculatorViewController_V37` (where typing `realCode + =` unlocks!).
//    - `.createNew` / `.changeExisting` / `.verifyToDisable`: Native sheet flow
//      from Settings allowing 4–8 digit numeric codes with confirmation.
//

import UIKit
import LocalAuthentication

final class PasscodeEntryViewController_V37: UIViewController {

    enum FlowMode {
        case unlock
        case createNew
        case changeExisting
        case verifyToDisable
    }

    private enum SetupStage {
        case verifyCurrent
        case enterFirst
        case confirmFirst(String)
    }

    let flowMode: FlowMode
    var onUnlockSuccess: (() -> Void)?
    var onWrongCodeOpenCalculator: (() -> Void)?
    var onSetupCompleted: ((String?) -> Void)? // non-nil = new passcode saved, nil = disabled

    private var stage: SetupStage
    private var digits: String = ""

    private let iconContainer = UIView()
    private let iconView = UIImageView()
    private let titleLabel = UILabel()
    private let subtitleLabel = UILabel()
    private let dotsStack = UIStackView()
    private let hintLabel = UILabel()
    private let keypadStack = UIStackView()
    private var roundButtons: [KeypadButton] = []
    private var confirmBarButton: UIBarButtonItem?

    private var targetUnlockLength: Int {
        max(4, AppSettings.shared.appPasscode?.count ?? 4)
    }

    init(mode: FlowMode) {
        self.flowMode = mode
        switch mode {
        case .unlock:
            self.stage = .verifyCurrent
        case .createNew:
            self.stage = .enterFirst
        case .changeExisting, .verifyToDisable:
            self.stage = .verifyCurrent
        }
        super.init(nibName: nil, bundle: nil)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        setupNavigationIfModal()
        setupViews()
        updatePromptsForCurrentStage(animated: false)
        refreshDots()
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        if flowMode == .unlock && AppSettings.shared.biometricsEnabled {
            promptBiometricsIfAvailable()
        }
    }

    override func viewWillAppear(_ animated: Bool) {
        super.viewWillAppear(animated)
        keypadStack.layoutIfNeeded()
        for b in roundButtons {
            b.updateCornerShape()
        }
    }

    override func viewDidLayoutSubviews() {
        super.viewDidLayoutSubviews()
        keypadStack.layoutIfNeeded()
        for b in roundButtons {
            b.updateCornerShape()
        }
    }

    // MARK: - Navigation (Sheet Mode from Settings)

    private func setupNavigationIfModal() {
        guard flowMode != .unlock else { return }
        navigationItem.leftBarButtonItem = UIBarButtonItem(
            title: "Annuler",
            style: .plain,
            target: self,
            action: #selector(onCancelTap)
        )
        let actionBtn = UIBarButtonItem(
            title: "Continuer",
            style: .done,
            target: self,
            action: #selector(onNextStepTap)
        )
        actionBtn.isEnabled = false
        confirmBarButton = actionBtn
        updateRightBarButtonVisibility()
    }

    private func updateRightBarButtonVisibility() {
        guard flowMode != .unlock else { return }
        switch stage {
        case .verifyCurrent:
            navigationItem.rightBarButtonItem = nil
        case .enterFirst:
            confirmBarButton?.title = "Continuer"
            confirmBarButton?.isEnabled = digits.count >= 4
            navigationItem.rightBarButtonItem = confirmBarButton
        case .confirmFirst(let first):
            confirmBarButton?.title = "Enregistrer"
            confirmBarButton?.isEnabled = digits.count == first.count
            navigationItem.rightBarButtonItem = confirmBarButton
        }
    }

    // MARK: - Views

    private func setupViews() {
        let accent = ThemeManager.shared.accentColor

        iconContainer.translatesAutoresizingMaskIntoConstraints = false
        iconContainer.backgroundColor = accent.withAlphaComponent(0.14)
        iconContainer.layer.cornerRadius = 28
        iconContainer.layer.cornerCurve = .continuous

        let symCfg = UIImage.SymbolConfiguration(pointSize: 24, weight: .semibold)
        iconView.image = UIImage(systemName: "lock.shield.fill", withConfiguration: symCfg)
        iconView.tintColor = accent
        iconView.translatesAutoresizingMaskIntoConstraints = false
        iconContainer.addSubview(iconView)

        titleLabel.translatesAutoresizingMaskIntoConstraints = false
        titleLabel.font = .systemFont(ofSize: 24, weight: .bold)
        titleLabel.textColor = .label
        titleLabel.textAlignment = .center
        titleLabel.adjustsFontForContentSizeCategory = true
        titleLabel.numberOfLines = 2

        subtitleLabel.translatesAutoresizingMaskIntoConstraints = false
        subtitleLabel.font = .preferredFont(forTextStyle: .subheadline)
        subtitleLabel.textColor = .secondaryLabel
        subtitleLabel.textAlignment = .center
        subtitleLabel.adjustsFontForContentSizeCategory = true
        subtitleLabel.numberOfLines = 3

        dotsStack.translatesAutoresizingMaskIntoConstraints = false
        dotsStack.axis = .horizontal
        dotsStack.alignment = .center
        dotsStack.spacing = 14

        hintLabel.translatesAutoresizingMaskIntoConstraints = false
        hintLabel.font = .preferredFont(forTextStyle: .footnote)
        hintLabel.textColor = .tertiaryLabel
        hintLabel.textAlignment = .center
        hintLabel.adjustsFontForContentSizeCategory = true
        hintLabel.numberOfLines = 3

        keypadStack.translatesAutoresizingMaskIntoConstraints = false
        keypadStack.axis = .vertical
        keypadStack.distribution = .fillEqually
        keypadStack.spacing = 14

        for rowDigits in [["1", "2", "3"], ["4", "5", "6"], ["7", "8", "9"]] {
            let row = UIStackView()
            row.axis = .horizontal
            row.distribution = .fillEqually
            row.spacing = 22
            for d in rowDigits {
                let btn = makeDigitButton(d)
                row.addArrangedSubview(btn)
            }
            keypadStack.addArrangedSubview(row)
        }

        // Bottom row: [Biometrics or Spacer] [0] [Delete]
        let bottomRow = UIStackView()
        bottomRow.axis = .horizontal
        bottomRow.distribution = .fillEqually
        bottomRow.spacing = 22

        if flowMode == .unlock && AppSettings.shared.biometricsEnabled && canEvaluateBiometrics() {
            let bioBtn = KeypadButton(title: nil, symbol: biometricSymbolName(), isPlain: true)
            bioBtn.accessibilityLabel = "Déverrouiller avec Face ID ou Touch ID"
            bioBtn.onTap = { [weak self] in self?.promptBiometricsIfAvailable() }
            roundButtons.append(bioBtn)
            bottomRow.addArrangedSubview(bioBtn)
        } else {
            let spacer = UIView()
            spacer.isUserInteractionEnabled = false
            bottomRow.addArrangedSubview(spacer)
        }

        let zeroBtn = makeDigitButton("0")
        bottomRow.addArrangedSubview(zeroBtn)

        let delBtn = KeypadButton(title: nil, symbol: "delete.left", isPlain: true)
        delBtn.accessibilityLabel = "Effacer le dernier chiffre"
        delBtn.onTap = { [weak self] in self?.handleDelete() }
        roundButtons.append(delBtn)
        bottomRow.addArrangedSubview(delBtn)

        keypadStack.addArrangedSubview(bottomRow)

        view.addSubview(iconContainer)
        view.addSubview(titleLabel)
        view.addSubview(subtitleLabel)
        view.addSubview(dotsStack)
        view.addSubview(hintLabel)
        view.addSubview(keypadStack)

        let firstBtn = roundButtons.first!
        NSLayoutConstraint.activate([
            iconContainer.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: flowMode == .unlock ? 36 : 12),
            iconContainer.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            iconContainer.widthAnchor.constraint(equalToConstant: 56),
            iconContainer.heightAnchor.constraint(equalToConstant: 56),

            iconView.centerXAnchor.constraint(equalTo: iconContainer.centerXAnchor),
            iconView.centerYAnchor.constraint(equalTo: iconContainer.centerYAnchor),

            titleLabel.topAnchor.constraint(equalTo: iconContainer.bottomAnchor, constant: 14),
            titleLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 24),
            titleLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -24),

            subtitleLabel.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 6),
            subtitleLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            subtitleLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28),

            dotsStack.topAnchor.constraint(equalTo: subtitleLabel.bottomAnchor, constant: 22),
            dotsStack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            dotsStack.heightAnchor.constraint(equalToConstant: 20),

            hintLabel.topAnchor.constraint(equalTo: dotsStack.bottomAnchor, constant: 12),
            hintLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 28),
            hintLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -28),

            keypadStack.topAnchor.constraint(greaterThanOrEqualTo: hintLabel.bottomAnchor, constant: 16),
            keypadStack.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            keypadStack.widthAnchor.constraint(equalToConstant: 274),
            keypadStack.bottomAnchor.constraint(lessThanOrEqualTo: view.safeAreaLayoutGuide.bottomAnchor, constant: -24),

            firstBtn.heightAnchor.constraint(equalTo: firstBtn.widthAnchor)
        ])
    }

    private func makeDigitButton(_ digit: String) -> KeypadButton {
        let btn = KeypadButton(title: digit, symbol: nil, isPlain: false)
        btn.accessibilityLabel = "Chiffre \(digit)"
        btn.onTap = { [weak self] in self?.handleDigit(digit) }
        roundButtons.append(btn)
        return btn
    }

    // MARK: - Stage & Dots Rendering

    private func updatePromptsForCurrentStage(animated: Bool) {
        let applyText = {
            switch (self.flowMode, self.stage) {
            case (.unlock, _):
                self.titleLabel.text = "Code d'accès"
                self.subtitleLabel.text = "Saisissez votre code pour ouvrir l'application."
                self.hintLabel.text = nil
            case (_, .verifyCurrent):
                self.titleLabel.text = "Code actuel"
                self.subtitleLabel.text = self.flowMode == .verifyToDisable
                    ? "Confirmez votre code actuel pour désactiver le verrouillage."
                    : "Saisissez d'abord votre code actuel."
                self.hintLabel.text = nil
            case (_, .enterFirst):
                self.titleLabel.text = "Choisir un code"
                self.subtitleLabel.text = "Choisissez un code de 4 à 8 chiffres, puis touchez « Continuer »."
                self.hintLabel.text = "Si un mauvais code est saisi à l'ouverture, une Calculatrice Apple s'ouvrira : tapez alors votre vrai code suivi de « = »."
            case (_, .confirmFirst(let first)):
                self.titleLabel.text = "Confirmer le code"
                self.subtitleLabel.text = "Saisissez à nouveau vos \(first.count) chiffres."
                self.hintLabel.text = "Dans la Calculatrice leurre, tapez ce code puis « = » pour déverrouiller."
            }
        }
        if animated && !UIAccessibility.isReduceMotionEnabled {
            UIView.transition(with: view, duration: 0.2, options: .transitionCrossDissolve, animations: applyText)
        } else {
            applyText()
        }
        updateRightBarButtonVisibility()
    }

    private func refreshDots() {
        dotsStack.arrangedSubviews.forEach { $0.removeFromSuperview() }
        let accent = ThemeManager.shared.accentColor

        let totalDots: Int
        switch (flowMode, stage) {
        case (.unlock, _), (_, .verifyCurrent):
            totalDots = targetUnlockLength
        case (_, .enterFirst):
            totalDots = max(4, digits.count)
        case (_, .confirmFirst(let first)):
            totalDots = first.count
        }

        for idx in 0..<totalDots {
            let filled = idx < digits.count
            let dot = UIView()
            dot.translatesAutoresizingMaskIntoConstraints = false
            dot.layer.cornerRadius = 7
            dot.backgroundColor = filled ? accent : .clear
            dot.layer.borderWidth = 1.8
            dot.layer.borderColor = (filled ? accent : UIColor.tertiaryLabel).cgColor
            NSLayoutConstraint.activate([
                dot.widthAnchor.constraint(equalToConstant: 14),
                dot.heightAnchor.constraint(equalToConstant: 14)
            ])
            dotsStack.addArrangedSubview(dot)
        }
        dotsStack.isAccessibilityElement = true
        dotsStack.accessibilityLabel = "Saisie du code"
        dotsStack.accessibilityValue = "\(digits.count) sur \(totalDots) chiffres saisis"
    }

    // MARK: - Input Handling

    private func handleDigit(_ d: String) {
        ThemeManager.shared.haptic(.light)
        let maxAllowed: Int
        switch (flowMode, stage) {
        case (.unlock, _), (_, .verifyCurrent):
            maxAllowed = targetUnlockLength
        case (_, .enterFirst):
            maxAllowed = 8
        case (_, .confirmFirst(let first)):
            maxAllowed = first.count
        }

        guard digits.count < maxAllowed else { return }
        digits.append(d)
        refreshDots()
        updateRightBarButtonVisibility()

        switch (flowMode, stage) {
        case (.unlock, _):
            if digits.count == targetUnlockLength {
                evaluateUnlockAttempt()
            }
        case (_, .verifyCurrent):
            if digits.count == targetUnlockLength {
                evaluateCurrentPasscodeVerification()
            }
        case (_, .enterFirst):
            break // User chooses 4..8 digits then taps "Continuer"
        case (_, .confirmFirst(let first)):
            if digits.count == first.count {
                onNextStepTap()
            }
        }
    }

    private func handleDelete() {
        guard !digits.isEmpty else { return }
        ThemeManager.shared.haptic(.light)
        digits.removeLast()
        refreshDots()
        updateRightBarButtonVisibility()
    }

    private func evaluateUnlockAttempt() {
        let entered = digits
        if AppSettings.shared.verifyPasscode(entered) {
            ThemeManager.shared.notificationHaptic(.success)
            onUnlockSuccess?()
        } else {
            // Wrong code at app launch -> immediately open the Apple Calculator decoy!
            digits = ""
            onWrongCodeOpenCalculator?()
        }
    }

    private func evaluateCurrentPasscodeVerification() {
        if AppSettings.shared.verifyPasscode(digits) {
            ThemeManager.shared.notificationHaptic(.success)
            digits = ""
            if flowMode == .verifyToDisable {
                AppSettings.shared.clearPasscode()
                onSetupCompleted?(nil)
                dismiss(animated: true)
            } else {
                stage = .enterFirst
                updatePromptsForCurrentStage(animated: true)
                refreshDots()
            }
        } else {
            ThemeManager.shared.notificationHaptic(.error)
            shakeDotsAndReset(errorSubtitle: "Code incorrect. Réessayez.")
        }
    }

    @objc private func onNextStepTap() {
        switch stage {
        case .verifyCurrent:
            break
        case .enterFirst:
            guard digits.count >= 4 else { return }
            ThemeManager.shared.haptic(.light)
            let chosen = digits
            digits = ""
            stage = .confirmFirst(chosen)
            updatePromptsForCurrentStage(animated: true)
            refreshDots()
        case .confirmFirst(let first):
            if digits == first {
                ThemeManager.shared.notificationHaptic(.success)
                AppSettings.shared.setPasscode(first)
                onSetupCompleted?(first)
                dismiss(animated: true)
            } else {
                ThemeManager.shared.notificationHaptic(.error)
                stage = .enterFirst
                shakeDotsAndReset(errorSubtitle: "Les deux codes ne correspondent pas. Recommencez.")
                updateRightBarButtonVisibility()
            }
        }
    }

    @objc private func onCancelTap() {
        ThemeManager.shared.haptic()
        dismiss(animated: true)
    }

    private func shakeDotsAndReset(errorSubtitle: String) {
        subtitleLabel.text = errorSubtitle
        subtitleLabel.textColor = .systemRed
        if !UIAccessibility.isReduceMotionEnabled {
            let anim = CAKeyframeAnimation(keyPath: "transform.translation.x")
            anim.timingFunction = CAMediaTimingFunction(name: .linear)
            anim.duration = 0.36
            anim.values = [-12, 12, -9, 9, -5, 5, 0]
            dotsStack.layer.add(anim, forKey: "shake")
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.38) { [weak self] in
            guard let self = self else { return }
            self.digits = ""
            self.subtitleLabel.textColor = .secondaryLabel
            self.refreshDots()
        }
    }

    // MARK: - Optional Biometrics (Face ID / Touch ID)

    private func canEvaluateBiometrics() -> Bool {
        let ctx = LAContext()
        var err: NSError?
        return ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err)
    }

    private func biometricSymbolName() -> String {
        let ctx = LAContext()
        _ = ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
        return ctx.biometryType == .faceID ? "faceid" : "touchid"
    }

    private func promptBiometricsIfAvailable() {
        let ctx = LAContext()
        ctx.localizedFallbackTitle = ""
        var err: NSError?
        guard ctx.canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: &err) else { return }
        ctx.evaluatePolicy(.deviceOwnerAuthenticationWithBiometrics,
                           localizedReason: "Déverrouiller l'application") { [weak self] ok, _ in
            guard ok else { return }
            DispatchQueue.main.async {
                ThemeManager.shared.notificationHaptic(.success)
                self?.onUnlockSuccess?()
            }
        }
    }

    // MARK: - Circular Tactile Numpad Button

    private final class KeypadButton: UIControl {
        var onTap: (() -> Void)?
        private let isPlain: Bool
        private let label = UILabel()
        private let icon = UIImageView()

        init(title: String?, symbol: String?, isPlain: Bool) {
            self.isPlain = isPlain
            super.init(frame: .zero)
            isAccessibilityElement = true
            accessibilityTraits = .button
            backgroundColor = isPlain ? .clear : .secondarySystemGroupedBackground
            clipsToBounds = true

            if let symbol = symbol {
                let cfg = UIImage.SymbolConfiguration(pointSize: 23, weight: .medium)
                icon.image = UIImage(systemName: symbol, withConfiguration: cfg)
                icon.tintColor = .label
                icon.translatesAutoresizingMaskIntoConstraints = false
                addSubview(icon)
                NSLayoutConstraint.activate([
                    icon.centerXAnchor.constraint(equalTo: centerXAnchor),
                    icon.centerYAnchor.constraint(equalTo: centerYAnchor)
                ])
            } else {
                label.text = title
                label.font = .monospacedDigitSystemFont(ofSize: 30, weight: .regular)
                label.textColor = .label
                label.translatesAutoresizingMaskIntoConstraints = false
                addSubview(label)
                NSLayoutConstraint.activate([
                    label.centerXAnchor.constraint(equalTo: centerXAnchor),
                    label.centerYAnchor.constraint(equalTo: centerYAnchor)
                ])
            }

            addTarget(self, action: #selector(down), for: [.touchDown, .touchDragEnter])
            addTarget(self, action: #selector(up), for: .touchUpInside)
            addTarget(self, action: #selector(cancel), for: [.touchDragExit, .touchCancel])
        }

        required init?(coder: NSCoder) { fatalError() }

        override var bounds: CGRect {
            didSet {
                if bounds.size != oldValue.size {
                    updateCornerShape()
                }
            }
        }

        override func layoutSubviews() {
            super.layoutSubviews()
            updateCornerShape()
        }

        func updateCornerShape() {
            let diameter = min(bounds.width, bounds.height)
            guard diameter > 0 else { return }
            layer.cornerRadius = diameter * 0.5
            layer.cornerCurve = .circular
        }

        @objc private func down() {
            backgroundColor = isPlain ? UIColor.tertiarySystemFill : UIColor.systemFill
        }

        @objc private func up() {
            onTap?()
            restore()
        }

        @objc private func cancel() {
            restore()
        }

        private func restore() {
            let d = UIAccessibility.isReduceMotionEnabled ? 0.0 : 0.16
            UIView.animate(withDuration: d) {
                self.backgroundColor = self.isPlain ? .clear : .secondarySystemGroupedBackground
            }
        }
    }
}
